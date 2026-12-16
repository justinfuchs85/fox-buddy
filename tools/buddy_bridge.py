"""Fox Buddy bridge: Claude Code hooks (and claude.ai, and the Claude app) -> the fox on your desktop.

Based on the desk-buddy bridge by Joe Bentham (MIT). It can still drive a board over USB serial or
Wi-Fi, but in Fox Buddy it talks to the desktop app (tools/foxbuddy) on 127.0.0.1:4210.

Claude Code hooks POST their JSON to http://127.0.0.1:47823/hook. The bridge keeps
a little state per session, merges all sessions into one mood, and tells the fox
only when that mood changes:

  any session waiting on you (permission prompt, question, plan approval) -> alert
  otherwise any session working                                            -> working
  otherwise, something finished that you haven't looked at yet             -> awake
  otherwise                                                                -> idle (night after 22:00)
A session finishing always gets a celebration ("done"): 3.5 s if other things are still going
on (then back to alert/working), 8 s if not. Corner extras on the display ("o" command) show
how many sessions are working / waiting on you / finished but not looked at yet.

It also sends one-off events: "oops" when a tool call fails, and "hello" the first
time you start a session after a long break. The board itself handles escalation
(alert -> waiting after 45 s, working -> longhaul after 10 min) and idle fidgets.

Chat and Cowork have no hooks, so a small helper (tools/appwatch, its own login
item) reads the Claude app's accessibility tree and posts page states to /app.

Two Claude accounts (personal and work) can run side by side: Claude Switcher starts each as its own
copy of the app, the work one with its own data folder (Claude-Work) and Claude Code settings
(~/.claude-work, which has the same hooks and status line). Both feed the same mood, and the usage
colour follows whichever account is closer to a limit. See account_of_config.

Slack (class SlackWatch, with your own read-only user token in config.json): an unread DM from one
of your VIPs makes him hold up a letter until Slack says you've read it (or half an hour passes);
any other DM, or a message that @-mentions you, sends a paper plane looping round him, once.
Channel traffic that doesn't tag you is never looked at, and "needs you" from Claude always wins.

A Bambu Lab 3D printer (class PrinterWatch, config.json "printer"): listened to on the local network; when a
print finishes he celebrates with it, when one fails or pauses with an error he looks at the mess, and he
says so in his bubble. Read-only: it never sends the printer a command.

Optional sounds play on the Mac's speakers (class Sounds): WAVs you put in ~/.desk-buddy/sounds, with
which moments make a sound in ~/.desk-buddy/sounds.json ("enabled" is the master switch, off by default).
Fox Buddy ships no sounds: he's silent.

It sends a heartbeat ("h", which also carries the time of day) every 15 s; without it the board
goes its own way after a minute and shows he's not connected. Session state is kept in
~/.desk-buddy/state.json across restarts.

Extras for debugging:  GET /status   POST /cmd  (body: a raw command such as "s done")
                       GET /play     POST /play (body: an animation's name, or a clip's: a file in
                       ~/.desk-buddy/clips, sent to a board over Wi-Fi)
                       GET /sound    POST /sound (body: on | off | toggle | play <moment>)
                       (play tap_<gag>_<mood> plays a gag's sound, e.g. play tap_shock_idle)
Install as a login item with tools/install_bridge.sh.
"""
import glob, http.server, json, logging, logging.handlers, os, random, re, socket, subprocess, sys, threading, time, wave
try:
    import serial                      # pyserial: only needed for a board on USB (tools/install_bridge.sh installs it)
except ImportError:                    # the downloaded app runs the bridge on macOS's own Python, without it
    serial = None


class PlainSocket:
    """Just enough of pyserial's socket:// link (read, write, flush, close) for the desktop app, without pyserial."""
    def __init__(self, ip, port, timeout):
        self._socket = socket.create_connection((ip, int(port)), timeout=3)
        self._socket.settimeout(timeout)

    def read(self, n):
        try:
            data = self._socket.recv(n)
        except socket.timeout:
            return b""
        if not data:
            raise OSError("connection closed")
        return data

    def write(self, data):
        self._socket.sendall(data)

    def flush(self):
        pass

    def close(self):
        self._socket.close()

HTTP_PORT = 47823
HOME = os.environ.get("DESKBUDDY_HOME") or os.path.expanduser("~/.desk-buddy")   # tests point this elsewhere
NIGHT_START, NIGHT_END = 0, 8           # local hours: night (deep sleep under the blanket) is midnight to 8am
NIGHT_SETTLE = 5 * 60                   # after he was last up to something (or you were), regular sleep this long first


def night_hour(h):
    """Is local hour h in the night window? (Works whether or not the window wraps past midnight.)"""
    return NIGHT_START <= h < NIGHT_END if NIGHT_START < NIGHT_END else (h >= NIGHT_START or h < NIGHT_END)
DONE_SECS = 8                           # celebration when nothing else is going on
CELEBRATE_SECS = 3.5                    # quick celebration when other things are still going on
UNSEEN_SECS = 15 * 60                   # "check me" sparkle lasts until you reply, or this long
HELLO_AFTER = 2 * 3600                  # say hello if nothing happened for this long
# Give up on a state with no news. Pressing Esc fires no hook at all, so an interrupted
# session would otherwise look busy forever; a working session normally sends tool events
# every few seconds, so 8 quiet minutes means it's almost certainly stopped.
STALE = {"working": 8 * 60, "alert": 15 * 60}
NEEDS_YOU = {"permission_prompt", "elicitation_dialog", "elicitation_url_dialog", "agent_needs_input"}
FORGET = 6 * 3600                       # drop sessions silent for this long
OOPS_GAP = 20                           # at most one oops per this many seconds
DEFAULT_COLOUR = "FF7A45"               # Tangerine
TAP_SNOOZE = 120                        # tapping "needs you" holds off the nagging this long
# Animations you can ask for from the computer (menu bar, hotkey, Shortcuts: POST /play <name>),
# mapped to the board's event. "tap" is a random gag picked by the board, as when you tap the glass
# (at night the startle, before a meeting the prep), but without a tap's meaning: nothing is snoozed
# or silenced. A named gag plays in whatever mood he's in.
GAGS = ("shock", "moto", "wolf", "accordion", "anvil", "disco", "banana", "balloon", "sneeze", "moon", "bomb")
ANIMATIONS = {"tap": "tap", **{g: f"tap_{g}" for g in GAGS}, "startle": "tap_startle_night", "prep": "tap_prep",
              **{e: e for e in ("fidget_toss", "fidget_twitch", "fidget_bubble", "oops", "hello")}}
# Usage gauge: his colour warms from Tangerine to red as the busier of your 5-hour / weekly
# Claude limits fills up (fed by the Claude Code status line, see tools/statusline.sh).
USAGE_STOPS = [(0.0, "FF7A45"), (0.5, "FF7A45"), (0.8, "FF4B2B"), (0.97, "C8102E"), (1.0, "8F7C78")]
# Meetings (read from ~/.desk-buddy/meetings.json, written by a calendar source): colour slides
# to MEETING_COLOUR over the 10 minutes before a meeting, he plays "meeting time" when it starts,
# and keeps the colour for the first few minutes.
MEETING_COLOUR = "3D8BFF"               # electric blue (reached via pink and purple, see meeting_blend)
MEETING_LEAD = 10 * 60
MEETING_ALERT_SECS = 45
MEETING_HOLD = 5 * 60
MEETINGS_FILE = os.path.join(HOME, "meetings.json")
_countdown = [None, None]       # (config.json mtime, answer)


def meeting_countdown_on():
    """The countdown (colour, "meeting time", the meeting mood) is opt-in: config.json "meeting_countdown",
    which Fox Buddy's right-click > Meetings > Count Down to Meetings sets. With a calendar_ics link (the
    original desk-buddy setup) it stays on unless switched off."""
    try:
        st = os.stat(CONFIG_FILE)
        mt = (st.st_mtime_ns, st.st_size)
    except OSError:
        return False
    if _countdown[0] != mt:
        try:
            cfg = json.load(open(CONFIG_FILE))
        except (OSError, ValueError):
            cfg = {}
        v = cfg.get("meeting_countdown")
        _countdown[:] = [mt, bool(v) if v is not None else bool((cfg.get("calendar_ics") or "").strip())]
    return _countdown[1]
CONFIG_FILE = os.path.join(HOME, "config.json")    # {"calendar_ics": "<private iCal link>", "my_email": "..."}
CALENDAR_EVERY = 5 * 60
# Sounds: see class Sounds. At night (NIGHT_START..NIGHT_END) he only makes noise if you've been
# active in the last NIGHT_AWAKE seconds, so a background job finishing at 2am stays silent.
SOUNDS_FILE = os.path.join(HOME, "sounds.json")
SOUNDS_DIR = os.path.join(HOME, "sounds")
SOUND_GAP = 2.0                         # at least this long between any two sounds...
SOUND_REPEAT = 5.0                      # ...and between two of the same moment
URGENT_SOUNDS = {"needs_you"}           # may cut in on the general gap
STILL_WAITING_AFTER = 45                # matches the board's alert -> waiting escalation
LONG_JOB_AFTER = 10 * 60                # matches the board's working -> longhaul
NIGHT_AWAKE = 15 * 60
FIDGET_EVERY = (5 * 60, 15 * 60)
# Gag sounds (sounds/tap_<gag>.wav, if you add any): the board prints "gag tap_<gag>_<mood>"
# the moment a gag starts. Each sound is timed from the gag's first drawing, which comes GAG_LEAD after
# that (his way in from the mood is padded to 12 frames at 24 fps); the night startle has no way in.
GAG_LEAD = 0.5
AFPLAY_LAG = 0.05                       # afplay takes a moment to start making sound
# Heartbeat: "h <seconds since local midnight>" every HEARTBEAT_EVERY. If the board hears nothing
# for a minute (bridge crashed, Mac asleep, USB power only) he goes his own way: idle and fidgeting,
# asleep at night, with a little unplugged-cable mark. The heartbeat also tells him the time.
HEARTBEAT_EVERY = 15
NET_PORT = 4210                                    # the board's command port on Wi-Fi (tools/wifi_setup.py)
STATE_FILE = os.path.join(HOME, "state.json")     # sessions etc. survive a bridge restart
CLIPS_DIR = os.path.join(HOME, "clips")           # extra animations sent to him over Wi-Fi when asked for (<name>.clip)
# Fox Buddy (tools/foxbuddy): the app that draws the fox in a corner of the Mac's screen and listens on
# 127.0.0.1:4210 like a board. config.json "desktop_lump": true makes the bridge talk to it first.
# It draws every clip itself, so nothing is sent: it lists the clips it has in DESKTOP_CLIPS.
DESKTOP_HOST = "127.0.0.1"
DESKTOP_CLIPS = os.path.join(HOME, "desktop_clips.json")
LINK = {"kind": None}                             # what the bridge is talking to now: "usb", "wifi", "desktop" or None
# Clips he plays unprompted. These tables say what sets one off; a clip that isn't in CLIPS_DIR is
# skipped. He plays at most one every CLIP_GAP seconds, none at night or at a meeting alarm, and while
# something needs you only the "waiting" ones. config.json: "auto_clips": false turns all of it off.
# While he's idle he does one thing about every IDLE_EVERY seconds: an idle clip if you're around,
# otherwise one of his own fidgets (the board leaves fidgeting to the bridge while it's connected).
CLIP_GAP = 120
IDLE_EVERY = (50, 70)
# Calm (the default; config.json "liveliness": "lively" for the old pace): an idle bit every 4-6 minutes, a fidget
# every 15-25, event clips (tests passed, pushed) at most every 10 minutes, and no celebration for a turn shorter
# than CALM_CELEBRATE_AFTER: a run of quick turns ends with one celebration, not one each.
CALM_IDLE_EVERY = (240, 360)
CALM_FIDGET_EVERY = (15 * 60, 25 * 60)
CALM_CLIP_GAP = 10 * 60
CALM_CELEBRATE_AFTER = 45
CALM_STREAK_GAP = 20                    # a new prompt this soon after a finish continues the same run of work


def calm():
    return read_config().get("liveliness", "calm") != "lively"


def idle_every():
    return random.uniform(*(CALM_IDLE_EVERY if calm() else IDLE_EVERY))


def fidget_every():
    return random.uniform(*(CALM_FIDGET_EVERY if calm() else FIDGET_EVERY))
FIDGETS = ["fidget_toss", "fidget_twitch", "fidget_bubble"]
CLIP_EVERY = {"done": 10 * 60, "waiting": 3 * 60, "limit": 60 * 60}    # least time between two of a kind
CLIP_COMMANDS = [                       # a Bash command Claude ran: (pattern, clip if it worked, clip if it failed)
    (r"\b(pytest|unittest|jest|vitest|mocha|rspec|phpunit|go test|cargo test|swift test|ctest|(npm|pnpm|yarn|bun)( run)? test|make (test|check))\b", "tests_pass", "tests_fail"),
    (r"\bgit push\b", "git_push", None),
    (r"\bgit (merge|rebase|pull|cherry-pick)\b", None, "merge_conflict"),
    (r"\bgit (revert|reset|restore)\b", "rollback", None),
    (r"\b(eslint|ruff|flake8|pylint|clippy|rubocop|shellcheck|prettier|(npm|pnpm|yarn|bun) run lint)\b", "lint_fluff", None),
    (r"\b(deploy|kubectl apply|terraform apply|ota\.py)\b", "deploy_lever", None),
    (r"\b((npm|pnpm|yarn|bun) run build|cargo build|go build|pio run|xcodebuild|docker build|tsc)\b", "build_bike", None),
]
CLIP_SETS = {
    "waiting": ["polite_cough", "sign_spinner", "semaphore", "paper_note", "doorbell", "tin_can_phone", "hourglass", "flare_gun",
                "bottle_message", "tumbleweed"],
    "done": ["confetti_cannon", "trophy", "mic_drop", "fireworks", "victory_lap", "crowd_surf", "medal", "champagne", "pinata", "slow_clap"],
    "meeting": ["tie_panic", "mute_button", "stand_up", "screen_share", "ringing_phone"],
    "slack": ["carrier_pigeon", "mailbox"],
    "tap": ["jelly_wobble", "whack_a_mole", "trapdoor", "jack_in_the_box", "magnet", "tuning_fork", "bowling_pin", "hiccups", "pinball", "fortune"],
    "idle": ["shadow_puppets", "knitting", "card_house", "hula_hoop", "spinning_plate", "sock_puppet", "dandelion", "yoyo", "bubblegum",
             "juggle", "counting_sheep", "dream_bubble", "calendar_avalanche", "sticky_notes", "raincloud", "snow_globe", "sunburn",
             "windy", "autumn_leaves", "snowman", "puddle", "rainbow", "thunder", "heatwave", "rubber_duck", "magnifying_glass", "wrench",
             "vacuum", "paint_roller", "telescope", "typewriter", "umbrella", "fishing_rod", "jetpack", "clone", "gravity_off",
             "shrink_ray", "portal", "origami", "taffy_stretch", "bubble_wrap", "rocket_launch", "invisible_box", "curtain_call",
             "paddle_rally", "falling_blocks", "brick_breaker", "snake_tail", "maze_chase", "descending_rows", "road_crossing",
             "block_bonk", "barrel_ladders", "rock_field", "cave_dig", "battle_menu", "health_bars", "kart_drift", "extra_life",
             "bow_of_the_ship", "boulder_run", "moon_bike", "rain_dance", "bullet_lean", "wire_drop", "cub_lift", "stair_run",
             "water_ripple", "floor_piano", "balloon_house", "shared_noodle", "boombox", "tower_climb", "crane_pose",
             "this_is_fine", "distracted", "nope_yep", "dinner_standoff", "obvious_outcome", "big_brain", "line_goes_up", "is_this",
             "two_buttons", "change_my_mind", "think_about_it", "take_my_money", "sip_tea", "rainbow_flight", "keyboard_solo",
             "dramatic_turn", "deal_with_it", "table_flip", "pointing_twins", "hedge_retreat", "fits_sits", "shelf_push", "cucumber",
             "panic_calm", "bottle_flip", "pocket_universe"],
}
CLIP_HOURS = [("morning_stretch", 6, 9.5), ("coffee", 7, 11), ("lunch", 12, 13.5), ("afternoon_slump", 14.5, 16),    # once a day each, the
              ("golden_hour", 17, 18.5), ("clock_out", 17.5, 20), ("night_light", 20, 22), ("midnight_snack", 22, 24)]  # first time you're around
# Slack, polled with your user token (see class SlackWatch). config.json: "slack_token" (xoxp-..., never
# logged), "slack_vips" (names as Slack shows them), optional "slack_vip_minutes" (how long a letter lasts).
SLACK_EVERY = 20                        # seconds between polls
SLACK_VIP_HOLD = 30 * 60                # a VIP's letter goes away by itself after this, read or not
PLANE_GAP = 60                          # at most one paper plane a minute, however many messages land
PLANE_FRESH = 10 * 60                   # older messages (the bridge was down, the Mac asleep) get no plane

