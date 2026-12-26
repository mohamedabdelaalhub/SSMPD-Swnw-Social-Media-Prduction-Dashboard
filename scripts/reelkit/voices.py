"""Voice generation (owner 2026-12-19, refined 2026-12-19 evening): EVERY script is sent to Instinct FIRST (a human voice-over, one job per
speaker, by e-mail through the gateway). ElevenLabs stays only as the fallback when Instinct refused / was unreachable / gave no mp3
within 60 min of the request ("نجرب انستنكت فترة نشوفه بيستجيب ولا لا"). Estimated timing is kept for --dry only."""
import json, os, subprocess, base64, tempfile, math

VOICES = {  # name -> ElevenLabs voice id (see docs/character-library/voices.json)
    "narrator": "VXERCtS1keFWRMOi7czu", "doctor_male": "DWMVT5WflKt0P8OPpIrY", "male_2": "LXrTqFIgiubkrMkwvOUr",
    "woman_1": "L10lEremDiJfPicq5CPh", "woman_2": "L10lEremDiJfPicq5CPh", "elder_man": "Jez3JdhBInQTvlAvDOWR"}
SETTINGS = {"stability": 0.5, "similarity_boost": 0.75, "style": 0, "speed": 1.0, "use_speaker_boost": True}

def quota():
    r = subprocess.run(["curl", "-s", "-m", "30", "https://api.elevenlabs.io/v1/user/subscription"], capture_output=True, text=True)
    try:
        d = json.loads(r.stdout); return d["character_limit"] - d["character_count"]
    except Exception:
        return None

GATEWAY = os.environ.get("SWNW_GATEWAY", "https://api.swnwclinics.com/functions/v1/claude-automation")

def speak_gateway(voice, text, out_mp3):
    """Same result as speak(), through the gateway op=tts (needs ~/.swnw-run-token; used when the environment has no ElevenLabs secret).
    Needs the gateway version that accepts voice + timestamps (supabase/functions/claude-automation)."""
    try:
        tok = open(os.path.expanduser("~/.swnw-run-token")).read().strip()
        body = json.dumps({"text": text, "voice": voice if voice in VOICES else "narrator", "timestamps": True, "stability": SETTINGS["stability"], "style": SETTINGS["style"], "speed": SETTINGS["speed"]}, ensure_ascii=False)
        r = subprocess.run(["curl", "-s", "-m", "180", "-A", "claude-task", "-X", "POST", GATEWAY + "?op=tts", "-H", "X-Run-Token: " + tok,
                            "-H", "Content-Type: application/json", "--data-binary", body], capture_output=True, text=True)
        d = json.loads(r.stdout)
        if not d.get("ok") or not d.get("alignment"): return None
        open(out_mp3, "wb").write(base64.b64decode(d["audio_base64"]))
        a = d["alignment"]; st, en = a["start"], a["end"]
        if len(st) != len(text) and len(st) > 1:  # the gateway applied its pronunciation list: map back onto the original text by position
            import numpy as _np
            xs = _np.linspace(0, len(st) - 1, len(text))
            st = list(_np.interp(xs, range(len(st)), st)); en = list(_np.interp(xs, range(len(en)), en))
        return dict(chars=list(text), start=st, end=en)
    except Exception:
        return None

class VoFailed(Exception):
    """Neither Instinct nor the ElevenLabs fallback produced a voice: fix the script (or retry later)."""

# Instinct reads every character as a separate job: the gender decides the recording voice, the notes say who speaks.
CHAR_GENDER = {"narrator": "auto", "doctor_male": "male", "male_2": "male", "elder_man": "male", "woman_1": "female", "woman_2": "female", "elder_woman": "female"}
CHAR_NOTE = {"doctor_male": "دكتور", "male_2": "رجل بالغ", "elder_man": "راجل كبير في السن", "woman_1": "سيدة", "woman_2": "سيدة", "elder_woman": "ست كبيرة في السن"}

