"""Tests for the bridge's mood rules, heartbeat and saved state.

Run with the bridge's own Python (it has pyserial):
    ~/.desk-buddy/venv/bin/python -m unittest discover -s tests -v
Nothing here touches the real board, speakers or ~/.desk-buddy: the bridge is pointed at a temp
folder and given fake device / focus / sound objects.
"""
import importlib.util, json, os, shutil, sys, tempfile, time, unittest
from unittest import mock

HOME = tempfile.mkdtemp(prefix="deskbuddy-test-")
os.environ["DESKBUDDY_HOME"] = HOME
_spec = importlib.util.spec_from_file_location(
    "buddy_bridge", os.path.join(os.path.dirname(__file__), "..", "tools", "buddy_bridge.py"))
bridge = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(bridge)

# a fixed moment at local noon, so "night" never kicks in by accident
NOON = time.mktime(time.struct_time((2026, 11, 11, 12, 0, 0, 0, 0, -1)))


class FakeDevice:
    connected = True
    def __init__(self): self.sent = []
    def send(self, cmd, quiet=False): self.sent.append(cmd); return True


class FakeFocus:
    front, code_session = False, None


class FakeSounds:
    def __init__(self): self.played = []
    def settings(self): return {}
    def play(self, moment, force=False): self.played.append(moment); return True
    def play_gag(self, event, force=False): self.played.append(event); return True


class Clock:
    """Stands in for time.time() inside the bridge."""
    def __init__(self, t): self.t = t
    def __call__(self): return self.t
    def advance(self, s): self.t += s


REAL_CALM = bridge.calm


class BridgeTest(unittest.TestCase):
    def setUp(self):
        for f in os.listdir(HOME):
            os.remove(os.path.join(HOME, f))
        self.clock = Clock(NOON)
        p = mock.patch.object(bridge.time, "time", self.clock)
        p.start(); self.addCleanup(p.stop)
        self.calm = False                  # these tests were written for the Lively pace; Calm has its own below
        c = mock.patch.object(bridge, "calm", lambda: self.calm)
        c.start(); self.addCleanup(c.stop)
        self.b = self.make()

    def make(self):
        return bridge.Buddy(dev=FakeDevice(), focus=FakeFocus(), sounds=FakeSounds(), start=False)

    def hook(self, ev, sid, **extra):
        self.b.hook({"hook_event_name": ev, "session_id": sid, "cwd": "/x", **extra})

    def mood(self):
        return self.b.mood()


class Calm(BridgeTest):
    """Calm (the default): a run of quick turns ends with one celebration; short turns don't celebrate at all."""
    def setUp(self):
        super().setUp()
        self.calm = True

    def turn(self, secs, gap=5):
        self.hook("UserPromptSubmit", "a"); self.clock.advance(secs); self.hook("Stop", "a"); self.clock.advance(gap)

    def test_quick_turns_dont_celebrate(self):
        self.turn(10, gap=0)
        self.assertNotEqual(self.mood(), "done")

    def test_a_run_of_quick_turns_celebrates_once_at_the_end(self):
        for _ in range(4):
            self.turn(15)                  # 4 turns, 5 s apart: one run of ~75 s
        self.clock.advance(-5)
        self.hook("UserPromptSubmit", "a"); self.clock.advance(5); self.hook("Stop", "a")
        self.assertEqual(self.mood(), "done")

    def test_idle_bits_are_minutes_apart(self):
        self.assertGreaterEqual(bridge.idle_every(), 240)
        self.assertGreaterEqual(bridge.fidget_every(), 15 * 60)

    def test_the_default_is_calm_and_lively_is_a_setting(self):
        with mock.patch.object(bridge, "read_config", lambda: {}):
            self.assertTrue(REAL_CALM())
        with mock.patch.object(bridge, "read_config", lambda: {"liveliness": "lively"}):
            self.assertFalse(REAL_CALM())


class MoodRules(BridgeTest):
    def test_idle_with_nothing_going_on(self):
        self.assertEqual(self.mood(), "idle")

    def test_working_after_a_prompt(self):
        self.hook("UserPromptSubmit", "a")
        self.assertEqual(self.mood(), "working")

    def test_needs_you_beats_working(self):
        self.hook("UserPromptSubmit", "a")
        self.hook("UserPromptSubmit", "b")
        self.hook("PermissionRequest", "b")
        self.assertEqual(self.mood(), "alert")
        c = self.b.counts_locked(self.clock())
        self.assertEqual((c["working"], c["alert"]), (1, 1))

    def test_question_tool_counts_as_needs_you(self):
        self.hook("PreToolUse", "a", tool_name="AskUserQuestion")
        self.assertEqual(self.mood(), "alert")

    def test_answering_goes_back_to_work(self):
        self.hook("PermissionRequest", "a")
        self.hook("PostToolUse", "a")
        self.assertEqual(self.mood(), "working")

    def test_finish_while_others_busy_is_a_short_celebration(self):
        self.hook("UserPromptSubmit", "a")
        self.hook("UserPromptSubmit", "b")
        self.hook("Stop", "b")
        self.assertEqual(self.mood(), "done")
        self.clock.advance(bridge.CELEBRATE_SECS + 0.1)
        self.assertEqual(self.mood(), "working")

    def test_finish_when_quiet_celebrates_longer_then_waits_to_be_seen(self):
        self.hook("UserPromptSubmit", "a")
        self.hook("Stop", "a")
        self.clock.advance(bridge.CELEBRATE_SECS + 0.1)
        self.assertEqual(self.mood(), "done")
        self.clock.advance(bridge.DONE_SECS)
        self.assertEqual(self.mood(), "awake")                 # finished but you haven't looked
        self.assertEqual(self.b.counts_locked(self.clock())["unseen"], 1)

    def test_next_prompt_marks_result_seen(self):
        self.hook("UserPromptSubmit", "a")
        self.hook("Stop", "a")
        self.clock.advance(bridge.DONE_SECS + 1)
        self.hook("UserPromptSubmit", "a")
        self.assertEqual(self.b.counts_locked(self.clock())["unseen"], 0)

    def test_unseen_mark_expires(self):
        self.hook("UserPromptSubmit", "a")
        self.hook("Stop", "a")
        self.clock.advance(bridge.UNSEEN_SECS + 1)
        self.assertEqual(self.mood(), "idle")

    def test_silent_working_session_goes_stale(self):
        self.hook("UserPromptSubmit", "a")
        self.clock.advance(bridge.STALE["working"] + 1)
        self.assertEqual(self.mood(), "idle")

    def test_session_end_forgets_it(self):
        self.hook("PermissionRequest", "a")
        self.hook("SessionEnd", "a")
        self.assertEqual(self.mood(), "idle")

    def test_failure_never_interrupts_needs_you(self):
        self.hook("PermissionRequest", "a")
        self.hook("PostToolUseFailure", "b")
        self.assertFalse(any(c.startswith("e oops") for c in self.b.dev.sent))

    def test_failure_while_working_plays_oops(self):
        self.hook("UserPromptSubmit", "a")
        self.hook("PostToolUseFailure", "a")
        self.assertIn("e oops", self.b.dev.sent)

    def test_tap_snoozes_needs_you_but_keeps_the_count(self):
        self.hook("PermissionRequest", "a")
        self.b.tapped()
        self.assertNotEqual(self.mood(), "alert")
        self.assertEqual(self.b.counts_locked(self.clock())["alert"], 1)
        self.clock.advance(bridge.TAP_SNOOZE + 1)
        self.assertEqual(self.mood(), "alert")

    def test_night(self):
        self.clock.t = NOON + 13 * 3600                         # 01:00
        self.assertEqual(self.mood(), "night")

    def test_night_is_midnight_to_eight(self):
        for hour, want in ((23, "idle"), (0, "night"), (7, "night"), (8, "idle")):
            self.clock.t = NOON + (hour - 12) % 24 * 3600 + 30 * 24 * 3600   # well after anything happened
            self.assertEqual(self.mood(), want, f"{hour}:00")

    def test_regular_sleep_for_a_few_minutes_before_night(self):
        self.clock.t = NOON + 13 * 3600                         # 01:00, busy
        self.hook("PermissionRequest", "a")
        self.assertEqual(self.mood(), "alert")
        self.hook("SessionEnd", "a")
        self.clock.advance(4 * 60)
        self.assertEqual(self.mood(), "idle")                   # just been up: plain sleep first
        self.clock.advance(2 * 60)
        self.assertEqual(self.mood(), "night")                  # then the blanket comes up


