# Offline reading pipeline

`tools/readings/generate.py` creates furigana candidates from original local Japanese text. It does not install a mod, modify game files, or render text by itself.

## Inputs and generation

Use [the source build instructions](build-from-source.md) for the combined
dialogue, localization, profile and texture inputs used in player packages.
For a dialogue-only development build, run

```powershell
& '.\.venv\Scripts\python.exe' tools/readings/generate.py .local/extracted/corpus/dialogue.jsonl --profiles .local/extracted/character-profiles-resolved.json --output .local/generated
```

Those input paths are examples. If you used the external private directory in
[the extraction guide](asset-extraction.md), use its `corpus/dialogue.jsonl` and
`character-profiles-resolved.json` paths instead.

The corpus is either a JSON array or JSONL file containing records like this synthetic example:

```json
{"asset":"/Game/Commu/Localize/example","row_id":"example_001","source_text":"学校へ行く"}
```

`source_text` is required; `asset` and `row_id` are preserved when present. The optional `--profiles` file is a JSON array of original character profile records containing `Kan_Full` and `Ruby`. Nonempty profile readings take priority over the supplied manual character-name overrides. Spaced and compact full-name forms are supported.

The default overrides file is `tools/readings/overrides.json`. Use `--overrides PATH` to supply another local file with `phrases` and `tokens` maps from written forms to kana readings.

For a narrow correction, `source_tokens` maps an exact source text's UTF-8 SHA-256
to token readings. Use the extracted record's `source_sha256` value as the key.
For example, replace `EXACT_SOURCE_SHA256` in this structure with that hash:

```json
{"source_tokens":{"EXACT_SOURCE_SHA256":{"今日":"きょう"}}}
```

These corrections take priority over global token readings only for the matching
source string. Existing phrase/name matches remain unchanged. The reunion
dialogue correction uses this format. A hash key avoids copying the complete
game line into the override file.

### Counters and context

Sudachi can split a word such as `一歩` into an unknown numeral and `歩` read as
`ほ`. The `compounds` map assigns the whole word `いっぽ` without changing either
character elsewhere. The matcher chooses the longest sequence of complete
Sudachi tokens. It stops at name overrides, manually assigned token readings,
line breaks and controls. This lets `１人前` take priority over `１人` and avoids
matching `２人` inside `１２人`.

Use `source_compounds` for a correction that depends on context. Keys are
SHA-256 hashes of the unchanged UTF-8 source, including whitespace and controls.
The following example assigns the duration reading for one source.

```json
{"source_compounds":{"EXACT_SOURCE_SHA256":{"1日":"いちにち"}}}
```

Use ASCII digits in override keys. Only the matching key folds full-width
digits. An explicit counter reading spans the original digits and kanji
together, so `２人` receives `ふたり` over both characters. A kana reading remains
mandatory. For Japanese words with alternating scripts, keep the original
non-kanji anchors in the override value. For example, `AB型` maps to `ABがた`,
which puts `がた` over `型` alone. A parenthesized katakana gloss stays plain
when the dictionary reading aligns with the preceding word by itself.