# Owner 2026-12-22 («نطلب من انستنكت صوت بوصف واضح للشخصية وعمرها ونوعيتها وكمان التون حماسي ولا هادي ولا عادي. نحط وصف دقيق وشامل للصوت المطلوب دايما»):
# EVERY Instinct request carries a precise voice description — who the character is, age, type of voice and the tone. DB limit for notes = 300 chars.
CHAR_PROFILE = {  # voice -> (الشخصية, العمر, نوع الصوت)
    "narrator":    ("راوي/معلّق الريل", "حوالي 30 سنة", "صوت واضح ودافي ومريح للسمع، لهجة مصرية بسيطة"),
    "doctor_male": ("دكتور", "حوالي 40 سنة", "صوت رجالي واثق ومطمئن، لهجة مصرية مهذبة"),
    "male_2":      ("رجل بالغ عادي", "حوالي 35 سنة", "صوت رجالي طبيعي من الشارع المصري"),
    "elder_man":   ("راجل كبير في السن", "حوالي 70 سنة", "صوت رجالي هادي فيه خبرة وحكمة، نفَس بطيء شوية"),
    "woman_1":     ("سيدة", "حوالي 35 سنة", "صوت حريمي دافي وطبيعي، لهجة مصرية، القاف واضحة"),
    "woman_2":     ("سيدة", "حوالي 35 سنة", "صوت حريمي دافي وطبيعي، لهجة مصرية، القاف واضحة"),
    "elder_woman": ("ست كبيرة في السن", "حوالي 65 سنة", "صوت حريمي حنين ودافي، لهجة مصرية، القاف واضحة"),
}
TONE = {"calm": "هادي ورايق", "moderate": "عادي وطبيعي", "energetic": "حماسي ومتحمس"}

def voice_brief(voice, energy, extra=""):
    """The detailed voice description sent to Instinct as `notes` (<= 300 chars): character, age, voice type, tone (+ the reel's own notes)."""
    who, age, kind = CHAR_PROFILE.get(voice) or (CHAR_NOTE.get(voice) or "المتكلم", "", "")
    parts = ["الشخصية: " + who, ("العمر: " + age) if age else "", ("الصوت: " + kind) if kind else "", "النبرة: " + TONE.get(energy, TONE["moderate"])]
    base = "، ".join(x for x in parts if x)
    extra = (extra or "").strip()
    return (base + ((" — " + extra) if extra else ""))[:300]

def speak(voice, text, out_mp3):
    """returns dict(chars=[...], start=[...], end=[...]). The script is ALWAYS asked from Instinct first (owner 2026-12-19). Only when
    Instinct refused it / is unreachable / gave no mp3 within 60 min does ElevenLabs (direct, then the gateway op=tts) read it.
    May raise VoPending (Instinct still coming, < 60 min: resume next run) or VoFailed (no voice from either)."""
    r = speak_instinct(text, out_mp3, voice=voice)
    if r: return r
    print("Instinct had no voice for", voice, "-> ElevenLabs fallback (the Instinct job was requested first)")
    r = speak_direct(voice, text, out_mp3) or speak_gateway(voice, text, out_mp3)
    if r: return r
    raise VoFailed("no voice for %s (Instinct and ElevenLabs both failed)" % voice)