class MeetingPrep(BridgeTest):
    """While a meeting is coming up (or its alarm is ringing) the board is told "p 1", so a tap plays meeting prep."""
    def meeting_in(self, secs):
        with open(bridge.CONFIG_FILE, "w") as f:
            json.dump({"meeting_countdown": True}, f)
        self.addCleanup(lambda: os.path.exists(bridge.CONFIG_FILE) and os.remove(bridge.CONFIG_FILE))
        with open(bridge.MEETINGS_FILE, "w") as f:
            json.dump([{"start": self.clock() + secs, "title": "standup"}], f)

    def write_config(self, cfg):
        with open(bridge.CONFIG_FILE, "w") as f:
            json.dump(cfg, f)
        self.addCleanup(lambda: os.path.exists(bridge.CONFIG_FILE) and os.remove(bridge.CONFIG_FILE))

    def test_the_countdown_is_off_unless_switched_on(self):
        with open(bridge.MEETINGS_FILE, "w") as f:
            json.dump([{"start": self.clock() + 120, "title": "standup"}], f)
        self.write_config({})
        self.assertIsNone(self.b.next_meeting(self.clock()))
        self.write_config({"calendar_ics": "https://example.com/x.ics"})      # the original setup: on
        self.assertIsNotNone(self.b.next_meeting(self.clock()))
        self.write_config({"calendar_ics": "https://example.com/x.ics", "meeting_countdown": False})
        self.assertIsNone(self.b.next_meeting(self.clock()))

    def prep_flags(self):
        return [c for c in self.b.dev.sent if c.startswith("p ")]

    def test_no_meeting_means_no_prep(self):
        self.b.update()
        self.assertEqual(self.prep_flags(), ["p 0"])

    def test_countdown_turns_prep_on_then_off_after_the_alarm(self):
        self.meeting_in(30 * 60)
        self.b.update()
        self.clock.advance(21 * 60); self.b.update()              # 9 minutes to go: countdown
        self.clock.advance(9 * 60 + 10); self.b.update()           # alarm ringing
        self.clock.advance(60); self.b.update()                    # alarm window over
        self.assertEqual(self.prep_flags(), ["p 0", "p 1", "p 0"])

    def test_resend_repeats_the_prep_flag(self):
        self.meeting_in(5 * 60)
        self.b.update(); self.b.dev.sent.clear()
        self.b.resend()
        self.assertIn("p 1", self.b.dev.sent)


class PlayOnRequest(BridgeTest):
    def test_named_gag_plays_and_mood_is_reasserted_after(self):
        self.assertTrue(self.b.play("Disco\n"))
        self.assertEqual(self.b.dev.sent[-1], "e tap_disco")
        self.assertGreater(self.b.resync_at, 0)

    def test_random_gag_is_left_to_the_board(self):
        self.b.play("tap")
        self.assertEqual(self.b.dev.sent[-1], "e tap")

    def test_startle_and_events_map_to_board_names(self):
        self.b.play("startle"); self.assertEqual(self.b.dev.sent[-1], "e tap_startle_night")
        self.b.play("hello"); self.assertEqual(self.b.dev.sent[-1], "e hello")

    def test_unknown_animation_sends_nothing(self):
        before = list(self.b.dev.sent)
        self.assertIsNone(self.b.play("e tap; rm -rf"))
        self.assertEqual(self.b.dev.sent, before)

    def test_playing_is_not_a_tap(self):
        self.hook("PermissionRequest", "a")
        self.b.play("tap")
        self.assertEqual(self.mood(), "alert")

    def test_no_board_reports_failure(self):
        self.b.dev.send = lambda cmd, quiet=False: False
        self.assertFalse(self.b.play("bomb"))

    def test_every_gag_has_a_name(self):
        for g in bridge.GAGS:
            self.assertEqual(bridge.ANIMATIONS[g], f"tap_{g}")


class AppWatcher(BridgeTest):
    """Chat/Cowork state read from the Claude app's screen."""
    def snap(self, title, buttons=(), statuses=()):
        self.b_pages.snapshot({"trusted": True, "pages": {title: {"buttons": list(buttons), "statuses": list(statuses), "markers": []}}})

    def setUp(self):
        super().setUp()
        self.b_pages = bridge.AppPages(self.b)

    def test_claudes_stop_button_means_a_chat_is_working(self):
        self.snap("Planning - Claude", buttons=["Stop response"])
        self.assertEqual(self.mood(), "working")

    def test_a_web_page_with_its_own_stop_button_is_not_a_chat(self):
        self.snap("Gag Sound Board", buttons=["Play all", "Stop"])
        self.assertEqual(self.mood(), "idle")


class Heartbeat(BridgeTest):
    def beats(self):
        return [c for c in self.b.dev.sent if c.startswith("h ")]

    def test_heartbeat_carries_time_of_day(self):
        self.b.tick(self.clock())
        self.assertEqual(self.beats(), ["h 43200"])             # noon

    def test_heartbeat_is_paced(self):
        self.b.tick(self.clock())
        self.clock.advance(5); self.b.tick(self.clock())
        self.assertEqual(len(self.beats()), 1)
        self.clock.advance(bridge.HEARTBEAT_EVERY); self.b.tick(self.clock())
        self.assertEqual(len(self.beats()), 2)

    def test_resend_beats_straight_away(self):
        self.b.tick(self.clock())
        self.clock.advance(1)
        self.b.resend()
        self.b.tick(self.clock())
        self.assertEqual(len(self.beats()), 2)

    def test_resend_repeats_mood_colour_and_overlay(self):
        self.b.update()
        self.b.dev.sent.clear()
        self.b.resend()
        kinds = {c.split()[0] for c in self.b.dev.sent}
        self.assertTrue({"s", "c", "o"} <= kinds, self.b.dev.sent)

    def test_a_broken_sound_doesnt_stop_heartbeat_or_saving(self):
        with mock.patch.object(self.b, "sound_tick", side_effect=RuntimeError("boom")):
            self.b.tick(self.clock())
        self.assertEqual(len(self.beats()), 1)
        self.assertTrue(os.path.exists(bridge.STATE_FILE))


