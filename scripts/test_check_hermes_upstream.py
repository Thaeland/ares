import json
import unittest

from scripts.check_hermes_upstream import summarize


class UpstreamDriftTest(unittest.TestCase):
    def test_caught_up_when_neither_side_is_behind(self):
        report = summarize(
            "abc",
            {"ahead_by": 0, "behind_by": 0},
            "def",
            {"ahead_by": 0, "behind_by": 3},
        )
        self.assertFalse(report["behind"])
        self.assertEqual(report["fork_commits_not_upstream"], 3)

    def test_mobile_pin_behind_is_drift(self):
        report = summarize(
            "pin",
            {"ahead_by": 1149, "behind_by": 0},
            "fork",
            {"ahead_by": 0, "behind_by": 5},
        )
        self.assertTrue(report["behind"])
        self.assertEqual(report["mobile_pin_behind"], 1149)

    def test_fork_main_behind_keeps_unique_commits_visible(self):
        report = summarize(
            "pin",
            {"ahead_by": 0, "behind_by": 0},
            "fork",
            {"ahead_by": 78, "behind_by": 5},
        )
        self.assertTrue(report["behind"])
        self.assertEqual(report["fork_main_behind"], 78)
        self.assertEqual(report["fork_commits_not_upstream"], 5)
        json.dumps(report)


if __name__ == "__main__":
    unittest.main()
