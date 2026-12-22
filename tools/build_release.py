# -*- coding: utf-8 -*-
"""Сборка поставляемого архива Pet Factory.

Берёт исходники из current/v6.1 (по умолчанию), пересобирает:
  • PetFactory_Map/src/*.lua                — десять актуальных скриптов;
  • PetFactory_Map_vX.Y_all_sources.md      — все десять файлов одним документом;
  • PetFactory_Map_vX.Y_sources.zip         — README + документ + src/;
  • PetFactory_Map/README.md                — краткая инструкция для архива.

Остальные файлы (img/, uploads/, исторические архивы v4.0/v5.0/v6.0)
переносятся из предыдущей поставки без изменений.

Запуск:
    python3 tools/build_release.py --version 6.1 --sources current/v6.1 \
        --out PetFactory_v6.1.zip --base PetFactory_v6.0.zip   # пересобрать поставку v6.1
    python3 tools/build_release.py --version 6.0 --sources current/v6.0 --out PetFactory_v6.0.zip
"""
import argparse
import io
import os
import shutil
import sys
import tempfile
import zipfile

REPO = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))

# Порядок исходников в документе «все исходники»
SOURCE_ORDER = [
    "MapConfig.lua",
    "MapBuilder.lua",
    "PlotBuilder.lua",
    "ServerMain.server.lua",
    "PlotService.lua",
    "SlotService.lua",
    "VaultService.lua",
    "ResearchService.lua",
    "PetService.lua",
    "MapClientFX.client.lua",
]

TITLES = {
    "MapConfig.lua": "Единый источник правды по геометрии: палитра, уровни, слоты, интерьеры, бюджеты, validate()",
    "MapBuilder.lua": "Примитивы деталей, бюджетные слоты-пады, теги Spin/Pulse/SlotGlow, отчёт по бюджету",
    "PlotBuilder.lua": "Участки, цеха Igra, декларативные интерьеры, runtime-аудит AABB",
    "ServerMain.server.lua": "Сборка карты: свет, хаб, дороги, общественные здания, десять участков",
    "PlotService.lua": "Владение участками, спавн, телепорты, сохранение выбора через pcall",
    "SlotService.lua": "Покупка мест питомцев: цена, атомарное списание, владение, DataStore и синхронизация слотов",
    "VaultService.lua": "Хранилище банка: доход, наполнение, круглая створка, замок, манометр",
    "ResearchService.lua": "Очки знаний и открытые места — в цехе Research; прогресс 0→100 %, наполнение колбы знаний снизу вверх (сосуд в цехе Upgrade), полоса и табло",
    "PetService.lua": "Сущности питомцев v6.2: вид, имя, редкость, уровень → мощность; множители дохода/скорости/цен, DataStore, JSON-ростер клиенту",
    "MapClientFX.client.lua": "Клиентские анимации Spin/Pulse/SlotGlow, LOD, авто-качество и клиентский рендер питомцев",
}

# Инструменты, которые едут в поставку: генератор интерьеров, офлайн-эмулятор и сборщик архива
TOOL_FILES = [
    "igra_factories.py",
    "splice_labs.py",
    "verify_map.py",
    "roblox_mock.luau",
    "build_release.py",
    "release_readme.md",
    "breakdown.py",
    "inventory.py",
    "dump_scene.py",
    "render_scene.py",
    "motion_qa.py",
]


def read(path):
    with io.open(path, encoding="utf-8") as f:
        return f.read()


def all_sources_markdown(sources, version, codename):
    out = []
    out.append("# Pet Factory v%s — все десять исходников\n\n" % version)
    out.append("Полные файлы проекта. Отдельные исходники также находятся в `src/`; "
               "в архиве сохранена та же структура.\n\n")
    for name in SOURCE_ORDER:
        out.append("## `%s`\n\n" % name)
        out.append("_%s._\n\n" % TITLES[name])
        out.append("```lua\n")
        out.append(sources[name].rstrip("\n"))
        out.append("\n```\n\n")
    return "".join(out)


def archive_readme(version, codename, sources_dir):
    """Краткая инструкция внутри архива."""
    with io.open(os.path.join(os.path.dirname(os.path.abspath(__file__)), "release_readme.md"),
                 encoding="utf-8") as f:
        return f.read()


def collect_sources(sources_dir):
    sources = {}
    for name in SOURCE_ORDER:
        path = os.path.join(sources_dir, name)
        if not os.path.exists(path):
            raise SystemExit("Нет исходника: %s" % path)
        sources[name] = read(path)
    return sources