class SavedState(BridgeTest):
    def test_sessions_survive_a_restart(self):
        self.hook("PermissionRequest", "a")
        self.hook("UserPromptSubmit", "b")
        self.b.save_state()
        again = self.make()
        self.assertEqual(again.mood(), "alert")
        self.assertEqual(set(again.sessions), {"a", "b"})

    def test_app_sessions_and_old_ones_are_not_restored(self):
        self.b.external("app:Some chat", "working")
        self.hook("UserPromptSubmit", "old")
        self.b.save_state()
        self.clock.advance(bridge.FORGET + 1)
        again = self.make()
        self.assertEqual(again.sessions, {})

    def test_no_hello_after_a_quick_restart(self):
        self.hook("UserPromptSubmit", "a")
        self.b.save_state()
        again = self.make()
        again.dev.sent.clear()
        again.hook({"hook_event_name": "SessionStart", "session_id": "b", "source": "startup"})
        self.assertNotIn("e hello", again.dev.sent)

    def test_unreadable_state_is_ignored(self):
        with open(bridge.STATE_FILE, "w") as f:
            f.write("{not json")
        self.assertEqual(self.make().sessions, {})

    def test_only_writes_when_something_changed(self):
        self.b.save_state()
        m = os.path.getmtime(bridge.STATE_FILE)
        os.utime(bridge.STATE_FILE, (m - 100, m - 100))
        self.b.save_state()
        self.assertEqual(os.path.getmtime(bridge.STATE_FILE), m - 100)


class DeviceLinks(unittest.TestCase):
    def device(self):
        d = bridge.Device.__new__(bridge.Device)               # no thread, no real ports
        d._last_err = {}
        return d

    def write_config(self, cfg):
        with open(bridge.CONFIG_FILE, "w") as f:
            json.dump(cfg, f)
        self.addCleanup(lambda: os.path.exists(bridge.CONFIG_FILE) and os.remove(bridge.CONFIG_FILE))

    def test_callback_errors_are_contained(self):
        def bad(): raise RuntimeError("boom")
        bridge.Device._call(bad)                                # must not raise

    def test_wifi_when_paired_and_usb_left_to_the_cube(self):
        self.write_config({"lump_token": "abcdef123456"})
        with mock.patch.object(bridge.Device, "usb_ports", staticmethod(lambda: ["/dev/cu.usbmodem1"])):
            self.assertEqual(self.device()._targets(), ["socket://lump.local:4210"])

    def test_no_wifi_without_pairing(self):
        self.write_config({"calendar_ics": "x"})
        with mock.patch.object(bridge.Device, "usb_ports", staticmethod(lambda: [])):
            self.assertEqual(self.device()._targets(), [])

    def test_repeated_failures_are_logged_once(self):
        d = self.device()
        with self.assertLogs("bridge", "INFO") as logs:
            for _ in range(5): d._fail("socket://lump.local:4210", OSError("no route"))
            d._fail("socket://lump.local:4210", OSError("refused"))
        self.assertEqual(len(logs.output), 2)


class GagSoundTest(unittest.TestCase):
    """The board says "gag tap_<gag>_<mood>" when a gag starts; the bridge plays tap_<gag>.wav in step."""

    def setUp(self):
        import wave
        self.dir = tempfile.mkdtemp(prefix="deskbuddy-sounds-")
        for g in ("shock", "prep", "prep_alarm", "startle"):
            with wave.open(os.path.join(self.dir, f"tap_{g}.wav"), "wb") as w:
                w.setnchannels(1); w.setsampwidth(2); w.setframerate(44100); w.writeframes(b"\0\0" * 44100)
        self.cfg = os.path.join(self.dir, "sounds.json")
        self.write({"enabled": True, "volume": 0.4})
        self.patches = [mock.patch.object(bridge, "SOUNDS_DIR", self.dir), mock.patch.object(bridge, "SOUNDS_FILE", self.cfg)]
        for p in self.patches: p.start()
        self.timers = []
        self.patches.append(mock.patch.object(bridge.threading, "Timer", side_effect=lambda d, fn, args: self.timers.append((d, fn, args)) or mock.Mock()))
        self.patches[-1].start()
        self.s = bridge.Sounds()

    def tearDown(self):
        for p in self.patches: p.stop()

    def write(self, cfg):
        with open(self.cfg, "w") as f: json.dump(cfg, f)
        os.utime(self.cfg, (time.time() + len(getattr(self, "timers", [])), time.time() + len(getattr(self, "timers", []))))

    def fire(self):
        d, fn, args = self.timers[-1]
        with mock.patch.object(bridge.subprocess, "Popen") as popen:
            fn(*args)
        return d, popen.call_args[0][0] if popen.called else None

    def test_plays_the_gags_sound_after_his_way_in_at_your_volume(self):
        self.assertTrue(self.s.play_gag("tap_shock_idle"))
        d, cmd = self.fire()
        self.assertAlmostEqual(d, bridge.GAG_LEAD - bridge.AFPLAY_LAG)
        self.assertEqual(cmd, ["afplay", "-v", "0.4", os.path.join(self.dir, "tap_shock.wav")])

    def test_volume_is_read_when_the_sound_starts(self):
        self.s.play_gag("tap_shock_working")
        self.write({"enabled": True, "volume": 1.7})
        self.assertEqual(self.fire()[1][2], "1.7")

    def test_meeting_alarm_prep_has_its_own_sound_and_startle_has_no_lead(self):
        self.s.play_gag("tap_prep_meeting"); self.assertTrue(self.fire()[1][3].endswith("tap_prep_alarm.wav"))
        self.s.play_gag("tap_prep_idle"); self.assertTrue(self.fire()[1][3].endswith("tap_prep.wav"))
        self.s.play_gag("tap_startle_night"); self.assertEqual(self.fire()[0], 0)

    def test_switched_off_means_silent(self):
        self.write({"enabled": False, "volume": 1})
        self.assertFalse(self.s.play_gag("tap_shock_idle"))
        self.write({"enabled": True, "moments": {"tap_gags": {"on": False}}})
        self.assertFalse(self.s.play_gag("tap_shock_idle"))
        self.assertEqual(self.timers, [])

    def test_other_moments_dont_talk_over_a_gag(self):
        self.write({"enabled": True, "moments": {"thanks": {"on": True, "pick": ["a"]}, "needs_you": {"on": True, "pick": ["a"]}}})
        for m in ("thanks", "needs_you"):
            open(os.path.join(self.dir, f"{m}_a.wav"), "wb").close()
        self.s.play_gag("tap_shock_idle")
        self.s.last_any = 0
        with mock.patch.object(bridge.subprocess, "Popen"):
            self.assertFalse(self.s.play("thanks"))
            self.assertTrue(self.s.play("needs_you"))          # needing you still gets through

    def test_board_gag_line_reaches_the_sounds(self):
        b = bridge.Buddy(dev=FakeDevice(), focus=FakeFocus(), sounds=FakeSounds(), start=False)
        with mock.patch.object(bridge.time, "time", return_value=NOON):
            b.board_line("gag tap_moon_idle")
        self.assertEqual(b.sounds.played, ["tap_moon_idle"])


class FakeSlack:
    """Stands in for slack.com: a few users, DMs with them, unread counts and search results."""
    def __init__(self):
        self.users = [{"id": "UME", "name": "joe", "profile": {"display_name": "Joe"}},
                      {"id": "UBOSS", "name": "sam", "real_name": "Sam Boss", "profile": {"display_name": "Sam"}},
                      {"id": "UPAL", "name": "pat", "real_name": "Pat Pal", "profile": {}},
                      {"id": "UBOT", "name": "jira", "is_bot": True, "profile": {}}]
        self.ims = {"UBOSS": "DBOSS", "UPAL": "DPAL"}
        self.unread = {"DBOSS": 0, "DPAL": 0}
        self.latest = {"DBOSS": "1.0", "DPAL": "1.0"}
        self.found = {"to:me": [], "<@UME>": []}
        self.calls = []

    def __call__(self, method, **p):
        self.calls.append((method, p))
        if method == "auth.test": return {"ok": True, "user_id": "UME"}
        if method == "users.list": return {"ok": True, "members": self.users}
        if method == "users.conversations": return {"ok": True, "channels": [{"id": c, "user": u} for u, c in self.ims.items()]}
        if method == "conversations.info":
            ch = p["channel"]
            return {"ok": True, "channel": {"id": ch, "unread_count_display": self.unread[ch], "latest": {"ts": self.latest[ch]}, "last_read": "0"}}
        if method == "search.messages": return {"ok": True, "messages": {"matches": self.found[p["query"]]}}
        raise AssertionError("unexpected call " + method)

    def message(self, query, user, ts, ch="DPAL", im=True, **extra):
        self.found[query].insert(0, {"user": user, "ts": "%.6f" % ts, "channel": {"id": ch, "is_im": im}, "text": "secret words", **extra})


