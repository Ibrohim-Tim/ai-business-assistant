"""Проверки `make_app_icons.py`: мастера на месте и нужного размера, у иконки iOS нет альфа-канала, все файлы платформ лежат
и имеют верные размеры, Contents.json соответствует списку проекта, адаптивная иконка Android собрана, скрипт воспроизводит
результат в другом каталоге. Картинки не сравниваются побайтово (их уменьшает sips, результат зависит от версии macOS), только
размеры и тип цвета.

Запуск: python3 -m unittest discover -s app/tools -p 'test_*.py'
"""
import json
import os
import re
import shutil
import struct
import tempfile
import unittest
import zlib

import make_app_icons as m

APP = m.APP_DIR


def png_bytes(width, height, color_type, trns=False):
    """Минимальный PNG: пустые строки, тип цвета 2 (RGB) или 6 (RGBA); при trns добавляется чанк прозрачности."""
    channels = {2: 3, 6: 4}[color_type]
    raw = b"".join(b"\x00" + b"\x00" * (width * channels) for _ in range(height))

    def chunk(kind, body):
        crc = zlib.crc32(kind + body) & 0xFFFFFFFF
        return struct.pack(">I", len(body)) + kind + body + struct.pack(">I", crc)

    out = b"\x89PNG\r\n\x1a\n"
    out += chunk(b"IHDR", struct.pack(">IIBBBBB", width, height, 8, color_type, 0, 0, 0))
    if trns:
        out += chunk(b"tRNS", b"\x00\x00\x00\x00\x00\x00")
    out += chunk(b"IDAT", zlib.compress(raw))
    out += chunk(b"IEND", b"")
    return out


def path(*parts):
    return os.path.join(APP, *parts)


class PngInfoTest(unittest.TestCase):
    """Сама проверка типа цвета: на заведомо разных PNG она отвечает по-разному (положительный контроль)."""

    def write(self, data):
        d = tempfile.mkdtemp()
        self.addCleanup(shutil.rmtree, d)
        p = os.path.join(d, "x.png")
        with open(p, "wb") as f:
            f.write(data)
        return p

    def test_rgb_has_no_alpha(self):
        p = self.write(png_bytes(5, 3, 2))
        self.assertEqual(m.png_info(p), (5, 3, 2, False))
        self.assertFalse(m.has_alpha(p))

    def test_rgba_has_alpha(self):
        p = self.write(png_bytes(5, 3, 6))
        self.assertEqual(m.png_info(p)[:3], (5, 3, 6))
        self.assertTrue(m.has_alpha(p))

    def test_rgb_with_trns_counts_as_transparent(self):
        p = self.write(png_bytes(4, 4, 2, trns=True))
        self.assertTrue(m.png_info(p)[3])
        self.assertTrue(m.has_alpha(p))

    def test_not_a_png(self):
        with self.assertRaises(ValueError):
            m.png_info(self.write(b"not a png at all, just text"))