os.makedirs(HOME, exist_ok=True)
try: os.chmod(HOME, 0o700)              # config (Slack token, calendar link), logs and state: yours alone
except OSError: pass
log = logging.getLogger("bridge")
log.setLevel(logging.INFO)
_h = logging.handlers.RotatingFileHandler(os.path.join(HOME, "bridge.log"), maxBytes=500_000, backupCount=2)
_h.setFormatter(logging.Formatter("%(asctime)s %(message)s"))
log.addHandler(_h)
if sys.stderr.isatty():          # under launchd stderr is bridge.out, which only needs crashes
    log.addHandler(logging.StreamHandler())


def command_clip(cmd, worked, payload):
    """The clip that goes with a Bash command Claude just ran, if there is one."""
    if re.search(r"\b(pip3?|brew|npm|pnpm|yarn|bun|cargo|apt(-get)?) (install|add|i)\b", cmd):
        return None
    if worked and re.search(r"\bgit (diff|show)\b", cmd) and len(json.dumps(payload.get("tool_response") or "")) > 20000:
        return "big_diff"
    for pattern, good, bad in CLIP_COMMANDS:
        if re.search(pattern, cmd):
            name = good if worked else bad
            return None if name == "merge_conflict" and "conflict" not in json.dumps(payload).lower() else name
    return None


# ---------- narration (Fox Buddy's speech bubble) ----------
# Fox Buddy can say what Claude is up to in a speech bubble. The bridge turns events into one short
# line each and sends them to the desktop app only ("n <json>": the board has no bubble). Nothing here is
# logged: a line can include a command or the start of Claude's reply.
QUICK_ASK_DIR = os.path.join(HOME, "ask")          # Fox Buddy's quick questions run here: never narrated
QUIET_PREFIX = "0000f0c5-"     # session ids of Fox Buddy's background checks (email, calendar, recaps): ignored entirely
RECAP_AFTER = 180              # a Claude Code turn that ran this long (seconds) gets a recap when it's done
FOX_TOOLS = os.path.join(HOME, "fox-tools.json")    # his extra tools; an entry's "act" is the work act he plays with it
_fox_acts = {"mtime": None, "acts": {}}


def fox_acts():
    """{server name: act} from fox-tools.json (re-read when it changes)."""
    try:
        m = os.path.getmtime(FOX_TOOLS)
    except OSError:
        return {}
    if m != _fox_acts["mtime"]:
        acts = {}
        try:
            for name, d in (json.load(open(FOX_TOOLS)).get("servers") or {}).items():
                act = isinstance(d, dict) and d.get("act")
                if isinstance(act, str) and re.fullmatch(r"[a-z]{1,20}", act) and re.fullmatch(r"[A-Za-z0-9_-]{1,64}", name):
                    acts[name] = act
        except (OSError, ValueError, AttributeError):
            pass
        _fox_acts.update(mtime=m, acts=acts)
    return _fox_acts["acts"]
APP_ID = re.compile(r"[A-Za-z0-9][A-Za-z0-9.\-]{2,100}")
CLAUDE_APP_ID = "com.anthropic.claudefordesktop"


def _short(s, n):
    s = " ".join(str(s or "").split())
    return s if len(s) <= n else s[:n - 1].rstrip() + "…"


def narrate_tool(tool, inp):
    """One line for what a tool call is doing ("Running `npm test`")."""
    inp = inp if isinstance(inp, dict) else {}
    name = lambda p: os.path.basename(str(p or "").rstrip("/")) or "a file"
    if tool == "Bash":
        return f"Running `{_short(inp.get('command'), 48)}`"
    if tool in ("Edit", "MultiEdit", "NotebookEdit"):
        return f"Editing {name(inp.get('file_path') or inp.get('notebook_path'))}"
    if tool == "Write":
        return f"Writing {name(inp.get('file_path'))}"
    if tool == "Read":
        return f"Reading {name(inp.get('file_path'))}"
    if tool in ("Grep", "Glob"):
        return f"Searching for {_short(inp.get('pattern'), 40)}"
    if tool == "WebSearch":
        return f"Searching the web for “{_short(inp.get('query'), 44)}”"
    if tool == "WebFetch":
        host = re.sub(r"^https?://", "", str(inp.get("url") or "")).split("/")[0]
        return f"Reading {_short(host, 40) or 'a web page'}"
    if tool in ("Task", "Agent"):
        return "Handing part of it to a helper"
    if tool in ("TodoWrite", "TaskCreate", "TaskUpdate"):
        return "Updating its to-do list"
    if tool == "AskUserQuestion":
        return "Has a question for you"
    if tool == "ExitPlanMode":
        return "Has a plan for you to check"
    return f"Using {_short(str(tool).replace('mcp__', '').replace('__', ' '), 40)}"


def last_reply(transcript_path, limit=140):
    """The first sentence or so of Claude's last reply in a Claude Code transcript (only from ~/.claude)."""
    try:
        real = os.path.realpath(transcript_path or "")
        if not real.endswith(".jsonl") or not real.startswith(os.path.realpath(os.path.expanduser("~/.claude")) + os.sep):
            return ""
        with open(real, "rb") as f:
            f.seek(0, 2); size = f.tell(); f.seek(max(0, size - 400_000))
            lines = f.read().decode("utf-8", "replace").splitlines()
        for line in reversed(lines):
            try: rec = json.loads(line)
            except ValueError: continue
            msg = rec.get("message") or {}
            if rec.get("type") != "assistant" or not isinstance(msg.get("content"), list):
                continue
            text = " ".join(b.get("text", "") for b in msg["content"] if isinstance(b, dict) and b.get("type") == "text").strip()
            if text:
                text = re.sub(r"[*_`#>]+", "", text)
                first = re.split(r"(?<=[.!?])\s", " ".join(text.split()), maxsplit=1)[0]
                return _short(first, limit)
    except Exception:
        pass
    return ""


def last_turn(transcript_path, limit=8000):
    """What you last asked a Claude Code session, and what it said and did since, as plain text for a recap
    (at most `limit` characters, the newest kept). Only from transcripts under ~/.claude; "" if unreadable."""
    try:
        real = os.path.realpath(transcript_path or "")
        if not real.endswith(".jsonl") or not real.startswith(os.path.realpath(os.path.expanduser("~/.claude")) + os.sep):
            return ""
        with open(real, "rb") as f:
            f.seek(0, 2); size = f.tell(); f.seek(max(0, size - 2_000_000))
            lines = f.read().decode("utf-8", "replace").splitlines()
        said, tools, asked = [], {}, ""
        for line in reversed(lines):
            try: rec = json.loads(line)
            except ValueError: continue
            msg = rec.get("message") or {}
            content = msg.get("content")
            if rec.get("type") == "user":
                if isinstance(content, str): asked = content
                elif isinstance(content, list) and any(isinstance(b, dict) and b.get("type") == "text" for b in content) \
                        and not any(isinstance(b, dict) and b.get("type") == "tool_result" for b in content):
                    asked = " ".join(b.get("text", "") for b in content if isinstance(b, dict) and b.get("type") == "text")
                if asked: break
                continue
            if rec.get("type") != "assistant" or not isinstance(content, list):
                continue
            for b in reversed(content):
                if not isinstance(b, dict): continue
                if b.get("type") == "text" and b.get("text", "").strip():
                    said.append(" ".join(b["text"].split()))
                elif b.get("type") == "tool_use":
                    name = str(b.get("name") or "tool").replace("mcp__", "").replace("__", " ")
                    tools[name] = tools.get(name, 0) + 1
        if not said and not tools:
            return ""
        out = "You asked: " + _short(" ".join(asked.split()), 1500) + "\n"
        if tools:
            out += "Tools used: " + ", ".join(f"{k} x{v}" for k, v in sorted(tools.items(), key=lambda kv: -kv[1])[:12]) + "\n"
        body = "\n".join(reversed(said))
        room = max(500, limit - len(out) - 20)
        if len(body) > room: body = "..." + body[-room:]
        return out + "Claude said:\n" + body
    except Exception:
        return ""


def desktop_clips():
    try:
        with open(DESKTOP_CLIPS) as f:
            return [n for n in json.load(f).get("clips", []) if re.fullmatch(r"[a-z0-9_]{1,40}", n)]
    except Exception:
        return []


def clip_names():
    names = {f[:-5] for f in (os.listdir(CLIPS_DIR) if os.path.isdir(CLIPS_DIR) else []) if re.fullmatch(r"[a-z0-9_]{1,40}\.clip", f)}
    if LINK["kind"] == "desktop":
        names |= set(desktop_clips())
    return sorted(names)


def read_config():
    try:
        with open(CONFIG_FILE) as f:
            return json.load(f)
    except Exception:
        return {}


class Device:
    """Owns the link to the board: USB serial when it's plugged in, otherwise Wi-Fi (TCP to
    lump.local:4210, with "lump_token" in config.json).
    Reconnects when the board is unplugged, reboots or drops off the network, and moves back to
    USB as soon as a cable appears."""

    USB_CHECK = 5                      # while on Wi-Fi, look for a USB cable this often (seconds)

    def __init__(self, on_ready, on_line=None):
        self.ser, self.lock, self.on_ready, self.on_line = None, threading.Lock(), on_ready, on_line
        self.link, self._last_err = None, {}
        threading.Thread(target=self._run, daemon=True).start()

    @property
    def connected(self):
        return self.ser is not None

    @staticmethod
    def usb_ports():
        return sorted(glob.glob("/dev/cu.usbmodem*"))

    def _targets(self):
        if os.environ.get("DESKBUDDY_PORT"):
            return [os.environ["DESKBUDDY_PORT"]]
        cfg = read_config()
        net = [f"socket://{cfg.get('lump_host') or 'lump.local'}:{NET_PORT}"] if cfg.get("lump_token") else []
        desktop = [f"socket://{DESKTOP_HOST}:{NET_PORT}"] if cfg.get("desktop_lump") else []
        # USB boards are left alone: Fox Buddy has no Lump board, and a Fox Cube on USB is the Cube
        # class's (it speaks a different protocol: this one's "o 1 0 0" overlay once reset its orientation).
        return desktop + net

    def _fail(self, p, e):
        msg = str(e)
        if self._last_err.get(p) != msg:   # a missing board is retried every few seconds: say it once
            self._last_err[p] = msg
            log.info("can't open %s: %s", p, msg)

    def _open(self):
        for p in self._targets():
            try:
                if p.startswith("socket://"):
                    import socket as so
                    # look up lump.local as IPv4 only: a general lookup waits 5 s for an IPv6
                    # answer the board never gives
                    host, port = p[len("socket://"):].rsplit(":", 1)
                    ip = so.getaddrinfo(host, int(port), so.AF_INET, so.SOCK_STREAM)[0][4][0]
                    s = serial.serial_for_url(f"socket://{ip}:{port}", timeout=0.3) if serial else PlainSocket(ip, port, 0.3)
                    sock = getattr(s, "_socket", None)
                    if sock:                   # notice a board that vanished from the network
                        sock.setsockopt(so.SOL_SOCKET, so.SO_KEEPALIVE, 1)
                        for opt, v in (("TCP_KEEPALIVE", 10), ("TCP_KEEPIDLE", 10), ("TCP_KEEPINTVL", 5), ("TCP_KEEPCNT", 3)):
                            if hasattr(so, opt):
                                try: sock.setsockopt(so.IPPROTO_TCP, getattr(so, opt), v)
                                except OSError: pass
                    s.write(f"k {read_config().get('lump_token', '')}\n".encode())
                    self.link = "desktop" if ip == DESKTOP_HOST else "wifi"
                else:
                    if serial is None:
                        raise OSError("a board on USB needs pyserial (tools/install_bridge.sh installs it)")
                    s = serial.Serial(); s.port, s.baudrate, s.timeout = p, 115200, 0.3
                    s.dtr = False; s.rts = False      # don't reset the board when opening
                    s.open()
                    self.link = "usb"
                self._last_err.pop(p, None)
                LINK["kind"] = self.link
                log.info("connected to %s", p)
                return s
            except Exception as e:
                self._fail(p, e)
        return None

    def _drop(self, why):
        log.info("%s", why)
        with self.lock:
            try: self.ser.close()
            except Exception: pass
            self.ser, self.link = None, None
            LINK["kind"] = None

    def _run(self):
        buf, usb_checked = b"", 0.0
        while True:
            if not self.ser:
                buf = b""
                self.ser = self._open()
                if not self.ser:
                    time.sleep(3); continue
                time.sleep(0.3); self._call(self.on_ready)
            if self.link == "wifi" and time.time() - usb_checked > self.USB_CHECK:
                usb_checked = time.time()
                if self.usb_ports() and not os.environ.get("DESKBUDDY_PORT"):
                    self._drop("USB cable found: switching from Wi-Fi"); continue
            try:
                buf += self.ser.read(256)
                while b"\n" in buf:
                    line, buf = buf.split(b"\n", 1)
                    text = line.decode(errors="replace").strip()
                    if text:
                        log.info("board: %s", text)
                    # board rebooted, or it had given up on us (no heartbeat) and gone its own way
                    if "lump ready" in text or text == "resync":
                        self._call(self.on_ready)
                    elif (text == "tap" or text.startswith(("gag ", "clip gone ", "tapclip "))) and self.on_line:
                        self._call(self.on_line, text)
                    elif text == "err pairing":
                        log.info("the board refused our pairing token: run tools/wifi_setup.py again")
            except Exception as e:
                self._drop(f"{self.link or 'link'} lost: {e}")

    @staticmethod
    def _call(fn, *a):
        """Run a bridge callback; a bug in one must not take down the serial reader."""
        try: fn(*a)
        except Exception: log.exception("serial callback failed")

    def send(self, cmd, quiet=False):
        with self.lock:
            if not self.ser:
                return False
            try:
                self.ser.write((cmd + "\n").encode()); self.ser.flush()
                if not quiet: log.info("-> %s", cmd)
                return True
            except Exception as e:
                log.info("write failed: %s", e); return False


class Calendar:
    """Polls your Google Calendar's private iCal link (config.json "calendar_ics") every 5 minutes
    and writes the next day and a half of timed meetings to meetings.json, which drives the
    teal countdown and the "meeting time" animation. Recurring meetings are expanded properly;
    all-day events, cancelled events, events marked "free", and (if "my_email" is set)
    meetings you've declined are skipped. Nothing leaves your Mac except the fetch itself."""

    def __init__(self):
        self.wake = threading.Event()
        threading.Thread(target=self._run, daemon=True).start()

    def refresh_now(self):
        self.wake.set()

    def _run(self):
        while True:
            try:
                self.refresh()
            except Exception as e:
                log.info("calendar refresh failed: %s", e)
            self.wake.wait(CALENDAR_EVERY)        # or sooner if someone asks (POST /calendar)
            self.wake.clear()

    def refresh(self):
        try:
            cfg = json.load(open(CONFIG_FILE))
        except Exception:
            return
        url = (cfg.get("calendar_ics") or "").strip()
        if not url:
            return
        import datetime, urllib.request
        try:
            import icalendar, recurring_ical_events
        except ImportError:
            log.info("calendar_ics needs the icalendar packages (tools/install_bridge.sh installs them)"); return
        data = urllib.request.urlopen(url, timeout=20).read()
        cal = icalendar.Calendar.from_ical(data)
        now = datetime.datetime.now(datetime.timezone.utc)
        me = (cfg.get("my_email") or "").strip().lower()
        out = []
        for e in recurring_ical_events.of(cal).between(now - datetime.timedelta(hours=1), now + datetime.timedelta(hours=36)):
            st = e.get("DTSTART").dt
            if not isinstance(st, datetime.datetime):
                continue                                   # all-day
            if str(e.get("STATUS", "")).upper() == "CANCELLED" or str(e.get("TRANSP", "")).upper() == "TRANSPARENT":
                continue
            if me:
                atts = e.get("ATTENDEE") or []
                atts = atts if isinstance(atts, list) else [atts]
                if any(me in str(a).lower() and str(a.params.get("PARTSTAT", "")).upper() == "DECLINED" for a in atts):
                    continue
            en = e.get("DTEND").dt if e.get("DTEND") else st + datetime.timedelta(minutes=30)
            if st.tzinfo is None: st = st.astimezone()
            if en.tzinfo is None: en = en.astimezone()
            out.append({"start": st.timestamp(), "end": en.timestamp(), "title": str(e.get("SUMMARY", ""))[:80]})
        out.sort(key=lambda m: m["start"])
        tmp = MEETINGS_FILE + ".tmp"
        with open(tmp, "w") as f:
            json.dump(out, f)
        os.replace(tmp, MEETINGS_FILE)
        log.info("calendar: %d upcoming meetings", len(out))


