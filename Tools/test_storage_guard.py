import os
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch
import storage_guard as g


class GuardTests(unittest.TestCase):
    def setUp(self):
        directory = tempfile.TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        self.root = Path(directory.name).resolve()
        self.job = self.root / "job-12345678"
        self.job.mkdir()
        self.other = self.root / "keep"
        self.other.write_text("keep")

    def age(self):
        for p in [*self.job.iterdir(), self.job]:
            os.utime(p, (1, 1), follow_symlinks=False)

    def clean(self, dry=False):
        return g.clean_one(self.job, 7, 0, {"Xcode"}, dry)

    def test_age_and_evidence(self):
        with self.assertRaises(ValueError):
            self.clean()
        for name in ("file.log", ".git", "data.sqlite", "App.dSYM", "Current.app", ".keep"):
            f = self.job / name
            f.touch()
            self.age()
            with self.assertRaises(ValueError):
                self.clean()
            f.unlink()

    def test_links(self):
        link = self.root / "job-abcdefgh"
        link.symlink_to(self.job)
        self.assertEqual(list(g.matches(self.root, "job-.*")), [self.job])
        with self.assertRaises(ValueError):
            g.inspect_tree(link, 100)

    def test_idle_and_audit(self):
        self.age()
        with patch.object(g, "activity", return_value=({"Xcode"}, [])):
            self.assertEqual(self.clean(), "busy")
        with patch.object(g, "activity", return_value=(set(), [str(self.job / "open")])):
            self.assertEqual(self.clean(), "busy")
        with patch.object(g, "activity", return_value=(set(), [])):
            self.assertTrue(self.clean(True).startswith("eligible"))
            self.assertTrue(self.job.exists())
            self.assertEqual(self.clean(), "removed")
            self.assertEqual(self.other.read_text(), "keep")

    def test_schedule(self):
        with patch.object(g, "STATE", self.root), patch.object(g, "free", return_value=70*g.GB), patch.object(g, "targets", return_value=[]) as targets, patch.object(g, "review", return_value={}) as review, patch("builtins.print"):
            self.assertEqual(g.execute("--scheduled"), 0)
            targets.assert_called_with(True, False, False)
            self.assertEqual(g.execute("--scheduled"), 0)
            targets.assert_called_with(False, False, False)
            review.assert_called_once()

    def test_levels(self):
        self.assertEqual([g.severity(n*g.GB) for n in (29, 30, 45, 60)],
                         ["urgent", "low", "pressure", "normal"])
