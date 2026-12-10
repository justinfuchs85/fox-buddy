#!/usr/bin/env python3
"""Fox Cube link: shows Fox Buddy's mood on the cube over USB.

Since Fox Buddy 1.1.15 you don't need this: Fox Buddy finds the cube and drives it himself. It's still
here for setting the cube up (--doctor, --orient, --nudge), and for a Mac without Fox Buddy's helper
(Just the Fox), where you run it like this:

    python3 cube/cube_link.py

Leave it running in a Terminal window. It asks Fox Buddy's bridge (http://127.0.0.1:47823/status) what
mood he's in twice a second and sends any change to the cube, plus a heartbeat every 15 seconds so the
cube knows the Mac is still there. It finds the cube by itself: of the USB serial devices plugged in, the
one that answers "fox cube ready". Unplug it and plug it back in whenever you like.

No extra installs: plain macOS Python, no pyserial.
"""
import fcntl, glob, json, os, select, struct, sys, termios, time, urllib.request

STATUS = "http://127.0.0.1:47823/status"
HEARTBEAT_EVERY = 15


class Port:
    """Just enough of a serial port: raw 115200 baud, read lines, write lines."""

    def __init__(self, path):
        self.path = path
        self.fd = os.open(path, os.O_RDWR | os.O_NOCTTY | os.O_NONBLOCK)
        # The board's USB chip wires DTR and RTS to its reset and boot pins (that's how uploads restart it).
        # Opening a port raises both, which holds the cube in reset or drops it into upload mode, where it
        # never answers. Let go of both straight away, as the original desk-buddy bridge did.
        self.release_reset()
        a = termios.tcgetattr(self.fd)
        a[0] = 0                                                   # iflag: raw
        a[1] = 0                                                   # oflag: raw
        a[2] = termios.CS8 | termios.CREAD | termios.CLOCAL        # cflag: 8N1, ignore modem lines, and no
                                                                   # HUPCL, so closing doesn't reset it either
        a[3] = 0                                                   # lflag: no echo, no line editing
        a[4] = a[5] = termios.B115200
        termios.tcsetattr(self.fd, termios.TCSANOW, a)
        self.release_reset()
        self.buf = b""

    def release_reset(self):
        try:
            fcntl.ioctl(self.fd, termios.TIOCMBIC, struct.pack("I", termios.TIOCM_DTR | termios.TIOCM_RTS))
        except (OSError, AttributeError):
            pass

    def write(self, text):
        os.write(self.fd, (text + "\n").encode())

    def lines(self, wait=0.0):
        r, _, _ = select.select([self.fd], [], [], wait)
        if r:
            data = os.read(self.fd, 1024)
            if not data:
                raise OSError("unplugged")
            self.buf += data
        out = []
        while b"\n" in self.buf:
            line, self.buf = self.buf.split(b"\n", 1)
            out.append(line.decode(errors="replace").strip())
        return out

    def close(self):
        try: os.close(self.fd)
        except OSError: pass


def find_cube():
    for path in sorted(glob.glob("/dev/cu.usbmodem*")):
        try:
            p = Port(path)
        except OSError:
            continue
        try:
            deadline, asked = time.time() + 4, 0.0          # if opening restarted it, it says so once it's up
            while time.time() < deadline:
                if time.time() - asked > 1:
                    p.write("?"); asked = time.time()
                if any("fox cube ready" in l for l in p.lines(0.2)):
                    return p
        except OSError:
            pass
        p.close()
    return None


def bridge_cube():
    """Which port Fox Buddy's helper is driving the cube on, if it is (None: it isn't, or it's not running)."""
    try:
        with urllib.request.urlopen(STATUS, timeout=1) as r:
            return json.load(r).get("cube")
    except Exception:
        return None


def via_bridge(line):
    """Send the cube a line through Fox Buddy's helper (which holds its port). True if it went."""
    try:
        req = urllib.request.Request(STATUS.replace("/status", "/cube"), data=line.encode(), method="POST")
        with urllib.request.urlopen(req, timeout=2) as r:
            return r.status == 204
    except Exception:
        return False


class BridgeCube:
    """Stands in for a Port when Fox Buddy's helper has the cube: writes go through the helper."""
    path = "Fox Buddy"
    def write(self, line): via_bridge(line)
    def lines(self, wait=0.0): time.sleep(wait); return []
    def close(self): pass