def build(version, codename, sources_dir, out_zip, base_zip=None):
    sources = collect_sources(sources_dir)
    all_md = all_sources_markdown(sources, version, codename)

    work = tempfile.mkdtemp(prefix="petfactory_release_")
    try:
        bundle = os.path.join(work, "PetFactory_Map")
        os.makedirs(os.path.join(bundle, "src"))

        # 1. Актуальные исходники
        for name in SOURCE_ORDER:
            shutil.copyfile(os.path.join(sources_dir, name),
                            os.path.join(bundle, "src", name))

        # 2. README архива
        with io.open(os.path.join(bundle, "README.md"), "w", encoding="utf-8") as f:
            f.write(archive_readme(version, codename, sources_dir))

        # 2b. Инструменты сборки и проверки (генератор интерьеров + офлайн-эмулятор)
        tools_dir = os.path.join(os.path.dirname(os.path.abspath(__file__)))
        tools_out = os.path.join(bundle, "tools")
        os.makedirs(tools_out, exist_ok=True)
        for name in TOOL_FILES:
            src = os.path.join(tools_dir, name)
            if os.path.exists(src):
                shutil.copyfile(src, os.path.join(tools_out, name))

        # 3. Документ «все шесть исходников»
        all_md_name = "PetFactory_Map_v%s_all_sources.md" % version
        with io.open(os.path.join(bundle, all_md_name), "w", encoding="utf-8") as f:
            f.write(all_md)

        # 4. Внутренний ZIP с исходниками
        inner_zip_name = "PetFactory_Map_v%s_sources.zip" % version
        inner_zip_path = os.path.join(work, inner_zip_name)
        with zipfile.ZipFile(inner_zip_path, "w", zipfile.ZIP_DEFLATED) as z:
            z.write(os.path.join(bundle, "README.md"), "README.md")
            z.write(os.path.join(bundle, all_md_name), all_md_name)
            for name in SOURCE_ORDER:
                z.write(os.path.join(bundle, "src", name), "src/%s" % name)

        # 5. Перенос неизменяемых частей из предыдущей поставки
        if base_zip and os.path.exists(base_zip):
            with zipfile.ZipFile(base_zip) as src:
                for item in src.namelist():
                    if item.endswith("/"):
                        continue
                    base = os.path.basename(item)
                    keep = False
                    if item.startswith("uploads/"):
                        # скриншоты и картинки переносим как есть
                        keep = True
                    elif item.startswith("PetFactory_Map/img/"):
                        # геометрические утилиты и разметка
                        keep = True
                    elif item.startswith("PetFactory_Map/") and base.endswith("Plan.md"):
                        keep = True
                    elif item.startswith("PetFactory_Map/") and base.startswith("PetFactory_Map_v"):
                        # исторические поставки v4.0 / v5.0 / v6.0.
                        # Файлы текущей версии (документ и внутренний ZIP)
                        # собираются заново выше — из базы их не переносим,
                        # иначе они перезапишут свежие.
                        keep = not base.startswith("PetFactory_Map_v%s_" % version)
                    if not keep:
                        continue
                    dest = os.path.join(work, item)
                    os.makedirs(os.path.dirname(dest), exist_ok=True)
                    with open(dest, "wb") as f:
                        f.write(src.read(item))

        # 6. Финальная сборка
        tmp_out = out_zip + ".tmp"
        with zipfile.ZipFile(tmp_out, "w", zipfile.ZIP_DEFLATED) as z:
            for root, _dirs, files in os.walk(work):
                for name in sorted(files):
                    full = os.path.join(root, name)
                    rel = os.path.relpath(full, work)
                    if rel == inner_zip_name:
                        continue
                    z.write(full, rel)
            z.write(inner_zip_path, "PetFactory_Map/%s" % inner_zip_name)
        shutil.move(tmp_out, out_zip)
    finally:
        shutil.rmtree(work, ignore_errors=True)

    size = os.path.getsize(out_zip) / 1024.0 / 1024.0
    print("Собрано: %s (%.1f МБ)" % (out_zip, size))


def default_base(version):
    """Предыдущая поставка, из которой берутся картинки и исторические архивы."""
    for cand in ("PetFactory_v%s.zip" % version, "PetFactory_v6.0.zip",
                 "PetFactory_v5.0.zip"):
        path = os.path.join(REPO, cand)
        if os.path.exists(path):
            return path
    return None


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--version", default="6.0", help="номер версии (6.0 / 6.1)")
    ap.add_argument("--codename", default="фабрики Igra")
    ap.add_argument("--sources", default=None, help="папка с исходниками (по умолчанию current/v6.1)")
    ap.add_argument("--out", default=None, help="путь итогового архива")
    ap.add_argument("--base", default=None, help="предыдущая поставка (для переноса img/uploads)")
    args = ap.parse_args()

    sources_dir = args.sources or os.path.join(REPO, "current", "v6.1")
    out_zip = args.out or os.path.join(REPO, "PetFactory_v%s.zip" % args.version)
    base_zip = args.base or default_base(args.version)

    if os.path.abspath(base_zip) == os.path.abspath(out_zip) and os.path.exists(out_zip):
        # страхуемся: предыдущую поставку читаем во временную копию
        tmp_base = out_zip + ".base"
        shutil.copyfile(out_zip, tmp_base)
        base_zip = tmp_base
        try:
            build(args.version, args.codename, sources_dir, out_zip, base_zip)
        finally:
            if os.path.exists(tmp_base):
                os.remove(tmp_base)
    else:
        build(args.version, args.codename, sources_dir, out_zip, base_zip)


if __name__ == "__main__":
    main()