# ---- Claude accounts ----
# Claude Switcher runs each account as its own copy of the Claude app: personal with the default
# folders, any other with --user-data-dir=~/Library/Application Support/Claude-<Name> and
# CLAUDE_CONFIG_DIR=~/.claude-<name>. Personal is the plain default everywhere in the bridge; another
# account's Chat/Cowork sessions are "app:<account>:<name>" and its usage keys "<account>:five_hour".
PERSONAL = "personal"
APP_SUPPORT = os.path.expanduser("~/Library/Application Support")


def account_of_config(path):
    """The account behind a Claude Code path, e.g. a hook's transcript_path (~/.claude-work/... -> work)."""
    m = re.search(r"/\.claude-([^/]+)/", path or "")
    return m.group(1).lower() if m else PERSONAL


def account_of_data_dir(path):
    """The account behind a Claude app data folder (.../Application Support/Claude-Work -> work)."""
    name = os.path.basename((path or "").rstrip("/"))
    return name[len("Claude-"):].lower() if name.startswith("Claude-") else PERSONAL


def account_of_pid(pid):
    """Which account a running copy of the Claude app belongs to (from its --user-data-dir)."""
    try:
        cmd = subprocess.run(["ps", "-o", "command=", "-p", str(pid)], capture_output=True, text=True, timeout=2).stdout
    except Exception:
        return None
    m = re.search(r"--user-data-dir=(.+?)(?= --|$)", cmd.strip())
    return account_of_data_dir(m.group(1)) if m else PERSONAL


class Focus:
    """What you're looking at: whether the Claude app is in front, and which Code session it shows.

    The desktop app logs "LocalSessions.setFocusedSession: sessionId=local_…" whenever you switch
    Code sessions, and keeps a small file per session (claude-code-sessions/…/local_….json) whose
    cliSessionId is the session_id the hooks report. Chat/Cowork pages on screen come from the
    app watcher instead (AppPages.visible).

    With two accounts running, both copies of the app write to the same log. A session id says
    which copy it came from (its file is in that copy's data folder); "null" (no Code session
    showing) doesn't, so it's put down to the copy in front, or the one that was in front last."""

    LOGS = os.path.expanduser("~/Library/Logs/Claude")
    SUPPORT = APP_SUPPORT                 # Claude/ (personal), Claude-Work/ ... each with claude-code-sessions/
    FOCUS_RE = re.compile(r"setFocusedSession: sessionId=(local_[0-9a-f-]+|null)")

    def __init__(self, start=True):
        self.front, self._log, self._pos, self._map = False, None, 0, {}
        self.account, self.last_account = None, PERSONAL   # the Claude copy in front (None: none is), and the last one that was
        self.focused = {}                                 # account -> cli session id showing in that copy's Code tab
        self._pids = {}
        if start:
            threading.Thread(target=self._run, daemon=True).start()

    @property
    def code_session(self):
        """The Code session showing in the Claude copy in front (or the one in front last)."""
        return self.focused.get(self.account or self.last_account)

    def _cli_id(self, local):
        """(account, cliSessionId) for a desktop Code session; misses aren't cached (the file may come later)."""
        if local not in self._map:
            files = glob.glob(os.path.join(glob.escape(self.SUPPORT), "Claude*", "claude-code-sessions", "*", "*", local + ".json"))
            if not files:
                return None, None
            path = files[0]
            acct = account_of_data_dir(path[:path.index(os.sep + "claude-code-sessions" + os.sep)])
            try:
                with open(path) as f: self._map[local] = (acct, json.load(f).get("cliSessionId"))
            except Exception: return acct, None
        return self._map[local]

    def _apply(self, local):
        if local == "null":
            self.focused[self.account or self.last_account] = None
            return
        acct, cli = self._cli_id(local)
        self.focused[acct or self.account or self.last_account] = cli

    def set_front(self, account):
        """account: the Claude copy now in front, or None when another app is."""
        self.front, self.account = account is not None, account
        if account:
            self.last_account = account

    def _front_account(self, info):
        """From `lsappinfo info -only bundleid -only pid` output: the Claude copy in front, or None."""
        if "com.anthropic.claudefordesktop" not in info:
            return None
        m = re.search(r'"pid"=(\d+)', info)
        if not m:
            return PERSONAL
        pid = int(m.group(1))
        if pid not in self._pids:
            if len(self._pids) > 50: self._pids.clear()
            self._pids[pid] = account_of_pid(pid)
        return self._pids[pid] or PERSONAL

    def _poll_log(self):
        logs = sorted(glob.glob(os.path.join(self.LOGS, "main*.log")), key=os.path.getmtime)
        if not logs: return
        if logs[-1] != self._log:                    # first run or the app rotated its log
            self._log = logs[-1]
            size = os.path.getsize(self._log)
            with open(self._log, "rb") as f:          # catch up from the recent past
                f.seek(max(0, size - 4_000_000)); hits = self.FOCUS_RE.findall(f.read().decode(errors="replace"))
            if hits: self._apply(hits[-1])
            self._pos = size
            return
        size = os.path.getsize(self._log)
        if size < self._pos: self._pos = 0
        if size > self._pos:
            with open(self._log, "rb") as f:
                f.seek(self._pos); hits = self.FOCUS_RE.findall(f.read().decode(errors="replace"))
            self._pos = size
            if hits: self._apply(hits[-1])

    def _run(self):
        import subprocess
        while True:
            try:
                info = subprocess.run(["lsappinfo", "info", "-only", "bundleid", "-only", "pid", subprocess.run(["lsappinfo", "front"], capture_output=True, text=True).stdout.strip()],
                                      capture_output=True, text=True, timeout=2).stdout
                self.set_front(self._front_account(info))
                self._poll_log()
            except Exception as e:
                log.info("focus check failed: %s", e)
            time.sleep(1.5)


