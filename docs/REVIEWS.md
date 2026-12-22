# Phase reviews

One section per phase of the [VOID2D.md](VOID2D.md) roadmap. Every phase gets two passes
before the next one starts: a **defect pass** (`/code-review high` on the phase diff) and a
**design pass** by a fresh reviewer who did not write the code, judged against the phase's
exit criteria, the guardrails and the decision rule. Verdicts are **SHIP**,
**SHIP WITH FOLLOW-UPS** or **SEND BACK**.

Send-backs stay on this page. A clean story here would mean the reviews were not doing
anything.

---

# P0 — The gate

**Diff:** `f2ca41d..HEAD`, 16 commits.
**Defect pass: 10 findings, all confirmed, all fixed** (`f1d088c`).
**Design pass: SEND BACK** on four blockers, then fixed (`829aa5f`) and re-reviewed.
**Final verdict: see "Design pass — re-review" below.**

## Defect pass — `/code-review high`

Ten findings, every one real. Fixed in a commit of its own, `f1d088c`.

| # | Finding | What I did |
|---|---|---|
| 1 | `golden.sh` took the pipeline's status from `grep`, so a scene printing `FAIL` or `SKIP` counted as a successful capture and `--update` would overwrite the goldens after a failed run while printing "goldens updated" | Take the runner's own status into a log, match `^CAPTURED` alone, and count everything else — including an empty verdict — as a failure |
| 2 | Neither `golden.sh` nor `gate.sh` created `out/` before redirecting into it; `out/` is gitignored, so neither worked on a clean checkout — contradicting the exit criterion that says "from a clean clone" | `mkdir -p out out/golden` at the top of both. Verified by deleting `out/` entirely and re-running the gate |
| 3 | `staticBuffersFailed` was decremented on destroy, so a node re-uploading a mesh every frame could drive it unboundedly positive and `nodesDrawn` negative | Renamed to `staticBuffersRefused` and made it monotonic: it counts allocations sokol turned down and is never decremented. `alive` stays symmetric |
| 4 | `nodesDrawn` subtracted a refused-label-buffer count from a *card* count; it landed on 126 only because there is exactly one Label per card | Replaced with `retainedNodes` (nodes that ask for a GPU buffer) beside `buffersAlive`, so the pair reads as "10 000 labels asked, 126 drew". `nodes` now counts all 20 000 |
| 5 | `web-liveness.sh` never deleted the previous screenshot, so a Chrome crash measured the last run's PNG and reported PASS | `rm -f` before each run |
| 6 | `compare.ms`'s `parseInt32` returned a `0` fallback for anything unparseable — including the `-` placeholder its own table documents — turning a malformed budget into "over its budget (0 px, delta 0)" | Returns `NOT_A_NUMBER`; an unreadable budget row is reported by name and fails the run |
| 7 | Unchecked `malloc` in `capture.c`'s `slotResize`, then dereferenced; the slot was also sized before the allocation succeeded | Returns NULL and leaves the slot empty; both backends check it and release their D3D11 handles first |
| 8 | `d3d11_conformance="$(grep …)"` is a bare assignment under `set -e`: a missing line killed the gate mid-run with no summary and no message | `|| echo 'no conformance line in the log'` |
| 9 | `web-liveness.sh` installed its `EXIT` trap *after* a 2 s sleep, so an interrupt in that window orphaned the HTTP server on the port | Trap moved to immediately after the background launch |
| 10 | Four other entry points (`mainSokol.ms`, `mainCampfire.ms`, `iosEntryAnim.ms`, `iosEmbedEntry.ms`) still carry the `main()` defect | Deliberate scope call: they are the void3d arc's files and the void3d worktree is live. Recorded in `tests/PENDING.md entry-main-not-called` and in VOID2D.md "Known defects" |

## Design pass — SEND BACK

> "The artifacts are sound; the *claims about them* are not yet, and claims are this phase's
> only product."

That is the right framing and I accept the verdict. Four blockers:

**B1 — `golden.sh` did not work on a checkout that had never run it.** Same root as defect-pass
finding 2, found independently and demonstrated: deleting `out/golden` produced
`golden d3d11: 0 pass, 0 pending, 37 fail of 37` and *misattributed the cause to the
renderer*. Fixed; verified by deleting `out/` entirely.

**B2 — `golden.sh` could not count a capture failure.** Same root as finding 1. Fixed.

**B3 — a published baseline number was wrong.** `nodes 10 000 / nodesDrawn 126`. Same root as
finding 4. Fixed, and `baseline.json` and the VOID2D.md table regenerated.

**B4 — `tests/PENDING.md` was not seeded with every "Known defects" line, and four documents
said it was.** This one was new and it was the sharpest finding of the night. The ~126-node
cap, fractional-DPI truncation, REPEAT samplers and the rotated-Mask AABB had no PENDING
row; they were covered by `regress/` goldens instead — defensible, but not what the
documents claimed, and it meant rexa's graduation rule did not cover 4 of 13 defects.

What I did, rather than mechanically adding rows: stated the contract exactly and made it
checkable. `tests/PENDING.md` now opens with an **index that maps every "Known defects" line
to the row or the `regress/` golden that covers it**, and says why a golden is the stronger
record where one exists (it says what the defect *looks like*, and the fix cannot land
without a `--update` commit that explains itself). A defect in neither column is a hole, and
the index is what keeps that visible. The four claim sites in VOID2D.md, TESTING.md and
PENDING.md's own header now say that, instead of "every line becomes a listed failing case".

## Design pass — follow-ups, and what I did about each

The reviewer assigned fourteen. I took nine in this phase rather than carrying them, because
every one of them is a claim this phase is supposed to be making honestly.

| # | Follow-up | Done here? |
|---|---|---|
| F1 | **The `step2d`/`present2d` split killed WASD panning**: `present2d` overwrote the `cam.x/y` that `step2d` had just moved, and no golden could see it because goldens never press a key | **Fixed.** The pan accumulates in its own `panX`/`panY` and the auto-fit adds it, so panning now works rather than being restored to the one-frame flicker it was before |
| F4 | The atlasFull numbers were not reproducible by any committed command | **Stated honestly.** The numbers now carry their provenance — builder, size, run count, date — and say plainly that re-deriving them needs the row wired back, which is P1's job when it fixes the defect |
| F5 | The harness had zero tests of its own, and `parseFloat64` silently dropped `-` and `e` | **Fixed.** Parsers extracted to `tests/harness/parse.ms` with six `test` blocks, reached from `src/test/index.ms`. T0 went 425 → 431. Both consumers now share one copy |
| F6 | The PENDING graduation rule had never executed | **Exercised and documented.** Both directions verified by hand: a budgeted scene that comes back byte-identical fails with "delete the entry"; a budget of `9 874` / `-` fails as unreadable. Written into PENDING.md as evidence, with the exact messages. It also surfaced a hazard worth naming: the parser knows nothing about markdown, so a pipe-delimited *example* anywhere on that page is read as a real row — which is why the examples there are block quotes |
| F7 | The table/builder cross-check compared lengths, not names | **Fixed.** Builders are `{ name, build }` and the runner compares name by name. Verified it fails: renaming one row gives `FAIL row 3 is 'prim/strokeRect' in table.ms and 'prim/oops' in scenes.ms` |
| F8 | Gate step 3 built the demo but never ran it — the defect P0 found would not be caught by the gate P0 shipped | **Fixed.** The gate runs `out/demo2d.exe` for five seconds; a windowed app never exits on its own, so the timeout *is* the pass and an immediate exit is a FAIL |
| F10 | `du` blocks instead of bytes, and contradictory wasm numbers | **Fixed.** 826 687 B total / 599 711 B demo / 226 976 B UI. The correction changes the conclusion: the ~600 KB estimate **held** for the UI scenes it was about. wasm stated per backend in bytes, broken and fixed |
| F11 | `present.ms` published to two decimals with no spread | **Fixed.** Median and range, with the reason |
| F12 | `web-liveness.sh`'s SKIPs never reached the gate's counter | **Fixed.** Counted through a log |
| F2 | Fold DPI into `Scene` state instead of a `presentAt` argument | **Carried to P1**, which already makes `begin2d` take a float logical size — same commit, same goldens |
| F3 | Commit a per-scene counter snapshot beside each golden | **Carried to P1.** The runner already computes the draw count and discards it; this is the spine of T1 |
| F9 | Two stale `Parked at:` lines in `~/metascript/.inbox/compiler/` | **Partly.** The `main()` question is resolved in the docs — CODE-STYLE §9 says nothing calls `main()`, on any platform, so it is not a compiler defect and VOID2D.md no longer frames it as one. Updating the two cards is **carried to P1** |
| F13 | ≤100 columns, and the `-1.0` sentinel in `check.ms` | **Sentinel fixed** (a `[reported, value]` tuple). **Columns carried to P1** |
| F14 | Record RGB-only capture as a stated limit of T2 | **Carried to P2**, which is where blend space first matters |

## What the reviewer praised, kept verbatim so it is not lost

- The guardrail-9 reporting: the gate never prints a conformance result it did not produce —
  the D3D11 line is `grep`'d out of the comparator's own output — and every other backend is
  a named SKIP.
- The hand-computed harness scene: "best piece of work in the diff". It genuinely covers the
  hand-written BGRA→RGBA swizzle; re-encoding the capture with R and B swapped fails it with
  32 768 of 32 768 pixels wrong.
- `harness/mustFail` has single-pixel sensitivity, not a token difference.
- Comment density: "every non-obvious choice carries its reason and a citation".

## One thing recorded rather than fixed

The goldens are taken at `sample_count` 1 while `mainSokol2d.ms` ships the demo at 4, so
"the demo is never broken" is checked in a configuration nobody ships. This is the right
trade — a golden set five backends must match cannot carry MSAA, and MSAA is on for the
sokol_app entry only — it is written down in three places, and P2 removes the dependency by
giving box-shaped UI its own analytic antialiasing.

## Design pass — re-review: **SHIP WITH FOLLOW-UPS**

The same reviewer, re-reading after `829aa5f`. All four blockers closed, each demonstrated
by running rather than by reading, and explicitly **not** a second send-back on the same
cause:

> "B1 and B2 were *mechanical* defects in two shell scripts, B3 was arithmetic, B4 was a
> claim without a record — all four now hold under a command anyone can re-run. The phase
> design is sound; what was wrong was the code and the prose, and both were fixed."

What the reviewer verified independently, and which I had not:

- **B1** by deleting `out/` twice over, and by running `scripts/golden.sh` *standalone* —
  the case `gate.sh`'s own `mkdir` would have masked. Green from nothing, 39 s.
- **B2** by driving `capture()` with stub runners: all-`SKIP`, one `FAIL`, no output, and
  `--update` after a failed capture. Every one exits 1; `--update` prints
  "goldens NOT updated: capture failed".
- **B4** by checking all 14 "Known defects" bullets against the index, and every cited
  golden against the tree: "a perfect bijection over 37 names — zero in the table without a
  PNG, zero on disk without a row".
- **F6** by re-running the graduation probe in both directions from the written record, in
  ninety seconds. That was the point of writing it down.

No fix introduced a new defect. The monotonic counter, the pan fix, the name pairing, the
shared parser module and the `malloc` check were each checked and cleared.

### Four follow-ups assigned to P0, and closed in this commit

| id | Finding | What I did |
|---|---|---|
| **G1** | `docs/REVIEWS.md` was untracked — "for a phase whose whole product is 'a claim someone else can check', the review log being invisible on a clean clone is the exact failure mode P0 exists to end" | This file, committed. Fair hit, and the sharpest one in the re-review |
| **G2** | `VOID2D.md` and `TESTING.md` still said 425 tests; the gate prints 431 | Both corrected |
| **G3** | `present.ms` published as `4.28–4.87`, and only two of the reviewer's eight samples fell inside it; the real spread is ±20%, not the "around 10%" claimed | Re-measured, eight more samples. Published as **~4.2 (3.6–5.2)** and **~1.7 (1.5–2.1)** over sixteen runs, with the spread stated as ±20% and load-dependent |
| **G4** | The gate's PENDING count used an allowlist of id prefixes, missed `entry-`, and printed 52 where the file has 53. "A count that is off by one is worse than no count" | Counts by row *shape* — `\| <id> \| T<n> \|` — so a new prefix can never silently drop out |

Also corrected while in there: the gate is ~40 s, not ~35 s — the demo run was added after
that number was taken.

### Carried into P1

| id | Finding | Phase |
|---|---|---|
| F-B2a | `golden.sh` matches the verdict *string*, so a multi-line verdict starting with `CAPTURED` would count as success. Unreachable today only because `finish()` exits immediately after printing — which is exactly the kind of "safe by accident" the reviewer is right to refuse | P1 |
| F-B2b | If `VOID_SCENE_LIST` fails, `table.tsv` is empty, the loop never runs, and `capture()` returns success having captured nothing | P1 |
| F-B2c | `compare.ms` drops a row with fewer than 8 cells silently — the same family as the malformed-budget bug fixed loudly two lines below it | P1 |
| F-B2d | `benchUi` emits ~9 874 `[sg][error]` lines on stdout; the row parser survives them by accident, and a sokol message with one dot and one space would parse as a metric row | P1 |
| F2 | Fold DPI into `Scene` state when `begin2d` takes a float logical size | P1 |
| F3 | Commit a per-scene counter snapshot beside each golden | P1 |
| F9 | Update the two stale `Parked at:` lines in `~/metascript/.inbox/compiler/` | P1 |
| F13 | ≤100 columns in P0's new files — 40+ lines over, worst 177 | P1 |
| F14 | Record RGB-only capture as a stated limit of T2 | P2 |

`parseFloat64` has one asymmetry worth carrying forward too: unlike `parseInt32` it neither
trims nor reports unparseable text, returning `0.0` silently. It is safe today only because
the bench row parser splits on `" "` so the field never carries spaces. P1.

### Verdict

**SHIP WITH FOLLOW-UPS.** P0 is done. P1 may start.
---

# P1 — The display list

Diff reviewed: `b17bb7c..77b5054`, 70 files, +4628 / −865. Ten commits.

Both passes were run by fresh reviewers that did not write the code. **The defect pass was
not `/code-review high`**: that command is user-triggered in this harness and cannot be
launched from inside a session, so a separate adversarial reviewer was briefed for the same
job — find defects, cite file:line, give a failure scenario, separate what was traced from
what was suspected. Recorded here because a reader should not assume the usual tool ran.

## Verdict: **SEND BACK** — three blockers, and a fourth the defect pass found

Neither reviewer saw the other's output. **Both independently returned the same two
blockers**, which is the strongest signal in this page so far.

---

## The blockers

### B1 — the counter that closes the headline defect is a literal

`src/void2d/batcher.c:129` is `int void2dBuffersAlive(void) { return 3; }`.
`tests/bench/baseline.json` gates `ui.buffersAlive == 3` and `sprites.buffersAlive == 3`, and
`tests/bench/check.ms` lists it among the hard-gated metrics. **The assertion compares a
constant to a constant.** It would still print 3 if every Label allocated a buffer again
tomorrow — which is precisely the defect it is cited as having closed.

Worse, `docs/VOID2D.md` publishes the number in a column headed **measured**, as the evidence
that the ~126-node cap is gone.

It also miscounts what it names: `s_vbuf` and `s_fsQuad` are two *buffers*, the third thing is
the font *image*, and it ignores the up-to-16 render-target images the new pool holds and the
retired atlases waiting to be freed.

Against `CLAUDE.md` "Measurements are measured, not asserted" and TESTING.md "Distrust the
harness before the engine". The shape it needs is the one `void2dAtlasImagesAlive()` already
has: made minus freed, incremented at the real `sg_make_buffer` / `sg_destroy_buffer` sites.

### B2 — `void2dFrameBegin` treats a bracket as a frame, which re-opens a defect this phase deleted

Verified in the pinned sokol: `append_pos` is reset only when
`buf->cmn.append_frame_index != _sg.frame_index` (`deps/sokol/sokol_gfx.h:27551-27552`) —
once per **sokol frame**, at `sg_commit`. But `ensureVertexBuffer((int)vertexBytes)`
(`batcher.c:465`) sizes the buffer for **this bracket's** bytes alone.

`src/examples/renderer2d.ms:222-241` runs **two brackets per frame**: the manual filter
brackets, then `sc.present()`. The second bracket's append therefore accumulates on top of the
first. Past the end sokol sets `append_overflow`, **copies nothing**, and still returns a
start position — so every draw in that bracket reads whatever was in the buffer before.
Silent in release; `VALIDATE_ABND_VBUF_OVERFLOW` in debug.

That is the exact mechanism the "Per-frame vertex cap" defect text named —
*"`sg_append_buffer` accumulates across flushes within a frame"* — and
`tests/PENDING.md debug-abort:vertex-cap` was deleted on the strength of a **single-bracket**
re-run. The defect is not dead; it moved up a layer.

Two more per-sokol-frame resources are re-armed per bracket by the same function:
`s_atlasUpdated`, which guards sokol's one-`sg_update_image`-per-image-per-frame rule (a hard
`SOKOL_ASSERT`), and `s_drawCallCount` / `s_uploadCount`, so after a two-bracket frame the
counters describe only the last bracket.

And when growth *does* fire in the second bracket, `ensureVertexBuffer` destroys and re-creates
`s_vbuf` while the first bracket's already-encoded draws still reference it: benign on D3D11's
immediate context, a use-after-free on Metal and WebGPU. That is guardrail 9.

### B3 — an exit criterion reported as met is not met, and the record does not say so

*"No `sg_*` call happens between the start and the end of the tree walk — assertable, because
the stream is the walk's only output."*

It is not. `render.ms` `acquireTarget` → `allocRenderTarget` → `sg_make_image` + `voidMakeView`
runs inside `draw()`, and a fontstash atlas resize inside text layout runs `fons_resize` →
`fons_create` → `sg_make_image` mid-walk. `draw.ms` half-admits it — "the only sokol calls left
here are the ones that are not drawing — creating a render target, opening a pass — and those
are the host's, not the walk's" — but creating a *filter* target is the walk's.

The P1 Measure table has no row for this criterion, so it reads as met.

### B4 — Glow and DropShadow still apply the group alpha twice

Found by the defect pass, confirmed by reading. `drawFiltered` computes `na = a * n.alpha` and
then calls `drawContent(n, na, vw, vh)` — and `drawContent` opens with `const na = a * n.alpha`
again. The sharp original therefore draws at `a · alpha²`.

This is the defect the commit message and the `drawFiltered` docstring claim to have closed
("alpha is applied once… before, a group at 0.5 came out at 0.25"). It **was** fixed on the
Blur branch, which returns early, and left standing on the Glow/DropShadow branch.

**The phase's own golden set is arranged so that it cannot catch this.** `filter/glow` and
`filter/dropShadow` use a host at alpha 1; `filter/groupOpacity` — the scene that was read
pixel by pixel against two models — uses `blurFilter(0.0)`, which is the branch that was
already right. A fix without a scene at alpha ≠ 1 on the Glow branch would be worth nothing.

Same site, second half: the sharp original is drawn by a **second walk of the subtree into the
swapchain** rather than by compositing the target that already holds it, so the "composites
once" property proved for Blur is false for Glow and DropShadow, and the docstring's "one
walk, one sync" is false for them too.

---

## Further defects to fix with the blockers

| | |
|---|---|
| **D1** | Filter composites and blur downsamples inherit `curSampler`/`curEffect` from an unrelated sibling. `endTarget` restores what was current when `beginTarget` ran, and `drawFiltered` emits its composite with no `setSampler`, and on the Blur branch no `setEffect`. A grayscale sibling therefore tints the next node's blur, and `defaultSmooth = false` point-samples every downsample step — which degenerates guardrail 3's kernel. `void2dBlur` hardcodes the linear-clamp sampler for its tap pass for exactly this reason; the blit does not. |
| **D2** | A mid-frame glyph-atlas resize corrupts every label laid out before it. `fonsExpandAtlas` changes the normalised texture size, so quads emitted before the expand carry old-atlas UVs, while `emitNode` resolves `fontView()` at **emit** time — always the newest atlas. The retired-atlas list defers destruction to protect commands that bind the old view, and no label command ever does; it guards a case that cannot arise and misses the one that does. Worse, the straddling label records `lastAtlasGen` *after* `buildGlyphMesh`, so it is never re-laid-out. This is the scene `regress/atlasFull` is, and its closure was claimed on "10 runs, 1 output" — deterministic is not correct. |
| **D3** | `applyScissor` multiplies by `s_dpiScale` unconditionally, but inside a target pass the viewport is `rtW/rtH`, computed in *logical* units and handed to `allocRenderTarget` as a pixel size. A Mask inside a filtered subtree at DPI 1.5 therefore scissors 1.5× its zone — and the same root cause means a filtered subtree renders at 1/1.5 resolution and is upscaled, against the P1 exit line about DPI 1.25/1.5. No golden covers it: all five filter rows are at dpi 1.0. |
| **D4** | A `Draw` following a `CMD_KIND_BLUR` in the same pass would skip its `sg_apply_pipeline`, because the Blur branch does not clear `lastPipeline`/`paramsValid`/`fxValid`/`scissorApplied` the way the target branches do. Masked today only because the blur block is always `TargetBegin, Blur, TargetEnd` on its own. |
| **D5** | `snapshot.ms` depends on a global no test resets: `sceneSmooth` is set only by `Scene.presentAt`. `breaks.txt` records `sampler:2`/`sampler:3`, which shift to 0/1 if any test in the same process renders a scene with `defaultSmooth = false`. `record()` should set it. |
| **D6** | `BreakReason.Capacity` is produced by no emitter, and the only thing that names it is a test asserting its name. |
| **D7** | `golden.sh capture()` still decides purely from a printed line — the runner's exit status is discarded with `|| true` despite the comment saying it is used, and nothing checks that the PNG was written. |
| **D8** | Per-draw cost: `sg_query_features()` and a 16-entry `voidIsRenderTargetView` scan run **twice** for every Draw — 40 000 scans per frame on the bench whose `present` the phase reports as not met. Both are frame-invariant. |

