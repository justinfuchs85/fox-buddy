"""The Fox Cube's pieces that run on the Mac: frames.bin's format, and flash.py's reading of the partition table."""
import importlib.util, os, struct, sys, tempfile, unittest, unittest.mock

CUBE = os.path.join(os.path.dirname(__file__), "..", "cube")

def load(name):
    spec = importlib.util.spec_from_file_location(name, os.path.join(CUBE, name + ".py"))
    m = importlib.util.module_from_spec(spec); spec.loader.exec_module(m); return m

mf, fl = load("make_frames"), load("flash")


class FramesFile(unittest.TestCase):
    def test_round_trip(self):
        clips = {"idle": (0, [b"\xff\xd8one", b"\xff\xd8two"], 0), "working": (0, [b"\xff\xd8w"], 8), "tap_disco": (1, [b"\xff\xd8three"], 0)}
        blob = mf.pack(clips)
        self.assertEqual(blob[:4], b"FOXF")
        self.assertEqual(mf.unpack(blob), clips)

    def test_repeated_frames_are_stored_once(self):
        same = b"\xff\xd8" + b"held" * 500
        blob = mf.pack({"idle": (0, [same, same, b"\xff\xd8x"]), "working": (0, [same])})
        self.assertEqual(blob.count(same), 1)
        self.assertEqual(mf.unpack(blob)["working"][1], [same])

    def test_the_header_the_firmware_reads(self):
        blob = mf.pack({"idle": (0, [b"x" * 10])})
        magic, ver, fps, size, nclips, nframes = struct.unpack_from("<4sHHHHI", blob)
        self.assertEqual((ver, fps, size, nclips, nframes), (1, mf.FPS, mf.SIZE, 1, 1))
        name, kind, fps, first, count = struct.unpack_from("<24sBB2xII", blob, 16)     # struct Clip in fox_cube.ino: 36 bytes
        self.assertEqual((name.rstrip(b"\0"), kind, fps, first, count), (b"idle", 0, 0, 0, 1))
        offset, length = struct.unpack_from("<II", blob, 16 + 36)
        self.assertEqual(blob[offset:offset + length], b"x" * 10)

    def test_the_committed_frames_cover_the_desktop(self):
        """Every mood the desktop can settle into has a loop, and every gag a clip."""
        got = mf.unpack(open(os.path.join(CUBE, "frames.bin"), "rb").read())
        for mood in mf.LOOPS: self.assertEqual(got[mood][0], 0, mood)
        self.assertEqual(got["working"][2], mf.SLICE_FPS)                 # all three acts, at their own speed
        self.assertGreater(len(got["working"][1]), 3 * mf.SLICES["working"] * mf.SLICE_FPS)
        for g in mf.GAGS: self.assertEqual(got["tap_" + g][0], 1, g)
        for x in ("x_phone", "x_parcel", "x_flash", "wake", "stretch"): self.assertIn(x, got)


class PartitionTable(unittest.TestCase):
    def table(self, rows):
        f = tempfile.NamedTemporaryFile(delete=False, suffix=".bin"); self.addCleanup(os.remove, f.name)
        f.write(b"".join(struct.pack("<HBBII16sI", 0x50AA, t, s, o, n, l, 0) for t, s, o, n, l in rows) + b"\xff" * 32)
        f.close(); return f.name

    def test_finds_the_fat_area(self):
        t = self.table([(1, 2, 0x9000, 0x5000, b"nvs"), (0, 0x10, 0x10000, 0x300000, b"app0"),
                        (1, 0x81, 0x610000, 0x9E0000, b"ffat"), (1, 3, 0xFF0000, 0x10000, b"coredump")])
        self.assertEqual(fl.data_area(t), (0x610000, 0x9E0000))

    def test_falls_back_to_the_biggest_data_area(self):
        t = self.table([(1, 2, 0x9000, 0x5000, b"nvs"), (1, 0x82, 0xC10000, 0x3E0000, b"spiffs")])
        self.assertEqual(fl.data_area(t), (0xC10000, 0x3E0000))

    def test_no_table_means_the_usual_scheme(self):
        self.assertEqual(fl.data_area(None), fl.DEFAULT_AREA)

    def test_frames_fit(self):
        fl.check(None, os.path.join(CUBE, "frames.bin"))


if __name__ == "__main__":
    unittest.main()


class FakeCube:
    """Speaks the cube's side of the network upload, keeping its "flash" in a bytearray."""
    def __init__(self, token, room=10 * 1024 * 1024):
        import socket, threading
        self.token, self.flash, self.puts = token, bytearray(b"\xff" * room), []
        self.srv = socket.socket(); self.srv.bind(("127.0.0.1", 0)); self.srv.listen(1)
        self.port = self.srv.getsockname()[1]
        threading.Thread(target=self.run, daemon=True).start()

    def run(self):
        import hashlib
        c, _ = self.srv.accept(); f = c.makefile("rwb")
        say = lambda s: (f.write((s + "\n").encode()), f.flush())
        if f.readline().decode().strip() != "auth " + self.token: c.close(); return
        say("fox cube ready 0 0 0 0 100"); say("wifi on 1 127.0.0.1 6869")
        while True:
            line = f.readline().decode().strip()
            if not line: return
            w = line.split()
            if w[0] == "fbegin":
                self.flash[0:4096] = b"\xff" * 4096; say(f"fok begin {len(self.flash)}")
            elif w[0] == "fsum":
                a, b = int(w[1]), int(w[2]); say(f"fsum {a} {hashlib.md5(self.flash[a:a + b]).hexdigest()}")
            elif w[0] == "fput":
                a, b = int(w[1]), int(w[2]); self.flash[a:a + b] = f.read(b); self.puts.append(a); say(f"fok {a}")
            elif w[0] == "fend":
                say("frames 3"); c.close(); return


class WifiUpload(unittest.TestCase):
    def send(self, cube, blob):
        path = tempfile.NamedTemporaryFile(delete=False, suffix=".bin").name; self.addCleanup(os.remove, path)
        open(path, "wb").write(blob)
        with unittest.mock.patch.object(fl, "cube_token", lambda: "ab" * 16):
            return fl.send_frames_wifi(path, wait=1, host="127.0.0.1", port=cube.port)

    def test_sends_everything_then_only_what_changed(self):
        blob = os.urandom(100 * 1024)
        cube = FakeCube("ab" * 16)
        self.assertEqual(self.send(cube, blob), 0)
        self.assertEqual(bytes(cube.flash[:len(blob)]), blob)
        self.assertEqual(cube.puts[-1], 0)                             # the first piece (the header) goes last
        again = FakeCube("ab" * 16); again.flash[:len(blob)] = blob
        changed = bytearray(blob); changed[70000] ^= 1
        self.assertEqual(self.send(again, bytes(changed)), 0)
        self.assertEqual(again.puts, [65536, 0])                       # the changed piece, and the header

    def test_wrong_pairing_falls_back_to_usb(self):
        cube = FakeCube("cd" * 16)
        self.assertEqual(self.send(cube, b"x" * 1000), fl.NOT_REACHED)

    def test_unpaired_falls_back_to_usb(self):
        with unittest.mock.patch.object(fl, "cube_token", lambda: None):
            self.assertEqual(fl.send_frames_wifi(__file__, wait=0), fl.NOT_REACHED)