class Sounds:
    """Plays sounds through afplay. Settings are re-read whenever sounds.json changes, so
    flipping "enabled" (Claude Switcher, POST /sound, or by hand) takes effect immediately.
      {"enabled": true, "volume": 1.0, "quiet_at_night": true,
       "moments": {"needs_you": {"on": true, "pick": ["a", "c"]}, ...}}
    Several picks: a random one each time, never the same one twice in a row."""

    def __init__(self):
        self.lock, self.cfg, self.mtime = threading.Lock(), {}, None
        self.last_any, self.last_at, self.last_pick, self.proc = 0.0, {}, {}, None
        self.gag_until, self.gag_timer = 0.0, None             # a gag's sound is playing (or about to) until then

    def settings(self):
        try:
            m = os.path.getmtime(SOUNDS_FILE)
            if m != self.mtime:
                with open(SOUNDS_FILE) as f:
                    self.cfg = json.load(f)
                self.mtime = m
        except FileNotFoundError:
            self.cfg, self.mtime = {}, None
        except Exception as e:
            log.info("can't read %s: %s", SOUNDS_FILE, e)     # keep the last good settings
        return self.cfg

    def set_enabled(self, value):
        with self.lock:
            cfg = dict(self.settings())
            cfg["enabled"] = (not cfg.get("enabled", False)) if value == "toggle" else bool(value)
            tmp = SOUNDS_FILE + ".tmp"
            with open(tmp, "w") as f:
                json.dump(cfg, f, indent=2)
            os.replace(tmp, SOUNDS_FILE)
            log.info("sounds %s", "on" if cfg["enabled"] else "off")
            return cfg["enabled"]

    def play(self, moment, force=False):
        """Play one of the picked versions of a moment. force skips every check (for testing)."""
        if not re.fullmatch(r"[a-z0-9_]{1,60}", moment or ""):
            return False                                       # a name, never a path
        with self.lock:
            cfg, now = self.settings(), time.time()
            m = (cfg.get("moments") or {}).get(moment, {})
            picks = m.get("pick") or []
            if not force:
                if not cfg.get("enabled") or not m.get("on") or not picks:
                    return False                              # switched off: nothing worth logging
                why = ("same sound %.0fs ago" % (now - self.last_at[moment]) if now - self.last_at.get(moment, 0) < SOUND_REPEAT else
                       "another sound %.1fs ago" % (now - self.last_any) if now - self.last_any < SOUND_GAP and moment not in URGENT_SOUNDS else
                       "a gag is playing" if now < self.gag_until and moment not in URGENT_SOUNDS else None)   # don't talk over a gag
                if why:
                    log.info("sound %s skipped: %s", moment, why); return False
            if not picks:
                picks = sorted(os.path.basename(p)[len(moment) + 1:-4] for p in glob.glob(os.path.join(SOUNDS_DIR, moment + "_?.wav")))
            pool = [k for k in picks if k != self.last_pick.get(moment)] or picks
            if not pool:
                return False
            k = random.choice(pool)
            path = os.path.join(SOUNDS_DIR, f"{moment}_{k}.wav")
            if not os.path.exists(path):
                log.info("sound %s missing", path)
                return False
            if self.proc and self.proc.poll() is None:
                self.proc.terminate()                         # one voice at a time
            try:
                self.proc = subprocess.Popen(["afplay", "-v", str(cfg.get("volume", 1.0)), path],
                                             stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
            except Exception as e:
                log.info("afplay failed: %s", e); return False
            self.last_any = self.last_at[moment] = now
            self.last_pick[moment] = k
            log.info("sound %s %s", moment, k)
            return True


    def play_gag(self, event, force=False):
        """The board started a gag (event "tap_<gag>_<mood>"): play its sound in step with the drawings,
        at the volume from sounds.json. On/off: "enabled" and the "tap_gags" moment (on if missing)."""
        if not re.fullmatch(r"tap_[a-z0-9_]{1,60}", event or ""):
            return False                                       # a name, never a path
        gag, _, mood = event[4:].rpartition("_")
        if gag == "prep" and mood == "meeting":
            gag = "prep_alarm"                                # at the alarm itself, prep starts with the clock ringing
        path = os.path.join(SOUNDS_DIR, f"tap_{gag}.wav")
        with self.lock:
            cfg = self.settings()
            if not force and (not cfg.get("enabled") or not (cfg.get("moments") or {}).get("tap_gags", {"on": True}).get("on", True)):
                return False
            if not os.path.exists(path):
                log.info("sound %s missing", path); return False
            try:
                with wave.open(path) as w:
                    length = w.getnframes() / w.getframerate()
            except Exception:
                length = 5.0
            delay = max(0.0, (0 if gag == "startle" else GAG_LEAD) - AFPLAY_LAG)
            if self.gag_timer:
                self.gag_timer.cancel()
            self.gag_until = time.time() + delay + length
            self.gag_timer = threading.Timer(delay, self._start_gag, (path, gag))
            self.gag_timer.daemon = True
            self.gag_timer.start()
            return True

    def _start_gag(self, path, gag):
        with self.lock:
            volume = self.settings().get("volume", 1.0)          # read now, so a just-moved slider counts
            if self.proc and self.proc.poll() is None:
                self.proc.terminate()                         # one voice at a time
            try:
                self.proc = subprocess.Popen(["afplay", "-v", str(volume), path], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
            except Exception as e:
                log.info("afplay failed: %s", e); return
            self.last_any = time.time()
            log.info("sound gag %s (volume %s)", gag, volume)


def _hex(c): return [int(c[i:i + 2], 16) for i in (0, 2, 4)]
def _mix(a, b, k): A, B = _hex(a), _hex(b); return "".join(f"{round(x + (y - x) * k):02X}" for x, y in zip(A, B))


# --- vivid blending: OKLCH, around the colour wheel (a straight RGB blend from orange toward
# blue/teal passes through grey). (Same maths as the original desk-buddy colour lab.)
def _s2l(c): return c / 12.92 if c <= 0.04045 else ((c + 0.055) / 1.055) ** 2.4
def _l2s(c): return 12.92 * c if c <= 0.0031308 else 1.055 * c ** (1 / 2.4) - 0.055


def hex_to_oklch(h):
    import math
    r, g, b = (_s2l(int(h[i:i + 2], 16) / 255) for i in (0, 2, 4))
    l = (0.4122214708 * r + 0.5363325363 * g + 0.0514459929 * b) ** (1 / 3)
    m = (0.2119034982 * r + 0.6806995451 * g + 0.1073969566 * b) ** (1 / 3)
    s = (0.0883024619 * r + 0.2817188376 * g + 0.6299787005 * b) ** (1 / 3)
    L = 0.2104542553 * l + 0.7936177850 * m - 0.0040720468 * s
    A = 1.9779984951 * l - 2.4285922050 * m + 0.4505937099 * s
    B = 0.0259040371 * l + 0.7827717662 * m - 0.8086757660 * s
    return L, math.hypot(A, B), (math.degrees(math.atan2(B, A)) + 360) % 360


def oklch_to_hex(L, C, H):
    import math
    for _ in range(40):                       # pull chroma in until it fits sRGB
        A, B = C * math.cos(math.radians(H)), C * math.sin(math.radians(H))
        l = (L + 0.3963377774 * A + 0.2158037573 * B) ** 3
        m = (L - 0.1055613458 * A - 0.0638541728 * B) ** 3
        s = (L - 0.0894841775 * A - 1.2914855480 * B) ** 3
        rgb = [4.0767416621 * l - 3.3077115913 * m + 0.2309699292 * s,
               -1.2684380046 * l + 2.6097574011 * m - 0.3413193965 * s,
               -0.0041960863 * l - 0.7034186147 * m + 1.7076147010 * s]
        if all(-0.002 <= v <= 1.002 for v in rgb):
            return "".join(f"{round(_l2s(min(1, max(0, v))) * 255):02X}" for v in rgb)
        C *= 0.93
    return "888888"


def meeting_blend(base, t):
    """Countdown colour: from his current colour, hue going down (through pink and purple) to blue."""
    L1, C1, H1 = hex_to_oklch(base)
    L2, C2, H2 = hex_to_oklch(MEETING_COLOUR)
    dh = H2 - H1
    if dh > 0: dh -= 360
    return oklch_to_hex(L1 + (L2 - L1) * t, max(0.13, C1 + (C2 - C1) * t), (H1 + dh * t + 360) % 360)


def usage_colour(frac):
    frac = max(0.0, min(1.0, frac))
    for (f0, c0), (f1, c1) in zip(USAGE_STOPS, USAGE_STOPS[1:]):
        if frac <= f1:
            return _mix(c0, c1, 0 if f1 == f0 else (frac - f0) / (f1 - f0))
    return USAGE_STOPS[-1][1]


class Buddy:
    def __init__(self, dev=None, focus=None, sounds=None, start=True):
        self.lock = threading.Lock()
        self.sessions = {}            # session_id -> {"state", "t", "cwd"}
        self.last_event = 0.0
        self.sent_mood = None
        self.sent_overlay = None
        self.celebrate_until = 0.0
        self.usage = {}                # from the status line: five_hour / seven_day pct + resets
        self.sent_colour = None
        self.sent_prep = None          # meeting countdown flag last sent (p 0 / p 1)
        self.meeting_alerted = set()   # meeting start times we've already announced
        self.last_oops = 0.0
        self.resync_at = 0.0
        self.sounds = sounds or Sounds()
        self.last_active = 0.0         # last time you did something (prompt, answer, new session)
        self.last_up = time.time()     # last time he was showing anything but sleep (night waits NIGHT_SETTLE after it)
        self.goodnight_night = None    # which night we've already said goodnight for
        self.woke_at = 0.0
        self.working_since, self.long_played = None, False
        self.next_fidget = time.time() + fidget_every()
        self.focus = focus or Focus()
        self.meeting_dismissed = set()            # meeting starts you've tapped to silence
        self.last_beat = 0.0
        self.saved = None                         # last state.json we wrote
        self.letters = {}                         # Slack: VIP DMs you haven't read, channel -> {"from", "ts", "since"}
        self.last_plane = 0.0
        self.clips_sent = {}                      # clip name -> file time of the copy the board has
        self.last_clip, self.clip_kind, self.recent_clips = 0.0, {}, []    # clips played unprompted: when, by kind, which
        self.clip_days = {}                       # time-of-day clip -> the day it last played
        self.meeting_clipped = set()              # meeting starts he's already done a clip for
        self.taps_loaded = 0.0
        self.next_idle = time.time() + idle_every()
        self.load_state()
        self.dev = dev or Device(self.resend, self.board_line)
        if start:
            threading.Thread(target=self._tick, daemon=True).start()

    # ---- surviving restarts ----
    # Code sessions, usage readings and a few "already done that" markers are kept in state.json so
    # reinstalling or restarting the bridge doesn't forget a pending "needs you" or unread result.
    # Chat/Cowork ("app:") sessions aren't kept: the app watcher re-reports them within seconds.
    def state_locked(self):
        return {"sessions": {k: v for k, v in self.sessions.items() if not k.startswith(("app:", "web:"))},
                "usage": self.usage, "last_event": self.last_event, "last_active": self.last_active,
                "goodnight_night": self.goodnight_night,
                "meeting_dismissed": sorted(self.meeting_dismissed), "meeting_alerted": sorted(self.meeting_alerted),
                "letters": self.letters, "clip_days": self.clip_days}

    def save_state(self):
        with self.lock:
            data = json.dumps(self.state_locked(), sort_keys=True)
        if data == self.saved:
            return
        tmp = STATE_FILE + ".tmp"
        with open(tmp, "w") as f:
            f.write(data)
        os.replace(tmp, STATE_FILE)
        self.saved = data

    def load_state(self):
        try:
            with open(STATE_FILE) as f:
                st = json.load(f)
        except FileNotFoundError:
            return
        except Exception as e:
            log.info("ignoring unreadable %s: %s", STATE_FILE, e); return
        now = time.time()
        self.sessions = {k: v for k, v in (st.get("sessions") or {}).items()
                         if isinstance(v, dict) and now - v.get("t", 0) < FORGET}
        self.usage = st.get("usage") or {}
        self.last_event = st.get("last_event", 0.0)
        self.last_active = st.get("last_active", 0.0)
        self.goodnight_night = st.get("goodnight_night")
        self.meeting_dismissed = set(st.get("meeting_dismissed") or [])
        self.meeting_alerted = set(st.get("meeting_alerted") or [])
        self.letters = {k: v for k, v in (st.get("letters") or {}).items() if isinstance(v, dict) and v.get("since")}
        self.clip_days = st.get("clip_days") or {}
        log.info("restored %d session(s) from %s", len(self.sessions), STATE_FILE)

    # ---- session bookkeeping ----
    def hook(self, p, app=None):
        ev, sid, now = p.get("hook_event_name", ""), p.get("session_id", "?"), time.time()
        if str(sid).startswith(QUIET_PREFIX):
            return                                    # one of Fox Buddy's own background checks: not something to show
        event = None
        say = None                                    # what to put in Fox Buddy's speech bubble, if anything
        with self.lock:
            fresh = now - self.last_event > HELLO_AFTER
            self.last_event = now
            s = self.sessions.setdefault(sid, {"state": "idle", "t": now, "cwd": p.get("cwd", "")})
            if app and APP_ID.fullmatch(app) and "app" not in s:
                s["app"] = app                          # the terminal (or editor) it runs in, for "Show me"
            if p.get("transcript_path"):
                s["account"] = account_of_config(p["transcript_path"])
            state = None
            if ev == "SessionStart":
                state = "idle"
                if p.get("source") in (None, "startup", "resume"):
                    self.last_active = now
                if fresh and self.mood_locked(now) in ("idle", "night"):
                    event = "hello"
            elif ev == "UserPromptSubmit":
                state = "working"
                s["asked"] = now                # for a recap, if this turn runs long
                if now - s.get("done_at", 0) > CALM_STREAK_GAP or "run_start" not in s:
                    s["run_start"] = now        # a new run of work (a quick follow-up continues the last one)
                s.pop("unseen", None)           # you're back in this session: result seen
                self.last_active = now
                self.sound("on_it")
            elif ev == "PreToolUse":
                state = "alert" if p.get("tool_name") in ("AskUserQuestion", "ExitPlanMode") else "working"
            elif ev in ("PermissionRequest", "Elicitation"):
                state = "alert"
            elif ev in ("PostToolUse", "PermissionDenied", "ElicitationResult"):
                state = "working"
            elif ev == "PostToolUseFailure":
                state = "working"
                if now - self.last_oops > OOPS_GAP and not p.get("is_interrupt"):
                    event = "oops"                # only played if he's showing "working" (see below)
            elif ev == "Notification":
                kind = (p.get("notification_type") or "").lower()
                if kind in NEEDS_YOU:
                    state = "alert"
                # idle_prompt ("still waiting for your input") and the rest aren't new requests: ignore
            elif ev in ("Stop", "StopFailure"):
                state = "done"
            elif ev == "SessionEnd":
                self.sessions.pop(sid, None)
            # The fox's own chat using one of his extra tools that has an "act" (fox-tools.json): he plays that
            # work act until the chat's turn is done.
            act_line = None
            if os.path.realpath(s.get("cwd") or "/") == os.path.realpath(QUICK_ASK_DIR):
                m = re.match(r"mcp__([A-Za-z0-9_-]+)__", str(p.get("tool_name") or ""))
                act = None
                if m and ev == "PreToolUse":
                    act = "printer" if p.get("tool_name") == "mcp__foxbuddy__printer" else fox_acts().get(m.group(1))
                if act and s.get("act") != act:
                    s["act"] = act; act_line = "a " + act
                elif ev in ("Stop", "StopFailure", "SessionEnd") and s.pop("act", None):
                    act_line = "a -"
            prev = s.get("state")
            if state:
                self._set(s, state, now)
            say = self.narration(p, ev, s, prev, state)
            if event == "oops":
                # a failure never interrupts "needs you": only show it while he's working
                if self.base_locked(now) == "working":
                    self.last_oops = now
                else:
                    event = None
            log.info("hook %s %s%s -> %s", ev, sid[:8], "" if s.get("account", PERSONAL) == PERSONAL else " (%s)" % s["account"], state or "-")
        clip = None
        if ev in ("PostToolUse", "PostToolUseFailure") and p.get("tool_name") == "Bash":
            name = command_clip((p.get("tool_input") or {}).get("command") or "", ev == "PostToolUse", p)
            clip = name and self.auto_clip("command", [name])
        elif ev == "Stop":
            clip = self.auto_clip("done", CLIP_SETS["done"])
        if event and not (clip and event == "oops"):    # a clip about the failure stands in for the plain "oops"
            self.event(event)
            self.sound({"hello": "hello", "oops": "uh_oh"}[event])
        self.update()
        if act_line and getattr(self.dev, "link", None) == "desktop":
            self.dev.send(act_line, quiet=True)
        if say:
            self.narrate(*say)

    def narration(self, p, ev, s, prev, state):
        """(text, kind, jump) for Fox Buddy's bubble, or None. Called with the lock held."""
        cwd = p.get("cwd") or s.get("cwd") or ""
        if os.path.realpath(cwd or "/") == os.path.realpath(QUICK_ASK_DIR):
            return None                                  # the fox's own quick question: the bubble has the answer already
        project = os.path.basename(cwd.rstrip("/")) or "Claude"
        jump = {"app": s["app"]} if s.get("app") else None
        if ev == "UserPromptSubmit":
            return (f"{project}: on it", "working", jump)
        if ev == "PreToolUse":
            return (f"{project}: {narrate_tool(p.get('tool_name'), p.get('tool_input'))}", "needs" if state == "alert" else "working", jump)
        if ev == "PermissionRequest" or (ev == "Notification" and state == "alert"):
            if p.get("message"): why = p["message"]                     # Claude Code's own words ("Claude needs your permission to use Bash")
            elif p.get("tool_name"): why = "needs your OK: " + narrate_tool(p.get("tool_name"), p.get("tool_input"))
            else: why = "needs you"
            return (f"{project}: {_short(why, 110)}", "needs", jump)
        if ev == "Elicitation":
            return (f"{project}: has a question for you", "needs", jump)
        if ev == "Stop" and prev != "done":
            reply = last_reply(p.get("transcript_path"))
            extra = None
            if s.get("asked") and time.time() - s["asked"] >= RECAP_AFTER:
                turn = last_turn(p.get("transcript_path"))
                if turn: extra = {"recap": turn}
            s.pop("asked", None)
            return (f"{project} is done" + (f": {reply}" if reply else "."), "done", jump, extra)
        if ev == "StopFailure":
            return (f"{project} stopped with an error.", "done", jump)
        return None

    def narrate(self, text, kind, jump=None, extra=None):
        """Send a line to Fox Buddy's speech bubble. Busy chatter is thinned out; needs-you and done always go."""
        if getattr(self.dev, "link", None) != "desktop":
            return
        now = time.time()
        if kind == "working":
            last = getattr(self, "_last_narration", ("", 0.0))
            if text == last[0]:
                return
            wait = 2.5 - (now - last[1])
            if wait > 0:                                # too soon after the last line: show the latest one when it's time
                self._narration_next = (text, kind, jump)
                if not getattr(self, "_narration_timer", None):
                    def later():
                        self._narration_timer = None
                        nxt, self._narration_next = getattr(self, "_narration_next", None), None
                        if nxt: self.narrate(*nxt)
                    self._narration_timer = threading.Timer(wait, later); self._narration_timer.daemon = True; self._narration_timer.start()
                return
            self._last_narration = (text, now)
        else:
            self._narration_next = None                 # needs-you / done supersede any busy line still waiting
            self._last_narration = (text, now)
        self.dev.send("n " + json.dumps({"text": text, "kind": kind, "jump": jump, **(extra or {})}, ensure_ascii=False), quiet=True)

    def external(self, sid, state, stale=None, account=PERSONAL):
        """State from a non-hook source (the app watcher for Chat and Cowork)."""
        now = time.time()
        with self.lock:
            fresh = now - self.last_event > HELLO_AFTER
            self.last_event = now
            s = self.sessions.setdefault(sid, {"state": "idle", "t": now, "cwd": ""})
            s["account"] = account
            if state in ("working", "alert") and s.get("state") == "done":
                s.pop("unseen", None)           # a new message in that conversation: result seen
            if state == "working" and s.get("state") in ("idle", "done"):
                self.last_active = now          # you just sent a message there
            prev = s.get("state")
            self._set(s, state, now)
            s["stale"] = stale
            log.info("app %s -> %s", sid[:40], state)
        self.update()
        if state != prev and state in ("alert", "done"):
            where = "claude.ai" if sid.startswith("web:") else "the Claude app"
            jump = {"web": sid[4:]} if sid.startswith("web:") else {"app": CLAUDE_APP_ID}
            self.narrate(f"A chat in {where} needs you." if state == "alert" else f"A chat in {where} is done.", "needs" if state == "alert" else "done", jump)

    def forget(self, sid):
        with self.lock:
            if self.sessions.pop(sid, None) is not None:
                log.info("app %s -> gone", sid[:40])
        self.update()

    # ---- Slack ----
    def letter_hold(self):
        try: return float(read_config().get("slack_vip_minutes") or 0) * 60 or SLACK_VIP_HOLD
        except (TypeError, ValueError): return SLACK_VIP_HOLD

    def letters_locked(self, now):
        """VIP letters still worth holding up (each lasts until read, or letter_hold() at most). A timed-out
        one is kept, marked expired, so the same unread message doesn't bring it straight back."""
        hold = self.letter_hold()
        for l in self.letters.values():
            if not l.get("expired") and now - l["since"] > hold:
                log.info("slack: letter from %s timed out", l.get("from"))
                l["expired"] = True
        return {ch: l for ch, l in self.letters.items() if not l.get("expired")}

    def slack_letter(self, ch, sender, ts):
        """An unread DM from a VIP (ts: Slack's id for the newest one). He holds up a letter."""
        with self.lock:
            if (self.letters.get(ch) or {}).get("ts") == ts:
                return False
            new = ch not in self.letters_locked(time.time())
            self.letters[ch] = {"from": sender, "ts": ts, "since": time.time()}
        log.info("slack: letter from %s", sender)
        if new:
            self.sound("slack_vip")
        self.update()
        return True

    def slack_read(self, ch):
        """Slack no longer counts that VIP's DM as unread: put the letter away."""
        with self.lock:
            l = self.letters.pop(ch, None)
        if l:
            log.info("slack: letter from %s read", l.get("from"))
            self.update()

    def slack_plane(self, sender, kind):
        """A DM or @-mention from anyone else: a paper plane, once. Not while he needs you (Claude wins),
        at the meeting alarm, mid-celebration, at night, or within PLANE_GAP of the last one."""
        now = time.time()
        with self.lock:
            mood = self.mood_locked(now)
            if mood in ("alert", "meeting", "done", "night") or now - self.last_plane < PLANE_GAP:
                log.info("slack: %s from %s, no plane (%s)", kind, sender, mood if mood in ("alert", "meeting", "done", "night") else "one just flew")
                return False
            self.last_plane = now
        log.info("slack: %s from %s -> plane", kind, sender)
        if clip_names() and random.random() < 0.34 and self.auto_clip("slack", CLIP_SETS["slack"]):
            return True
        return self.event("tap_plane")

    def _set(self, s, state, now):
        """Record a session's new state; a finish starts a celebration and a "check me" mark."""
        was = s.get("state")
        s["state"], s["t"] = state, now
        if state == "alert" and was != "alert":
            s.pop("nagged", None)
            s.pop("snooze", None)                   # a new request: no longer snoozed
            self.sound("needs_you")
        elif was == "alert" and state == "working":
            self.last_active = now                  # you answered: he's back to work
            self.sound("thanks")
        if state == "done" and was != "done":
            watching = self.on_screen_locked(s)
            if not watching:
                s["unseen"] = now                   # finished while you weren't looking at it
            # celebrate briefly if other things are still going on, longer if it's all quiet
            busy = self.base_locked(now, skip=s) in ("alert", "working")
            run = now - s.get("run_start", now)
            if not calm():
                self.celebrate_until = max(self.celebrate_until, now + (CELEBRATE_SECS if busy else DONE_SECS))
            elif not busy and run >= CALM_CELEBRATE_AFTER:
                self.celebrate_until = max(self.celebrate_until, now + DONE_SECS)      # the end of a real stretch of work
            s["done_at"] = now
            if not watching:                        # you can already see that reply: no need to call out
                self.sound("finished_while_busy" if busy else "finished")
            else:
                log.info("sound finished skipped: you're looking at it")

    def board_line(self, text):
        if text == "tap":
            self.tapped()
        elif text.startswith("gag "):
            self.gag_sound(text[4:].strip())
        elif text.startswith("clip gone "):          # he made room for a newer clip: send this one again when it's next asked for
            self.clips_sent.pop(text[10:].strip(), None)
        elif text.startswith("tapclip "):            # a tap set off one of the clips, which ends asleep: put his mood back after it
            self.resync_at = time.time() + 8

    def gag_sound(self, event):
        """A gag just started on the board: its sound, unless it's night and you've not been around
        (a tap counts as being around, so tapping him at night still gets the startle's sound)."""
        now = time.time()
        h = time.localtime(now).tm_hour
        if (night_hour(h) and now - self.last_active > NIGHT_AWAKE
                and self.sounds.settings().get("quiet_at_night", True)):
            return False
        return self.sounds.play_gag(event)

    def tapped(self):
        """You tapped the glass. What it means depends on what he's showing:
        meeting alarm -> silence it; needs you -> "seen it", snooze 2 min (amber dots stay);
        awake with unread results -> mark them read so he can sleep. Otherwise the board giggles."""
        now = time.time()
        with self.lock:
            mood, base = self.mood_locked(now), self.base_locked(now)
            m = self.next_meeting(now)
            if mood == "meeting" and m:
                self.meeting_dismissed.add(m["start"]); what = "meeting alarm silenced"
            elif base == "alert":
                for st in self.sessions.values():
                    if self._effective(st, now) == "alert":
                        st["snooze"] = now + TAP_SNOOZE
                what = "needs-you snoozed"
            elif base == "awake":
                for st in self.sessions.values():
                    st.pop("unseen", None)
                what = "marked as read"
            else:
                what = "giggle"
            self.last_active = now
        log.info("tap: %s", what)
        self.update()

    def sound(self, moment):
        """Play a moment's sound, unless it's night and you've not been around for a while
        (goodnight is the exception: it's the last thing he says)."""
        now = time.time()
        h = time.localtime(now).tm_hour
        night = night_hour(h)
        if (night and moment != "goodnight" and now - self.last_active > NIGHT_AWAKE
                and self.sounds.settings().get("quiet_at_night", True)):
            log.info("sound %s skipped: night and you've been away", moment); return False
        return self.sounds.play(moment)

    def on_screen_locked(self, s):
        """Is this session's conversation showing in the Claude app, with the app in front?
        (For claude.ai in Chrome: is it the tab you're looking at? The extension says which that is.)"""
        sid = next((k for k, v in self.sessions.items() if v is s), None)
        if sid is None: return False
        if sid.startswith("web:"):
            web = getattr(self, "browser", None)
            return bool(web) and sid[4:] in web.focused_names
        if not self.focus.front:
            return False
        if sid.startswith("app:"):
            app = getattr(self, "app", None)
            return bool(app) and app.showing(sid[4:], getattr(self.focus, "account", None))
        return sid == self.focus.code_session

    def clear_seen_locked(self):
        for s in self.sessions.values():
            if s.get("unseen") and self.on_screen_locked(s):
                s.pop("unseen", None)

    def _effective(self, s, now):
        st, age = s["state"], now - s["t"]
        limit = s.get("stale") or STALE.get(st)
        if st in STALE and limit and age > limit:
            return "idle"
        if st == "alert" and s.get("snooze", 0) > now:
            return "snoozed"                        # you tapped to say "seen it": hold off nagging
        return "idle" if st == "done" else st

    def counts_locked(self, now):
        for sid, s in list(self.sessions.items()):
            if now - s["t"] > FORGET:
                del self.sessions[sid]
        self.clear_seen_locked()                    # looking at it counts as reading it
        eff = [self._effective(s, now) for s in self.sessions.values()]
        unseen = sum(1 for s in self.sessions.values() if s.get("unseen") and now - s["unseen"] < UNSEEN_SECS)
        return {"alert": eff.count("alert") + eff.count("snoozed"), "working": eff.count("working"), "unseen": unseen}

    def base_locked(self, now, skip=None):
        """Most urgent ongoing state across sessions: alert > working > awake (something finished
        that you haven't looked at yet) > asleep (idle, or night)."""
        eff = {self._effective(s, now) for s in self.sessions.values() if s is not skip}
        if "alert" in eff: return "alert"
        if "working" in eff: return "working"
        if "snoozed" in eff or any(s.get("unseen") and now - s["unseen"] < UNSEEN_SECS for s in self.sessions.values() if s is not skip):
            return "awake"
        if not night_hour(time.localtime(now).tm_hour):
            return "idle"
        # just been up to something (or you have): plain sleep for a few minutes, then the blanket comes up
        return "idle" if now - max(self.last_up, self.last_active) < NIGHT_SETTLE else "night"

    def meetings(self):
        try:
            with open(MEETINGS_FILE) as f:
                return json.load(f)
        except Exception:
            return []

    def next_meeting(self, now):
        if not meeting_countdown_on():
            return None
        live = [m for m in self.meetings() if m.get("start") and now < m["start"] + MEETING_HOLD]
        return min(live, key=lambda m: m["start"]) if live else None

    def mood_locked(self, now):
        mood = self._pick_mood_locked(now)
        if mood not in ("idle", "night"):
            self.last_up = now                  # night waits NIGHT_SETTLE after this
        return mood

    def _pick_mood_locked(self, now):
        self.counts_locked(now)                 # also drops forgotten sessions
        m = self.next_meeting(now)
        if m and 0 <= now - m["start"] < MEETING_ALERT_SECS and m["start"] not in self.meeting_dismissed:
            return "meeting"                    # it's time: this beats everything, briefly
        if now < self.celebrate_until:
            return "done"                       # a finish just happened: celebrate, then back to base
        base = self.base_locked(now)
        if base != "alert" and self.letters_locked(now):
            return "letter"                     # a VIP wrote: beats everything but "needs you"
        return base

    def mood(self):
        with self.lock:
            return self.mood_locked(time.time())

    # ---- talking to the board ----
    def update(self, force=False):
        with self.lock:
            now = time.time()
            m, c = self.mood_locked(now), self.counts_locked(now)
        if force or m != self.sent_mood:
            if m == "night" and self.sent_mood not in (None, "night"):
                night = time.strftime("%Y-%m-%d", time.localtime(now - NIGHT_END * 3600))
                if self.goodnight_night != night:        # once a night, however often he dozes off
                    self.goodnight_night = night
                    self.sound("goodnight")
            if self.dev.send("s " + m):
                self.sent_mood = m
        colour = self.colour(now)
        if force or colour != self.sent_colour:
            if self.dev.send("c " + colour):
                self.sent_colour = colour
        # corner extras on the display: things working / waiting / finished-but-unseen
        overlay = f"o {c['working']} {c['alert']} {c['unseen']}"
        if force or overlay != self.sent_overlay:
            if self.dev.send(overlay):
                self.sent_overlay = overlay
        # meeting countdown (or its alarm) running: a tap on the glass then plays meeting prep
        prep = "p 1" if self.prep_time(now) else "p 0"
        if force or prep != self.sent_prep:
            if self.dev.send(prep):
                self.sent_prep = prep

    def prep_time(self, now):
        """True from MEETING_LEAD before a meeting until its alarm window is over."""
        m = self.next_meeting(now)
        return bool(m) and -MEETING_ALERT_SECS <= m["start"] - now < MEETING_LEAD

    def usage_frac(self, now):
        fr = [w["pct"] / 100 for w in self.usage.values() if w.get("pct") is not None
              and ((w.get("resets") and now < w["resets"]) or (not w.get("resets") and now - w["t"] < 12 * 3600))]
        return max(fr) if fr else None

    def colour(self, now):
        """Meeting countdown beats the usage gauge, which beats plain Tangerine."""
        base = DEFAULT_COLOUR
        frac = self.usage_frac(now)
        if frac is not None:
            base = usage_colour(round(frac * 50) / 50)      # 2% steps: no flicker
        m = self.next_meeting(now)
        if m:
            until = m["start"] - now
            if until <= 0:
                return MEETING_COLOUR
            if until < MEETING_LEAD:
                return meeting_blend(base, round((1 - until / MEETING_LEAD) * 40) / 40)
        return base

    def set_usage(self, rl, source="statusline", account=PERSONAL):
        """Usage readings from the Claude Code status line, or the Claude app's usage ring. Each account
        has its own limits (keys "five_hour", "work:five_hour", ...); the colour follows the busiest."""
        changed = False
        with self.lock:
            for window in ("five_hour", "seven_day"):
                key = window if account == PERSONAL else f"{account}:{window}"
                w = (rl or {}).get(window)
                if isinstance(w, dict) and w.get("used_percentage") is not None:
                    old = self.usage.get(key, {})
                    resets = w.get("resets_at") or (old.get("resets") if source == "app" else None)
                    new = {"pct": float(w["used_percentage"]), "resets": resets, "t": time.time(), "source": source}
                    changed |= old.get("pct") != new["pct"]
                    self.usage[key] = new
        if changed:
            log.info("usage %s", {k: round(v["pct"]) for k, v in self.usage.items()})
        self.update()
        with self.lock:
            frac = self.usage_frac(time.time())
        if frac is not None and frac >= 0.97:
            self.auto_clip("limit", ["rate_limited"])

    def resend(self):
        self.sent_mood = self.sent_overlay = self.sent_colour = self.sent_prep = None
        self.clips_sent = {}                            # he may have restarted, and clips don't survive that
        if time.time() - self.taps_loaded > 60:
            self.taps_loaded = time.time()
            threading.Thread(target=self.load_tap_clips, daemon=True).start()
        self.last_beat = 0.0                            # and tell him the time straight away
        if time.time() - self.woke_at > 60:            # board plugged in or restarted
            self.woke_at = time.time()
            self.sound("waking_up")
        self.update()

    def sound_tick(self, now):
        """Sounds that come from time passing rather than from a hook."""
        play = []
        with self.lock:
            for s in self.sessions.values():                 # one nudge per unanswered request
                if s["state"] == "alert" and not s.get("nagged") and now - s["t"] >= STILL_WAITING_AFTER \
                        and self._effective(s, now) == "alert":
                    s["nagged"] = True
                    play.append("still_waiting")
            base = self.base_locked(now)
            if base == "working":
                self.working_since = self.working_since or now
                if now - self.working_since >= LONG_JOB_AFTER and not self.long_played:
                    self.long_played = True
                    play.append("long_job")
            else:
                self.working_since, self.long_played = None, False
            if now >= self.next_fidget:
                self.next_fidget = now + fidget_every()
                if base == "idle" and now - self.last_active < 30 * 60:   # only if you're around
                    play.append("fidget")
        for moment in dict.fromkeys(play):
            self.sound(moment)

    def event(self, name):
        # an event plays in its home mood (oops: working, hello: idle); the board walks
        # there by itself, so re-assert our mood once it has finished
        self.next_idle = time.time() + idle_every()      # whatever it is, it counts as his thing for this minute
        if self.dev.send("e " + name):
            self.resync_at = time.time() + 8
            return True
        return False

    def play(self, name):
        """An animation asked for from the computer: None if there's no such animation,
        otherwise whether the board got it. A clip is sent to him first if he doesn't have it."""
        name = name.strip().lower()
        ev = ANIMATIONS.get(name)
        if ev is None:
            if name not in clip_names():
                return None
            if not self.send_clip(name):
                return False
            ev = name
        log.info("play: %s", name)
        return self.event(ev)

    def auto_clip(self, kind, names):
        """Play one of these clips unprompted, if this is a moment for it. Returns the one chosen, or None."""
        now = time.time()
        have = [n for n in names if n in clip_names()]
        if not have or read_config().get("auto_clips") is False or not self.dev.connected:
            return None
        with self.lock:
            mood = self.mood_locked(now)
            if (now - self.last_clip < (CALM_CLIP_GAP if calm() else CLIP_GAP) or now - self.clip_kind.get(kind, 0) < CLIP_EVERY.get(kind, 0)
                    or mood in ("night", "meeting") or (mood == "alert" and kind != "waiting")):
                return None
            name = random.choice([n for n in have if n not in self.recent_clips] or have)
            self.last_clip = self.clip_kind[kind] = now
            self.recent_clips = (self.recent_clips + [name])[-20:]
        log.info("clip (%s): %s", kind, name)
        threading.Thread(target=self.play, args=(name,), daemon=True).start()    # sending it can take a second or two
        return name

    def clip_tick(self, now):
        """Clips that come from time passing: you've kept him waiting, the time of day, a meeting coming."""
        with self.lock:
            waiting = any(s["state"] == "alert" and now - s["t"] >= 60 and self._effective(s, now) == "alert" for s in self.sessions.values())
            around = now - self.last_active < 30 * 60
        if waiting:
            self.auto_clip("waiting", CLIP_SETS["waiting"])
            return
        for m in self.meetings():
            start = m.get("start")
            if start and 0 < start - now < MEETING_LEAD and start not in self.meeting_clipped:
                if self.auto_clip("meeting", CLIP_SETS["meeting"]): self.meeting_clipped.add(start)
        if around:
            lt = time.localtime(now); hour, today = lt.tm_hour + lt.tm_min / 60, time.strftime("%Y-%m-%d", lt)
            for name, h0, h1 in CLIP_HOURS:
                if h0 <= hour < h1 and self.clip_days.get(name) != today:
                    if self.auto_clip("hour", [name]): self.clip_days[name] = today
                    break
        # idle: one animation about every minute, counted from his last one
        with self.lock:
            idle = self.mood_locked(now) == "idle"
            if not idle:
                self.next_idle = now + idle_every()
            if not idle or now < self.next_idle:
                return
            self.next_idle = now + idle_every()
            pool = [n for n in CLIP_SETS["idle"] if n in clip_names()] if around and read_config().get("auto_clips") is not False else []
            name = random.choice([n for n in pool + FIDGETS if n not in self.recent_clips] or FIDGETS)
            self.recent_clips = (self.recent_clips + [name])[-20:]
        log.info("idle: %s", name)
        threading.Thread(target=self.play, args=(name,), daemon=True).start()

    def load_tap_clips(self):
        """Give him the tap reactions to keep, so a tap on the glass can pick one of those as well as his own gags."""
        if read_config().get("auto_clips") is False:
            return
        for name in CLIP_SETS["tap"]:
            if name in clip_names() and not self.send_clip(name, tap=True):
                break

    def send_clip(self, name, tap=False):
        """Give the board a clip over Wi-Fi (it keeps clips in RAM, so again after it restarts or the file changes)."""
        if getattr(self.dev, "link", None) == "desktop":      # Fox Buddy draws every clip itself: just say which are tap reactions
            if tap:
                self.dev.send(f"t {name}", quiet=True)
            return name in desktop_clips()
        path = os.path.join(CLIPS_DIR, name + ".clip")
        stamp = os.path.getmtime(path)
        if self.clips_sent.get(name) == stamp:
            return True
        cfg = read_config()
        try:
            import socket, urllib.request
            ip = socket.getaddrinfo(cfg.get("lump_host") or "lump.local", 80, socket.AF_INET, socket.SOCK_STREAM)[0][4][0]
            with open(path, "rb") as f:
                data = f.read()
            req = urllib.request.Request(f"http://{ip}/clip", data=data, method="POST", headers={
                "X-Lump-Token": cfg.get("lump_token", ""), "X-Lump-Size": str(len(data)), "X-Lump-Name": name,
                "X-Lump-Tap": "1" if tap else "0", "Content-Type": "application/octet-stream"})
            t0 = time.time()
            urllib.request.urlopen(req, timeout=20).read()
        except Exception as e:
            detail = e.read().decode(errors="replace").strip() if hasattr(e, "read") else str(e)
            log.info("clip %s not sent: %s", name, detail)
            return False
        self.clips_sent[name] = stamp
        log.info("clip %s sent: %d bytes in %.1f s", name, len(data), time.time() - t0)
        return True

    def _tick(self):
        # Nothing in here may kill this loop: it drives the board, the heartbeat and saving. (If it
        # did die anyway, the heartbeat would stop and the board would show he's on his own.)
        while True:
            time.sleep(1)
            try: self.tick(time.time())
            except Exception: log.exception("tick failed")

    def tick(self, now):
        if self.resync_at and now > self.resync_at:
            self.resync_at = 0; self.update(force=True)
        else:
            self.update()
        if now - self.last_beat >= HEARTBEAT_EVERY:
            lt = time.localtime(now)
            if self.dev.send(f"h {lt.tm_hour * 3600 + lt.tm_min * 60 + lt.tm_sec}", quiet=True):
                self.last_beat = now
        try: self.sound_tick(now)
        except Exception: log.exception("sound tick failed")
        try: self.clip_tick(now)
        except Exception: log.exception("clip tick failed")
        try: self.save_state()
        except Exception: log.exception("saving %s failed", STATE_FILE)

    def status(self):
        with self.lock:
            now = time.time()
            app = getattr(self, "app", None)
            return {"mood": self.mood_locked(now), "sent": self.sent_mood, "counts": self.counts_locked(now), "device": self.dev.connected, "link": getattr(self.dev, "link", None),
                    "colour": self.colour(now), "usage": self.usage,
                    "sound": bool(self.sounds.settings().get("enabled")),
                    "next_meeting": self.next_meeting(now),
                    "focus": {"claude_in_front": self.focus.front, "account": getattr(self.focus, "account", None), "code_session": (self.focus.code_session or "")[:8],
                              "app_pages": sorted(getattr(getattr(self, "app", None), "visible", []))},
                    "app_watcher": None if not app or not app.seen else {"trusted": app.trusted, "last_report_s": int(now - app.seen)},
                    "browser_watcher": None if not getattr(self, "browser", None) or not self.browser.seen else {"last_report_s": int(now - self.browser.seen)},
                    "printer": getattr(getattr(self, "printer", None), "status", None),
                    "cube": getattr(getattr(self, "cube", None), "path", None),
                    "cube_settings": dict(getattr(getattr(self, "cube", None), "settings", None) or {}) or None,
                    "cube_enabled": getattr(getattr(self, "cube", None), "enabled", True),
                    "cube_via": getattr(getattr(self, "cube", None), "via", None),
                    "cube_wifi": getattr(getattr(self, "cube", None), "wifi", None),
                    "cube_busy": getattr(getattr(self, "cube", None), "busy", None),
                    "weather": getattr(getattr(self, "weather", None), "now", None),
                    "slack": {"letters": {v.get("from"): int(now - v["since"]) for v in self.letters_locked(now).values()},
                              "watch": getattr(getattr(self, "slack", None), "status", None)},
                    "sessions": {(k if k.startswith(("app:", "web:")) else k[:8]): {"state": v["state"], "age_s": int(now - v["t"]), "cwd": v["cwd"],
                                                                          "account": v.get("account", PERSONAL)} for k, v in self.sessions.items()}}


CUBE_FILE = os.path.join(HOME, "cube.json")     # {"token": ...}: the Fox Cube's pairing token, learned over USB


def cube_token():
    try:
        with open(CUBE_FILE) as f: t = json.load(f).get("token", "")
        return t if re.fullmatch(r"[0-9a-f]{32}", t or "") else None
    except Exception:
        return None


def save_cube_token(t):
    if not re.fullmatch(r"[0-9a-f]{32}", t) or t == cube_token(): return
    fd = os.open(CUBE_FILE, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
    with os.fdopen(fd, "w") as f: json.dump({"token": t}, f)
    log.info("fox cube paired (token saved for Wi-Fi)")


def weather_icon(code, is_day=True):
    """Open-Meteo's weather code (WMO) -> the cube's icon."""
    code = int(code)
    if code in (0, 1): return "sun" if is_day else "moon"
    if code == 2: return "partsun" if is_day else "partmoon"
    if code == 3: return "cloud"
    if code in (45, 48): return "fog"
    if 71 <= code <= 77 or code in (85, 86): return "snow"
    if code >= 95: return "storm"
    if 51 <= code <= 67 or 80 <= code <= 82: return "rain"
    return "cloud"


class Weather:
    """The weather where config.json's "weather" says ({"lat", "lon", "place", "units": "F"/"C"}, set from
    Fox Cube > Weather Location… in the fox's menu), from Open-Meteo (free, no account or key), every 15
    minutes, for the cube's sleeping corner. "cube_weather": false turns it off."""
    URL = "https://api.open-meteo.com/v1/forecast"

    def __init__(self, start=True, fetch=None):
        self.now, self.at, self.key, self.tried = None, 0.0, None, 0.0
        self.fetch = fetch or self._fetch
        if start: threading.Thread(target=self._run, daemon=True, name="weather").start()

    @staticmethod
    def wanted():
        c = read_config(); w = c.get("weather") or {}
        if c.get("cube_weather") is False: return None
        try: return round(float(w["lat"]), 3), round(float(w["lon"]), 3), "C" if w.get("units") == "C" else "F"
        except (KeyError, TypeError, ValueError): return None

    def step(self, now):
        key = self.wanted()
        if key is None:
            self.now, self.key = None, None; return
        if key != self.key or (now - self.at >= 900 and now - self.tried >= 120):
            self.tried = now
            try:
                self.now, self.at, self.key = self.fetch(*key), now, key
            except Exception as e:
                log.info("weather: couldn't fetch (%s)", e)
                if key != self.key: self.now, self.key = None, key

    def _fetch(self, lat, lon, units):
        import urllib.parse, urllib.request
        q = urllib.parse.urlencode({"latitude": lat, "longitude": lon, "current": "temperature_2m,weather_code,is_day",
                                    "daily": "temperature_2m_max,temperature_2m_min", "timezone": "auto", "forecast_days": 1,
                                    "temperature_unit": "celsius" if units == "C" else "fahrenheit"})
        with urllib.request.urlopen(f"{self.URL}?{q}", timeout=10) as r: j = json.load(r)
        cur, day = j["current"], j["daily"]
        return {"temp": round(cur["temperature_2m"]), "icon": weather_icon(cur["weather_code"], cur.get("is_day", 1)),
                "high": round(day["temperature_2m_max"][0]), "low": round(day["temperature_2m_min"][0]), "units": units}

    def _run(self):
        while True:
            try: self.step(time.time())
            except Exception: log.exception("weather step failed")
            time.sleep(20)


class CubeNet:
    """The Fox Cube over Wi-Fi: TCP to foxcube.local:4211, starting with "auth <token>"."""
    kind = "wifi"
    HOST, PORT = "foxcube.local", 4211

    def __init__(self, token, host=None, port=None):
        import socket
        addr = socket.getaddrinfo(host or self.HOST, port or self.PORT, socket.AF_INET, socket.SOCK_STREAM)[0][4]
        self.sock = socket.create_connection(addr, timeout=3)
        self.sock.setblocking(False)
        self.path, self.buf = f"Wi-Fi ({addr[0]})", b""
        self.write("auth " + token)

    def write(self, line):
        self.sock.settimeout(3)
        try: self.sock.sendall((line + "\n").encode())
        finally: self.sock.setblocking(False)

    def lines(self, wait=0.0):
        import select
        r, _, _ = select.select([self.sock], [], [], wait)
        if r:
            data = self.sock.recv(4096)
            if not data: raise OSError("hung up")
            self.buf += data
        out = []
        while b"\n" in self.buf:
            line, self.buf = self.buf.split(b"\n", 1)
            out.append(line.decode(errors="replace").strip())
        return out

    def close(self):
        try: self.sock.close()
        except OSError: pass


class CubePort:
    """A raw 115200-baud USB serial port without pyserial (the app runs this on macOS's own Python)."""
    kind = "usb"

    def __init__(self, path):
        import termios
        self.path, self.buf = path, b""
        self.fd = os.open(path, os.O_RDWR | os.O_NOCTTY | os.O_NONBLOCK)
        self.release_reset()                   # the cube's USB chip wires DTR/RTS to reset: let go at once
        a = termios.tcgetattr(self.fd)
        a[0] = a[1] = a[3] = 0
        a[2] = termios.CS8 | termios.CREAD | termios.CLOCAL      # no HUPCL: closing mustn't reset it either
        a[4] = a[5] = termios.B115200
        termios.tcsetattr(self.fd, termios.TCSANOW, a)
        self.release_reset()

    def release_reset(self):
        import fcntl, struct, termios
        try: fcntl.ioctl(self.fd, termios.TIOCMBIC, struct.pack("I", termios.TIOCM_DTR | termios.TIOCM_RTS))
        except (OSError, AttributeError): pass

    def write(self, line):
        os.write(self.fd, (line + "\n").encode())

    def lines(self, wait=0.0):
        import select
        r, _, _ = select.select([self.fd], [], [], wait)
        if r:
            data = os.read(self.fd, 1024)
            if not data: raise OSError("unplugged")
            self.buf += data
        out = []
        while b"\n" in self.buf:
            line, self.buf = self.buf.split(b"\n", 1)
            out.append(line.decode(errors="replace").strip())
        return out

    def close(self):
        try: os.close(self.fd)
        except OSError: pass


class Cube:
    """A Fox Cube (cube/fox_cube: Narmeset on a little USB display) shows the same mood as the desktop fox.

    Any USB serial device that answers "?" with "fox cube ready" is a cube; nothing else is touched for
    long (a device that doesn't answer is left alone for a few minutes). A heartbeat goes to it, and what
    to show: while Fox Buddy's app is running it says (POST /cube "s <mood>" / "e <clip>": exactly what the
    desktop fox plays, re-sent every 30 seconds); otherwise the bridge's own mood. POST /cube also passes
    on settings (cube/cube_link.py --orient and --nudge, and the app's Fox Cube menu).
    config.json "cube": false (Fox Cube > Use the Cube, in the fox's menu) lets go of it and stops looking.

    Wi-Fi: plugged in over USB, the cube hands over its pairing token (saved in cube.json). After that, when
    it isn't plugged in, the bridge looks for foxcube.local every 15 seconds and talks to it over the network.
    If it's plugged in while on Wi-Fi, USB takes over (setting up Wi-Fi networks only works over USB)."""

    PATTERNS = ("/dev/cu.usbmodem*", "/dev/cu.wchusbserial*")

    def __init__(self, buddy, start=True):
        self.buddy, self.port, self.sent, self.beat = buddy, None, None, 0.0
        self.lock, self.skip, self.next_scan = threading.Lock(), {}, 0.0
        self.enabled, self.checked = True, 0.0
        self.settings = {}       # what the cube last said about itself: rotation, mirror, nudge, brightness, frames
        self.app_at = 0.0        # when the app last said what to show
        self.wifi = None         # the cube's Wi-Fi: {"state": "on"/"searching"/"off", "saved": n, "ip", "ssid"}
        self.next_net = 0.0
        self.busy = None         # who has the cube's USB port when the bridge can't open it
        self.info_at, self.info_key = 0.0, None   # the clock and weather for his sleeping corner: when last sent, and for what
        if start:
            threading.Thread(target=self._run, daemon=True).start()

    @property
    def path(self):
        return self.port.path if self.port else None

    @property
    def via(self):
        return self.port.kind if self.port else None

    def send(self, line):
        with self.lock:
            if not self.port: return False
            try: self.port.write(line); return True
            except OSError: self._drop(); return False

    APP_FOR = 75                 # seconds the app's word counts for (it repeats the mood every 30)

    def from_app(self, line):
        """A line from POST /cube. Showing something ("s"/"e") means the app is driving for a while.
        Wi-Fi setup only goes over USB (the cube refuses it over the network anyway)."""
        if line.startswith("wifi ") and self.via != "usb": return False
        if line[:2] in ("s ", "e "): self.app_at = time.time()
        return self.send(line)

    def send_info(self, now):
        """The time and the weather, for his sleeping corner (the cube keeps the clock going between these)."""
        clock, clock24, wx = self.info_key or (True, False, None)
        t = f"t {int(now)} {time.localtime(now).tm_gmtoff} {1 if clock24 else 0}" if clock else "t off"
        w = f"w {wx['temp']} {wx['icon']} {wx['high']} {wx['low']}" if wx else "w off"
        return self.send(t) and self.send(w)

    def _drop(self):
        if self.port:
            log.info("fox cube on %s gone", self.port.path); self.port.close()
        self.port, self.sent, self.settings, self.wifi = None, None, {}, None

    def heard(self, line):
        """Keeps track of the cube's settings from what it says: "fox cube ready <rot> <mirror> <nx> <ny> <bri>"
        (older firmware says just "fox cube ready"), and the replies to orient, nudge and b. Returns True when
        the line says it (re)started."""
        w = line.split()
        if w[:1] == ["token"] and len(w) == 2:
            if self.via == "usb": save_cube_token(w[1])
            return False
        if w[:2] in (["wifi", "seen"], ["wifi", "tried"]):          # what it can see, and what it's trying to join
            names = []
            for h in w[2:12]:
                try: names.append(bytes.fromhex(h).decode(errors="replace"))
                except ValueError: pass
            self.wifi = {**(self.wifi or {"state": "searching", "saved": 0}), w[1]: names if w[1] == "seen" else (names[:1] or [""])[0]}
            return False
        if w[:1] == ["wifi"] and len(w) >= 3 and w[1] in ("on", "searching", "off", "saved") and w[2].isdigit():
            if w[1] == "saved":                       # a new list: what it saw and tried before no longer says much
                self.wifi = {**{k: v for k, v in (self.wifi or {"state": "searching"}).items() if k not in ("seen", "tried")}, "saved": int(w[2])}
            else:
                keep = {k: v for k, v in (self.wifi or {}).items() if k in ("seen", "tried")} if w[1] == "searching" else {}
                self.wifi = {"state": w[1], "saved": int(w[2]), **keep}
                if w[1] == "on" and len(w) >= 5:
                    try: self.wifi.update(ip=w[3], ssid=bytes.fromhex(w[4]).decode(errors="replace"))
                    except ValueError: pass
            if w[1] == "off" or (w[1] == "saved" and w[2] == "0"): self.wifi = {"state": "off", "saved": 0}
            return False
        nums = [int(x) for x in w if re.fullmatch(r"-?\d{1,6}", x)]
        if line.startswith("fox cube ready"):
            if len(nums) == 5:
                self.settings = dict(zip(("rotation", "mirror", "nudge_x", "nudge_y", "brightness"), nums))
            return True
        if w[:1] == ["orientation"] and len(nums) == 2: self.settings.update(rotation=nums[0], mirror=nums[1])
        elif w[:1] == ["nudge"] and len(nums) == 2: self.settings.update(nudge_x=nums[0], nudge_y=nums[1])
        elif w[:1] == ["brightness"] and len(nums) == 1: self.settings.update(brightness=nums[0])
        elif w[:1] == ["frames"] and len(nums) == 1: self.settings.update(frames=nums[0])
        return False

    @staticmethod
    def holder(path):
        """Which app has the port open, in plain words (the Arduino IDE, most often), or None."""
        import subprocess
        try:
            pids = subprocess.run(["lsof", "-t", path], capture_output=True, text=True, timeout=3).stdout.split()
            if not pids: return None
            name = subprocess.run(["ps", "-o", "comm=", "-p", pids[0]], capture_output=True, text=True, timeout=3).stdout.strip()
        except Exception:
            return None
        base = os.path.basename(name)
        if re.search(r"arduino|serial-monitor|serial-discovery", name, re.I): return "the Arduino IDE"
        if re.search(r"esptool|flash", name, re.I): return "the flashing tool"
        if "python" in base.lower(): return "a Python script (cube_link.py?)"
        return base or None

    def _find(self):
        now = time.time()
        ports = sorted(p for pat in self.PATTERNS for p in glob.glob(pat))
        if set(ports) != getattr(self, "_ports", set()):        # unplugged or plugged in: look at everything afresh
            self._ports, self.skip = set(ports), {}
        self.busy = None
        for path in ports:
            if self.skip.get(path, 0) > now: continue
            try: p = CubePort(path)
            except OSError:
                who = self.holder(path)
                if who: self.busy = who                      # shown in the Fox Cube menu: "Quit the Arduino IDE"
                continue
            if self._hello(p, now + 3.5):
                log.info("fox cube on %s", path)
                try: p.write("token")                     # for Wi-Fi later: the reply is saved in cube.json
                except OSError: pass
                return p
            p.close(); self.skip[path] = now + 300          # not a cube (or not answering): leave it be for a while
        return None

    def _hello(self, p, deadline, ask=True):
        """Waits for "fox cube ready" (asking with "?" each second); the lines after it are read too."""
        found, asked = False, 0.0
        try:
            while time.time() < deadline and not found:
                if ask and time.time() - asked > 1: p.write("?"); asked = time.time()
                for l in p.lines(0.2):
                    if "fox cube ready" in l: found = True; l = l[l.index("fox cube ready"):]
                    if found: self.heard(l.strip())
        except OSError: pass
        return found

    def _find_net(self, now):
        """The cube on Wi-Fi, if it's paired and can be found (every 15 seconds at most)."""
        token = cube_token()
        if not token or now < self.next_net: return None
        self.next_net = now + 15
        try: p = CubeNet(token)
        except OSError: return None                       # not on this network (or not on at all)
        if self._hello(p, time.time() + 3, ask=False):
            log.info("fox cube on %s", p.path); return p
        p.close(); return None

    def _run(self):
        while True:
            try: self.step(time.time())
            except Exception: log.exception("fox cube step failed")
            time.sleep(0.5)

    def step(self, now):
        if now - self.checked >= 3:
            cfg = read_config()
            self.checked, self.enabled = now, cfg.get("cube", True) is not False
            wx = getattr(self.buddy, "weather", None)
            key = (cfg.get("cube_clock", True) is not False, bool(cfg.get("cube_clock24")), wx and wx.now and dict(wx.now))
            if key != self.info_key: self.info_key, self.info_at = key, 0.0     # changed: tell the cube now
        if not self.enabled:
            with self.lock: self._drop()
            return
        if self.via == "wifi" and now >= self.next_scan:          # plugged in while on Wi-Fi: USB takes over
            self.next_scan = now + 5
            if any(self.skip.get(p, 0) <= now for pat in self.PATTERNS for p in glob.glob(pat)):
                wifi_port = self.port
                p = self._find()
                if p:
                    with self.lock: wifi_port.close(); self.port, self.sent, self.beat = p, None, 0.0
                    log.info("fox cube plugged in: USB instead of Wi-Fi")
        if not self.port:
            if now < self.next_scan: return
            self.next_scan = now + 5
            self.settings, self.wifi = {}, None
            p = self._find() or self._find_net(now)
            with self.lock: self.port, self.sent, self.beat, self.info_at = p, None, 0.0, 0.0
            if not p: return
        if now - self.app_at < self.APP_FOR:
            self.sent = None                     # the app is saying what to show; when it stops, the bridge's mood goes again
        else:
            with self.buddy.lock: mood = self.buddy.mood_locked(now)
            if mood != self.sent and self.send("s " + mood): self.sent = mood
        if now - self.beat >= 15:
            lt = time.localtime(now)
            if self.send(f"h {lt.tm_hour * 3600 + lt.tm_min * 60 + lt.tm_sec}"): self.beat = now
        if now - self.info_at >= 600 and self.send_info(now): self.info_at = now
        with self.lock:
            if not self.port: return
            try:
                for l in self.port.lines(0):
                    if self.heard(l.strip()): self.sent, self.info_at = None, 0.0               # it restarted
            except OSError: self._drop()


class AppPages:
    """Chat and Cowork state from the deskbuddy-appwatch helper (tools/appwatch), which reports raw
    labels read from the Claude app's accessibility tree. The rules for turning those labels into
    moods live here, so they can be tuned without rebuilding (and re-permitting) the helper.

    Each conversation becomes a session "app:<name>" ("app:work:<name>" in the work account's copy).
    Sidebar status badges cover conversations that aren't on screen; a page that leaves the screen
    while working gets a short expiry.

    The helper reports {"trusted", "copies": [{"account", "pages", "sidebar", "tabs", "labels"}, ...]},
    one entry per running copy of the app. (An older helper sent one copy's fields at the top level:
    that's read as the personal copy.) A copy that stops being reported (quit) counts as empty."""

    APP_STALE = 3 * 60
    # Claude's own "Stop response" button. Not a bare "Stop": web pages open in the app (like the gag
    # sound review page, with its own Stop button for audio) would otherwise look like a chat responding.
    STOP_BTN = re.compile(r"^stop (response|generating)$", re.I)
    NEEDS_BTN = re.compile(r"\b(allow|approve|deny|don.?t allow|reject|decline)\b", re.I)
    WORK_STATUS = re.compile(r"^(claude is (responding|thinking)|running a command.*|working…?|running|thinking|responding)$", re.I)
    USAGE_LABEL = re.compile(r"^usage:\s*(.+?):\s*(\d+(?:\.\d+)?)\s*%", re.I)
    TAB_NEEDS = re.compile(r"awaiting|needs you|needs your", re.I)
    TAB_WORK = re.compile(r"working|running|responding|thinking", re.I)
    NEEDS_TEXT = re.compile(r"asking a question|awaiting (answer|approval|permission|response)|needs (approval|permission|an answer)|approval needed|waiting for (your )?(approval|answer|permission)", re.I)

    def __init__(self, buddy, source="app"):
        # source: "app" for the desktop app's helper, "web" for the claude.ai browser extension
        # (tools/browserwatch). Each has its own instance, since each report is the whole picture for its source.
        self.buddy, self.trusted, self.seen, self.source = buddy, None, 0.0, source
        self.last, self.tabs, self.on_screen = {}, {}, {}   # per account: page states, mode tabs, names on screen
        self.focused = {}                                   # per account: pages you're looking at (only the browser extension says)

    @property
    def focused_names(self):
        return {n for names in self.focused.values() for n in names}

    @property
    def visible(self):
        """Conversations on screen in any copy, as their session names without "app:"."""
        return {n for names in self.on_screen.values() for n in names}

    def showing(self, key, front_account=None):
        """Is conversation `key` (a session id without "app:") on screen in the copy that's in front?
        With front_account None (not known) any copy counts."""
        return any(key in names and front_account in (None, acct) for acct, names in self.on_screen.items())

    @staticmethod
    def name(title):
        return (title[:-len(" - Claude")] if title.endswith(" - Claude") else title) or "Claude"

    def snapshot(self, snap):
        self.seen = time.time()
        if snap.get("trusted") != self.trusted:
            self.trusted = snap.get("trusted")
            if self.source == "app": log.info("app watcher %s", "has Accessibility permission" if self.trusted else "is waiting for Accessibility permission")
        copies = snap.get("copies")
        if copies is None:                          # an older helper: one copy, at the top level
            copies = [dict(snap, account=PERSONAL)]
        by = {}
        for c in copies:
            if isinstance(c, dict):
                by[(c.get("account") or PERSONAL).lower()] = c
        for acct in sorted(set(by) | set(self.last)):
            self.copy(acct, by.get(acct, {}))

    def copy(self, acct, snap):
        """One copy of the app (one account)."""
        prefix = "" if acct == PERSONAL else acct + ":"
        last = self.last.setdefault(acct, {})
        tabs = snap.get("tabs") or []
        if tabs != self.tabs.get(acct, []):        # logged to learn what the mode tabs announce
            self.tabs[acct] = tabs
            log.info("app tabs%s: %s", "" if acct == PERSONAL else " (%s)" % acct, " | ".join(tabs))
        self.on_screen[acct] = {prefix + self.name(t) for t in (snap.get("pages") or {})}
        self.focused[acct] = {prefix + self.name(t) for t in (snap.get("focused") or [])}
        # usage ring in the app, e.g. "Usage: Weekly · all models: 25%, Resets Mon 8:00 AM"
        for lab in snap.get("labels") or []:
            m = self.USAGE_LABEL.match(lab)
            if m:
                key = "seven_day" if re.search(r"week", m.group(1), re.I) else "five_hour"
                self.buddy.set_usage({key: {"used_percentage": float(m.group(2)), "resets_at": None}}, source="app", account=acct)
        states = {}
        def bump(name, st):
            rank = {"working": 1, "alert": 2}
            if rank[st] > rank.get(states.get(name), 0):
                states[name] = st
        for title, pg in (snap.get("pages") or {}).items():
            n = self.name(title)
            states.setdefault(n, None)
            if any(self.NEEDS_BTN.search(b) for b in pg.get("buttons", [])) or any(self.NEEDS_TEXT.search(m) for m in pg.get("markers", [])):
                bump(n, "alert")
            if any(self.STOP_BTN.match(b) for b in pg.get("buttons", [])) or any(self.WORK_STATUS.match(x) for x in pg.get("statuses", [])):
                bump(n, "working")
        # Section tabs announce sections you're not looking at, e.g. "Claude, awaiting your input"
        # while you're in Code: that's what covers Chat and Cowork in the background. (The Code tab
        # is ignored: hooks already cover Code, with more detail.)
        for t in snap.get("tabs") or []:
            sec, sep, st = t.partition(",")
            if not sep or sec.strip().lower() in ("code", ""): continue
            n = "section " + sec.strip()
            if self.NEEDS_TEXT.search(st) or self.TAB_NEEDS.search(st): bump(n, "alert")
            elif self.WORK_STATUS.match(st.strip()) or self.TAB_WORK.search(st): bump(n, "working")
        for r in snap.get("sidebar") or []:
            n = r.get("row") or "Claude"
            st = r.get("status", "")
            states.setdefault(n, None)
            if self.NEEDS_TEXT.search(st): bump(n, "alert")
            elif self.WORK_STATUS.match(st): bump(n, "working")
        for n, state in states.items():
            prev = last.get(n)
            if state != prev:
                if state:
                    self.buddy.external(self.source + ":" + prefix + n, state, account=acct)
                elif prev in ("working", "alert"):
                    self.buddy.external(self.source + ":" + prefix + n, "done", account=acct)
                last[n] = state
        for n in [x for x in last if x not in states]:    # no longer on screen or in the sidebar
            # A conversation that still needs you keeps its sidebar badge, so if it vanished
            # entirely it was answered elsewhere, closed or deleted: drop it. Work in progress
            # we simply can't see any more gets a short grace period instead.
            if last[n] == "working":
                self.buddy.external(self.source + ":" + prefix + n, "working", stale=self.APP_STALE, account=acct)
            else:
                self.buddy.forget(self.source + ":" + prefix + n)
            del last[n]


class SlackError(Exception):
    pass


class SlackWatch:
    """Slack, read with your own user token (a private "Desk status" app with read-only user scopes:
    im:read im:history mpim:read mpim:history users:read search:read). Every SLACK_EVERY seconds:

      VIPs ("slack_vips" in config.json, names as Slack shows them): their 1:1 DMs are checked for
      unread messages. One you haven't read -> he holds up a letter until Slack no longer counts it
      unread (read it anywhere, phone included) or the hold time passes. A newer message re-arms it.
      Everyone else: a search for messages sent to you (DMs and group DMs) and messages that @-mention
      you by name. Each new one, unless it's yours or a bot's, sends one paper plane.

    Channel traffic that doesn't tag you never comes back from those searches, so it's never seen.
    The token is only ever sent to slack.com in a header; it and message text are never logged.
    The config is re-read every poll: add a token or VIP and it's picked up within SLACK_EVERY."""

    USERS_EVERY, IMS_EVERY = 3600, 600
    DM_QUERY, MENTION_QUERY = "to:me", "<@{me}>"

    def __init__(self, buddy, api=None, start=True):
        self.buddy, self.call = buddy, api or self._api
        self.token, self.me, self.users, self.users_at, self.ims, self.ims_at = None, None, {}, 0.0, {}, 0.0
        self.seen = time.time()                        # newest message (Slack ts) already reacted to
        self.unread_once = {}                          # VIP DM -> ts seen unread once while Slack was in front
        self.status, self.backoff, self.last_err = "off", 0.0, None
        if start:
            threading.Thread(target=self._run, daemon=True).start()

    def _api(self, method, **params):
        import urllib.error, urllib.parse, urllib.request
        req = urllib.request.Request("https://slack.com/api/" + method + "?" + urllib.parse.urlencode(params),
                                     headers={"Authorization": "Bearer " + self.token})
        try:
            with urllib.request.urlopen(req, timeout=15) as r:
                body = json.load(r)
        except urllib.error.HTTPError as e:
            if e.code == 429:
                raise SlackError("ratelimited, retry after %s" % e.headers.get("Retry-After", "?"))
            raise SlackError("HTTP %d" % e.code)
        if not body.get("ok"):
            raise SlackError(body.get("error", "unknown") + (" (needs %s)" % body["needed"] if body.get("needed") else ""))
        return body

    def _run(self):
        while True:
            time.sleep(SLACK_EVERY)
            if time.time() < self.backoff:
                continue
            try:
                self.poll(time.time())
            except SlackError as e:
                self._fail(str(e))
            except Exception as e:                      # never kill the loop (and never log the token)
                self._fail(type(e).__name__ + ": " + str(e).replace(self.token or "\0", "<token>"))

    def _fail(self, why):
        self.status = "error: " + why
        if why != self.last_err:
            log.info("slack: %s", why)
            self.last_err = why
        # a bad token or a missing scope won't fix itself: wait for the config to change
        fatal = any(k in why for k in ("invalid_auth", "token_revoked", "account_inactive", "not_authed", "missing_scope", "not_allowed_token_type"))
        self.backoff = time.time() + (600 if fatal else 120 if "ratelimited" in why else 60)
        if fatal:
            self.me = None

    @staticmethod
    def slack_in_front():
        """Is Slack the app you're using right now? (Then a plane is just noise, and a VIP message you're
        reading as it lands shouldn't get the whole letter routine.)"""
        try:
            asn = subprocess.run(["lsappinfo", "front"], capture_output=True, text=True, timeout=2).stdout.strip()
            out = subprocess.run(["lsappinfo", "info", "-only", "bundleID", asn], capture_output=True, text=True, timeout=2).stdout
            return "com.tinyspeck.slackmacgap" in out
        except Exception:
            return False

    def name(self, uid):
        u = self.users.get(uid) or {}
        return u.get("name") or uid or "?"

    def poll(self, now):
        cfg = read_config()
        token = cfg.get("slack_token")
        if not token:
            self.status = "off (no slack_token in config.json)"
            return
        if token != self.token:
            self.token, self.me, self.users_at, self.ims_at, self.backoff = token, None, 0.0, 0.0, 0.0
        if not self.me:
            self.me = self.call("auth.test")["user_id"]
            log.info("slack: connected")
        vip_names = {str(n).strip().lower() for n in cfg.get("slack_vips") or [] if str(n).strip()}
        if now - self.users_at > self.USERS_EVERY:
            self.load_users()
            self.users_at = now
        vips = {uid for uid, u in self.users.items() if vip_names & u["names"]}
        if now - self.ims_at > self.IMS_EVERY:
            self.load_ims()
            self.ims_at = now
        front = self.slack_in_front()
        self.check_vips(vips, front)
        self.check_new(vips, now, front)
        self.status = "ok, %d VIP(s) found of %d named" % (len(vips), len(vip_names))
        self.last_err = None

    def load_users(self):
        users, cursor = {}, None
        for _ in range(50):                             # 200 a page; a big workspace still fits
            r = self.call("users.list", limit=200, **({"cursor": cursor} if cursor else {}))
            for m in r.get("members") or []:
                p = m.get("profile") or {}
                names = {x.strip().lower() for x in (m.get("real_name"), p.get("real_name"), p.get("display_name"), m.get("name")) if x and x.strip()}
                users[m["id"]] = {"names": names, "bot": bool(m.get("is_bot")) or m["id"] == "USLACKBOT",
                                  "name": p.get("display_name") or m.get("real_name") or m.get("name")}
            cursor = (r.get("response_metadata") or {}).get("next_cursor")
            if not cursor:
                break
        self.users = users

    def load_ims(self):
        ims, cursor = {}, None
        for _ in range(20):
            r = self.call("users.conversations", types="im", exclude_archived="true", limit=200, **({"cursor": cursor} if cursor else {}))
            for c in r.get("channels") or []:
                if c.get("user"):
                    ims[c["user"]] = c["id"]
            cursor = (r.get("response_metadata") or {}).get("next_cursor")
            if not cursor:
                break
        self.ims = ims

    def check_vips(self, vips, front=False):
        """A letter for each VIP DM with something unread; put away the ones you've read. With Slack in
        front it has to still be unread one poll later (you may be reading it as it arrives)."""
        watched = {self.ims[u]: u for u in vips if u in self.ims}
        for ch, uid in watched.items():
            info = self.call("conversations.info", channel=ch)["channel"]
            unread = info.get("unread_count_display")
            latest = (info.get("latest") or {}).get("ts")
            last_read = info.get("last_read") or "0"
            if unread is None:                          # no count given: is there a message after your read marker?
                msgs = self.call("conversations.history", channel=ch, oldest=last_read, limit=5).get("messages") or []
                mine = [m for m in msgs if m.get("user") == uid]
                unread, latest = len(mine), (mine[0]["ts"] if mine else latest)
            ts = latest or last_read
            if unread and front and ch not in self.buddy.letters and self.unread_once.get(ch) != ts:
                self.unread_once[ch] = ts               # give you a poll to read it
            elif unread:
                self.unread_once.pop(ch, None)
                self.buddy.slack_letter(ch, self.name(uid), ts)
            else:
                self.unread_once.pop(ch, None)
                if ch in self.buddy.letters:
                    self.buddy.slack_read(ch)
        for ch in [c for c in self.buddy.letters if c not in watched]:
            self.buddy.slack_read(ch)                   # no longer a VIP (or the DM's gone)

    def check_new(self, vips, now, front=False):
        """New DMs and @-mentions since the last poll: one plane for the lot (VIP DMs have their letter)."""
        hits = []
        for kind, q in (("DM", self.DM_QUERY), ("mention", self.MENTION_QUERY.format(me=self.me))):
            r = self.call("search.messages", query=q, sort="timestamp", sort_dir="desc", count=20)
            for m in (r.get("messages") or {}).get("matches") or []:
                hits.append((kind, m))
        newest, plane = self.seen, None
        for kind, m in hits:
            try: ts = float(m.get("ts") or 0)
            except ValueError: continue
            if ts <= self.seen:
                continue
            newest = max(newest, ts)
            uid, ch = m.get("user"), m.get("channel") or {}
            if not uid or uid == self.me or (self.users.get(uid) or {}).get("bot") or m.get("bot_id") or now - ts > PLANE_FRESH:
                continue
            if uid in vips and ch.get("is_im"):
                continue                                # a VIP's DM: that's the letter's job
            if ch.get("is_im") or ch.get("is_mpim"):
                kind = "DM"
            plane = plane or (kind, self.name(uid))
        self.seen = newest
        if plane and front:
            log.info("slack: %s from %s, no plane (you're in Slack)", plane[0], plane[1])
        elif plane:
            self.buddy.slack_plane(plane[1], plane[0])


# ---------- a Bambu Lab printer (class PrinterWatch) ----------
# config.json "printer": {"host": "192.168.1.50", "serial": "01P00A...", "access_code": "12345678", "name": "P1S"}
# (Fox Buddy's right-click › 3D Printer sets it). The printer reports its status over MQTT on the local network
# (TLS, port 8883, user "bblp", the LAN access code as the password). This only listens: it never sends the
# printer a command, so it works without Developer Mode. The access code is never logged.
PRINTER_FILE = os.path.join(HOME, "printer.json")       # the latest status, for his chat's printer tool
PRINTER_PIN = os.path.join(HOME, "printer-pin.json")     # the printer's certificate, remembered the first time
PRINTER_PORT = 8883
PRINTER_PING = 30                                       # MQTT keepalive
PRINTER_QUIET = 120                                     # nothing heard this long: reconnect
PRINTER_RETRY = (30, 60, 120, 300)                      # printer off or asleep: try again, more slowly
PRINTER_HOLD_MS = 30000                                 # how long he plays the done / failed scene
PRINTER_ACTIVE = {"PREPARE", "SLICING", "RUNNING", "PAUSE"}
PRINTER_CANCELLED = "0300_400C"                         # Bambu's "the task was canceled": you stopped it yourself
PRINTER_CATCHUP = 12 * 3600                             # a print that ended while the bridge was down: still tell, if this recent


class PrinterError(Exception):
    pass


def mqtt_str(s):
    b = s.encode()
    return len(b).to_bytes(2, "big") + b


def mqtt_packet(kind, body):
    n, out = len(body), bytearray([kind])
    while True:                                         # the remaining length, 7 bits at a time
        byte, n = n % 128, n // 128
        out.append(byte | (0x80 if n else 0))
        if not n:
            return bytes(out) + body


class PrinterWatch:
    """Listens to one Bambu Lab printer on your network and tells the fox when a print finishes, fails, or
    pauses itself with an error (a filament runout, say). Read-only: it subscribes to the printer's reports
    and asks once per connection for a full one; it never sends the printer anything else.

    The printer's TLS certificate is its own (signed by Bambu's private CA), so it can't be checked the usual
    way: the first connection remembers it (printer-pin.json) and later ones must match, so nothing else on
    the network can pose as the printer and collect the access code. Setting the printer up again in Fox Buddy
    forgets it. Status goes to printer.json for his chat; the access code never leaves config.json."""

    def __init__(self, buddy, start=True, wrap=None):
        self.buddy, self.wrap = buddy, wrap or self._tls
        self.data, self.cfg_key, self.status, self.sock = {}, None, "off", None
        self.last = self._load_last()                   # what we last knew about the job: survives a restart
        self.written = 0.0
        if start:
            threading.Thread(target=self._run, daemon=True).start()

    # ---- settings ----
    @staticmethod
    def config():
        p = read_config().get("printer")
        if not isinstance(p, dict):
            return None
        host, serial, code = str(p.get("host") or "").strip(), str(p.get("serial") or "").strip().upper(), str(p.get("access_code") or "").strip()
        if not (re.fullmatch(r"[A-Za-z0-9.\-:]{1,100}", host) and re.fullmatch(r"[A-Z0-9]{6,32}", serial) and re.fullmatch(r"[A-Za-z0-9]{4,32}", code)):
            return None
        name = " ".join(str(p.get("name") or "").split())[:40] or "your printer"
        return {"host": host, "serial": serial, "code": code, "name": name}

    def _load_last(self):
        try:
            with open(PRINTER_FILE) as f:
                d = json.load(f)
            return d if isinstance(d, dict) else {}
        except (OSError, ValueError):
            return {}

    # ---- the connection ----
    def _tls(self, sock, cfg):
        import hashlib, ssl
        ctx = ssl.SSLContext(ssl.PROTOCOL_TLS_CLIENT)
        ctx.check_hostname, ctx.verify_mode = False, ssl.CERT_NONE      # the printer's own CA: pinned below instead
        s = ctx.wrap_socket(sock)
        fp = hashlib.sha256(s.getpeercert(binary_form=True) or b"").hexdigest()
        key = cfg["host"] + "|" + cfg["serial"]
        try:
            with open(PRINTER_PIN) as f:
                pins = json.load(f)
        except (OSError, ValueError):
            pins = {}
        if pins.get(key) and pins[key] != fp:
            s.close()
            raise PrinterError("the printer's certificate changed: set the printer up again in Fox Buddy if that's expected")
        if not pins.get(key):
            pins = {key: fp}                                             # one printer: forget any old one
            tmp = PRINTER_PIN + ".tmp"
            with open(tmp, "w") as f:
                json.dump(pins, f)
            os.replace(tmp, PRINTER_PIN)
        return s

    def _read(self, n):
        out = b""
        while len(out) < n:
            chunk = self.sock.recv(n - len(out))
            if not chunk:
                raise PrinterError("the printer closed the connection")
            out += chunk
        return out

    def _packet(self):
        """One MQTT packet: (type, body). socket.timeout if nothing's waiting."""
        head = self._read(1)[0]
        n, mult = 0, 1
        for _ in range(4):
            b = self._read(1)[0]
            n += (b & 0x7F) * mult
            if not b & 0x80:
                break
            mult *= 128
        if n > 4_000_000:
            raise PrinterError("an oversized message")
        return head, self._read(n) if n else b""

    def session(self, cfg):
        """Connect, subscribe, ask for a full report, then listen until something goes wrong or the settings change."""
        raw = socket.create_connection((cfg["host"], PRINTER_PORT), timeout=10)
        try:
            self.sock = self.wrap(raw, cfg)
        except Exception:
            raw.close(); raise
        try:
            self.sock.settimeout(10)
            cid = "foxbuddy-%06x" % random.randrange(1 << 24)
            self.sock.sendall(mqtt_packet(0x10, mqtt_str("MQTT") + bytes([4, 0xC2]) + (PRINTER_PING * 2).to_bytes(2, "big")
                                          + mqtt_str(cid) + mqtt_str("bblp") + mqtt_str(cfg["code"])))
            kind, body = self._packet()
            if kind >> 4 != 2 or len(body) < 2:
                raise PrinterError("the printer didn't answer like an MQTT server")
            if body[1] in (4, 5):
                raise PrinterError("the printer turned down the access code: check it on the printer's screen")
            if body[1]:
                raise PrinterError("the printer refused the connection (%d)" % body[1])
            self.sock.sendall(mqtt_packet(0x82, (1).to_bytes(2, "big") + mqtt_str("device/%s/report" % cfg["serial"]) + b"\x00"))
            self.sock.sendall(mqtt_packet(0x30, mqtt_str("device/%s/request" % cfg["serial"])
                                          + json.dumps({"pushing": {"sequence_id": "0", "command": "pushall"}}).encode()))
            self.set_status("connected"); self.data = {}
            log.info("printer: connected to %s", cfg["name"])
            self.sock.settimeout(5)
            heard = pinged = time.time()
            while self.config() == cfg:
                now = time.time()
                if now - pinged >= PRINTER_PING:
                    self.sock.sendall(b"\xC0\x00"); pinged = now
                if now - heard > PRINTER_QUIET:
                    raise PrinterError("the printer went quiet")
                try:
                    kind, body = self._packet()
                except socket.timeout:
                    continue
                heard = time.time()
                if kind >> 4 == 3:                                         # a report
                    tl = int.from_bytes(body[:2], "big")
                    payload = body[2 + tl + (2 if (kind >> 1) & 3 else 0):]
                    try:
                        msg = json.loads(payload)
                    except ValueError:
                        continue
                    self.report(msg, cfg)
        finally:
            try: self.sock.close()
            except OSError: pass
            self.sock = None

    def _run(self):
        fails = 0
        while True:
            cfg = self.config()
            if not cfg:
                if self.status != "off":
                    self.set_status("off")
                time.sleep(15); continue
            try:
                self.session(cfg)
                fails = 0
            except (OSError, PrinterError) as e:
                fails += 1
                why = str(e) if isinstance(e, PrinterError) else "can't reach it (off, asleep, or a different address?)"
                if self.status != why:
                    log.info("printer: %s", why)
                self.set_status(why)
            except Exception as e:                                        # never kill the loop
                fails += 1
                log.info("printer: %s", type(e).__name__)
                self.set_status("error")
            wait = PRINTER_RETRY[min(fails, len(PRINTER_RETRY)) - 1] if fails else 5
            end = time.time() + wait
            while time.time() < end and self.config() == cfg:              # new settings: try them straight away
                time.sleep(2)

    def set_status(self, s):
        self.status = s
        self.write(force=True)

    # ---- what the printer says ----
    def report(self, msg, cfg, now=None):
        p = msg.get("print") if isinstance(msg, dict) else None
        if not isinstance(p, dict):
            return
        now = now or time.time()
        self.data.update({k: v for k, v in p.items() if k in (
            "gcode_state", "mc_percent", "mc_remaining_time", "layer_num", "total_layer_num", "subtask_name",
            "gcode_file", "print_error", "gcode_start_time", "nozzle_temper", "bed_temper", "nozzle_target_temper", "bed_target_temper")})
        d = self.data
        state = str(d.get("gcode_state") or "").upper()
        if not state:
            return
        job = self.job_name()
        last, told = self.last, None
        was = str(last.get("state") or "").upper()
        same_job = last.get("job") == job
        fresh = now - float(last.get("updated") or 0) < PRINTER_CATCHUP
        err = self.error_code()
        if state in ("FINISH", "FAILED") and was in PRINTER_ACTIVE and same_job and fresh:
            told = "CANCELLED" if state == "FAILED" and err == PRINTER_CANCELLED else state
        elif state == "PAUSE" and err and last.get("told_error") != err and (was in PRINTER_ACTIVE or not was):
            told = "PAUSED"                             # paused itself with an error (each error once per pause)
        self.last = {"state": state, "job": job, "updated": now,
                     "told_error": err if told == "PAUSED" else (last.get("told_error") if state == "PAUSE" else None),
                     "started": self.started(now, last, was, state, same_job)}
        changed = state != was or told
        self.write(force=bool(changed), now=now)
        if told:
            self.tell(told, cfg, now)

    def started(self, now, last, was, state, same_job):
        try:
            t = int(self.data.get("gcode_start_time") or 0)
            if t > 1_500_000_000:
                return t
        except (TypeError, ValueError):
            pass
        if state in PRINTER_ACTIVE and (was not in PRINTER_ACTIVE or not same_job):
            return now
        return last.get("started") if same_job else None

    def job_name(self):
        j = str(self.data.get("subtask_name") or self.data.get("gcode_file") or "").strip()
        j = re.sub(r"\.(gcode\.)?3mf$|\.gcode$", "", os.path.basename(j), flags=re.I)
        return " ".join(j.split())[:60]

    def error_code(self):
        try:
            e = int(self.data.get("print_error") or 0)
        except (TypeError, ValueError):
            return None
        return "%04X_%04X" % (e >> 16, e & 0xFFFF) if e else None

    def tell(self, what, cfg, now):
        job, d = self.job_name(), self.data
        name = f"**{job}**" if job else "the print"
        if what == "FINISH":
            took = ""
            if self.last.get("started"):
                mins = int((now - self.last["started"]) // 60)
                if 0 < mins < 7 * 24 * 60:
                    took = f" after {mins // 60} h {mins % 60:02d} min" if mins >= 60 else f" after {mins} min"
            text, kind, mood, sound = f"Done printing {name}{took} on {cfg['name']}. Fresh off the plate.", "done", "printdone", "print_done"
        elif what == "CANCELLED":
            log.info("printer: cancelled")
            self.buddy.narrate(f"{cfg['name']} stopped {name}: it was cancelled.", "info")
            return
        else:
            pct = d.get("mc_percent")
            at = f" at {int(pct)}%" if isinstance(pct, (int, float)) and 0 < pct < 100 else ""
            code = self.error_code()
            if what == "FAILED":
                text = f"{name[0].upper() + name[1:]} failed{at} on {cfg['name']}." + (f" Error {code}." if code else "") + " Worth a look."
            else:
                text = f"{cfg['name']} paused {name}{at} with an error ({code}). It needs you, maybe filament."
            kind, mood, sound = "needs", "printfail", "print_failed"
        log.info("printer: %s", what.lower())
        self.buddy.sound(sound)
        self.buddy.narrate(text, kind, None, {"hold": {"mood": mood, "ms": PRINTER_HOLD_MS}})

    def write(self, force=False, now=None):
        now = now or time.time()
        if not force and now - self.written < 15:
            return
        self.written = now
        d, cfg = self.data, self.config()
        out = dict(self.last)
        out.update({"name": cfg["name"] if cfg else None, "connection": self.status, "heard": now if self.status == "connected" else self._load_last().get("heard"),
                    "percent": d.get("mc_percent"), "remaining_min": d.get("mc_remaining_time"), "layer": d.get("layer_num"),
                    "total_layers": d.get("total_layer_num"), "error": self.error_code(),
                    "nozzle": d.get("nozzle_temper"), "bed": d.get("bed_temper")})
        if not cfg:
            out = {"connection": "off"}
        tmp = PRINTER_FILE + ".tmp"
        try:
            with open(tmp, "w") as f:
                json.dump(out, f)
            os.replace(tmp, PRINTER_FILE)
        except OSError:
            pass


buddy = None


# Who may talk to the bridge. It only listens on 127.0.0.1, but a web page in a browser can still send
# requests there (or, with DNS rebinding, read the answers), so:
#   Host must be this machine by name (a rebinding attack arrives with its own domain in Host);
#   requests a browser makes carry an Origin header, and only the Fox Buddy for claude.ai extension
#   (tools/browserwatch: chrome-extension://... in Chrome, safari-web-extension://... in Safari)
#   is let in, and only to /browser.
# Hooks, the status line, the app watcher and Fox Buddy send no Origin, so they're unaffected.
ALLOWED_HOSTS = {f"127.0.0.1:{HTTP_PORT}", f"localhost:{HTTP_PORT}", "127.0.0.1", "localhost"}
MAX_BODY = 2_000_000                    # hook payloads can carry a big tool result; nothing legitimate is bigger
SOUND_NAME = re.compile(r"[a-z0-9_]{1,60}")


class Handler(http.server.BaseHTTPRequestHandler):
    def log_message(self, *a):
        pass

    def _allowed(self):
        if (self.headers.get("Host") or "").strip().lower() not in ALLOWED_HOSTS:
            return False
        origin = self.headers.get("Origin")
        return origin is None or (origin.startswith(("chrome-extension://", "safari-web-extension://")) and self.path == "/browser")

    def _reply(self, code, body=b"", ctype="text/plain"):
        self.send_response(code); self.send_header("Content-Type", ctype); self.send_header("Content-Length", str(len(body))); self.end_headers(); self.wfile.write(body)

    def do_POST(self):
        if not self._allowed():
            log.info("refused POST %s (host %r, origin %r)", self.path[:40], (self.headers.get("Host") or "")[:60], (self.headers.get("Origin") or "")[:60])
            return self._reply(403, b"forbidden")
        try: length = int(self.headers.get("Content-Length", 0) or 0)
        except ValueError: return self._reply(400)
        if length < 0 or length > MAX_BODY:
            return self._reply(413)
        body = self.rfile.read(length)
        if self.path == "/hook":
            self._reply(204)                      # answer first so the hook never waits on us
            try: buddy.hook(json.loads(body or b"{}"), app=(self.headers.get("X-Term-App") or "").strip())
            except Exception as e: log.info("bad hook payload: %s", e)
        elif self.path == "/app":
            self._reply(204)
            try: buddy.app.snapshot(json.loads(body or b"{}"))
            except Exception as e: log.info("bad app snapshot: %s", e)
        elif self.path == "/browser":             # claude.ai in Chrome, from the tools/browserwatch extension
            try: buddy.browser.snapshot(json.loads(body or b"{}"))
            except Exception as e: log.info("bad browser snapshot: %s", e)
            want = getattr(buddy, "focus_tab", None)     # Fox Buddy's "Show me": the extension brings that tab forward
            if want and time.time() - want[1] < 15:
                buddy.focus_tab = None
                self._reply(200, json.dumps({"focus": want[0]}).encode(), "application/json")
            else:
                self._reply(204)
        elif self.path == "/jump":                # from Fox Buddy: bring this claude.ai chat's tab forward
            self._reply(204)
            try:
                key = (json.loads(body or b"{}").get("web") or "")[:60]
                if key: buddy.focus_tab = (key, time.time())
            except Exception as e: log.info("bad jump: %s", e)
        elif self.path == "/cube":                # cube/cube_link.py --orient / --nudge: a raw line for the Fox Cube
            line = body.decode(errors="replace").strip()[:300].replace("\n", " ")
            ok = line.split(" ")[0] in ("orient", "nudge", "b", "s", "e", "wifi", "m") and getattr(buddy, "cube", None) is not None and buddy.cube.from_app(line)
            self._reply(204 if ok else 409)
        elif self.path == "/usage":               # from tools/statusline.sh (status line JSON)
            self._reply(204)
            try:
                p = json.loads(body or b"{}") or {}
                buddy.set_usage(p.get("rate_limits"), account=account_of_config(p.get("transcript_path")))
            except Exception as e: log.info("bad usage payload: %s", e)
        elif self.path == "/calendar":            # re-read the calendar now
            buddy.calendar.refresh_now(); self._reply(200, b"refreshing")
        elif self.path == "/cmd":
            ok = buddy.dev.send(body.decode().strip()); self._reply(200 if ok else 503, b"ok" if ok else b"board not connected")
        elif self.path == "/play":                # an animation by name (GET /play lists them)
            ok = buddy.play(body.decode())
            if ok is None: self._reply(404, b"no such animation (GET /play lists them)")
            else: self._reply(200 if ok else 503, b"ok" if ok else b"couldn't reach the board (see bridge.log)")
        elif self.path == "/sound":               # on | off | toggle | play <moment>
            cmd = body.decode().strip().split()
            if cmd and cmd[0] in ("on", "off", "toggle"):
                on = buddy.sounds.set_enabled({"on": True, "off": False}.get(cmd[0], "toggle"))
                self._reply(200, b"on" if on else b"off")
            elif len(cmd) == 2 and cmd[0] == "play" and SOUND_NAME.fullmatch(cmd[1]):   # a moment, or a gag as the board names it (tap_shock_idle)
                ok = (buddy.sounds.play_gag(cmd[1], force=True) if cmd[1].startswith("tap_") else buddy.sounds.play(cmd[1], force=True))
                self._reply(200 if ok else 404, b"ok" if ok else b"no such sound")
            else:
                self._reply(400, b"use: on | off | toggle | play <moment>")
        else:
            self._reply(404)

    def do_GET(self):
        if not self._allowed():
            return self._reply(403, b"forbidden")
        if self.path == "/status":
            self._reply(200, json.dumps(buddy.status(), indent=2).encode(), "application/json")
        elif self.path == "/sound":
            self._reply(200, json.dumps(buddy.sounds.settings(), indent=2).encode(), "application/json")
        elif self.path == "/play":
            self._reply(200, json.dumps(list(ANIMATIONS) + clip_names()).encode(), "application/json")
        else:
            self._reply(404)


if __name__ == "__main__":
    buddy = Buddy()
    buddy.app = AppPages(buddy)
    buddy.browser = AppPages(buddy, source="web")
    buddy.calendar = Calendar()
    buddy.slack = SlackWatch(buddy)
    buddy.printer = PrinterWatch(buddy)
    buddy.weather = Weather()
    buddy.cube = Cube(buddy)
    log.info("desk-buddy bridge listening on 127.0.0.1:%d", HTTP_PORT)
    http.server.ThreadingHTTPServer(("127.0.0.1", HTTP_PORT), Handler).serve_forever()
