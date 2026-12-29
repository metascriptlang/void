# bench/web — Void against itself and other web renderers

This is not a test. Nothing here passes or fails, and no gate runs it. `tests/` and the steps of `build.ms`
say whether Void is correct. This directory says how Void feels to an app author next to the
alternatives: bytes to download, time to the first frame, CPU per frame, frame rate, memory. It is kept
up to date so that the comparison can be repeated after any change, on either side.

The layout follows the bench convention proposed for recompiler `src/bench/<area>/` (card
`std-unix-socket`, awaiting the person): `bench/<area>/cases/` holds Void's version of each case beside
the other projects' versions, a runner prints numbers and never fails, and `baseline/` keeps each
measurement with its commit, machine and load. This area is `web`.

## What runs

Each scene is a directory under `cases/`, written once per implementation. All implementations do the same work, and each one uses
its library's usual fast path, because that is what an author of that library would write.

| implementation | what the page downloads |
|---|---|
| `void-wasm-webgpu`, `void-wasm-webgl` | emscripten builds of `cases/<scene>/void/<scene>.ms` (`scripts/build-web.sh`, `--release`) |
| `void-js-webgpu`, `void-js-webgl` | `--target=js` builds of `cases/<scene>/void/<scene>Web.jms`, shipped through `scripts/jsMinify.sh` |
| `pixi-webgpu`, `pixi-webgl` | `cases/<scene>/pixi.js` bundled by esbuild, minified |
| `three-webgpu`, `three-webgl` | `cases/<scene>/three.js`: `WebGPURenderer` from three's WebGPU build, or the classic `WebGLRenderer` |

Library versions are pinned in `package.json`. Each baseline file records them, with Chrome's
version and the msc build.

### `sprites`

- 10 000 sprites of 16×16 px on a 1280×720 canvas at device scale 1.
- Every sprite samples one 32×32 RGBA checker texture, with alpha blending on.
- Starting positions and velocities come from one LCG (`seed * 1664525 + 1013904223`, seed 1, drawn in
  the order x, y, vx, vy). Each velocity component is in [-2, 2] px per frame.
- Every frame, each sprite moves by its velocity and bounces off the canvas edges.
- The app code runs the same arithmetic on every implementation. The parameters live in
  `cases/sprites/scene.js` and `cases/sprites/void/spritesScene.ms`. Each page prints `bench.scene sprites count=… size=…`,
  and the runner refuses a page whose line differs.
- The usual fast path differs by library:
  - Void: one `Scene2D` sprite node per sprite, moved with `setPosition`.
  - Pixi: one `Sprite` per sprite in the stage, with Pixi's own batching.
  - Three: one `InstancedMesh` of textured quads, written with `setMatrixAt`. Three has no batching
    2D sprite path; `THREE.Sprite` would make 10 000 draw calls.

### `spritesMixed`

- The `sprites` scene with four 32×32 checkers of different colours: sprite `i` samples texture `i % 4`, so
  neighbours in painter's order never share a texture. It measures what a texture change costs each library.
- Each page prints `bench.scene spritesMixed count=… size=… textures=4`.
- Fast paths: Void, one sprite node per sprite as in `sprites`; Pixi, one `Sprite` per sprite, its batcher
  binding several textures per draw; Three, one `InstancedMesh` per texture, which draws the sprites grouped by
  texture rather than in painter's order.

### `birds`

- Bevy's bevymark on the web, closure rows S3 and C3 of docs/VOID2D.md: `--count` birds (10 000 unless given)
  of one 256×256 texture drawn at 38.4 px on an 1800×1080 canvas, falling under gravity, in the order they were added.
- Two implementations only, each on both backends. `void-wasm-*` is `tests/bench/benchSpritesMoving.ms`, the native
  half of the same pair. `bevy-*` is `examples/stress_tests/bevymark.rs` of the checkout `BEVY_SRC` names, built by
  `cases/buildBevy.sh`, which patches it to read its arguments from the page. The checkout needs the patches of
  `tests/bench/bevyBase` first.
- The patch also leaves out Bevy's text (bird count, frame rate), which its native half draws, so both pages show the birds alone.
- `BEVY_SRC` must be set for either side, because both draw Bevy's own bird picture.

### `appShader`

- One 128 px picture under an app's own fragment shader that samples it, the web half of closure row F2: Void's
  `benchSpritesMoving.ms` built with `-d:benchMaterial` beside Bevy's `shader_material_2d`. Read its first scene and its
  bytes; one quad says nothing about a frame. Void's canvas is 1800×1080 and Bevy's its own 1280×720.

### `editor` and `terminal`

- GPUI in the browser, closure row T4 of docs/VOID2D.md, the web half of the native pair T1: the two cases of
  `tests/bench/gpuiParity`, on both backends. `void-wasm-*` is `voidEditorTerminal.ms`, `gpui-*` its `gpui/` crate, built by
  `buildGpui.sh web`, which says what it needs. Both read the same two font files.
