#!/usr/bin/env python3
"""Иконки приложения и картинка экрана запуска из мастеров `app/design/brand/` (docs/design/DESIGN.md, «Бренд»).

Делает всё, что лежит в платформенных каталогах и зависит от мастеров:
  iOS      Assets.xcassets/AppIcon.appiconset: все размеры из `ios_icon_1024.png` (без альфа-канала) и Contents.json;
           Assets.xcassets/LaunchImage.imageset: надпись для экрана запуска (1x/2x/3x, ширина 220/440/660 px).
  Android  res/mipmap-*dpi/ic_launcher.png (48..192) из `android_legacy_1024.png`; адаптивная иконка: ic_launcher_foreground.png
           и ic_launcher_monochrome.png (108..432), res/mipmap-anydpi-v26/ic_launcher.xml и res/values/colors.xml (фон иконки
           и заставки — бирюзовый бренда).

Уменьшает `sips` (есть в macOS), сторонних пакетов не нужно. Результат воспроизводим: повторный запуск пишет те же файлы.

Запуск из корня репозитория:  python3 app/tools/make_app_icons.py
Другой каталог вывода (для проверки):  python3 app/tools/make_app_icons.py --out-root /tmp/x
"""
import argparse
import json
import os
import shutil
import struct
import subprocess
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
APP_DIR = os.path.normpath(os.path.join(HERE, ".."))
DESIGN_DIR = os.path.join(APP_DIR, "design", "brand")

BRAND_TEAL = "#12606F"  # то же, что BrandColors.teal в lib/app/theme.dart (держит тест)

IOS_MASTER = "ios_icon_1024.png"
ANDROID_LEGACY = "android_legacy_1024.png"
ANDROID_FOREGROUND = "android_adaptive_fg_1024.png"
ANDROID_MONOCHROME = "android_monochrome_1024.png"
MASTERS = {IOS_MASTER: 1024, ANDROID_LEGACY: 1024, ANDROID_FOREGROUND: 1024, ANDROID_MONOCHROME: 1024}

IOS_ICONSET = "ios/Runner/Assets.xcassets/AppIcon.appiconset"
IOS_LAUNCH = "ios/Runner/Assets.xcassets/LaunchImage.imageset"
ANDROID_RES = "android/app/src/main/res"

# Список Contents.json текущего проекта (TARGETED_DEVICE_FAMILY = "1,2": iPhone и iPad, плюс 1024 для App Store):
# (размер в pt, idiom, масштаб). Пиксели = размер * масштаб.
IOS_ICONS = [
    ("20x20", "iphone", 2), ("20x20", "iphone", 3),
    ("29x29", "iphone", 1), ("29x29", "iphone", 2), ("29x29", "iphone", 3),
    ("40x40", "iphone", 2), ("40x40", "iphone", 3),
    ("60x60", "iphone", 2), ("60x60", "iphone", 3),
    ("20x20", "ipad", 1), ("20x20", "ipad", 2),
    ("29x29", "ipad", 1), ("29x29", "ipad", 2),
    ("40x40", "ipad", 1), ("40x40", "ipad", 2),
    ("76x76", "ipad", 1), ("76x76", "ipad", 2),
    ("83.5x83.5", "ipad", 2),
    ("1024x1024", "ios-marketing", 1),
]

# Плотность -> (значок прежнего вида px, слой адаптивной иконки px). Слой 108 dp: 108/162/216/324/432 px.
ANDROID_DENSITIES = {
    "mdpi": (48, 108),
    "hdpi": (72, 162),
    "xhdpi": (96, 216),
    "xxhdpi": (144, 324),
    "xxxhdpi": (192, 432),
}

# Заставка iOS: файл мастера -> файл набора, ширина px.
IOS_LAUNCH_FILES = {
    "launch_wordmark_1x.png": ("LaunchImage.png", 220),
    "launch_wordmark_2x.png": ("LaunchImage@2x.png", 440),
    "launch_wordmark_3x.png": ("LaunchImage@3x.png", 660),
}