class SlackTest(BridgeTest):
    def setUp(self):
        super().setUp()
        with open(bridge.CONFIG_FILE, "w") as f:
            json.dump({"slack_token": "xoxp-test-token", "slack_vips": ["Sam Boss"]}, f)
        self.api = FakeSlack()
        self.w = bridge.SlackWatch(self.b, api=self.api, start=False)
        p = mock.patch.object(bridge.SlackWatch, "slack_in_front", staticmethod(lambda: self.in_slack))
        p.start(); self.addCleanup(p.stop)
        self.in_slack = False

    def poll(self):
        self.w.poll(self.clock())

    def planes(self):
        return self.b.dev.sent.count("e tap_plane")

    def test_vip_dm_holds_a_letter_until_read(self):
        self.poll()
        self.assertEqual(self.mood(), "idle")
        self.api.unread["DBOSS"], self.api.latest["DBOSS"] = 1, "5.0"
        self.poll()
        self.assertEqual(self.mood(), "letter")
        self.b.update()
        self.assertIn("s letter", self.b.dev.sent)
        self.clock.advance(60); self.poll()
        self.assertEqual(self.mood(), "letter")            # still unread: still holding it
        self.api.unread["DBOSS"] = 0
        self.poll()
        self.assertEqual(self.mood(), "idle")              # read in Slack: put away

    def test_letter_beats_working_but_not_needs_you(self):
        self.hook("UserPromptSubmit", "a")
        self.api.unread["DBOSS"] = 1
        self.poll()
        self.assertEqual(self.mood(), "letter")
        self.hook("PermissionRequest", "a")
        self.assertEqual(self.mood(), "alert")
        self.hook("PostToolUse", "a")
        self.assertEqual(self.mood(), "letter")

    def test_letter_times_out_and_a_newer_message_brings_it_back(self):
        self.api.unread["DBOSS"], self.api.latest["DBOSS"] = 1, "5.0"
        self.poll()
        self.clock.advance(bridge.SLACK_VIP_HOLD + 1)
        self.assertEqual(self.mood(), "idle")
        self.poll()                                         # same unread message: stays put away
        self.assertEqual(self.mood(), "idle")
        self.api.latest["DBOSS"] = "9.0"
        self.poll()
        self.assertEqual(self.mood(), "letter")

    def test_hold_time_comes_from_config(self):
        with open(bridge.CONFIG_FILE, "w") as f:
            json.dump({"slack_token": "xoxp-test-token", "slack_vips": ["Sam Boss"], "slack_vip_minutes": 5}, f)
        self.api.unread["DBOSS"] = 1
        self.poll()
        self.clock.advance(5 * 60 + 1)
        self.assertEqual(self.mood(), "idle")

    def test_letters_survive_a_restart(self):
        self.api.unread["DBOSS"] = 1
        self.poll(); self.b.save_state()
        self.b = self.make()
        self.assertEqual(self.mood(), "letter")

    def test_vips_matched_by_display_name_too(self):
        with open(bridge.CONFIG_FILE, "w") as f:
            json.dump({"slack_token": "xoxp-test-token", "slack_vips": ["sam"]}, f)
        self.api.unread["DBOSS"] = 1
        self.poll()
        self.assertEqual(self.mood(), "letter")

    def test_dm_or_mention_sends_one_plane(self):
        self.poll()
        self.clock.advance(30)
        self.api.message("to:me", "UPAL", self.clock() - 5)
        self.api.message("<@UME>", "UPAL", self.clock() - 3, ch="CGEN", im=False)
        self.poll()
        self.assertEqual(self.planes(), 1)
        self.clock.advance(30); self.poll()
        self.assertEqual(self.planes(), 1)                 # nothing new: no second plane
        self.clock.advance(bridge.PLANE_GAP)
        self.api.message("<@UME>", "UPAL", self.clock() - 1, ch="CGEN", im=False)
        self.poll()
        self.assertEqual(self.planes(), 2)

    def test_planes_are_rationed(self):
        self.api.message("to:me", "UPAL", self.clock() + 1)
        self.clock.advance(5); self.poll()
        self.api.message("to:me", "UPAL", self.clock() + 1)
        self.clock.advance(5); self.poll()
        self.assertEqual(self.planes(), 1)

    def test_no_plane_for_own_bot_old_or_vip_messages(self):
        t = self.clock()
        self.api.message("to:me", "UME", t + 1)
        self.api.message("to:me", "UBOT", t + 2)
        self.api.message("to:me", "UPAL", t + 3, bot_id="B1")
        self.api.message("to:me", "UBOSS", t + 4, ch="DBOSS")
        self.clock.advance(10); self.poll()
        self.assertEqual(self.planes(), 0)
        self.w.seen = 0                                     # Mac asleep for an hour: stale messages
        self.api.found["to:me"] = []
        self.api.message("to:me", "UPAL", t - bridge.PLANE_FRESH - 60)
        self.poll()
        self.assertEqual(self.planes(), 0)

    def test_needs_you_and_night_get_no_plane(self):
        self.hook("PermissionRequest", "a")
        self.api.message("to:me", "UPAL", self.clock() + 1)
        self.clock.advance(5); self.poll()
        self.assertEqual(self.planes(), 0)

    def test_no_plane_while_youre_in_slack_and_letter_waits_a_poll(self):
        self.in_slack = True
        self.api.message("to:me", "UPAL", self.clock() + 1)
        self.api.unread["DBOSS"] = 1
        self.clock.advance(5); self.poll()
        self.assertEqual(self.planes(), 0)
        self.assertEqual(self.mood(), "idle")              # you may be reading it right now
        self.api.unread["DBOSS"] = 0
        self.poll()
        self.assertEqual(self.mood(), "idle")              # you did: no letter at all
        self.api.unread["DBOSS"], self.api.latest["DBOSS"] = 1, "7.0"
        self.poll(); self.poll()
        self.assertEqual(self.mood(), "letter")            # still unread a poll later: letter

    def test_only_searches_for_messages_to_you(self):
        self.poll()
        methods = {m for m, _ in self.api.calls}
        self.assertNotIn("conversations.history", methods)
        self.assertEqual({p["query"] for m, p in self.api.calls if m == "search.messages"}, {"to:me", "<@UME>"})
        self.assertEqual({p["channel"] for m, p in self.api.calls if m == "conversations.info"}, {"DBOSS"})   # only VIP DMs

    def test_without_a_token_nothing_is_called(self):
        with open(bridge.CONFIG_FILE, "w") as f:
            json.dump({}, f)
        self.poll()
        self.assertEqual(self.api.calls, [])

    def test_token_and_message_text_never_reach_the_log(self):
        self.api.message("to:me", "UPAL", self.clock() + 1)
        def boom(method, **p): raise RuntimeError("bad url https://slack.com/api/x token=xoxp-test-token")
        with self.assertLogs("bridge", level="INFO") as logs:
            self.clock.advance(5); self.poll()
            self.w.call = boom
            with mock.patch.object(bridge.time, "time", self.clock):
                try: self.w.poll(self.clock())
                except RuntimeError as e: self.w._fail(type(e).__name__ + ": " + str(e).replace(self.w.token, "<token>"))
        text = "\n".join(logs.output)
        self.assertNotIn("xoxp-test-token", text)
        self.assertNotIn("secret words", text)


