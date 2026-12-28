# Test fonts

`NotoSansSC-subset.ttf` is the CJK face the fallback chain is tested against (`text/cjkFallback`,
`src/test/fontFallbackCheck.ms`). It is not a font for applications: void2d loads real CJK and
emoji families from the host on a miss (docs/VOID2D.md "Text").

Built from `ofl/notosanssc/NotoSansSC[wght].ttf` at google/fonts `2894aab31764`, licensed
under the SIL Open Font License 1.1 (`NotoSansSC-OFL.txt`; the reserved name is "Source",
which this subset does not use):

```sh
python tests/fonts/notoSansScChars.py        # writes unicodes.txt: 504 common hanzi,
                                             # ASCII, CJK punctuation, fullwidth forms
python -m fontTools.varLib.instancer "NotoSansSC[wght].ttf" wght=400 --update-name-table -o NotoSansSC-400.ttf
python -m fontTools.subset NotoSansSC-400.ttf --unicodes-file=unicodes.txt \
    --output-file=NotoSansSC-subset.ttf --layout-features='*' --name-IDs='*' --name-legacy --no-hinting
```

The weight axis is pinned because stb_truetype reads the default instance of a variable font,
which for this family is Thin (100).

`zeroedDecorations.ttf` and `zeroThickness.ttf` are two- and three-glyph subsets of Inter
(`assets/font.ttf`, OFL, no reserved name) with their decoration tables broken on purpose, for
the fallback rule in `src/test/faceCheck.ms`: the first has `post` and the `OS/2` strikeout zeroed
and `OS/2` cut to version 1, so the ex height is measured from `x`; the second keeps the
positions, zeroes the thicknesses and the `OS/2` heights, so the estimate starts from the ascent.
`zeroLineHeight.ttf` is an `H`-only subset whose `hhea` ascent, descent and line gap are 0, for
the `sizeAdjust` guard in `src/test/fontCheck.ms`. `python tests/fonts/brokenTables.py` rebuilds
all three from `assets/font.ttf`; fontTools stamps `head.modified`, so a rebuild is not
byte-identical.

`NotoColorEmoji-subset.ttf` (17,172 B) is the colour-emoji face the P6 emoji module is tested
against: a CBDT/CBLC font with no `glyf` or `CFF`, so stb_truetype cannot load it and only the
cmap, metrics and strike tables are read. It is Noto Color Emoji cut to U+1F600, 1F44D, 2764,
1F680, 1F389, 23, FE0F and 200D with the layout features dropped (one 109 ppem strike), from the
10,730,124 B `2D/fonts/NotoColorEmoji.ttf` at googlefonts/noto-emoji `main`, SIL Open Font
License 1.1 (`NotoColorEmoji-OFL.txt`, copyright Google LLC, no reserved font name).

`textSymbol.ttf` (744 B), `cbdtSynthetic.ttf` (1,236 B), `sbixSynthetic.ttf` (1,344 B) and
`colrSynthetic.ttf` (884 B) are synthetic faces with our own art, no third-party licence:
`textSymbol` holds outline boxes for U+1F600 and U+2764 (the text-presentation face);
`cbdtSynthetic` holds two CBDT strikes (8 and 16 ppem, format 17 PNG), a cmap 12 and a cmap 14
with VS16 for both codepoints, and no outlines; `sbixSynthetic` holds 12 and 24 ppem strikes
with origin offsets, a `dupe` glyph, a `jpg ` glyph and an empty glyph; `colrSynthetic` holds a
COLR v0 glyph of three layers over a three-colour CPAL palette.

`cbdtBroken.ttf` (1,236 B) is `cbdtSynthetic` with both CBLC strikes' bit depth set to 8, the
face the loader must refuse by name, and `cbdtMixedDepth.ttf` has only the first one set, so that
strike is skipped and the 16 ppem one draws (`python tests/fonts/colourEmoji.py broken` rewrites
both). `cbdtFormats.ttf` holds four strikes that use CBLC index formats 2, 3, 3 and 1 with CBDT
image formats 19, 18, 17 and 18 and shared or per-glyph bearings; `cbdtUvsLast.ttf` is
`cbdtSynthetic` with a (0, 4) format 12 record followed by the (0, 5) format 14 one and no
Windows record; `colrUnion.ttf` is a five-layer COLR v0 glyph whose layers extend the union box
left, right, up and down in turn. All three are our own art.

`colrLigature.ttf` (1,132 B) is a COLR v0 face with our own art whose `ccmp` turns U+2764, U+200D and U+1F600 into one layered glyph, for the sequence a shaped label draws as one colour glyph (`src/test/labelTextColourCheck.ms`, with the shaper on).