def mood_now():
    try:
        with urllib.request.urlopen(STATUS, timeout=1) as r:
            return json.load(r).get("mood") or "idle"
    except Exception:
        return None                                                # the bridge isn't running


def main():
    held = bridge_cube()
    if held:
        print(f"Fox Buddy is already driving the cube (on {held}), so there's nothing for this to do.")
        return
    cube, sent, beat, said = None, None, 0.0, ""
    def say(msg):
        nonlocal said
        if msg != said: print(time.strftime("%H:%M:%S"), msg, flush=True); said = msg
    while True:
        if cube is None:
            cube = find_cube()
            if cube is None:
                say("Looking for the cube (plug it in with USB)…"); time.sleep(3); continue
            say(f"Found the cube on {cube.path}."); sent, beat = None, 0.0
        try:
            mood = mood_now()
            if mood is None:
                say("Fox Buddy's bridge isn't answering. Is Fox Buddy running?")
            elif mood != sent:
                cube.write(f"s {mood}"); sent = mood; say(f"Mood: {mood}")
            if time.time() - beat >= HEARTBEAT_EVERY:
                lt = time.localtime()
                cube.write(f"h {lt.tm_hour * 3600 + lt.tm_min * 60 + lt.tm_sec}"); beat = time.time()
            for line in cube.lines(0.5):
                if line.startswith("fox cube ready"):              # it restarted: tell it again
                    sent = None
        except OSError:
            say("The cube was unplugged."); cube.close(); cube = None


def listen():
    """python3 cube/cube_link.py --listen: print everything the cube says for 20 seconds (press its RESET)."""
    ports = sorted(glob.glob("/dev/cu.usbmodem*")) + sorted(glob.glob("/dev/cu.wchusbserial*"))
    if not ports:
        print("No USB serial port found. Is the cube plugged in with a data cable?"); return
    p = Port(ports[0])
    print(f"Listening on {ports[0]} for 20 seconds. Press RESET on the cube now.", flush=True)
    end, asked = time.time() + 20, 0.0
    while time.time() < end:
        if time.time() - asked > 3:
            p.write("?"); asked = time.time()
        for line in p.lines(0.2):
            if line: print("cube:", line, flush=True)
    p.close()
    print("Done listening.")


def doctor():
    """python3 cube/cube_link.py --doctor: checks everything in one go and says what's wrong."""
    import subprocess
    ports = sorted(glob.glob("/dev/cu.usbmodem*")) + sorted(glob.glob("/dev/cu.wchusbserial*"))
    print("1. USB ports:", ", ".join(ports) or "none")
    if not ports:
        print("   -> No cube on USB. Use a data cable, straight into the Mac."); return
    port = ports[0]
    if bridge_cube():
        try:
            with urllib.request.urlopen(STATUS, timeout=1) as r: frames = (json.load(r).get("cube_settings") or {}).get("frames")
        except Exception: frames = None
        if frames == 0:
            print(f"2. Fox Buddy has the cube on {bridge_cube()}, but its animations aren't on it yet:  bash cube/flash.sh frames"); return
        print(f"2. Fox Buddy is driving the cube on {bridge_cube()}. Everything works: nothing to run."); return
    held = subprocess.run(["lsof", "-t", port], capture_output=True, text=True).stdout.split()
    if held:
        cmd = subprocess.run(["ps", "-ww", "-o", "command=", "-p", ",".join(held)], capture_output=True, text=True).stdout.strip()
        print(f"2. Port in use by process {', '.join(held)}: {cmd[:160]}")
        print("   -> That program is catching the cube's replies. Quit it (or: kill " + " ".join(held) + ") and run --doctor again.")
        return
    print("2. Port is free.")
    p = Port(port)
    heard = []
    def take(secs):
        end = time.time() + secs
        while time.time() < end:
            heard.extend(l for l in p.lines(0.2) if l)
    p.write("?"); take(2)
    if any("fox cube ready" in l for l in heard):
        if "frames 0" in heard:
            print("3. The cube answered, but its animations aren't on it yet:  bash cube/flash.sh frames"); p.close(); return
        print("3. The cube answered. Everything works: run  python3 cube/cube_link.py"); p.close(); return
    print("3. No answer to '?'. Restarting the cube through the USB chip and listening to it start up…")
    try:                                                  # RTS on, DTR off pulls the board's reset line
        fcntl.ioctl(p.fd, termios.TIOCMBIC, struct.pack("I", termios.TIOCM_DTR))
        fcntl.ioctl(p.fd, termios.TIOCMBIS, struct.pack("I", termios.TIOCM_RTS))
        time.sleep(0.15)
        p.release_reset()
    except OSError as e:
        print("   (couldn't restart it:", e, ")")
    heard.clear(); take(5); p.write("?"); take(2); p.close()
    for l in heard[:12]: print("   cube:", l)
    if any("fox cube ready" in l for l in heard):
        print("   -> It answers after a restart. Run  python3 cube/cube_link.py  (it handles this).")
    elif any(l.startswith(("ESP-ROM", "entry", "rst:")) for l in heard):
        print("   -> The chip starts, but the program never speaks on this port: it's an old copy.")
        print("      git pull; in the Arduino IDE reopen fox_cube.ino (check it has '#define LINK Serial0');")
        print("      Sketch > Export Compiled Binary; then  bash cube/flash.sh")
    else:
        print("   -> Heard nothing at all. Unplug the cube, plug it back in, and run --doctor again.")


