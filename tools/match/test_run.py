import tempfile
import unittest
from pathlib import Path

from run import decision, recount, select_openings


class MatchTests(unittest.TestCase):
    def test_sprt_decisions(self):
        self.assertEqual(decision("sprt_h0", 37, 500, True), "H0")
        self.assertEqual(decision("sprt_h1", 42, 500, True), "H1")
        self.assertEqual(decision("completed", 500, 500, True), "inconclusive")
        self.assertEqual(decision("completed", 500, 500, False), "fixed_budget")
        for reason in ("completed", "interrupted", "error"):
            with self.assertRaises(ValueError):
                decision(reason, 499, 500, True)

    def test_pair_recount_and_duplicate_color(self):
        opening = "7k/8/5KQ1/8/8/8/8/8 w - -"

        def game(white, black):
            return (f'[White "{white}"]\n[Black "{black}"]\n[Round "1"]\n'
                    f'[FEN "{opening} 0 1"]\n[SetUp "1"]\n[Result "1-0"]\n'
                    '[PlyCount "1"]\n[Termination "normal"]\n\n1. Qg7# 1-0\n\n')

        with tempfile.TemporaryDirectory() as folder:
            path = Path(folder) / "games.pgn"
            first = game("Candidate", "Baseline")
            path.write_text(first + game("Baseline", "Candidate"), encoding="utf-8")
            score = recount(path, [opening])
            self.assertEqual(score["pair_counts"], [0, 0, 1, 0, 0])
            self.assertEqual((score["wins"], score["draws"], score["losses"]), (1, 0, 1))
            path.write_text(first * 2, encoding="utf-8")
            with self.assertRaisesRegex(ValueError, "Duplicate color"):
                recount(path, [opening])
            flag = first.replace("normal", "time forfeit").replace("1-0", "0-1")
            flag = flag.replace('PlyCount "1"', 'PlyCount "0"').replace("1. Qg7# ", "")
            path.write_text(flag, encoding="utf-8")
            score = recount(path, [opening])
            self.assertEqual(score["unpaired_games"], 1)
            self.assertEqual(score["time_losses"], {"Candidate": 1, "Baseline": 0})

    def test_book_cannot_repeat_to_fill_budget(self):
        book = Path(__file__).with_name("smoke.epd")
        self.assertEqual(select_openings(book, 8, 42), select_openings(book, 8, 42))
        with self.assertRaisesRegex(ValueError, "8 unique positions"):
            select_openings(book, 500, 42)


if __name__ == "__main__":
    unittest.main()
