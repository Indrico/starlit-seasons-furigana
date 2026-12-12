import hashlib
import json
from pathlib import Path
import tempfile
import unittest

from generate import Annotator, align, build, compound_segments, lua_string


class FuriganaTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.overrides = json.loads(Path(__file__).with_name("overrides.json").read_text(encoding="utf-8"))
        cls.annotator = Annotator(cls.overrides)

    def readings(self, text):
        segments, issues = self.annotator.annotate(text)
        self.assertEqual("".join(s["base"] for s in segments), text)
        return {s["base"]: s["reading"] for s in segments if "reading" in s}, issues

    def test_contextual_compound_readings(self):
        readings, issues = self.readings("今日は大人が学校へ行った。")
        self.assertEqual(readings["今日"], "きょう")
        self.assertEqual(readings["大人"], "おとな")
        self.assertEqual(readings["学校"], "がっこう")
        self.assertFalse(issues)

    def test_okurigana_is_not_ruby(self):
        self.assertEqual(align("食べ物", "タベモノ"), [{"base": "食", "reading": "た"}, {"base": "べ"}, {"base": "物", "reading": "もの"}])
        readings, issues = self.readings("食べた物を取り戻したい。")
        self.assertEqual(readings["食"], "た")
        self.assertEqual(readings["物"], "もの")
        self.assertFalse(issues)

    def test_controls_and_placeholders_are_preserved(self):
        text = '<color value="赤">学校</>\n{PlayerName}と食べる。\\n%1$s'
        segments, _ = self.annotator.annotate(text)
        self.assertEqual("".join(s["base"] for s in segments), text)
        controls = [s["base"] for s in segments if s.get("control")]
        self.assertEqual(controls, ['<color value="赤">', '</>', '\n', '{PlayerName}', '\\n', '%1$s'])
        self.assertFalse(any(s.get("reading") for s in segments if s.get("control")))

    def test_names_and_unrelated_kanji_are_not_confused(self):
        readings, _ = self.readings("奥空心白と真が学校へ行く。")
        self.assertEqual(readings["奥空心白"], "おくぞらこはく")
        self.assertEqual(readings["真"], "まこと")
        # Matching the name token must not turn 真っ赤 into まことっあか.
        segments, _ = self.annotator.annotate("真っ赤")
        self.assertFalse(any(s.get("reading") == "まこと" for s in segments))

    def test_small_katakana_inside_proper_name(self):
        readings, issues = self.readings("城ヶ崎美嘉")
        self.assertEqual(readings["城ヶ崎美嘉"], "じょうがさきみか")
        self.assertFalse(issues)

    def test_standalone_given_names(self):
        for name, expected in self.overrides["tokens"].items():
            with self.subTest(name=name):
                segments, issues = self.annotator.annotate(name)
                self.assertEqual("".join(s.get("reading", s["base"]) for s in segments), expected)
                self.assertFalse(issues)

    def test_common_pronoun_override_does_not_rewrite_compounds(self):
        readings, issues = self.readings("私は私立の学校へ行く。")
        self.assertEqual(readings["私"], "わたし")
        self.assertEqual(readings["私立"], "しりつ")
        self.assertFalse(issues)

    def test_whole_token_corrections_cover_split_numerals_and_idioms(self):
        for surface, kana in {
            "一歩": "いっぽ", "一杯": "いっぱい", "第一歩": "だいいっぽ",
            "一石二鳥": "いっせきにちょう", "四字熟語": "よじじゅくご",
            "一日千秋": "いちじつせんしゅう", "三位一体": "さんみいったい",
            "二人三脚": "ににんさんきゃく", "今日中": "きょうじゅう",
        }.items():
            with self.subTest(surface=surface):
                self.assertEqual(self.readings(surface), ({surface: kana}, []))

    def test_digit_counter_uses_one_ruby_span_and_keeps_original_width(self):
        for surface, kana in {
            "1人": "ひとり", "２人": "ふたり", "１人１人": "ひとりひとり",
            "１曲目": "いっきょくめ", "2曲目": "にきょくめ", "１日中": "いちにちじゅう",
        }.items():
            with self.subTest(surface=surface):
                self.assertEqual(self.annotator.annotate(surface),
                                 ([{"base": surface, "reading": kana}], []))

    def test_longest_match_wins_without_slicing_larger_tokens(self):
        self.assertEqual(self.readings("１人前"), ({"１人前": "いちにんまえ"}, []))
        self.assertEqual(self.readings("世界一周"), ({"世界一周": "せかいいっしゅう"}, []))
        self.assertEqual(self.readings("１２人"), ({"人": "にん"}, []))
        self.assertEqual(self.readings("一通り"), ({"一通": "ひととお"}, []))

    def test_day_correction_can_be_scoped_to_one_source(self):
        text = "１日かけて調べた。"
        digest = hashlib.sha256(text.encode()).hexdigest()
        custom = Annotator({"source_compounds": {digest: {"1日": "いちにち"}}})
        self.assertEqual(custom.annotate(text)[0][0], {"base": "１日", "reading": "いちにち"})
        baseline = Annotator()
        for other in ("１日かけて調べた！", "４月１日", "１日"):
            with self.subTest(other=other):
                self.assertEqual(custom.annotate(other), baseline.annotate(other))
                self.assertEqual(self.annotator.annotate(other), baseline.annotate(other))

    def test_compounds_respect_controls_and_token_override_priority(self):
        text = "１{２人}人\n２人"
        segments, _ = self.annotator.annotate(text)
        self.assertEqual("".join(s["base"] for s in segments), text)
        self.assertEqual([s["base"] for s in segments if s.get("control")], ["{２人}", "\n"])
        self.assertFalse(any(s.get("reading") == "ひとり" for s in segments))
        token = Annotator({"compounds": {"今日中": "きょうじゅう"}, "tokens": {"中": "なか"}})
        self.assertEqual(token.annotate("今日中")[0][-1], {"base": "中", "reading": "なか"})

    def test_markers_and_katakana_glosses_stay_plain(self):
        self.assertEqual(self.readings("AB型"), ({"型": "がた"}, []))
        self.assertEqual(self.readings("だーい好き"), ({"好": "す"}, []))
        self.assertEqual(self.readings("頑張れー"), ({"頑張": "がんば"}, []))
        for label in ("学校（スクール）", "学校(スクール)"):
            with self.subTest(label=label):
                self.assertEqual(self.readings(label), ({"学校": "がっこう"}, []))

    def test_all_compound_overrides_align_and_scope_keys_are_valid(self):
        rules = self.overrides["source_compounds"]
        for digest in rules:
            self.assertRegex(digest, r"^[0-9a-f]{64}$")
        for group in (self.overrides["compounds"], *rules.values()):
            for surface, reading in group.items():
                with self.subTest(surface=surface):
                    segments = compound_segments(surface, reading)
                    self.assertEqual("".join(s["base"] for s in segments), surface)
                    self.assertTrue(any("reading" in s for s in segments))
        with self.assertRaises(ValueError):
            compound_segments("1人", "not kana")

    def test_reunion_today_uses_exact_source_override_only(self):
        text = "ふふっ。それで、今日再会して……どうですか？\n私、変わりました？"
        readings, issues = self.readings(text)
        self.assertEqual(readings["今日"], "きょう")
        self.assertFalse(issues)
        # A formal-context line must retain the tokenizer's own decision.
        other = "今日に至るまで、学校は変わらない。"
        baseline = Annotator({**self.overrides, "source_tokens": {}})
        self.assertEqual(self.annotator.annotate(other), baseline.annotate(other))

    def test_supplementary_unicode_is_preserved_and_reported(self):
        text = "𠮷𰀀😀学校\r\n"
        segments, issues = self.annotator.annotate(text)
        self.assertEqual("".join(s["base"] for s in segments), text)
        self.assertTrue(any("𰀀" in issue["surface"] for issue in issues))

    def test_lua_control_escaping(self):
        self.assertEqual(lua_string('a\n1"\\'), '"a\\0101\\"\\\\"')

    def test_build_deduplicates_without_losing_provenance(self):
        source = "学校"
        with tempfile.TemporaryDirectory() as folder:
            output = Path(folder)
            coverage = build([{"asset": "a", "row_id": "1", "source_text": source}, {"asset": "b", "row_id": "2", "source_text": source}], output, self.overrides)
            self.assertEqual(coverage["input_records"], 2)
            self.assertEqual(coverage["unique_source_texts"], 1)
            data = json.loads((output / "readings.json").read_text(encoding="utf-8"))
            self.assertEqual([record["asset"] for record in data], ["a", "b"])
            self.assertEqual(len(data[0]["source_sha256"]), 64)
            self.assertIn("がっこう", (output / "readings.lua").read_text(encoding="utf-8"))
            self.assertEqual(coverage["manually_reviewed_records"], 0)


if __name__ == "__main__":
    unittest.main()
