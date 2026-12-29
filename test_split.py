import datetime as dt
import unittest

import split

D = dt.date(2002, 6, 19)


def run(start, seconds, tod, date=D, step=0.5):
    """Readings for one recording: video time `start`, camera clock `tod` (seconds)."""
    n = int(seconds / step)
    return [(start + i * step, int(tod + i * step), date) for i in range(n)]


class Parse(unittest.TestCase):
    def test_date_and_time(self):
        self.assertEqual(split.parse("19|6 2002|7:25:33"), (26733, D))

    def test_time_without_date(self):
        self.assertEqual(split.parse(",6 2002|7:27:20"), (26840, None))

    def test_garbage(self):
        self.assertEqual(split.parse("SP NED 1"), (None, None))


class Recordings(unittest.TestCase):
    def test_clock_jump_starts_new_recording(self):
        r = run(0, 10, 1000) + run(10, 10, 1500)
        self.assertEqual(len(split.recordings(r)), 2)

    def test_single_misread_is_ignored(self):
        r = run(0, 10, 1000)
        r[7] = (r[7][0], 99, D)
        self.assertEqual(len(split.recordings(r)), 1)

    def test_unreadable_stretch_does_not_split(self):
        r = run(0, 10, 1000) + run(40, 10, 1040)
        self.assertEqual(len(split.recordings(r)), 1)

    def test_date_is_majority_vote(self):
        r = run(0, 10, 1000)
        r[2:5] = [(t, c, dt.date(2002, 8, 19)) for t, c, _ in r[2:5]]
        self.assertEqual(split.recordings(r)[0].date, D)

    def test_odd_date_between_two_matching_days_is_corrected(self):
        other = dt.date(2002, 6, 18)
        r = run(0, 10, 1000) + run(10, 10, 1500, other) + run(20, 10, 2000)
        self.assertEqual([x.date for x in split.recordings(r)], [D, D, D])


class Clips(unittest.TestCase):
    def test_boundary_uses_scene_cut(self):
        recs = split.recordings(run(0, 10, 1000) + run(10, 10, 1500))
        clips = split.clips(recs, [(0, 20)], {9.7: 0.8, 12.0: 0.9})
        self.assertEqual([(c.start, c.end) for c in clips], [(0, 9.7), (9.7, 20)])

    def test_blue_is_removed(self):
        recs = split.recordings(run(5, 10, 1000))
        clips = split.clips(recs, [(5, 15)], {})
        self.assertEqual([(c.start, c.end) for c in clips], [(5, 15)])

    def test_long_unreadable_stretch_between_recordings_is_kept_undated(self):
        recs = split.recordings(run(0, 10, 1000) + run(40, 10, 9000))
        clips = split.clips(recs, [(0, 50)], {})
        self.assertEqual([c.date for c in clips], [D, None, D])
        self.assertEqual(sum(c.end - c.start for c in clips), 50)

    def test_footage_without_any_stamp_is_kept(self):
        clips = split.clips([], [(3, 20)], {})
        self.assertEqual([(c.start, c.end, c.date) for c in clips], [(3, 20, None)])


class Library(unittest.TestCase):
    def test_path_is_year_month_name_day(self):
        clip = split.Clip(0, 5, D, 26733)
        self.assertEqual(split.name_for(clip, 1), "2002/June/19/2002-06-19_07-25-33.mp4")

    def test_metadata_carries_recording_time(self):
        args = split.metadata_for(split.Clip(0, 5, D, 26733))
        self.assertIn("title=2002-06-19 07:25:33", args)
        self.assertIn("creation_time=2002-06-19T05:25:33Z", args)

    def test_undated_has_no_invented_date(self):
        clip = split.Clip(0, 5, None, None)
        self.assertEqual(split.name_for(clip, 3, "Tape"), "undated/Tape_003.mp4")
        self.assertEqual(split.metadata_for(clip), [])


if __name__ == "__main__":
    unittest.main()
