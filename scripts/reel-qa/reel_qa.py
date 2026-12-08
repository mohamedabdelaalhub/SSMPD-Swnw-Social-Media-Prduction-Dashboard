#!/usr/bin/env python3
"""Reel QA gate — run it BEFORE ?op=upload_video / ?op=upload_cover (owner complaint 2026-12-08 on the Swnw reel
«وجع الأذن عند طفلك؟ إمتى تقلقي»: cover not reaching the top edge, a non-brand font, a part of the video playing again,
cards and text on top of each other). Any failure = DO NOT UPLOAD; fix and re-render.

  python3 scripts/reel-qa/reel_qa.py --brand sono|dina \
      [--video final.mp4 --voice voice.wav|.mp3 [--ending SECONDS]]   (ج) no repeated part, length follows the voice
      [--cover reel-cover.png]                                         (أ) cover full-bleed, no empty band
      [--probe scenes.json] [--cover-probe cover.json]                 (ب) brand fonts only  (د) nothing on top of each other
      [--sheet contact.png]                                            contact sheet of the video (12 frames) + cover

--probe / --cover-probe = {"samples":[SwnwReelQA.probe(t), ...]} collected with scripts/reel-qa/probe.js in the page you
screenshot. --ending = seconds after the voice (contact card + outro); default: read from the gaps, see check_timing.
Exit 0 = pass, 3 = fail (reasons printed in Egyptian Arabic, one per line), 2 = bad arguments / unreadable input.
"""
import argparse, json, os, subprocess, sys

import numpy as np

BRAND_FONTS = {
    # Swnw: BigVesta Arabic (headlines + body) and Hiragino Kaku (numbers / English / small text) — docs/claude-content-style.md
    "sono": {"bigvesta arabic", "bigvesta arabic beta", "bv", "swnwcap", "hiragino kaku", "hiragino"},
    # Dr. Dina: Tajawal only
    "dina": {"tajawal", "dinacap"},
}
LOGO_ROLE, CAPTION_ROLE = "logo", "caption"
BOTTOM_SAFE = 300  # player controls (swnw-reel-scenes §1)


# ---------------------------------------------------------------- (أ) cover
def _load_rgb(path):
    from PIL import Image
    im = Image.open(path).convert("RGB")
    return np.asarray(im, dtype=np.float32)


def flat_run(lines):
    """How many leading lines (rows or columns, outermost first) are one flat colour (an empty band)."""
    n = 0
    first = None
    for ln in lines:
        if ln.std(axis=0).max() > 4.0:
            break
        mean = ln.mean(axis=0)
        if first is None:
            first = mean
        elif np.abs(mean - first).max() > 6.0:
            break
        n += 1
    return n


def check_cover(path, band_px=6):
    out = []
    a = _load_rgb(path)
    h, w = a.shape[:2]
    if (w, h) != (1080, 1920):
        out.append(f"الغلاف مقاسه {w}×{h} — لازم 1080×1920 بالظبط (لو اتصغّر أو اتمطّ المنصة بتقصّه أو بتحط شريط).")
    top = flat_run([a[y] for y in range(min(h, 400))])
    left = flat_run([a[:, x] for x in range(min(w, 300))])
    right = flat_run([a[:, w - 1 - x] for x in range(min(w, 300))])
    if top > band_px:
        out.append(f"الغلاف: فيه شريط فاضي فوق ارتفاعه {top}px — الصورة لازم توصل لحد الحافة اللي فوق (full-bleed).")
    if left > band_px or right > band_px:
        out.append(f"الغلاف: فيه شريط فاضي على الجنب (يمين {right}px / شمال {left}px) — الصورة لازم تملا العرض كله.")
    # the photo must really be there: the upper part of the approved cover is a photo, not a flat colour
    upper = a[: int(h * 0.55)]
    if upper.reshape(-1, 3).std(axis=0).max() < 12.0:
        out.append("الغلاف: الجزء اللي فوق لون واحد من غير صورة — الصورة مااتحمّلتش (المسار غلط أو اللينك مقفول).")
    return out