# ---------------------------------------------------------------- Instinct narrator (owner 2026-11-22)
# The gateway queues the script (?op=vo_submit) for the voice-over worker on swnw-vps, which e-mails Instinct and stores
# the MP3 (?op=vo_fetch). voice "auto" alternates male/female reel by reel. Storyboard meta.vo overrides these
# (e.g. {"energy": "energetic"}); RK_NARRATOR=elevenlabs switches Instinct off for a run.
# Owner 2026-12-08: Instinct often needs 25-30 min or more, so the fallback waits 60 min ("timeout", counted from the request).
# A run does not sit through the 60 min: it polls for "wait" seconds (RK_VO_WAIT, default 5 min), then raises VoPending —
# build.py saves OUT/vo_wait.json and exits 75 — and the next run resumes the SAME job (OUT/vo_jobs.json keeps id + asked_at).
# Only a job with no mp3 60 min after it was asked for (or timeout/failed/refused) falls back to ElevenLabs.
# RK_VO_WAIT=3600 = the old blocking behaviour (wait the whole 60 min in one run).
VO = {"engine": "instinct",  # owner 2026-12-19: always Instinct (RK_NARRATOR no longer switches it off)
       "voice": "auto", "energy": "moderate", "notes": "",
      "timeout": 60 * 60, "interval": 20, "wait": int(os.environ.get("RK_VO_WAIT") or 5 * 60)}
_instinct_tried = set()  # (kept for old callers; unused since 2026-12-19: there is no fallback to protect)
JOBS = {}  # sha1(narrator text) -> {"job_id", "asked_at" (epoch s)} (OUT/vo_jobs.json: `build.py --vo-submit` asks early, the build
           # and the next run reuse it). An old file with a bare job id string still works (asked_at unknown: the server's 60 min decide).
JOBS_FILE = None

class VoPending(Exception):
    """The Instinct take is not ready yet and the 60 minutes are not over: leave the item waiting, no fallback, resume next run."""
    def __init__(self, job_id, asked_at, waited):
        super().__init__(job_id); self.job_id, self.asked_at, self.waited = job_id, asked_at, waited

def _key(text, voice="narrator"):
    """narrator keeps the old key (a job already running resumes); a character is keyed by name too (same line, other voice = other job)."""
    return __import__("hashlib").sha1((text if voice in (None, "narrator") else voice + "|" + text).encode()).hexdigest()
def job_entry(v):
    """vo_jobs.json value (new dict or old bare id) -> (job_id, asked_at or None)."""
    if isinstance(v, dict): return v.get("job_id"), v.get("asked_at")
    return (v or None), None
def load_jobs(path):
    global JOBS_FILE; JOBS_FILE = path
    try: JOBS.update(json.load(open(path)))
    except Exception: pass
def _save_jobs():
    if JOBS_FILE: json.dump(JOBS, open(JOBS_FILE, "w"), indent=1)

def submit_instinct(text, http=None, clock=None, voice="narrator"):
    """-> job id (reused if this exact text was already asked for), or None. Saves {job_id, asked_at} in OUT/vo_jobs.json."""
    http = http or _gw; clock = clock or __import__("time").time
    job, _ = job_entry(JOBS.get(_key(text, voice)))
    if job: return job
    gender = CHAR_GENDER.get(voice, "auto")
    notes = voice_brief(voice, VO["energy"], VO["notes"])
    code, _, d = http("vo_submit", "", {"script": text, "voice": VO["voice"] if gender == "auto" else gender, "energy": VO["energy"], "notes": notes})
    if code != 200 or not d or not d.get("ok"):
        print("Instinct vo_submit refused:", (d or {}).get("error") or code); return None
    JOBS[_key(text, voice)] = {"job_id": d["job_id"], "asked_at": clock()}; _save_jobs(); return d["job_id"]

def vo_status(job, http=None):
    """-> {status, voice, clips:[{url, source, kind?, id?}]} — clips = Instinct's suggested shots (optional ideas)."""
    code, _, d = (http or _gw)("vo_status", "&job_id=" + job, {})
    return d if code == 200 and d else {"status": "error", "code": code}

LAST_VO = {}  # what Instinct answered for the last take: {"job_id", "voice", "energy"} (for the run report)

