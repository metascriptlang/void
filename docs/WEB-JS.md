# Void on the browser's JS target — size and speed against wasm

The same demo runs in a browser two ways: the emscripten build (`--os=emcc`, `web/wgpu/`, `web/gl/`)
and the `--target=js` build (`web/js-wgpu/`, `web/js-gl/`, `web/void2d.html?js`), both from
`scripts/build-web.sh`. This file holds what was measured between them; the code paths are in
`src/examples/main2d.ms` and `src/examples/main2dWeb.jms`.

## Bytes, main2d (2026-11-03)

Tree `b745b9a755ed612862d7fb57c32acd50f268b956`, msc BUILD `a0f6f1be1e3`, emscripten 5.0.5, macOS.

Commands: `VOID_WEB_DEST=out/sizeShip sh scripts/build-web.sh` (all four backends); for the wasm
split a second build with `VOID_WEB_PRELOAD="--preload-file assets/test.png --preload-file
assets/font.ttf --profiling-funcs"`, then
`llvm-nm --print-size main2d.wasm > nm.txt; node scripts/jsBudgetMeasure.mjs wasm-split nm.txt`.
JS: `node scripts/jsBudgetMeasure.mjs size` on the shipped file and `split` on the msc bundle
(`out/release/main2dWeb-js-<backend>.js`). gzip is `-9`.

What a page downloads, code only (the assets, 434 183 B raw / 223 487 B gzip, are the same files
both ways: emscripten packs them into `main2d.data`, the JS page fetches them):

| backend | wasm + glue, raw | wasm + glue, gzip | JS shipped, raw | JS shipped, gzip |
|---|---|---|---|---|
| WebGPU | 1 241 524 + 139 586 | 451 526 + 33 965 = 485 491 | 920 281 | 210 551 |
| WebGL2 | 1 237 624 + 137 102 | 450 877 + 34 227 = 485 104 | 964 522 | 221 274 |

The JS page is 43 % (WebGPU) and 46 % (WebGL2) of the wasm page's gzip bytes. The wasm build is
the one `build-web.sh` ships, without `--release`, the same profile `tests/bench/wasmBudget.txt`
records.

Split by source directory, WebGPU. JS columns are gzip bytes each module adds to the msc bundle
(before `scripts/jsMinify.sh`, which shrinks the whole by 2.15x gzip); wasm columns are raw code
bytes per function's module, because a wasm file gzips as one stream. The JS column sums to the
bundle's 452 461 B gzip:

