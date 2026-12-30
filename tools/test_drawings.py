"""The approved drawings plan: one table maps exercise names to drawings, and a test fails when a program
exercise is neither mapped nor declared without one; the images are at most 300x240 in 16 greys."""
import json
import struct
import unittest
from pathlib import Path

from build_program import DRAWINGS_TABLE, compile_program, drawing_poses

ROOT = Path(__file__).resolve().parent.parent


def program_names(profile):
    """Every name the watch can put on screen for this profile: warm-up steps, exercises and alternatives."""
    folder = ROOT / "profiles" / profile
    compiled = compile_program(json.loads((folder / "program.json").read_text()),
                               json.loads((folder / "loads.json").read_text()))
    names = set()
    for session, _ in compiled:
        names.update(s["n"] for s in session["steps"] if s["t"] == "w")
        names.update(e["n"] for e in session["ex"].values())
    return names


class Drawings(unittest.TestCase):
    def setUp(self):
        self.table = json.loads(DRAWINGS_TABLE.read_text())

    def test_every_program_exercise_has_a_drawing_or_is_declared_without(self):
        known = set(self.table["exercises"]) | set(self.table["without"])
        for profile in ("author", "starter"):
            with self.subTest(profile=profile):
                self.assertEqual(sorted(program_names(profile) - known), [],
                                 "add each to watch/drawings.json (see art/README.md)")

    def test_every_mapped_drawing_has_images_the_watch_can_hold(self):
        for name, value in self.table["exercises"].items():
            with self.subTest(exercise=name):
                poses = drawing_poses(value.split("/")[1])
                self.assertTrue(poses, value)
                for png in poses:
                    header = png.read_bytes()[:26]
                    width, height, depth, colour = struct.unpack(">IIBB", header[16:26])
                    self.assertLessEqual(width, 300, png.name)
                    self.assertLessEqual(height, 240, png.name)
                    self.assertEqual((depth, colour), (4, 3), f"{png.name}: not a 16 colour PNG")


if __name__ == "__main__":
    unittest.main()
