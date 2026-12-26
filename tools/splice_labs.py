# -*- coding: utf-8 -*-
"""Пересобирает блок MapConfig.Plots.Labs из генератора tools/igra_factories.py.

Генератор — источник правды по геометрии интерьеров: он печатает готовый
фрагмент Luau (см. `python3 tools/igra_factories.py`). Этот скрипт подставляет
его в MapConfig.lua на место старого блока Labs, поэтому правки геометрии
идут через генератор, а не руками в конфиге.

Запуск:
    python3 tools/splice_labs.py                 # current/v6.1/MapConfig.lua
    python3 tools/splice_labs.py --check         # только проверить, что блок свежий
    python3 tools/splice_labs.py --config путь   # другой конфиг
"""
import argparse
import io
import os
import sys

REPO = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, os.path.join(REPO, "tools"))

import igra_factories as gen  # noqa: E402

START_MARKER = "\tLabs = {\n"
END_MARKER = "\n\t-- Дорожки подходят"


def default_config():
    """Конфиг по умолчанию: репозиторий или распакованная поставка.

    В репозитории карта лежит в current/v6.1/MapConfig.lua, а в готовой
    поставке — в src/MapConfig.lua рядом с tools/. Скрипт находит оба.
    """
    for cand in (
        os.path.join(REPO, "current", "v6.1", "MapConfig.lua"),
        os.path.join(REPO, "src", "MapConfig.lua"),
        os.path.join(os.path.dirname(REPO), "src", "MapConfig.lua"),
    ):
        if os.path.exists(cand):
            return cand
    return os.path.join(REPO, "current", "v6.1", "MapConfig.lua")


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--config", default=default_config())
    ap.add_argument("--check", action="store_true", help="только проверить, ничего не писать")
    args = ap.parse_args()

    if not os.path.exists(args.config):
        print("НЕ НАЙДЕН конфиг: %s (укажите путь через --config)" % args.config)
        return 1

    src = io.open(args.config, encoding="utf-8").read()
    i = src.index(START_MARKER)
    j = src.index(END_MARKER, i)
    old = src[i:j]
    new = START_MARKER + gen.emit() + "\n\t},"

    if args.check:
        if old == new:
            print("OK: блок Labs в %s совпадает с генератором" % args.config)
            return 0
        print("РАСХОЖДЕНИЕ: блок Labs в %s устарел — запустите python3 tools/splice_labs.py" % args.config)
        return 1

    io.open(args.config, "w", encoding="utf-8").write(src[:i] + new + src[j:])
    print("OK: Labs пересобраны (%d символов -> %d)" % (len(old), len(new)))
    return 0


if __name__ == "__main__":
    sys.exit(main())