| share | JS gzip | wasm raw |
|---|---|---|
| `src/void2d` (2D batcher, text stack: font, glyph, shaper, layout) | 235 528 | 545 104 |
| GPU layer: `src/webgpu` + `src/gpu` + `src/host` + `src/platform` | 129 157 | 152 658 |
| `std` | 41 139 | 8 889 |
| `src/assets` (png, jpeg decode) | 31 926 | 77 574 |
| rest: `src/math`, `src/examples`, `../yoga`, `src/shader`, `src/module` | 14 633 | 87 520 |
| C, libc and emscripten runtime (wasm links yoga's C++, JS its MetaScript port) | 78 | 206 576 |
| data segments | — | 151 329 |

What the split says:

- **std costs JS 41 KB gzip and wasm 9 KB raw.** The JS bundle carries 44 std modules whatever the
  program reaches: compiler card `2026-10-27-js-bundle-carries-all-std` (design).
- **The C runtime is wasm's own cost**: 207 KB of libc, emscripten and Void's C (`window.c`, the
  bridges) that the JS page replaces with the browser's own API.
- **`src/examples` is 82 KB in wasm** because `init2d` and `frame2d` inline most of the demo; in JS
  the same code stays in its own modules.

## JS-only build and bytes (2026-11-04)

Production source at `79c78587`, tree `e2d2d8074a1c03752dd9566c53275c09347077fd`,
msc v0.4.0 BUILD `f357ebc1c7a`, m1m, esbuild 0.28.2, gzip level 9. The real bundles were built
before the last test-only edit; the production script's SHA256 matched the committed script.
No wasm bundle was rebuilt, so the older table above is not a current paired comparison.

One remote call ran the setup contract, then:

```sh
EMSDK_DIR=/void-js-sdk-must-not-be-needed VOID_WEB_BACKENDS='js-wgpu js-gl' \
VOID_WEB_JS_ASSETS='' VOID_WEB_DEST=out/js-endgame-ship \
VOID_WEB_LOGDIR=out/js-endgame-logs sh scripts/build-web.sh
node scripts/jsBudgetMeasure.mjs size out/js-endgame-ship/js-wgpu/main2dWeb.js
node scripts/jsBudgetMeasure.mjs size out/js-endgame-ship/js-gl/main2dWeb.js
```

Both real builds and `node --check` of both shipped scripts passed without an SDK. The final
`sh scripts/buildWeb.test.sh` returned `PASS build-web setup: 4 cases (JS-only without SDK,
GL-only, mixed backends, wrong wasm pin); stub builds, Unix setup branch`. The Windows setup
branch was preserved, not executed by that check. SDK independence is a build result, not a
render or speed result.

| backend | shipped raw | shipped gzip |
|---|---:|---:|
| JS-WebGPU | 1 035 168 | 241 883 |
| JS-WebGL2 | 1 079 819 | 252 234 |

Attribution from `node scripts/jsBudgetMeasure.mjs split out/release/main2dWeb-js-<backend>.js`,
before minification; these gzip-prefix deltas sum to the raw compiler bundle's gzip, **not** the
shipped gzip above. They do not establish which bytes survive minification.

| share | WebGPU gzip | WebGL2 gzip |
|---|---:|---:|
| text/2D (`src/void2d`) | 287 265 | 286 219 |
| GPU/host (`src/webgpu`, `src/gpu`, `src/host`, `src/platform`) | 129 716 | 157 571 |
| std | 45 886 | 45 920 |
| assets | 31 905 | 31 914 |
| rest | 101 675 | 101 686 |

Of “rest”, shader helpers account for 87 051 / 87 055 B before minification. That is an
attribution lead, not proof that all those bytes reach the shipped page. The compiler's
std/DCE and class-display-name inbox cards track the existing size questions; design cards
are not permission to invent a new representation or strip runtime behavior.

### Current byte-cause probe

On the same host/compiler, this small input at `out/tmp/js-dce-reprobe/main.ms` separates
compiler output from the artifact the browser receives:

```ms
class Unused {
	value: int32 = 0;
}
class Used {
	value: int32 = 1;
}
const u = new Used();
console.log(u.value);
```

Build with `msc build --target=js out/tmp/js-dce-reprobe/main.ms --output=default.js`, then
repeat with `--release` and `--danger` into separate files; measure through
`node scripts/jsBudgetMeasure.mjs size <file>`.

| compiler profile | raw bytes | gzip bytes |
|---|---:|---:|
| default | 269 738 | 37 987 |
| release | 269 738 | 37 987 |
| danger | 259 642 | 37 668 |

Default and release are byte-identical; danger is not. The old report that all three profiles
emit the same checks/bytes is no longer true on this probe. No shipping profile was changed.

`sh scripts/jsMinify.sh default.js default.min.js` reduces the default to **5 052 B raw /
1 519 B gzip**; Node prints `1`. Yet the minified script still contains the literal `Unused`,
and the raw class has `static [globalThis.Symbol.for("metascript.typeDisplayName")] = "Unused"`.
This reproduces the existing class-display-name DCE issue, not a measured saving for main2d.
No metadata-stripping workaround or nonshipping removal control was used. The pre-bundle
44-module size does not mean all those bytes reach the browser.

## Bytes and CPU, current (2026-11-22)

msc BUILD `45ec4b08095`, emscripten 5.0.5, gzip `-9`; void tree at `17bbe77d` plus the bench
tooling of `55cf4b21`.

**Bytes, main2d.** `VOID_WEB_DEST=out/sizeShip sh scripts/build-web.sh` (all four), measured on the
person's Mac:

| backend | wasm + glue, gzip | JS shipped, gzip | JS / wasm |
|---|---:|---:|---:|
| WebGPU | 485 234 + 33 773 = 519 007 | 260 215 | 50 % |
| WebGL2 | 484 929 + 34 032 = 518 961 | 271 134 | 52 % |

Re-measured 2026-11-28 on BUILD `91f039d23c1`, void main `63cb5fde`, same command (on m1m; bytes do not
depend on the host): WebGPU 498 049 + 33 773 = 531 822 against JS 255 196 (48 %), WebGL2
497 796 + 34 032 = 531 828 against JS 266 851 (50 %). The two JS-only harness entries fell from
1 353 519 to 390 581 B raw before minification once the bundle stopped emitting host imports that only
compile-time code names (`tests/bench/jsBudget.txt`); shipped, they moved from 131 107 to 124 927 B.
The CPU rows below were not re-measured on that build. Three compiler cards open on 2026-11-28 change
them: entry copies of read-only `TextLayout` readers on JS, a whole-array copy before every
`copyUiInstances` on C, and colour glyph boxes lost on C.

Since 2026-11-03 the JS page grew by 50 KB gzip and the wasm page by 34 KB; the JS split puts the
growth in `src/void2d` (235 → 265 KB gzip before minification) and `src/assets` (32 → 39 KB),
which both builds carry. The JS split (gzip each module adds before minification) next to the
wasm split (raw code bytes per module, `--profiling-funcs` build, `llvm-nm`):

| share | JS-WebGPU gzip | JS-WebGL2 gzip | wasm-WebGPU raw |
|---|---:|---:|---:|
| `src/void2d` | 265 355 | 264 463 | 616 527 |
| GPU layer (`src/webgpu`, `src/gpu`, `src/host`, `src/platform`) | 110 202 | 132 387 | 156 387 |
| `src/assets` | 39 451 | 39 583 | 63 599 |
| `std` | 15 991 | 16 068 | 12 088 |
| `src/examples`, `src/shader`, `src/math`, yoga | 7 714 | 7 624 | 70 129 |
| C runtime, libc, emscripten / data segments | 78 | 78 | 180 310 / 170 232 |

The two columns are in different units (JS gzip before minification, wasm raw code), so they say
where each page's bytes sit, not which share wins; the page totals above are the comparison, and
there JS takes half the bytes.

**Re-measured 2026-12-02.** Same command, run on m1m with msc `ef8b28e0fdf`, void main `480dd45c`
(tree `b1570c79`). The page totals:

| backend | wasm + glue | JS shipped | JS / wasm |
|---|---:|---:|---:|
| WebGPU | 485 473 + 33 773 = 519 246 | 257 036 | 49.5 % |
| WebGL2 | 485 562 + 34 032 = 519 594 | 268 393 | 51.7 % |

The JS split, in gzip bytes before minification:

| share | WebGPU | WebGL2 |
|---|---:|---:|
| `src/void2d` | 259 326 | 258 110 |
| GPU layer | 104 464 | 127 236 |
| `src/assets` | 39 323 | 39 288 |
| `std` | 14 824 | 14 901 |
| `src/examples`, `src/shader`, `src/math`, yoga | 7 501 | 7 557 |
| runtime | 78 | 78 |

The wasm split was not taken again, because m1m has no `llvm-nm`. Every JS share has shrunk since
2026-11-22, by 0.3 % (`src/assets`) up to 7 % (`std`).

**CPU, 10 000 moving sprites** (`bench/web`, `--only void-js-*,void-wasm-*`, m1m, Chrome 149,
3 runs, `bench/web/baseline/sprites-m1m-2026-11-22.json`). m1m's 1-minute load stood at 183-233 on
8 cores during the run, with no process using much CPU: after a crash at 01:01Z over a hundred
system daemons sat runnable (gpu-ms, 2026-11-22). Its GPU rows held steady, its CPU and wall-time
rows did not, so every m1m CPU row in this section is provisional until a healthy host repeats it;
the causes below were confirmed separately, by A/B probes on the person's Mac:

| implementation | gzip KB | CPU/frame ms (p95) | JS heap MB |
|---|---:|---:|---:|
| void-js-webgpu | 209.2 | 11.94 (13.45) | 41.9 |
| void-js-webgl | 219.5 | 7.28 (8.16) | 31.6 |
| void-wasm-webgpu | 427.0 | 1.57 (1.72) | 2.1 |
| void-wasm-webgl | 430.6 | 1.56 (1.72) | 1.6 |

JS takes 5-8x wasm's main-thread time on this page. Chrome's profiler on the JS-WebGL2 page
(headless, the person's Mac, 4 s windows) puts 86 % of busy time in void2d's tree walk
(`drawOwn`, `emitNode`, `emitPlainImage`, `Vec2 * Transform2D`). Its measured cause: msc's JS
backend deep-copies every struct parameter of a function whose body makes any call (822 copies in
the bundle); deleting them by hand halved busy time (2781 / 2321 → 1408 / 1491 ms per 4 s). Compiler
card `2026-11-22-js-copies-every-struct-param-of-a-function-that-calls-anything`, claimed by
compiler-worker. The rest of the gap is mostly copies of struct locals and ternaries that C moves
or aliases, compiler card `2026-10-28-js-copies-where-c-moves` (a design decision for the person).
Aliasing `Math.fround` showed no gain beyond run-to-run spread.

**CPU per flow, editor scenes** (`sh scripts/webFlows.sh`, m1m, load 147-193 on the unhealthy host
above, so provisional; headless Chrome, one run each). Each page is sampled whole, first paint included; a function's self time goes to the flow
of the module msc names it after (`scripts/webBench.mjs` `flowOf`: walk = the void2d tree and emit,
layout = text layout, line break and bidi, shaping = font, glyph and raster, upload = batcher and
the GPU layer, other = std, runtime, browser and GC). ms over the whole run:

| scene, backend | build | first paint | present/frame | walk | layout | shaping | upload | other |
|---|---|---:|---:|---:|---:|---:|---:|---:|
| Editor, WebGPU | wasm | 27.9 | 0.16 | 14.9 | 6.4 | 3.2 | 4.8 | 84.6 |
| Editor, WebGPU | JS | 567.5 | 0.37 | 25.9 | 36.1 | 53.5 | 50.0 | 542.7 |
| Editor, WebGL2 | wasm | 32.8 | 0.07 | 14.7 | 4.4 | 1.6 | 6.4 | 134.1 |
| Editor, WebGL2 | JS | 531.7 | 0.41 | 28.4 | 28.8 | 56.1 | 81.4 | 514.8 |
| EditorTyping, WebGPU | wasm | 27.7 | 1.48 | 138.4 | 25.5 | 5.0 | 2.5 | 114.5 |
| EditorTyping, WebGPU | JS | 550.5 | 269.84 | 340.4 | 203.8 | 49.6 | 50.6 | 33 013.3 |
| EditorTyping, WebGL2 | wasm | 27.4 | 1.34 | 129.8 | 20.0 | 6.4 | 6.2 | 115.6 |
| EditorTyping, WebGL2 | JS | 528.6 | 259.99 | 369.1 | 229.1 | 64.3 | 81.3 | 31 752.0 |

Every flow loses on JS, and "other" loses most. Its measured cause on the typing page: 25 of the
32 s are `msValCopy` of `LaidGlyph` arrays and 6 s GC, because `rowEnd`, `lineIsBidi`, `isBidiLine`
and `runSegments` take the whole `TextLayout` and the JS backend copies it on entry once per line;
the same compiler card as the sprites page. With those entry copies deleted from the bundle by hand,
typing's `present` fell from 367.6 to 8.4 ms and first paint from 688 to 181 ms (headless Chrome,
the person's Mac). The rest, 8.4 against wasm's ~1.4 ms, is not attributed yet; on the sprites page the remainder's
largest items are copies of struct locals and ternaries (card `2026-10-28-js-copies-where-c-moves`).

**Re-measured 2026-11-29** on BUILD `8f13e64429a`, void main `cb6d5e15`, m1m healthy again (1-minute
load about 2 before the run, 12 during it with Chrome running), `bench/web` sprites 3 runs and `sh scripts/webFlows.sh EditorTyping`:

| page, backend | wasm | JS |
|---|---:|---:|
| Sprites CPU/frame, WebGPU (p95) | 1.61 (1.67) | 10.45 (11.29) |
| Sprites CPU/frame, WebGL2 (p95) | 1.59 (1.66) | 5.85 (6.44) |
| EditorTyping present/frame, WebGPU | 1.35 | 19.49 |
| EditorTyping present/frame, WebGL2 | 1.28 | 6.61 |
| EditorTyping first paint, WebGPU / WebGL2 | 27 / 27 | 177 / 132 |

The JS entry copies of the `TextLayout` readers are gone: typing's "other" flow fell from 33 s to 2.1 s
(WebGPU) and 0.47 s (WebGL2). The sprites page is unchanged: its bundle still holds 302 (WebGL2) / 273
(WebGPU) entry copies, and JS takes 3.7-6.5x wasm's time there.

### Sprites gap, attributed (2026-12-02)

These were measured on m1m with msc `ef8b28e0fdf` on void main `d5e6eef8` plus the fix below (tree `0710f801`), `bench/web` sprites, 3 runs
(`baseline/sprites-m1m-2026-12-02.json`). The 1-minute load was 19-29 during the run, from other jobs
and Chrome. The JS medians held across three separate runs that day: 5.83-5.94 ms on WebGPU and
5.92-5.98 ms on WebGL2.

| CPU/frame ms (p95) | wasm | JS | Pixi |
|---|---:|---:|---:|
| WebGPU | 1.62 (1.68) | 5.94 (6.56) | 1.12 (1.22) |
| WebGL2 | 1.60 (1.66) | 5.98 (6.38) | 1.06 (1.19) |

**Fixed in Void at `bccfa140`.** On WebGPU, `writeBuffer` turned a plain-array span into its typed
array with `TypedArray.from({ length }, closure)`, one closure call per float (`typedElements`,
`src/webgpu/js/backend.jms`). That took 30.4 % of the JS-WebGPU page. A loop gives the same values
(84 element-kind, base and offset cases compared in node) at about 20x the speed.

- JS-WebGPU sprites fell from 10.50 to 5.83-5.94 ms.
- JS-WebGPU EditorTyping `present` fell from 19.86 to 5.99 ms.
- JS-WebGPU goldens stayed equal to wasm, 123 of 123.

WebGL2 already used `Float32Array.from(array)` (`typedOf`, `src/webgpu/gl/glCalls/bytes.jms`).

**Where the remaining JS time goes.** Chrome's profiler sampled each page's first 4 s on the same tree,
with identifiers kept (`VOID_JS_KEEP_NAMES=1 BENCH_PROFILE_MS=4000`). Shares are of busy time:

| share | WebGL2 | WebGPU | how it was measured | owner |
|---|---:|---:|---|---|
| struct copies (`msValCopy_*`) | 21.8 % | 22.0 % | profile self time. Before the fix, deleting the 302 / 273 entry copies from the bundle by hand saved 1.2 ms on both backends (5.87 → 4.67, 10.50 → 9.28) | compiler fix `743c3d4e595`, re-measured below. The local and ternary copies: `2026-10-28-js-copies-where-c-moves`, design |
| small struct helpers (`vec2`, `rgba`, `trs2d`, `star_`) | 13.5 % | 15.5 % | profile self time. In node, a helper V8 does not inline costs about 40 % more than its inlined form, from one object per result | compiler card `2026-12-02-js-small-struct-results-allocate-where-c-keeps-them-in-registers`, design |
| GC | 5.4 % | 6.4 % | profile | garbage from the two rows above |
| Void's walk and record (`scanOrder`, `drawOwn`, `emitNode`, `putSpriteInstance`, ...) | 51.6 % | 45.0 % | profile. Deleting 1927 of the 2915 bounds checks by hand changed nothing: 5.81 / 6.06 ms against 5.94 / 5.98 | the code wasm runs in 1.6 ms for the whole frame, spread over about 20 functions with none above 7 %. V8's JIT against ahead-of-time wasm; nothing cheaper to remove was found |
| browser, GPU calls, rest of upload | 7.6 % | 11.0 % | profile | browser |

**CPU per flow, editor scenes, again** (`sh scripts/webFlows.sh`, the same day, host and msc, the fix in the tree,
load 17-20). Total ms over the run, as in the table further up:

| scene, backend | build | first paint | present/frame | walk | layout | shaping | upload | other |
|---|---|---:|---:|---:|---:|---:|---:|---:|
| Editor, WebGPU | wasm | 30.7 | 0.08 | 11.9 | 4.2 | 2.0 | 3.3 | 105.1 |
| Editor, WebGPU | JS | 141.2 | 0.18 | 20.8 | 24.1 | 56.6 | 44.8 | 96.5 |
| Editor, WebGL2 | wasm | 27.3 | 0.04 | 12.9 | 5.6 | 1.1 | 4.6 | 108.0 |
| Editor, WebGL2 | JS | 133.7 | 0.17 | 19.8 | 26.1 | 51.5 | 72.3 | 104.1 |
| EditorTyping, WebGPU | wasm | 28.8 | 1.26 | 125.7 | 19.3 | 6.0 | 4.7 | 80.3 |
| EditorTyping, WebGPU | JS | 132.4 | 5.99 | 331.6 | 171.7 | 60.1 | 48.7 | 378.6 |
| EditorTyping, WebGL2 | wasm | 28.3 | 1.19 | 125.3 | 16.8 | 6.8 | 3.6 | 99.5 |
| EditorTyping, WebGL2 | JS | 133.9 | 6.91 | 344.9 | 192.3 | 64.0 | 79.8 | 496.0 |

The Editor at rest presents in under 0.2 ms on every build. Typing on JS costs 5-6x wasm, the same
ratio as the sprites page. The typing page was not profiled by cause this time. Its walk and layout
flows run the same struct-heavy void2d and text code, so the owners in the table above are the
expected ones there too; that is a judgment, not a measurement.

### After the struct-copy fix (2026-12-04)

msc `0edda49e39f` carries compiler fix `743c3d4e595`. It stops the JS backend from copying a struct
when a callee's write cannot reach it. Measured on m1m on void main `90d379e7` (tree `4fb2b148`), 3 runs
(`baseline/sprites-m1m-2026-12-03.json`; the file name is the UTC date), load 15-18:

| CPU/frame ms (p95) | wasm | JS | Pixi |
|---|---:|---:|---:|
| WebGPU | 1.63 (1.70) | 5.28 (5.94) | 1.13 (1.22) |
| WebGL2 | 1.60 (1.67) | 5.30 (5.69) | 1.03 (1.19) |

JS fell by 0.66 ms on both backends. The bundle's entry copies fell from 302 to 235 (WebGL2) and from
273 to 220 (WebGPU). The per-sprite path (`emitPlainImage`, `drawSpriteAffine`, `appendSprite`,
`pushSpriteInstance`) has none left. A profile of the same build, with shares as in the table above:

| share | WebGL2 | WebGPU |
|---|---:|---:|
| struct copies | 15.8 % | 17.2 % |
| small struct helpers | 14.3 % | 13.9 % |
| GC | 4.3 % | 6.4 % |
| Void's walk and record | 56.6 % | 50.1 % |
| browser, GPU calls, rest of upload | 9.0 % | 12.5 % |

The copies that are left are copies of struct locals and ternaries (`drawOwn`), plus entry copies in
routines whose callee assigns a struct of the same type in place. For example, `setEffect` assigns
into `ctx.curAdd` through `msValAssign`, so a `Color` argument could be that same object.

That copy is the language rule, not slack in the analysis. A struct parameter keeps its value when
the call writes its source, on every backend (recompiler `docs/LANG.md` §Struct Parameter Passing;
`paper/NIM-REF.md` AN-36, an intentional divergence the person approved on 2026-10-21; corpus
`structParameterKeepsItsValueWhenTheCallWritesItsSource`). The reference's JS backend passes the
object by reference (`jsgen.nim` `genArg`) and assigns into it in place (`genAsgnAux`,
`$1 = nimCopy($1, …)`; `jssys.nim` `nimCopy` keeps `dest`, nim `15dd34468`), so the alias shows
there. A probe that passes `ctx.curAdd` itself prints `1` on C and on JS with the copy, and `9` on
JS with the copy deleted by hand.

So only the local and ternary copies are open, under compiler card
`2026-10-28-js-copies-where-c-moves` (design). The small struct helpers are owned by
`2026-12-02-js-small-struct-results-allocate-where-c-keeps-them-in-registers` (design).

The entry-copy count is printed by
`perl -ne '$t++ while /msValCopy\w*\(/g; if (/^\s*(?:async\s+)?function\*?\s*[\w\$]+\s*\(([^)]*)\)\s*\{\s*$/) { %p=map{s/\s|=.*//gr=>1} split /,/, $1; $in=1; next } if ($in && /^\s*(\w+) = msValCopy\w*\(\1\);/ && $p{$1}) { $e++; next } $in=0; END{print "entry=$e total=$t\n"}' bundle.js`.
It runs on the bundle from `msc build --release bench/web/cases/sprites/void/spritesWeb.jms --target=js -d:<webgl2|webgpu>`.

Editor flows on the same build, total ms over the run:

| scene, backend | build | first paint | present/frame | walk | layout | shaping | upload | other |
|---|---|---:|---:|---:|---:|---:|---:|---:|
| Editor, WebGPU | wasm | 28.8 | 0.05 | 13.5 | 8.5 | 2.3 | 3.9 | 57.4 |
| Editor, WebGPU | JS | 129.3 | 0.13 | 20.1 | 29.6 | 54.1 | 32.4 | 87.2 |
| Editor, WebGL2 | wasm | 27.9 | 0.02 | 12.4 | 6.9 | 1.5 | 4.3 | 82.2 |
| Editor, WebGL2 | JS | 132.9 | 0.12 | 18.2 | 25.6 | 52.0 | 60.3 | 95.7 |
| EditorTyping, WebGPU | wasm | 26.6 | 1.20 | 124.1 | 14.8 | 2.2 | 3.4 | 77.7 |
| EditorTyping, WebGPU | JS | 129.9 | 6.32 | 334.5 | 175.3 | 59.5 | 46.7 | 405.2 |
| EditorTyping, WebGL2 | wasm | 28.3 | 1.17 | 126.2 | 17.1 | 1.8 | 5.3 | 102.2 |
| EditorTyping, WebGL2 | JS | 133.4 | 6.57 | 340.0 | 180.9 | 60.0 | 76.0 | 470.9 |

Typing on JS still costs 5x wasm. The fix moved typing within run-to-run spread
(6.32 against 5.99 ms on WebGPU), because the text path keeps its copies for the in-place reason above.

## Remaining proof

Compiler fixes for the three reproduced issues below are delivered in installed BUILD
`56ad1fdf80f`. A `56ad` rerun refused itself before building because an ad-hoc provenance
check parsed the host's BUILD file empty; `run-remote.sh` itself names the msc it provisions
(`run-remote: msc e21c6e7c3666 on rtx`), and the host's own `~/.metascript/BUILD` is a different
build, so that check read the wrong file. The earlier measurements keep their `f357ebc1c7a` scope.

- **JS initialization:** `main2dWeb` draws the whole void2d demo on both backends in pure JS
  (2026-11-22, installed msc `ff8e3b18286`, void main `2fae25df` + this branch, unminified,
  headless Chrome on macOS with SwiftShader WebGL2 and WebGPU): no uncaught error, and both
  screenshots show the demo's shapes, gradients, images, text and clipping; they were not
  compared with the wasm build. The person's own browser and GPU did not take the run:
  Aside quit during the first attempt, with no crash dump. What stood in the way: an omitted
  literal-union descriptor member read `undefined` on JS and `""` on C (compiler card
  `2026-10-27-js-omitted-literal-union-field-is-undefined.md`; recompiler `c5b9d56fb79` now refuses
  the omission, and Void declares the members WebGPU leaves optional as `T | null` since
  `2fae25df`). The WebGL2 frame stub (`tests/js/webgl2FrameHarness.mjs`) passes: one draw over
  244 GL calls. The views harnesses pass (WebGL2 `ALL OK (6)`, WebGPU `ALL OK (22)` on
  `e21c6e7c3666`), and Campfire builds for JS WebGPU (191 modules; not run).
- **Goldens: JS = wasm on 123 of 123 scenes, byte for byte, on WebGL2 and on WebGPU** (2026-11-22,
  headless Chrome on the person's Mac, ANGLE on Metal for WebGL2 and Dawn on Metal for WebGPU, each
  pair captured in one run of `sh scripts/golden-web.sh [--wgpu]` then `[--wgpu] --js`):
  `golden js-webgl2 = webgl2: 123 pass, 0 pending, 0 fail of 123` (tree `6bcbbe85`) and
  `golden js-webgpu = webgpu: 123 pass, 0 pending, 0 fail of 123`. A WebGPU frame is read from its
  canvas in the frame's task (`tests/capture/capture.c` for wasm, `tests/capture/captureApi.jms`
  for JS), because a WebGPU canvas keeps nothing a page can copy after that task: a copy taken
  later read transparent black in the same browser. The WebGPU captures are WebGPU's own: against the
  WebGL2 ones they differ by one level in gradient and border pixels. Two conditions limit it. The
  JS runner was emitted by candidate msc `20c2fd8fa6d`,
  which carries the fix for compiler card `2026-11-20-every-glslstage-macro-call-segfaults-the-checker`;
  the installed build still exits 139 (`VOID_GOLDEN_JS_BUNDLE` hands such a bundle to the script).
  The page ran only with a probe that defines `globalThis.process` before the bundle, because
  `src/shader/program.ms` reaches `std/process` only from the `shaderBuild` macro and the JS
  backend still emits that module whole; its top-level `process.argv` throws in a browser (compiler
  card `2026-10-22-js-comptime-only-import-emits-node-fs`). Every void3d page on JS needs that card
  before it runs in a browser. The WebGL2 run found one
  Void bug: `oglTexSubImage` (`src/webgpu/gl/glCalls/texture.jms`) handed `texSubImage2D` a `Uint8Array`
  for every pixel type, which WebGL2 refuses for `FLOAT` with `INVALID_OPERATION` (both
  `mixed/void3d*Target` scenes). It now takes the view emscripten's `heapObjectForWebGLType`
  (`src/lib/libwebgl.js`) picks for the wasm build.
- **Rerun with no `process` probe, 2026-12-01** (m1m, Apple M1 Pro, installed msc `ebd3d53b875`,
  which carries recompiler `7b8e0a9a3db`: `std/process`'s top level reads browser values without
  a Node `process`; void `fe7fd5f0`; each pair in one run-remote call): `golden js-webgpu = webgpu:
  123 pass, 0 pending, 0 fail of 123` and `golden js-webgl2 = webgl2: 123 pass, 0 pending, 0 fail of
  123`, the wasm side `17 pass, 106 pending, 0 fail` on both. A first WebGL2 run lost one scene
  (`prim/dropShadow`, "the page could not load its assets: Failed to fetch") and passed on the
  rerun. Campfire on JS WebGPU (`VOID_WEB_JS_ENTRY=src/examples/mainCampfireWeb.jms`,
  `void2d.html?wgpu&js&entry=mainCampfireWeb`) passes `scripts/webPresent.mjs`: 4 frames presented,
  90.8 % of pixels differ from the clear colour, no exception. Its bundle is 13.1 MB unzipped
  (every WGSL program; inbox `2026-11-28-campfire-js-bundle-carries-every-wgsl-program`).
- **CPU per flow** was taken again on 2026-12-04, after compiler fix `743c3d4e595` ("After the struct-copy fix" above).
