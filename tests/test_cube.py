"""The Fox Cube's pieces that run on the Mac: frames.bin's format, and flash.py's reading of the partition table."""
import importlib.util, os, struct, sys, tempfile, unittest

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