---

## What the reviewers checked and found sound

Recorded because a review that only lists faults is not a measurement either.

- **The `draws ≤ 253` argument is correct, not an excuse.** The design reviewer went looking
  for one: 126 × 2 + 1 = 253 is the *defective* renderer's number, the bench alternates a card
  and a label per node, so 10 000 labels is 20 000 binds and a display list cannot collapse
  what it faithfully records. The reviewer singled out that P2's own Measure anchor was
  corrected from "253 → ≤ 4" to "20 000 → ≤ 4" so P2 cannot inherit a number it never had.
- **The guardrail-8 millisecond claim** is backed by an interleaved same-box A/B against the
  parent commit, and the warn factor was not raised to fit a noisy reading.
- **`filter/groupOpacity`** read pixel by pixel against both a double-blend and a
  single-composite prediction, matching the latter to within 1/255.
- **The blur kernel is one implementation** serving both the node filter and the manual
  helper — "two would drift".
- **`void2dGrowthTarget` is clean** and its T1 boundary test is real, including the
  drop-past-cap, which is the only way a 192 MB cap is ever exercised.
- **No compiler workaround hides a bug.** The two "on this compiler" notes are documented
  language limits, not defects, and both carry their consequence.
- **The `addChild` fix was the right thing to do out of scope.**
- **PENDING discipline held on the hardest case**: the three T1 rows were deleted only after
  the assertion existed, not before.

## The line worth keeping

> Make every gated number come from a site that can move. P2's entire thesis is a number going
> down; a number that can only go down is not evidence.

## Follow-ups the design pass carried, to be handled with the fix or assigned

| id | Follow-up | Phase |
|---|---|---|
| P1-a | `VOID2D.md` still says the three T1 rows are open; `PENDING.md` says deleted. Reconcile | P1 |
| P1-b | `docs/HEAPS.md:323-324` still lists `smooth`/`tileWrap` and filter semantics as missing | P1 |
| P1-c | 37 → 45 goldens everywhere: `TESTING.md:162, :267, :290`, `VOID2D.md` guardrail 9 | P1 |
| P1-d | Two PENDING rows still stamped P1: `backend:gles3-desktop`, `legacy:tests/layout.test.ms` | P1 |
| P1-e | P0's F2 (DPI into `Scene`), F3 (counter snapshot per golden), F13 (≤100 columns) — do them or record them as deferred with a phase | P1 |
| P1-f | Gate `uploadBytes`; wire `void2dAtlasImagesAlive()` into the bench and the baseline; delete or rename `instanceBufferBytes()` | P1 |
| P1-g | `end2d()` should flush targets or assert `targetCommandCount() == 0` — a forgotten `flushTargets()` is silent today | P1 |
| P2-a | T1 scenes for `break:view` and `break:effect` (neither needs a GPU); remove or produce `BreakReason.Capacity`; add TESTING.md's "every break reason is reachable from an emitter" cross-check | P2 |
| P2-b | Document the `srcPremult` carve-out: the premultiply correction is disabled by any colorAdd or colour matrix — right for the silhouette, wrong for an unrelated matrix on a filtered subtree | P2 |
| P2-c | State the 192 MB cap's reason against GPUI's 256 MiB; rename "instance" to "vertex" in P1's Lands bullet until P2 makes it true | P2 |
| P2-d | Six dead imports in `draw.ms`; the stale `regressAtlasFull` and `releaseRetiredAtlases` comments; `startCommand` zeroing `CMD_EFFECT` to 0 rather than `NO_EFFECT` | P2 |

**P2 does not start and nothing lands until the blockers are fixed and the phase is
re-reviewed.**

---

## Re-review after the send-back: **SHIP WITH FOLLOW-UPS**

A third fresh reviewer, which wrote neither the code nor the first two reviews, was given the
charge sheet above and asked whether each item was fixed or merely moved. It ran T0 and the
golden self-check and **re-captured 13 of the 48 goldens** rather than trusting the gate log.

### The four blockers

| | |
|---|---|
| **B1** | **Fixed, and it can move.** `buffersAlive` is made-minus-freed at the real `sg_make_buffer` / `sg_destroy_buffer` sites. The reviewer went further than the fix claimed and cross-checked `uploadBytes` against the vertex counts — ui `293 340 × 32 = 9 386 880`, sprites `60 000 × 32 = 1 920 000` — confirming those rows are readings and not typed numbers. |
| **B2** | **Fixed, all four sub-claims**, and the reviewer traced the new retirement path for safety: bindings are re-applied on every Draw, the first bracket's draws were already submitted against the old buffer, and the drain runs after `sg_commit`, which is correct for Metal and WebGPU too. |
| **B3** | **Restated, which the reviewer called the right answer** — with the carve-out stated in the exit table and in the Known-defects line — but noted the T1 test asserting it can only record scenes with no filter and no text, which are the two sites that create images. The criterion is asserted where it was never in doubt. |
| **B4** | **Fixed and measured.** The reviewer recomputed both models independently and got the same bytes: twice-applied (75.9, 68.2, 45.3) → **(76, 68, 45)**, once-applied (131.3, 113.5, 59.9) → **(131, 113, 60)**. It also checked for the use-after-free that compositing `rt` after the blur chain invites, and found `acquireTarget` marks `rt` busy for the whole frame so `blurTargetPooled` can never recycle it. |

### What the re-review found that the first pass had not

- **D3 was only half fixed, and the unfixed half was unrecorded.** The scissor scaling is real
  and `filter/maskAtDpi150` discriminates hard. But the same root cause has a second
  consequence: `render.ms` sizes a filter target from bounds in **logical** units and hands
  that to `allocRenderTarget` as a pixel size, so at DPI 1.5 a filtered subtree renders at
  1/1.5 resolution and is upscaled. Untouched, in no doc and no row — **and the new golden is
  at dpi 1.5, so it now freezes that softness as correct.** It has a row of its own now
  (`filter-target-sized-in-logical-units`), which says explicitly that when the target is
  sized in device pixels that golden moves, and the move is the fix landing.
- **D5 was partially fixed.** `setSceneSmooth(true)` runs *after* `begin2d`, and `resetList()`
  inside `begin2d` has already computed `curSampler` from the previous value — so the first
  node still emits a spurious `break:sampler`. Latent, and exactly the process-history
  dependency D5 named.
- **D8's commit subject overclaims.** `sg_query_features()` was hoisted; the 16-entry view scan
  went from two per draw to one and **cannot** be hoisted, because it depends on the draw's
  view. The in-code comment says "one lookup, not two" and is right; the subject line says
  "two frame-invariant queries leave the draw loop" and is not. `ui.present.ms` was also not
  re-measured afterwards.
- **A comment of mine is wrong.** `blitTarget`'s note claims a grayscale sibling could tint a
  downsample; `beginTarget` already resets `curEffect`, so only the sampler half of that was
  ever possible. The fix is right; the reason given for half of it is not.
- **The paper class recurred in the very commit charged with cleaning it.** `PENDING.md` still
  said `buffersAlive` 3 while two other files said 2; `TESTING.md`'s tier table was updated to
  a P1 number under a header reading "State after P0" while T0 stayed at 431 and T4 at "ten
  counters"; the four new PENDING rows were filed under **Image budgets**, whose prose reads
  "None."; and `VOID2D.md` guardrail 9 had nested bold that renders wrong. P0's design review
  logged this same class as **G2**. One phase later, same table.
- **F13's number was not reproducible.** The row said "31 in P1's own files"; the reviewer
  counted 39 and the row named no file set and no command — which is P0's own **F4** complaint
  answered there and not here.

### Closed before this record was, with the re-review's numbering

**F-1** `PENDING.md` buffersAlive 3 → 2 · **F-2** the tier table's header and its T0 and T4 rows
now agree with what the gate prints (579 tests over 35 files; nine gated counters) · **F-3** the
four rows moved into a headed section with the right column count · **F-4** the nested bold ·
**F-6** D3's unfixed half has its row, and that row says the dpi-1.5 golden currently freezes the
defect · **F-17** the line-length row now carries the command that produces its numbers —
`awk 'length > 100' $(git ls-files '*.ms') | wc -l`, which gives **204** repo-wide and **79**
over the ten files P1 wrote or rewrote, correcting the 31 that was in the record.

**F-7**, the thing the reviewer said it trusted least: forgetting `void2dFrameEnd` used to make
the glyph atlas **silently** stop uploading before it made anything fail loudly. The batcher now
counts brackets since the last frame end and complains once past sixteen, naming the call and
what breaks without it. Proven by removing `frameEnd()` from `Scene.presentAt` for one run — the
complaint fired once — and restoring it — no complaint.

**F-5**, disclosed rather than fixed: **P1-f is two thirds done.** `uploadBytes` and
`atlasImages` are gated; `instanceBufferBytes()` is still named for an instance buffer that does
not exist and still returns `s_vbufBytes` (**F-15**, P2, with P2-c). **P1-g landed as a
`console.log`, not the assert that was asked for** — a forgotten `flushTargets()` now says so
instead of failing, which is weaker than the follow-up's wording.

### Carried into P2

| id | Follow-up |
|---|---|
| F-8 | Size filter targets in device pixels; `filter/maskAtDpi150` moves when it lands |
| F-9 | `setSceneSmooth` before `begin2d`, in `record()` and in `presentAt` |
| F-10 | `renderTargetsAlive()` beside `atlasImagesAlive()`, gated — nothing counts the 16-slot filter pool against sokol's 128 |
| F-11 | `VOID2D_MAX_RETIRED_BUFFERS` overflow falls back to the immediate destroy the list exists to prevent, silently |
| F-12 | A `golden.sh --self-check` case for "said CAPTURED and wrote no png" |
| F-13 | Correct the `blitTarget` comment |
| F-14 | ~~Re-measure `ui.present.ms` after D8~~ — **done 2026-09-21**, as P2's first step, and it found more than it was asked for: *both* millisecond baselines were unreproducible by their own commit's binary on a box proven quiet (10.8% CPU). Interleaved A/B `da36060` vs `817f2c8`: ui 19.95 vs 19.86, sprites 2.51 vs 2.48 — guardrail 8 holds, and 17.8 / 1.63 were simply wrong rather than stale-because-busy. Baselines re-taken to 19.9 / 2.5 with `warnFactor` untouched; the gate's permanent `WARN sprites.present.ms` is gone. P2's Measure line carried two targets derived from the phantom numbers and both were corrected — `benchSprites ≤ 1.7 ms` would have failed this phase on its first run for a reason with nothing to do with this phase |
| F-15 | `instanceBufferBytes()` → `vertexBufferBytes()` |
| F-16 | State that a glyph first needed in a second bracket is one frame late, now that `s_atlasUpdated` is per frame |
| F-17 | *(done above)* |
| P2-a..d | The design pass's own list, unchanged |

### The one thing the re-review still would not trust

> the `void2dFrameEnd` contract … it is called from exactly one function in the whole tree, and
> forgetting it makes the font atlas stop updating **silently** before it makes every frame drop
> loudly. Every other mistake in this phase now fails at the site of the mistake — this one fails
> three layers away, in text that renders from a stale atlas.

F-7 answers the *silence*, not the *contract*: the call is still one a host can omit. Folding it
into `src/sokol/gpu.ms commit()` would make it unforgettable and is the first thing P2 does if it
is not done sooner.

**Closed at `46d939b`, before P2 opened**, and one level lower than the line above proposed.
`src/sokol/gpu.ms` cannot call into void2d: `scene.ms:9` already imports `commit` from it, so the
fold would be a module cycle and a layering inversion — the sokol layer would depend on a layer
above it. The hook goes in the C bridge instead, where `batcher.c` already includes `bridge.h`:
`voidCommit` fires a function pointer that defaults to null, and `void2dSetup` registers
`void2dFrameEnd` into it. That ties the reset to the event that causes it — sokol rewinds a
buffer's append cursor at `sg_commit` — rather than to a caller's memory. `scene.ms` no longer
calls `frameEnd()` at all, and the export stays only so a test can close a frame it never
committed.

Shown failing before it was shown passing, as the class of fix requires. With the registration
commented out and everything else identical, `out/benchUi.exe` printed
`void2d: 17 brackets since the last void2dFrameEnd` and then dropped **every** frame —
`frame needs 206 511 360 bytes of geometry, cap is 201 326 592` — because the per-frame append
budget never rearmed. With it restored, the same binary printed all nine counters at their
`tests/bench/baseline.json` values and the full gate read `48 pass, 0 pending, 0 fail of 48`.

**The limit is now closed.** This audit found that `voidCommit` was still not the only
`sg_commit` path: `renderer.endFrame` reached the duplicate `gpu3dCommit` wrapper. The wrapper
and its C declaration are gone; void3d imports the shared bridge commit. The permanent mixed
capture draws 3D and void2d in one pass, commits once, then starts a second frame and requires
the captures to match with a fresh one-draw void2d counter each time.

### Two things about the evidence itself, recorded because they qualify it

The reviewer verified 13 of the 48 goldens by running them; the rest rest on a gate log that is
gitignored. And `harness/mustFail` is counted among the 48 and passes **by differing** — which is
its job, and worth saying out loud whenever the number 48 is used.

### Verdict

**SHIP WITH FOLLOW-UPS.** P1 is done. P2 may begin, and the phase may land.

---

## P2 design review: **SEND BACK**

A fresh reviewer that wrote none of P2 read the phase diff, roadmap, guardrails and test plan.
It accepted the one-draw UI stream, unified instance layout, sprite/UI separation, filter-target
repair, resource counters and buffer-retirement fix, but refused the phase on seven findings:

| id | Finding | Resolution before re-review |
|---|---|---|
| P2-R1 | CPU box snapping and shader AA ignored the active target's DPI | `currentRenderScale()` now follows the target stack; CPU edges/strokes round in device space and `ui_params.viewport.w` carries the same scale into AA. T1 pins swapchain/target restoration and the DPI goldens moved |
| P2-R2 | A styled Rect with a colour effect silently became a flat square quad | The combination now reports a named rejection and emits no lossy fallback. T1 pins zero UI instances, vertices and draws; `ui-box-color-effect` assigns full unified-shader support to P6 |
| P2-R3 | The fractional-split test compared one expression with itself | It now snaps two independently positioned adjacent boxes and checks both the shared edge and the rounded outer extent at all three DPIs |
| P2-R4 | The one-instance card and rotated Mask were separate scenes | `prim/cardOneInstance` now puts the styled card inside the 37-degree Mask, keeps rounded corners visible, crosses the clip with its shadow, and remains one draw/instance |
| P2-R5 | The Measure text called 20 000 × 108 B the measured stream | Corrected to the gated **48 890 instances / 5 280 120 B**; 20 000 remains the node count |
| P2-R6 | Guardrail 9 still reported 56 D3D11 scenes | Corrected to the current **67 / 67** suite and dated to the P2 review gate |
| P2-R7 | Tracked docs disagreed on ownership of the legacy Yoga tests | Both now name compiler card `2026-09-22-imported-interface-literal-reachability.md`, the parked standalone file and compiler ownership |

The same pass called out CODE-STYLE review discipline. P2's new Bayer dispatch is now a `match`;
the repository-wide 278-line length debt remains measured and assigned to P6. Its reference to
counted loops is not a §14 violation: §14 forbids a counted `while`, while the changed code uses
`for`. No compiler workaround was introduced; the imported-interface failure remains parked at
the compiler card.

---

## P2 re-review: **SEND BACK**

A second fresh reviewer verified all seven first-pass findings as closed, then found three
different omissions inside the adopted GPUI snapping row. This is not the stride-risk fallback
case in P2: splitting the 108-byte instance layout would change none of these device-space
rules. The response was to make each rule explicit at the layer that owns it:

| id | Finding | Resolution before second re-review |
|---|---|---|
| P2-R8 | sokol truncated fractional mask scissor arguments independently and could move the far edge inward | The replay now floors the near device edge, ceils the far edge, clamps that rectangle to the target, and passes only integer-valued floats to sokol. T0 calls the same C helpers at fractional and negative edges |
| P2-R9 | A shadowed axis-aligned box snapped the inflated shadow quad, so a fractional margin moved the reconstructed fill edge off-grid | The visible box snaps first; the shadow offset snaps separately; only then does the margin inflate the quad. T1 reconstructs both visible x edges from the recorded instance and requires device integers |
| P2-R10 | A rotated positive border could remain thinner than one device pixel | The UI vertex shader now mirrors `dilateStroke`: per local axis, zero stays zero and a positive box border is at least one physical pixel. T0 pins the arithmetic and `prim/perSideBorders` carries a rotated 0.2-unit side at DPI 1.25 |

The re-review also found two new counted `while` loops in P2-touched gradient/texture
triangulation despite CODE-STYLE §14. They are counted `for` loops now. The remaining
non-uniform-SDF approximation was already disclosed in `VOID2D.md`; `sdf-non-uniform-bound`
now assigns its independent numerical bound to P6 instead of pretending the old pixel golden
proves one.

---

## P2 final re-review: **SEND BACK**

The fresh final reviewer verified R1-R10 closed, then found one bounds-design omission with two
observable failures: the emitter knew the analytic shadow quad, but culling and filter-target
sizing still knew only the fill box. This is unrelated to P2's stride fallback. The repair removes
the split ownership rather than adding two exceptions:

| id | Finding | Resolution before final review |
|---|---|---|
| P2-R11 | A box wholly outside a viewport or active Mask was dropped even when its outset shadow reached the visible area | `boxRenderBounds` now computes the snapped box and outset-shadow quad once; both emission and viewport/Mask culling consume it. T1 places the fill beyond the viewport and requires the shadow instance |
| P2-R12 | A node filter sized its render target from the fill box and clipped an analytic BoxStyle shadow before applying the filter | Public `getBounds` consumes the same rendered bounds, so `drawFiltered` allocates for the analytic shadow before adding its own radius. T0 pins the exact outset bound and `filter/blur` combines the two mechanisms in a D3D11 golden |

Inset shadows remain fill-bounded. The combined golden's extra UI pipeline run changes only
`filter/blur` from five to six draws; its five pooled render targets remain unchanged.

---

## P2 ship review: **SHIP WITH FOLLOW-UPS**

A fourth fresh reviewer read the repaired live tree and all three SEND BACK records. It found no
P2 blocker: R1-R12 are closed, and the remaining work is already named under P3-P6 or the
compiler card. The final `sh scripts/gate.sh --web` ran **708 / 708** tests, **67 / 67** D3D11
goldens, three coverage oracles, twelve loud skips and zero failures; the demo and mixed 3D/2D
frame ran, both web backends built, and WebGL2 drew the demo headlessly.

| Question | Decision and evidence |
|---|---|
| 1. Exit criteria | SHIP: the UI bench is one draw, the 37-degree masked card is one instance, DPI/split/zero-border behavior is pinned, and the sprite-only path remains 64 B with no SDF mode |
| 2. Measurements | The six-pair A/B remains UI **21.36 → 12.13 ms** and sprites **2.11 → 1.77 ms**; the gate owns one UI draw, **48 890** instances and **5 280 120 B** uploaded |
| 3. Guardrails 1-9 | Preserved: side tables, retained filter targets, analytic AA without MSAA, the narrow sprite path and the honest **1 / 7** measured-backend conformance status |
| 4. GPUI dispositions | Display-list batching, local-space SDF, clipping, snapping, gradients and image modes keep the accepted Take/Take-adapted choices; no W/P exclusion moved |
| 5. h2d spirit | Retained painter order, S·R·T transforms, Mask/filter nodes, bounds, Tile offsets and pivots remain h2d-shaped; unsupported styled colour effects fail loudly |
| 6. Defects | The rotated-Mask, active-clip, pivot, gradient and batching defects plus R1-R12 are fixed at their owner. R11/R12 now share `boxRenderBounds` instead of parallel exceptions |
| 7. Test tiers | T0 owns arithmetic and bounds, T1 owns streams and negative reachability, T2 owns pixels and counters, T3 owns independent coverage, and T4 owns deterministic budgets |
| 8. Compiler discipline | The imported `FlexStyle` TypeInfo failure remains parked at `2026-09-22-imported-interface-literal-reachability.md`; no workaround entered void |
| 9. CODE-STYLE §14 | P2 Bayer dispatch is a `match`, its counted loops are `for`, and the measured **215-line / 31-file** repository debt plus non-uniform-SDF bound remain assigned to P6 |
| 10. Refusal to merge | None. Emission, viewport/Mask culling, public bounds, filter allocation and outset/inset behavior now consume one rendered-bounds contract |

