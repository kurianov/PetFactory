#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""
Удаляет встроенные картинки (data:image...) из markdown-файлов сессий.

Что делает:
- рекурсивно находит все *.md файлы в указанном каталоге;
- из каждого файла удаляет всё, что начинается с «data:image» и идёт
  до следующего символа «---» (включительно), либо до конца файла,
  если «---» после картинки не найден;
- перед изменением каждая модифицированная версия сохраняется в
  резервную копию (каталог рядом с исходником, пока его не удалите);
- сухой запуск (без изменения файлов) — флаг --dry-run.

Использование:
    python remove_images.py                    # обработать Истории сессий
    python remove_images.py "путь/к/каталогу"
    python remove_images.py --dry-run          # только показать, что удалится
    python remove_images.py --no-backup        # без резервных копий
"""
import argparse
import re
import shutil
from pathlib import Path

DEFAULT_ROOT = Path(r"C:\Users\Кирилл\Desktop\Игра\Истории сессий")

# Блок картинки: от «data:image» до первого «---» (или до конца текста).
IMAGE_RE = re.compile(r"data:image.*?(?:---|$)", re.DOTALL | re.IGNORECASE)


def strip_images(text: str):
    """Возвращает (новый_текст, число_удалённых_блоков)."""
    blocks = IMAGE_RE.findall(text)
    count = len(blocks)
    if count == 0:
        return text, 0
    return IMAGE_RE.sub("", text), count


def main():
    parser = argparse.ArgumentParser(
        description="Удаляет data:image-блоки из .md файлов сессий"
    )
    parser.add_argument(
        "root", nargs="?", default=str(DEFAULT_ROOT),
        help=f"Каталог с файлами (по умолчанию: {DEFAULT_ROOT})",
    )
    parser.add_argument(
        "--dry-run", action="store_true",
        help="Не изменять файлы, только показать, что будет удалено",
    )
    parser.add_argument(
        "--no-backup", action="store_true",
        help="Не создавать резервные копии изменённых файлов",
    )
    args = parser.parse_args()

    root = Path(args.root)
    if not root.is_dir():
        print(f"ОШИБКА: каталог не найден: {root}")
        return

    # Каталог резервных копий (зеркало структуры исходников).
    backup_root = root.parent / (root.name + "_backup")

    md_files = sorted(root.rglob("*.md"))
    if not md_files:
        print("В каталоге нет файлов *.md.")
        return

    total_blocks = 0
    total_files = 0
    errors = []

    for path in md_files:
        rel = path.relative_to(root)
        try:
            text = path.read_text(encoding="utf-8")
        except UnicodeDecodeError as exc:
            errors.append(f"{rel}: не удалось прочитать как UTF-8: {exc}")
            continue

        new_text, cnt = strip_images(text)
        if cnt == 0:
            continue

        total_blocks += cnt
        total_files += 1

        if args.dry_run:
            print(f"[будет изменён] {rel}  — блоков картинок: {cnt}")
            continue

        # Резервная копия перед изменением.
        if not args.no_backup:
            backup_path = backup_root / rel
            backup_path.parent.mkdir(parents=True, exist_ok=True)
            shutil.copy2(path, backup_path)

        path.write_text(new_text, encoding="utf-8")
        print(f"[изменён] {rel}  — удалено блоков: {cnt}")

    print("\n" + "-" * 60)
    if args.dry_run:
        print(f"Пробный запуск. Будет изменено файлов: {total_files}, "
              f"удалено блоков: {total_blocks}. Файлы не тронуты.")
    else:
        print(f"Готово. Изменено файлов: {total_files}, "
              f"удалено блоков: {total_blocks}.")
        if not args.no_backup and total_files:
            print(f"Резервные копии: {backup_root}")
    for err in errors:
        print("ПРОПУЩЕНО:", err)


if __name__ == "__main__":
    main()