class MastersTest(unittest.TestCase):
    def test_masters_exist_and_are_1024(self):
        for name in m.MASTERS:
            w, h, _, _ = m.png_info(os.path.join(m.DESIGN_DIR, name))
            self.assertEqual((w, h), (1024, 1024), name)

    def test_ios_master_has_no_alpha(self):
        self.assertFalse(m.has_alpha(os.path.join(m.DESIGN_DIR, m.IOS_MASTER)))

    def test_check_masters_accepts_the_real_ones(self):
        m.check_masters(m.DESIGN_DIR)

    def test_check_masters_rejects_alpha_in_ios_master(self):
        d = tempfile.mkdtemp()
        self.addCleanup(shutil.rmtree, d)
        for f in os.listdir(m.DESIGN_DIR):
            if f.endswith(".png"):
                shutil.copy(os.path.join(m.DESIGN_DIR, f), d)
        shutil.copy(os.path.join(d, m.ANDROID_LEGACY), os.path.join(d, m.IOS_MASTER))  # RGBA вместо RGB
        with self.assertRaises(ValueError):
            m.check_masters(d)

    def test_check_masters_rejects_wrong_size(self):
        d = tempfile.mkdtemp()
        self.addCleanup(shutil.rmtree, d)
        for f in os.listdir(m.DESIGN_DIR):
            if f.endswith(".png"):
                shutil.copy(os.path.join(m.DESIGN_DIR, f), d)
        with open(os.path.join(d, m.ANDROID_LEGACY), "wb") as f:
            f.write(png_bytes(512, 512, 6))
        with self.assertRaises(ValueError):
            m.check_masters(d)

    def test_no_provenance_metadata_in_masters(self):
        self.assertEqual(m.provenance_problems(m.DESIGN_DIR), [])

    def test_provenance_metadata_is_rejected(self):
        d = tempfile.mkdtemp()
        self.addCleanup(shutil.rmtree, d)
        for f in os.listdir(m.DESIGN_DIR):
            shutil.copy(os.path.join(m.DESIGN_DIR, f), d)
        with open(os.path.join(d, "monogram_white.svg"), "ab") as f:
            f.write(b"<metadata><c2pa:manifest/></metadata>")
        self.assertEqual(m.provenance_problems(d), ["monogram_white.svg"])
        with self.assertRaises(ValueError):
            m.check_masters(d)

    def test_svg_bars_match_the_dart_pills(self):
        # Плашка в SVG совпадает с константами niysa_paths.dart: пилюля (rx = высота / 2), верх на уровне «N» (y = 0).
        import re
        dart = open(os.path.join(m.APP_DIR, "lib", "app", "brand", "niysa_paths.dart"), encoding="utf-8").read()

        def const(name):
            return float(re.search(r"const double %s = ([0-9.]+);" % name, dart).group(1))

        for svg, prefix in (("wordmark_white.svg", "niysaWordmark"), ("wordmark_teal.svg", "niysaWordmark"), ("monogram_white.svg", "niysaMonogram")):
            text = open(os.path.join(m.DESIGN_DIR, svg), encoding="utf-8").read()
            rect = re.search(r'<rect x="([0-9.]+)" y="([0-9.]+)" width="([0-9.]+)" height="([0-9.]+)" rx="([0-9.]+)"', text)
            self.assertIsNotNone(rect, svg)
            x, y, w, h, rx = (float(v) for v in rect.groups())
            self.assertAlmostEqual(x, const(prefix + "BarLeft"), delta=0.01, msg=svg)
            self.assertEqual(y, 0.0, svg)
            self.assertAlmostEqual(w, const(prefix + "BarWidth"), delta=0.01, msg=svg)
            self.assertAlmostEqual(h, const(prefix + "BarHeight"), delta=0.01, msg=svg)
            self.assertAlmostEqual(rx, h / 2, delta=0.01, msg=svg)
            self.assertEqual(const(prefix + "BarTop"), 0.0)
            self.assertAlmostEqual(const(prefix + "BarRadius"), const(prefix + "BarHeight") / 2, delta=0.01)

    def test_wordmark_sources_present(self):
        for name in ["wordmark_white.svg", "wordmark_teal.svg", "monogram_white.svg", "wordmark_white.png", "wordmark_teal.png"]:
            self.assertTrue(os.path.isfile(os.path.join(m.DESIGN_DIR, name)), name)


class IosIconTest(unittest.TestCase):
    ICONSET = path(*m.IOS_ICONSET.split("/"))

    def test_contents_json_matches_the_projects_list(self):
        with open(os.path.join(self.ICONSET, "Contents.json"), encoding="utf-8") as f:
            self.assertEqual(json.load(f), m.ios_contents())

    def test_list_covers_iphone_ipad_and_marketing(self):
        idioms = {i[1] for i in m.IOS_ICONS}
        self.assertEqual(idioms, {"iphone", "ipad", "ios-marketing"})
        # проект собирается для iPhone и iPad
        with open(path("ios", "Runner.xcodeproj", "project.pbxproj"), encoding="utf-8") as f:
            self.assertIn('TARGETED_DEVICE_FAMILY = "1,2"', f.read())

    def test_every_file_exists_with_exact_pixels_and_without_alpha(self):
        for size, idiom, scale in m.IOS_ICONS:
            p = os.path.join(self.ICONSET, m.ios_filename(size, idiom, scale))
            self.assertTrue(os.path.isfile(p), p)
            px = m.ios_pixels(size, scale)
            w, h, color_type, trns = m.png_info(p)
            self.assertEqual((w, h), (px, px), p)
            self.assertEqual(color_type, 2, "%s: не RGB" % p)
            self.assertFalse(trns, p)

    def test_no_stray_files_in_the_iconset(self):
        expected = {m.ios_filename(*i) for i in m.IOS_ICONS} | {"Contents.json"}
        self.assertEqual(set(os.listdir(self.ICONSET)), expected)

    def test_pixel_sizes_of_known_entries(self):
        self.assertEqual(m.ios_pixels("20x20", 2), 40)
        self.assertEqual(m.ios_pixels("60x60", 3), 180)
        self.assertEqual(m.ios_pixels("83.5x83.5", 2), 167)
        self.assertEqual(m.ios_pixels("1024x1024", 1), 1024)

    def test_marketing_icon_is_the_master(self):
        with open(os.path.join(self.ICONSET, "Icon-App-1024x1024@1x.png"), "rb") as a, open(
            os.path.join(m.DESIGN_DIR, m.IOS_MASTER), "rb"
        ) as b:
            self.assertEqual(a.read(), b.read())


class IosLaunchTest(unittest.TestCase):
    def test_launch_wordmark_sizes(self):
        imageset = path(*m.IOS_LAUNCH.split("/"))
        widths = {"LaunchImage.png": 220, "LaunchImage@2x.png": 440, "LaunchImage@3x.png": 660}
        for name, width in widths.items():
            w, h, _, _ = m.png_info(os.path.join(imageset, name))
            self.assertEqual(w, width, name)
            self.assertAlmostEqual(h / w, 931.64 / 2506.89, delta=0.01, msg=name)