# ---------------------------------------------------------------- (ب) fonts
def _samples(probe):
    if isinstance(probe, dict) and "samples" in probe:
        return probe["samples"] or []
    if isinstance(probe, list):
        return probe
    return [probe]


def check_fonts(probe, brand, where="المشاهد"):
    allowed = BRAND_FONTS[brand]
    bad, notloaded = {}, {}
    for s in _samples(probe):
        status = {}
        for f in s.get("faces") or []:
            fam = str(f.get("family", "")).strip().lower()
            status.setdefault(fam, set()).add(f.get("status"))
        for u in s.get("used") or []:
            fam = str(u.get("family", "")).strip()
            key = fam.lower()
            if key not in allowed:
                bad.setdefault(fam, u.get("sample", ""))
            elif "loaded" not in status.get(key, set()):
                notloaded.setdefault(fam, u.get("sample", ""))
    out = []
    for fam, sample in bad.items():
        out.append(f"{where}: خط «{fam}» مش خط الهوية ({'BigVesta/Hiragino' if brand == 'sono' else 'Tajawal'}) — مثال: «{sample}».")
    for fam, sample in notloaded.items():
        out.append(f"{where}: خط «{fam}» متعرّف بس ماتحمّلش (المتصفح رسم بخط بديل) — مثال: «{sample}».")
    return out


# ---------------------------------------------------------------- (د) layout
def _inter(a, b):
    x0, y0 = max(a["x"], b["x"]), max(a["y"], b["y"])
    x1, y1 = min(a["x"] + a["w"], b["x"] + b["w"]), min(a["y"] + a["h"], b["y"] + b["h"])
    return max(0, x1 - x0) * max(0, y1 - y0)


def _related(a, b):
    pa, pb = a["path"], b["path"]
    return pa == pb or pb.startswith(pa + "/") or pa.startswith(pb + "/")


def check_layout(probe, scenes=True, where="المشاهد", min_opacity=0.35, min_share=0.08):
    out, seen = [], set()
    for s in _samples(probe):
        W, H = s.get("width", 1080), s.get("height", 1920)
        t = s.get("t")
        tag = f"{where} (ث {t / 1000:.1f})" if isinstance(t, (int, float)) else where
        allb = s.get("blocks") or []
        if scenes and t == 0 and not any(b["kind"] == "text" and b.get("role") not in (CAPTION_ROLE, LOGO_ROLE) and b.get("opacity", 1) >= 0.9
                                         for b in allb):
            out.append(f"{tag}: أول فريم مافيهوش عنوان ظاهر كامل (بس الكابشن) — المشهد الأول يظهر من ث 0 من غير fade-in.")
        blocks = [b for b in allb if b.get("opacity", 1) >= min_opacity]
        logos = [b for b in blocks if b.get("role") == LOGO_ROLE]
        content = [b for b in blocks if b.get("role") != LOGO_ROLE]
        for i in range(len(content)):
            a = content[i]
            # out of the canvas = cut
            if a["kind"] == "text" and (a["x"] < -1 or a["y"] < -1 or a["x"] + a["w"] > W + 1 or a["y"] + a["h"] > H + 1):
                k = ("cut", a["path"])
                if k not in seen:
                    seen.add(k); out.append(f"{tag}: الكلام «{a['text']}» طالع برّه الشاشة (مقصوص).")
            if scenes and a.get("role") != CAPTION_ROLE and a["kind"] in ("text", "card") and a["y"] + a["h"] > H - BOTTOM_SAFE:
                k = ("bottom", a["path"])
                if k not in seen:
                    seen.add(k); out.append(f"{tag}: «{a['text'] or a['role']}» نازل في آخر {BOTTOM_SAFE}px (مكان أزرار المشغل).")
            for lg in logos:
                if _inter(a, lg) > 0 and not _related(a, lg):
                    k = ("logo", a["path"])
                    if k not in seen:
                        seen.add(k); out.append(f"{tag}: «{a['text'] or a['role']}» راكب على اللوجو.")
            for j in range(i + 1, len(content)):
                b = content[j]
                if _related(a, b):  # text inside its own card is fine; card on card / text on another card is not
                    continue
                area = _inter(a, b)
                if area <= 0:
                    continue
                share = area / max(1, min(a["w"] * a["h"], b["w"] * b["h"]))
                if share < min_share:
                    continue
                k = ("ov",) + tuple(sorted((a["path"], b["path"])))
                if k in seen:
                    continue
                seen.add(k)
                out.append(f"{tag}: «{a['text'] or a['role']}» راكب على «{b['text'] or b['role']}» ({int(share * 100)}%).")
    return out


