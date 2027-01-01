# Testing void — tiers, oracles, goldens and the gate (2026-09-20)

What a void change has to prove before it is committed, and who can re-run the proof.

**The problem this doc closed.** Before P0, `msc test src/test/index.ms` was the only thing in this repo that anyone else could run — 425 tests including std's prelude. Everything the last sessions used to judge their work lived in `out/tmp/`, which `.gitignore:5` excludes: the D3D11 readback harness (`out/tmp/capture/capture.{c,h}`, `demo2dCapture.ms`, `cmp.py`, twelve 800×600 `base_*.ppm` goldens) and the two seven-line entry points that made `src/examples/bench2d.ms` runnable. The baseline in [VOID2D.md](VOID2D.md) and the "byte-identical readback" acceptance clauses in [VOID3D.md](VOID3D.md) were produced by files no one could check out, and there was no gate script anywhere in the repo.

**As of P0 (2026-09-20) that is fixed**: `tests/capture/`, `tests/golden/`, `tests/bench/`, `tests/PENDING.md`, `scripts/golden.sh` and `scripts/web-liveness.sh` are committed, and the steps of `build.ms` run the whole thing ("The gate"). What each tier actually covers today is at the end of this doc.

**The model.** Taken from `~/projects/rexa` (`AGENTS.md:132-147`, the Testing block of "Engineering workflow"), which runs it against Neovim for vim and pyte for the terminal: an oracle instead of hand-written expectations wherever a reference implementation exists; cases as data rows with a regenerated, committed snapshot, so CI never needs the oracle; a `PENDING` list of known divergences with reasons, where **a listed case that starts passing fails the run** (`crates/rexa-editor/tests/vim_spec.rs:877-899`); pass rate as the correctness metric with an absolute build-breaking condition; distrust the harness before the engine; a hand-written suite for what the oracle cannot express; a regression test in the same change as the bug; green before every commit.

What follows is that model translated to a renderer, where "reference implementation" is sometimes a maths definition, sometimes a font library, and sometimes another GPU backend.

## The tiers

| Tier | What | GPU | Where it runs | Speed |
|---|---|---|---|---|
| **T0 pure** | Maths, layout, packing, colour, bit layouts | no | everywhere, `msc test` | seconds |
| **T1 display list** | The recorded command and instance streams | no | everywhere, `msc test` | seconds |
| **T2 golden images** | Captured pixels against committed PNGs | yes | per backend | ~a minute |
| **T3 oracles** | Ground truth from outside void | no (mostly) | wherever the tool is | seconds, regen is manual |
| **T4 budget** | Deterministic counters and wasm size; times reported | yes | per backend | ~a minute |
| **T5 judgement** | What no harness can decide | — | a human | — |

The split that matters: **T0, T1 and T3 are the tiers that run in every gate on every machine.** T2 and T4 need a GPU and, for three of the five backends, a machine that is not this one. So everything that can be pushed down into T1 should be — the display list is the lever that makes most of the frame assertable with no GPU at all.

## T0 — pure tests

Already exists. `src/test/index.ms` imports every test file; `msc test` runs the import graph, and that is the whole registration mechanism. Tests are top-level `test "name" { assert expr; }` (`~/metascript/docs/CODE-STYLE.md:377-390`). `src/test/helpers.ms` is the only shared helper: `approx` (absolute 0.005), `approxRel`, `meshTriArea`, `meshHasVert`/`meshHasVertUV`.

Two constraints on everything below come from the language, not from taste:

- **`assert` takes a bare boolean and carries no message.** `expect` does not exist. A snapshot or table comparator must `console.log` the differing rows itself before asserting the difference count is zero, or a failure reports only that an assert failed.
- **`==` compares structs of any size since msc 0.2.55** (re-probed 2026-09-25). On 0.2.53 a struct over 24 bytes failed to compile, which is why older comparators here are written out by field.

Data-driven tables are already the local idiom — `blendModes(): Vec<BlendMode>` looped over in `pipelineCheck.ms:123`, the fixture builders at `rendererCheck.ms:34-89`. Keep that; there is no framework to add.

What T0 gains through the roadmap: the snapping rules as arithmetic, wrap and truncation boundaries over a shaped line, the atlas packer, complementary rounding, Oklab and sRGB interpolation, the gamma/contrast table, instance bit packing, the display-list growth policy.

The five Yoga layout cases that lived in a standalone binary, `tests/layout.test.ms`, with its own runner, are `src/test/layoutCheck.ms` since P4. The port waited on a compiler card that msc BUILD `1718d72c` carries.

## T1 — the display list is assertable with no GPU

**Created at P1.** `tests/displayList/snapshot.ms`, reached from `src/test/index.ms`, with the snapshots beside it as `tests/displayList/<scene>.txt`.

**What it costs, stated rather than glossed.** The tier is GPU-free because the walk records and stops - `finishRecording` closes the open run and the replay is never called. That works because `void2dWhiteView()` on an unset batcher returns 0 and `void2dFrameBegin` only resets statics, so nothing on the recording path calls sokol. The price is that a scene needing a real resource cannot be in a snapshot: a filter allocates a render target and text needs a glyph page. Target ordering and nesting are therefore asserted in `src/void2d/displayList.ms` directly - where they need no scene at all - and the golden scenes are **not** shared with this tier, which is a divergence from the plan below.

It is the largest single win in this doc.

**What it buys.** Every conclusion in VOID2D.md "Frame shape" and "Order and batching" is a statement about a POD stream, not about pixels. Recorded as data, the stream can be asserted in the existing `msc test` tier, in seconds, on every platform, with no GPU, no capture and no golden. It catches exactly what a golden image cannot see — identical pixels produced with ten times the draw calls or ten times the uploaded bytes — and it is the only tier that can assert a **negative**: that nothing was uploaded, that no pass was opened, that a culled subtree contributed no instances.

**What it should assert.**

- **Order.** Painter's order is preserved; a target's command list appears before its consumer's, and no pass is nested at replay (sokol asserts `!in_pass`; Makepad records the bug it had when it got this wrong, MAKEPAD.md:99).
- **Batching, with reasons.** Each command carries why it broke the previous batch (atlas, pipeline, blend, custom shader, clip kind). The snapshot then says `break: atlas`, not just a number, so a regression names its own cause. VOID2D.md's claim that a UI subtree in tree order is about one draw call becomes an assertion on the bench scene.
- **Instances.** Count per mode, total bytes, the growth policy at its boundary — `max(2×, pow2)`, no shrink, and the dropped frame with an error past the cap (GPUI.md:63).
- **Culling.** A node fully outside the *active clip* — not merely outside the viewport — emits nothing. A scrolled list is the case that matters.
- **Snapping as numbers.** The instance a fractional box produces at DPI 1.0, 1.25 and 1.5: independently rounded edges, `snap_stroke` 0→0 else ≥ 1 device pixel, complementary rounding of a fractional split. These are arithmetic, and checking them by eye in a capture is how they stay wrong.
- **Idempotence.** Recording the same unchanged tree twice produces a byte-identical stream. This is the precondition for persistent instance ranges (P5); without it, "a node that did not change has byte-identical instance data" is a hope.
- **Dirty behaviour.** After P5: mutating one node produces exactly one dirty byte range of a known size; a caret blink and a hover produce zero tree walks and zero structural change.
- **Glyph placement.** After P3: the four x-variants and the whole-pixel baseline appear in the instance data as exact numbers.

**Form.** One line per command and per instance, fixed-precision floats, committed as `tests/displayList/<scene>.txt`, regenerated with `VOID_SNAPSHOT=1` on the same run that compares — rexa's shape (`vim_spec.rs:855-857`), so regen and compare never drift apart. The scenes are the golden scenes below, so one table drives both tiers.

## T2 — golden images

**Out of `out/tmp/`.** Proposed layout, all committed:

```
tests/capture/capture.{c,h}       one readback signature, a backend behind it
tests/golden/scenes.ms            the scene table: name, builder, size, dpi, frames
tests/golden/runner.ms            entry: build, render, capture, write
tests/golden/compare.ms           diff, tolerance policy, report
tests/golden/d3d12/<scene>.png    the goldens
```

`out/tmp/capture/capture.c` moves in unchanged: it reads the resolved D3D11 swapchain through sokol's native-handle getters (`sg_d3d11_device()`, and `voidWindowSwapChain()` from `bridgeWin.c` since the window owns its swapchain, docs/SOKOL.md), clones the backbuffer desc as `D3D11_USAGE_STAGING | D3D11_CPU_ACCESS_READ`, `CopyResource`, `Map`. sokol has no readback API and async `read-buffer`/`read-image` is only announced (docs/SOKOL.md:34), so this stays hand-written per backend for now.

**PNG, not PPM.** A committed 800×600 `P6` is 1.44 MB and `out/tmp/capture` holds twelve of them. The scenes below are 256²–512×256; PNG at that size is 3–15 KB for flat UI, so the whole suite fits in well under a megabyte. `deps/stb/stb_image_write.h` is already fetched by `setup.sh`, so the writer is one include and the gate stays on one toolchain. `cmp.py`'s hand-rolled PNG writer becomes a dev tool for diff masks, not a gate dependency.

**The scenes.** Small, static, frame-indexed — never time-indexed. Grouped so a change
regenerates only its group. The **from** column is the phase whose renderer can produce the
scene: rows marked later than the phase you are in are entries in `tests/PENDING.md`
(`golden-missing:<scene>`), and the phase that lands the feature adds the row to
`tests/golden/table.ms` and deletes the entry in the same commit.

