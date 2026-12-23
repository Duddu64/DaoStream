#!/usr/bin/env python3
"""Unit tests for the DaoStream strfry writePolicy plugin."""

import unittest

from daostream_policy import evaluate_event


class DaoStreamPolicyTest(unittest.TestCase):
    NOW = 1_797_900_000
    PUBKEY = "a" * 64

    def _base_event(self, kind: int, tags: list, content: str = "") -> dict:
        return {
            "id": "1" * 64,
            "pubkey": self.PUBKEY,
            "kind": kind,
            "created_at": self.NOW,
            "content": content,
            "tags": tags,
        }

    def test_accepts_valid_nip71_short_video(self):
        ev = self._base_event(
            22,
            [
                ["title", "Edit épico de Murim"],
                [
                    "imeta",
                    "url https://blossom.primal.net/abc.mp4",
                    "m video/mp4",
                    "image https://blossom.primal.net/poster.jpg",
                ],
                ["thumb", "https://blossom.primal.net/poster.jpg"],
                ["t", "murim"],
            ],
            content="Melhor cena do arco!",
        )
        action, msg = evaluate_event(ev, now_sec=self.NOW)
        self.assertEqual(action, "accept", msg)

    def test_rejects_nip71_video_without_imeta_or_with_private_url(self):
        missing_imeta = self._base_event(21, [["title", "Review sem vídeo"]])
        action, msg = evaluate_event(missing_imeta, now_sec=self.NOW)
        self.assertEqual(action, "reject")
        self.assertIn("imeta", msg)

        private_url = self._base_event(
            22,
            [
                ["title", "SSRF attempt"],
                ["imeta", "url https://127.0.0.1/video.mp4", "m video/mp4"],
            ],
        )
        action, msg = evaluate_event(private_url, now_sec=self.NOW)
        self.assertEqual(action, "reject")
        self.assertIn("public https://", msg)

    def test_accepts_nip56_report_and_nip51_bookmarks(self):
        report_ev = self._base_event(
            1984,
            [["e", "2" * 64, "spam"], ["p", "3" * 64, "spam"]],
            content="spam report",
        )
        action, msg = evaluate_event(report_ev, now_sec=self.NOW)
        self.assertEqual(action, "accept", msg)

        bookmark_ev = self._base_event(10003, [["e", "2" * 64]])
        action, msg = evaluate_event(bookmark_ev, now_sec=self.NOW)
        self.assertEqual(action, "accept", msg)

    def test_validates_community_theme_35004(self):
        valid = self._base_event(
            35004,
            [
                ["d", "phantom-spirit"],
                ["schema", "daostream.theme.v1"],
                ["title", "Phantom Spirit"],
                ["wallpaper", "https://blossom.primal.net/bg.jpg"],
            ],
        )
        self.assertEqual(evaluate_event(valid, now_sec=self.NOW)[0], "accept")

        bad_schema = self._base_event(
            35004,
            [["d", "x"], ["schema", "other.v1"], ["title", "Bad"]],
        )
        self.assertEqual(evaluate_event(bad_schema, now_sec=self.NOW)[0], "reject")

    def test_blocks_takedown_coordinate_and_banned_pubkey(self):
        ev = self._base_event(
            22,
            [
                ["title", "Clipe"],
                ["imeta", "url https://blossom.primal.net/ok.mp4"],
                ["a", f"35001:{self.PUBKEY}:blocked-work"],
            ],
        )
        action, _ = evaluate_event(
            ev,
            now_sec=self.NOW,
            blocked_coords={f"35001:{self.PUBKEY}:blocked-work"},
        )
        self.assertEqual(action, "reject")

        action2, _ = evaluate_event(
            ev,
            now_sec=self.NOW,
            blocked_pubkeys={self.PUBKEY},
        )
        self.assertEqual(action2, "reject")


if __name__ == "__main__":
    unittest.main()