def _gw(op, query="", body=None, out_path=None):
    """gateway call -> (http_status, content_type, parsed JSON or None). With out_path the body is saved there."""
    tok = open(os.path.expanduser("~/.swnw-run-token")).read().strip()
    fd, tmp = tempfile.mkstemp(); os.close(fd); hdr = tmp + ".h"
    try:
        cmd = ["curl", "-s", "-m", "120", "-A", "claude-task", "-X", "POST", GATEWAY + "?op=" + op + query, "-H", "X-Run-Token: " + tok,
               "-H", "Content-Type: application/json", "--data-binary", json.dumps(body or {}, ensure_ascii=False), "-o", tmp, "-D", hdr,
               "-w", "%{http_code} %{content_type}"]
        r = subprocess.run(cmd, capture_output=True, text=True)
        code, _, ctype = (r.stdout or "0 ").partition(" ")
        if out_path and ctype.startswith("audio/"):
            import re as _re
            m = _re.search(r"(?im)^x-vo-voice:\s*(\w+)", open(hdr, errors="ignore").read() if os.path.exists(hdr) else "")
            os.replace(tmp, out_path); return int(code or 0), ctype, {"voice": m.group(1) if m else None}
        try: d = json.load(open(tmp))
        except Exception: d = None
        return int(code or 0), ctype, d
    finally:
        for f in (tmp, hdr):
            if os.path.exists(f): os.remove(f)

