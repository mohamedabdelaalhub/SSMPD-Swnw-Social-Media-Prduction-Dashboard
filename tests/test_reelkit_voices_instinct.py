"""scripts/reelkit/voices.py: every script goes to Instinct FIRST; ElevenLabs only as the fallback after Instinct refused / 60 min without an mp3 (owner 2026-12-19; mocked gateway, no network)."""
import json, os, sys, unittest
sys.path.insert(0, os.path.join(os.path.dirname(__file__), "..", "scripts", "reelkit"))
import voices as V


class Clock:
    def __init__(self): self.t = 0.0
    def time(self): return self.t
    def sleep(self, s): self.t += s


def gateway(answers):
    """answers: list of (code, ctype, json) for vo_fetch calls; vo_submit always answers a job id."""
    calls = []
    def http(op, query="", body=None, out_path=None):
        calls.append((op, query, body))
        if op == "vo_submit": return 200, "application/json", {"ok": True, "job_id": "11111111-1111-4111-8111-111111111111"}
        code, ctype, d = answers.pop(0) if answers else (200, "application/json", {"ok": True, "status": "sent"})
        if ctype.startswith("audio/") and out_path:
            with open(out_path, "wb") as f: f.write(b"ID3fake")
            d = {"voice": "female"}
        return code, ctype, d
    return http, calls