# ---------------------------------------------------------------- (ج) timing + repeated part
def duration(path):
    r = subprocess.run(["ffprobe", "-v", "error", "-show_entries", "format=duration", "-of", "default=nw=1:nk=1", path],
                       capture_output=True, text=True)
    try:
        return float(r.stdout.strip())
    except ValueError:
        raise SystemExit(f"reel_qa: can't read the duration of {path}: {r.stderr.strip()[-300:]}")


def frames(path, fps=4, size=(36, 64)):
    w, h = size
    r = subprocess.run(["ffmpeg", "-v", "error", "-i", path, "-vf", f"fps={fps},scale={w}:{h},format=gray", "-f", "rawvideo", "-"],
                       capture_output=True)
    if r.returncode != 0:
        raise SystemExit(f"reel_qa: can't decode {path}: {r.stderr.decode(errors='ignore')[-300:]}")
    a = np.frombuffer(r.stdout, dtype=np.uint8)
    n = a.size // (w * h)
    return a[: n * w * h].reshape(n, h, w).astype(np.float32)


def repeated_runs(f, fps=4, min_sec=2.0, min_lag_sec=2.0, same=4.0, moving=3.0):
    """Runs where the video shows the same MOVING footage again later (a loop / a re-used part).
    f: frames (n,h,w). Returns [(start_a, start_b, seconds)]. A still card held on screen is not a repeat (needs motion)."""
    n = len(f)
    if n < 2:
        return []
    flat = f.reshape(n, -1)
    motion = np.abs(np.diff(flat, axis=0)).mean(axis=1)  # motion[i] = change from frame i to i+1
    need = int(round(min_sec * fps))
    found, covered = [], np.zeros(n, dtype=bool)
    for lag in range(int(round(min_lag_sec * fps)), n - need + 1):
        d = np.abs(flat[:-lag] - flat[lag:]).mean(axis=1)  # d[i] = frame i vs frame i+lag
        ok = d < same
        i = 0
        while i < len(ok):
            if not ok[i]:
                i += 1
                continue
            j = i
            while j < len(ok) and ok[j]:
                j += 1
            if j - i >= need and not covered[i + lag]:
                mv = motion[i:j - 1].mean() if j - 1 > i else 0.0
                if mv >= moving:
                    found.append((i / fps, (i + lag) / fps, (j - i) / fps))
                    covered[i + lag:j + lag] = True
            i = j
    return found


def edge_density(fr):
    gx = np.abs(np.diff(fr, axis=1)).mean()
    gy = np.abs(np.diff(fr, axis=0)).mean()
    return float(gx + gy)


def check_first_frame(f, fps=4):
    """Facebook (no cover_url is sent there) and other players may show frame 0 as the thumbnail. The 2026-12-08 reel's
    frame 0 was the empty blue background + one caption (the hook title was still fading in). Fail when the picture at
    1 s holds clearly more than frame 0 (the first scene fades in)."""
    k = int(round(fps))
    if len(f) <= k:
        return []
    body = f[:, int(f.shape[1] * 0.12):, :]  # skip the logo strip at the top
    e0, e1 = edge_density(body[0]), edge_density(body[k])
    if np.abs(body[0] - body[k]).mean() > 6.0 and e0 < 0.8 * e1:
        return ["أول فريم في الفيديو ناقص (المشهد الأول لسه بيظهر بـfade-in) — فيسبوك وغيره ممكن ياخدوه غلاف. "
                "المشهد الأول لازم يبقى ظاهر كامل من ث 0."]
    return []