| Group | from | Scenes |
|---|---|---|
| `harness/` | P0 | solid (hand-computed) · mustFail (deliberately wrong golden) |
| `prim/` | P0 | roundedRect · strokeRect · ellipsePieRing · polygonBezier · gradientLinear · gradientRadial |
| `prim/` | P2 | per-corner radii · per-side borders · dashed border · drop shadow · inset shadow · shadow+fill+border in one instance · gradient Oklab · multi-stop · dither band · slash and checkerboard |
| `prim/` | P6 | aaNonUniformBox (four plain Rects at 2:1, 3:1, 1:3 and 4:1 rotated 20 degrees at DPI 1, judged by `captureCheck.ms` against the supersampled oracle; captured, `78795b3`) |
| `prim/` | P6 | subpixelFill (Graphics strips 0.25 / 0.5 / 0.75 / 1.0 thick across and down, discs of radius 0.25 to 1.0, at DPI 1; `captureCheck.ms` sums each strip's coverage against its thickness; captured, `3588855d`) |
| `prim/` | 8b | perspectiveCard (a striped card through `setTransform3d` perspective(300px) rotateY(35deg), whose stripes narrow toward the far edge only under perspective-correct uv, and a glowing card at alpha 0.8 tilted in x and y, whose glow and sharp copy composite through one homography; `tests/integration/perspectiveNode.ms` judges a two-colour card pixel by pixel against the plane solved from the CSS matrices, 0 of 61796 off on Metal and D3D12) |
| `prim/` | 8c | pictureGradient (a picture's n-stop gradients: a turned linear with a hard stop, a focal radial, a gradient stroke and a radial fading to transparent) |
| `prim/` | P8 | boxFills (box fills: linear sRGB, Oklab with stops and dither, slash under a dashed border, checker, gradient with a drop shadow, gradient with an inset shadow, a turned translucent gradient; captured, `3588855d`) |
| `prim/` | P8 | shadowStack (shadow lists: three-layer elevation with negative spreads, a blur-0 spread ring, a drop plus an inset highlight, an inset with spread and offset, an inset under a 3 px border, a gradient card with the elevation stack; captured, `3588855d`) |
| `prim/` | D1 | effectOnUi (a box style, a wavy underline, a selection band, a label's runs, selection and caret, and an image style, each drawn plain and under a grayscale matrix on a grey ground; `tests/golden/invariants.ms` holds every pixel of the grey copy to its twin's luma within 2 levels, the rounding of two stacked blends) |
| `xform/` | P0 | rotate (0 / 7° / 37° / 45°) · scale (0.5 / 1 / 2) · pivot · nonUniform |
| `xform/` | P2 | pivot from `Tile.dx/dy` |
| `snap/` | P0 | hairline at DPI 1.0 / 1.25 / 1.5 · fractionalSplit of 7 px · fractionalOrigin |
| `snap/` | P2 | zero border stays zero |
| `clip/` | P0 | nestedMasks · rotatedMask · scrolledList |
| `clip/` | P5 | maskScroll (a list scrolled through `scrollTo` and `scrollBy`, clamped by `scrollBounds`, with a Mask nested in the scrolled rows) · cameraPan (a camera at a fractional position over Masks left of zero, one nested outside its parent, a scrolled list and a glow cut by the viewport, at DPI 1.25; byte-identical to the same scene placed where the camera shows it) |
| `text/` | P0 | a code line at 13 px, DPI 1.0 / 1.25 / 1.5 · wrapped · multilineAlign |
| `text/` | P3 | mixed Latin + CJK fallback · fontStyles (synthetic bold and italic, size harmonisation) |
| `text/` | P4 | filteredDpi125 (one line plain and inside a filter target, compared by `tests/golden/invariants.ms`) · decorations (underline, strikethrough, wavy) · underlineStyles (double, dotted and dashed underlines and an overline; no D3D11 golden yet, `tests/PENDING.md`) · caretSelection (a ragged selection whose row joins `tests/golden/invariants.ms` holds to one composite with no gap) |
| `text/` | P6 | a ligature line · a colour-emoji line · spriteGlyphs, at DPI 1.25 and again at 1.0 and 1.5 as spriteGlyphsDpi100 and spriteGlyphsDpi150 (the cell grid a terminal host sets: `forceWidth` the cell width over the scale, a line spacing that makes the row pitch the cell height; three box-drawing tables in heavy, rounded and double lines, dashes, the shade, eighth and quadrant blocks, sextants and octants, braille, diagonals and corner triangles, a powerline prompt on colour-run backgrounds and a row of runs that tint sprites) |
| `image/` | P0 | nearestLinear · subFlip · colorPipeline (colorMatrix, colorAdd, colorKey, Add blend) · scaleGrid |
| `image/` | P1 | tileWrap (clamp beside repeat, u1 = 3) · sceneSmooth (`Smooth.Inherit` against a scene default of nearest, beside an explicit `Smooth.On`) |
| `image/` | P2 | `ObjectFit` variants · `corner_radii` on an image · the `grayscale` image mode |
| `image/` | P6 | animatedFrames (one decoded four-frame GIF, 16x12 at 2x: four nodes pinned to frames 0 to 3 with `setFrame`, one ticked by its own delays 0.1 s then 0.3 s to frame 2, one paused after the first tick on frame 1, one under an image style with rounded corners, one under `Smooth.Off`; no clock runs during the capture) |
| `image/` | P5 | tileGroup (tiles from two textures, tinted, a turned, a stretched and a flipped tile, and a red tile outside the range covering the rest if the range fails) |
| `image/` | D1 | premultipliedEffect (one 64² alpha ramp uploaded straight and premultiplied, through grayscale plus `colorAdd`, and a banded copy through a key) · premultipliedStyle (the same ramp through a grayscale image style). `tests/golden/invariants.ms` holds each premultiplied copy within ±1 of its straight twin |
| `prim/` | 9d | outlines (large boxes with an edge and no fill over a checkered one: uneven sides and corners, dashes, one cut by a Mask, one past the canvas) |
| `text/` | 9d | runSizes (runs of 11, 16 and 30 px on one baseline with an underline; a line around two boxes, each with a child drawn in the room it left; a wrapped label under two highlights that cross) |
| `image/` | 9a | scaleGridRepeat (edges that repeat beside a middle that stretches, and a middle that repeats too, both cut at the end) |
| `icon/` | P6 | tinted, at DPI 1.0 and again at 1.5 as tintedDpi150 (one stroked SVG icon at 16 / 24 / 32 logical, five tints including a translucent one over a Rect, one turned 30 degrees, one cut by a Mask and two under a group at alpha 0.5; built with `voidSvg`, which `scripts/golden.sh` now passes by default) — **golden capture owed**, the rows have no PNG yet |
| `ui/` | P6 | profilerOverlayFull (the whole overlay at DPI 1.0 over six colour bands: figures and the chart, from a fixed synthetic record set) · profilerOverlayMinimal (the two-line overlay at DPI 1.5); both built with `voidProfiler`, which `scripts/golden.sh` and `scripts/golden-web.sh` now pass by default (the web runner aborts these two scenes without it), and both draw the same two-draw frame (the bands, then the overlay) — **golden capture owed**, the rows have no PNG yet |
| `order/` | P5 | noOverlapLanes (one list drawn in lanes beside the same list in painter's order, 128 px apart; `tests/golden/invariants.ms` holds the two byte-identical) · openingFill (two opaque boxes over the whole frame, one in a mask as large, then a sprite and a translucent box: the pass is cleared to the second box's colour and draws neither) |
| `views/` | 9b | minimapHud (one tree drawn at zoom 1 and at 0.4 clipped to a corner, with a HUD view over both) |
| `shader/` | 9a | drawable · filter · filterOffsets (a Shader filter averaging its input at offsets) · texture (a sprite, a box and a Graphics mesh drawn plain and multiplying by an app texture) · filterReach (a blurred halo thrown past the blur's padding under the unfiltered picture, cut at the padding on the left and given `withReach` on the right) |
| `mixed/` | D1 | void3dTarget (void3d's forward renderer draws two boxes into its own target once; void2d draws that target as a sprite. The WebGL2 capture is judged against the D3D11 golden, so a target read upside down on GL fails it), void3dTranslucentTarget (the same target cleared translucent over a 2D stripe and declared premultiplied; the sprite program's premultiplied input decides its pixels, and without the declaration the row fails on D3D11) |
| `filter/` | P1 | blur · glow · dropShadow · groupOpacity — **built but not capturable at P0**, see below |
| `filter/` | D1 | manyTargets (eighteen group-opacity filters in one frame, past the pool's old cap of 16; `tests/golden/invariants.ms` holds every group byte-identical to the first, and the first to one composite) |
| `regress/` | P0 | nodeCap · dpiTruncation · samplerRepeat · vertexCap |
| `regress/` | P1 | atlasFull · filterNestedPass — **not capturable at P0**, see below |
| `demo/` | P0 | `src/examples/renderer2d.ms` at 800×600, animation steps 1 / 30 / 90 / 200 |

Thirty-seven rows are live. The demo is the one big integration capture, because it is what
the last three sessions compared.

**Two groups P0 could not capture, and why.** Both are findings, not omissions:

- **Every `filter/` row, and `regress/filterNestedPass`.** `drawFiltered`
  (`render.ms:216-283`) opens a render-target pass while the swapchain pass is open. A
  debug build trips sokol's `Assertion failed: !_sg.cur_pass.valid` (`sokol_gfx.h:27214`)
  and the process dies; a release build presents a frame that is nothing but the clear
  colour — the siblings drawn *before* and *after* the filtered node disappear with it.
  The path has never had a caller: no example and no test sets `Node2D.filter`
  (`src/test/nodeCheck.ms` only builds the `Filter` structs). The builders are written and
  sit in `tests/golden/scenes.ms`; P1 adds the rows.
- **`regress/atlasFull`.** Once the 512×512 fontstash atlas fills, *which* glyphs survive
  varies between runs of the same binary: three distinct outputs in ten runs, worst pair
  28 740 of 80 000 pixels (35.9%) at max delta 207. A golden with a 36% budget asserts
  nothing, so the row is a `tests/PENDING.md` entry with those numbers until P1 handles
  `FONS_ATLAS_FULL`. "Atlas-full drops glyphs silently" understates it: it drops a
  *different* set of glyphs each run.

**How a capture is taken.** `tests/golden/runner.ms`, one scene per process, driven by
`scripts/golden.sh`:

- **One scene per process**, so each capture starts from the same GPU-resource and atlas
  state; a scene can neither inherit pooled targets nor hide a leak behind another scene.
- **`sample_count` 1**. 4× MSAA is on only for the sokol_app entry (`bridgeWin.c` `voidRun`) and off
  on iOS, Android and the embed bridges, so a golden taken with it could never be the one
  golden set every backend is compared against. It is also not reproducible: at
  `sample_count` 4 the demo's D3D11 resolve differs by one or two pixels between runs of
  the same binary, and at 1 it is byte-identical. That is what the "frame 90 moves" note in
  earlier sessions was — an MSAA resolve artifact, not a renderer property.
- **`high_dpi` off**, so the framebuffer is exactly the size the table asks for and
  `voidDpiScale()` is 1.0 whatever the host display reports. A scene's DPI comes from the
  table, through `Scene.presentAt`.
- **A `--release` build.** sokol's validation layer, which a debug build links, aborts the
  process on two of the defects this suite exists to record (`tests/PENDING.md`
  `debug-abort:*`). A golden records what the renderer draws; the validation layer is a
  separate check.
- **Three draws**: one to warm up — the first draw of a Label rasterizes its glyphs — then
  two into separate capture slots, which must be identical before either is written out.
- **Counters before pixels.** The table-order vectors beside `sceneRows` pin draw calls and
  live pooled render targets for every row. A mismatch fails before the PNG is written, so
  identical pixels cannot hide multiplied draws or a target leak.
- **RGB, not RGBA.** The swapchain is opaque, so its alpha carries no information about what
  was drawn; storing it would cost about a quarter of the suite and would add a
  cross-backend difference that means nothing. Alpha inside the frame is still tested — it
  is what blending turned into colour.

**Size, measured in bytes rather than `du` blocks.** The 69 D3D11 goldens total
**1 394 175 B** at P3's review: **748 008 B** for the 65 harness/UI scenes and **646 167 B** for the four
800×600 demo frames. The suite passed the original sub-megabyte estimate at P2 because 30
scenes were added; the integration captures still account for nearly half. The lever, if this
becomes material, remains the demo frames.

**Tolerance: byte-identical is the default.** All **74** live rows are byte-identical to
their goldens, between two draws in one process and between full suite runs in separate
processes. `tests/PENDING.md` carries **zero** image budgets. A tolerance is not a property
of this machine; it is a property of a scene, and a scene that needs one is a finding.

The rule:

- The comparator always reports `N px differ, max delta M, bbox` — `cmp.py`'s line, kept.
- The gate fails on any `N > 0` unless the scene has a `PENDING` entry carrying a budget (`maxPixels`, `maxDelta`) and a reason.
- A pending scene that comes back byte-identical **fails**, and the entry must be deleted — rexa's graduation rule (`vim_spec.rs:877-886`), applied to images.
- A scene in the table with no golden is an error, not a skip (rexa's `missing` assert, `vim_spec.rs:892-895`).

**Regeneration.** `sh scripts/golden.sh --update [scene…]`, never automatic. It refuses to
update if the capture step failed, and it never regenerates `harness/mustFail`, whose golden
is deliberately wrong. A normal run writes into `out/golden/` and never touches
`tests/golden/`, so a gate can never quietly rewrite what it is checking against. A golden changes only inside a commit that says why, and the PNG diff is the review artifact. A golden records what the renderer *does*, not what it should do: P0 generates them from today's renderer, defects and all, and each later phase regenerates the group it is supposed to move — which is how the phase proves it moved nothing else.

**Determinism preconditions.** Fixed DPI per scene, from the table; animation step index,
never wall clock; `sample_count` 1 and `high_dpi` off; the font bytes committed
(`assets/font.ttf`, sha256 `40d692fc…`); a fixed clear colour with alpha written; and the
output path built from the scene name rather than from an environment variable that could
default into a golden path, as the old scratch `capture.c:32-34` did.

## T3 — oracles

Where ground truth can come from outside void, it should, because a hand-written expectation is only ever as good as the session that wrote it.

| Domain | Oracle | Committed form | Verdict |
|---|---|---|---|
| Shaping: glyph ids, clusters, advances, offsets, OpenType features | **HarfBuzz** (`hb-shape --output-format=json`) over (font, size, text, features) rows | `tests/oracle/shape.json` | **Subset wired at P3 step 7**: 10 rows over Inter and the Noto Sans SC subset, uharfbuzz 0.56.2 / HarfBuzz 14.5.0 with every GSUB feature off and `kern` on, glyph ids and pen x at size = unitsPerEm: **268 / 268 agree**. **Full version wired at P6** (`tests/oracle/shape.rows` rows as data, `tests/oracle/shapeFull.json` written by `python tests/oracle/fonts.py regen`, `src/test/shapeOracleCheck.ms` over the `kb_text_shape` bridge, in the all-modules T0 stage): 109 rows (empty text, a codepoint above U+FFFF, an explicit `ltr` on Arabic, a missing glyph, a ZWJ and a ZWNJ with no glyph, and Latin mixed with Arabic among them; no Hebrew face and no colour-bitmap face are loaded through `loadFace`, so those are not rows) over the shape fixture, Inter, the Noto Sans SC subset, a Cascadia Code ligature subset and Noto Sans Devanagari, Thai (kept variable), Khmer and Arabic (right to left) subsets, Korean, Burmese, Sinhala, Bengali, Telugu, Lao, Tibetan, Khmer and Urdu faces for the words `kb_text_shape` 2.28e shaped wrongly (tests/fonts/README.md), default features plus per-row overrides, compared as glyph count, glyph id, cluster, x and y advance, x and y offset and run direction. **73 / 109 agree on every field, 107 / 109 on glyphs, advances and offsets**; the other 36 are `shape:` and `shape-cluster:` rows in `tests/PENDING.md` (one composition HarfBuzz does and kb does not, 33 rows where kb reports a glyph's own codepoint index and HarfBuzz its base's, and two rows where the two engines treat direction or a joiner differently); a cluster divergence is compared on its own, so a row listed only under `shape:` cannot hide one. A listed row that agrees fails the run, and a planted wrong id, cluster or offset is caught row by row |
| Font metrics: `unitsPerEm`, ascent/descent/lineGap, underline and strikethrough position and thickness, broken-table fallbacks (GHOSTTY.md:62) | **fontTools**, reading `head`/`hhea`/`OS_2`/`post` directly | `tests/oracle/metrics.json` | **Wired at P3 step 7**: fontTools 4.65.0 reads the raw tables and the generator re-implements Ghostty's decoration and height fallbacks on its own, over Inter, the Noto subset and the two broken-table fixtures — 14 values per font, **56 / 56 agree**. It covers a GPUI weakness (GPUI ignores the font's underline metric, GPUI.md:54) |
| Grapheme clusters, line-break opportunities | **The Unicode UCD conformance files** `GraphemeBreakTest.txt`, `LineBreakTest.txt`, `WordBreakTest.txt` | the data rows, vendored as `tests/oracle/ucd/*-18.0.0.txt` | **Wired at P4**: `python tests/oracle/ucd.py regen` vendors the UCD 18.0.0 rows and generates `src/void2d/graphemeTable.ms` from `GraphemeBreakProperty.txt`, `emoji-data.txt` and `DerivedCoreProperties.txt`. `src/test/ucdOracleCheck.ms` agrees on **853 / 853** grapheme rows and **19 346 / 19 346** line-break rows |
| Bidirectional text: paragraph level, embedding levels, per-line visual order | **The Unicode UCD conformance files** `BidiTest.txt` (770 241 cases over class sequences) and `BidiCharacterTest.txt` (91 707 rows over codepoints, with paired brackets) | fetched, not vendored: `setup.sh` writes them to `deps/ucd/` at the sha256 in `tests/oracle/ucd/bidiConformance.sha256`; the class, bracket and mirror tables come from `python tests/oracle/ucd.py regen` into `src/void2d/bidiTable.ms` | **Wired at P7** (`src/test/bidiOracleCheck.ms`, in both T0 stages, BiDi needing no flag): **770 241 / 770 241** cases and **91 707 / 91 707** rows agree on levels, paragraph level and order. A missing file, or a file whose sha256 differs from its pin, fails by name ("run setup.sh"): it is never a skip. Planted controls, each red on the oracle and green again once restored: N0's content rule off, X5c's FSI direction inverted, max_depth 124 for 125, the BD16 stack 62 for 63, W4's ES rule off |
| Analytic coverage of the SDF primitives | **A CPU reference**: exact rounded-rect geometry supersampled 16×16 per device pixel, and a numerical Gaussian integral for the `erf` shadow | `tests/oracle/coverage.ms`, `tests/oracle/captureCheck.ms` | **Wired at P2 in T0 and against captures.** The T0 controls reject `smoothstep` by 0.09375 and a blur one fifth wrong; the accepted arithmetic measures 0 on a straight edge and 0.0078 on the tested shadow. The capture check independently judges the committed or freshly captured shader output: rotated AA measures 0.0502 against 0.06, and the shadow 0.0251 against 0.035. Since P6 `prim/aaNonUniformBox` holds the one-width AA of a non-uniformly scaled Rect to `0.5 * (1 - sqrt(min/max))` per box, from 0.0 above to 0.05 below the prediction (the capture is owed; T0 reads the same boxes at 0.1405 to 0.2271). Since P6 `prim/aaGraphics` judges the `Graphics` vertex fringe on the same geometry: edges 0.0467 against 0.06, miter corners 0.2459 against their own 0.26; antialias off reads 0.5 on both. |
| h2d semantics: `getBounds`, `localToGlobal`/`globalToLocal`, mask intersection, scale modes, text metrics | **Heaps compiled to JS**, which SCENE-SCALE.md:204 records as already runnable here | `tests/oracle/h2d.json`, from `tests/oracle/h2d/Oracle.hx` by `sh tests/oracle/h2d.sh` | **Wired at P5 step 13**, the mechanical check that every h2d meaning void2d keeps (VOID2D.md "The rule") is still h2d's. The Haxe program builds fifteen trees of `h2d.Object`, `Bitmap` and `Mask` (transforms, tile offsets, a mirror, nesting, hidden children, scrolled, nested, rotated and clamped Masks) and reads `getBounds`, `localToGlobal` and `globalToLocal` from Heaps itself; the scale modes come from h2d's own `checkResize` on an engine and a scene made with `Type.createEmptyInstance`, over four window sizes. `src/test/h2dOracleCheck.ms` builds the same trees in void2d in T0: **15 / 15 cases and 4 / 4 scale modes agree**; `Zoom` and `AutoZoom` are void2d's own (HEAPS.md "Do not copy from h2d") and not compared. Text metrics are not compared: h2d's font pipeline is one of the things void2d does not copy (HEAPS.md "Do not copy from h2d") |
| SVG icons rasterized to an 8-bit alpha mask: coverage of strokes, fills, evenodd, transforms, round and square dots | **resvg** (0.48.1 through `resvg-py` 0.5.0, the engine GPUI uses) over `tests/oracle/svg.rows` rows (id, file under `tests/oracle/svg/`, side in pixels) | `tests/oracle/svg.json`, written by `python tests/oracle/svg.py regen` | **Wired at P6** (`src/test/svgOracleCheck.ms` over the `svgMask` module, in the all-modules T0 stage): 38 rows over 29 hand-written icons at 24 px and nine of them again at 48 px, compared as the mean and the worst absolute alpha error (bounds 3.5 and 70 of 255, set from the first measurement and not loosened since). **31 / 38 agree**; the other 7 are `svg:` rows in `tests/PENDING.md`: four the module refuses by name (`<use>`, `clip-path`, `<mask>`, `<pattern>`), one group opacity nanosvg applies per shape, one many-arc gear that draws 2.9% less ink, one dash edge on another pixel. A listed row that agrees fails the run, and a planted wrong pixel or a snapshot shifted by 64 is caught row by row. The icons are written for the oracle, not copied from an icon set; a run over Lucide 1.52.0, Heroicons 2.2.0 and Tabler 3.49.0 is recorded in VOID2D.md and is not committed |

| SVG icons rasterized to an 8-bit alpha mask: coverage of strokes, fills, evenodd, transforms, round and square dots | **resvg** (0.48.1 through `resvg-py` 0.5.0, the engine GPUI uses) over `tests/oracle/svg.cases` rows (id, file under `tests/oracle/svg/`, side in pixels) | `tests/oracle/svg.json`, written by `python tests/oracle/svg.py regen` | **Wired at P6** (`src/test/svgOracleCheck.ms` over the `svgMask` module, in the all-modules T0 stage): 38 rows over 29 hand-written icons at 24 px and nine of them again at 48 px, compared as the mean and the worst absolute alpha error (bounds 3.5 and 70 of 255, set from the first measurement and not loosened since). **31 / 38 agree**; the other 7 are `svg:` rows in `tests/PENDING.md`: four the module refuses by name (`<use>`, `clip-path`, `<mask>`, `<pattern>`), one group opacity nanosvg applies per shape, one many-arc gear that draws 2.9% less ink, one dash edge on another pixel. A listed row that agrees fails the run, and a planted wrong pixel or a snapshot shifted by 64 is caught row by row. The icons are written for the oracle, not copied from an icon set; a run over Lucide 1.52.0, Heroicons 2.2.0 and Tabler 3.49.0 is recorded in VOID2D.md and is not committed |
| Procedural sprite glyphs: blocks, box-drawing lines, braille | **Ghostty's own sprite font**, 36 reference PNGs (one 16x16 grid of padded cells per 256 codepoints at four cell sizes) | `tests/oracle/ghostty/sprite/*.png`, copied from Ghostty `a3010543` with its MIT licence and a README | **Wired at P6** (`src/test/spriteOracleCheck.ms`, in the T0 stage): the exact subset, U+2500-256C, U+2574-259F, U+2800-28FF, U+1CD00-1CDE5 (octants), U+1FB00-1FB3B (sextants) and U+1FB70-1FB97 without 1FB93, is compared byte for byte over the padded cell at 18x36+4, 12x24+3, 11x21+2 and 9x17+1: **2952 / 2952 cells equal**. The 33 anti-aliased sprites (arcs, diagonals, corner triangles, powerline) are compared under the per-family budget of a `sprite-aa:` row in `tests/PENDING.md` (pixels past one 1/16 step of the reference's supersampling, and the worst delta, set from the first measurement: at most 4, 2, 0 and 36 pixels, worst delta 26, 17, 16 and 33 of 255). A cell of another glyph, another line weight or another shape is caught, a box line meets a powerline cap with no gap and no double edge, and the test ties both lists to the sprite table so a codepoint added without a class fails |
| Oklab / sRGB interpolation, the gamma/contrast table | the published matrices; GPUI's 13-row `gamma_ratios` (`gpui/src/platform.rs:1344-1378`) is itself the source constant | — | **T0, not an oracle.** Our table equals theirs, or it does not |
| Text coverage in the SDF regime | **A CPU reference**: the glyph outline rasterized at 4x the exact device size and averaged 4x4 per device pixel, through the label's own rotation and zoom, then the gamma and contrast of `textGamma.ms` | `tests/oracle/textSdfCheck.ms`, scenes from `sdfLabelCases` in `tests/golden/table.ms` | **Written at P6, not yet run on a capture.** It judges `text/sdfRotated`, `sdfZoom4` and `sdfScaleDown` by mean absolute error, 99th percentile and total ink, with the T0 figures (`src/test/sdfOracleCheck.ms`) as provisional bounds; run on an all-background capture it fails every label. T5 owes the look at 0.5x to 0.95x |
| Colour glyph tiles (CBDT/CBLC, sbix, COLR v0 over CPAL palette 0) | **fontTools** for the table fields (strike, bearings, advance, layers, palette) and **Pillow** for the PNG pixels, then the integer premultiply `(c * a + 127) / 255` | `tests/oracle/colour.json`, written by `python tests/oracle/colour.py`, read by `src/test/colourFaceCheck.ms` (module on) | **Wired at P6** over the Noto Color Emoji subset, the synthetic CBDT, sbix and COLR faces and `cbdtFormats.ttf`; the premultiplied tiles, area-averaged when they shrink and Mitchell-filtered when they grow, and the layer composite are compared with the oracle's pixels at every listed size, and each fixture is truncated and stamped with 0xFFFFFFFF at every 4th byte (every 16th for the Noto subset) by `digestMutants` in `src/test/colourFaceDigest.ms`, pinned by `src/test/colourFacePortCheck.ms` against digests recorded from the C sweep, which must name an error and never crash. sbix has no real face: Apple Color Emoji is proprietary (`tests/PENDING.md font-sbix-apple`) |
| Text outline coverage (`-d:voidTextOutline`) | **Pillow 12.3.0 over FreeType 2.14.3**: `ImageDraw.text` with `stroke_width` and the same ink as the fill (the union is the round-join dilation), drawn at 8x and averaged 8x8, over Inter, a Noto Sans SC subset and a CFF face, 13 and 26 px, quarter-pixel shifts, widths 0.5 to 3.5 px, plus a width-0 floor | `tests/oracle/outline.py regen` writes `tests/oracle/outline.json` (90 cases, 60 KB); `src/test/outlineOracleCheck.ms` reads it | Bounds written as numbers: mean error 0.05, p99 0.5 (0.8 for the 13 px 3.5 px counters FreeType's stroker leaves open), ink 0.95 to 1.04, against a harness floor of 0.08 and 0.4 measured on the plain fill at width 0; a plain fill held against the outline fails all 36 wide cases (the control). `glyphOutlineCheck.ms` adds the exact rectangle distance of an `I` stem. **Judged on captures since 2026-10-22** (gate T3): `tests/oracle/textOutlineCheck.ms` paints the 11 labels of `outlineSdfLabelCases` in `tests/golden/table.ms` from Pillow masks requested by the check itself (`VOID_OUTLINE_REQUESTS=1`, then `python tests/oracle/outline.py capture requests.txt tests/oracle/outlineCapture.json`; a stale mask set fails by name) and holds `text/outlineSdf*` to mean error 0.075, p99 0.40, ink 0.94 to 1.07. On the committed D3D11 goldens the worst label is `fn main()` at zoom 4, p99 0.196 (zoom 2: 0.129). The check must call `setSdfRegime(true)`, as `draw.ms` does for the renderer: without it a uniform zoom reads as pixel-exact, the reference snaps the baseline the SDF path does not, and zoom 4 measured p99 0.459 from a 0.43 px vertical offset that was the check's alone. Blank, fill-only, missing and wrong-size captures fail |
| Text outline in the SDF regime | **The coverage outline above**, rendered at 4x the exact device size and averaged 4x4, against a pre-biased SDF tile sampled and ramped as the shader does | `src/test/sdfOutlineOracleCheck.ms` (5 zooms x 4 turns) | mean error 0.04 and p99 0.30 at zoom 0.5, 0.016 and 0.14 from zoom 1, ink 0.96 to 1.02; the field without its bias fails (mean error 0.62). A judge on the captured `text/outlineSdf*` rows is owed (`outline:capture-oracle`) |
| Glyph rasterization | FreeType, unhinted, same size and offset | — | **Not ground truth.** void2d deliberately does not match FreeType: stb_truetype in the pixel-exact regime with its own four x-variants. Usable as a shape smoke check with a loose coverage bound — is the outline right? — and never as a gate on pixels. Say so rather than implying otherwise |
| GPUI / Zed parity | a Zed screenshot | — | **Manual, and not a gate.** See T5 |

**Regeneration and CI.** Same shape as rexa: the snapshot is committed and the gate never needs the tool (`AGENTS.md:135-136`). The font oracles regenerate with `python tests/oracle/fonts.py regen` (fontTools and uharfbuzz from pip) rather than inside the test, because the tool is Python and the test is MetaScript; `src/test/fontOracleCheck.ms` compares and prints the pass count the gate reads. A case row is data with no expected output. Divergences go to PENDING with a reason, and the pass rate against each oracle is printed.

The interesting number was the UAX #14 one, and it decided the rule. The U+0020 rule P3 shipped agreed on 12 566 of 19 346 `LineBreakTest.txt` rows; GPUI's rule, after a space or before any non-word char (GPUI.md:49), on fewer, 11 398, because it wraps ideographs but breaks inside every alphabet its word list does not name. On those numbers the human chose UAX #14 (2026-09-26), which now agrees on every row. That is the use of a pass rate: the number is the argument for or against a rule, instead of nobody knowing.

**Why the BiDi rows are fetched while the UAX #14 rows stay vendored.** `BidiTest.txt` and `BidiCharacterTest.txt` are 14.8 MB with their comments (7 959 988 B and 6 880 771 B), against 0.57 MB for `LineBreakTest-18.0.0.txt` and its neighbours under `tests/oracle/ucd`. They change only with a Unicode version, so carrying them in every clone and every worktree buys nothing a pin does not: `setup.sh` fetches them into the gitignored `deps/ucd/` and checks the sha256 recorded in `tests/oracle/ucd/bidiConformance.sha256`, and `bidiOracleCheck.ms` checks the same pin again before it trusts a row. What a pin cannot do is run offline: a machine that never ran `setup.sh` fails the BiDi oracle by name, and the gate counts that as red, not as a skip.

## T4 — budget

`src/examples/bench2d.ms` is committed (`168cea9`); what is missing is the two seven-line entries that make it runnable, `out/tmp/bench/bench{Ui,Sprites}.ms`. Commit them as `tests/bench/bench{Ui,Sprites}.ms` and the whole perf story becomes reproducible.

**Rows, not prose.** `bench2d.ms:63` prints ``present ${presentMs / 120} ms, ${drawCallCount()} draws``. Emit one machine-readable row per metric instead — `ui.present.ms`, `ui.draws`, `ui.labelsDrawn`, `ui.instances`, `ui.uploadBytes`, `ui.buffersAlive`, `sprites.*` — and commit `tests/bench/baseline.json`.

**What gates and what only reports.**

- **Gates, hard, against the committed baseline:** draw calls, instances, uploaded bytes, GPU buffers/images/pipelines alive, glyph rasterizations per frame, atlas pages and bytes, and wasm size per backend and per compile-time module. All of these are deterministic for a given build.
- **Reports, with a warn threshold, and never fails a commit:** milliseconds. SCENE-SCALE.md:197 records its own numbers being taken with the machine at load average 14–17; a wall-clock gate on a shared developer box produces flakes and then gets disabled, which is worse than a number nobody gates.

**How a millisecond comparison is taken.** Only by `sh scripts/bench-ab.sh <tree A> <tree B> [pairs]`: the release bench binaries of two trees, interleaved pair by pair, each run bracketed by a CPU-load sample before and after it. A pair with any sample above 25 % (`AB_LOAD_LIMIT`) is NOISY and left out, and a run that printed no number is BROKEN and left out; the verdict gives the median and range of the clean pairs and refuses to give one below five (`AB_MIN_CLEAN`). The gate's single run is a REPORT line and nothing more. Interleaving protects the difference between the arms, not their absolute: the same binaries read about 1.5 ms higher at 23-38 % load than at 13-25 %, so an absolute number is quoted with its window. Why both samples: on 2026-09-25 the same binaries read 12.8 to 13.4 ms on a quiet box and 14.5 to 24 ms beside other sessions' compiles, and a sample taken only before a run had read 26 % for a run that came out at 24.3 ms. That is what minted P3's 2.2× (VOID2D.md P3 "Measured"). `AB_RAW=<file>` also keeps every bench row of every run and prints the all-row table (median of the clean pairs, a `.ms` row RED above `AB_TOL` 3 % slower, a differing counter DIFF), `AB_DIR_A`/`AB_DIR_B` name another exe directory per side and `AB_RUN` a command prefix; `scripts/abBench.sh` uses them for main against `wt/gpu-ms` per backend (docs/GPU-MS.md "A/B against main").

Most of the gating half is assertable with no GPU at all, in T1. That is the point of putting the display list first.

**The frame profiler's rows (P6).** A bench entry built with `-d:voidProfiler` also prints `<scene>.profileFrames` and, in milliseconds, `profileDrawP50.ms`, `profileDrawP99.ms`, `profileDrawMax.ms`, `profileDirtyP50.ms` and `profileDirtyMax.ms` (CPU draw time from the first bracket to commit, and first invalidation to present end). `tests/bench/check.ms` reports them and gates none. The gate builds the five entries a second time as `out/bench<Scene>Profiler.exe` with the overlay left hidden and runs `BENCH_SUFFIX=Profiler out/benchCheck.exe` against the same baseline: a module that is compiled in changes no counter. The overhead in milliseconds is `AB_SUFFIX_B=Profiler sh scripts/bench-ab.sh . . 6 Ui`, the plain and the flagged binary of one tree as the two arms.

**The particle bench.** `tests/bench/benchParticles.ms` (the SoA simulation of `src/particles/system.ms` and `writeParticles`) runs one workload on the CPU, with no window. The AoS arm it was measured against, the Heaps-port emitter of `src/void3d/particles.ms` with `writeVisualInstances` and its `benchParticlesAos.ms` entry, is retired; its source stays reachable at commit `d76e89bd`. The workload: a looping emitter in steady state at N live particles, 1 s lifetime, sphere shape of radius 1, speed 3 along the emission direction, gravity 4.905, size 1 to 0 over life, and a two-key colour gradient at alpha 0.5, stepped at 1/60 s after 90 warm-up steps. They print `particles.live<N>`, `particles.update<N>.ms`, `particles.sort<N>.ms` and `particles.write<N>.ms` per N in 10k, 100k and 1M, in milliseconds per step, and `particles.present.ms`, the update, the unsorted write and the sort added, at 100k, the row `bench-ab.sh` reads. Sort is the sorted write minus the unsorted write (distance, a stable merge sort of the key). Upload is GPU-side and not measured here. `BENCH_PARTICLES=<N>` runs one count, and then `present.ms` is that count.

```sh
msc build tests/bench/benchParticles.ms --release --danger --cc=clang "--passC=--target=x86_64-w64-mingw32 -Wno-error=incompatible-pointer-types" "--passL=--target=x86_64-w64-mingw32 -pthread" --output=out/benchParticles.exe
sh scripts/bench-ab.sh . . 6 Particles
```

**wasm.** `src/void2d` has no C unit left, so a module's cost is its linked row in
`tests/bench/wasmBudget.txt`. `scripts/experiment-modulesWeb.sh` isolates text cost with its default
`tests/experiments/modulesWeb.ms` entry, avoiding `node.ms` and its Yoga dependency; the demo
entry `src/examples/main2d.ms` includes that retained-scene path. Their linked budgets
and measured conditions are in "Linked wasm text modules" below and `tests/bench/wasmBudget.txt`.
The experiment enforces artifact sizes; the native gate validates those declarations, not a
fresh link.

## T5 — judgement

What stays with a human, stated so nobody builds a harness for it:

- **The Zed comparison.** There is no license-clean way to commit Zed's output, and a pixel comparison would be meaningless anyway — different font, different shaper, different snapping. What it needs is a protocol, not a harness: same font file, same px size, same DPI, same text, same foreground and background, screenshot cropped to the same box, at 1× and 1.5×. The verdict is written into VOID2D.md as a sentence; *our* two captures are committed as goldens and Zed's are not. Judged on three things: stem darkness, whether stems land on the pixel grid, and advance drift over a long line. It is evidence for a decision, not a pass/fail.
- Whether scrolling and caret motion feel smooth on a real device.
- The first run of anything on the Android and iOS devices.

## PENDING

One file, `tests/PENDING.md`, read by the harnesses. An entry is `id · tier · reason · the phase that removes it · date`, and for an image scene also its `maxPixels` / `maxDelta` budget.

The rule is rexa's, unchanged: **a listed case that starts passing fails the run.** That is what keeps the list from going stale, and it is why the list can be seeded aggressively. Three sources seed it:

1. Every line of [VOID2D.md](VOID2D.md) "Known defects" — so each defect is a listed failing case before it is a fixed defect, and the phase that fixes it deletes its entry in the same commit.
2. HEAPS.md's divergence lists, against the h2d oracle.
3. Every backend with no readback yet, and every scene that a backend cannot match (guardrail 9, below).

Pass rate is printed per tier and per backend and is the correctness metric. The build-breaking condition is absolute, as in rexa: zero unlisted failures, zero graduated entries, zero missing snapshots.

## The record checks itself

Both of P3's send-backs were the written record drifting from the code: counts left stale in files nobody named, an owner with no Lands line, a fix that over-claimed. Two mechanisms, in this order. A number lives in one place and every other doc points at it; this doc's tier table points at `tests/bench/check.ms` and `tests/golden/table.ms` rather than copying their counts. What has to be repeated is checked by `msc build records` (`tests/record/check.ms`, parsers tested in T0 from `tests/harness/record.ms`):

- every line of a PENDING table, one whose header starts `| id | tier |`, is a row with a one-word id, a tier from T0 to T5, an owner and a date, or the stage fails naming the line and the cell it could not read. Until P4 such a line was skipped in silence (REVIEWS.md "P3.5 re-review" #3);
- every PENDING row's owner is a roadmap phase (read from VOID2D.md's headings) or `compiler`, `human` or `declared`, the last for an oracle divergence the module refuses or accepts by design and so never closes (an SVG feature outside nanosvg's allowlist, nanosvg's tessellation); a `declared` row names the upstream limit it records and is never a parking place for something we intend to fix; every row a phase owns is on that phase's **Closes** line, and every id on a **Closes** line is a row that phase owns. A **Closes** line lists ids, not work: an id with no Lands bullet behind it still passes, so a reviewer reads the bullets;
- the D3D12 row of "Guardrail 9" below equals the scene count of `tests/golden/table.ms` and, when `goldens` runs on Windows, that run's `golden d3d12` line;
- a `conformance:webgl2-pixel-centre` row, while one exists, fails the run when one of its scenes starts passing, or when a run has no failure and the row is still there (REVIEWS.md P3 F13). How far a listed scene is off is not bounded; its failures are structural, not budgeted.

Each was proven to fail on a planted drift. Test counts are not pinned: they change every commit, and the gate prints them.

## Distrust the harness before the engine

Concrete mechanisms, because the phrase on its own does nothing:

- **A computed scene, not a captured one.** One golden whose expected pixels are written by hand — clear to a known colour, one solid rect at a known position — so that a comparator that passes everything, a readback that returns zeros, and a channel-order bug all fail loudly. `capture.c:40` swizzles BGRA→RGB by hand today and nothing checks it.
- **A scene that must fail.** One case whose golden is deliberately wrong, asserted to be *reported* as a failure. It proves the comparator can fail at all.
- **Determinism before comparison.** Every golden run renders each scene twice in one process and requires the two captures to be identical before either is compared to its golden. A flaky scene then surfaces as a harness finding, not as a renderer finding — which is exactly what frame 90 is today.
- **The verdict decision is itself an input-driven test.** Whether a scene's log means "captured" is one function, `verdictOk` in `scripts/golden.sh`, and `sh scripts/golden.sh --self-check` runs it against six fixed blocks: a lone `CAPTURED`, an empty block, a lone `FAIL`, a lone `SKIP`, and `CAPTURED` followed by each of the other two. The gate runs it **before** the suite it gates, and without a build or a GPU, so it runs under `--quick` too. It exists because the decision used to be `case "$verdict" in CAPTURED*)` over grep output that can hold several lines - and a shell glob's `*` spans newlines, so a scene that printed `CAPTURED` and then `FAIL` was counted captured, and `--update` would have taken its output as the golden. The self-check was written first and watched fail on exactly those two inputs before the function was changed.
- **A run that captured nothing is a failure, at three levels.** `capture()` used to return success whenever its loop body never executed. Now the scene table is checked for content before the loop (`tableUsable`, also in `--self-check`), and a filter that matched no scene fails by name. Measured before the fix: `sh scripts/golden.sh --capture zzz/nothing` exited 0 having printed nothing at all, which is what a mistyped scene name looks like. Downstream did catch the empty-table case - `--update` died on `cp: cannot stat` with every golden intact and the comparator reported all 44 missing - but a function that reports success for doing nothing is wrong at its own boundary.
- **A scene filter for probes and bisects.** `sh scripts/golden.sh prim/ snap/x` and `sh scripts/golden-web.sh [--wgpu] prim/ snap/x` capture and judge only the rows whose name starts with one of the prefixes; the comparator takes the same list as `VOID_SCENES` and its summary ends `(only prim/ snap/x)`, so a filtered run is never read as the whole set. A prefix that names no row fails. `--self-check` pins the prefix rule in both scripts.
- **The web capture fails fast.** `scripts/webGolden.mjs` ends a scene 1 s after an uncaught exception that left `window.voidDone` unset (the runner is dead; emscripten's exit and the JS runner's `voidCaptureExit` set it before they throw), times a scene out at 10 s (on m1m, 2026-12-08, msc `e55a47351bb0`: median 103 ms, slowest 258 ms of the 125 scenes on each API; the 30 s before matched Playwright's default for a test of any length), and stops the run with one `ABORT` line when three scenes in a row throw the same exception or time out; `golden-web.sh` then prints the end of `out/golden-web-<set>-capture.log`, which holds the last 20 page-log lines of every failed scene, and exits 1 without comparing. Measured: a wasm runner that threw `RuntimeError: null function` let all 125 scenes wait out a 30 s timeout, 66 min per API (2026-12-07); the same exception planted in `voidCaptureBackend` now stops after three scenes, 34 s including the rebuild, while a whole run takes 79 s on WebGL2 and 77 s on WebGPU (m1m, 2026-12-08). The decisions are pure functions that `node scripts/webGolden.mjs --self-check` runs against fixed inputs, called from `golden.sh --self-check`. The scene list comes from the runner page itself (`?list=1` sets `VOID_SCENE_LIST`), not from a native `out/goldenRunner.exe` that a warm work dir could keep from another tree. Each run ends with a `TIMES` line (median, slowest scene, limit), which is where a timeout too tight would show first.
- **Capture shape checks.** Assert the readback's width, height and row pitch, and that the image is not uniformly the clear colour — the "captured before the draw" bug.
- **Input pinning.** Font bytes hashed; DPI fixed per scene; frame index, not wall clock; `CAPTURE_PREFIX` required.
- **Cross-checks between our own tables**, rexa's `the_command_table_agrees_with_the_parser`
  (`crates/rexa-editor/src/vim/parser.rs:667`) in renderer form: the instance layout the
  shader declares agrees with the one the emitter writes; every shader `mode` is reachable
  from an emitter; production T1 scenes reach every `BreakReason` including view, effect and
  pipeline, while a target bracket reaches barrier; every command kind has a batch-break rule.
- **The build trap is closed in the compiler, not in the gate.** `msc` used to answer "Up to date" after a header that a compiled `.c` includes had changed, and its object cache was keyed on the `.c` alone (`~/metascript/.inbox/compiler/2026-09-20-object-cache-ignores-headers.md`), so the gates deleted every binary and `out/{debug,release}/.cache` and switched the machine-wide cache off. msc `32b8ce353` sees a change two includes deep, and a `--passC=-D` or `-d:` change, with the global cache on (probed 2026-10-26), so the gates keep the caches and the binaries: a cold all-off T0 had cost 11.2 min against 1.7 min warm. What still guards a stale binary is the build's own exit status: a check runs a program only after its build succeeded.

## The gate

The gate is steps of `build.ms`, one step a call: `msc build <step>`, and `msc build --list` names
them all. A step is green or it fails with a reason; there is no SKIP. A step that cannot run on this
system fails by name, so a green one always means its checks ran, and `gate` prints which tests only
another system compiles.

| step | what it holds | where it runs |
|---|---|---|
| `gate` | what every land runs: the compiler names its commit, the test index with every module off and on (T0 and T1), the dummy device, the generated shaders are fresh, every backend type-checks, the JavaScript target, the Raiser guest, the tests that need a process of their own, the file loader against a local server and the script contracts | every host |
| `gate2d` | void2d, the door, a backend or the host: `integration`, `demo`, `devices`, `stops2d`, `refusals`, `pictures`, `validators`, `records`, `budgets`, `jsSizes`, `goldens` | each part where its row below says |
| `gate3d` | void3d: `readback`, `captures3d`, `rules3d`, `columns3d`, `entries`, `layers`, `stops3d`, `oracles3d`, `allocation3d` | each part where its row below says |
| `web` | both web backends built, then the goldens and the readback checks on both, liveness, host views and the kept files in headless Chrome, and the files `asset()` ships | a Mac with emsdk and Chrome: the budgets are the Apple GPU's |
| `ios` | the golden scenes, and a host view at 1, 2, 4 and 8 samples, on the attached device | a Mac with a paired, unlocked iPhone or iPad |
| `androidLib` | the campfire linked for arm64, on Vulkan and on GLES | a host with the NDK |
| `androidFrame` | the sample app on the attached device draws something (`tests/device/README.md`) | a host with the device attached |
| `shownWindow` | `framePacing`, `macWindow`, `macWindowEscape` and `macWindowFps` in a visible, focused window | a Mac nobody is using |

**Which hosts a change needs.** A land runs `gate` on any free host, and also on Windows when it
reaches `src/gpu`, `src/webgpu`, `src/host`, `src/shader`, `src/void2d`, `src/void3d`, `src/particles`,
`src/assets`, `tests/isolated` or `deps`. A release runs it on Linux, Windows and a Mac, with `gate2d`,
`gate3d` and `web` where their parts run.

**`msc check` is not a build.** It stops before the transforms, so what they refuse passes it: a function in a field of
`LocalFile` (src/loader/file/native.ms) let an image take part in a cycle, `msc check` was green, and every native
program that draws an image stopped at the closure of src/assets/imageTexture.ms (95b46db2c, msc a38983e36ac8,
2026-12-23). `msc check --full tests/integration/gltfLoad.ms` runs them, in 40 to 110 s on a busy Mac: run it before a
land that changes src/loader or src/assets. The gate's `backends` step checks Android, iOS and both web targets with
`--full`, about 20 s more each on d87 (2026-12-24), because no host of the gate builds them; the desktop systems keep
the plain check, because the gate builds the tests on each.

**A change to a shader, void2d or void3d is looked at on the CPU before it lands.** The CPU renderer
(`-d:voidCpu`, [CPU.md](CPU.md)) draws the same scenes on any Linux host, with no GPU, window or driver, and testing
is what it is mainly for. `gate` draws no picture, and nothing else holds void3d's frames to the committed ones on
Linux. Run the scenes the change reaches; `tools/build/captures.ms` pairs each 3D configuration with its golden:

```
sh scripts/golden.sh --backend cpu prim/ text/runSizes            # 2D, rows by the start of their name
F="-d:voidCpu -d:voidHeadless --release"                          # 3D: one program draws every configuration
msc build tests/capture3d/captures.ms $F --output=out/caps
msc build tests/capture3d/judge3d.ms $F --output=out/judge
mkdir -p out/look; VOID_DUMMY_FRAMES=1000 VOID_CAPTURE3D=look CAPTURE_PREFIX=out/look/frame out/caps
out/judge golden cpu m11look out/look
```

On rtx, 2027-01-01: two 2D scenes 124 s, nearly all of it the build; 3D 49 s to build, then 5 to 9 s a
configuration. The whole sets are `goldens` and `captures3d`, over three minutes each, for `gate2d` and `gate3d`.
A budget lets a small fault through: 108,624 pixels of `campfire` differ from the D3D12 frame and pass. So where a change must
not alter the picture, draw the scene on `main` too and compare the files with `cmp`: this renderer gives the
same bytes each time (two builds, 16 frames of `campfire`, `look`, `particles` and `textured`, 2027-01-01). What it cannot see is a fault of one backend or of a driver, which that system's own run
finds.

A part that opens a window draws with the system's own backend: GL core on Linux, into `xvfb-run`'s
display, which Mesa's software device draws; Metal on a Mac; D3D12 on Windows, from the console session
only, because ssh there has no display. So build with `run-remote.sh --windows` and run the step from
the same folder with `desk.sh run`, once nobody uses that screen. Give `desk.sh` the step through Git's
`"C:\Program Files\Git\bin\bash.exe" -lc`, with `/usr/bin` ahead on `PATH`: the console session finds WSL's `bash` first, and every check
that calls `bash` is then red (2027-01-02). A change in one backend, one
system's window code or one shader printer runs its window parts on that system. Windows has no GL core
run, because d87's AMD driver lacks `WGL_ARB_create_context_robustness` and Void stops there by name.

A driver that resets the GPU under a run leaves a picture that looks like a bug of the program: Void makes the
device again, and what only the GPU held, a GPU particle system's particles among it, starts empty. On d87
`particleScene` showed 134 of its 333 falling particles that way (2026-12-25). `C:\Windows\LiveKernelReports` holds a
dump for each reset, LiveKernelEvent 141 in `amdkmdag.sys`: eight on 25 December, under 2D and 3D programs of Void, and
between 14:44 and 14:46 with Bevy's `many_cubes` (2bddbdfd7, Vulkan) standing still beside them. The driver there is
31.0.12027.9001 of March 2023. What hangs the GPU is not known. Caught once with DRED on, at run 90 of a loop of the
`deviceLoss` program: the reason was `DEVICE_RESET` and no command list of Void's was unfinished.
The host prints `the device was removed for <reason>` and the judge refuses the run (`JUDGE` in
`tools/build/runs.ms`): run it again, and keep the reason.

A change to the calls of `device.ms` needs two parts of `gate`: `backends` type-checks every backend but
`src/webgpu/js/`, which `js` compiles (`tests/js/targetCheck.ms`).

A change to `src/webgpu/vulkan/` runs `scripts/validateVulkan.sh`, which no step holds because rtx has no
Khronos validation layer installed: `VK_LAYER_PATH` names an unpacked copy. It is red without the layer and
starts with a planted fault of each kind, because a run that loaded no layer counts no error and reads as clean.

Every step sets `VOID_QUIET_WINDOW=1`, `shownWindow` apart: its windows are invisible, take no focus and
put no icon in the Dock. `shownWindow` needs focus, vsync and real full screen and flakes about one run
in four, so no other step holds it; run it when a change touches `src/platform/macos/*`,
`src/host/bridgeEmbed.m` or `tests/capture/capture.c`.

What the parts of `gate2d` hold:

- `integration` (`tools/build/integration.ms`): the void2d, door, host view and device loss programs, each
  with its named misuse runs. Linux, a Mac, the Windows console. On Linux `viewSamples` at 4 and 8 has to
  report edges without smoothing: Mesa's llvmpipe smooths a multisampled target it resolves, not a window
  or a pbuffer (2026-12-23, a plain C program beside it). A Mesa that starts to turns the rows red.
- `demo`: the 2D demo is still running after 5 s. Same hosts.
- `devices`: the backend tests of the system, none skipped. On Windows D3D12 and the door checks on WARP
  with the D3D12 debug layer, which needs the Graphics Tools optional feature (`d3d12SDKLayers.dll`;
  without it `requestDevice` stops and names it, and `-d:voidD3d12NoDebugLayer` runs the same pins
  without validation), GL core and Vulkan on the system device; `webgpuD3d12Check` makes a swapchain, so it
  needs the console session; `tests/aborts/d3d12` holds what only that device refuses, judged by its
  `// expect` lines. On a Mac Metal. Linux has none and fails by name.
- `stops2d` and `refusals`: each `// expect` line of `tests/aborts/cases` stops the program with that
  message, and each file of `tests/refusals` is refused at the line, column and message it names.
- `pictures`: the committed goldens against true coverage, Pillow's strokes and their own invariants, with
  no device. The font, shaping, Unicode and h2d oracles are tests of the index.
- `validators`: every printed shader stage through its language's own compiler: naga, spirv-val and
  glslang on Linux, `xcrun metal` on a Mac, and on Windows fxc for each stage with no kept DXBC, which is
  the gate's `shaders` (docs/SHADER-IR.md "Validators"); and what the
  shader checks print themselves, SPIR-V on Linux and MSL on a Mac. The printed text is the same on every
  system, so a shader change runs the step on all three.
- `records`: `tests/record/check.ms` ("The record checks itself") and two style rules of the sources.
- `budgets`: the bench counters against `tests/bench/baseline.json`, the functions a frame runs copy no
  array and build none (`scripts/allocation.awk`), a module left out leaves no symbol, and the wasm
  record is well formed. Milliseconds are printed and never judged.
- `jsSizes`: the JavaScript bundles against `tests/bench/jsBudget.txt`; a change under `src/host`, `src/gpu` or
  `src/platform/web`, or a new `msc`, may move them.
- `goldens`: `scripts/golden.sh` renders every scene twice, `GOLDEN_JOBS` of them at once (4), then
  `scripts/goldenJudge.sh` holds the verdict to the lists the repository keeps: byte-identical on D3D12,
  where the row of "Guardrail 9" must also say so, and within the cross-backend bound elsewhere, where a
  failing scene must be a listed PENDING row and a listed one that passes is a failure. A second run has
  every module off.

What the parts of `gate3d` hold:

- `readback` (`tools/build/readback.ms`): the void3d programs of `tests/integration`, each run judged by
  the line it must print. Most read their pixels back, `campfirePick` taps through the drawn view, and
  `campfireSteady` and `levelChurn` count what a frame and a released level leave behind. A control runs
  without the feature and must be refused by the line that names what is missing. Linux, a Mac, the
  Windows console.
- `captures3d` (`tools/build/captures.ms`): 31 configurations of void3d drawn from one program and judged
  against `tests/golden3d/d3d12/` and against each other: byte for byte on D3D12, and on Metal by the
  cross-backend bound of Guardrail 9 or a frame's `golden3d:` row of `tests/PENDING.md`. A row counts the
  pixels that differ at all, about 12 % of the frame in `before`, so a small fault on pixels that already
  differ passes on Metal, and D3D12 is what sees it: a change to the Metal backend alone has only this
  coarser check. On Linux a CPU build draws them into memory (`-d:voidCpu`), held to its `@cpu` rows; GL core
  has no committed frames.
- `readbackCpu`, not in `gate3d` for its five minutes: the same programs in a CPU build into memory, on any
  host, without the seven that need what it lacks. Run it after a change to `src/webgpu/cpu` or
  `src/shader/printCpu`.
- `allocation3d`: the emitted C of the functions a frame runs copies no array and builds no string.
- The rest draw nothing and run on any host: `rules3d` (entries that call `main`, the rows of
  `tests/PENDING3D.md`), `columns3d` (line width), `entries` (the example programs build), `layers` (names
  both layers share, and glTF decoding without the host bridge), `stops3d` (the `// expect` lines of
  `tests/aborts3d`) and `oracles3d` (`scripts/oracle.sh check` over every `tests/oracle/*.cases`).

**Writing a step.** A program of `readback` or `integration` is a row of its table and a line of
`tests/integration/programs.ms`, which holds them all in one build and runs the one `VOID_PROGRAM` names; one with
defines of its own, or for one system only, is built alone. `tests/bench/benches.ms` does the same for `budgets`.
Alone, a program still runs as `msc run tests/integration/<name>.ms`.

Each of these cost a run. Choose tests at run time (`--shard`, `--module`) and not at compile time: a sixth of
the index compiled alone took 106 s, its C compiled anew, and the whole index 61 s with its C objects kept
(rtx under load, msc d121aa77bd7, tree of 6f4f77fcf). Give each compile a `--cache-dir` of its own. Declare
every directory a step reads: since msc 1ce402e2a047 a missing input fails and names the path, before that it passed in silence. On
Windows the first compile of the index is not stored, because `stageBlob` writes `out/shaders/dxbc` while it runs.

**Known reds of the steps.** A red outside this table is new. Whoever fixes a row takes it out in the same land.

| step | red | record |
|---|---|---|
| `captures3d` | `m14forward` and `m16anchor`, whose frames have no committed golden: msc 0.3.0 draws them otherwise and no commit explains the bytes | `.inbox/compiler/2026-10-03-msc-030-renders-void3d-campfire-captures-differently.md` |
| `pictures` | `text/filteredDpi125`, one level off on d87's GPU | `.inbox/void/2026-11-08-filtered-text-off-by-one-on-amd.md` |
| `goldens` on d87 | `text/sdfRotated`, `text/outlineSdfRotated`, `text/outlineSdfZoom4` | "Guardrail 9" below |
| `columns3d` | lines over 100 columns | `.inbox/void/2026-12-22-gate3d-bindings-short-expects-an-old-length.md` |
| `stops3d` and `oracles3d` on Windows | ten programs do not link | `.inbox/void/2026-12-22-oracle-programs-do-not-link-on-windows.md` |

`tests/integration/sceneTarget.ms` holds the caller-owned target boundary in a native process:
prepared replay inside the 3D prepare phase, full-RGBA comparisons against direct screen replay,
premultiplied transparent RGBA, mask/scissor and analytic-edge parity, @2×/@1.5× DPI,
idle/recreated/resized targets, and writes between prepare and draw. Its named misuse modes cover
unprepared, consumed, expired, open-pass, wrong-size/DPI, empty, closed/destroyed-attachment,
foreign-context and non-Rgba8 targets; the same gate stage runs each mode in a separate process
and requires both a nonzero exit and its diagnostic.

`tests/integration/targetOwner.ms` holds the shared reference-owner lifecycle in `integration`:
real sampled pixels through a value holder after in-place resize, same-size storage reuse,
exact image/view retirement on terminal close, and an independent owner's surviving pixels.
Its older-epoch adoption and `targetPresetEpoch.ms`'s all-target preset rebuild are generation-write
controls, not device-loss proof. Closed-empty resize, terminal color/depth borrows, immediate
drawing through a closed owner and zero-size/pool refusals use the existing env-misuse protocol;
each gate row requires nonzero exit and its named error. M27's checked material-to-target binding
is a separate consumer.

`tests/integration/viewPaint.ms` holds the optional View paint boundary in a native process:
pixels after in-place promotion and demotion with a child kept over both, a transparent
background emitting zero draws, a border-only interior showing the background through it, and
a label background stopping by name. The harness refuses a framebuffer smaller than requested,
naming both sizes — Windows enforces a minimum client width that otherwise reads as a phantom
2× horizontal placement.

`scripts/checkBridgePass.sh` compiles real C consumers of the public pass surface
(`tests/compile/bridgePass.c`): the door consumer must compile, while bridge begin/commit
consumers must be rejected by the missing identifiers. An unavailable compiler or broken
header graph fails the positive control, not the negative pins. This is a published-header
boundary, not a linker permission claim about C clients declaring private symbols themselves.

Green before every commit, as in rexa (`AGENTS.md:301-302`). A bug gets its regression case
in the same change as the fix.

## Guardrail 9 — how "same pixels on every platform" is actually checked

**Current status, 2026-11-24: six backends of seven measured (D3D12, GL core 4.3 desktop (glsl430), WebGL2, WebGPU, Metal on macOS and Metal on iOS devices); `goldens` prints the backend of its system, `web` WebGL2 and WebGPU, and `ios` Metal on an attached iPhone or iPad. Android waits on the human's device.**

| Backend | Conformance | Runs |
|---|---|---|
| D3D12 | **132 / 135 scenes byte-identical** | every full gate on Windows. Authored 2026-11-08 on d87 (AMD Vega, msc 10a28a971), replacing the D3D11 set, and eleven scenes since, each committed with its D3D12 golden (`shader/drawable` and `shader/filter` in 977f7154a, `prim/perspectiveCard` in d8af9b5d2, `prim/pictureGradient`, `views/minimapHud` and `shader/filterOffsets` on 2026-12-22, `shader/texture`, `image/scaleGridRepeat` and `shader/filterReach` on 2026-12-23, `text/runSizes` and `prim/outlines` on 2026-12-24). `text/sdfRotated`, `text/outlineSdfRotated` and `text/outlineSdfZoom4` read 1 to 7 px at delta 1 on d87 (2026-12-17 and 2026-12-22, cause not found). The 2026-11-08 set against the D3D11 one: 16 scenes identical, 73 at max delta 1, 33 at 2, `prim/shadowStack` at 3, no shape moved |
| GL core 4.3 desktop (glsl430) | Not re-judged against the D3D12 set: d87's AMD driver lacks `WGL_ARB_create_context_robustness`, so every scene stops before a verdict (2026-11-08). Against the D3D11 set on the RTX 5090 box, **123 / 123**: 96 byte-identical, 27 within the cross-backend bound, 0 structural failures, 0 void3d scenes excluded by name | `sh scripts/golden.sh --backend gl`, and every full gate |
| Metal macOS | **123 / 123** against the D3D12 set, 2026-11-08 (msc 02029f04dc4): 17 byte-identical, 106 within the bound or their `@metal` budgets, 0 fail. Before, **120 / 120** against the D3D11 set on an Apple GPU, 2026-10-23: 15 byte-identical, 87 within the cross-backend bound, 18 within their measured `@metal` budgets (`tests/PENDING.md`, delta 2 to 4 spread over many pixels with no shape moved). The readback is `doorReadScreen`, the door's swapchain copy, as on D3D11 and GL; it stops by name rather than wait behind a command buffer that is not committed | `sh scripts/golden.sh --backend metal`, and every full gate on a Mac |
| Metal iOS | **120 / 120** on an iPhone 13 Pro (iOS 27.0.1) and an iPad Pro 12.9-inch 5th generation (iPadOS 26.6.1), 2026-10-24, BUILD `6b8655024`: the same verdict as Metal macOS (15 byte-identical, 87 within the bound, 18 within their `@metal` budgets). The two device sets are byte-identical to each other, and 116 of 120 to the Mac's (`prim/boxFills`, `dashedBorder`, `gradientOklab`, `textModes` differ, inside their bounds). Same `doorReadScreen` readback; on iOS the PNGs land in the app's Documents and are copied off with `devicectl` | `bash scripts/iosDevice.sh golden auto`, and the gate on a Mac with `--ios`: it picks the first paired, reachable device (`VOID_IOS_DEVICE` names one, `VOID_IOS_PROFILE` a profile) and fails by name when there is none, the device is locked, or the install is refused |
| GLES3 Android | shares the `glReadPixels` path; needs the human's device | SKIP |
| WebGPU | On m1m, Chrome on Metal, 2026-12-25, msc e1ec9a8945a: 16 byte-identical, 119 within the bound or their `@webgpu` budgets, 0 fail of 135. Before, headless Chrome on an Apple M3 Max, 2026-11-24, main `23c4ca74`, msc `f66a1b9997f`: 17 pass, 99 pending, 7 fail of 123 against the D3D12 set. The 7 are the same scenes as WebGL2's, each inside its `@metal` budget in pixels and delta (`filter/blur` 4481 px at delta 2 against 7861 at 2), so the Apple GPU floor, not the backend. The JS runner equals wasm on 123 / 123 (2026-11-22, `docs/WEB-JS.md`). The frame is read from its canvas in the frame's task (`tests/capture/capture.c`) | `msc build web`, or `sh scripts/golden-web.sh --wgpu` |
| WebGL2 | On m1m, ANGLE on Metal, 2026-12-25, msc e1ec9a8945a: 16 byte-identical, 119 within the bound or their `@webgl2` budgets, 0 fail of 135. Before, 2026-11-20: 17 pass, 99 pending, 7 fail of 123 against the D3D12 set; the 7 are the Apple GPU floor Metal already budgets (`@webgl2` rows on `wt/void2d-gpui`). The JS runner equals wasm on 123 / 123, byte for byte (2026-11-22, `docs/WEB-JS.md`). Before, **120 / 120**: 88 byte-identical, 32 within the cross-backend bound, 0 structural failures; measured 2026-10-19, BUILD `4fe2a5eec`, with the runner built on the same module defines as D3D11 (`scripts/goldenDefines.sh`). Before that the web runner carried only `voidProfiler`, so 37 scenes of the text, SVG, emoji and sprite modules failed for want of their module, not for WebGL2; `conformance:webgl2-pixel-centre` is deleted, its four scenes passing. ANGLE on D3D11 on the same GPU proves the GLSL ES path and GL conventions, not a second driver | `msc build web`, or `sh scripts/golden-web.sh` |

So guardrail 9 is a number now, and the number is **6 of 7 surfaces measured**; `goldens` runs D3D12 on Windows, GL core on Linux and Metal on a Mac, `ios` runs Metal on a device, and `web` runs WebGL2 and WebGPU. The WebGL2 path is the golden runner itself compiled with `--os=emcc`: `tests/golden/web/runner.html` passes the scene in the query, `tests/capture/capture.c` reads the frame with `glReadPixels` into the in-memory file system and sets `window.voidDone`, and `scripts/webGolden.mjs` drives headless Chrome over the DevTools protocol (node's own `WebSocket`) and copies each PNG out; `tests/golden/compare.ms` judges it against the D3D11 goldens with `VOID_CONFORM=webgl2`. Its first run found a real cross-backend bug, not a tolerance: the Bayer dither was indexed by `gl_FragCoord`, whose origin is bottom-left on GL, so the 4x4 pattern flipped and every dithered pixel moved by up to 5 levels (gradients, `prim/ditherBand`, all four demo frames). The mesh pipeline now carries the fragment's device pixel as a varying and D3D11 stayed byte-identical. The first run also taught one harness lesson: `golden-web.sh` reused a stale `goldenCompare.exe`, which compared the D3D11 captures with themselves and printed 100 %; the script now always rebuilds the comparator. What exists
for WebGPU today is liveness, not conformance: `scripts/webPresent.mjs` loads a built page in
headless Chrome over DevTools, counts the frames it presents (WebGPU: a rAF tick that took the
canvas texture and submitted; WebGL2: a draw or clear on the default framebuffer), and screenshots
the canvas after three. It fails a page that presents fewer in 30 s, reports a GPU error, loses its
device or throws, or whose canvas is one colour; it skips only when `requestAdapter` returns null.
`scripts/web-liveness.sh` runs it on the 2D demo for both backends in `msc build web`, and
`scripts/web3d.sh` on `mainCampfire` for WebGPU; `scripts/webPresent.test.mjs` pins the PNG decode
and the verdicts. The 2026-09-20 reading that headless Chrome hands WebGPU no adapter was a
fixed-time screenshot taken before anything presented: on 2026-10-20 `--headless=new` with no ANGLE
or unsafe flag rendered the campfire on the NVIDIA adapter, while a harness that slept a fixed 8 s
returned it black (`~/metascript/.inbox/void/2026-10-20-webgpu-coverage-gap.md`). Measured 2026-10-21, BUILD
`3c5ca8377`, through `web-liveness.sh`: the demo presents on WebGL2 (39.0% of pixels off the clear colour) and on
WebGPU (37.7%); a WebGPU build that sets up gfx and never draws FAILs with "presented 0 frames in 30 s, with a WebGPU
adapter"; the WebGPU campfire presents with 91.0% off the clear colour.

**A translucent frame cannot be judged on WebGPU yet.** The capture library reads a WebGPU canvas through a 2D canvas's
`getImageData` (`tests/capture/capture.c`), which divides each colour by its alpha: `forwardOutline`, whose lines are
premultiplied, reads 255,128,0 at alpha 12 and fails there, with the picture right (2026-12-25). So it is a WebGL2 row of
`scripts/web3d.sh` and no WebGPU one.

**The design: one golden set, authored on D3D11; five backends compared against it.** Not five golden sets — five golden sets would record five different renderers and prove exactly nothing. The output is a per-backend conformance report: scenes identical, scenes within a stated bound, scenes failing, and a pass rate. That report *is* guardrail 9, and it belongs in VOID2D.md as a number that moves per phase.

What each readback costs:

| Backend | Mechanism | Runs on | Effort |
|---|---|---|---|
| D3D11 | staging texture + `CopyResource` + `Map` | this Windows box | exists; needs moving into the repo |
| GL / GLES3 | `glReadPixels` | this box (desktop GL), the Android device | ~30 lines, and it is shared with WebGL2 |
| Metal | `doorReadScreen`: the swapchain copied to a mapped buffer through the door | the Mac, and iOS devices through `scripts/iosDevice.sh` | exists on macOS and iOS |
| WebGPU | `copyTextureToBuffer` + `mapAsync`; `-sASYNCIFY` is already on for the emdawnwebgpu build (`src/host/sokolWeb.c`) | headless Chrome on this box | ~60 lines plus a JS hand-off |
| WebGL2 | the GLES3 path | headless Chrome on this box | shared |

**What browser conformance would take**, written down rather than attempted at P0, because
the missing piece is the readback and not the driver:

1. A wasm-side capture: `glReadPixels` for WebGL2 (the same code already in
   `tests/capture/capture.c`, which compiles under `VOID_GLES3`), and
   `copyTextureToBuffer` + `mapAsync` for WebGPU, where `-sASYNCIFY` is already on for the
   emdawnwebgpu build (`src/host/sokolWeb.c`).
2. A hand-off out of the sandbox: the module writes the RGBA bytes to a JS-visible buffer
   and the page exposes them, or writes into emscripten's virtual FS and the driver reads
   them through `FS.readFile`.
3. A web entry that takes a scene index the way `tests/golden/runner.ms` takes `VOID_SCENE`
   — an environment variable does not exist in a browser, so it becomes a query parameter.
4. A driver: `chrome.exe --headless=new --screenshot` is enough for liveness, but
   conformance needs to pull bytes out, so it needs CDP (node 22+ has a global `WebSocket`,
   so this needs no dependency) or playwright-core.
5. **A headless Chrome that actually has WebGPU.** The blocker measured above. Until then
   WebGPU conformance can only be taken headed.

The comparator does not change: `tests/golden/compare.ms` reads two PNGs and knows nothing
about where they came from.

**Cadence**, because not every backend is on this machine: `goldens` runs on each system before a release and when a change reaches its backend, and `web` and `ios` with it; GLES3 on the Android device runs **once per phase**, and additionally at every change that touches a shader, the snapping rules or the atlas — the three places where backends actually diverge. The conformance report carries the date and the commit it was taken at, so a stale one is visible rather than assumed.

**Cross-backend tolerance is not the same as within-backend tolerance.** Different GPUs round rasterization and interpolation differently. The starting bound is: delta ≤ 1 ignored, fail at max delta ≥ 4 or above 0.05% of pixels at delta 2–3; every scene that cannot meet it gets a PENDING entry naming the backend and the cause. A scene that differs **structurally** between backends — a glyph one pixel over, a border one device pixel wide instead of two, a gradient banded on one backend and dithered on another — is not a tolerance question and never gets a budget. That is the class of bug guardrail 9 exists to catch, and it is the class that hand-ported shaders produce in all three references (GPUI's gradients and dither, Ghostty's cursor colour, Makepad's `modf` — VOID2D.md "Frame shape").

## Real-font native panel — measured 2026-10-18 UTC

`tests/integration/fontPanel.ms` holds the CPU cases and native consumer. The measured panel
used 13 logical px Inter and Cascadia, regular faces from the checked-in fonts, integer and
half-logical origins, dark/light backgrounds, coverage and genuinely rotated SDF. Windows,
MSAA 1, high-DPI off, gamma 1.8/contrast 1.0, `voidSdfText` and `voidShaper`; GL core reported
`NVIDIA GeForce RTX 5090/PCIe/SSE2`. Binary and support BUILD were both
`4fe2a5eec 2026-10-18T15:46:29+07:00`. These are correctness captures, not timing runs.

| DPI | Physical panel | D3D11 vs GL core differing pixels | Maximum channel delta | Pixels over delta 1 |
|---|---|---|---|---|
| 1 | 576×224 | 0 | 0 | 0 |
| 1.5 | 864×336 | 0 | 0 | 0 |
| 2 | 1152×448 | 6 | 1 | 0 |
| 3 | 1728×672 | 10 | 1 | 0 |

All four pairs meet the existing `tests/golden/compare.ms` cross-backend bound, unchanged.
The eight native panels contain 64 checked cells. Each process draws three frames; the last
two captures must be byte-identical. Logical widths/carets/glyph counts matched across the
matrix, SDF raw-tile checksums stayed fixed, warm replay generated/rasterized nothing, and
all cells contained ink. The three standalone CPU cases passed 319 tests in 17 files.
Every native panel was inspected by the parent agent; this is not human T5 sign-off, an
independent AA-quality oracle, current-GPUI parity, or a GPU/FPS measurement.

Measured working-source trees (including the then-untracked fixture): first D3D11 DPI1.5
`13c99082133e569759c6e7a484a5faa2f4383aa8`; other D3D11 DPIs
`004eff2e4320ab7b6755e843232cf15bcc563233`; GL core
`4dc698ba2a14fd198bfeca114179d006ee1f51f1`. The GL fixture adds only the backend-predicate
regression and a pre-graphics expected-backend check; the font construction, placement,
inspection and frame bodies are unchanged. Old captures were not rerun or retagged.

The first controller incorrectly rejected existing FXC X3571 `pow` and X4000 `boxFillAt`
warnings: the same messages, source coordinates and logger id occur in the earlier main gate.
Its exit 1 is retained; the checker now accepts only that exact pair or an empty stream,
normalizing only runtime shader addresses. A later `-d:gl` attempt actually ran D3D11 and was
rejected, not counted as GL. Copy the GL descriptor from `scripts/golden.sh`: both the
MetaScript flag and C define are required. `tests/capture/capture.c` reports GL core as 4,
not generic GL's 2. The fixture refuses a backend mismatch before graphics setup or output.

Reproduce from the repository root, with the normal buildslot/native-window admission:

```sh
msc build -d:voidSdfText -d:voidShaper tests/integration/fontPanel.ms --release --output=out/fontPanelD3d.exe
msc build -d:voidSdfText -d:voidShaper -d:voidGlCore --passC=-DVOID_GLCORE tests/integration/fontPanel.ms --release --output=out/fontPanelGl.exe
for dpi in 100 150 200 300; do FONT_PANEL_BACKEND=1 FONT_PANEL_DPI100=$dpi out/fontPanelD3d.exe; done
for dpi in 100 150 200 300; do FONT_PANEL_BACKEND=4 FONT_PANEL_DPI100=$dpi out/fontPanelGl.exe; done
```

WebGL2 full-feature font conformance, WebGPU readback, Metal/mobile, proprietary Apple emoji,
weak-caret navigation and a current-GPUI comparison are not proved by this native panel.
Default-font browser-demo liveness is a different check. No rasterizer, fallback policy,
readback mechanism or tolerance was changed to obtain these results.

The earlier full native gate, tree `892cd527b2991482dadfd43906b20144df66f7f6` on the same BUILD,
also measured the existing text budgets identically in normal and Profiler variants:
colour 1 page/4 MiB, 40 sweep rasterizations and 0 steady; SDF 1 page/1 MiB, 40 generations,
0 sweep coverage rasterizations and 0 steady work; outline 3662 sweep tiles, 6 pages/6 MiB,
0 steady outline or coverage rasterizations. These are counters, not performance timings.

### Colour sampler — measured 2026-10-19

`tests/integration/colourSampler.ms`, working-source tree
`09d651d1eaa2dad47ad0d7721357500c30725b20`, binary/support BUILD `4fe2a5eec`: Windows,
D3D11 and GL core (`NVIDIA GeForce RTX 5090/PCIe/SSE2`), MSAA 1, high-DPI off,
`--release -d:voidColourEmoji`; GL adds `-d:voidGlCore --passC=-DVOID_GLCORE`.
Noto Color Emoji's checked-in grin at 16 logical px, zooms 1.37 and 0.63, DPI 1 and 2,
over black with scene smoothing off. These are correctness captures, not timings.

Reference read before writing the check: GPUI `b961b4950febbc050081554bafe976b5d1b93f39`,
`crates/gpui_windows/src/directx_renderer.rs` `DirectXGlobalElements::new` (linear sampler),
`shaders.hlsl` `polychrome_sprite_fragment`, and the WGPU equivalents
`wgpu_renderer.rs` `atlas_sampler` / `shaders.wgsl` `fs_poly_sprite`. They sample polychrome
sprites through linear min/mag filtering. This tests Void's existing scaled-RGBA path;
it changes no renderer or sampling policy and is not a GPUI pixel-parity claim.

Three compiler calls and all eight GPU processes completed: four positives, four intended
pixel refusals. The independent four-texel oracle reads the premultiplied RGBA CPU mirror;
its predeclared maximum RGB error was 2 bytes, measured worst 1.047496. Every zoom/DPI case
had 128–1123 channels whose bilinear and nearest expectations differed by at least 8 bytes,
so a flat or uninformative tile could not pass. Following checker sprites matched nearest
sampling exactly; warm frames were byte-identical and rasterized no glyphs. Parent inspection
and decoded RGB comparison found D3D11/GL images identical at both DPIs.

Recorder-only all-nearest mutants exited 1 at `bilinear pixel 16,10 lane 0`; all-linear
mutants exited 1 at `nearest reset pixel 76,9`, on both backends. Incidental errors are not
accepted as these refusals. The first CPU attempt instead stopped before codegen on two
fixture shift-width errors; matching RHS casts fixed those, with no oracle/bound change.
The two pure oracle guards then passed in a 379-test, 20-file focused run. The gate's
native stages run the positive and wrong-sampler controls; the CPU guards join all-on T0.
No T5, other-device, AA-quality or performance conclusion follows from this check.

### Linked wasm text modules — measured 2026-10-19

`sh scripts/experiment-modulesWeb.sh shaper sdf bidi`, tree
`89a52cba3ab971ce56c8ccfc0daf57bc7a97a85c`, binary/support BUILD `4fe2a5eec`, emscripten 5.0.5.
Eight actual compiler calls succeeded on their first attempts with inputs unchanged. This is
`build-web.sh`'s shipped profile: `--os=emcc`, **no `--release`**; the output directory's name is
not an optimization setting. The entry is `tests/experiments/modulesWeb.ms`, not the demo.

Uncompressed wasm bytes, with one module enabled at a time:

| Module | WebGPU on | WebGL2 on | WebGPU delta | WebGL2 delta |
|---|---:|---:|---:|---:|
| All three off | 440879 | 329558 | 0 | 0 |
| Shaper | 981537 | 870234 | 540658 | 540676 |
| SDF text | 459244 | 347907 | 18365 | 18349 |
| BiDi | 467813 | 356492 | 26934 | 26934 |

`tests/bench/wasmBudget.txt` records these rows for the existing script's budget check.
Each bundle also carried 434183 B of preloaded data and 288156 B WebGPU / 283812 B WebGL2 JS;
those bytes are not hidden in the wasm column. No compression, startup, memory or GPU time was
measured. Unused-import diagnostics were retained, not asserted baseline-equal.

The continuation, working-source tree `20ad6d286fcf45c668c55600c05a909a13d5081c` on the same
BUILD/toolchain/profile, built colour/sprites/outline for that entry and all six modules one at
a time for the demo (`VOID_WEB_ENTRY=src/examples/main2d.ms`). Twenty new compiler calls
succeeded on their first attempts. The initial experiment's off bundles were reused only after
hashing the unchanged entry/runtime/assets/compiler inputs; they were not compiled for a new
timestamp. Demo all-off was a new consumer: 974297 B WebGPU, 869347 B WebGL2.

| Demo module | WebGPU delta B | WebGL2 delta B |
|---|---:|---:|
| Shaper | 540688 | 540696 |
| SDF text | 10108 | 10109 |
| BiDi | 31425 | 31425 |
| Colour emoji | 47259 | 47244 |
| Sprites | 38976 | 38967 |
| Outline | 14359 | 14361 |

All 24 experiment/demo rows, including on/off byte counts, are in `tests/bench/wasmBudget.txt`.
The tables above are their first measurement. Re-recorded 2026-11-23 on BUILD `f73aad09e81`, after
the compiler emitted module `const` literal tables as static data instead of init code: the
shaper module's linked cost on the experiment entry fell from 950 327 to 534 312 B on WebGPU, and
from 951 808 to 534 926 B on WebGL2. The void tree changed over the same span too, so not all of
that drop is the compiler's.
The existing experiment script compares linked artifacts with those budgets. A malformed numeric
row used to emit an arithmetic diagnostic but return success; full-row validation now refuses
it before arithmetic. `scripts/wasmBudget.test.sh` holds wrong-byte/malformed-row controls and
checks the 24 declarations for shape, completeness, uniqueness and consistent off baselines.
The native gate checks those declarations, **not a fresh link**; object-size growth checks still
run. Re-run the producer when compiler, flags, entry or other measured inputs change. This
closes the recorded six-text-module `wasm:budget` row, not a claim about every optional feature.
No browser/GPU was run and no renderer policy changed.

### Native GL readbacks on Linux — measured 2026-12-06

A capture program reads back GL core on a Linux host with no display through EGL under Xvfb:

```sh
msc build tests/integration/materialStencil.ms --release --output=out/materialStencilL
xvfb-run -a -s "-screen 0 1280x1024x24" ./out/materialStencilL
```

On rtx (llvmpipe, LLVM 21) cascadeClamp modes 0 and 1, materialStencil and dirShadow pass, and the
cascadeClamp mode 2 and `VOID_STENCIL_CONTROL=1` controls go red. That is GL core on a software
renderer, not on a GPU driver. A Linux build opens EGL by default; with `-d:voidGlx` the window
stops at start under Xvfb, whose server does not list `GLX_ARB_create_context_robustness`, and Void
refuses a GL context without bounded buffer reads. Windows GL core has no such host: d87's WGL driver
lacks `WGL_ARB_create_context_robustness`.

## Where each tier lands

| Phase | Tier work landing in it |
|---|---|
| **P0** ✅ | The harness: 37 T2 scenes, T4 rows and baseline, PENDING, gate scripts, harness self-checks, D3D11 readback, GLES3 readback written but unrun, and web liveness |
| **P1** ✅ | T1 display-list assertions; filter and atlas-regression rows; **48** T2 scenes; deterministic T4 counters |
| **P2** ✅ | T3 coverage oracle; T1 snapping and complete batch-reason reachability; **67** T2 scenes with per-scene draw/target counters; regenerated primitive groups |
| **P3** | T3 fontTools metrics and the HarfBuzz kerning subset; `text/` at three DPIs; T4 atlas and rasterization budgets; **69** T2 scenes; the first cross-backend run, WebGL2 at 65 / 69 — the five-backend run was not reached and moved to P6 |
| **P4** | T3 UCD segmentation; T1 glyph and run placement; editor scenes |
| **P5** | T1 dirty-range and idempotence assertions; T4 scroll and idle budgets; the h2d oracle |
| **P6** | T3 full HarfBuzz shaping; T4 wasm budget per module; device-loss fault injection as a test switch (MAKEPAD.md:104); GL core 4.3 desktop (glsl430) and WebGPU conformance |

**What each tier covers today**, so the table above is read against something real:

| Tier | State after P3.5 |
|---|---|
| T0 | `msc test src/test/index.ms`, the harness parsers included; the gate prints the count |
| T1 | the snapshots in `tests/displayList/` plus no-GPU reachability and invariant assertions |
| T2 | the scenes of `tests/golden/table.ms`, D3D12, byte-identical, zero budgets; the per-backend numbers are in "Guardrail 9" |
| T3 | three coverage oracles and two font oracles green; two current-roadmap SKIPs, plus full HarfBuzz at P6 |
| T4 | the counters `tests/bench/check.ms` lists, gated per bench scene (ui, sprites, text, editor, scroll, editorTyping, editorBlink, editorChrome; editorChrome is built with `-d:voidSvg`), plus one measure call's glyph lookups on the text scene, plus `textEmoji`'s colour pages, bytes and rasterizations held to the bounds in `baseline.json` `colourBounds` (native measurements above), plus `textSdf`'s SDF pages, bytes, generations and coverage rasterizations held to `sdfBounds` (native measurements above); the `allocation` stage over the emitted C (`scripts/allocation.awk`), reading the functions it names and every void2d function they call, each held to its caller's rule unless a list names it, and naming the call chain of a failure; it does not see stream growth, allocation inside C, or a function no bench reaches; `present` and `firstPaint` milliseconds reported; wasm object growth and linked-budget declarations checked, not fresh links (measured conditions above) |
| T5 | human only |
The roadmap those phases belong to is [VOID2D.md](VOID2D.md) "Roadmap".