class InstinctTests(unittest.TestCase):
    def setUp(self):
        V._instinct_tried.clear(); V.JOBS.clear(); V.JOBS_FILE = None; V.VO.update(engine="instinct", voice="auto", energy="moderate", notes="", timeout=3600, interval=20, wait=3600)  # wait = timeout: the blocking mode
        self.el = []
        V.speak_direct = lambda voice, text, out: (self.el.append(("direct", voice)) or None)
        V.speak_gateway = lambda voice, text, out: (self.el.append(("gateway", voice)) or {"chars": list(text), "start": [0] * len(text), "end": [0] * len(text), "source": "el"})
        V.instinct_timing = lambda text, mp3: {"chars": list(text), "start": [0] * len(text), "end": [1] * len(text), "source": "instinct"}
        self.out = os.path.join(os.environ.get("TMPDIR", "/tmp"), "vo_test.mp3")

    def run_speak(self, answers, voice="narrator", text="سُونُو معاك."):
        http, calls = gateway(answers); c = Clock()
        real = V.speak_instinct
        V.speak_instinct = lambda t, o, voice="narrator": real(t, o, http=http, sleep=c.sleep, clock=c.time, voice=voice)
        try: return V.speak(voice, text, self.out), calls, c
        finally: V.speak_instinct = real

    def test_done_returns_instinct_take(self):
        r, calls, c = self.run_speak([(200, "application/json", {"ok": True, "status": "queued"}), (200, "audio/mpeg", None)])
        self.assertEqual(r["source"], "instinct"); self.assertEqual(self.el, []); self.assertEqual(V.LAST_VO["voice"], "female")
        self.assertEqual(calls[0][0], "vo_submit"); self.assertEqual(calls[0][2]["voice"], "auto"); self.assertEqual(calls[0][2]["energy"], "moderate")
        self.assertEqual(c.t, 40)  # polled every 20 s

    def test_energy_from_storyboard(self):
        V.VO.update({"energy": "energetic"})
        r, calls, _ = self.run_speak([(200, "audio/mpeg", None)])
        self.assertEqual(calls[0][2]["energy"], "energetic")

    def test_still_coming_never_elevenlabs_before_60_min(self):
        V.VO.update(wait=300)
        with self.assertRaises(V.VoPending): self.run_speak([])  # always "sent": still coming after the short wait
        self.assertEqual(self.el, [])

    def test_server_timeout_or_failure_falls_back_to_elevenlabs_after_instinct_was_asked(self):
        for st in ("timeout", "failed"):
            V.JOBS.clear(); self.el.clear(); V.VO.update(wait=300)
            r, calls, _ = self.run_speak([(200, "application/json", {"ok": True, "status": st})])
            self.assertEqual(calls[0][0], "vo_submit", "Instinct is always asked first")
            self.assertEqual(r["source"], "el"); self.assertEqual(self.el[-1][0], "gateway")

    def test_submit_refused_falls_back_to_elevenlabs(self):
        def http(op, query="", body=None, out_path=None): return 400, "application/json", {"ok": False, "error": "vo: looks like a phone number"}
        real = V.speak_instinct; V.speak_instinct = lambda t, o, voice="narrator": real(t, o, http=http, sleep=lambda s: None, clock=lambda: 0, voice=voice)
        try: r = V.speak("narrator", "x", self.out)
        finally: V.speak_instinct = real
        self.assertEqual(r["source"], "el"); self.assertEqual(self.el[0][0], "direct")

    def test_both_failing_raises_failed(self):
        V.speak_gateway = lambda voice, text, out: None
        def http(op, query="", body=None, out_path=None): return 400, "application/json", {"ok": False}
        real = V.speak_instinct; V.speak_instinct = lambda t, o, voice="narrator": real(t, o, http=http, sleep=lambda s: None, clock=lambda: 0, voice=voice)
        try:
            with self.assertRaises(V.VoFailed): V.speak("narrator", "x", self.out)
        finally: V.speak_instinct = real

    def test_characters_go_to_instinct_with_their_gender(self):
        for ch, g in (("doctor_male", "male"), ("woman_1", "female"), ("elder_man", "male")):
            V.JOBS.clear()
            r, calls, _ = self.run_speak([(200, "audio/mpeg", None)], voice=ch)
            self.assertEqual(r["source"], "instinct"); self.assertEqual(self.el, [])
            self.assertEqual(calls[0][0], "vo_submit"); self.assertEqual(calls[0][2]["voice"], g); self.assertIn("الشخصية", calls[0][2]["notes"])

    def test_every_request_has_a_detailed_voice_brief(self):
        """owner 2026-12-22: character + age + voice type + tone (حماسي/هادي/عادي) in every Instinct request, within the 300-char DB limit."""
        for ch in V.CHAR_PROFILE:
            for en, tone in (("energetic", "حماسي"), ("calm", "هادي"), ("moderate", "عادي")):
                b = V.voice_brief(ch, en, "ملاحظة الريل")
                for k in ("الشخصية:", "العمر:", "الصوت:", "النبرة:"): self.assertIn(k, b)
                self.assertIn(tone, b); self.assertLessEqual(len(b), 300)
        V.JOBS.clear(); V.VO.update(energy="energetic")
        r, calls, _ = self.run_speak([(200, "audio/mpeg", None)], voice="doctor_male")
        self.assertIn("العمر:", calls[0][2]["notes"]); self.assertIn("حماسي", calls[0][2]["notes"])

    def test_same_line_other_character_is_another_job(self):
        self.assertNotEqual(V._key("x", "doctor_male"), V._key("x", "woman_1"))
        self.assertEqual(V._key("x", "narrator"), V._key("x"))

    def test_engine_switch_is_gone(self):
        V.VO["engine"] = "elevenlabs"  # nothing reads it any more
        r, calls, _ = self.run_speak([(200, "audio/mpeg", None)])
        self.assertEqual(r["source"], "instinct"); self.assertEqual(calls[0][0], "vo_submit")

    def test_early_submit_is_reused_by_the_build(self):
        import tempfile
        d = tempfile.mkdtemp(); V.load_jobs(os.path.join(d, "vo_jobs.json"))
        http, calls = gateway([])
        job = V.submit_instinct("سُونُو معاك.", http)
        self.assertEqual(json.load(open(os.path.join(d, "vo_jobs.json"))), {V._key("سُونُو معاك."): {"job_id": job, "asked_at": V.JOBS[V._key("سُونُو معاك.")]["asked_at"]}})
        self.assertEqual(V.submit_instinct("سُونُو معاك.", http), job); self.assertEqual(len(calls), 1, "asked once")
        r, calls2, _ = self.run_speak([(200, "audio/mpeg", None)])
        self.assertEqual([c[0] for c in calls2], ["vo_fetch"], "the build fetches the early job, no second submit")

    def test_status_shows_suggested_shots(self):
        clips = [{"url": "https://pixabay.com/videos/a-111/", "source": "pixabay", "kind": "video", "id": "111"}]
        st = V.vo_status("j", http=lambda op, q="", b=None, o=None: (200, "application/json", {"ok": True, "status": "sent", "clips": clips}))
        self.assertEqual(st["clips"], clips)
        self.assertEqual(V.vo_status("j", http=lambda *a, **k: (502, "", None))["status"], "error")

    def test_align_pins_lines_between_pauses(self):
        text = "سطر أول.\n\nسطر تاني طويل شوية."
        a = V.align_to_audio(text, 6.0, [(0.0, 0.4), (2.0, 2.6), (5.7, 6.0)])
        self.assertEqual(len(a["start"]), len(text))
        b = text.index("\n\n")
        self.assertAlmostEqual(a["start"][0], 0.4, places=3); self.assertAlmostEqual(a["end"][b - 1], 2.0, places=3)
        self.assertAlmostEqual(a["start"][b + 2], 2.6, places=3); self.assertAlmostEqual(a["end"][-1], 5.7, places=3)
        self.assertTrue(all(x <= y for x, y in zip(a["start"], a["start"][1:])))

    def test_align_without_pauses_stretches(self):
        text = "واحد.\n\nاتنين."
        a = V.align_to_audio(text, 4.0, [])
        self.assertAlmostEqual(a["start"][0], 0.0, places=3); self.assertAlmostEqual(a["end"][-1], 4.0, places=3)


JOB = "11111111-1111-4111-8111-111111111111"