ADAPTIVE_XML = """<?xml version="1.0" encoding="utf-8"?>
<adaptive-icon xmlns:android="http://schemas.android.com/apk/res/android">
    <background android:drawable="@color/brand_teal" />
    <foreground android:drawable="@mipmap/ic_launcher_foreground" />
    <monochrome android:drawable="@mipmap/ic_launcher_monochrome" />
</adaptive-icon>
"""

COLORS_XML = """<?xml version="1.0" encoding="utf-8"?>
<resources>
    <!-- Бирюзовый бренда: фон адаптивной иконки и заставки. Пишет app/tools/make_app_icons.py. -->
    <color name="brand_teal">%s</color>
</resources>
""" % BRAND_TEAL


def png_info(path):
    """(ширина, высота, тип цвета, есть ли tRNS) из заголовка PNG. Тип цвета: 2 RGB, 6 RGBA, 0 серый, 4 серый с альфой."""
    with open(path, "rb") as f:
        data = f.read()
    if data[:8] != b"\x89PNG\r\n\x1a\n":
        raise ValueError("%s: не PNG" % path)
    width, height = struct.unpack(">II", data[16:24])
    color_type = data[25]
    has_trns = False
    pos = 8
    while pos + 8 <= len(data):
        length, kind = struct.unpack(">I4s", data[pos:pos + 8])
        if kind == b"tRNS":
            has_trns = True
        if kind == b"IDAT":
            break
        pos += 12 + length
    return width, height, color_type, has_trns


def has_alpha(path):
    _, _, color_type, has_trns = png_info(path)
    return color_type in (4, 6) or has_trns


def ios_pixels(size, scale):
    return int(round(float(size.split("x")[0]) * scale))


def ios_filename(size, idiom, scale):
    if idiom == "ios-marketing":
        return "Icon-App-1024x1024@1x.png"
    return "Icon-App-%s@%dx.png" % (size, scale)


def ios_contents():
    images = []
    for size, idiom, scale in IOS_ICONS:
        images.append({
            "size": size,
            "idiom": idiom,
            "filename": ios_filename(size, idiom, scale),
            "scale": "%dx" % scale,
        })
    return {"images": images, "info": {"version": 1, "author": "xcode"}}


def dump_json(obj):
    """Как пишет Xcode: ключ, пробел, двоеточие, пробел."""
    return json.dumps(obj, indent=2, separators=(",", " : ")) + "\n"


def resize(src, dst, px):
    """Уменьшает квадратную картинку до px x px средствами sips."""
    os.makedirs(os.path.dirname(dst), exist_ok=True)
    subprocess.run(["sips", "-z", str(px), str(px), src, "--out", dst], check=True, stdout=subprocess.DEVNULL)
    got = png_info(dst)[:2]
    if got != (px, px):
        raise RuntimeError("%s: ожидали %dx%d, получили %dx%d" % (dst, px, px, got[0], got[1]))


# Метки происхождения и метаданные ИИ-инструментов (C2PA / Content Credentials): в PNG это блок caBX (JUMBF), в SVG теги метаданных.
PROVENANCE_MARKERS = (b"c2pa", b"jumb", b"cabx", b"contentauth", b"content credentials", b"<metadata", b"<rdf:", b"<x:xmpmeta")


def provenance_problems(design_dir):
    """Имена файлов мастеров с метаданными происхождения (C2PA и подобными); пусто, если чисто."""
    bad = []
    for name in sorted(os.listdir(design_dir)):
        if not name.endswith((".png", ".svg")):
            continue
        with open(os.path.join(design_dir, name), "rb") as f:
            data = f.read().lower()
        if any(marker in data for marker in PROVENANCE_MARKERS):
            bad.append(name)
    return bad


