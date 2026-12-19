"""Unit tests for the standalone versionCode policy."""
import unittest

from version_code_policy import MAX_VERSION_CODE, check_version_code


class VersionCodePolicyTests(unittest.TestCase):
    def check(self, candidate, **kwargs):
        return check_version_code(candidate, **{
            "source_code": 27, "reviewed_history_floor": 2006, "scope": "internal",
            **kwargs,
        })

    def test_strictly_exceeds_reviewed_history(self):
        for candidate in (27, 2006):
            with self.subTest(candidate=candidate), self.assertRaisesRegex(ValueError, "2007"):
                self.check(candidate)
        self.assertEqual(self.check(2007).minimum_next, 2007)

    def test_source_can_be_controlling(self):
        with self.assertRaisesRegex(ValueError, "source"):
            self.check(3000, source_code=3000)
        self.assertEqual(self.check(3001, source_code=3000).floor, 3000)

    def test_installed_is_used_even_above_other_floors(self):
        with self.assertRaisesRegex(ValueError, "installed"):
            self.check(2222, installed_code=2222)
        self.assertTrue(self.check(2223, installed_code=2222).installed_code_checked)

    def test_unknown_installed_and_play_are_not_marked_verified(self):
        decision = self.check(2007)
        self.assertFalse(decision.installed_code_checked)
        self.assertFalse(decision.play_floor_checked)

    def test_play_requires_its_own_floor(self):
        with self.assertRaisesRegex(ValueError, "verified Play Console"):
            self.check(2007, scope="play")
        with self.assertRaisesRegex(ValueError, "Play"):
            self.check(2007, scope="play", play_floor=2007)
        self.assertTrue(self.check(2008, scope="play", play_floor=2007).play_floor_checked)
        self.assertEqual(self.check(2008, play_floor=2007).floor, 2007)

    def test_required_history_is_not_optional(self):
        for value in (None, 0, "2006", False):
            with self.subTest(value=value), self.assertRaisesRegex(ValueError, "reviewed history"):
                self.check(2007, reviewed_history_floor=value)

    def test_bounds_and_types(self):
        for value in (-1, 0, 27.0, "2007", True, MAX_VERSION_CODE + 1):
            with self.subTest(value=value), self.assertRaises(ValueError):
                self.check(value)
        self.assertEqual(self.check(MAX_VERSION_CODE).candidate, MAX_VERSION_CODE)

    def test_exhaustion_fails_closed(self):
        with self.assertRaisesRegex(ValueError, "exhausted"):
            self.check(MAX_VERSION_CODE, source_code=MAX_VERSION_CODE)

    def test_unknown_scope_rejected(self):
        with self.assertRaisesRegex(ValueError, "scope"):
            self.check(2007, scope="preview")


if __name__ == "__main__":
    unittest.main()