WORK_TRANSCRIPT = "/Users/me/.claude-work/projects/-x/abc.jsonl"


class TwoAccounts(BridgeTest):
    """Personal and work Claude accounts running side by side (Claude Switcher)."""
    def copy(self, account, title=None, buttons=(), sidebar=()):
        c = {"account": account, "pages": {}, "sidebar": [{"row": r, "status": st} for r, st in sidebar], "tabs": [], "labels": []}
        if title: c["pages"][title] = {"buttons": list(buttons), "statuses": [], "markers": []}
        return c

    def setUp(self):
        super().setUp()
        self.pages = bridge.AppPages(self.b)
        self.b.app = self.pages

    def test_accounts_from_paths(self):
        self.assertEqual(bridge.account_of_config(WORK_TRANSCRIPT), "work")
        self.assertEqual(bridge.account_of_config("/Users/me/.claude/projects/-x/abc.jsonl"), "personal")
        self.assertEqual(bridge.account_of_config(None), "personal")
        self.assertEqual(bridge.account_of_data_dir("/Users/me/Library/Application Support/Claude-Work"), "work")
        self.assertEqual(bridge.account_of_data_dir("/Users/me/Library/Application Support/Claude"), "personal")

    def test_a_work_code_session_drives_the_fox(self):
        self.hook("UserPromptSubmit", "work1", transcript_path=WORK_TRANSCRIPT)
        self.assertEqual(self.mood(), "working")
        self.hook("PermissionRequest", "work1", transcript_path=WORK_TRANSCRIPT)
        self.assertEqual(self.mood(), "alert")
        self.hook("PostToolUse", "work1", transcript_path=WORK_TRANSCRIPT)
        self.hook("Stop", "work1", transcript_path=WORK_TRANSCRIPT)
        self.assertEqual(self.mood(), "done")
        self.assertEqual(self.b.status()["sessions"]["work1"]["account"], "work")

    def test_needs_you_in_either_account_wins(self):
        self.hook("UserPromptSubmit", "mine", transcript_path="/Users/me/.claude/projects/-x/m.jsonl")
        self.hook("PermissionRequest", "work1", transcript_path=WORK_TRANSCRIPT)
        self.assertEqual(self.mood(), "alert")
        self.assertEqual(self.b.status()["sessions"]["mine"]["account"], "personal")

    def test_usage_colour_follows_the_busier_account(self):
        self.b.set_usage({"five_hour": {"used_percentage": 30, "resets_at": NOON + 3600}})
        self.b.set_usage({"five_hour": {"used_percentage": 85, "resets_at": NOON + 3600}}, account="work")
        self.assertEqual(self.b.usage["five_hour"]["pct"], 30)
        self.assertEqual(self.b.usage["work:five_hour"]["pct"], 85)
        self.assertAlmostEqual(self.b.usage_frac(NOON), 0.85)

    def test_each_copy_of_the_app_has_its_own_chats(self):
        self.pages.snapshot({"trusted": True, "copies": [self.copy("personal", "Plans - Claude"),
                                                         self.copy("work", "Plans - Claude", buttons=["Stop response"])]})
        self.assertEqual(self.b.sessions["app:work:Plans"]["state"], "working")
        self.assertEqual(self.b.sessions["app:work:Plans"]["account"], "work")
        self.assertNotIn("app:Plans", self.b.sessions)
        self.assertEqual(self.mood(), "working")
        # the work copy quits: its conversation gets the short grace, the personal copy is untouched
        self.pages.snapshot({"trusted": True, "copies": [self.copy("personal", "Plans - Claude")]})
        self.assertEqual(self.b.sessions["app:work:Plans"]["stale"], bridge.AppPages.APP_STALE)

    def test_work_cowork_needing_you_from_the_sidebar(self):
        self.pages.snapshot({"trusted": True, "copies": [self.copy("work", sidebar=[("Quarterly deck", "Awaiting answer")])]})
        self.assertEqual(self.mood(), "alert")

    def test_an_older_helper_is_read_as_the_personal_copy(self):
        self.pages.snapshot({"trusted": True, "pages": {"Plans - Claude": {"buttons": ["Stop response"], "statuses": [], "markers": []}}})
        self.assertEqual(self.b.sessions["app:Plans"]["state"], "working")

    def test_a_chat_only_counts_as_seen_in_the_copy_in_front(self):
        self.pages.snapshot({"trusted": True, "copies": [self.copy("work", "Plans - Claude", buttons=["Stop response"])]})
        self.b.focus.front = True
        self.b.focus.account = "personal"                 # the work window is behind the personal one
        self.pages.snapshot({"trusted": True, "copies": [self.copy("work", "Plans - Claude")]})
        self.assertTrue(self.b.sessions["app:work:Plans"].get("unseen"))
        self.assertTrue(self.pages.showing("work:Plans", "work"))
        self.assertFalse(self.pages.showing("work:Plans", "personal"))

    def test_app_usage_ring_per_account(self):
        c = self.copy("work"); c["labels"] = ["Usage: Weekly · all models: 64%, Resets Mon 8:00 AM"]
        self.pages.snapshot({"trusted": True, "copies": [c]})
        self.assertEqual(self.b.usage["work:seven_day"]["pct"], 64)


class FocusAcrossAccounts(unittest.TestCase):
    """Which Code session is on screen, with both copies writing to the same log."""
    def setUp(self):
        self.support = tempfile.mkdtemp(prefix="deskbuddy-support-")
        for folder, local, cli in (("Claude", "local_aaa", "cli-personal"), ("Claude-Work", "local_bbb", "cli-work")):
            d = os.path.join(self.support, folder, "claude-code-sessions", "acct", "org")
            os.makedirs(d)
            with open(os.path.join(d, local + ".json"), "w") as f:
                json.dump({"cliSessionId": cli}, f)
        p = mock.patch.object(bridge.Focus, "SUPPORT", self.support)
        p.start(); self.addCleanup(p.stop)
        self.f = bridge.Focus(start=False)

    def test_each_copy_remembers_its_own_session(self):
        self.f.set_front("personal"); self.f._apply("local_aaa")
        self.f.set_front("work"); self.f._apply("local_bbb")
        self.assertEqual(self.f.code_session, "cli-work")
        self.f.set_front("personal")
        self.assertEqual(self.f.code_session, "cli-personal")

    def test_a_session_id_is_credited_to_its_own_copy_even_from_behind(self):
        self.f.set_front("personal"); self.f._apply("local_aaa")
        self.f._apply("local_bbb")                           # the work copy logged it in the background
        self.assertEqual(self.f.code_session, "cli-personal")
        self.assertEqual(self.f.focused["work"], "cli-work")

    def test_null_clears_the_copy_in_front(self):
        self.f.set_front("work"); self.f._apply("local_bbb"); self.f._apply("null")
        self.assertIsNone(self.f.code_session)
        self.f.set_front(None)                               # another app in front: remembers the last copy
        self.assertFalse(self.f.front)
        self.assertEqual(self.f.last_account, "work")

    def test_front_account_from_lsappinfo(self):
        with mock.patch.object(bridge, "account_of_pid", lambda pid: "work" if pid == 7 else "personal"):
            self.assertEqual(self.f._front_account('"CFBundleIdentifier"="com.anthropic.claudefordesktop"\n"pid"=7'), "work")
            self.assertEqual(self.f._front_account('"CFBundleIdentifier"="com.anthropic.claudefordesktop"\n"pid"=8'), "personal")
            self.assertIsNone(self.f._front_account('"CFBundleIdentifier"="com.apple.Terminal"\n"pid"=9'))