def check_masters(design_dir):
    bad = provenance_problems(design_dir)
    if bad:
        raise ValueError("метаданные происхождения (C2PA) в: %s" % ", ".join(bad))
    for name, side in MASTERS.items():
        path = os.path.join(design_dir, name)
        if not os.path.isfile(path):
            raise FileNotFoundError("нет мастера %s" % path)
        w, h, _, _ = png_info(path)
        if (w, h) != (side, side):
            raise ValueError("%s: %dx%d, нужно %dx%d" % (name, w, h, side, side))
    if has_alpha(os.path.join(design_dir, IOS_MASTER)):
        raise ValueError("%s: у иконки iOS не должно быть альфа-канала" % IOS_MASTER)
    for name, (_, width) in IOS_LAUNCH_FILES.items():
        path = os.path.join(design_dir, name)
        if not os.path.isfile(path):
            raise FileNotFoundError("нет мастера %s" % path)
        if png_info(path)[0] != width:
            raise ValueError("%s: ширина должна быть %d px" % (name, width))


def make_ios(design_dir, out_root):
    iconset = os.path.join(out_root, IOS_ICONSET)
    os.makedirs(iconset, exist_ok=True)
    master = os.path.join(design_dir, IOS_MASTER)
    for size, idiom, scale in IOS_ICONS:
        dst = os.path.join(iconset, ios_filename(size, idiom, scale))
        px = ios_pixels(size, scale)
        if px == 1024:
            shutil.copyfile(master, dst)
        else:
            resize(master, dst, px)
        if has_alpha(dst):
            raise RuntimeError("%s: появился альфа-канал" % dst)
    with open(os.path.join(iconset, "Contents.json"), "w", encoding="utf-8") as f:
        f.write(dump_json(ios_contents()))


def make_ios_launch(design_dir, out_root):
    imageset = os.path.join(out_root, IOS_LAUNCH)
    os.makedirs(imageset, exist_ok=True)
    for src_name, (dst_name, _) in IOS_LAUNCH_FILES.items():
        shutil.copyfile(os.path.join(design_dir, src_name), os.path.join(imageset, dst_name))


def make_android(design_dir, out_root):
    res = os.path.join(out_root, ANDROID_RES)
    for density, (legacy_px, layer_px) in ANDROID_DENSITIES.items():
        folder = os.path.join(res, "mipmap-" + density)
        resize(os.path.join(design_dir, ANDROID_LEGACY), os.path.join(folder, "ic_launcher.png"), legacy_px)
        resize(os.path.join(design_dir, ANDROID_FOREGROUND), os.path.join(folder, "ic_launcher_foreground.png"), layer_px)
        resize(os.path.join(design_dir, ANDROID_MONOCHROME), os.path.join(folder, "ic_launcher_monochrome.png"), layer_px)
    anydpi = os.path.join(res, "mipmap-anydpi-v26")
    os.makedirs(anydpi, exist_ok=True)
    with open(os.path.join(anydpi, "ic_launcher.xml"), "w", encoding="utf-8") as f:
        f.write(ADAPTIVE_XML)
    values = os.path.join(res, "values")
    os.makedirs(values, exist_ok=True)
    with open(os.path.join(values, "colors.xml"), "w", encoding="utf-8") as f:
        f.write(COLORS_XML)


def generate(design_dir=DESIGN_DIR, out_root=APP_DIR):
    if shutil.which("sips") is None:
        raise RuntimeError("нужен sips (macOS)")
    check_masters(design_dir)
    make_ios(design_dir, out_root)
    make_ios_launch(design_dir, out_root)
    make_android(design_dir, out_root)


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    parser.add_argument("--design-dir", default=DESIGN_DIR, help="каталог мастеров (по умолчанию app/design/brand)")
    parser.add_argument("--out-root", default=APP_DIR, help="корень приложения, куда писать (по умолчанию app)")
    args = parser.parse_args(argv)
    generate(args.design_dir, args.out_root)
    print("иконки и картинка заставки записаны в %s" % args.out_root)
    return 0


if __name__ == "__main__":
    sys.exit(main())
