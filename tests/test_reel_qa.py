"""Reel QA gate (scripts/reel-qa/reel_qa.py): every check gets a bad and a good sample.
Owner complaint 2026-12-08 (reel «وجع الأذن عند طفلك؟»): cover band, non-brand font, a part playing again, things on top of each other."""
import os, shutil, subprocess, sys, tempfile, unittest

import numpy as np

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(HERE, "..", "scripts", "reel-qa"))
import reel_qa as QA  # noqa: E402

HAVE_FFMPEG = bool(shutil.which("ffmpeg") and shutil.which("ffprobe"))


def save_png(arr, path):
    from PIL import Image
    Image.fromarray(arr.astype(np.uint8)).save(path)


def photo(h, w, seed=1):
    rng = np.random.default_rng(seed)
    base = rng.integers(0, 255, (h // 40 + 1, w // 40 + 1, 3)).astype(np.float32)
    big = np.kron(base, np.ones((40, 40, 1)))[:h, :w]
    return np.clip(big + rng.normal(0, 18, (h, w, 3)), 0, 255)


def blk(path, text, x, y, w, h, kind="text", role="", opacity=1):
    return {"path": path, "kind": kind, "role": role, "text": text, "opacity": opacity, "x": x, "y": y, "w": w, "h": h}


class Cover(unittest.TestCase):
    def setUp(self):
        self.d = tempfile.mkdtemp()

    def tearDown(self):
        shutil.rmtree(self.d)

    def test_full_bleed_passes(self):
        a = photo(1920, 1080)
        a[1300:] = (15, 54, 157)  # the approved template: solid blue panel at the bottom is fine
        p = os.path.join(self.d, "ok.png"); save_png(a, p)
        self.assertEqual(QA.check_cover(p), [])

    def test_empty_band_on_top_fails(self):
        a = photo(1920, 1080)
        a[:180] = (15, 54, 157)  # photo starts 180px down: «مقطوعة من فوق ومش واصلة لحد الحافة»
        p = os.path.join(self.d, "band.png"); save_png(a, p)
        msgs = QA.check_cover(p)
        self.assertTrue(any("فوق" in m and "180" in m for m in msgs), msgs)

    def test_side_band_and_wrong_size_fail(self):
        a = photo(1350, 1080)
        a[:, :60] = 255
        p = os.path.join(self.d, "side.png"); save_png(a, p)
        msgs = QA.check_cover(p)
        self.assertTrue(any("1080×1920" in m for m in msgs), msgs)
        self.assertTrue(any("الجنب" in m for m in msgs), msgs)

    def test_missing_photo_fails(self):
        a = np.zeros((1920, 1080, 3)); a[:] = (15, 54, 157)
        p = os.path.join(self.d, "nophoto.png"); save_png(a, p)
        self.assertTrue(any("من غير صورة" in m for m in QA.check_cover(p)))


class Fonts(unittest.TestCase):
    def sample(self, used, faces):
        return {"samples": [{"t": 0, "used": used, "faces": faces, "blocks": []}]}

    def test_brand_fonts_pass(self):
        s = self.sample([{"family": "BigVesta Arabic", "sample": "طفلك"}, {"family": "Hiragino Kaku", "sample": "3"}],
                        [{"family": "BigVesta Arabic", "weight": "700", "status": "loaded"}, {"family": "Hiragino Kaku", "weight": "400", "status": "loaded"}])
        self.assertEqual(QA.check_fonts(s, "sono"), [])

    def test_tajawal_on_swnw_fails(self):
        # what the 2026-12-08 frames show: captions / card text in Tajawal on a Swnw reel
        s = self.sample([{"family": "Tajawal", "sample": "طفلك بيشد في"}], [{"family": "Tajawal", "weight": "700", "status": "loaded"}])
        msgs = QA.check_fonts(s, "sono")
        self.assertTrue(msgs and "Tajawal" in msgs[0], msgs)
        self.assertEqual(QA.check_fonts(s, "dina"), [])  # Tajawal IS Dr. Dina's font

    def test_declared_but_not_loaded_fails(self):
        s = self.sample([{"family": "BigVesta Arabic", "sample": "طفلك"}], [{"family": "BigVesta Arabic", "weight": "700", "status": "error"}])
        self.assertTrue(any("ماتحمّلش" in m for m in QA.check_fonts(s, "sono")))

    def test_fallback_family_fails(self):
        s = self.sample([{"family": "Times New Roman", "sample": "طفلك"}], [])
        self.assertTrue(QA.check_fonts(s, "sono"))


class Layout(unittest.TestCase):
    def scene(self, blocks, t=4000):
        return {"samples": [{"t": t, "width": 1080, "height": 1920, "faces": [], "used": [], "blocks": blocks}]}

    LOGO = blk("img:0", "", 900, 70, 140, 140, kind="logo", role="logo")

    def test_clean_scene_passes(self):
        s = self.scene([self.LOGO,
                        blk("div:1/h1:0", "طفلك بيشد في أذنه؟", 140, 700, 800, 280),
                        blk("div:1/div:1", "", 90, 1020, 900, 200, kind="card", role="card"),
                        blk("div:1/div:1/b:0", "التهاب في الأذن", 300, 1060, 600, 70),
                        blk("div:2", "طفلك بيشد في", 300, 1460, 480, 110, role="caption")])
        self.assertEqual(QA.check_layout(s), [])

    def test_caption_on_title_fails(self):
        # the hook title still sliding up (translateY) into the caption box
        s = self.scene([self.LOGO,
                        blk("div:1/h1:0", "طفلك بيشد في أذنه؟", 140, 1180, 800, 280),
                        blk("div:2", "طفلك بيشد في", 300, 1352, 480, 138, role="caption")])
        msgs = QA.check_layout(s)
        self.assertTrue(any("راكب على" in m for m in msgs), msgs)

    def test_card_on_card_logo_and_bottom_zone_fail(self):
        s = self.scene([self.LOGO,
                        blk("div:1", "", 90, 900, 900, 300, kind="card", role="card"),
                        blk("div:2", "", 90, 1100, 900, 300, kind="card", role="card"),
                        blk("p:3", "سطر تحت اللوجو", 800, 100, 260, 60),
                        blk("p:4", "زرار تحت خالص", 300, 1700, 480, 90)])
        msgs = " | ".join(QA.check_layout(s))
        self.assertIn("card", msgs)
        self.assertIn("اللوجو", msgs)
        self.assertIn("أزرار المشغل", msgs)

    def test_faded_scene_is_ignored_and_first_frame_needs_title(self):
        s = self.scene([blk("div:1/h1:0", "قديم", 140, 700, 800, 280, opacity=0.05),
                        blk("div:2/h1:0", "جديد", 140, 700, 800, 280)])
        self.assertEqual(QA.check_layout(s), [])
        first = self.scene([self.LOGO, blk("div:1/h1:0", "طفلك بيشد في أذنه؟", 140, 700, 800, 280, opacity=0.0),
                            blk("div:2", "طفلك بيشد في", 300, 1352, 480, 138, role="caption")], t=0)
        self.assertTrue(any("أول فريم" in m for m in QA.check_layout(first)))


@unittest.skipUnless(HAVE_FFMPEG, "ffmpeg not installed")
class Timing(unittest.TestCase):
    def setUp(self):
        self.d = tempfile.mkdtemp()

    def tearDown(self):
        shutil.rmtree(self.d)

    def ff(self, *a):
        subprocess.run(["ffmpeg", "-v", "error", "-y", *a], check=True)

    def voice(self, sec):
        p = os.path.join(self.d, "voice.wav")
        self.ff("-f", "lavfi", "-i", f"sine=f=220:d={sec}", p)
        return p

    def test_continuous_video_passes(self):
        v = os.path.join(self.d, "ok.mp4")
        self.ff("-f", "lavfi", "-i", "testsrc2=s=180x320:r=24:d=8", "-pix_fmt", "yuv420p", v)
        self.assertEqual(QA.check_timing(v, self.voice(8)), [])
        sheet = os.path.join(self.d, "sheet.png")
        QA.contact_sheet(v, sheet)
        self.assertTrue(os.path.getsize(sheet) > 1000)

    def test_looped_part_fails(self):
        clip, v = os.path.join(self.d, "clip.mp4"), os.path.join(self.d, "loop.mp4")
        self.ff("-f", "lavfi", "-i", "testsrc2=s=180x320:r=24:d=3", "-pix_fmt", "yuv420p", clip)
        self.ff("-stream_loop", "2", "-i", clip, "-t", "9", "-pix_fmt", "yuv420p", v)  # the classic «stretch to the voice» loop
        msgs = QA.check_timing(v, self.voice(9))
        self.assertTrue(any("بيتعاد" in m for m in msgs), msgs)

    def test_longer_than_voice_and_empty_first_frame_fail(self):
        v = os.path.join(self.d, "late.mp4")
        self.ff("-f", "lavfi", "-i", "color=c=0x1f4fd8:s=180x320:r=24:d=1", "-f", "lavfi", "-i", "testsrc2=s=180x320:r=24:d=7",
                "-filter_complex", "[0:v][1:v]concat=n=2:v=1[v]", "-map", "[v]", "-pix_fmt", "yuv420p", v)
        msgs = QA.check_timing(v, self.voice(5), ending=0)
        self.assertTrue(any("أطول من الصوت" in m for m in msgs), msgs)
        self.assertTrue(any("أول فريم" in m for m in msgs), msgs)


class Cli(unittest.TestCase):
    def test_exit_codes(self):
        d = tempfile.mkdtemp()
        try:
            a = photo(1920, 1080); p = os.path.join(d, "c.png"); save_png(a, p)
            self.assertEqual(QA.main(["--brand", "sono", "--cover", p]), 0)
            a[:200] = 0; save_png(a, p)
            self.assertEqual(QA.main(["--brand", "sono", "--cover", p]), 3)
        finally:
            shutil.rmtree(d)


if __name__ == "__main__":
    unittest.main()