Follow-ups are not P2 escape hatches: P3 owns atlas/text metrics and the first multi-backend
conformance run; P4 owns editor text and UCD; P5 owns retained ranges, Mask scrolling and the
h2d oracle; P6 owns styled-box colour effects, the non-uniform-SDF bound, line-length hardening
and per-module wasm budgets.

---

# P3 — The glyph layer

The phase diff is `2fe84d3..333b70c`, steps 1-8; steps 1-3 reached `main` mid-phase as `2936e0b`.
The defect pass was `/code-review high` in Claude Code, verified finding by finding in the main
session. The design pass was a fresh Claude subagent that had written none of P3.

## Defect pass — `/code-review high`

Ten findings; eight confirmed and fixed, each in its own commit. `sh scripts/gate.sh` was GREEN
after them: 859 tests, D3D11 69 / 69, no golden moved.

| Finding | Resolution |
|---|---|
| The empty line after a trailing newline had `byteStart` 0, so a caret or click there jumped to the start of the text | `efa0c7c`: it starts at the text's byte length; T0 pins `byteForX` and `xForByte` on it |
| `splitText` sliced codepoint indices out of a UTF-16 `slice`, so an astral character shifted every later line | `329dab9`: slices each line's byte range; T0 wraps text holding an emoji |
| Label bounds had become line boxes only, so synthetic italic, negative bearings or a taller fallback lost their ink to filter targets and culling | `cc00e7d`: bounds are line boxes ∪ glyph ink boxes at the layout size; T1 fails without the union |
| A label placed twice in one frame released its tiles mid-frame; at 16 pages another label could reclaim that page while this frame's quads still sampled it | `5a2e85e`: a page drawn from in the current frame is never reclaimed. The frame serial comes from `void2dFrameEnd`, `begin2d` hands it to the atlas, `emitLabel` marks each page it draws from. T0 pins the fence, T1 the wiring |
| `glyph.c` (now `src/void2d/glyph/pages.ms`) handed out unbounded page handles while the GPU side keeps 64 views and returned view 0 past them | `7721356`: one shared cap, `VOID2D_MAX_GLYPH_PAGES`; a page past it is refused with an error and the atlas reports `Full` |
| An atlas refusal was reported once per process, and then glyphs vanished silently | `a241496`: every placement that loses glyphs reports how many and why |
| `sizeAdjust` divided by a fallback's line height with no zero guard | `9674309`: a face without a line height is reported and keeps the primary size |
| A comment carried narrative | `0e4607b`: trimmed to its one hazard |
| Kept: a glyph rasterized into a page an earlier bracket already uploaded is one frame late | Already `tests/PENDING.md glyph-page-second-upload`: sokol allows one `sg_update_image` per image per frame |
| Kept: 64 page views scanned per draw command, a synthetic outline parsed twice per rasterization | No steady-state cost: rasterizations are 0 and the UI bench is one draw |

## Design pass: **SEND BACK** — three defects in the record, none in the code

The reviewer found no code it would refuse to merge. It refused the phase on three record
defects, the pattern P1-B3 and P2-R6 were sent back for.

| id | Finding | Resolution before re-review |
|---|---|---|
| P3-R1 | The exit's five-backend conformance run was not met (2 of 7 surfaces), and the record did not say so: guardrail 9 still read "67/67 at P2 … the full five-backend run is P3", TESTING.md still said 67, and five `backend:*` rows still named P3, so closing P3 would orphan them | `39097c2`: "Measured at P3 step 8" states both unmet halves (2 of 7 backends; the Zed capture owed by the human). Guardrail 9 reads 69 / 69 plus WebGL2 65 / 69. GLES3 desktop and WebGPU move into P6's Lands and Exit; Metal and Android wait on the human's hardware. `ae04731` makes the web run print its renderer, `ANGLE (NVIDIA, NVIDIA GeForce RTX 5090 ... Direct3D11 vs_5_0 ps_5_0, D3D11)`: the WebGL2 number is the GLSL ES path and GL's conventions on the same GPU and driver, not a second driver, and the record says so. All seven `text/` scenes are byte-identical there |
| P3-R2 | Step 8 decided the rasterizer, but colour emoji and explicit-versus-fallback presentation still "wait on step 8's decision" and no phase owns them. P3's Lands promised both, and P6 takes emoji "only if P3's captures asked" | `d32839a`, on the human's decision: colour emoji is a P6 compile-time module (guardrail 6) that reads CBDT/sbix strikes through `stb_image` and COLRv0 layers into P3's RGBA pages, with presentation and deferred faces beside it (PENDING `font-colour-emoji`). Whole-grapheme selection goes to P4's Lands (`font-grapheme-selection`), and `glyph-page-second-upload` to P5's with F7's fix direction |
| P3-R3 | The `present` debt, UI +1.4 to +1.8 ms, lived only in P3's text. P5's Measure said only "must not regress", so P5 would inherit the gap as its baseline. The reviewer judged P5 the right owner: its retained ranges remove the per-label re-emission that carries the cost | `155603e`: P5's Measure requires UI `present` at or below the pre-P3 control `8a473f3` under `scripts/bench-ab.sh`, on a box checked quiet |