class FoxCube(BridgeTest):
    """The cube follows the mood, and "cube": false in config.json (the fox's Use the Cube switch) lets go of it."""
    class Port:
        path, kind = "/dev/cu.usbmodemTEST", "usb"
        def __init__(self): self.out, self.closed = [], False
        def write(self, line): self.out.append(line)
        def lines(self, wait): return []
        def close(self): self.closed = True

    def setUp(self):
        super().setUp()
        self.cube = bridge.Cube(self.b, start=False)
        self.port = self.Port()
        self.cube._find = lambda: self.port

    def test_sends_the_mood(self):
        self.cube.step(self.clock())
        self.assertEqual(self.cube.path, self.port.path)
        self.assertIn("s idle", self.port.out)

    def test_switched_off_lets_go_and_stops_looking(self):
        self.cube.step(self.clock())
        with open(bridge.CONFIG_FILE, "w") as f:
            json.dump({"cube": False}, f)
        self.addCleanup(lambda: os.path.exists(bridge.CONFIG_FILE) and os.remove(bridge.CONFIG_FILE))
        self.cube.step(self.clock() + 5)
        self.assertTrue(self.port.closed)
        self.assertIsNone(self.cube.path)
        self.cube._find = lambda: self.fail("looked for a cube while switched off")
        self.cube.step(self.clock() + 20)

    def test_the_app_drives_it_while_it_reports(self):
        shows = lambda: [l for l in self.port.out if l[0] in "se"]
        self.cube.step(self.clock())
        self.assertEqual(shows(), ["s idle"])
        self.cube.from_app("s boombox"); self.cube.from_app("e tap_disco_working")
        self.hook("UserPromptSubmit", "a"); self.clock.advance(1)
        self.cube.step(self.clock())                                  # the bridge thinks "working": the app's word wins
        self.assertEqual(shows(), ["s idle", "s boombox", "e tap_disco_working"])
        self.clock.advance(bridge.Cube.APP_FOR + 1)
        self.cube.step(self.clock())                                  # the app went quiet: the bridge's mood again
        self.assertEqual(shows()[-1], "s working")

    def test_frames_count(self):
        self.cube.heard("frames 1205")
        self.assertEqual(self.cube.settings["frames"], 1205)

    def test_pairing_token_is_only_taken_over_usb(self):
        self.cube.step(self.clock())
        self.cube.heard("token " + "ab" * 16)
        self.assertEqual(bridge.cube_token(), "ab" * 16)
        self.assertEqual(oct(os.stat(bridge.CUBE_FILE).st_mode & 0o777), "0o600")
        self.port.kind = "wifi"
        self.cube.heard("token " + "cd" * 16)                          # never from the network
        self.assertEqual(bridge.cube_token(), "ab" * 16)

    def test_wifi_state(self):
        self.cube.heard("wifi on 2 172.20.10.3 " + "Justin's iPhone".encode().hex())
        self.assertEqual(self.cube.wifi, {"state": "on", "saved": 2, "ip": "172.20.10.3", "ssid": "Justin's iPhone"})
        self.cube.heard("wifi searching 2"); self.assertEqual(self.cube.wifi, {"state": "searching", "saved": 2})
        self.cube.heard("wifi seen " + "Home".encode().hex() + " " + "Justin’s iPhone".encode().hex())
        self.cube.heard("wifi tried " + "Justin’s iPhone".encode().hex())
        self.cube.heard("wifi searching 2")                              # still looking: what it saw is kept
        self.assertEqual(self.cube.wifi, {"state": "searching", "saved": 2, "seen": ["Home", "Justin’s iPhone"], "tried": "Justin’s iPhone"})
        self.cube.heard("wifi saved 3"); self.assertEqual(self.cube.wifi["saved"], 3)
        self.cube.heard("wifi saved 0"); self.assertEqual(self.cube.wifi, {"state": "off", "saved": 0})
        self.assertNotIn("172.20.10.3", self.cube.settings.values())

    def test_says_who_has_the_port(self):
        with mock.patch.object(bridge.glob, "glob", lambda pat: ["/dev/cu.usbmodemX"] if "usbmodem" in pat else []), \
             mock.patch.object(bridge, "CubePort", side_effect=OSError(16, "busy")), \
             mock.patch.object(bridge.Cube, "holder", staticmethod(lambda path: "the Arduino IDE")):
            self.assertIsNone(bridge.Cube._find(self.cube))
        self.assertEqual(self.cube.busy, "the Arduino IDE")

    def test_wifi_setup_only_over_usb(self):
        self.cube.step(self.clock())
        self.assertTrue(self.cube.from_app("wifi clear"))
        self.port.kind = "wifi"
        self.assertFalse(self.cube.from_app("wifi clear"))
        self.assertTrue(self.cube.from_app("s idle"))

    def config(self, **kv):
        with open(bridge.CONFIG_FILE, "w") as f: json.dump(kv, f)
        self.addCleanup(lambda: os.path.exists(bridge.CONFIG_FILE) and os.remove(bridge.CONFIG_FILE))

    def test_sends_the_time_and_weather_for_his_sleeping_corner(self):
        self.b.weather = bridge.Weather(start=False, fetch=lambda lat, lon, u: {"temp": 34, "icon": "snow", "high": 36, "low": 28, "units": u})
        self.config(weather={"lat": 42.96, "lon": -85.67, "place": "Grand Rapids", "units": "F"})
        self.b.weather.step(self.clock())
        self.cube.step(self.clock())
        t = [l for l in self.port.out if l.startswith("t ")][-1].split()
        self.assertEqual((t[1], t[2], t[3]), (str(int(self.clock())), str(time.localtime(self.clock()).tm_gmtoff), "0"))
        self.assertIn("w 34 snow 36 28", self.port.out)
        self.config(weather={"lat": 42.96, "lon": -85.67}, cube_clock=False, cube_weather=False)
        self.b.weather.step(self.clock() + 4)
        self.clock.advance(4); self.cube.step(self.clock())           # turned off: told straight away
        self.assertEqual(self.port.out[-2:], ["t off", "w off"])

    def test_keeps_track_of_its_settings(self):
        self.assertTrue(self.cube.heard("fox cube ready 2 1 -4 3 75"))
        self.assertEqual(self.cube.settings, {"rotation": 2, "mirror": 1, "nudge_x": -4, "nudge_y": 3, "brightness": 75})
        self.assertFalse(self.cube.heard("orientation 0 0"))
        self.cube.heard("nudge 5 -2"); self.cube.heard("brightness 40")
        self.assertEqual(self.cube.settings, {"rotation": 0, "mirror": 0, "nudge_x": 5, "nudge_y": -2, "brightness": 40})
        self.assertTrue(self.cube.heard("fox cube ready"))             # older firmware: settings not known, kept as they were
        self.assertEqual(self.cube.settings["brightness"], 40)


class WeatherIcons(unittest.TestCase):
    def test_codes(self):
        self.assertEqual([bridge.weather_icon(c) for c in (0, 2, 3, 45, 61, 73, 81, 95)],
                         ["sun", "partsun", "cloud", "fog", "rain", "snow", "rain", "storm"])
        self.assertEqual(bridge.weather_icon(0, 0), "moon")
        self.assertEqual(bridge.weather_icon(2, False), "partmoon")