class AsyncWaitTests(unittest.TestCase):
    """Owner 2026-12-08: the fallback waits 60 min from the request, but a run only polls a few minutes (VO["wait"]); a voice that
    is still coming raises VoPending (no ElevenLabs) and the next run resumes the same job from vo_jobs.json (id + asked_at).
    Fake clock: t = 0 is "now"; asked_at = -N*60 means the job was asked for N minutes ago by an earlier run."""
    def setUp(self):
        V._instinct_tried.clear(); V.JOBS.clear(); V.JOBS_FILE = None
        V.VO.update(engine="instinct", voice="auto", energy="moderate", notes="", timeout=3600, interval=20, wait=300)
        self.el = []
        self._saved = (V.speak_direct, V.speak_gateway, V.instinct_timing)
        V.speak_direct = lambda voice, text, out: (self.el.append(("direct", voice)) or None)
        V.speak_gateway = lambda voice, text, out: (self.el.append(("gateway", voice)) or {"chars": list(text), "start": [0] * len(text), "end": [0] * len(text), "source": "el"})
        V.instinct_timing = lambda text, mp3: {"chars": list(text), "start": [0] * len(text), "end": [1] * len(text), "source": "instinct"}
        self.out = os.path.join(os.environ.get("TMPDIR", "/tmp"), "vo_test_async.mp3")
        self.text = "سُونُو معاك."

    def tearDown(self):
        V.speak_direct, V.speak_gateway, V.instinct_timing = self._saved

    def asked(self, minutes_ago, legacy=False):
        """an earlier run already asked for this text (vo_jobs.json restored from the request's vo_wait)"""
        V.JOBS[V._key(self.text)] = JOB if legacy else {"job_id": JOB, "asked_at": -minutes_ago * 60.0}

    def run_speak(self, answers):
        http, calls = gateway(answers); c = Clock()
        real = V.speak_instinct
        V.speak_instinct = lambda t, o, voice="narrator": real(t, o, http=http, sleep=c.sleep, clock=c.time, voice=voice)
        try: return V.speak("narrator", self.text, self.out), calls, c
        finally: V.speak_instinct = real

    def test_pending_at_10_min_waits_without_fallback(self):
        self.asked(10)
        with self.assertRaises(V.VoPending) as e:
            self.run_speak([])  # always "sent"
        self.assertEqual(self.el, [], "no ElevenLabs call while Instinct still has time (< 60 min)")
        self.assertEqual(e.exception.job_id, JOB); self.assertEqual(e.exception.asked_at, -600.0)
        self.assertEqual(e.exception.waited, 300, "this run polled VO['wait'] = 5 min, not the whole hour")
        self.assertEqual(V.JOBS[V._key(self.text)]["job_id"], JOB, "the job is kept for the next run")

    def test_new_request_pending_after_the_short_wait(self):
        with self.assertRaises(V.VoPending) as e:
            self.run_speak([])
        self.assertEqual(self.el, []); self.assertEqual(e.exception.asked_at, 0.0); self.assertEqual(e.exception.waited, 300)

    def test_done_at_40_min_uses_the_instinct_take(self):
        self.asked(40)
        r, calls, c = self.run_speak([(200, "application/json", {"ok": True, "status": "sent"}), (200, "audio/mpeg", None)])
        self.assertEqual(r["source"], "instinct"); self.assertEqual(self.el, [])
        self.assertEqual([x[0] for x in calls], ["vo_fetch", "vo_fetch"], "resumed: no second vo_submit")
        self.assertEqual(c.t, 40)

    def test_61_min_expired_job_falls_back_to_elevenlabs(self):
        self.asked(61)
        r, calls, _ = self.run_speak([])
        self.assertEqual(r["source"], "el")
        self.assertNotIn(V._key(self.text), V.JOBS, "the dead job is dropped")

    def test_resume_at_70_min_falls_back_at_once(self):
        self.asked(70)
        r, calls, c = self.run_speak([])
        self.assertEqual(r["source"], "el"); self.assertEqual(c.t, 0)

    def test_server_timeout_falls_back(self):
        self.asked(20)
        r, _, _ = self.run_speak([(200, "application/json", {"ok": True, "status": "timeout"})])
        self.assertEqual(r["source"], "el")

    def test_old_vo_jobs_file_without_asked_at(self):
        self.asked(0, legacy=True)
        with self.assertRaises(V.VoPending) as e:
            self.run_speak([])
        self.assertEqual(e.exception.job_id, JOB); self.assertEqual(self.el, [])

    def test_defaults(self):
        import importlib
        os.environ.pop("RK_VO_WAIT", None); m = importlib.reload(V)
        self.assertEqual(m.VO["timeout"], 3600); self.assertEqual(m.VO["wait"], 300)
        os.environ["RK_VO_WAIT"] = "3600"
        try: self.assertEqual(importlib.reload(V).VO["wait"], 3600)
        finally: os.environ.pop("RK_VO_WAIT", None); importlib.reload(V)


if __name__ == "__main__":
    unittest.main()
