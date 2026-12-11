#!/usr/bin/env python3
"""Sends the Fox Cube's program and animations over USB, in small paced bursts (run by cube/flash.sh,
which sets up esptool and frees the port first).

The board's USB chip (a CH343, with macOS's own driver) drops bytes when it gets big bursts, so every
write here goes out a few dozen bytes at a time with tiny pauses. If a piece still fails, it's retried
slower; the speed that works is kept for the rest.

The animations (cube/frames.bin, about 9 MB) go to the data area named in the program's partition
table, in 512 KB pieces. A piece that's already on the cube is skipped, so running it again after a
failure picks up where it stopped, and after a redraw only the pieces that changed are sent.

    flash.py --port /dev/cu.usbmodem1 --program 0x0 boot.bin 0x8000 parts.bin ... [--frames frames.bin --table parts.bin]
    flash.py --check parts.bin frames.bin     where frames.bin would go, and whether it fits (for CI)
    flash.py --wifi frames.bin [--wait 30]    the animations over Wi-Fi, if the cube is paired and on this
                                              network (exit 3 if it can't be reached, so flash.sh uses USB)

Over Wi-Fi it's the same idea, much faster: the cube (foxcube.local, port 4211, the pairing token from
~/.desk-buddy/cube.json) checks each 32 KB piece against what it has and takes only the ones that differ.
The first piece goes last, so a copy that stops halfway isn't mistaken for a whole one.
"""
import argparse, hashlib, os, struct, sys, tempfile, time

DEFAULT_AREA = (0x610000, 0x9E0000)     # "16M Flash (3MB APP/9.9MB FATFS)": the ffat partition
PIECE = 512 * 1024
SPEEDS = [  # baud, bytes per burst, pause between bursts
    (int(os.environ.get("BAUD", "921600")), int(os.environ.get("CHUNK", "64")), float(os.environ.get("GAP", "0.001"))),
    (460800, 32, 0.002),
    (115200, 32, 0.003),
]


def data_area(table_bin=None):
    """(offset, size) of the partition frames.bin goes in: the FAT data partition (label ffat), or failing
    that the biggest data partition that isn't nvs/otadata/coredump."""
    if not table_bin or not os.path.exists(table_bin):
        return DEFAULT_AREA
    raw, found = open(table_bin, "rb").read(), []
    for at in range(0, len(raw) - 31, 32):
        magic, ptype, sub, off, size, label = struct.unpack_from("<HBBII16s", raw, at)
        if magic != 0x50AA: break
        found.append((ptype, sub, off, size, label.rstrip(b"\0").decode(errors="replace")))
    for ptype, sub, off, size, label in found:
        if ptype == 1 and (label == "ffat" or sub == 0x81): return off, size
    data = [(size, off) for ptype, sub, off, size, _ in found if ptype == 1 and sub not in (0x00, 0x01, 0x02, 0x03)]
    if not data: raise SystemExit("The program's partition table has no data area for the animations.")
    size, off = max(data)
    return off, size


def check(table_bin, frames_bin):
    off, size = data_area(table_bin)
    n = os.path.getsize(frames_bin)
    print(f"frames.bin: {n // 1024} KB; data area at {off:#x}, {size // 1024} KB")
    if n > size:
        raise SystemExit("frames.bin doesn't fit: make fewer or smaller frames in cube/make_frames.py.")
    with open(frames_bin, "rb") as f:
        if f.read(4) != b"FOXF": raise SystemExit("frames.bin isn't one of make_frames.py's (no FOXF header).")