`sbixLoop.ttf` is `sbixSynthetic` with the `dupe` glyph pointing at itself in both strikes, the
chain the sbix reader must refuse instead of following.

`colrForeground.ttf` is `colrSynthetic` with its second layer on palette index 0xFFFF (the foreground
colour) and `colrV1Only.ttf` holds a COLR v1 paint graph with no v0 record; the module refuses the
first glyph and the second face by name (`python tests/fonts/colourEmoji.py broken` rewrites both).

`symbolCollection.ttc` (1,968 B) holds `textSymbol` then `cbdtSynthetic`: the sfnt peek must read
the first font of a collection, which is the drawable one.

```sh
python tests/fonts/colourEmoji.py NotoColorEmoji.ttf   # rewrites the faces above
```

The generator pins `head.created` and `head.modified`, so a re-run is byte-identical.

`cmap/*.ttf` and `cmap/*.ttc` are byte-built sfnt files with a hand-assembled `cmap` and
placeholder tables, for the sfnt peek (`src/void2d/sfnt.ms`): a control per format, cmaps whose
offsets, counts or length run outside their table, truncated cmaps, and a directory entry or
collection offset that wraps 32 bits (`src/test/sfntBoundsCheck.ms`); one font per cmap format
(0, 4, 6, 12, 13 and two it does not read), per record order that decides which subtable is
chosen, and per variation-sequence record shape (`src/test/sfntCmapCheck.ms`).
`cmap/coversButUnloadable.otf` is an OpenType font whose cmap covers U+1F600 and whose `CFF `
holds Type 1 charstrings: the peek calls it drawable and stb_truetype refuses it (`src/test/fontCheck.ms`).

`cmap/joiners.ttf` is a drawable face whose only glyphs are U+200D and U+FE0F, for the rule
that a joiner or selector loads no fallback face of its own (`src/test/fontCheck.ms`).
`cmap/noOutlines.ttf` covers U+4F60 and U+597D and holds an `hvgl` table in place of `glyf` or `CFF `,
as macOS's PingFang does: the peek calls it neither drawable nor colour, so it is never a fallback.

```sh
python tests/fonts/cmapEdges.py   # rewrites tests/fonts/cmap/; no fontTools needed, byte-identical
```

`cffSynthetic.otf` (692 B) is a synthetic CFF face with our own art, no third-party licence: `A` is one cubic curve, `B` a box of lines, for the SDF regime's cubic fallback (`src/test/labelTextSdfCheck.ms`); `python tests/fonts/cffSynthetic.py` rebuilds it.

`shapeFixture.ttf` (1,548 B) is the face the shaper is pinned against (P6, `docs/VOID2D.md`
"Shaper module"), our own boxes and no third-party licence. Programming-font ligatures are all
`calt`, one glyph in and one out, so only a font built for it exercises the other mechanisms
deterministically: `liga` `f i` to one glyph (many to one), `calt` `a b` to `b.alt` (one to one),
`ccmp` U+00E9 to `e` plus a combining mark (one to many), a `kern` pair `A V` of -100, and `mark`
attaching U+0301 to `e` with a non-zero y offset. `python tests/fonts/shapeFixture.py` rebuilds it
byte for byte (the generator pins `head.created` and `head.modified`).

`lineShapesFallback.ttf` is a boxes-only supplementary-plane face, our own art and no
third-party licence. It keeps `src/test/lineShapesCheck.ms`'s Unicode inputs on real file
fallbacks in Node, where browser font discovery is unavailable. Its generator reuses
`colourEmoji.py`'s font builder without changing the shared symbol or colour fixtures:

```sh
python -B tests/fonts/lineShapesFallback.py
```

Verified on rtx with `msc` `56ad1fdf80f`, from base tree
`afad70d9e15f81cb289bfa94c78be2c4dd84760a`: the entry SHA256 was
`e5095c90e4294e3e22f894db090f3b1510a2b6c55416d4a27a42cb2853b120e5`,
and the fixture SHA256 was
`e2eac318ed9675b27314fe6f62adff0e2c0ebee8c2162997d68b77e4ba365afd`.
The unchanged entry reproduced the missing-DOM/font failure; the updated entry gave
`Tests 120 passed (120)` on Node and `Tests 449 passed (449)` / `Tests 450 passed (450)`
on native without / with shaping and BiDi. Commands:

```sh
msc test --target=js -d:webgpu -d:voidShaper -d:voidBidi src/test/lineShapesCheck.ms
msc test -d:voidDummy src/test/lineShapesCheck.ms
msc test -d:voidDummy -d:voidShaper -d:voidBidi src/test/lineShapesCheck.ms
```