- GPUI is built with one thread, which its stable toolchain allows. With threads it needs a nightly compiler.
- The canvas is 1280×720. The phases run in turn, five of the editor and seven of the terminal, each 20 warm-up frames and 120 measured ones.
  A page says on the console when a phase ends, and the result has a row for each. Its CPU is the time the page
  itself gives for a frame, as the native pair compares it: GPUI's mutation, draw and present, Void's total. The
  callbacks alone miss GPUI's drawing (0.05 ms whatever the phase, 2026-12-24).
- Chrome keeps its frame limit for this pair, and `BENCH_VOID_EVERY=4` has Void draw in every fourth display frame,
  because GPUI's measured frames come 33 ms apart at 120 Hz (2026-12-24) and a core that rests between frames runs
  them slower. The interval in the result is the one between a page's own frames, so it says whether the two agree.
- On a Mac each phase also says what the page's own process retired a frame, in CPU cycles and instructions
  (`processCount.c`). Judge the pair by the cycles: at 33 ms a frame the time of the same work swung between 2.4 and
  6.6 ms inside one run, on both sides (2026-12-24, `terminal` `perCellRuns`), because the core's clock follows its load.
  A count needs no quiet machine. It holds the bench's own logging too, on both sides.
- `--phases rewrite,perCellRuns` runs those phases alone.

## What is measured, and how to read it

`driver.js` loads before any library. It wraps `requestAnimationFrame`, so one clock measures
every library without changing its loop. The runner (`run.mjs`) serves each page with COOP/COEP
headers, so `performance.now()` keeps its fine resolution; a row whose `isolated` is false had a coarse
timer.

- **gzip KB**: every file the page downloads (JS, wasm), each gzipped with `-9`, then summed. The scene
  has no assets.
- **first frame ms**: from navigation start to the end of the first animation-frame callback. It
  includes download from localhost, compile, and setup.
- **first scene ms**: from navigation start to the first frame whose canvas shows the scene, because a page that waits
  for its picture or its pipelines clears the canvas until then. The paired scenes have it. `driver.js`
  reads a region of the canvas after each frame until it holds two colours, and leaves its own reading time out.
  It looks in animation frames alone, so a page that draws before one, as Void does since `c8544b9a7`, reads up to
  one display frame late.
- **CPU/frame ms**: time spent inside the animation-frame callbacks of one frame, median and p95 over 600
  frames after 120 warm-up frames (`--frames` sets the first number, and a fifth of it warms up). This is main-thread JS and wasm work only. The GPU, and the browser's
  own compositing work, are not in it.
- **main thread ms**: all the time the page's main thread was busy, per frame, from DevTools' `TaskDuration`. It is
  above CPU/frame by what a library does outside its frame callback.
- **frame interval ms**: time between frames, with Chrome's frame limit and vsync turned off
  (`--disable-frame-rate-limit --disable-gpu-vsync`), except beside GPUI. It is the throughput the whole pipeline sustains,
  GPU included: 1000 / interval is the frame rate.
- **JS heap MB**: `performance.memory.usedJSHeapSize` at the end of the run. A wasm build's linear memory
  is not in it.
- **page MB**: `performance.measureUserAgentSpecificMemory()` after the run, a collection first. It counts the
  page's objects and buffers, a wasm build's linear memory included, and nothing the GPU holds.
- **load**: the host's 1-minute load average, the higher of the samples taken before and after each run.
  A row measured beside other jobs reads slower; compare it with its load.

Compare numbers only within one baseline file, or across files from the same host. Headless Chrome on
another machine has another GPU and another clock.

## Running

Bench runs open Chrome on the GPU, so they run on a Mac through the workspace's remote runner, never on
the Mac the person works on:

```sh
~/metascript/.gate-host/run-remote.sh --mac --host m1m --cores 8 --job '<who>: bench sprites' -- \
	bash -c 'cd bench/web && npm ci && cd ../.. && BENCH_HOST=m1m node bench/web/run.mjs --scene sprites --runs 3'
```

- `--only void-js-webgpu,pixi-webgl` picks implementations.
- `--no-build` reuses `out/bench/`.
- `--count <n>` sets the number of birds; the other scenes keep theirs.
- `BENCH_PROFILE_MS=<ms>` records a DevTools CPU profile of each page's first `<ms>` into
  `out/bench/profiles/<scene>-<implementation>.cpuprofile`. A page that times out reports how many frames ran
  and their median CPU.
- `BENCH_VOID_MSCFLAGS` replaces the Void builds' `--release` (`--release --passL=--profiling-funcs` keeps wasm function names
  for a profile).
- `BENCH_VOID_COMMIT` and `BENCH_MSC` name the tree and the msc build in the result, because a remote
  copy has no `.git`.

The runner prints a table, writes `baseline/<scene>-<host>-<date>.json` and keeps a screenshot of
each page's last frame in `out/bench/shots/`, so a number can be checked against what was drawn. Set
`BENCH_HOST` to the machine's workspace name (`m1m`). Commit the baseline file:
it is the history this directory keeps. An implementation that stops records why it stopped instead of
numbers.