def esptool_run(port, speed, args, quiet=False):
    """One esptool command at one speed; True if it worked."""
    import serial, esptool
    baud, chunk, gap = speed
    write = getattr(serial.Serial, "_fox_unpaced", serial.Serial.write)
    serial.Serial._fox_unpaced = write
    def paced(self, data):
        n = 0
        for i in range(0, len(data), chunk):
            n += write(self, data[i:i + chunk]); self.flush(); time.sleep(gap)
        return n
    serial.Serial.write = paced
    # esptool leaves the port open when it fails partway, and the open port keeps it locked, so the next
    # try would find it "busy". Every port opened during the run gets closed at the end.
    opened = []
    init = getattr(serial.Serial, "_fox_init", serial.Serial.__init__)
    serial.Serial._fox_init = init
    def tracked(self, *a, **k):
        opened.append(self); init(self, *a, **k)
    serial.Serial.__init__ = tracked
    try:
        esptool.main(["--chip", "esp32s3", "--port", port, "--baud", str(baud), "--no-stub", *args])
        return True
    except SystemExit as e:
        return not e.code
    except Exception as e:                      # FatalError, serial errors: try again slower
        if not quiet: print(f"  ({type(e).__name__}: {e})")
        return False
    finally:
        for s in opened:
            try: s.close()
            except Exception: pass
        time.sleep(0.3)


class Sender:
    def __init__(self, port):
        self.port, self.tier = port, 0

    def run(self, args, what, tries=3):
        for attempt in range(tries + len(SPEEDS)):
            if esptool_run(self.port, SPEEDS[self.tier], args): return True
            if self.tier < len(SPEEDS) - 1:
                self.tier += 1; print(f"  That didn't go through. Trying {what} again, slower ({SPEEDS[self.tier][0]} baud)…")
            elif attempt < tries + len(SPEEDS) - 1:
                print(f"  Trying {what} again…"); time.sleep(1)
        return False

    def matches(self, addr, path):
        """Is this piece already on the cube? (The cube works out a checksum of that part of its flash.)"""
        try:
            return esptool_run(self.port, SPEEDS[self.tier], ["--after", "no_reset", "verify_flash", hex(addr), path], quiet=True)
        except Exception:
            return False


def send_frames(s, frames_bin, table_bin):
    off, size = data_area(table_bin)
    blob = open(frames_bin, "rb").read()
    if len(blob) > size: raise SystemExit("frames.bin is bigger than the cube's data area.")
    pieces = [(off + i, blob[i:i + PIECE]) for i in range(0, len(blob), PIECE)]
    print(f"Sending the animations ({len(blob) // 1024} KB) in {len(pieces)} pieces. Pieces already on the cube are skipped.")
    started = time.time()
    with tempfile.TemporaryDirectory() as tmp:
        for k, (addr, data) in enumerate(pieces, 1):
            path = os.path.join(tmp, f"piece{k}.bin")
            open(path, "wb").write(data)
            print(f"Piece {k} of {len(pieces)}…")
            if s.matches(addr, path):
                print("  already there"); continue
            if not s.run(["--after", "no_reset", "write_flash", "--flash_mode", "dio", "--flash_size", "16MB", hex(addr), path], f"piece {k}"):
                raise SystemExit(f"Piece {k} wouldn't go through. Run the same command again: it carries on from piece {k}.")
            done = time.time() - started
            print(f"  sent ({int(done // 60)} min {int(done % 60)} s so far)")


NOT_REACHED = 3
WIFI_PIECE = 32 * 1024


def cube_token():
    import json
    try:
        with open(os.path.expanduser("~/.desk-buddy/cube.json")) as f: t = json.load(f).get("token", "")
        return t if len(t) == 32 else None
    except Exception:
        return None


class WifiCube:
    """A line-at-a-time conversation with the cube over the network; replies it isn't waiting for (Wi-Fi
    news and the like) are skipped."""
    def __init__(self, host, token, port=4211):
        import socket
        self.sock = socket.create_connection((host, port), timeout=5)
        self.buf = b""
        self.send("auth " + token)
        self.expect("fox cube ready", 5)

    def send(self, line, data=b""):
        self.sock.sendall((line + "\n").encode() + data)

    def expect(self, start, wait=20):
        deadline = time.time() + wait
        while time.time() < deadline:
            while b"\n" in self.buf:
                line, self.buf = self.buf.split(b"\n", 1)
                line = line.decode(errors="replace").strip()
                if line.startswith(start): return line
                if line.startswith("ferr"): raise RuntimeError(line)
            self.sock.settimeout(max(0.1, deadline - time.time()))
            try: chunk = self.sock.recv(4096)
            except OSError: chunk = None
            if chunk == b"": raise RuntimeError("the cube hung up")
            if chunk: self.buf += chunk
        raise TimeoutError(f"no {start!r} from the cube")

    def close(self):
        try: self.sock.close()
        except OSError: pass