These check file-backed geometry in Node and native, not browser font discovery,
GPU rendering or performance. Regenerating the 736-byte fixture was byte-identical.

`ligatureFeatures.ttf` (1,176 B) is a second boxes-only face, our own art and no third-party licence, for
the optional ligatures letter spacing turns off: `liga` `f i` and `clig` `a b`, each to its own glyph,
and a `kern` single adjustment of (300, 400) on `f_i` for the many-to-one offset. `dlig` and `hlig`
are off by default in kb, so an author who turns them on wins over letter spacing and nothing
observes their entries in the optional list. `python tests/fonts/ligatureFeatures.py` rebuilds it.

`cascadiaSubset.ttf` (48,064 B) is Cascadia Code `v2407.24` (microsoft/cascadia-code, the
`ttf/CascadiaCode.ttf` of its release zip) pinned to `wght=400` and cut to U+0020-007E with every
layout feature kept, for the `calt` ligature strings `-> != == => www /*` (`CascadiaCode-OFL.txt`,
SIL Open Font License 1.1, copyright Microsoft, reserved font name "Cascadia Code"). The licence
forbids a modified version under the reserved name, so the generator renames the family to
"Void Code Ligatures"; the filename is a description of where the glyphs come from, not the font
name. Not the copy in `C:/Windows/Fonts`: that one carries Microsoft's own wording on top.

```sh
python tests/fonts/cascadiaSubset.py CascadiaCode.ttf    # rewrites cascadiaSubset.ttf
```

`notoSansDevanagariSubset.ttf` (42,964 B), `notoSansThaiSubset.ttf` (18,092 B),
`notoSansKhmerSubset.ttf` (10,728 B) and `notoSansArabicSubset.ttf` (10,452 B) are the complex-script
faces of the full shaping oracle (`tests/oracle/shape.rows`): each is cut to the codepoints of its
sample words with every layout feature kept, from `ofl/notosans*/NotoSans*[wdth,wght].ttf` at
google/fonts `5e8a3ba8` (SIL Open Font License 1.1, copyright The Noto Project Authors, no reserved
font name; `NotoSans<Script>-OFL.txt`). Devanagari, Khmer and Arabic are pinned to `wght=400
wdth=100`; Thai keeps its `fvar`, `gvar` and `HVAR`, so one row shapes a variable face at its
default instance.

```sh
python tests/fonts/complexScripts.py DIR   # DIR holds devanagari.ttf, thai.ttf, arabic.ttf, khmer.ttf
```

The same script cuts nine more faces for the rows where `kb_text_shape` shaped real words otherwise
than HarfBuzz does (docs/VOID2D.md "Shaper module"): `notoSansKrSubset.ttf`,
`notoSansMyanmarSubset.ttf`, `notoSansSinhalaSubset.ttf`, `notoSansBengaliSubset.ttf`,
`notoSansTeluguSubset.ttf`, `notoSansLaoSubset.ttf`, `notoSansKhmerMarksSubset.ttf`,
`notoSerifTibetanSubset.ttf` and `notoNastaliqUrduSubset.ttf`, from google/fonts `d50d12f1`, pinned
as above (same licence; the `-OFL.txt` beside them). A face carries the characters a shaper may
decompose to, or its row cannot fail: the two halves of U+0C48 for Telugu, U+1025 and U+102E for
U+1026.

```sh
python tests/fonts/complexScripts.py DIR korean myanmar sinhala bengali telugu lao tibetan khmerMarks urdu
```

`skippedGlyphs.ttf` (1,256 B) is synthetic (`skippedGlyphs.py`): contextual rules of formats 1 and 2
that name a joiner their lookup skips, and a cursive chain over a base its lookup skips.

`notoSansHebrewSubset.ttf` (18,456 B) is the Hebrew face of the BiDi layout tests and goldens
(docs/VOID2D.md P7): the alef-bet with its final forms, a few points, the Latin letters and digits
and the punctuation the tests lay out beside them, so a mixed-direction line needs no fallback
face. It is cut from `ofl/notosanshebrew/NotoSansHebrew[wdth,wght].ttf` at google/fonts `main` of
2026-10-08, pinned to `wght=400 wdth=100`, every layout feature kept (SIL Open Font License 1.1,
copyright The Noto Project Authors; `NotoSansHebrew-OFL.txt`).

```sh
python tests/fonts/hebrewSubset.py hebrew.ttf   # the google/fonts file, saved as hebrew.ttf
```