Recorded with the send-back: `7552dc2` writes down two divergences from GPUI that were not
written — the interim bitmap transformed regime (the SDF regime is P6's) and the refusal of a
glyph larger than a page, where GPUI gives it its own texture — and marks the atlas page kinds
and the rasterizer resolved. `572d863` closes "text lines centred on fractional pixels" in Known
defects and states that wrapping breaks at U+0020 only. `a33ec36` gives a Label dropped without
`dispose` a PENDING row owned by P5.

### Follow-ups the design pass carried

| id | Follow-up | Owner |
|---|---|---|
| F1 | `placeLabel` marks a placement valid even when glyphs were refused, so a static label loses them for good once the atlas pressure passes | P4 |
| F2 | Every layout call, `calcTextWidth` and `splitText` included, recomputes the face's decoration metrics from 95 glyph lookups, and `textWidth()` / `textHeight()` copy the whole layout. Cache heights per face and gate a measure call in T4 before the host's Yoga measure binds to it | P4 |
| F3 | Filter targets open at an unsnapped `xMin`, so pixel-exact text inside a filter at DPI 1.25 or 1.5 is resampled. Snap the target and add `text/filteredDpi125` | P4 |
| F4 | `\r` and tab draw `.notdef` and probe every fallback face; wrapping follows GPUI's break rule; `align` is centred about the origin, where h2d centres inside `maxWidth` | P4 |
| F5 | The two undocumented GPUI divergences, the interim bitmap transformed regime and the oversized-glyph refusal | closed in `7552dc2` |
| F6 | A Label dropped without `dispose` pins its page: PENDING `label-dispose-pins-page` | P5 |
| F7 | Fix direction for `glyph-page-second-upload`: never place new tiles on, or reclaim, a page already uploaded this frame; C knows `s_pageUploaded` | P5 |
| F8 | Pins for `7721356`, `a241496` and `9674309`. The first cannot run in the shared test process, since exhausting the process-wide page table starves every later test; it needs a standalone T0 entry | P4 |
| F9 | CODE-STYLE §14: `NO_FONT` and `-1` returns in place of `Result`, struct-first free functions, an atlas page index and a C page handle that are both bare `int32`, module data as `T[]`, 30 new lines over 100 columns, stale fontstash comments in the harness | P4, before the host binds |
| F10 | Both A/B arms read about 2.2× P2's absolute UI milliseconds at 25-33 % load: re-take `8a473f3` against the head on a quiet box before any P4 change, and file a compiler perf card if the shift follows msc 0.2.53 → 0.2.55. Then a perf card, or a stated DRC reason, for the "reference counting in the generated C" behind the `present` gap | re-take: start of P4 (P4 Measure); the card: P5 |
| F11 | Zero-area tiles are cached with no page and never reclaimed (P6). The line box uses only the primary face's ascent and descent, which P4's caret, selection and IME geometry would inherit (P4 Lands) | P6 / P4 |
| F12 | The T5 look beside Zed at 13 px, 1× and 1.5× | the human, before P4's editor exit |

### What the reviewer checked and found sound

T0 859 / 859 and both font oracles (56 / 56, 268 / 268) re-run. The GPOS reader, the gamma and
contrast table, the port of `FT_Outline_EmboldenXY` and the CSS weight order match their sources.
Every pixel-exact glyph origin is an integer, and a whole-pixel move rasterizes nothing. The
reclaim fence's serial advances only in `void2dFrameEnd`, so every bracket of a frame shares it.
The four WebGL2 failures are all mesh-path scenes, owned by P6's fringe rewrite. No compiler
workaround is hidden: the `uint64` Map lookup was parked on its card and unparked after the
recompiler fix landed.

## P3 re-review: **SEND BACK** — the fixes overstated two things and missed residue

A second fresh reviewer verified R1, R2 and R3 closed at every site the first pass named, and
again found nothing in the code. It sent the phase back on three record defects. Two of them
came from the fixes themselves.

| id | Finding | Resolution before the third pass |
|---|---|---|
| P3-B1 | `7552dc2` put "resolved" in front of the rasterizer line and left its last sentence, "Decided from captures beside Zed", a false past-tense claim about the capture R1 declares owed. The same fix and P6's emoji bullet spoke of "the RGBA pages P3 reserved", but only R8 glyph pages exist (`batcher.c` makes one page format) | `9f89d3d`: the rasterizer was decided by the FreeType experiment and its wasm cost, and the Zed look is owed. The RGBA page kind is decided and not built, and P6's emoji module builds it: the format, its view and a colour draw path |
| P3-B2 | R1's stale counts survived in TESTING.md's tier table ("State after P2", 708 tests, 67 scenes, six backends SKIP), its golden-size paragraph (67 goldens, 1 328 179 B) and PENDING's "checked on one backend" | `a667c16`, re-measured: 859 tests over 55 files; 69 goldens, **1 394 175 B**, of which 748 008 B are the 65 scenes and 646 167 B the four demo frames; 18 counters per bench scene. PENDING says two backends. `9f89d3d` also updates VOID2D's two present-tense golden counts |
| P3-B3 | Two PENDING rows named an owner whose Lands and Exit do not carry the work: `label-dispose-pins-page` (P5) and the Metal and Android backend rows (P6) | `9f89d3d`: P5's Lands release a Label's glyph tiles when it leaves the scene, on h2d's `onAdd`/`onRemove` allocation, with a T1 assertion. P6's Exit makes Metal and Android either report a pass rate from the human's hardware or stay a SKIP that names the missing run |

It also moved three follow-ups and found new record items for the P3 close. All of them are in
`9f89d3d`, `a667c16` and `f112d61`:
- **The follow-up table is corrected above.** F10's quiet-box re-take moves to the start of P4, because P4's `present` becomes P5's baseline. F11's line-box half moves to P4. F5 is closed.
- **F2 and F9 clash with P3's Unblocks**, which hands the Neon host its Yoga measure callback now. Unblocks now says the measure cost and the font API's shape move in P4.
- **Deferred faces** serve the lazy CJK families too, so they belong in the default glyph layer rather than in the emoji module. P6's Exit tests them with the module on or off.
- **P4's Tests** name whole-grapheme selection as a T1 assertion.
- **Reference docs:** GHOSTTY.md's variable-axes row, MAKEPAD.md's four-plane row (declined at step 8) and its emoji size buckets (now in P6's emoji bullet), and HEAPS.md's "P3 in progress".
- **TESTING.md:** its scene table gains `text/fontStyles`, and its cadence says WebGL2 runs with `--web`.

The phase rule on two consecutive send-backs does not apply. Neither pass found a design fault;
both found the record behind the code. The lesson is procedural: a count or an owner that moves
is swept across every tracked doc in the same commit, not only at the sites a reviewer named.

## P3 ship review: **SHIP WITH FOLLOW-UPS**

A third fresh reviewer checked B1-B3 at `ed4de3c`, file by file, against the disk. The golden
count and bytes, the tier table and the gate logs of `682966f` all match. It found nothing in the
code it would refuse. `sh scripts/gate.sh --web` was GREEN at `682966f`, and everything after it
is docs only: 859 tests over 55 files, D3D11 69 / 69, WebGL2 65 / 69 with the four listed
structural failures and all seven `text/` scenes byte-identical, through
`ANGLE (NVIDIA ... Direct3D11 ...)`. Both web backends built, at 761 810 B and 667 012 B.

| Question | Decision and evidence |
|---|---|
| 1. Exit criteria | Met and gated: `text/` byte-identical at DPI 1.0, 1.25 and 1.5; 0 rasterizations in the steady state; 2 pages after the zoom sweep; `textWidth` and per-glyph x from the painted layout; fallback with cached misses. **Two halves unmet and declared, each with an owner:** the Zed look (the human, before P4's exit) and the five-backend run, 2 of 7 (GLES3 desktop and WebGPU in P6's Lands and Exit; Metal and Android in P6's Exit, on the human's hardware) |
| 2. Measurements | Every count in the tracked docs matches the `682966f` logs. The wasm delta after the fixes is +30 169 / +30 046 B. The `present` A/B was taken at step 8, and P4 re-takes it first on a quiet box (F10) |
| 3. Guardrails 1-9 | None violated. Guardrail 9 is two measured surfaces, and the record says that WebGL2 runs through ANGLE on the same GPU. Guardrail 6 carries colour emoji as a P6 module. Guardrail 8 holds: sprites 4.93 → 4.93 ms |
| 4. GPUI fidelity | Float unhinted layout, four x-variants, the key, 1:1 sprites and the gamma and contrast table are GPUI's. The interim bitmap transformed regime and the oversized-glyph refusal are written down in VOID2D.md and GPUI.md |
| 5. h2d spirit | `textWidth`, `calcTextWidth`, `splitText`, `maxWidth`, `letterSpacing` and `lineSpacing` in px are h2d's. What is foreign is carried to P4 (F4, F9) |
| 6. Known defects | Closed at their owner, including fractional baselines. Atlas-full is closed as a class, and the refusal is now loud per placement |
| 7. Test tiers | Right tiers. The weak and missing pins are F8, and the gate's missing graduation rule for `conformance:*` rows is F13 |
| 8. Compiler discipline | No hidden workaround; the `uint64` Map card was unparked after the recompiler fix |
| 9. CODE-STYLE §14 | F9, P4, before the host binds |
| 10. Refusal to merge | None |

New follow-ups from this pass, recorded in `docs/VOID2D.md` in the commit that records this pass:

| id | Follow-up | Owner |
|---|---|---|
| F13 | `scripts/gate.sh` does not apply the graduation rule to `conformance:webgl2-pixel-centre`: a listed scene that starts passing prints SKIP or PASS instead of failing | P4, in its carried list |
| F14 | P6's Lands and Exit did not name four P6 rows: the WebGL2 pixel-centre bias and the P2 rows `ui-box-color-effect`, `sdf-non-uniform-bound` and `style:line-length` | done: P6 Lands name all four, and P6 Exit requires no structural failure and every P6 row closed or re-owned |
| F15 | P4's section carried only F10 and F11 | done: P4 Lands carry F1-F4, F8, F9 and F13; P4 Exit carries F12 |
| F16 | Small record errors: GPUI.md's oversized row, fontstash still listed as today's text path, "100 ns" where the numbers give 140-180 ns per label, the wasm delta before the fixes, the `firstPaint` rows, and `removeChild` / `removeChildren` beside `remove()` in P5 | done |

P4 may assume a float shaped layout on stb_truetype with GPOS kerning; quarter-pixel pixel-exact
placement with a frame-fenced, page-reclaiming R8 atlas; per-codepoint fallback with cached misses;
the `Font` value with synthetic styles; decoration metrics from `post`/`OS/2`; and GPUI's gamma
table. It may not assume grapheme-level face selection, colour glyphs, a `present` at the pre-P3
level, or text that stays pixel-exact inside a filter at fractional DPI.

# P3.5 — Solidify before P4

P3.5 is not a roadmap phase. P3 shipped with follow-ups, and before P4 builds the editor surface
on it the human asked for three things to be made solid: numbers that can be trusted, a record
that checks itself, and MetaScript written to the 0.2.55 compiler rather than to 0.2.53's limits.
It takes F2, F9, F10 and F13 from P4's list. The brief is
`~/metascript/.wt/void2d-p35-solidify-prompt.md`; the model for the audit is REVIEWS-3D.md
"Audit before M13".

## Audit before P4 — `src/void2d` read against CODE-STYLE and the 0.2.55 compiler

**Verdict: no defect in the paths the gates exercise; one latent defect in how the display list
stores a view; the idiom debt fixed where it is internal, and sent to the human where an app
author would see it.** Read in the main session, line by line, from `05b4b9d`: all 6 188 lines of
`src/void2d/*.ms`. The C files were read where a finding crossed into them.

### Compiler workarounds, re-probed on msc 0.2.55

One small probe each, under `out/tmp/p35probes/` (gitignored), msc v0.2.55 BUILD `8cdd91c6`,
2026-09-25. The cards named here carry the result as a sighting.

| Workaround | Where void2d carried it | On 0.2.55 | What was done |
|---|---|---|---|
| The object cache ignores a `.c`'s headers | the gate's cache eviction; the worktree `CLAUDE.md` | Does not reproduce, for `@compile` and for a `.c` compiled through `import from "./x.h"` that includes a second header | Eviction kept until the card is pinned; the card has the re-probe |
| `msc test` exits 0 for a crashed test binary | the gate requires the `Tests N passed (N)` line | Still exits 0; `msc run` now exits non-zero | Kept; card `2026-09-23-crash-exit-status-lost` updated |
| A function cannot return a `Span` | `displayList.ms` exports its streams | Still refused, as a borrow of its source; CODE-STYLE §5 says it works | Kept; the comment states the rule (`4e4f6e9`) |
| A `Vec` parameter is a read-only copy | six hand-inlined growth loops | A `ref` `Vec` parameter pushes through | Finding 2 |
| `==` on a struct over 24 bytes fails; a struct parameter is copied per call | field-by-field compares; `drawUiInstance`'s 25 lanes | `==` works on a 32-byte struct, and a struct value parameter is emitted as `const T*` | Findings 1, 7, 8, 19; TESTING.md corrected (`75b286b`) |
| A union payload as an interface field fails in C | `node.ms`'s header comment | The probed shape builds and runs | Comment removed (`17ab4b4`); a union `Node2D` is P5's design question |
| Nothing calls `function main()` | `mainSokol2d.ms` blamed 0.2.53 | Unchanged, and CODE-STYLE §9 states it as the rule | Comment removed (`17ab4b4`); the gate's demo run pins it |
| A float literal widens `float32` arithmetic | typed `float32` locals in `textGamma.ms`, `effect.ms`, `graphics.ms` | Unchanged | Kept; design card `2026-09-20-float32-literal-widens` |
| No `BitSet`, no `distinct`, no generic `ref` | — | All three work. Two `distinct` values do arithmetic, a swapped one is a type error, and `-1 as T` parses as `-(1 as T)`: write `(-1) as T` | `distinct` adopted (finding 3); `BitSet` carried (finding 24) |
| No `ref` receiver | `ref` free functions | Still a parse error | Kept; card `2026-09-20-ref-receiver-not-an-extension` |
| `Math.min` / `Math.max` on `int32` return `float64` | no site | They return `int32` | Nothing to do |
| `msc check` ignores relative imports | no site | It resolves them and reports an error in the imported module | A correction to the work order's TRAPS |
| The same header from two directories compiles its `.c` twice | three comments in `draw.ms` | Builds and links | Comments corrected (`4e4f6e9`); the re-exports stay |
| An extension imported by name merges with a same-name local one | none: void2d imports no extension by name | Still wrong: the local type's `toString` runs the imported one | New card `2026-09-25-extension-imported-by-name-shadows-local` |
| `span[0]` passed to a header-imported pointer is a copy | none: void2d passes `arr[0]` on `Vec`s | Still wrong code | New card `2026-09-25-span-index-to-header-pointer-copies` |
| A `Vec` parameter copied into a local and grown corrupts the heap | none | Wider than the card said: `let b = vec` from any source emits no copy, and growing `b` leaves the source reading freed memory (`738` read where `7` was stored, or `0xC0000374`) | Second sighting on `2026-09-23-vec-param-copy-corrupts-heap`; void2d grows only fresh `Vec`s (read in the emitted C) |
| A partial literal assigned to an imported interface field loses its TypeInfo | PENDING `legacy:tests/layout.test.ms` | The card's repro passes | Card updated; the unpark waits on its pin |
| A struct literal may leave fields out, zeroed silently | review | Unchanged | A review rule |

The installed compiler changed twice during P3.5 (`8cdd91c6` → `2f306532` → `cf69e040`). The
first change turned void3d's `rendererCheck.ms` red: a `ref` parameter of a `this typeof T` static
extension had always landed on the next parameter, a silent copy that a new argument check
exposed. It was fixed in recompiler (`15af5b04`); void2d has no such parameter.

### Findings

| # | Layer | Finding | What was done |
|---|---|---|---|
| 1 | display list | The clip was 12 loose scalars and a 13-float save stack in `displayList.ms`, and 12 parallel `Vec` columns in `draw.ms`, compared field by field | `Clip` and `MaskClip` structs compared with `==` (`8724733`); T1 snapshots unchanged |
| 2 | display list | Six hand-inlined growth loops, because a `Vec` parameter was a read-only copy | One `growTo(ref stream: Vec<float32>, …)` (`6dbcff5`) |
| 3 | glyph layer | An atlas page index and a C page handle were both bare `int32`, and `firstGlyphPage()` returned a handle (F9c) | `GlyphPage` and `GlyphPageHandle` are `distinct` (`52224ff`). Control: an index where a handle is wanted is now `Argument type mismatch` |
| 4 | core | `if / else if` chains on `DrawKind` (`emitNode`, `dispose`), `Pipeline` and `ScaleMode` | Exhaustive `match` (`2d68987`) |
| 5 | glyph, font | Struct-first helpers `packKey`, `uvRect`, `sameFont`, `needsBold`, `needsItalic` (F9b) | Extensions (`a1409e2`) |
| 6 | font, label | Module data one layer owns, as `T[]` (F9d) | `Vec` (`ce84c13`) |
| 7 | draw, scene | Colours and transforms compared field by field | `==` (`d2754e8`) |
| 8 | label | The placement key was seven loose floats compared one by one | `PlacementKey` (`1599dd2`); the per-label check keeps its early exits rather than one `==` (`19f9f5b`) |
| 9 | draw | `useState`, `useSpriteState` and `useUiState` differed only in the pipeline | One `useRun` (`679b31c`) |
| 10 | glyph atlas | `placeOnPage` returned `[-1, -1]` and `reclaimPage` `-1` | `Result<…, AtlasError>` (`42b7de8`). `ensurePage` keeps its named sentinel, which crosses into C |
| 11 | core | 18 counted `while` loops | `for` (`36ce70b`); `while` stays where a loop converges or walks a list |
| 12 | frame path | `snapBoxEdges` returned a `Vec`, one heap array per Rect per frame, and `renderScaleGrid` built four `float32[]` per call. The ported stage saw copies, not allocations | A tuple and `float32[4]` (`9115c7b`): UI `present` 14.01 → 13.32 ms, eight clean pairs. The stage now fails a frame-path allocation and no longer mistakes a call that starts a line for a definition (`cb87dcb`) |
| 13 | draw | A layout mismatch between the emitter and `batcher.c` only logged, then drew with the wrong layout | It stops the renderer (`6ee454b`). Control: a planted mismatch stops the demo with the message |
| 14 | measure | F2: every layout call measured the face's heights and decoration with 96 glyph lookups, and `textWidth` / `textHeight` deep-copied the layout | Measured once per face (`fdaa291`), read without a copy (`e72f0d4`), gated as `text.measureGlyphLookups`: 80, was 176 (`f67cce1`) |
| 15 | style | 23 lines that P3 and P3.5 wrote past 100 columns (F9e) | Wrapped (`36de95a`, `d56e513`). The older ones stay with `tests/PENDING.md style:line-length`, P6's mechanical pass |
| 16 | harness | Comments still describing fontstash (F9f) | Corrected (`2f9ec9d`) |
| 17 | style | The gamma table was a heap `float32[]`; the box-style builders mutated a copied `const` | `float32[52]` (`07374d1`); spread (`8bb1841`) |
| 18 | display list | A sokol id is `(generation << 16) \| slot`, and the display list stores `view` as `float32` (`CMD_VIEW`, and `savedView` in `draw.ms`), exact only to 2^24. After the 256th reuse of one view slot the replay's `(uint32_t)cmd[CMD_VIEW]` names another slot. Latent: nothing here recycles a view that often | In "Known defects", `tests/PENDING.md display-list-view-id-float32` and P5's Lands: the id's two 16-bit halves in the two spare command floats, rejoined in the replay and the T1 printer, with a T1 test on a synthetic id past 2^24 |
| 19 | draw | `drawUiInstance` takes 25 positional lanes, and its stated reason is false on 0.2.55 | Comment corrected (`4e4f6e9`); a record struct in P5's Lands, whose persistent instance ranges rewrite the emission |
| 20 | render | `fmin4` / `fmax4` and `minFour` / `maxFour` duplicate each other, but keep different operands on a tie (`-0.0` against `0.0`) | Kept: merging them changes which zero a clip records, for no gain |
| 21 | render | The filter path allocates two arrays per filtered node per frame (`setEffect([])`, `colorMatrixAlphaOnly`) | In P5's Lands: a filtered node that did not change reuses its target |
| 22 | protocols | `breakReasonName` / `commandKindName` are the enums' text | Kept as functions: a `toString` extension on an enum makes `"" + e` a C compile error (CODE-STYLE §15). `TextLayout`'s lines and glyphs are already iterated as `Vec`s, so no `toItems` |
| 23 | metaprogramming | The UI instance's 108 bytes are packed field by field in `instance.ms` and in C, held together by a runtime layout check | In P5's Lands, which rewrite the record: one table generating both sides. Not built |
| 24 | flags | `Node2D`'s `visible`, `tileWrap` and four dirty booleans | In P5's Lands, which redefine dirtiness for retention; `visible` and `tileWrap` are h2d's app-facing properties and stay |
| 25 | API | The idiom changes an app author would see | Sent to the human on 2026-09-25: `addFont` / `resolveFont` as `Result` with a `FontId` (Neon's `window.ms:278` calls `addFont`); the BoxStyle builders as extensions without forwarding constructors; `textLayout()` on a non-Label failing loud. Face ids in `LaidGlyph`, `Tile.view` as a distinct type and `Node2D.payload` wait on the same decision and on P5 |
| 26 | compile-time | `@comptime` for constant tables | The gamma table is a fixed array (finding 17); the instance offsets are literals, not computed; no finding needs `when` or `-d:` yet |

**Confirmed, with the check named:**
- no refactor moved a pixel: D3D11 69 / 69 byte-identical at every gate of P3.5, and the bench counters unchanged apart from the new `text.measureGlyphLookups`;
- the frame path copies no array and builds no fresh one (the `allocation` stage, 51 functions, proven by a planted copy and a planted array literal; it does not see stream growth or allocation inside C);
- the record checks itself (the gate's "the record against the code", proven by five planted drifts), and a `conformance:*` row now fails the run when its scenes pass or a run is clean (F13, proven by three planted logs).

### Numbers

`present` on a quiet box, `scripts/bench-ab.sh`, eight pairs each. The first three rows had every
pair clean under the 40 % limit then in force (13-25 %); the last was taken under 25 %, with 7 UI
and 5 sprite pairs of 8 clean, and the P3 head against the P3.5 head got no clean UI pair in the
same window:

| A | B | UI | Sprites |
|---|---|---:|---:|
| P2 ship `2255d9f` | pre-P3 `8a473f3` | 13.43 → 13.37 ms | 2.54 → 2.47 ms |
| pre-P3 `8a473f3` | P3 head `05b4b9d` | 12.76 → 13.29 ms | 1.84 → 1.81 ms |
| `42b7de8` | no frame-path arrays `9115c7b` | 14.01 → 13.32 ms | 2.40 → 2.44 ms |
| pre-P3 `8a473f3` | P3.5 head `d56e513` | 13.54 → 13.05 ms | 2.61 → 2.59 ms |

Absolute numbers move by about 0.6 ms between windows ten minutes apart on this box, which is why
only the pairs compare. P3's 2.2× (VOID2D.md P3 "Measured") was load. One measure call costs 80
glyph lookups for 80 glyphs, where it cost 176. The final gate's web build is 744 307 B (WebGPU) and
649 510 B (WebGL2), against P3's 761 810 B and 667 012 B; the 17.5 KB went somewhere between msc
0.2.53 and 0.2.55 and P3.5's refactors, and nothing separated the two.

## P3.5 review

The diff is `05b4b9d..HEAD`. The defect pass was `/code-review high` in Claude Code, verified
finding by finding in the main session. The design pass was a fresh Claude subagent that had
written none of P3.5.

### Defect pass — `/code-review high`

Ten findings: eight confirmed and fixed, one plausible and fixed, one kept.

| Finding | Resolution |
|---|---|
| The record check wanted `N / N` from `table.ms` where the gate wanted `pass / total` from the run: with a pending D3D11 scene the row could satisfy neither | `8ef78b9`: the record check reads only the total; the run's line owns the pass count |
| The record parsers skipped a PENDING row whose id was not lower-case, and counted a commented-out golden row | `8ef78b9`: a row is recognised by its tier cell, and a golden row only when a line starts with it; T0 tests for both |
| The WebGL2 graduation block used bash's `<(…)` under `#!/bin/sh` | `4750f3e`: POSIX loops. The gate's older skip-line check still uses `<(…)`, from before P3.5 |
| An unreadable `golden webgl2` line made `$(( + ))` stop the gate with no FAIL and no summary | `4750f3e`: the claim is built by awk, or the gate fails naming the line. Control: a suffixed line fails loud |
| The allocation stage's PASS said the frame path "neither copies nor allocates", but it cannot see stream growth (`growTo`) or allocation inside C (`ensurePage`) | `f5fdd67`: it claims no array copy and no fresh array; the audit's "Confirmed" corrected |
| Comments over three lines in `gate.sh` and `bench-ab.sh` (the comment playbook) | `f5fdd67`, `a030751` |
| `bench-ab.sh` read fields by position, so a run that printed no number counted as a clean pair at 0 ms | `a030751`: the pair is BROKEN, left out and counted. Tested on a planted row |
| `placementCurrent` built the whole key, fractions included, for every label on every frame, where the old code exited early | `19f9f5b`: early exits restored; the key stays one struct for storing |
| The glyph-lookup counter was a signed `int` bumped on every lookup, undefined at overflow | `b66232e`: unsigned |
| Kept: the three text-metric fallbacks build an empty layout "to return 0" | `textHeight`'s fallback is one empty line's height, not 0, and what a non-Label should do is the human's question (audit finding 25) |

`sh scripts/gate.sh` was GREEN after them, at `b66232e`: 868 tests, D3D11 69 / 69, the bench
counters unchanged but for the new `text.measureGlyphLookups`.

### Design pass: **SEND BACK** — two defects in the record, none in the code

A fresh Claude subagent that had written none of P3.5 read the diff at `b66232e` against the
brief, the guardrails and the decision rule. It verified that no behaviour changed: struct `==`
compiles to field-by-field float compares, so `-0` and NaN compare as before; every `match`
covers the chain it replaced; `growTo` grows the stream in place; the atlas `Result` paths behave
as the sentinels did; a synthetic face may share the measured heights, which read outline boxes
only. It refused the step on two record defects, the P3-B3 class again.

| id | Finding | Resolution before re-review |
|---|---|---|
| P3.5-S1 | The audit carried #18, #19, #23 and #24 "to P5" and #21 "with the filter path", but P5's Lands, Closes and `tests/PENDING.md` named none of them, and #18, a latent defect, was not in "Known defects". The record check compares PENDING rows against Closes lines, so it could not see it | `0a68769`: #18 in "Known defects" and as `tests/PENDING.md display-list-view-id-float32`, owned by P5 and on its Closes line; #18, #19, #21, #23 and #24 as one P5 Lands bullet; the audit rows point there |
| P3.5-S2 | P4 "Measure" pointed at a P3.5-head number that did not exist. The only P3.5 number was `9115c7b`, before `e72f0d4`, `fdaa291` and `19f9f5b`; the refactors were never A/B'd against `05b4b9d`, and `19f9f5b` was a `perf` commit with no measurement | `31c68b1`: the P3.5 head against the pre-P3 control `8a473f3`, UI 13.54 → 13.05 ms over 7 clean pairs of 8, in P3 "Measured at P3 step 8" (bullet "The P3.5 head") and in "Numbers" above; P4 "Measure" points at it and takes its own pairs. The P3 head against the P3.5 head got no clean UI pair in the same window (samples 17-68 %), so P3.5's own delta, about −1 ms, is read across two windows, not from one pair |

### Follow-ups the design pass carried

| id | Follow-up | Owner |
|---|---|---|
| F-a | The record check passed a row owned by `P7` and missing from every Closes line: it read only P4-P6 | done, `416ee58`: the phases come from VOID2D.md's headings, and an owner that is neither a phase nor `compiler` or `human` fails. TESTING.md says a Closes line lists ids, not work (`0c2ea48`). Controls: a `P7` owner and a `robot` owner each fail the stage |
| F-b | The allocation stage could not see a struct's deep copy, which emits `<Type>…OmsCopy(`, not `ArrayCopy(`; `textWidth` and `textHeight`, where P3.5 removed exactly that copy, were on no list | done, `153f70e`: `OmsCopy(` in the pattern; `benchText` emits the measure path, and `textWidth`, `textHeight` and `shapedLabel` are held to no copy and to no `textLayout` call. Control: `textWidth` through `textLayout` again fails. The wider pattern found one more copy, `shapeLabel` returned a copy of the layout, which `shapeIfChanged` read and the tests dropped; the caller now reads the stored one (`3f2c3d6`). Not timed: a reshape runs only when a label's text or style changes, which the bench does not do in steady state. The list is still named rather than followed through calls; the seven per-frame helpers the reviewer found unlisted allocate nothing today |
| F-c | CODE-STYLE §14's "parameters are `Span<T>`": private `T[]` parameters remain in `sortByZ`, `effectMatrixSame`, `sameStrings`, `pushEffect`, `setEffect`, `polyArea2`, `isEar` and `triangulate` | P4, with F9 (`a3c918d`) |
| F-d | F9's half no app sees: `faceAtPath`, `bestFace`, `styled`, `loadFace` and `syntheticFace` still answer `-1` | P4, with F9 (`a3c918d`) |

The reviewer's notes, and what became of them:

- Audit #8 still said `PlacementKey` was "compared with `==`": corrected (`0a68769`).
- `dispose` ended in `_ => {}`, the one match where a new kind with a payload would leak in
  silence: it names every kind (`821f906`).
- `sceneViewMatrix`'s `Resize` arm could never run, because the function returns for `Resize`
  before the match: the arm returns, the early exit keeps only the missing design size
  (`9d8b139`), and a T0 test holds a `Resize` scene with a design size to the identity
  (`be3c150`).
- Two lines P3.5 wrote, and four in its new files, were over 100 columns: wrapped (`d56e513`);
  `style:line-length` re-measured at 246 lines (`a8593b6`).
- TESTING.md said "a `conformance:*` row" where the gate handles one named row, and did not say
  that a listed WebGL2 scene can get worse without bound: both written (`0c2ea48`).
- `bench-ab.sh`'s 40 % limit sat above the 25-33 % band P3's inflated numbers came from: 25 %,
  and T4 says interleaving protects the difference, not the absolute (`186aaa2`).
- `-1 as T` is a checker error with no card: now
  `~/metascript/.inbox/compiler/2026-09-25-unary-minus-looser-than-as.md`.
- For the human, not changed here: `draw.ms`'s layout checks stop the renderer with
  `unreachable`, which traps in release too, where LANG.md says "crashes in debug"; and CODE-STYLE
  §5 says arithmetic on a `distinct` crashes, which the audit found it does not.
- The allocation stage's awk range ends at the entry's column-0 `}` and does not read the
  `BeforeRet_` tail. Harmless today: no listed function lives there.

### The gate after the send-back

`sh scripts/gate.sh --web` was GREEN at `2d1fba9`, with 10 loud skips: 870 tests, D3D11 69 / 69
byte-identical, WebGL2 65 / 69 with the four listed structural failures (`prim/strokeRect`,
`prim/polygonBezier`, `prim/patterns`, `xform/scale`), the bench counters matching, the
allocation stage over 51 frame, 14 rebuild and 3 measure functions, and the record stage at 28
rows against 7 phases. The controls were re-run on the final stages: the record stage fails a
moved owner, a `P7` owner, a `robot` owner, a dropped Closes id and both drifted conformance rows;
the allocation stage fails a struct copy, an array literal and `textWidth` through `textLayout`.

The run before it went RED at the golden stage and nowhere else: deleting
`~/.metascript/cache/objects` failed with "Directory not empty" while another session's `msc`
wrote into it. TESTING.md said the gate evicted only this checkout's objects; it evicts the
whole machine-wide store, and now says so, with the race (`1cf6bf7`).

## P3.5 re-review: **SHIP WITH FOLLOW-UPS**

A second fresh Claude subagent, which had written none of P3.5 and had not sent it back, read
`b66232e..2dd062a` against the brief. It recomputed every median in "Numbers" from the A/B logs
and found each one right, and it found S1, S2, F-a and F-b resolved on disk. No behaviour changed
after the send-back: msc 0.2.55 rejects a non-exhaustive enum `match`, so `dispose` cannot miss a
new kind, and no golden or T1 snapshot changed across `05b4b9d..HEAD`. It would refuse nothing in
the code. It would refuse a land whose record still had its findings 1 and 2, which `96b60bd`
fixes.

| # | Finding | Resolution |
|---|---|---|
| 1 | P4 "Measure" pointed at P3 "Measured"'s last bullet; the P3.5-head number is the fourth | `96b60bd`: it names the bullet |
| 2 | P5 "Defects closed" did not name the view-id defect, though P5 closes it | `96b60bd` |
| 3 | `pendingRows` skips a PENDING row it cannot parse, in silence: a tier of `T2/T4`, an id with a space and a row without its date cell each stayed green. Nothing is skipped today | P4, in its carried list: such a line fails the gate and is named |
| 4 | The allocation stage reads only the functions it names: a private helper returning `labelTexts[i].layout`, called from `textWidth`, puts F2's copy back one call deeper and passes | P5, in its Lands: follow calls. TESTING.md's T4 row now states the stage's limits (`96b60bd`) |
| 5 | `shapeLabel`'s one production caller used the copy it returned; only tests dropped it. `3f2c3d6` has no number | `96b60bd`: described, and why it is not timed |
| 6 | The P3-against-P3.5 window's load was 17.3-67.8 %, not 20-68 % | `96b60bd` |
| 7 | The audit read 6 188 lines, not 6 182 | `96b60bd` |
| 8 | The installed msc became BUILD `8b4ed972` after the final gate, and no gate log names its compiler | P4, in its carried list. The land re-runs the gate after the rebase |
| 9 | The web build shrank by 17.5 KB since P3, recorded nowhere | `96b60bd`: in "Numbers", cause not separated |
| 10 | `style:line-length`'s 246 holds only under a UTF-8 locale; the C locale reads 248 | `96b60bd`: the command pins `LC_ALL=C.UTF-8` |

Also noted for P4's F9 pass: `cornerArc` (`graphics.ms`) takes a `Node2D` it never reads.

P4 may assume a record that checks its owners, its Closes lines and its conformance rows against
the code; a frame path whose named functions copy no array and build none; one glyph lookup per
glyph in a measure call; and a `present` at or below the pre-P3 control. It may not assume the
record check reads every PENDING line, the allocation stage sees through calls, or a gate log that
names its compiler.

## P4 review

The diff is `4d357f7..HEAD`. The defect pass was `/code-review high` in Claude Code, verified
finding by finding in the main session, each fix with a test that failed before it. The design
pass was a fresh Claude subagent that had written none of P4.

### Defect pass — `/code-review high`

Ten findings, all confirmed and fixed; two were narrower than the reviewer stated, and the
verification found one more.

| Finding | Resolution |
|---|---|
| A selection that starts where a row wraps with no separator lit the whole row above: `selectedRow` read x through `xForIndex`, which put the shared index on the lower row | `8acfab1`: a row owns the units up to the next row's start and reads x on itself; the empty-row tail stands only for a selected line break or wrap space. T1 on `well-known` |
| `indexAt` past a row's end returned the index that row shares with the next at such a wrap, and the caret drew on the next row | `6233ddd`: that index belongs to the upper row, GPUI's `WrappedLineLayout::position_for_index` (`line_layout.rs:427-454`); the trade is in VOID2D.md P4 |
| `splitAt`'s halves kept the whole line's `byteStart` and `byteEnd` | `0b143bd`: each half keeps its own bytes; T0 through `splitText` on a three-byte character |
| The check for a text run starting inside a surrogate pair could never fire | `99bfaf9`: it compares the run's end with the codepoint's last unit; `tests/aborts/runSplitsSurrogate.ms`, and the 1/2/1 T0 is the control |
| A label's bounds left out what an editing label draws past its text | `682ccc4`: while it shows a selection or a caret, a label pads its bounds by `SELECTION_GLOOP`, as the Selection node does. The reason first given here was wrong, and the design pass caught it: the polynomial smooth-min (k 8, corner radius 2) bulges 1.46 px past the shared edge where two flush rows join, as Makepad's does, so the bulge escaped as well as the tail and the caret; the pad covers all three |
| Under colorMatrix, colorAdd or colorKey a label's runs, selection and caret were dropped in silence | `9e66ac0`: refused aloud, once, as underline, box and image styles are, and counted (`labelEditingRefusals`) so T1 can see it |
| `breakAfter` measured tabs from the paragraph's start while `pushLine` measures them from the row's, so a wrapped row with a tab could overrun `maxWidth` | `caea73e`: both take the advance from `rowAdvance`; T0 on `xxxxx yy\tzz`, 43.6 px in 42.6 before |
| A tab stop of 0 (size 0, or a face whose space has no advance) made every x after a tab NaN | `6e19448` |
| Truncation kept a base whose mark ran past the budget, and trimmed nothing before its ellipsis | `f15e3e7`: a grapheme is kept only when all of it fits; an End ellipsis trims whitespace and ASCII punctuation, as GPUI's `truncate_line` does (`line_wrapper.rs:286-290`). Narrower than stated: the finding asked Start and Middle to trim too, and GPUI trims neither |
| The node text setters stopped on a bare `unreachable` and repeated the allocation | `bdd6d4d` and `4c61101` (the gate's allocation stage reads `requireLabel` in its new module): every setter names its call and the node's kind, `requireLabel` moved into `node.ms`, `labelEntry` allocates once; `setBoxStyle` and `setImageStyle` name theirs too. `tests/aborts/selectionOnRect.ms` |
| Found while verifying: letter spacing went between a letter and its combining mark, so an accent drew 4 px off its base at `letterSpacing` 4 | `76bd933`: spacing goes after a grapheme, not inside it |

`sh scripts/gate.sh --web` was GREEN after them, at `76bd933` on msc 0.2.55 (BUILD `598ca62e`):
923 tests, D3D11 72 / 72, WebGL2 68 / 72 (48 byte-identical, 20 pending, the four listed
failures), 25 PENDING rows, the four abort programs stopping with their messages, and the bench
counters unchanged. `bdd6d4d` alone would have failed the allocation stage, which looked for
`requireLabel` in `render.ms`; `4c61101` points it at `node.ms`.

### Design pass: **SEND BACK** — a frame-path copy and a selection that stopped short

A fresh Claude subagent that had written none of P4 read `4d357f7..6e9c0e8` against the brief, the
guardrails, the decision rule and TESTING.md, with GPUI, Heaps and the emitted C to hand, and built
nothing. It found every carried follow-up fixed rather than moved, both compiler cards matching
their parked sites, no hidden workaround, the tiers right and no test that cannot fail. It refused
the phase on two code defects and the measurements they would have poisoned. Each finding was read
against the code in the main session before it was fixed.

| id | Finding | Resolution |
|---|---|---|
| B1 | `selectedRow` bound `const layout = text.layout`, which deep-copies the whole `TextLayout`, glyphs and line boxes, on every call: three calls per selected row and one per line, every frame, about 226 copies of 16 000 glyphs on the editor scene. The allocation stage could not see it, because no P4 frame function was on `FRAME_PATH` | `6a378e3`: the row reads `text.layout` in place. `FRAME_PATH` now names P4's 14 frame functions, 16 with `rowEnd` (B2) and `clusterEnd` (re-review N-d), 67 in all, and with them the stage reported `selectedRow=1` before the fix and passes after. The editor's first 6.12 ms carried the copy |
| B2 | A selected row ended at `line.width`, which stops at the last ink, so it never covered trailing spaces, a selected blank indented line showed only the 4 px tail, and a caret after trailing spaces sat outside both the highlight and the bounds | `4ac709c`: a row runs to its last glyph (`rowEnd`), and an editing label's bounds reach the widest row's end, kept in the `LabelText` side table. T1 on `ab  \n    \ncd` |
| B3 | Owed after B1: the `present` A/B, the editor's numbers in VOID2D.md P4 and the whole-phase wasm delta | The wasm delta, the editor's counters and the A/B are in VOID2D.md P4 "Measured in P4 so far" and in "The A/B and the gate" below |
| F1 | With `lineSpacing` above 0, selected rows left gaps, since the shader takes each neighbour to sit directly against the row | `8ba1df5`: each row covers half the spacing above and below, so rows meet at any spacing, and an editing label's bounds grow by the same half. h2d's TextInput ignores line spacing here, Makepad's rows touch; decided in the phase and written in VOID2D.md P4 rather than carried |
| F2 | A run's colour replaces the label's, as GPUI's does, where h2d's `setColorSegments` multiplies by the text colour | Sent to the human on 2026-09-26 with app code, recommending h2d's multiply. Answered 2026-09-27: multiply, as h2d; it landed in P5, before the host contract |
| F3 | Decorations were one segment per run, where GPUI merges consecutive runs that share an underline, strikethrough or background (`line.rs:633-663`), so a squiggle across syntax runs restarted its phase at every run | `eb7d7e4`: a decoration runs on across the runs that share it. T0 that fails on the old code |
| F4 | Two divergences not written down: Middle truncation split the room in halves where GPUI gives the front two thirds (`line_wrapper.rs:215-216`), and an overlong word overflows where GPUI breaks it | `6fdea54`: Middle takes GPUI's two thirds. The overflow is h2d's, `wordBreak` off by default (`Text.hx:113-118`), written as a W in VOID2D.md P4 |
| F5 | The colour-effect refusal of label editing had no PENDING row or owner | `tests/PENDING.md ui-box-color-effect` names it, owned by P6 with the styled box |
| F6 | `calcTextWidth` and `splitText` on a Label ignored its line options | `906e23a`: they lay the text they are given out with the label's style and line options; runs and shaping breaks stay out, since they index the label's own text |
| F7 | New struct-first free functions (CODE-STYLE §14), and a counted `while` in `pushTruncated` | `ce69dfe`: `step`, `unitEnd`, `rowAdvance`, `lineOfIndex`, `tabStop`, `runDecorations`, `lineDecorations`, `xOnRow`, `rowEnd`, `selectedRow` and `boundaryBefore` are extensions, and the loop is a `for`. Kept: `render.ms`'s per-node emitters that take a `Node2D` first were free functions before P4 (`drawContent`, `emitLabel`), and turning them is a pass over the whole file, not this phase's. `underline()` keeping its wavy flag in `borderL` is the Selection node's idiom of reusing the border fields per kind |
| N1 | The defect pass's reason for finding 5 was wrong | Corrected above |
| N2 | VOID2D.md cited the deleted row `conformance:uax14-line-break`; `style:line-length` read 246 where the command prints 245; the `!` tailoring was not recorded as the human's | Swept: the P4 bullet points at TESTING.md "T3", the row reads 245 lines over 40 files re-measured 2026-09-26, and the tailoring is written as waiting on the human |
| N3 | A caret or selection index past the text is drawn at its end in silence; `markShapingBreaks` was O(n·m) and ignored a break inside a surrogate pair | `5170dad`: a break inside a pair stops and names it (`tests/aborts/breakSplitsSurrogate.ms`), found by binary search. The index is kept as h2d's `getCursorXOffset` treats it (`TextInput.hx:603`) |
| — | Also caught in the main session while verifying: the installed compiler became BUILD `598ca62e` at 19:20 that day, so the gate's line above had named the wrong build, and every baseline built earlier on `2925176a` was rebuilt before comparing | The line above is corrected; the wasm and A/B trees were rebuilt on `598ca62e` |
| — | The T1 title "refused, not dropped" asserted that the spans are dropped | `092f2b9`: "refused aloud" |

## P4 re-review: **SHIP WITH FOLLOW-UPS**

A second fresh Claude subagent, which had written none of P4 and had not sent it back, read
`6e9c0e8..1784319` against the first pass's findings and the emitted C, and built nothing. It
found every blocking finding answered: no P4 frame function copies a layout or builds an array,
each fix's test fails on the old code by the diff, and the regression sweep (aligned rows with
trailing whitespace, hanging indent, truncated, empty and last lines, negative `lineSpacing`,
decorations across a wrap) found nothing. It checked the wasm arithmetic, the editor counters and
the line-length count. It would refuse nothing in the code, and the land until L1 and L2 are in.

| id | Finding | Resolution |
|---|---|---|
| L1 | The `present` A/B against `4d357f7` is on "Done when"; `tests/bench/baseline.json` still held the editor's 6.12 ms, taken with the B1 copy; two sentences promised an A/B that did not follow | Taken, below; `baseline.json` holds the editor's 0.58 ms; both sentences now point at the numbers |
| L2 | The ship record did not say that exit 5, the Zed look, is unmet and the human's; the HEAD gate was not recorded; the frame-function count read 15 | VOID2D.md P4 exit 5 says it; the count is corrected above; the gate is below |
| F-a | A run background or underline over trailing spaces drew past a styled label's bounds, since only an editing label reached its rows' end, so culling or a filter target could cut it | `e819d36`: a label with runs reaches its widest row's end. T1 that fails on the old code |
| F-b | An editing label's `getBounds`, an h2d surface, grows with its caret and selection; h2d's TextInput bounds do not | Resolved in P5 step 12 (VOID2D.md): the text query excludes editing growth while culling and filter bounds retain it; T0 cursor/selection/parent queries and the T1 off-viewport selection seam pin both sides |
| F-c | F2, the run colour | Answered by the human on 2026-09-27: multiply, as h2d. It landed in P5, before the host contract (VOID2D.md P5 step 12) |
| N-a | A decoration across faces with different metrics steps and restarts its wave; GPUI uses one offset per line | Written in VOID2D.md P4 as a W for metric fidelity |
| N-b | `advanceBlink` runs every frame and is not on `FRAME_PATH` | Tried: no bench calls `update`, so its body is not in the emitted C the stage reads, and naming it fails the stage as unreachable. Left to P5's allocation stage that follows calls (P3.5 re-review #4) |
| N-c | `faded(c: Color, …)` was a struct-first free function | `c85f5d0` |
| N-d | Under `setForceWidth` a row that ends in a combining mark ended short of its cell in `xForIndex` and the selection | `da63263`: a row ends at the rightmost edge of its last grapheme. T0 and T1 that fail on the old code |
| N-e | With `lineSpacing` the caret is the line box's height while a selected row covers the leading | Kept: h2d's `cursorTile` is the font's line height, and the selection fills the leading only so rows meet. Written in VOID2D.md P4 |

### The A/B and the gate

`sh scripts/gate.sh --web` on `c85f5d0`, msc 0.2.55 BUILD `598ca62e`: GREEN, 931 tests, D3D11
72 / 72, WebGL2 68 / 72 (48 byte-identical, 20 pending, the four listed failures), 25 PENDING rows,
five abort programs stopping with their messages, the allocation stage over 67 frame, 29 rebuild
and 3 measure functions, the bench counters unchanged.

The `present` A/B against `4d357f7`, 8 clean pairs of 8 on each scene, both trees rebuilt on
`598ca62e`: UI 12.58 → 12.41 ms, no move beyond the window's noise (+0.30 ms at the median pair,
five pairs slower, three faster); Sprites 1.72 → 1.57 ms. The editor scene, P4 only: 0.58 ms, where
the first timing with B1's copy read 6.12 ms. The numbers and their conditions are in VOID2D.md P4.

P5 may assume a UI `present` of 12.41 ms read against its own pairs, an editor scene of one draw,
13 214 instances and about 0.6 ms, selection and caret rows that meet and reach their trailing
whitespace, and a frame path the allocation stage reads function by function. It may not assume
the Zed look (the human's), the run-colour rule (F2, answered 2026-09-27 as h2d's multiply, built in P5), render bounds apart from
`getBounds` (its own Lands), or an allocation stage that follows calls (`advanceBlink`).

## P5 review — SEND BACK (2026-09-30)

**Verdict: SEND BACK.** The phase is not ready to land. The retained-list ownership transition
has no permanent Scene teardown. Same-frame replay coherence was also wrong and is corrected
below. Neither belongs to P6's different device-loss/occlusion work.

**Passes and scope.** The main-session defect pass inspected the P5 diff's retained upload,
patch/splice, lane, node ownership and teardown boundaries, and ran the actual failing
consumers. A fresh `reviewer` agent, `P5DesignPass`, independently reviewed
`8140882` through the host-services and measurement work (`1158206`), against P5's exits,
guardrails, TESTING.md and the decision rule. It edited nothing and ran no checks. Its ten
answers are recorded below; runtime evidence is the main session's, not the reviewer's.
`src/void3d/particles.ms` was the deliberate main-equivalent overlay, excluded from phase work; it is retired (void2d-particles A4).

### Findings and resolutions

**B1 — Permanent Scene lifetime, P1, P5-owned: still open.** `displayList.ms` `displayList`
allocates an id; `scene.ms` owns the list/twin pair; `batcher.c` `listAt` / `ensureListBuffer`
keep list-private GPU buffers and UI staging. No owner-death transition releases them.
`node.ms` `dispose` rejects the root. `render.ms` `poolOwner` makes filter targets reusable only
when their list's serial changes, so an abandoned owner also keeps its filter targets pinned.

The real release consumer `out/tmp/p14probes/sceneLifetime.ms` creates and drops one local
one-Rect scene per frame. On BUILD `35601908`, 16 frames report live buffers **4, 5, …, 19**.
This proves permanent owner churn is not covered by the otherwise constant per-node counters.
The required transition follows h2d's `Scene.dispose` / context disposal
(`h2d/Scene.hx:727-730`), with existing deferred GPU retirement: release list buffers/staging,
relinquish targets, release payloads and invalidate old handles. It is not a new mechanism.

An implementation and consumer covering 16 filtered-scene closures plus an unchanged surviving
scene were attempted. Cleanup reached an installed-compiler bug: resetting
`Scene.changed: Vec<BitSet<Changed>>` emits `msArrayRefDestroy` for `msUint8Array`, interpreting
primitive bits as managed pointers. Cache eviction and `MSC_NO_GLOBAL_CACHE=1` did not change it.
Independent compiler-only 8-bit and 16-bit vectors both panic in `msRefArrayDestroy`; ordinary
struct-vector reset controls pass. Debug source attribution to a nearby filter assignment was
misleading; the emitted primitive-vector destructor and tiny repro identify the boundary.

Card: `~/metascript/.inbox/compiler/2026-09-30-bitset-vec-reset-reference-destructor.md`.
The crashing teardown prototype was **reverted**, not shipped; the work is preserved as
`out/tmp/p14probes/sceneDisposeBlocked.patch`. No int-mask replacement, draining workaround or
leaked change column is used. `tests/PENDING.md` scene-retained-lifetime is compiler-blocked;
the renderer finding remains P5-owned. Unpark only on an installed fixed compiler, prove real
filtered-scene churn and survivor pixels, then obtain a fresh re-review.

**B2 — Same-frame append fallback versus retained copies, P1: corrected.**
`batcher.c` `void2dReplayList` sent a second dirty replay before commit through append storage,
but kept the first contents in its private buffers. `draw.ms` `flushTargets` then called
`displayList.ms` `uploaded`, clearing the dirty flags. A clean third bracket or later clean
frame selected the obsolete private copies.

`tests/integration/retainedReplay.ms` paints red, changes to blue, draws a second dirty bracket,
a third clean bracket and the next clean frame, checking actual captured pixels for vertex,
sprite and UI streams. Before the fix: third bracket, stream 0, **4278190335 (red)** instead of
**65535 (blue)**. After the fix: **PASS retained replay: vertex, sprite and UI retain the last
same-frame write**. The gate now runs this consumer.

The per-list stale latch invalidates all persistent copies on append fallback. Further brackets
in that same frame stay on append storage; the next legal update refreshes all streams and
clears the latch. This extends the existing cache-validity rule while retaining sokol's
one-buffer-update-per-frame protection; it adds no upload API or alternate renderer.

### The ten design questions

1. **Exits met?** Cheap axis-aligned scroll, paint/caret patching, idle scheduling,
   static-scale timing, unique parenting and host queries are evidenced. B1 prevents SHIP.
   `present` of a clean scene still replays: zero idle draws means the host gates it on
   `isDirty`, not that replay silently does nothing.
2. **Measurements real?** The reviewer read the raw logs. The pre-P3 control has 8/8 clean pairs
   on both scenes; P4 has UI 8/8 and sprites 7/8, with its one noisy pair declared. Medians and
   wasm arithmetic match VOID2D.md step 14. These compare unchanged-frame presentation, not
   dirty-frame or first-paint cost. Single probe readings and pre-host wasm scope are explicit.
3. **Guardrails 1–9?** No relaxation: painter's order except the explicit checked promise;
   value-group tables and side data; filters and hoisted passes; no new AA/MSAA dependency;
   module budgets remain P6; no ClearType; a separate sprite stream; D3D11 proof only.
   B1 violates the lifetime side of paying only for current use and must be fixed.
4. **GPUI/reference fidelity?** Paint indices/twin-frame splice, Makepad paint-only writes,
   equal-byte suppression and clamp/shift scopes match the recorded mechanisms. Full changed
   stream uploads are deliberate until sokol has range writes. Scheduling/events/virtualization
   stay N; BoundsTree is W; storage-buffer/base-instance portability is P. Existing dispositions
   are not reopened.
5. **Capability and API spirit?** Handles, binders, spans and tables fit MetaScript/void3d.
   TileGroup retains mixed textures, tint/transform, append, edits and ranges; only sugar is
   cut. Void supplies hit and text geometry; Neon owns dispatch/layout policy. Scene disposal
   completes ownership, not convenience.
6. **Named defects fixed or moved?** Original P5 rows are genuinely closed: Object parenting,
   scroll, TileGroup, idle signal, glyph detach/second-upload and view-id halves. The independent
   Heaps oracle holds 20 trees and 4 retained scale modes. B1/B2 are new retention defects, not
   evidence that an empty original closure list meant the new lifecycle was complete.
7. **Test tiers appropriate?** T0 covers live handle/query maths; T1 holds stream ranges/order,
   idempotence, caret/scroll and query/render bounds; T3 supplies independent semantics; T2/T4
   prove GPU pixels and uploads. The host gate passed 1026 tests plus 299 isolated and 76/76
   D3D11 images; the added off-viewport seam brought `msc test` to 1027/1027. Stream equality
   alone cannot prove which GPU buffer a later clean replay binds: B2 now has that GPU pin;
   permanent Scene death still needs B1's consumer.
8. **Compiler workaround hidden?** No: existing cards/parks remain named. B1's newly isolated
   compiler failure is carded and the prototype removed. No compiler repository was edited,
   no bitset model loosened, and no fallback masks the missing teardown.
9. **CODE-STYLE §14?** No merge-blocking style defect found in the audited changes. Vec columns,
   Span inputs, BitSet changes and sized generational ids remain. Line-length hardening is P6.
   The allocation stage proved 103 frame functions plus 232 reached callees, within its declared
   limits; it is not a claim about C allocation, growth or every possible path.
10. **Refuse to merge?** B1 until real permanent teardown holds on the installed compiler and a
    fresh re-review accepts it. The reviewer initially refused both B1/B2; main's B2 runtime
    proof corrects that finding but does not replace the owed re-review or post-rebase web gate.

### Owners and next assumptions

P6 keeps device-loss/occlusion, optional module/wasm budgets, shaper/SDF/emoji/deferred fonts,
zero-area reclamation, styled-box effects, line length and available backend conformance.
Hardware/T5 captures remain the human's. Neon/Yoga own their host migration and measure hook,
through their inbox notes. None of those owners can absorb B1 by declaration.

Steps 12 and 14 may be used as their recorded capability and measurement evidence, but **P5 is
not shipped**. This SEND BACK authorises no land or P6 start. On 2026-09-30 the human separately
approved private integration onto M18–M20 and independent unify work while the compiler owner
fixes B1; that is neither a P5 SHIP verdict nor permission to bypass teardown and re-review.

**Verification after B2, prototype removed:** `sh scripts/gate.sh` on BUILD `35601908` is GREEN:
1027/1027 tests, 299/299 isolated glyph-page tests, D3D11 76/76 unchanged plus all three golden
invariants, the retained replay consumer, demo, mixed frame and two-view consumers pass.
Bench counters match; allocation checks 103 frame functions and 232 callees; the record checks
16 PENDING rows with zero mismatch. Eight platform/budget skips remain explicit; `--web` was not
run. This green verifies the reachable changes, **not** B1's missing teardown or a SHIP verdict.

## Unify D3/D4, frame context and D2 — SHIP within scope (2026-09-30)

**Verdict: SHIP for `86dcb5a`, `2110c63` and `e76d9e7` only.** P5 remains SEND BACK on B1.
D1 was unimplemented and its registry-capacity decision was reserved at this review; the later
human-approved direction is VOID2D.md "D1 direction agreed for the fresh session".
This bounded review authorises neither P6, landing nor push.

**Passes:** the main-session defect pass read CPU ownership, context/twin swaps, native source
snapshots/restoration, retained append fallback, frame stamps, pass guards and dirty clearing;
its actual consumers and `gate --web` supplied runtime evidence. Fresh read-only `reviewer`
agent `UnifyHalvesDesign` independently read the three cutovers against the shared contract,
decision rule and guardrails. It wrote no code and ran no checks. No new correctness blocker
was confirmed. The measured source tree and complete gate numbers are in VOID2D.md "Unify
with void3d"; the review does not substitute source inspection for unmeasured platforms.

1. **Exits:** distinct source names/no aliases, state-owning construction, isolated CPU/native
   contexts and caller-owned frame halves hold. The raw context, filtered retained scene and
   actual 3D composition consumers distinguish wrong sources, DPI and post-prepare mutation.
   This bounded verdict does not claim D1 or permanent Scene death.
2. **Measurements:** parent evidence is 1058 + 299 tests, D3D11 76/76 plus three invariants,
   WebGL2 54 identical + 18 bounded + the same four known-red; eight skips, 16 PENDING and
   zero record mismatch. Web size growth includes context plus halves; no isolated D2 or
   quiet-box timing conclusion is made.
3. **Guardrails 1–9:** no new relaxation. Order, filters, stream separation and old goldens
   remain; the unmeasured backends and P6 module budgets are explicit.
4. **Reference fidelity:** GPUI's build/prepare/draw separation and the existing void3d
   prepare/consume frame stamp are reused. No scheduler, registry widening or N/W/P change.
5. **Capability/control:** raw recording remains; the caller chooses layer order and owns
   screen begin/end and commit. `presentAt` only composes the same halves for one layer.
6. **Defects fixed or moved:** A/B native source interference is corrected, not hidden by
   drawing immediately after each prepare. B2's stale latch remains intact and its three-stream
   consumer passes. B1 teardown and the paint-array alias seam remain separately visible.
7. **Test tiers:** stream contracts remain T1; actual pixel consumers hold GPU source selection,
   filtered snapshots and mutation transitions. Six misuse processes hold frame/pass boundaries.
   Contrasting per-context scroll scopes are source-traced through `end2d`, `scopeOf` and
   `applyScissor`, not independently pixel-tested by the new isolated-context fixture.
8. **Compiler workaround:** none added. The unnecessary exported selector experiment was
   reverted to the original private selector API; no manual retain or extra holder hides the
   compiler-only public-global alias failure, whose separate card remains open.
9. **Style/allocation:** no merge-blocking §14 violation found. The stage holds 107 frame
   functions/232 callees against its emitted-MS rules, not C allocation, capacity growth or
   a performance timing claim.
10. **Refuse to merge:** no new blocker within these three cutovers. Full P5 still cannot
    land without B1's installed-compiler proof, permanent teardown consumer and fresh P5 review.
    The later D1 direction comes from the human's decision, not this SHIP label; D1 still owes
    implementation, consumer proof and review.


## Unify D1 — pipeline identity through the GPU door — SHIP WITH FOLLOW-UPS (2026-09-30)

**Verdict: SHIP WITH FOLLOW-UPS for `330fc09..c745179`**, built on main `9f41458` after the
human-approved rebase. The mechanism follow-ups were fixed inside D1; the ones carried are
listed last. P5 remains SEND BACK on B1, and this verdict authorises no P6, land or push.

**Passes.** The defect pass was `/code-review high` on `3c48456..HEAD`, run as a forked agent;
the main session read each of its ten findings against the code before acting on it. The design
pass was a fresh read-only agent, briefed as the owner for five years, against the D1 direction,
"The bar", the guardrails, TESTING.md and CODE-STYLE §14. It edited nothing and ran nothing
long; runtime evidence is the main session's.

### Defect pass — ten findings

1. **gate3d's HUD entry imported `BlendMode` from `void2d/types`** — real; the generated entry no
   longer built. Fixed in `dc1dbea` and gated green before the commit.
2. **`Multiply` changed meaning in 2D** — intended: sent to the human as before/after app code,
   recorded in HEAPS.md "Do not copy from h2d"; no in-repo or Neon caller used it.
3. **`premultipliedBlend` left `SourceAlpha` on the alpha channel**, so Subtract computed
   dstA − srcA² — real. Every `SourceAlpha` source factor becomes `One` (`32c6016`).
4. **`shaderFor` grew its tables to any non-negative id before the door could refuse it** —
   real: an id of 2 000 000 000 would allocate before any message. Checked against the door's
   `programCount` first (`44f84f0`), abort test `unregisteredProgram`.
5. **`sampledTarget` treats every colour-attachment view as a render target** — not a defect:
   void3d renders targets in GL's row order (`blit.ms:71-79`), so the flip is what GL needs.
   Carried: no WebGL2 golden samples a void3d target through void2d.
6. **`doorBeginColorPass` validated no view, and door.c's "three functions" comment went
   stale** — real. It stops on a view that is not live; the comment is gone (`aa29ff0`).
7. **Gate failures named only the `.log` after stderr moved to `.err`** — real (`98e1c19`).
8. **`Program2D` beside `Pipeline`, and a slot memo beside the cache** — kept: `Pipeline` is the
   command's stream kind and has exhaustive matches where a blur has no stream; the memo spares
   the replay a cache scan per slot per flush. `void2dLayoutCheck` holds the two orders together.
9. **2D pipelines survived a context generation change** — real against D1's "do not reuse old
   GPU handles after a reset": the 2D cache now forgets on a new `contextGeneration` and
   re-resolves every slot (`364243b`).
10. **Five-field equality in the lookup scan** — kept: a second packed word is the rejected
    two-word patch. Not timed; VOID2D.md records the scan and names hashing as the next step.

### Design pass — SHIP WITH FOLLOW-UPS, and what was done with each

- **F1, record sweep and receipt** — done in the D1 doc commit: VOID3D.md's present-tense
  bounded-key statements point at D1, target.ms and door.c lost their stale comments
  (`7f453b7`, `aa29ff0`), the scan-versus-hash note is in VOID2D.md, and the receipt is below.
- **F2, explicit preparation and its cost** — built: `preparePipelines(modes)` (`364243b`).
  Measured on D3D11: shader compile 69 / 6 / 124 / 4 ms for vertex / sprite / UI / blur, one
  more pipeline about 0.01 ms. Without preparation the gate's first-paint reports rose from
  37 / 3 / 7 ms to 179 / 126 / 164 ms (ui / text / scroll); the bench and demo prepare at setup
  and read 42 / 2.4 / 6.6 ms. Neon's host has a note. WebGPU's cost is not measured.
- **F3, stops** — done: `beginTarget` without a positive scale, `blurPass` outside a target,
  an unregistered program id, refused target images and views (`8fc3a19`, `44f84f0`,
  `aa29ff0`), each unregistered or misuse path with a `tests/aborts` program.
- **F4, premultiplied meaning** — partly: every mode's equation is evaluated in T0 on
  premultiplied operands, Erase became destination-out after that test showed colour above
  alpha, and Multiply and Min are recorded as arithmetic modes (`32c6016`). Carried: a declared
  premultiplied property for app targets, and the WebGL2 golden of finding 5. The golden was
  built 2026-10-01 (`mixed/void3dTarget`, VOID2D.md "D1 follow-ups"); the declared property is
  a design question put to the human, decided 2026-10-01 (a per-draw bit on the tile) and built
  in VOID2D.md "Door closure".
- **F5, `Default` resolved against the environment, not the view** — carried, recorded as open.
  Two host views with different sample counts would share one pipeline, as before D1. Closed
  2026-10-01: screen keys hold the environment's formats and a swapchain outside the environment
  stops (VOID2D.md "D1 follow-ups").
- **F6, the slot memo under the cache's generation** — done (finding 9).
- **F7, `.err` names and a struct `!=` card** — the names are done; no card, because struct `!=`
  compiles and answers correctly on C and JS (probe on BUILD `35601908`, a 20-byte struct), so
  the tests use it (`c745179`).

### The ten questions, in short

Exits: complete value identity, growable registries, void2d programs, pipelines, targets and
BlendMode through the door, foreign ids past 16/8 in both orders. Measurements: the receipt below
and VOID2D.md "D1 as built". Guardrails: none relaxed; G8 improves, since a sprite-only frame no
longer makes the UI pipeline. References: Heaps' `BLEND_ALPHA` and `setBlendMode` are cited; the
premultiplied translation is recorded as a divergence. Capability grows: seven more 2D blend
modes, app targets in the door's shape, explicit preparation. Test tiers: the blend equations are
T0, stream slots stay T1, pixel identity is T2, creation is a GPU consumer. Compiler: no
workaround, no card needed. §14: the one new over-long import line was wrapped; older long lines
stay P6's. Refuse to merge: nothing once the record lands with its receipt.

**Measured on source tree `75d8022122190f65535078576e483e601c98e6a9` (`c745179`, before this
record update):** `sh scripts/gate.sh --web`, BUILD `35601908`, GREEN with eight explicit skips:
1096 tests plus 299 isolated, D3D11 76/76 unchanged plus three invariants, WebGL2 54 identical /
18 bounded / the same four known-red, every consumer including door blend modes and the four new
aborts, 107 frame functions / 239 callees, 16 PENDING with zero mismatch; web builds 2 351 747 /
2 123 985 B, 69 148 / 69 234 B above the rebased baseline. `sh scripts/gate3d.sh` on the same
tree is GREEN with its one device skip: HUD over the campfire, compose and its control, foreign
registration past 16/8 in both orders, both layers, and every door abort including the two
overflow refusals.

## GPU-door closure — SHIP WITH FOLLOW-UPS, cache ownership not accepted (2026-10-01)

**Verdict: SHIP WITH FOLLOW-UPS for `aea3266..c5dae71`**, built on main `e22b1fc`, approved by
the human on 2026-10-01. The design pass's two must-fix items and every mechanism follow-up were
done inside the slice; what is carried is listed last. The slice does **not** accept the
pipeline cache as a reference owner: that change is parked on a compiler card, and until it
lands the closure is a slice verification, not a unify SHIP. This verdict authorises no land or
push.

**Passes.** The defect pass was `/code-review high` on the branch against `main`, run as a
forked agent; the main session read each finding against the code before acting on it. The
first full gate added two findings of its own. The design pass was a fresh read-only agent,
briefed as the owner for five years, against VOID2D.md "Door closure", "The bar", the
guardrails, TESTING.md and CODE-STYLE §5 and §14; it edited and built nothing.

### Defect pass — nine findings, and two from the gate

- **The filter-target pool kept targets of a lost context**, which the new checked borrows turn
  into a stop on Android: fixed, the pool makes them again (`b75f348`).
- **`beginTarget` read `attachment` raw**: fixed, it checks the generation without a device
  (`6c600c1`), pinned by `tests/aborts/targetOtherContext2d`, red on `182186a`.
- **A premultiplied tile in an image style was premultiplied twice**: fixed by a stop, since
  the UI program has no premultiplied input (`f5e4812`), pinned by
  `tests/aborts/premultipliedStyledImage`, red on `182186a`.
- **A premultiplied-only change was labelled a View break live and a Sampler break by the
  stitcher**: fixed to the stitcher's order (`a0ec69b`); the second finding on the same code,
  `setSampler` carrying the bit into a run, is the same cause.
- **`samplerOf` fell back to sampler 2 on a bad field**: now stops (`e4975bc`).
- **E's pin built new values instead of writing the read copy**: rewritten (`86af1b5`).
- **A sampler from another context was told to call `forgotten()`**: each handle now names its
  own remedy (`62362ec`).
- **`resolvePipelines` duplicates the cache's adoption**: not a defect, left; void2d still needs
  its memo reset on the same event.
- **Gate, allocation stage**: `beginPass` built its stop messages on the render path; the
  messages moved to stop-only functions (`62362ec`).
- **Gate, style stage**: two lines over 100 columns, wrapped with every other new long line
  (`c355533`).

### Design pass — SHIP WITH FOLLOW-UPS, and what was done with each

- **H1, nothing proved the tip green**: the final gate below.
- **H2, an empty depth attachment opened a pass**: `beginPass` stops on a depth attachment with
  no view and a format (`0f6d0bc`), pinned by `depthWithoutView`, red before.
- **M1, `asTexture` and `asHandle` lent 0 for an empty target or sampler**: they stop
  (`0f6d0bc`), pinned by `targetTextureUnallocated` and `samplerHandleEmpty`, red before.
- **M2, a colour effect on a premultiplied source reads it as straight**: predates the slice;
  written into VOID2D.md "Open" with the glow and shadow silhouettes that rely on it.
- **M3, no pixel pin on the sprite program's premultiplied input**: golden
  `mixed/void3dTranslucentTarget` (`c5dae71`); without its declaration it fails on D3D11.
- **M4, E's inline `Mat4` grew every node's paint**: about 80 B before, 128 B inline, 68 B now,
  from the emitted field list; the matrix moved to a scene side table (`77624e3`), and
  `setPaint` cannot move a row (`803e6a3`). Guardrail 2 decided it.
- **M5, record gaps**: the audit's two cross-store owner bugs are named as void3d's; the parked
  cache change is written into its card in full; the record names the parking site.
- **L1, two claims had no saved output**: `out/tmp/paintMatrix/receipt.txt` (the probe built
  before the fix) and `out/tmp/viewCache/receipt.txt` (a `-D` build, then a plain one).
- **L2, the public bridge pass entries and the silent short descriptor**: carried at review
  time, now closed by Door closure J; the coordinator granted the `gpu3d.c` edit to this slice.
- **L3, stale comments**: the ones in `displayList.ms` ("an index and not a flag") and
  `target.ms` (a `beginPass` note left above another function) are deleted; `batcher.c`'s is
  kept, since the sampler table is still indexed by `smooth * 2 + tileWrap`; the one in
  `shader2d.glsl` waits for the next shader rebuild.
- **Answer 4, the references**: h2d already decides premultiplied per draw (`inFilterBlend`),
  so HEAPS.md's row was corrected; GPUI's normalise-at-source is W, and why the bit rides
  `CMD_SAMPLER` is in "Door closure".

### The ten questions, in short

Exits: A, B, C (with H2 and M1), D, E (side table) and the premultiplied declaration are met
with pins; the cache owner is parked. Measurements: the audit re-run, the controls and the
gates match the record. Guardrails: G2 was violated by E's first cut and fixed; G8's new
per-draw checks are pool lookups; nothing quietly worked around. References: the generation
idiom and slot retirement are void3d's; the premultiplied shape is h2d's per-draw decision. The
API exposes the decision to the app and cuts no capability. Tests: every fix has a pin that was
measured red; context loss is exercised by faking a generation, since no device here loses its
context. Compiler: two cards, nothing worked around. §14: new lines wrapped. Refuse to merge:
nothing once the final gate is green on the tip; the cache owner stays open.

**Measured on the tip `7cf741d`, BUILD `5791eadd`, shared box:** `sh scripts/gate.sh --web` ran
every code stage green: 1118 tests plus 299 isolated, D3D11 78/78, WebGL2 56 identical / 18
bounded / the same four known-red, 107 frame functions / 245 callees, 16 PENDING; web builds
2 344 744 / 2 116 929 B, 13 023 B under the D1 follow-ups' on both backends. Its one red was the
record stage: TESTING.md's WebGL2 row did not yet count the new golden. The row was corrected in
the docs commit and checked again against the same run (the gate's own claim string, and
`tests/record/check.ms`: 0 off). `sh scripts/gate3d.sh` on the same tip is GREEN with its device
skip. Logs: `out/tmp/closureGate2/`.

**Carried:** the cache as a reference owner (card
`2026-10-01-ref-struct-interface-field-c-member-access`, or void3d's M24 first), M2, L2, the
shader comment, and a UI-program premultiplied input. The pool's context-loss path is read, not
run, until a device that loses its context is in the gate.

## Cache owner, door closure F — SHIP WITH FOLLOW-UPS (2026-10-02)

**Verdict: SHIP WITH FOLLOW-UPS for `7f8507b..c6876db`**, built on main `2c9060c` (void3d's M24)
under coach-c5's GO `Cache-owner-2c9060c`. It takes the item the GPU-door closure carried, the
pipeline cache as a reference owner, onto the contract agreed with void3d and the coordinator
(VOID2D.md "Door closure" F). The design pass's one blocker was that no gate had run on the tip;
the gates below close it. This verdict authorises no land or push.

**Passes.** The defect pass was `/code-review high` on `main..HEAD` at `1745bdb`, run as a forked
agent told to build, run and edit nothing; the main session read each finding against the code
before acting. The design pass was a fresh read-only agent on `66057ce`, briefed as the owner for
five years, against F, "The bar", the guardrails, TESTING.md and CODE-STYLE §14; it built and
ran nothing. Both ran one at a time on the coordinator's named GO.

### Defect pass — eight findings

- **`releasePipelines` destroyed inside an open pass**, where only close refused one: it stops
  by name too (`1644df0`), pinned by `pipelinesReleasedInsidePass`, which ran to its end with
  its pipeline destroyed before the fix.
- **A closed cache kept its tables** for every alias: close empties them (`8059423`); the T0
  row's emptied-table assertions failed before the fix.
- **void2d's `resolvePipelines` still stamped the cache's epoch by hand**, the duplicate
  `f77a9d6` removed from void3d: it now only compares the epoch to reset its resolved slots
  (`d579d64`). The closure's review left the duplicate because the memo reset needs the same
  event; the reset stays, the forget and the stamp go to `adoptContext`.
- **The gate stage could show a stale run log** after a failed build: the log is cleared first
  and the exe joins the gate's list (`5fdfde6`).
- **VOID3D.md's status line still gave the cache to M25**: swept (`66057ce`).
- **`closed` is writable**: not expressible here; "Open" records it (no module-private field,
  and a `readonly` interface field is a compiler card), widened by the design pass.
- **`declaresBlock` answers false on a closed cache, so `drawItem` could skip a binding**: kept,
  by contract; `drawItem` calls `pipelineFor` first, which stops.
- **(c) marks the epoch stale only after the release, so it cannot catch a broken forget**:
  kept, by contract: a stale mark over live handles leaks real objects on a live device. (c)
  proves adoption through the alias, and F says it is not a device-loss proof.

### Design pass — SHIP WITH FOLLOW-UPS, and what was done with each

1. **The gates had not run on the tip**: the gates below.
2. **`shaderFor`'s closed stop was unpinned**: `pipelinesShaderAfterClose` (`37bcfbd`), with no
   device; its control is red by message only (`out/tmp/cacheOwner/controls.followup.txt`).
3. **`forgetPipelines` was exported with no outside caller**, a way to leak a live epoch's
   objects: module-private (`16f971e`), and its pin went with the export.
4. **The "Open" entry named only `closed` and `generation`**: widened to every field.
5. **Three controls were red by message only**, and the reason for the false queries was
   unwritten: both in F.
6. **Three pins opened a device for an empty cache**: two now open none (`c6876db`); the third
   was the one deleted in 3.
7. **F sat between C and D**: moved after E.

### The ten questions, in short

Exits: the contract's terms and the five axes are met with the consumer, the pins and the T0 row,
red on the struct for (a)-(d) and by controls for the rest. Measurements: the receipts match F
word for word. Guardrails: none touched; G8's cost is one predictable branch per cache call,
off the per-draw path. References: a reference-type cache is Heaps' `PipelineCache` (a `Map`
abstract); close with stop-by-name follows void3d's M25 row; GPUI keeps pipelines per renderer,
as M24 records. Idiom: an interface by value, writers as free functions, readers as extensions,
as void3d's `DrawContext`; nothing cut. The parked item is fixed, not moved. Tests: (a) is a
CPU property kept in the GPU consumer by agreement; every pin can fail. Compiler: no
workaround; the writable field is carded and recorded. §14: clean. Refuse to merge: only before
the gates are green.

**Measured on tree `e9b879b1ceff` (tip `950f274`), BUILD `5791eadd`, shared box:** `sh
scripts/gate3d.sh` is GREEN, 130 stages and its device SKIP, the six cache pins among its 73
aborts; `sh scripts/gate.sh --web` is GREEN with its 8 loud skips: 1128 tests plus 299
isolated, the pipeline cache owner stage, D3D11 78/78, WebGL2 56 identical / 18 bounded / the
same four known-red, 107 frame functions / 245 callees, 16 PENDING, web builds 2 345 812 /
2 118 001 B. Logs: `out/tmp/cacheOwnerGate/`.

**Carried:** every cache field is writable through any alias (VOID2D.md "Open"); `gate3d.sh`
evicts only `*door*` objects from `out/debug/.cache`, so a later `door.h` layout or macro edit
that leaves `pipeline.ms`'s C text unchanged could link a stale object there until the
compiler's object-cache fix is installed (`gate.sh` wipes both caches); the closure-era review
lines that call the cache parked (`REVIEWS.md` "GPU-door closure", `REVIEWS-3D.md` M24) are
history and stay.

## Premultiplied colour effect, image-style input, effect state across a target — SHIP WITH FOLLOW-UPS (2026-10-03)

**Verdict: SHIP WITH FOLLOW-UPS for `1d312e0..db392be`**, rebased onto main `1d312e0` (void3d's
M25) after the review, under the coordinator's GO `void2d-premultEffect-1` and the chain that
followed it. The commits take the
first Open item, a colour effect on a premultiplied source, and the second, the UI program's
missing premultiplied input (VOID2D.md "Door closure" G). They also fix two defects found on the
way: the effect state across a target, and the pairing of a target nested past the save slots.
The gates waited on void3d's M25 land by the lease and ran once it landed, on this arc's final
tree — the receipt at this section's end. This verdict authorises no land or push.

**Passes.**
- The defect pass was `/code-review high` on `1d312e0..8bf9a8d`, run as a forked agent told to
  build, run and edit nothing. The main session read each finding against the code before
  acting.
- The design pass was a fresh read-only agent on `e1a3ee0`. It was briefed as the owner for five
  years, against G, "The bar", the guardrails, TESTING.md and CODE-STYLE §14
  (`out/tmp/premultEffect/designReviewBrief.md`), and it built and ran nothing.
- Both ran one at a time.

**Found before the passes, by G's own golden run.** `filter/afterTintedSibling` moved when G
landed, and every one of its changed pixels got lighter. The cause was older than G:
`beginTarget`/`endTarget` saved `curEffect` but not the rest of the effect state. The scene's
filter composite therefore drew with the previous sibling's grayscale, and its golden had
recorded a grey blur of a yellow subject. It is fixed as its own commit (`08ddc7a`), ahead of G
so it bisects. That commit carries two T1 pins, both red before. The golden was re-recorded only
after a check that does not read its hash: VOID2D.md "A colour effect across a target", and
`out/tmp/premultEffect/yellow.txt`.

### Defect pass — nine findings

1. **A target nested past the eight save slots ended the bracket around it.** This was confirmed,
   pre-existing since P1, and made worse by nothing in this change. Fixed in `c7a1ff2`.
   `endTargetList` counts the brackets it did not record and ends those first. Red before: the T1
   test read depth 0 where 1 is right.
2. **The division magnifies 8-bit rounding at low alpha, and additive targets hold rgb above
   their alpha.** This is not a code defect: it is what premultiplied 8-bit data can hold. It is
   written as a limit in G. The key row stays at alpha ≥ 128 for that reason.
3. **No T1 pin covered `params1.y`.** Pinned in `2c9b16d`. Its control, dropping the lane, goes
   red (`controlParams1.log`).
4. **VOID2D.md's P2 paragraph still described the old gate.** Swept in `e1a3ee0`: a key and an
   alpha-only add now count as an effect.
5. **The shader comment on `viewport.w` was stale.** Reworded in `e1a3ee0`.
6. **TESTING.md was not swept.** The `image/` family gets a D1 row. The WebGL2 row says the two
   new scenes are not captured yet; the gate re-measures it (`e1a3ee0`).
7. **`alphaRampTile` uploads through void3d's `makeImage` and caches nothing.** Kept. void2d's own
   `makeImage` takes a `Ptr<void>`, which a MetaScript function cannot be given from a `Vec`, while
   void3d's takes a `Span` and checks its length. The runner builds one scene per process, so the
   images end with it.
8. **`resumePaint` repeated the restore by hand.** Now one path (`565dac9`).
9. **`setIdentityMat` had one caller.** Inlined (`565dac9`).

### Design pass — SHIP WITH FOLLOW-UPS, and what was done with each

- **F1, the app example combined a colour effect with an image style.** That combination is
  dropped with a log line, so the example drew nothing. It is split into two examples, and the
  combination is recorded in "Open" (`db392be`).
- **F2, a stale test count.** Replaced by the final tree's numbers (`db392be`).
- **F3, the pairing fix and the `params1.y` pin were not in the record.** Recorded (`db392be`).
- **F4, the Limit paragraph overclaimed for a texel with zero alpha.** Corrected (`db392be`).
- **F5, the gates.** Ran once M25 landed, on this arc's final tree — the receipt at this section's end.
- **F6, one source of truth for the effect state.**
  - Whether an effect is set is now derived from the effect row (`52fd1d8`), in the context and
    in `PaintIndex`.
  - `reopenLast` restores through `restoreEffect`.
  - The cached matrix, add and key stay as a cache, written only where the row is. Reading the
    row on every `setEffect` would cost a 24-float read per node on the walk.
- **F7, two depth constants that had to agree.** Now one constant (`8d841b8`). The dead check
  went with it.
- **F8, GPUI's disposition and the reason the bit rides the instance.** GPUI.md has the row, and
  G gives the reason (`db392be`).
- **F9, the yellow check had no receipt.** Saved.
- **F10, three older paths that log or stay silent where the rule says stop.** An image style
  beside an effect, an unmatched `endTarget`, and target overflow. These are recorded in "Open"
  as a design call; G made none of them.
- **Not taken:**
  - The literal offsets 16 to 23 in `restoreEffect` stay. They are the ones `pushEffect` writes,
    and naming them belongs to a sweep of both.
  - `endTargetList` returning `false` for an unmatched end stays silent. It is the F10 item.

### Measured, BUILD `5791eadd`, D3D11 on the shared box

| Check | Result |
|---|---|
| Red before, on `2be9cf5` plus the scene | `image/premultipliedEffect` off in 11 896 channel values (max 48) and 3 072 (max 200); the style scene stopped |
| After | both pair invariants pass at max delta 1, on fresh captures and on the committed goldens |
| Controls | the division cut: 11 896 / 48 and 11 424 / 154; the key left out of `noEffect`: only the key row, 3 072 / 200; the UI branch cut: 11 757 / 49; the `params1.y` lane dropped: its T1 pin red |
| Bisect | the effect-state fix alone captures `afterTintedSibling` byte-identical to the final tree; `722b9ce`'s tree builds, captures the committed effect golden byte for byte, and passes its invariant |
| Full D3D11 golden | four runs; the last, on `52fd1d8`'s tree, is 80 / 80 |
| T0/T1 | 1132 of 1132 |

Receipts are in `out/tmp/premultEffect/` and `out/tmp/failLoud/`. The gates ran once M25 landed,
once each on one fixed tree — `9703390`, `3e114386f394`, BUILD `5791eadd`, with the WebGL2-row
docs commit (`a8b80fb`) changing no code between them: `gate.sh --web` green on every code stage
(1145 + 299 tests, D3D11 82/82, WebGL2 60 identical / 18 bounded / the same four known-red, 107
frame functions / 245 callees, 16 PENDING, web 2 359 062 / 2 131 238 B; its one red was the
WebGL2 row itself, corrected and re-checked against the same run — the gate's claim string,
`tests/record/check.ms` 0 off); `gate3d.sh` GREEN, 240 stages with its device SKIP, 182 aborts.
Logs: `out/tmp/finalGate/`.

## NEON item 1 — caller-owned Scene2D target (2026-10-03)

**Verdict: SHIP WITH FOLLOW-UPS for the design; land remains blocked by the baseline reds.**
This is not a P5/P6 verdict and does not certify the unfinished material consumer in NEON item 5.
The slice is `src/void2d/scene.ms`/`draw.ms` `drawTarget`, `batcher.c` base-pass dispatch and
`tests/integration/sceneTarget.ms`, on the 0.3.0 migration base `8b879aa`.

**Passes.** Two fresh read-only reviewers through omp `functions.task` (reviewer role), sequential:
`TargetDefects` inspected the diff and target/door/replay dependencies and returned no confirmed
defect. `TargetDesign` returned SHIP WITH FOLLOW-UPS and answered the ten work-order questions.
Neither built, ran tests, formatted or edited. The main session checked their findings against
the source and existing native receipts; runtime evidence below is the main session's.

1. **Exit:** caller-owned target draw exists, uses same-frame preparation, leaves no pass open and
   never commits. Wrong size/DPI, empty/released/destroyed/foreign-context/format, stale or
   consumed preparation and an already-open pass stop by name. The native consumer exercises
   `Renderer.openPrepare`/`closePrepare`, not a mock of the scheduling seam.
2. **Measurements:** BUILD `4573591e`, Windows D3D11; the nine-frame consumer exits 0 at @2× and
   @1.5×, seven caller-gated target redraws, full-image RGBA equality with direct replay.
   Raw corner RGBA is zero even for a coloured transparent clear; red/UI half coverage is
   128, the vertex path is within one 8-bit rounding level. Eleven misuse processes terminate
   nonzero with the expected diagnostics. Native suite: 1153/1153.
3. **Guardrails:** no node widening, new owner, command/vertex copy or alternate emitter.
   Painter order, filters, independent sprite path, scissor and analytic AA use existing replay.
   No claim of cross-backend proof is made before the blocked web path can run.
4. **GPUI:** existing upload/command-range replay remains. Public scene-to-image targeting is
   not a GPUI API; the accepted target mechanism is Heaps/Bevy/void3d's, without changing N/W/P
   dispositions. Only command metadata is scanned to request missing offscreen pipelines.
5. **h2d:** pushTarget/popTarget's scene-to-texture capability, with Void's handles and extensions.
   Sokol cannot nest passes, so there is no restoration of an already-open outer pass.
   Demand scheduling and target recreation stay the caller's, as drei/r3f do.
6. **Defects:** item 1 is implemented, not moved. Target identity is separate from GPU-context
   generation; a clean scene still redraws after target recreation. P5 B1 teardown stays parked.
   Item 5's producer contract is recorded; the straight-input lit-textured consumers remain open.
7. **Tests:** GPU integration is the right tier for real attachment liveness, pipeline layout
   and pixels. The reviewer caught the shared comparator's RGB-only limit; this consumer now
   compares packed RGBA for every pixel. Mask/scissor, AA-edge parity, invalid DPI and destroyed
   attachment follow-ups were added and the strengthened consumer rerun successfully.
8. **Compiler:** no new workaround in this slice. Existing parks remain explicit; the campfire
   attribution record is narrowed by controlled experiments, never solved by blind re-baselining.
9. **Style/perf:** sized types, explicit narrowing and existing extension/handle idioms.
   No automated emitted-C no-copy claim: the allocation guard does not yet execute drawTarget.
10. **Refuse to land:** any still-red baseline gate, or a claim that item 1 alone makes
    premultiplied UI material sampling correct. The two material-side shaders still decode
    sampled RGB as straight; NEON.md item 5 records the gap for the next owner.

**Carried follow-ups:** execute this target consumer on WebGL2/devices after Yoga's web linker
gap closes; add an emitted-C allocation consumer before claiming automated no-copy coverage.
The full-RGBA, mask/analytic-edge, invalid-DPI and destroyed-view follow-ups are already taken.
Receipts: `out/tmp/sceneTarget/red.log`, `smoke.log`, `unit.log`, the eleven misuse logs and
the two visual PNGs. The final slice's gate verdicts are recorded separately; these native
receipts are not substituted for a green land gate.

### Exercised gates after the slice

On msc 0.3.0 binary/support BUILD `4573591e`, D3D11, shared workstation:
`gate.sh --web` on the drawTarget rendering code before the capture-PENDING extension passed
1153 suite tests, 299 and 318 isolated tests, the nine-frame target consumer and eleven misuse
stops, all 82 D3D11 goldens byte-identically, nine oracles, allocation 107/29/5 functions with
249 callees, and the record (19 PENDING rows, 0 off). The demo built and ran for five seconds.
It was RED only on the two Yoga-dependent web stages, with six loud skips; WebGL2 conformance
did not run. No passing WebGL2 row or target-backend result is inferred from that failure.

The final full `gate3d.sh` on `8f21f31`, tree `594df9c41ca285a3433987b0e6b70590a26df692`,
is **GREEN with three loud skips** (2026-10-04): 239 PASS lines, 182 abort cases, 1153 suite
tests, 29 PENDING3D rows, 75 oracle agreements and 11 declared divergences, Android arm64
3,778,864 bytes. The skips are unrun GLES3 device and the two exact-held Forward/Anchor
fingerprints, not acceptance of those frames as correct. The protocol has thirteen permanent
controls and actual capture-stage acceptance/rejection/stale-row controls.
Receipt: `out/tmp/sceneTarget/gate3dFinal.log` and `gateReceipt.txt`.
Yoga's missing emcc provider remains the only external blocker to the web/land gate.

## Door closure J — published C pass surface and short bindings (2026-10-04)

**Verdict: SHIP WITH FOLLOW-UPS for the bounded source/native fixes**, `14a7d07` and `71350da`,
on `2bd0601`. No permission to land, fresh combined web/native gate claim, or P5/P6 verdict.

**Passes:** sequential fresh read-only reviewers via omp `functions.task` (reviewer role).
`JDefects` found no confirmed correctness defects; `JDesign` returned SHIP WITH FOLLOW-UPS.
Neither edited, built, tested or formatted. The main session checked the source and receipts;
runtime/compiler results below are its executions, not the reviewers'.

1. **Exit:** bridge begin/commit no longer appear in the published header; door.c's private
   declarations match both implementations. The short bindings check precedes every descriptor
   read. Valid nine-word bindings and the existing minimum-length contract stay unchanged.
2. **Measurements:** BUILD `4573591e`, D3D11: native suite 1153/1153; all 82 goldens
   byte-identical; fresh release `mixedFrame` passes its real 3D/2D composition and two-frame,
   one-screen-pass/one-commit proof. No new perf, allocation or wasm numbers are inferred.
3. **Guardrails:** ordering, table widths, filters, AA, sample control and text unchanged.
   One hot-path integer guard, no new allocation. Other backend runtime execution is not claimed.
4. **Reference:** Heaps Engine's begin/render/end ownership is the applicable seam; the existing
   GPU door retains that owner. GPUI's rendering mechanism and decided N/W/P dispositions do not move.
5. **Capability:** handles, spans and explicit door passes remain; the two C declarations
   remove an advertised bypass, not MetaScript rendering power. No shim or duplicate pass state.
6. **Defects:** the two carried L2 cases are closed in Door closure J, not moved.
   Native bridge environment checks, commit hook and present remain; embed behavior is preserved.
   This is header publication, not an unforgeable native-linker permission boundary.
7. **Tests:** real C consumers, not source text: old bridge begin/commit consumers compile
   (negative pins red), current ones are rejected by undeclared identifiers, and the sanctioned
   door consumer compiles. The abort program calls the real Span wrapper, terminates nonzero
   with its actual/required count, and prints/returns normally if the old silent behavior survives.
8. **Compiler:** no new renderer workaround or B1 bypass. Array extern/Span lowering remains
   the existing FFI idiom. The C compiler selection belongs only to the header-consumer pin.
9. **Style:** sized types, ordinary C guard, process-isolated abort pin and explicit native
   entry; no new shared aliases or forwarding abstraction. All discovered callers migrated.
10. **Merge refusal:** do not claim a combined-tip gate until Yoga's web provider is fixed
    and the requested `gate.sh --web` plus `gate3d.sh` run. Land/push need the human's words.

**Receipt follow-up taken:** the initial Zig syntax-only FileNotFound attempt is explicitly
not red-before evidence. `out/tmp/openPins/pinReceipt.json` records the successful C11 object
compile commands/statuses and diagnostics separately (`before-*.object.log`, `after-*.object.log`),
and the observed nonzero abort status. Native suite, golden and mixed logs are beside it.
**Carried:** renew demo liveness and all combined-tip backend/gate proofs after Yoga answers;
arbitrary C code declaring private symbols or calling sokol directly is outside this public-header
contract. The exact-held Forward/Anchor rows are not certified correct by this review.

## RenderTarget reference owner — NEON item 2 prerequisite (2026-10-04)

**Verdict: SHIP for corrected source tree `3b8c7e0c2d840ae656b6180d8b15ec1f5d244a16`.**
This is not a P5/P6 verdict, complete material-to-target support, a device-loss receipt or land.
The initial other-author pass returned SHIP WITH FOLLOW-UPS on `fa00cced`, with R1–R3 required
before land; the re-review accepted those corrections and F4/F5. F6 remains the inherited
public-owner-field limitation. Final full-chain receipts are separate from the design verdict.

**Passes.** The main-session defect pass read the complete source/caller/test/gate diff over
`f1b55d3`, checked the revised lifecycle and epoch paths, and ran the real native consumers.
The independent design pass and re-review were performed by the separate Claude Code coordinator
session `void-7a`, which did not write this slice. It read the cached 18-path initial diff,
then the corrections, the reference-owner model and actual logs, and built or edited nothing.
The main session verified every finding against source and its own native receipts.

**Corrections taken:**
- **R1:** positive older-epoch same-size controls in `targetOwner.ms` and `targetPresetEpoch.ms`.
  The latter stamps all six target generations, not just colour: a real epoch change makes
  every target stale. A still-current target correctly keeps its same-size storage.
- **R2:** `target.ms` `resize` stops on refused image/attachment/texture storage after retiring
  partial allocations. Zero-size and real pool exhaustion have named-error pins. `render.ms`
  NO_TARGET and every empty filter-result fallback were deleted.
- **R3:** one owner vocabulary, `close` and `isClosed`; all callers and terminal diagnostics
  moved, three abort files renamed to AfterClose, no release shim. Sampler remains a value.
- **F4:** `beginTarget` checks owner state before layout validation; the closed-target pin
  names that lifecycle error rather than an empty attachment.
- **F5:** same-size no-op and terminal close dispositions are in VOID2D.md's owner entry:
  three's no-op preserves contents; M25's terminal close does not take Heaps' reusable dispose.
- **F6 carried:** public owner fields remain writable, as with PipelineCache/M25; the API
  assumes owner-module mutations, not forged fields. No new opaque owner mechanism.

**The ten design questions:**
1. **Exits:** aliases observe one owner, resize keeps identity, close is terminal, old target
   value APIs are gone, and both presets/void2d pool use owner adoption. The producer/holder/
   screen consumer and all misuse processes exercise those transitions, not mock forwarding.
2. **Measurements:** msc 0.3.0 binary/support BUILD `4573591e`, Windows D3D11. Old native value
   repro exits 1 with held 16x16/dead image after owner 32x24; reference repro exits 0 with both
   32x24/live. Corrected owner consumer passes five sampled frames; preset control passes two;
   six env cases terminate nonzero with their exact error. The scene consumer passes nine frames.
3. **Guardrails:** no new renderer, command ordering, blending, AA, node widening or caller
   redraw policy. Closure retires exactly one image/two views for a sampled target; independent
   owner pixels survive. Empty filters no longer conceal storage refusal.
4. **Reference:** Heaps Texture.resize keeps object identity; three setSize supplies same-size
   no-op; F/M25 supply terminal owners. W dispositions name the two differences from Heaps.
   Epoch controls preserve old ids and restore test counts explicitly, not fake device loss.
5. **Capability shape:** an interface owner with explicit allocation/resize/close, in Void's
   handles/owners idiom. Raw view ids still require rebinding after storage changes; M27 owns
   the checked material texture row. This slice does not silently implement or claim that row.
6. **Defects:** value-copy alias staleness is corrected, not moved to the caller. Allocation
   failure is named at resize. B1 Scene lifetime and the exact-held captures remain separate.
7. **Tests:** real image/view liveness, exact counts, GPU pixels, no-op/adoption and terminal
   boundaries; both gate scripts require nonzero exit plus named diagnostics. New comment
   metadata headers were refused, removed, and replaced by the existing SceneTarget env idiom;
   the hook was not changed. Three existing alias abort pins remain permanent.
8. **Compiler:** no workaround or recompiler edit. The readonly owner-field card is carried,
   not revalidated or disguised as enforcement. Hibernal/device execution is not inferred.
9. **Style/perf:** sharing justifies the interface; ownership allocation is at construction,
   resize replaces GPU storage in place. Preset early-outs add one generation read. No new
   timing or automated target no-allocation claim; the existing frame guards retain their scope.
10. **Refuse to land:** without the final full native chain/gate3d and later required web gate,
    or with a claim that generation-write controls prove device loss, raw views survive resize,
    or M27/material alpha sampling is already complete.

**Receipts:** `out/tmp/targetOwner/ownerCorrected*`, `presetEpoch*`, `sceneCorrected*` and
`valueAlias*.log`. The earlier native UI gate on `fa00cced` was GREEN with eight loud skips,
1153 + 299 + 318 tests, D3D11 82/82, nine oracles, demo liveness and record 19/0 off.
It predates R1–R3 and is not the corrected source's final gate.

### Exercised corrected native UI chain

On msc 0.3.0 binary/support BUILD `4573591e`, Windows D3D11, 2026-10-04,
`sh scripts/gate.sh` on code tree `3b8c7e0c2d840ae656b6180d8b15ec1f5d244a16` is **GREEN,
0 FAIL with eight loud skips**: 1153 suite plus 299/318 isolated tests, D3D11 82/82 unchanged,
all six owner misuse rows, the five-frame owner and two-frame preset controls, nine-frame scene
consumer and eleven misuse rows, real demo liveness for five seconds, mixed composition,
nine oracles, and record 19 rows/0 off. Allocation scope is 107 frame/29 rebuild/5 measure
functions and 248 callees; target-owner no-allocation coverage is not claimed.

The skips name unrequested web build/liveness and WebGL2 conformance, unrun GLES3 desktop/
Android and Metal macOS/iOS, unavailable WebGPU readback, and P6's absent wasm size budget.
Web was not rerun through the still-known Yoga provider failure; no backend result is inferred.
Receipt: `out/tmp/targetOwner/gate2dFinal.log`. After this run, the re-review's sole formatting
nit removed one duplicate blank line in `render.ms`, producing code tree
`f8d2ed0adec452cff9e3cc716ee48618d3f887bb`; no runtime code changed.

### Full 3D chain and formatting-only correction

`sh scripts/gate3d.sh` on code tree `f8d2ed0adec452cff9e3cc716ee48618d3f887bb`,
BUILD `4573591e`, D3D11, completed every stage: **247 PASS rows, 183 abort cases,
1153 suite tests, oracle 75 agreements/11 declared divergences, 72 unchanged baseline hashes,
Android arm64 3,791,824 bytes**. Owner/epoch consumers and all six new misuse rows pass.
The three existing skips are exact-held Forward/Anchor and the unrun GLES3 device.

The command's actual verdict is **RED: one style stage**, not a native failure: two imports
in forwardRenderer/pixelArtRenderer were 112 columns. Both the main defect pass and the
independent reviews missed them; this was a shared review miss. The imports were wrapped,
the two new consumer files were added to the same style scope, and their formatting/failure
text was brought under the limit without changing predicates, calls or values.
The existing `run_style` stage then passed all 31 paths, exit 0, on code tree
`ec55e58bdea5e9e30945e2847024ff8630a0cc9f`.

No new compiler/native/full-gate retry followed the machine overload warning. The coordinator
accepted the isolated lightweight style check; both full gates must run again on the final
land tree when Yoga's web provider and capacity permit. Do not rewrite the original raw RED
verdict as a whole-command GREEN. Receipts: `out/tmp/targetOwner/gate3dFinal.log` and
`styleReceipt.txt`. The temporary checker/repro scripts were removed after proof; their
permanent consumers and the gate's `run_style` function remain.

### Optional View paint and the clamped-window guard — SHIP (2026-10-04)

**Verdict: SHIP for `dabfdbc`, `e5602f5`, `d29167e` and `2905c3d`** — NEON item 8's optional
paint and the shared framebuffer guard. Not a P5/P6 verdict or a land.

**Passes.** The main session wrote the slice and ran every native proof; the coordinator
session `void-7a` reviewed `dabfdbc` (colour defect found, R-style corrections taken) and
`d29167e` (cross-platform link defect found and fixed), and accepted the audit dispositions.

**Findings taken:** promotion always starts from a transparent fill and clearing resets it
(RED-before: two nodeCheck pins failed on white/old fills); a sized()-Rect `setBackground`
keeps setting its colour and `clearBackground` demotes it (GPUI style.rs:713, Flutter
container.dart:405); the phantom 2×-X placement was the OS minimum client width (measured 120:
fbTrap asks 1×1 and stops naming "asked for 1x1 but the framebuffer is 120x1"), so the guard
lives in `voidCaptureGrab` against `voidRequestedSize` — the bridges record the requested
size (Win/Web/Embed), Android answers 0×0 and the guard no-ops; `voidCaptureGrabSwapChain`
is deliberately unguarded (host views). storeIdentity moved to 128×96 (grab-only check),
doorBlendModes 96 grabs nothing (exempt), the 120×60 consumers sit at the measured minimum
and are untouched. Mac/Android were not built; the PENDING `macos:voidRunConfigured` row
carries both facts.

**Exercised gate, BUILD `4573591e`, D3D11:** `sh scripts/gate.sh` GREEN with eight loud
skips — 1158 + 299 + 318 tests, 82/82 goldens unchanged, demo liveness, and the new rows:
view paint (four sampled stages), a label background stopping by name, and the clamped-window
trap. Receipt `out/tmp/viewPaint/gateFinal.log`. The frame path's allocation stage passes
unchanged; the two added frame-path branches allocate nothing. gate3d was not rerun: this
slice touches no void3d path and the coordinator waived it.

## P5 re-review — SHIP WITH FOLLOW-UPS (2026-10-05)

**Verdict: SHIP WITH FOLLOW-UPS for P5**, closing the 2026-09-30 SEND BACK. B1 is fixed on the
installed compiler and holds under real churn. The re-review found one more defect in the B1
code (R1 below), fixed with a red-before pin. The follow-up is the post-rebase web gate, which
Yoga's emcc provider still blocks. This verdict is not a land or a push; both stay the human's.

**Passes and scope.** The human asked for the re-review in the main session ("tự review đi",
2026-10-05), not a fresh reviewer agent. The main session read `764060b..dcfa744` (B1 `8c48dd7`,
`97673dc`, `c65c2f5`; R1 `d543f17`, `dcfa744`) against the SEND BACK's unpark conditions, the
ten questions and h2d's `Scene.dispose` (`h2d/Scene.hx:727-730`). It read each release path
(rows, payloads, glyphs, yoga, list buffers, staging, prepared-context metadata, pooled filter
targets, context ids) and wrote probes where a path could not be settled by reading.

### Findings and resolutions

**B1 — Permanent Scene lifetime: fixed.** The compiler fix (recompiler `eacd555b`) is in the
installed BUILD `5c4246fb`. `scene.ms` `close` follows h2d's shape: it releases the list
(`batcher.c` `void2dReleaseList`, buffers retired while a frame is open, staging freed, the
prepared-context entry cleared), closes the filter targets the context owns
(`render.ms` `closeContextTargets`), retires the context id for reuse (`displayList.ms`
`retireContext`), and frees every row through the walk `dispose` already uses
(`node.ms` `freeSubtree`, called from `closeRows` for each live top). The scene and its handles
then stop by name, the same terminal shape as `RenderTarget.close`. Columns are not cleared one
by one, unlike the reverted prototype: their memory is owned by the scene object and goes when
the last handle does, so a new column cannot be forgotten.

The unpark conditions hold on BUILD `5c4246fb`, D3D11: `tests/integration/sceneLifetime.ms`
closes 16 blurred scenes beside a kept blurred scene, with buffers and filter targets back to the
kept baseline after each close and the kept scene's captured pixels unchanged; closing the kept
scene returns buffers to the start and targets to zero. The same churn without `close`
(`out/tmp/b1ctl/noClose.ms`) grows buffers 5 → 35 and targets 4 → 64 over 16 frames. Present,
a node write, a constructor and a second close after `close` each stop by name (gate.sh rows).

**R1 — closing more than eight drawn scenes in one open frame aborted: fixed.** `void2dReleaseList`
retired a closed list's buffers into the vertex-growth queue, whose eight slots are sized for
one producer (1 → 192 MiB by doubling). Scene closure has no such bound. Probe
`out/tmp/b1ctl/closeMany.ms` drew nine scenes in one pass and closed them before commit:
`void2d: releasing list 10 needs 1 retired buffers, 8 of 8 are taken`, exit 127. A host that
unmounts nine textures or windows after drawing would crash. `d543f17` retires closed lists into
their own growing queue (`retireClosedBuffer`), released at the same point as the growth queue,
the next frame begin; the growth queue keeps its reasoned cap. Pin `dcfa744`: the consumer closes
nine drawn scenes inside one open frame and checks the buffers are back after the next frame.
RED on the old batcher (the same abort), GREEN after.

### The ten design questions, where the answer changed

1. **Exits met?** Yes. B1 was the only blocker; the other exits stand as recorded on 2026-09-30.
3. **Guardrails?** The lifetime side of "pay only for current use" now holds for whole scenes.
5. **Capability and API spirit?** `close`/`isClosed` reuse the RenderTarget owner shape; nodes
   keep `dispose`. No convenience layer was added.
6. **Named defects fixed or moved?** B1 is closed; `tests/PENDING.md` scene-retained-lifetime is
   removed. "Known defects" keeps only the `main()` note, which is not a defect.
7. **Test tiers?** T4 now pins permanent scene death (16 closures, survivor pixels, in-frame
   closure, misuse stops).
8. **Compiler workaround hidden?** No. The fix waited for the compiler card; no mask or leaked
   column was used.
10. **Refuse to merge?** No, with the follow-up below.

The other answers (2, 4, 9) are unchanged.

### Follow-ups

- **Post-rebase web gate: NOT RUN.** Void's web build cannot link Yoga
  (`~/metascript/.inbox/yoga/2026-10-03-yogah-has-no-web-branch-voids-wasm-cannot-link-sync.md`,
  Yoga at `ce52e2e`, unchanged). The web lane runs when Yoga answers. Nothing in B1 is
  web-specific, but green on D3D11 is not evidence for emcc.
- **Per-backend shader headers** go to P6 (the human, 2026-10-05): every `.glsl.h` carries all
  backends' text; measured by void3d with llvm-nm on Android at `764060b`.

**Exercised gate:** `sh scripts/gate.sh` and `sh scripts/gate3d.sh` on `dcfa744` (code tree `970c38938f81f7bf5c95d7ecaaf6ab81d9d1edd9`), BUILD `5c4246fb` unchanged before and after, D3D11. gate.sh GREEN with eight loud skips: 1186 + 299 + 318 tests, golden 82/82 unchanged, the scene-lifetime consumer and its four misuse stops. gate3d.sh GREEN: 303 PASS, 0 FAIL, three known skips, Android `libVoidAndroid.so` 3,866,136 B. Landed as a fast-forward of main `764060b` → `dcfa744` on the human's word ("gate xong thì land luôn"); the land skipped the repeat gate because the rebase was empty and this tree is the one gated.

---

# P6 — Modules and hardening

## P6 review — SEND BACK (2026-10-08)

Phase diff `f4a1ddf..` on `wt/void2d-gpui`: about 11 300 source lines in `src/void2d` (generated
tables and shader headers excluded), with P7 BiDi and the text outline on top. Two passes, read
only, by reviewers who did not write the code: a defect pass split four ways (text, BiDi and the
shaper; glyph pages, SDF and outline; colour emoji, SVG, sfnt and GIF; render, profiler and the GL
core path) and a design pass against the nine P6 exit lines. Every finding below was re-read in
the code by the builder before it was written here; a finding the builder could not tie to a
failure is marked *plausible*.

### Defect pass

| # | site | defect | status |
|---|---|---|---|
| D1 | `src/assets/image.c` `void_gif_scan` | stb keeps a frame's disposal for the next frame with no control block, and its `two_back` points before the output buffer (`stb_image.h:7023`); the scan missed the inherited disposal 3, so a GIF of disposal-3 frame 0, a frame with no control block and a third frame read before the heap buffer | **fixed** `407cbda`, two variants pinned in `imageDecodeCheck.ms` (red on the old scan) |
| D2 | `src/void2d/glyph/pages.ms` `void2dGlyphRasterize`, `glyphAtlas.ms` `acquire` | returns void: a sprite ink-box mismatch, a wrong page kind or a dead page logs and returns, and `acquire` caches the blank tile as a success; it also accepts an SDF page | open, builder |
| D3 | `glyphAtlas.ms` `acquireSdf`, `acquireOutline`, `acquireSdfOutline` | a rasterizer refusal after `allocate` leaves the shelf space spent and no tile, so a deterministic refusal burns page space every frame; `acquireColour` discards instead | open, builder |
| D4 | `textLayout.ms` `markShapingBreaks` | a break index outside the text is dropped silently, beside the surrogate-pair case that stops by name | open, builder |
| D5 | `labelText.ms` `shapeStale` | ignores `textShapingOn()`, so a label refused with shaping off stays blank after `setTextShaping(true)` with the same text | open, builder |
| D6 | `src/sokol/bridgeWeb.c` | no `voidProfileInput()` on input events, so input latency never records on the web driver (`bridgeWin.c` `_event` has it) | open, builder; GL core moved onto `bridgeWin.c` 2026-10-20 (docs/SOKOL.md) |
| D7 | `bridge.c` `voidCommit` | the present bracket wraps `voidDriverPresent()`, empty on the web driver (`bridgeWeb.c` `voidDriverPresent`), so present and dirty-to-present stop at commit there | open, builder; the Windows window presents inside the bracket since 2026-10-20 (docs/SOKOL.md) |
| D8 | `profiler.ms` `invalidated` | an invalidation during `Drawing` returns without stamping, so dirtiness raised while recording is lost for the next frame | *plausible*, builder |
| D9 | `graphics.ms` `contourFill`, `draw.ms` `edgeMove` | fills pass no inset limit, so a fill thinner than one device pixel inverts its body under the antialiasing inset | *plausible*, needs a capture, builder |
| D10 | `glyphAtlas.ms` `allocate` | a refused page at the process cap returns `Full` without trying `reclaimPage` | *plausible*, builder |
| D11 | `icon.ms` `maskSide` | an unbounded device length cast to `int32` can wrap to 0 and hide the icon with no refusal | *plausible*, builder |
| D12 | `src/void2d/sfnt.ms` `chooseIndex` | a platform-0 encoding-5 (format 14) record can win the cmap choice, so coverage reads false for every codepoint; stb makes the same choice, so the glyph path agrees | *plausible*, builder |

Checked and found sound by the reviewers: UAX #9 X1-X10 to L2 in `bidi.ms`, the shaper's realloc
and discard paths, every CBLC/CBDT/sbix/COLR/CPAL/cmap offset read, the SVG mask handles, the
animation sheet's int64 layout check, key packing lanes, tile and page bounds, today's page
reclamation, the shader2d uniform lanes and SDF constants, and device-loss re-adoption.
Not defects: paragraphs split at U+000A only (declared in P7), the overlay counted in its own
frame (a measurement choice, to be stated where the overlay is described).

### Design pass — SEND BACK

The record is not reconciled with `tests/PENDING.md`:

- **B1** The P6 Closes line still names `style:line-length`, `backend:webgpu`,
  `conformance:webgl2-pixel-centre`, `shape:inter-mark-pair` and sixteen `shape-cluster:*` rows,
  none closed or re-owned, against the exit "every row owned by P6 is closed or re-owned by name".
- **B2** Exit 5 (`sample_count > 1` on iOS and Android) has no PENDING row and no gate SKIP that
  names the missing device run.
- **B3** Exits 3 and 6 read as met: the wasm budget is object-level only (no linked module, no
  per-backend number), and WebGPU is still a SKIP.
- **B4** Exit 8 (a deferred CJK or emoji family answers coverage without loading) has no test.
- `docs/TESTING.md` and `VOID2D.md` cite `sdf-non-uniform-bound`, closed by `78795b3`.

At that review, atlas bounds, WebGL2 after P3 and mobile `sample_count` lacked measurements.
Later native atlas counters and linked wasm budgets are recorded in TESTING.md "Real-font
native panel" / "Linked wasm text modules"; its "Guardrail 9" records WebGL2. Mobile device
claims still need their own runs.

### Owners and the way back

The builder fixes D2-D7 and B1-B4 on `wt/void2d-gpui`, each with its pin, verifies D8-D12 or
records them as declared with the reason, and asks for a re-review. The web runs stayed owned by
`compiler:bool-span-web` and the linked-budget work. The later linked measurements are recorded
in `tests/bench/wasmBudget.txt` and TESTING.md "Linked wasm text modules".

### Resolutions, before the re-review (2026-10-08)

| # | resolution |
|---|---|
| D1 | fixed `407cbda`: the scan carries the disposal from one control block to the next frame, as stb does; two variants pinned, red on the old scan |
| D2 | fixed `a768e1c`: `void2dGlyphRasterize` returns a refusal code and refuses any page that is not Coverage; `acquire` answers `CoverageBadHandle`, `CoverageWrongPageKind`, `CoverageOutsidePage` or `CoverageBoxMismatch`; the Rgba-page test asserts the code |
| D3 | fixed `a768e1c`: every refusal after `allocate` is cached by key (`GlyphAtlas.refused`, cleared by `dispose`), so the same key is answered with its error and spends no more page space; out-of-memory refusals are not cached |
| D4 | fixed `a074143`: a break outside the text stops by name; abort program `tests/aborts/breakOutsideText.ms` |
| D5 | fixed `0ea7997`: a label reshapes when the shaping switch changed since it was shaped; pinned both ways in `bidiShapedCheck.ms` |
| D6 | fixed `eea1d8a`: the GL core and web window driver counts input for the profiler, as the D3D11 window does |
| D7 | declared: sokol_app swaps after the frame callback returns and has no hook after the swap, so on its drivers (GL core, web) present ends at commit; the D3D11 window and the hosted views present inside the bracket |
| D8 | not a defect: an invalidation during a draw is the renderer's own retry, and ignoring it is pinned by `profilerCheck.ms` "an invalidation during a draw is ignored and the next frame starts clean" |
| D9 | open: needs a capture of a fill thinner than one device pixel before a fix is chosen; queued for the next native slot |
| D10 | fixed `283ab9c`: an atlas under its own limit reclaims its page when the process has no slot left; pinned in `glyphAtlasCheck.ms`, red on the old `allocate` |
| D11 | fixed `ef4c68d`: a device length past 2^20 gives the largest mask side, which the atlas refuses by name as too large, instead of wrapping to nothing |
| D12 | declared: stb's own cmap choice takes the same record, so coverage and the glyph path agree; a font with only a platform-0 format-14 record maps nothing either way |
| B1 | fixed `25b72c6`: the shaper oracle rows declared, the WebGPU and WebGL2 rows owned by the compiler beside the new `web:runs` row, the Closes line now names `style:line-length` only |
| B2 | fixed `25b72c6`: `backend:sample-count-mobile`, owned by the human, and a gate SKIP that names it |
| B3 | fixed `3d85b16`: exits 3 and 6 say what was measured and what waits on `web:runs` |
| B4 | not a gap: `fontCheck.ms` "coverage of a fallback is answered from its summary, with no face loaded" and its two colour-module rows hold exit 8; the exit now names them |

T0 after the fixes, BUILD `1090f789`: all modules 1817 passed, bare 1442 passed. The native gate
runs with the lane B land.

## P6 re-review — SEND BACK on D1 only, then closed (2026-10-08)

A fresh reader checked every resolution against its commit. Everything held but D1: stb applies a
frame's disposal at the top of the next `stbi__gif_load_next` call, and the call that finds the
trailer is such a call (`stb_image.h:6807-6818`, `:6943`), so a last frame with disposal 3 also read
`two_back` before the buffer, and the test that called it safe asserted the wrong reading. Fixed in
`f2b3301`: disposal 3 on any frame after the first is refused; the first frame's disposal 3 still
decodes, because stb defaults it with no image two back. Follow-ups taken in the same land: the
two remaining coverage refusal codes pinned (`glyphPageReleaseCheck.ms`), the sub-pixel fill
finding owned as `graphics:subpixel-fill` (P6), the device skips citing their rows.

The land's first gate went red on the default-layer wasm delta: page reclamation put the live-page
check into every inlined page test. The report moved to a cold helper (`6430a5e`, -393 B) and the
record was raised to 2 256 B wasm32 with its reason (`b4f32da`).

**Verdict: SHIP WITH FOLLOW-UPS.** Landed as main `b4f32da` on BUILD `1090f789`: gate.sh green with
eight loud skips (golden D3D11 117/117, GL core 4.3 115/115), gate3d.sh 339 PASS with three known
skips. Follow-ups: `graphics:subpixel-fill` (P6, a capture first), `web:runs` (compiler card and the
Yoga link), the native-gate and bench-bound rows owned by the human, and the line-length remainder
(void3d's half lands with its next pair).

## P8 review — SHIP after fixes (2026-10-09)

P8 rows 1 and 2 (box fills, the shadow list), the sub-pixel fill fix and `f62f822a`, on
`wt/void2d-gpui` from `30d79e99`. One defect pass, read only, by three reviewers who did not
write the code: box fills and shadows against GPUI (`gradient_color`, `fs_shadow`,
`paint_drop_shadows`/`paint_inset_shadows`, `Style::paint`); the sub-pixel fix (`contourFill`
limits, `edgeMove`, fringe bounds); and siblings of `f62f822a`, any paint path multiplying a
style colour by a promoted Group's transparent node colour. Each finding was re-read in the
code by the builder; every fix carries a T1 pin that fails on the code before it.

| # | site | defect | status |
|---|---|---|---|
| E1 | `graphics.ms` `contourFill`, `draw.ms` `edgeMove` | one scalar limit per vertex, the short side's half: a 10 x 20 rect under scale (1, 0.01) collapsed at 0.1 coverage where its device thickness is 0.2 | fixed `1d7770fd`: a limit per edge normal; pin "a fill thin only after a non-uniform scale" |
| E2 | `graphics.ms` `halfThicknessIfConvex` | area over perimeter is half a triangle's inradius, so a triangle 1.6 px across clamped and lost about 10 % of its ink | fixed `1d7770fd`: the extent along each normal capped by 2A/P; pin "a triangle wider than a device pixel" |
| E3 | `draw.ms` `edgeMove` | a limit of 0 read as no limit, so a rect of no width still inverted to a one-pixel band | fixed `1d7770fd`: zero collapses to no ink; pin "a rect of no width" |
| E4 | `render.ms` `drawBoxShadow` | a drop spread below minus the box's half-extent gave the shader a negative rect (GPUI's `dilate` is unguarded alike) | fixed `d39bab31`: clamped at the smaller half-extent; pin "negative spread" |
| E5 | `boxStyle.ms` `linearFill`/`slashFill`/`checkerFill` | rebuilt the fill from `solidFill()`, dropping a `ditheredFill()` called first | fixed `d39bab31`; pin "ditheredFill before the fill" |
| E6 | `render.ms` `emitBox` | a border-only instance for a visible border colour of no width | fixed `d39bab31`; pin "an inset shadow over a border of no width" |
| E7 | `render.ms` `fringeBounds` | a collapsed fill's miter may reach four times its extent, past the one-pixel bounds; the same gap held at half a pixel before | *plausible*, not fixed |
| E8 | shader `boxFillAt` | a `BoxFill` struct literal with `cell: 0`, a zero slash period or falling stops divides by zero; the constructors refuse them, a literal skipped them | fixed: `setBoxStyle` checks the fill (`boxStyle.ms` `checkFill`) and stops by name; abort entry `tests/aborts/boxFillCellZero.ms` |

Sound, as checked: the lane packing of every mode against the shader; mode isolation of
`filled`; the inline card and the split order giving the same compositing; zero-alpha shadows;
`na` applied once to fill, border and shadow; dashed borders under a fill; the gradient
angle and short-side scaling against GPUI; the dither coordinate taken from the vertex stage, so
the GL y-flip cannot move it; thick shapes unchanged by the limits (`reach <= limit` keeps every
vertex where it was). No sibling of `f62f822a`: `takePaintable` promotes only a Group, every
style colour in `emitBox` is faded by `na` alone, and the `unpainted` early-out requires no box
style.

Recorded, not defects: a sub-pixel dot or square collapses in two dimensions, so its peak is
right and its ink overshoots (P6 "Sub-pixel fills"); `castShadow` appends since P8, by design;
a translucent border showed no fill under its ring. That last one was a divergence from GPUI and
from CSS's border-box background and is closed (VOID2D.md P8 "What a border lets through"). The
gradient angle checked above matched a GPUI defect that GPUI fixed on 2026-12-18 (`edf25d5`); the
box now takes the fixed geometry.

Owed on the native slot: `prim/subpixelFill` moves at its strip ends (each end now insets half
a pixel where it inset the strip's own limit), recaptured with the next gate.