class AndroidTest(unittest.TestCase):
    RES = path(*m.ANDROID_RES.split("/"))

    def test_legacy_icons(self):
        for density, (legacy, _) in m.ANDROID_DENSITIES.items():
            w, h, _, _ = m.png_info(os.path.join(self.RES, "mipmap-" + density, "ic_launcher.png"))
            self.assertEqual((w, h), (legacy, legacy), density)

    def test_adaptive_layers(self):
        sizes = {d: v[1] for d, v in m.ANDROID_DENSITIES.items()}
        self.assertEqual(sizes, {"mdpi": 108, "hdpi": 162, "xhdpi": 216, "xxhdpi": 324, "xxxhdpi": 432})
        for density, layer in sizes.items():
            for name in ("ic_launcher_foreground.png", "ic_launcher_monochrome.png"):
                w, h, color_type, _ = m.png_info(os.path.join(self.RES, "mipmap-" + density, name))
                self.assertEqual((w, h), (layer, layer), "%s %s" % (density, name))
                self.assertEqual(color_type, 6, "слой должен быть с прозрачностью: %s" % name)

    def test_legacy_sizes_are_the_standard_ones(self):
        self.assertEqual({d: v[0] for d, v in m.ANDROID_DENSITIES.items()},
                         {"mdpi": 48, "hdpi": 72, "xhdpi": 96, "xxhdpi": 144, "xxxhdpi": 192})

    def test_adaptive_xml_and_background_color(self):
        with open(os.path.join(self.RES, "mipmap-anydpi-v26", "ic_launcher.xml"), encoding="utf-8") as f:
            xml = f.read()
        self.assertEqual(xml, m.ADAPTIVE_XML)
        for tag in ("background", "foreground", "monochrome"):
            self.assertIn("<%s " % tag, xml)
        with open(os.path.join(self.RES, "values", "colors.xml"), encoding="utf-8") as f:
            self.assertIn(">%s<" % m.BRAND_TEAL, f.read())

    def test_teal_equals_the_dart_brand_color(self):
        with open(path("lib", "app", "theme.dart"), encoding="utf-8") as f:
            found = re.search(r"static const Color teal = Color\(0xFF([0-9A-Fa-f]{6})\)", f.read())
        self.assertIsNotNone(found)
        self.assertEqual("#" + found.group(1).upper(), m.BRAND_TEAL.upper())


@unittest.skipIf(shutil.which("sips") is None, "нужен sips (macOS)")
class ReproducibleTest(unittest.TestCase):
    """Скрипт в другом каталоге даёт тот же набор файлов с теми же размерами, что лежит в проекте."""

    @classmethod
    def setUpClass(cls):
        cls.out = tempfile.mkdtemp()
        m.generate(m.DESIGN_DIR, cls.out)

    @classmethod
    def tearDownClass(cls):
        shutil.rmtree(cls.out)

    def listing(self, root):
        found = {}
        for sub in (m.IOS_ICONSET, m.IOS_LAUNCH, m.ANDROID_RES):
            base = os.path.join(root, *sub.split("/"))
            for dirpath, _, files in os.walk(base):
                for f in files:
                    full = os.path.join(dirpath, f)
                    rel = os.path.relpath(full, root)
                    if f.endswith(".png"):
                        found[rel] = m.png_info(full)[:3]
                    else:
                        found[rel] = None
        return found

    def test_same_files_and_sizes_as_in_the_project(self):
        fresh = self.listing(self.out)
        project = self.listing(APP)
        # в проекте лежат и файлы, которые скрипт не пишет (стили, правила резервного копирования): сравниваем то, что пишет он
        for rel, info in fresh.items():
            self.assertIn(rel, project, rel)
            self.assertEqual(project[rel], info, rel)
        # iOS: 15 разных файлов (iPhone и iPad делят четыре) и Contents.json; заставка: 3; Android: 15 PNG, adaptive-xml и colors.xml
        self.assertEqual(len(fresh), 15 + 1 + 3 + 15 + 2)

    def test_no_alpha_in_generated_ios_icons(self):
        iconset = os.path.join(self.out, *m.IOS_ICONSET.split("/"))
        for f in os.listdir(iconset):
            if f.endswith(".png"):
                self.assertFalse(m.has_alpha(os.path.join(iconset, f)), f)

    def test_second_run_writes_the_same_contents_json(self):
        p = os.path.join(self.out, *m.IOS_ICONSET.split("/"), "Contents.json")
        with open(p, encoding="utf-8") as f:
            first = f.read()
        m.generate(m.DESIGN_DIR, self.out)
        with open(p, encoding="utf-8") as f:
            self.assertEqual(f.read(), first)


if __name__ == "__main__":
    unittest.main()