def send_frames_wifi(frames_bin, wait=10, host="foxcube.local", port=4211):
    """The animations over Wi-Fi. Returns 0 when done, NOT_REACHED when the cube can't be reached."""
    import socket
    token = cube_token()
    if not token:
        print("The cube isn't paired with this Mac yet (plug it in once with Fox Buddy running): using USB.")
        return NOT_REACHED
    deadline, addr = time.time() + wait, None
    while addr is None:
        try: addr = socket.getaddrinfo(host, port, socket.AF_INET, socket.SOCK_STREAM)[0][4][0]
        except OSError:
            if time.time() > deadline:
                print("Couldn't find the cube on this network: using USB."); return NOT_REACHED
            time.sleep(2)
    try:
        c = WifiCube(addr, token, port)
    except (OSError, RuntimeError, TimeoutError):
        print("Found the cube on the network but it didn't answer (or the pairing doesn't match): using USB.")
        return NOT_REACHED
    blob = open(frames_bin, "rb").read()
    print(f"Sending the animations over Wi-Fi to {addr} ({len(blob) // 1024} KB; pieces already on the cube are skipped)…")
    started, sent = time.time(), 0
    try:
        c.send(f"fbegin {len(blob)}")
        try: room = int(c.expect("fok begin", 8).split()[2])
        except TimeoutError:
            print("The cube's program is too old to take animations over Wi-Fi: send the program first. Using USB.")
            return NOT_REACHED
        if len(blob) > room: raise SystemExit("frames.bin is bigger than the cube's data area.")
        pieces = list(range(WIFI_PIECE, len(blob), WIFI_PIECE)) + [0]
        for k, off in enumerate(pieces, 1):
            data = blob[off:off + WIFI_PIECE]
            c.send(f"fsum {off} {len(data)}")
            if c.expect(f"fsum {off} ").split()[2] != hashlib.md5(data).hexdigest():
                c.send(f"fput {off} {len(data)}", data)
                c.expect(f"fok {off}")
                sent += len(data)
            if k % 40 == 0 or k == len(pieces): print(f"  {k} of {len(pieces)} pieces")
        c.send("fend")
        frames = c.expect("frames ")
    except (OSError, RuntimeError, TimeoutError) as e:
        raise SystemExit(f"The Wi-Fi copy stopped ({e}). Run it again: it skips what's already there.")
    finally:
        c.close()
    print(f"Done in {time.time() - started:.0f} s ({sent // 1024} KB sent, the rest was already there): {frames}.")
    return 0


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--check", nargs=2, metavar=("PARTITIONS_BIN", "FRAMES_BIN"))
    ap.add_argument("--port")
    ap.add_argument("--program", nargs="+", metavar="ADDR FILE", help="address/file pairs for the program")
    ap.add_argument("--frames", help="frames.bin")
    ap.add_argument("--table", help="the program's partitions.bin (where the data area is)")
    ap.add_argument("--wifi", metavar="FRAMES_BIN", help="send the animations over Wi-Fi")
    ap.add_argument("--wait", type=float, default=10, help="seconds to wait for the cube to appear on the network")
    a = ap.parse_args()
    if a.check:
        return check(*a.check)
    if a.wifi:
        sys.exit(send_frames_wifi(a.wifi, a.wait))
    if not a.port: raise SystemExit("No port.")
    s = Sender(a.port)
    if a.program:
        print("Sending the program…")
        if not s.run(["--after", "no_reset", "write_flash", "--flash_mode", "dio", "--flash_size", "16MB", *a.program], "the program"):
            raise SystemExit("The program wouldn't go through. Check the cable (a data cable, not charge-only) and run it again.")
    if a.frames:
        if a.table: check(a.table, a.frames)
        send_frames(s, a.frames, a.table)
    esptool_run(a.port, SPEEDS[s.tier], ["--after", "hard_reset", "read_mac"])     # start him up


if __name__ == "__main__":
    sys.argv[0] = "flash.py"
    main()