def orient():
    """python3 cube/cube_link.py --orient: shows him each way round until he looks right, and the cube keeps it."""
    p = BridgeCube() if bridge_cube() else find_cube()
    if p is None:
        print("Can't find the cube. Try  python3 cube/cube_link.py --doctor"); return
    p.write("s idle")
    tries = [(r, m) for m in (0, 1) for r in (0, 2, 1, 3)]
    for i, (r, m) in enumerate(tries, 1):
        p.write(f"orient {r} {m}"); time.sleep(0.3); p.lines(0.2)
        ans = input(f"Try {i} of {len(tries)}: is he the right way up and facing the right way? [y/N] ").strip().lower()
        if ans.startswith("y"):
            print(f"Saved (rotation {r}, mirror {m}). The cube remembers it, even unplugged."); p.close(); return
    p.write("orient 0 0"); p.close()
    print("None looked right, so it's back to the start. Tell Claude what you saw.")


def nudge():
    """python3 cube/cube_link.py --nudge: move him with the arrow keys until he's centred; the cube keeps it."""
    import tty
    p = BridgeCube() if bridge_cube() else find_cube()
    if p is None:
        print("Can't find the cube. Try  python3 cube/cube_link.py --doctor"); return
    p.write("s idle")
    dx = dy = 0
    for a in sys.argv:
        if a.startswith("--nudge="):
            parts = a.split("=", 1)[1].split(",")
            dx = int(parts[0]); dy = int(parts[1]) if len(parts) > 1 else 0
            p.write(f"nudge {dx} {dy}"); print(f"Nudged to {dx}, {dy} and saved."); p.close(); return
    print("Arrow keys move him 2 pixels (hold Shift for 8). Press Return when he's centred, q to put him back.")
    fd, old = sys.stdin.fileno(), termios.tcgetattr(sys.stdin.fileno())
    try:
        tty.setcbreak(fd)
        while True:
            c = sys.stdin.read(1)
            if c in ("\n", "\r"): break
            if c == "q": dx = dy = 0; p.write("nudge 0 0"); break
            if c == "\x1b":
                seq = sys.stdin.read(2)
                if seq == "[1":                               # Shift+arrow: ESC [ 1 ; 2 A
                    seq = sys.stdin.read(3)[-1:]; step = 8
                else:
                    seq, step = seq[-1:], 2
                dx += {"C": step, "D": -step}.get(seq, 0); dy += {"B": step, "A": -step}.get(seq, 0)
                dx, dy = max(-60, min(60, dx)), max(-60, min(60, dy))
                p.write(f"nudge {dx} {dy}")
                print(f"\r  {dx:+d} right, {dy:+d} down   ", end="", flush=True)
    finally:
        termios.tcsetattr(fd, termios.TCSADRAIN, old)
    print(f"\nSaved ({dx}, {dy}). The cube remembers it, even unplugged.")
    p.close()


if __name__ == "__main__":
    if any(a.startswith("--nudge") for a in sys.argv):
        nudge(); sys.exit(0)
    if "--orient" in sys.argv:
        orient(); sys.exit(0)
    if "--doctor" in sys.argv:
        doctor(); sys.exit(0)
    if "--listen" in sys.argv:
        listen(); sys.exit(0)
    try: main()
    except KeyboardInterrupt: sys.exit(0)