The current corrections keep ambiguous uses of `一日`, `１日`, `十分` and `今日`
specific to individual source hashes. A calendar date and a duration can have
different readings. See [Mitsumura's explanation of 一日](https://www.mitsumura-tosho.co.jp/webmaga/kotoba-to-manabi/kotoba/detail12).
Fixed expressions have separate entries, including
[一日千秋](https://www.kanjipedia.jp/kotoba/0000213900),
[二人三脚](https://www.kanjipedia.jp/kotoba/0005420900) and
[三位一体](https://www.kanjipedia.jp/kotoba/0002630400).

## Processing rules

- SudachiPy 0.6.11 and SudachiDict-core 20241021 are pinned together. The later 0.7 dictionary-format transition is intentionally outside this implementation.
- The exact source text is retained. Concatenating every output segment's `base` must reconstruct it byte-for-byte when encoded as UTF-8; the generator raises an error on a mismatch.
- Kanji compounds share a reading. Kana anchors split inflected forms, for example `食べ物` becomes `食/た`, `べ`, `物/もの`.
- Tags, substitution placeholders, escaped controls, and actual line breaks are preserved as `control=true` segments without readings. The actual extracted corpus contained only `<pop_G>` and `</>` rich-text tags, 41 pairs in total.
- Known full names and multi-character given names are matched before tokenization because the tokenizer can split names such as 心白 into ordinary words. Single-character name overrides apply only to whole tokens.
- The token `私` defaults to the common reading `わたし`; compounds such as `私立` retain their dictionary reading. Formal character-specific `わたくし` remains a contextual review case.
- Out-of-dictionary words and failed alignments keep their original text without an invented reading and are reported for review.

## Outputs

Keep generated outputs in the ignored `.local/` directory or a private directory outside the repository.

| File | Contents |
| --- | --- |
| `readings.json` | Source text, asset/row identity, source SHA-256, and segments |
| `readings.lua` | Lua table keyed by exact source text, with segment arrays as values |
| `coverage.json` | Counts, dependency versions, effective override hash, and review status |
| `unresolved.json` | Source records with out-of-dictionary or alignment failures |

Example Lua value:

```lua
return {
  ["学校へ行く"] = {
    {base="学校", reading="がっこう"},
    {base="へ"},
    {base="行", reading="い"},
    {base="く"},
  },
}
```

Plain segments may be combined. Lua control bytes use fixed-width decimal escapes, and Japanese characters remain UTF-8. Runtime code must interpret controls according to game behavior rather than displaying raw markup.

## Validation and limitations

The 24 reading tests cover token boundaries, digit widths, contextual scope,
idioms, kana alignment, source reconstruction, controls, profile aliases,
texture bindings, Lua escaping and duplicate records.

The combined build used the same 71,309 records and 62,508 distinct strings
as alpha.3. The corrections changed 453 distinct strings across 519 records.
The original source, order, identity, SHA-256 and control segments matched
the previous build throughout. The 160 name aliases and 99 image bindings
remained byte-identical in the exported bindings file.

| Measure | Alpha.3 | Updated generation |
| --- | ---: | ---: |
| Distinct strings with readings | 56,494 | 56,506 |
| Visible kanji with a reading, out of 295,416 | 294,980 | 295,405 |
| Records with unresolved cases | 467 | 9 |

All 62,508 distinct sources passed a Lua 5.4 lookup comparison with the
generated Python segments. The 56,506 annotated strings reconstructed the
expected spans and controls. Unannotated strings returned no entry.

Coverage counts whether a candidate exists. Zero complete records have had
manual linguistic review. The nine remaining unresolved records include
ambiguous names, stylized text and counters. Other candidates can still be
wrong even if every kanji has a reading. Exact-text lookup cannot distinguish
identical lines spoken by different characters or resolve arbitrary
player-entered names and changed text.

Original character readings are local input. The source-only overrides file also uses names and romanizations from the [official character listing](https://starlit-season.idolmaster.jp/idol/). No original dialogue corpus, generated lookup table, character profile asset, or encryption key is included in this repository.

## Prebuilt release annotations

`export_annotations.py` converts the private `readings.json` to a shareable
`starlit-furigana-spans-v1` Lua table. It contains only exact-source SHA-256 keys,
UTF-8 byte lengths, span positions, control flags, and kana readings. Original
base text, row identities, and asset paths are omitted. Unannotated rows are
omitted; duplicate sources share an entry. The exporter rejects non-kana
readings and conflicting entries.

At runtime `reading_lookup.lua` hashes the widget's exact UTF-8 text and restores
base segments from that widget. The new `sha256.lua` module is checked against
Python's SHA-256, including Unicode and block-padding boundaries. Legacy private
exact-text tables remain supported for source builds.

Maintainers should pass the combined `readings.json`, calibrated
`ui-bindings.lua`, compiled native bridge and pinned loader to the
[Windows packager](../tools/build_release.py). Players can follow
[the installation guide](usage.md) without generating any files.
