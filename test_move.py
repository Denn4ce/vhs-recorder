import tempfile
import unittest
from pathlib import Path

import move
import split


class Move(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.local, self.drive = Path(tmp.name, "local"), Path(tmp.name, "drive")
        self.drive.mkdir()

    def write(self, root, name, text):
        path = root / name
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(text)
        return path

    def test_moves_and_keeps_folder_structure(self):
        source = self.write(self.local, "2002/June/19/a.mp4", "clip")
        self.assertEqual(move.move_library(self.local, self.drive), 1)
        self.assertFalse(source.exists())
        self.assertEqual((self.drive / "2002/June/19/a.mp4").read_text(), "clip")

    def test_never_overwrites_a_different_file(self):
        self.write(self.drive, "a.mp4", "old")
        self.write(self.local, "a.mp4", "new")
        move.move_library(self.local, self.drive)
        self.assertEqual((self.drive / "a.mp4").read_text(), "old")
        self.assertEqual((self.drive / "a_2.mp4").read_text(), "new")

    def test_missing_drive_keeps_local_files(self):
        source = self.write(self.local, "a.mp4", "clip")
        with self.assertRaises(move.MoveError):
            move.move_library(self.local, self.drive / "unplugged")
        self.assertTrue(source.exists())

    def test_refuses_to_move_into_itself(self):
        source = self.write(self.local, "a.mp4", "clip")
        for bad in (self.local, self.local / "sub"):
            bad.mkdir(exist_ok=True)
            with self.assertRaises(move.MoveError):
                move.move_library(self.local, bad)
        self.assertTrue(source.exists())


class Gain(unittest.TestCase):
    def test_single_gain_towards_target(self):
        self.assertEqual(split.gain_for(-30.0, -16.0), 14.0)

    def test_gain_is_capped_for_near_silent_tapes(self):
        self.assertEqual(split.gain_for(-70.0, -16.0), 24.0)

    def test_recording_volume_is_added_on_top_of_normalisation(self):
        self.assertEqual(split.sound_options(14.0, -3.0), ["-af", "volume=11.0dB,alimiter=limit=0.89:level=false"])

    def test_no_change_leaves_sound_alone(self):
        self.assertEqual(split.sound_options(0.0, 0.0), [])


class Blank(unittest.TestCase):
    blue, black, dark = bytes((30, 20, 200)), bytes((16, 16, 16)), bytes((70, 50, 40))

    def test_black_is_black_but_a_dim_scene_is_not(self):
        self.assertTrue(split.is_black(self.black * 576))
        self.assertFalse(split.is_black(self.dark * 576))
        self.assertFalse(split.is_black(self.black * 556 + self.dark * 20))

    def test_long_black_is_removed_but_a_short_one_is_kept(self):
        kinds = ["picture"] * 8 + ["black"] * 8 + ["picture"] * 8 + ["black"] * 40
        self.assertEqual(split.runs_of_footage(kinds, rate=4), [(0.0, 6.0)])

    def test_blue_is_removed_however_short(self):
        kinds = ["picture"] * 8 + ["blue"] * 4 + ["picture"] * 8
        self.assertEqual(split.runs_of_footage(kinds, rate=4), [(0.0, 2.0), (3.0, 5.0)])


if __name__ == "__main__":
    unittest.main()