class CubeOverWifi(unittest.TestCase):
    """CubeNet against a pretend cube on a local socket: it must say the token first."""
    def serve(self, token):
        import socket, threading
        srv = socket.socket(); srv.bind(("127.0.0.1", 0)); srv.listen(1); self.addCleanup(srv.close)
        self.heard = []
        def run():
            c, _ = srv.accept(); f = c.makefile("rw")
            first = f.readline().strip(); self.heard.append(first)
            if first != "auth " + token: c.close(); return
            f.write("fox cube ready 0 0 0 0 100\nframes 1205\nwifi on 1 127.0.0.1 6869\n"); f.flush()
            self.heard.append(f.readline().strip()); c.close()
        threading.Thread(target=run, daemon=True).start()
        return srv.getsockname()[1]

    def test_connects_with_the_token(self):
        port = self.serve("ab" * 16)
        b = bridge.Buddy(dev=FakeDevice(), focus=FakeFocus(), sounds=FakeSounds(), start=False)
        cube = bridge.Cube(b, start=False)
        p = bridge.CubeNet("ab" * 16, host="127.0.0.1", port=port)
        self.assertTrue(cube._hello(p, time.time() + 3, ask=False))
        self.assertEqual(cube.settings["frames"], 1205)
        self.assertEqual(cube.wifi["ssid"], "hi")
        p.write("s idle"); time.sleep(0.2); p.close()
        self.assertEqual(self.heard, ["auth " + "ab" * 16, "s idle"])

    def test_wrong_token_gets_hung_up_on(self):
        port = self.serve("ab" * 16)
        b = bridge.Buddy(dev=FakeDevice(), focus=FakeFocus(), sounds=FakeSounds(), start=False)
        cube = bridge.Cube(b, start=False)
        p = bridge.CubeNet("cd" * 16, host="127.0.0.1", port=port)
        self.assertFalse(cube._hello(p, time.time() + 1, ask=False))
        p.close()


if __name__ == "__main__":
    unittest.main()


class FoxBuddyAppTest(BridgeTest):
    """Fox Buddy (tools/foxbuddy): a board on 127.0.0.1 that draws every clip itself."""

    def setUp(self):
        super().setUp()
        with open(os.path.join(HOME, "desktop_clips.json"), "w") as f:
            json.dump({"clips": ["coffee", "juggle", "Bad Name"]}, f)
        self.b.dev.link = "desktop"
        p = mock.patch.dict(bridge.LINK, {"kind": "desktop"})
        p.start(); self.addCleanup(p.stop)

    def test_targets_desktop_only_leaves_usb_alone(self):
        # with the desktop fox, a USB board (a Fox Cube) is cube_link.py's, never the bridge's
        with open(os.path.join(HOME, "config.json"), "w") as f:
            json.dump({"desktop_lump": True}, f)
        with mock.patch.object(bridge.Device, "usb_ports", staticmethod(lambda: ["/dev/cu.usbmodem1"])):
            self.assertEqual(bridge.Device._targets(bridge.Device), ["socket://127.0.0.1:4210"])
        with open(os.path.join(HOME, "config.json"), "w") as f:
            json.dump({}, f)
        with mock.patch.object(bridge.Device, "usb_ports", staticmethod(lambda: ["/dev/cu.usbmodem1"])):
            self.assertEqual(bridge.Device._targets(bridge.Device), [])      # never: the cube is the Cube class's

    def test_clip_names_include_desktop_clips_only_on_the_desktop(self):
        self.assertEqual(bridge.clip_names(), ["coffee", "juggle"])
        bridge.LINK["kind"] = "usb"
        self.assertEqual(bridge.clip_names(), [])

    def test_play_sends_nothing_but_the_event(self):
        self.assertTrue(self.b.play("coffee"))
        self.assertEqual(self.b.dev.sent, ["e coffee"])
        self.assertIsNone(self.b.play("not_a_clip"))

    def test_tap_clips_are_named_not_uploaded(self):
        self.assertTrue(self.b.send_clip("juggle", tap=True))
        self.assertEqual(self.b.dev.sent, ["t juggle"])
        self.assertFalse(self.b.send_clip("missing"))


class BrowserWatchTest(BridgeTest):
    """claude.ai in Chrome (tools/browserwatch): its own reports, kept apart from the desktop app's."""

    def setUp(self):
        super().setUp()
        self.b.app = bridge.AppPages(self.b)
        self.b.browser = bridge.AppPages(self.b, source="web")

    def report(self, pages, focused=()):
        self.b.browser.snapshot({"trusted": True, "copies": [{"account": "personal", "pages": pages, "focused": list(focused)}]})

    def test_working_needs_you_done(self):
        self.report({"Plan - Claude": {"buttons": ["Stop response"]}})
        self.assertEqual(self.b.sessions["web:Plan"]["state"], "working")
        self.report({"Plan - Claude": {"buttons": ["Stop response", "Allow once"]}})
        self.assertEqual(self.b.sessions["web:Plan"]["state"], "alert")
        self.report({"Plan - Claude": {"buttons": []}})
        self.assertEqual(self.b.sessions["web:Plan"]["state"], "done")

    def test_desktop_app_reports_leave_browser_sessions_alone(self):
        self.report({"Plan - Claude": {"buttons": ["Stop response"]}})
        self.b.app.snapshot({"trusted": True, "copies": [{"account": "personal", "pages": {}}]})
        self.assertEqual(self.b.sessions["web:Plan"]["state"], "working")

    def test_looking_at_the_tab_counts_as_seen(self):
        self.report({"Plan - Claude": {"buttons": ["Stop response"]}})
        self.report({"Plan - Claude": {"buttons": []}})
        s = self.b.sessions["web:Plan"]
        self.assertFalse(self.b.on_screen_locked(s))
        self.report({"Plan - Claude": {"buttons": []}}, focused=["Plan - Claude"])
        self.assertTrue(self.b.on_screen_locked(s))

    def test_browser_sessions_are_not_saved(self):
        self.report({"Plan - Claude": {"buttons": ["Stop response"]}})
        self.assertNotIn("web:Plan", self.b.state_locked()["sessions"])


class RequestGuardTest(unittest.TestCase):
    """Only this Mac's own tools may talk to the bridge: not web pages, not DNS-rebinding tricks."""

    def allowed(self, path, host="127.0.0.1:47823", origin=None):
        req = mock.Mock(path=path, headers={"Host": host, **({"Origin": origin} if origin else {})})
        return bridge.Handler._allowed(req)

    def test_local_tools_without_origin_are_allowed(self):
        self.assertTrue(self.allowed("/hook"))
        self.assertTrue(self.allowed("/status", host="localhost:47823"))

    def test_web_pages_are_refused(self):
        for path in ("/hook", "/cmd", "/sound", "/play", "/browser", "/status"):
            self.assertFalse(self.allowed(path, origin="https://evil.example"), path)
        self.assertFalse(self.allowed("/hook", origin="null"))

    def test_rebinding_hosts_are_refused(self):
        self.assertFalse(self.allowed("/status", host="rebind.evil.example:47823"))
        self.assertFalse(self.allowed("/status", host=""))

    def test_the_extension_only_reaches_browser(self):
        self.assertTrue(self.allowed("/browser", origin="chrome-extension://abc"))
        self.assertTrue(self.allowed("/browser", origin="safari-web-extension://ABC-123"))
        self.assertFalse(self.allowed("/hook", origin="chrome-extension://abc"))
        self.assertFalse(self.allowed("/hook", origin="safari-web-extension://ABC-123"))

    def test_sound_names_are_never_paths(self):
        s = bridge.Sounds.__new__(bridge.Sounds)
        self.assertFalse(bridge.Sounds.play(s, "../../etc/x", force=True))
        self.assertFalse(bridge.Sounds.play_gag(s, "tap_../../x", force=True))


