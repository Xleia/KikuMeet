"""Validate the actual Swift catalog on hosts without an iOS SDK."""
from collections import Counter
from pathlib import Path
import unicodedata
import unittest


def folded(value):
    width = unicodedata.normalize("NFKC", value).casefold()
    return "".join(chr(ord(c) - 96) if "ァ" <= c <= "ヶ" else c for c in width)


def read_rows():
    path = Path(__file__).resolve().parents[1] / "Core" / "GlossaryCatalog.swift"
    data = path.read_text(encoding="utf-8").split('private static let source = """\n')[1].split('\n"""')[0]
    category = None
    for line in data.splitlines():
        if line.startswith("#"):
            category = line[1:]
        else:
            term, kana, meaning, aliases, example = line.split("|")
            yield category, term, kana, meaning, aliases, example


class CatalogTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.rows = list(read_rows())

    def test_release_coverage(self):
        counts = Counter(r[0] for r in self.rows)
        self.assertEqual(len(self.rows), 600)
        self.assertEqual(len(counts), 11)
        self.assertTrue(all(k and n >= 50 for k, n in counts.items()), counts)
        self.assertEqual(len({folded(r[1]) for r in self.rows}), len(self.rows))

    def test_required_fields_and_kana(self):
        for _, term, kana, meaning, aliases, example in self.rows:
            with self.subTest(term=term):
                for value in [term, kana, meaning, example, *(aliases.split("、") if aliases else [])]:
                    self.assertEqual(value.strip(), value)
                    self.assertTrue(value)
                    self.assertNotRegex(value, r'[@|"\\\x00-\x1f]')
                self.assertRegex(kana, r"^[ぁ-んァ-ヶー]+$")
                self.assertRegex(meaning, r"[\u3400-\u9fff]")
                self.assertTrue(len(term) <= 80 and len(kana) <= 120)
                self.assertTrue(len(meaning) <= 240 and len(aliases) <= 240)

    def test_examples_contain_headword_and_sentence(self):
        for _, term, _, _, _, example in self.rows:
            with self.subTest(term=term):
                self.assertIn(term, example)
                self.assertRegex(example, r"[。？]$")
                self.assertRegex(example, r"[ぁ-ん]")
        self.assertEqual(len(set(r[-1] for r in self.rows)), len(self.rows))

    def test_normalized_lookup_keys_do_not_shadow_other_entries(self):
        owners = {}
        for _, term, kana, meaning, aliases, _ in self.rows:
            for key in [term, kana, *meaning.split("／"), *aliases.split("、")]:
                if not key:
                    continue
                self.assertEqual(owners.setdefault(folded(key), term), term, key)

    def test_bidirectional_meeting_vocabulary(self):
        keys = {}
        for _, term, kana, meaning, aliases, _ in self.rows:
            for value in [term, kana, *meaning.split("／"), *aliases.split("、")]:
                if value:
                    keys[folded(value)] = term
        for source, expected in {
            "接口联调": "API連携", "单元测试": "単体テスト",
            "ｕｔ": "単体テスト", "集成测试": "結合テスト", "たんたいてすと": "単体テスト",
            "ﾃﾞｸﾞﾚ": "デグレ", "问题定位": "切り分け", "进度": "進捗",
            "预计完成时间": "完了見込み", "回归测试": "回帰テスト",
            "生产环境": "本番環境", "死锁": "デッドロック", "PR": "プルリクエスト",
            "事务回滚": "ロールバック", "排查中": "調査中", "我查一下": "確認します",
        }.items():
            self.assertEqual(keys[folded(source)], expected, source)