def check_timing(video, voice, ending=None, fps=4):
    out = []
    vd, ad = duration(video), duration(voice)
    if ending is not None:
        content = vd - ending
        if content < ad - 0.5:
            out.append(f"الفيديو أقصر من الصوت: المحتوى {content:.1f}ث والصوت {ad:.1f}ث — الصوت هيتقص.")
        elif content > ad + 1.5:
            out.append(f"المحتوى {content:.1f}ث أطول من الصوت {ad:.1f}ث بـ{content - ad:.1f}ث — ده اللي بيخلّي جزء يتعاد/يتمطّ. "
                       "اعمل المشاهد على قد الصوت، وممنوع -stream_loop أو loop عشان تكمّل المدة.")
    elif vd < ad - 0.5:
        out.append(f"الفيديو ({vd:.1f}ث) أقصر من الصوت ({ad:.1f}ث).")
    fr = frames(video, fps)
    out += check_first_frame(fr, fps)
    for a, b, s in repeated_runs(fr, fps):
        out.append(f"فيه جزء بيتعاد: من ث {a:.1f} بيتكرر تاني عند ث {b:.1f} لمدة {s:.1f}ث (loop). "
                   "كل مشهد لازم يبقى لقطة جديدة — ممنوع تكرار نفس الكليب أو -stream_loop.")
    return out


# ---------------------------------------------------------------- contact sheet
def contact_sheet(video, out_png, cover=None, n=12):
    from PIL import Image
    vd = duration(video)
    tw, th = 216, 384
    tiles = []
    for k in range(n):
        t = vd * (k + 0.5) / n
        r = subprocess.run(["ffmpeg", "-v", "error", "-ss", f"{t:.2f}", "-i", video, "-frames:v", "1", "-vf", f"scale={tw}:{th}",
                            "-f", "rawvideo", "-pix_fmt", "rgb24", "-"], capture_output=True)
        if len(r.stdout) == tw * th * 3:
            tiles.append(Image.frombytes("RGB", (tw, th), r.stdout))
    if cover:
        tiles.append(Image.open(cover).convert("RGB").resize((tw, th)))
    cols = 7
    rows = (len(tiles) + cols - 1) // cols
    sheet = Image.new("RGB", (cols * (tw + 8) + 8, rows * (th + 8) + 8), (40, 40, 40))
    for i, im in enumerate(tiles):
        sheet.paste(im, (8 + (i % cols) * (tw + 8), 8 + (i // cols) * (th + 8)))
    sheet.save(out_png)
    return out_png


def main(argv=None):
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--brand", choices=sorted(BRAND_FONTS), required=True)
    ap.add_argument("--video"); ap.add_argument("--voice"); ap.add_argument("--ending", type=float)
    ap.add_argument("--cover"); ap.add_argument("--probe"); ap.add_argument("--cover-probe"); ap.add_argument("--sheet")
    a = ap.parse_args(argv)
    if not any([a.video, a.cover, a.probe, a.cover_probe]):
        ap.error("nothing to check")
    if a.video and not a.voice:
        ap.error("--video needs --voice (the narrator audio) to check the length and loops")
    problems = []
    if a.cover:
        problems += check_cover(a.cover)
    if a.cover_probe:
        cp = json.load(open(a.cover_probe, encoding="utf-8"))
        problems += check_fonts(cp, a.brand, "الغلاف") + check_layout(cp, scenes=False, where="الغلاف")
    if a.probe:
        sp = json.load(open(a.probe, encoding="utf-8"))
        problems += check_fonts(sp, a.brand) + check_layout(sp)
    if a.video:
        problems += check_timing(a.video, a.voice, a.ending)
        if a.sheet:
            contact_sheet(a.video, a.sheet, a.cover)
    if problems:
        print("REEL QA: FAIL — ماترفعش الريل. صلّح ده وارندر تاني:")
        for p in problems:
            print(" - " + p)
        return 3
    print("REEL QA: PASS")
    return 0


if __name__ == "__main__":
    sys.exit(main())