def speak_instinct(text, out_mp3, http=None, sleep=None, clock=None, voice="narrator"):
    """Instinct take -> timing dict. Raises VoPending when this run's wait (VO["wait"]) is over but the take is still coming
    (resume next run). A job Instinct never answered (server "timeout"/"failed", or 60 min with no MP3) is dropped and None is
    returned so the caller uses the ElevenLabs fallback; None also when Instinct refuses the script or cannot be reached."""
    http = http or _gw; sleep = sleep or __import__("time").sleep; clock = clock or __import__("time").time
    k = _key(text, voice)
    try:
        for attempt in range(1):  # one Instinct job per run; no mp3 after 60 min -> None -> ElevenLabs fallback
            job = submit_instinct(text, http, clock, voice)
            if not job: return None
            t0 = clock(); asked = job_entry(JOBS.get(k))[1]
            if asked is None: asked = t0  # old vo_jobs.json without asked_at: the server's own 60 min still answer "timeout"
            print("Instinct job", job, voice, "energy", VO["energy"], "asked", int((t0 - asked) // 60), "min ago")
            expired = False
            while clock() - asked < VO["timeout"]:
                if clock() - t0 >= VO["wait"]:
                    print("Instinct job", job, "still coming after", int((clock() - asked) // 60), "min: VO pending (no fallback)")
                    raise VoPending(job, asked, int(clock() - t0))
                sleep(VO["interval"])
                code, ctype, d = http("vo_fetch", "&job_id=" + job, {}, out_mp3)
                if code == 200 and ctype.startswith("audio/"):
                    v = (d or {}).get("voice"); LAST_VO.update(job_id=job, voice=v, energy=VO["energy"])
                    print("Instinct take ready:", voice, {"male": "رجالي", "female": "حريمي"}.get(v, v or "?"), VO["energy"], "after", int(clock() - t0), "s")
                    return instinct_timing(text, out_mp3)
                st = (d or {}).get("status")
                if st in ("timeout", "failed") or code in (401, 404):
                    print("Instinct job", job, st or code, (d or {}).get("error") or ""); expired = True; break
            else:
                print("Instinct job", job, "no voice within", VO["timeout"] // 60, "min"); expired = True
            if expired:
                JOBS.pop(k, None); _save_jobs()  # ask again (a new job) instead of another voice
        return None
    except VoPending:
        raise
    except Exception as e:
        print("Instinct error:", type(e).__name__); return None

def _probe(mp3):
    """-> (duration seconds, [(silence_start, silence_end), ...]) of the take."""
    dur = float(subprocess.run(["ffprobe", "-v", "error", "-show_entries", "format=duration", "-of", "csv=p=0", mp3],
                               capture_output=True, text=True).stdout.strip() or 0)
    err = subprocess.run(["ffmpeg", "-v", "info", "-i", mp3, "-af", "silencedetect=noise=-35dB:d=0.25", "-f", "null", "-"],
                         capture_output=True, text=True).stderr
    import re as _re
    ss = [float(x) for x in _re.findall(r"silence_start: ([\d.]+)", err)]; se = [float(x) for x in _re.findall(r"silence_end: ([\d.]+)", err)]
    sil = [(a, se[i] if i < len(se) else dur) for i, a in enumerate(ss)]
    return dur, sil

def instinct_timing(text, mp3):
    dur, sil = _probe(mp3)
    return align_to_audio(text, dur, sil) if dur > 0 else None

def align_to_audio(text, dur, silences):
    """Character timing for a take that came without timestamps: the estimate() shape is fitted to the real audio.
    Lines are joined with a blank line ("\n\n"); when the take has a pause for every line break, each line is pinned
    between its pauses, otherwise the whole text is stretched over the speech."""
    est = estimate(text); n = len(text)
    s0, s1 = 0.0, dur
    sil = sorted(silences)
    if sil and sil[0][0] <= 0.05: s0 = sil[0][1]; sil = sil[1:]
    if sil and sil[-1][1] >= dur - 0.05: s1 = sil[-1][0]; sil = sil[:-1]
    segs, a = [], 0
    while True:
        b = text.find("\n\n", a)
        if b < 0: segs.append((a, n)); break
        segs.append((a, b)); a = b + 2
    gaps = sorted(sorted([x for x in sil if x[1] - x[0] >= 0.25], key=lambda x: x[0] - x[1])[:len(segs) - 1])
    if len(segs) > 1 and len(gaps) == len(segs) - 1:
        spans = [(s0 if k == 0 else gaps[k - 1][1], s1 if k == len(segs) - 1 else gaps[k][0]) for k in range(len(segs))]
    else:
        segs, spans = [(0, n)], [(s0, s1)]
    st, en = [None] * n, [None] * n
    for (a, b), (ta, tb) in zip(segs, spans):
        if b <= a: continue
        ea, eb = est["start"][a], est["end"][b - 1]; k = (tb - ta) / max(eb - ea, 1e-6)
        for i in range(a, b): st[i] = ta + (est["start"][i] - ea) * k; en[i] = ta + (est["end"][i] - ea) * k
    last = s0
    for i in range(n):  # the blank-line characters sit inside the pause between two lines
        if st[i] is None:
            nxt = next((st[j] for j in range(i + 1, n) if st[j] is not None), last)
            st[i] = last; en[i] = nxt
        last = en[i]
    return dict(chars=list(text), start=st, end=en, source="instinct")

def speak_direct(voice, text, out_mp3):
    vid = VOICES.get(voice, voice)
    body = json.dumps({"text": text, "model_id": "eleven_multilingual_v2", "voice_settings": SETTINGS}, ensure_ascii=False)
    r = subprocess.run(["curl", "-s", "-m", "180", "-X", "POST", f"https://api.elevenlabs.io/v1/text-to-speech/{vid}/with-timestamps?output_format=mp3_44100_128",
                        "-H", "Content-Type: application/json", "--data-binary", body], capture_output=True, text=True)
    try:
        d = json.loads(r.stdout)
        open(out_mp3, "wb").write(base64.b64decode(d["audio_base64"]))
        a = d.get("alignment") or d.get("normalized_alignment")
        return dict(chars=a["characters"], start=a["character_start_times_seconds"], end=a["character_end_times_seconds"])
    except Exception as e:
        return None

def estimate(text):
    """dry timing: ~0.068 s per char + pause per punctuation, same structure as speak()"""
    t = 0.2; st, en = [], []
    for ch in text:
        dur = 0.068 if ch not in " \n" else 0.03
        if ch in ".،,؟?!": dur = 0.28
        if ch == "\n": dur = 0.12
        st.append(t); t += dur; en.append(t)
    return dict(chars=list(text), start=st, end=en)