class NarrationTest(BridgeTest):
    """Fox Buddy's speech bubble: one short line per event, sent only to the desktop app."""

    def setUp(self):
        super().setUp()
        self.b.dev.link = "desktop"

    def said(self):
        return [json.loads(s[2:]) for s in self.b.dev.sent if s.startswith("n ")]

    def test_tool_lines(self):
        self.assertEqual(bridge.narrate_tool("Bash", {"command": "npm test"}), "Running `npm test`")
        self.assertEqual(bridge.narrate_tool("Edit", {"file_path": "/a/b/app.py"}), "Editing app.py")
        self.assertEqual(bridge.narrate_tool("WebFetch", {"url": "https://example.com/x"}), "Reading example.com")
        self.assertTrue(bridge.narrate_tool("Bash", {"command": "x" * 200}).endswith("…`"))

    def test_needs_you_and_done_with_the_terminal_to_jump_to(self):
        self.b.hook({"hook_event_name": "UserPromptSubmit", "session_id": "s", "cwd": "/p/shop"}, app="com.apple.Terminal")
        self.b.hook({"hook_event_name": "Notification", "session_id": "s", "cwd": "/p/shop", "notification_type": "permission_prompt",
                     "message": "Claude needs your permission to use Bash"})
        self.b.hook({"hook_event_name": "Stop", "session_id": "s", "cwd": "/p/shop"})
        lines = self.said()
        self.assertEqual([l["kind"] for l in lines], ["working", "needs", "done"])
        self.assertEqual(lines[1]["text"], "shop: Claude needs your permission to use Bash")
        self.assertEqual(lines[2]["jump"], {"app": "com.apple.Terminal"})

    def test_an_extra_tools_act(self):
        with open(bridge.FOX_TOOLS, "w") as f:
            json.dump({"servers": {"ledger": {"command": "/usr/bin/true", "tools": ["finances"], "act": "accountant"},
                                   "recipes": {"command": "/usr/bin/true", "tools": ["search"]}}}, f)
        self.addCleanup(os.remove, bridge.FOX_TOOLS)
        q = {"session_id": "q", "cwd": bridge.QUICK_ASK_DIR}
        self.b.hook({**q, "hook_event_name": "UserPromptSubmit"})
        self.b.hook({**q, "hook_event_name": "PreToolUse", "tool_name": "mcp__foxbuddy__find_files"})
        self.b.hook({**q, "hook_event_name": "PreToolUse", "tool_name": "mcp__recipes__search"})
        self.b.hook({**q, "hook_event_name": "PreToolUse", "tool_name": "mcp__ledger__finances"})
        self.b.hook({**q, "hook_event_name": "PreToolUse", "tool_name": "mcp__ledger__finances"})
        self.b.hook({**q, "hook_event_name": "Stop"})
        self.assertEqual([c for c in self.b.dev.sent if c.startswith("a ")], ["a accountant", "a -"])
        # someone else's session calling a tool with that name doesn't count
        self.b.dev.sent.clear()
        self.b.hook({"session_id": "x", "cwd": "/p/shop", "hook_event_name": "PreToolUse", "tool_name": "mcp__ledger__finances"})
        self.assertEqual([c for c in self.b.dev.sent if c.startswith("a ")], [])

    def test_quick_questions_are_not_narrated(self):
        self.b.hook({"hook_event_name": "UserPromptSubmit", "session_id": "q", "cwd": bridge.QUICK_ASK_DIR})
        self.assertEqual(self.said(), [])

    def test_only_to_the_desktop(self):
        self.b.dev.link = "usb"
        self.b.hook({"hook_event_name": "UserPromptSubmit", "session_id": "s", "cwd": "/p/shop"})
        self.assertEqual(self.said(), [])

    def test_bad_app_ids_are_ignored(self):
        self.b.hook({"hook_event_name": "UserPromptSubmit", "session_id": "s", "cwd": "/p"}, app="$(rm -rf ~)")
        self.assertNotIn("app", self.b.sessions["s"])

    def transcript(self, d, records):
        t = os.path.join(d, "t.jsonl")
        with open(t, "w") as f:
            for r in records: f.write(json.dumps(r) + "\n")
        return t

    def test_long_turns_get_a_recap(self):
        d = tempfile.mkdtemp(prefix="fakeclaude-"); self.addCleanup(shutil.rmtree, d, True)
        t = self.transcript(d, [
            {"type": "user", "message": {"content": "old question"}},
            {"type": "assistant", "message": {"content": [{"type": "text", "text": "old answer"}]}},
            {"type": "user", "message": {"content": [{"type": "text", "text": "Fix the login bug"}]}},
            {"type": "assistant", "message": {"content": [{"type": "text", "text": "Looking."}, {"type": "tool_use", "name": "Edit", "input": {}}]}},
            {"type": "user", "message": {"content": [{"type": "tool_result", "content": "ok"}]}},
            {"type": "assistant", "message": {"content": [{"type": "tool_use", "name": "Edit", "input": {}}, {"type": "tool_use", "name": "Bash", "input": {}}]}},
            {"type": "assistant", "message": {"content": [{"type": "text", "text": "Fixed it; tests pass."}]}},
        ])
        with mock.patch.object(bridge.os.path, "expanduser", lambda p: p.replace("~/.claude", d)):
            turn = bridge.last_turn(t)
            self.assertIn("You asked: Fix the login bug", turn)
            self.assertIn("Edit x2", turn); self.assertIn("Bash x1", turn)
            self.assertTrue(turn.index("Looking.") < turn.index("Fixed it"))
            self.assertNotIn("old", turn)
            self.assertEqual(bridge.last_turn("/etc/passwd"), "")
            self.hook("UserPromptSubmit", "s", cwd="/p/shop", transcript_path=t)
            self.clock.advance(bridge.RECAP_AFTER + 5)
            self.hook("Stop", "s", cwd="/p/shop", transcript_path=t)
            self.assertIn("Fix the login bug", self.said()[-1]["recap"])
            # a quick one: no recap
            self.hook("UserPromptSubmit", "s", cwd="/p/shop", transcript_path=t)
            self.clock.advance(20)
            self.hook("Stop", "s", cwd="/p/shop", transcript_path=t)
            self.assertNotIn("recap", self.said()[-1])

    def test_background_checks_are_ignored(self):
        sid = bridge.QUIET_PREFIX + "1234-4abc-8def-1234567890ab"
        self.hook("UserPromptSubmit", sid)
        self.hook("Stop", sid)
        self.assertNotIn(sid, self.b.sessions)
        self.assertEqual(self.said(), [])

    def test_last_reply_only_reads_claude_transcripts(self):
        d = tempfile.mkdtemp(prefix="fakeclaude-"); self.addCleanup(shutil.rmtree, d, True)
        t = os.path.join(d, "t.jsonl")
        with open(t, "w") as f:
            f.write(json.dumps({"type": "assistant", "message": {"content": [{"type": "text", "text": "All **done**. More."}]}}) + "\n")
        with mock.patch.object(bridge.os.path, "expanduser", lambda p: p.replace("~/.claude", d)):
            self.assertEqual(bridge.last_reply(t), "All done.")
            self.assertEqual(bridge.last_reply("/etc/passwd"), "")
            self.assertEqual(bridge.last_reply(os.path.join(d, "..", "t.jsonl")), "")
