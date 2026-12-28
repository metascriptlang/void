# gpu-ms — hand-off for the Metal half (G6)

Branch `wt/gpu-ms` of void. This file is the brief a session on macOS starts from. The design
is `docs/GPU.md` on this branch; read it first, then this.

## Intent

Void stops depending on sokol. Everything it took from sokol (`sokol_gfx`, `sokol_app`,
`sokol_glue`, `sokol_time`, the `-f sokol` output of sokol-shdc) becomes Void's own GPU layer in
MetaScript, under `src/webgpu/`. The person's terms (2026-10-22):

- **The API reads and is written exactly like WebGPU / TypeGPU**: `device.createBuffer({ size,
  usage })`, `device.queue.writeBuffer`, `encoder.beginRenderPass`, bind groups, dynamic offsets.
  Only what Void calls exists; a WebGPU feature with no Void caller is left out.
- **Each backend is reached the way sokol reaches it**: chosen at compile time, one module per
  backend, no runtime interface. The body of each backend function is a port of sokol's
  `_sg_<backend>_*` at pin `2e75443d` (`deps/sokol`), traced with `/trace-ref`. A difference
  from sokol is written down with its reason (docs/GPU.md, and the backend module's comments).
- **Replace first, solidify after.** The end-game is the "Done when" below; then the person
  decides whether the branch merges. It is an experiment: never land it into `main`, never
  rebase `main` onto it. `main` stays on sokol.

- **The end-game is better than sokol, not equal to it** (the person, 2026-10-22): Void's own
  layer must beat sokol on performance and on the control it gives the caller. Following sokol's
  mechanism is how a backend starts; where sokol leaves speed or control on the table, Void goes
  further, and says so with the measurement.

Replacement done when: no file under `src/` includes a sokol header or calls
`sg_*`/`sapp_*`/`sglue_*`/`stm_*`, `deps/sokol` is not needed to build, and the goldens and both web
backends render as on main.

End-game done when, in addition:

- **Performance:** every `tests/bench` row is at least as fast on this branch as on `main` (sokol),
  same `msc`, same machine, quiet window, per backend; a row that is slower is a bug with its
  profile.
- **Control:** each thing a Void caller needs and sokol refuses is a WebGPU-shaped call here (for
  example a partial `writeTexture`, a GPU→CPU readback, a buffer bound at an offset), listed in
  docs/GPU.md with the caller that uses it.

## What the Windows half proved (as of `edeb348f`)

| target | backend | evidence |
|---|---|---|
| Windows | D3D11 (`src/webgpu/d3d11`) | door goldens 120/120 against `tests/golden/d3d11`; WARP check `src/test/webgpuD3d11Check.ms`; index 134 files / 1884 tests green at `b0be359b` |
| Windows | GL core 4.3 (`src/webgpu/gl`, `-d:voidGlCore`) | `src/test/webgpuGlCheck.ms` 304/304; `sh scripts/golden.sh --backend gl` 94 pass + 26 pending (within `tests/PENDING.md` budgets), 0 fail of 120 |
| Windows | Vulkan (`src/webgpu/vulkan`, `-d:voidVulkan`) | `src/test/webgpuVulkanCheck.ms` 16/16 and `tests/integration/vulkanSwapchain.ms` PASS on the GPU, tree `f6fe0d70`; `msc check` for Windows, Linux and Android; window host passes the 2D goldens, tree `782b2325` |
| Browser | WebGPU (`src/webgpu/wgpu`, `-d:webgpu`) | `scripts/build-web.sh`, headless Chrome shows the full void2d demo |
| Browser | WebGL2 (`src/webgpu/gl`, GLES3 path, `-d:webgl2`) | same page, same picture outside the animated node tree |
| Android | GLES3 (`src/webgpu/gl`, `OGL_GLES`) | check-only: NDK clang `-fsyntax-only` clean, `msc check --os=android` 114 modules; never linked or run |
| Android | Vulkan (`src/webgpu/vulkan`, `-d:voidVulkan`, views on `src/sokol/bridgeAndroidVulkan.c`) | link-only: the campfire `.so` built with NDK clang needs no EGL or GLES and resolves under `voidJni.c` with `--no-undefined`, tree `9c872362`; never run on a device |

On those targets nothing includes sokol any more. The windows are Void's own: Win32
(`src/platform/win32/`, ported from `sokol_app.h`), browser (`src/platform/web/`), Android EGL
(`src/sokol/bridgeAndroid.c`). The clock is `src/platform/clock.h` (sokol_time's four readings,
`mach_absolute_time` included).

## The map

```
void2d / void3d  (render layers, unchanged contract)
   │  door.h: flat descriptor words, uint32 ids, programs and layouts registered by index
src/gpu/doorGpu.ms        the door, MetaScript; C reaches it via @exportName (prototypes in door.h)
   │  uniforms: one 4 MiB buffer, 256-aligned dynamic offsets, group 0
   │  textures + samplers: group 1 bind groups from a cache (sokol's _sg_wgpu_bindgroups_cache)
src/webgpu/device.ms      the facade: `when` picks ONE backend module at compile time
src/webgpu/types.ms       WebGPU-named descriptors and handles (values, pool ids)
src/webgpu/<backend>/backend.ms + <backend>.{c,h}   logic in MetaScript, driver calls in thin C
src/platform/swapchain.h  the window hands the door its frame target (6 getters)
```

Shader modules are generated, not hand-written: `scripts/regen-shaders.sh` runs
`tools/irPrograms.ms`, which prints them from the shader IR, and writes `src/void2d/shader2dModules.ms`, `src/void3d/programModules.ms`,
`tests/integration/gpuCopyModules.ms`. **They already carry MSL for `macos` and `ios`** (a
`when (macos)` / `when (ios)` branch per module), with `nativeSlot` = the MSL
`buffer`/`texture`/`sampler` index for each WebGPU binding. Any host regenerates them;
`bash scripts/regen-shaders.sh --check` must say every output is fresh.

## G6 — what the Mac session builds

Port order follows the Windows one: the backend, then the window bridges, then the goldens.

1. **`src/webgpu/metal/`** — `backend.ms` + `metal.m` + `metal.h`, a port of `_sg_mtl_*`.
   - The backend exports the same 49 functions as `src/webgpu/d3d11/backend.ms` (`setup`,
     `shutdown`, `createBuffer` … `drawIndexed`, `swapchainTexture`, `liveCounts`, …) and the
     same `NativeEnvironment` / `NativeSwapchain` structs. Copy its shape; diff against the GL
     and D3D11 ones when a choice is unclear.
   - Objective-C methods cannot be called from MetaScript, so `metal.h` is opaque typedefs plus
     plain C prototypes, one per driver method, and `metal.m` implements them (docs/GPU.md
     "Native calls"; `d3d11.c`/`gl.c` are the pattern).
   - Uniforms: a real `MTLBuffer`, 256-byte alignment on macOS and 16 on iOS, bound with
     `setVertexBufferOffset`/`setFragmentBufferOffset` per block (sokol `:16958`, `:17557`).
   - Pass commands execute as they come, as sokol and the D3D11/GL backends do (docs/GPU.md "Why
     this shape", last bullet).
   - Fail loud: an unhandled descriptor value stops with a message naming the member.
   - `src/webgpu/device.ms`: add `else when (macos || ios) { import * as backend from
     "./metal/backend.ms"; }`.
   - A check like `src/test/webgpuD3d11Check.ms` / `webgpuGlCheck.ms`: `src/test/webgpuMetalCheck.ms`
     on the system default device, run on its own with `msc test` as those two are (they are
     not in `src/test/index.ms`, because they need a GPU).
2. **`src/sokol/bridgeEmbed.m`** (macOS: the Cocoa `voidRun` window and the host-view driver).
   It already owns its window and `CAMetalLayer`; only the GPU part moves.
   - `setupMetal` → `doorSetup((__bridge void*)g_device, NULL, DOOR_PIXEL_FORMAT_BGRA8, <depth>,
     samples)` + `doorValid()`.
   - `voidDriverSwapchain` / `voidPlatformSurfaceSwapchain` → the six `src/platform/swapchain.h`
     getters (render view = the MSAA texture when samples > 1, else the drawable's texture;
     resolve view = the drawable's texture when MSAA; depth view when there is one).
   - Patterns to copy: `src/sokol/bridgeWin.c` (`doorSetup` at :245, the getters at :513–542),
     `src/sokol/bridgeAndroid.c` (commit `7f3da43b`, a host-view driver onto the door),
     `src/sokol/bridgeWeb.c` (context loss → `doorShutdown` + `doorSetup`).
3. **`src/sokol/bridgeIos.m`** — the same move for the React-Native host views.
4. **`src/sokol/views.h` / `views.c`** — delete the `sg_swapchain` branch, so no platform
   (Linux included) reaches a sokol include.
5. **`src/sokol/gpu.ms`** — the `when (macos)` block drops `@link("./sokol.o")`; the
   `-I../../deps/sokol` line goes. Delete `src/sokol/sokol.m` and
   `scripts/build-sokol-macos.sh`.
6. **Goldens on Metal** — `tests/capture/capture.c` has no Metal readback (PENDING
   `backend:metal-macos`): read the drawable back through a blit to a shared `MTLBuffer`
   (`bridgeEmbed.m` `captureDrawable` already does it for a PPM). Then `scripts/golden.sh
   --backend metal` judged against `tests/golden/d3d11` under the cross-backend bound, like
   `--backend gl`; the D3D11 set stays the one authored set.

Verify on the Mac: `msc test src/test/webgpuMetalCheck.ms`, then the index
(`msc test src/test/index.ms`), then the Metal goldens, then the void2d demo
(`msc build src/examples/mainSokol2d.ms`) and the campfire example, looked at on screen. Before
claiming "sokol-free": `nm <exe> | grep -ci " _\?\(sg\|sapp\|sglue\|stm\|slog\)_"` must print 0.

## From the Mac (2026-10-22)

G6 steps 1–6 are committed ("feat(webgpu): add the metal backend" onward, msc BUILD `794e1579a`)
and pushed to `wt/gpu-ms`. `webgpuMetalCheck` and the index are green; the void2d demo
and campfire draw under `MTL_DEBUG_LAYER=1` with no validation message; `nm` finds no sokol symbol.

- **Goldens:** `golden metal: 15 pass, 87 within bound, 18 fail of 120`. A sokol Metal build of
  the merge base with the same readback captured 58 of those rows byte-identical to this backend,
  so the 18 are the Apple GPU, not the port. How to record them waits for the person.
- **Bench (2026-10-23, M1, msc `794e1579a`):** 5 interleaved pairs, sokol Metal at the merge base
  `6d577fd` (plus `8b9c152`, which the current `msc` needs) against this backend. Every counter row
  passes; median `present.ms` (CPU of `scene.present`, GPU time not measured): ui 0.065 → 0.059,
  sprites 0.068 → 0.051, text 0.061 → 0.054, editor 0.064 → 0.050, scroll 0.076 → 0.077. The ranges
  overlap, so this shows no slowdown, not a win.
- **Shared files you pick up on rebase:**
  - "fix(gpu): leave the door's uniform ring out of the live buffer count": `doorLiveBuffers`
    leaves the door's own uniform ring out. meshLod failed on Metal with "close left GPU resources live"; the ring is a `createBuffer` on every backend, so run
    meshLod on D3D11 and GL after the rebase.
  - "fix(webgpu): return an invalid handle when a metal pool is exhausted" ports your `7a2f63d`
    to Metal.
  - "test(void3d): run the textured frame checks on metal readback" lets `texturedFrame` run its
    pixel checks on Metal readback (backend 5); deviceLoss3d passes all three presets there.
- **Integration on the Mac** (gate flags): all pass except three that fail the same way on a
  sokol Metal build, so they predate this branch: retainedReplay hangs, viewPaint "stage 1:
  demoted background still paints", mrtBlend "backdrop normal is 2155937649". deviceLoss (svg,
  colour, both misuse modes) passes now that `bridgeEmbed.m` has `voidLoseContext`.
  colourSampler and fontPanel accept backends 1 and 4 by design; fbTrap exits 0 because macOS does
  not clamp a 1×1 window (sokol behaves the same).
- **For the Windows side:**
  - D3D11 `writeBuffer` (`src/webgpu/d3d11/backend.ms:858`) does not refuse a second write over
    bytes the frame already wrote; Metal stops there. Same sokol rule, enforced on one side only.
  - Per draw item, void3d calls `applyPipeline` and every uniform block again
    (`src/void3d/draw.ms:1598-1610`), and `doorApplyPipeline` always calls `setPipeline`
    (`src/gpu/doorGpu.ms:631`). Backend-independent; under the end-game it is a candidate to beat
    sokol, measured with a 3D bench row first, and it belongs on `main` as much as here.
- **References by layer** (checkouts on the Mac): sokol `2e75443d` for backend bodies; wgpu-hal
  (`~/projects/wgpu` `4fb3cca`) for WebGPU-to-native semantics and a future D3D12/Vulkan; Bevy
  (`2bddbdfd7`) for renderer mechanisms (its `batched_uniform_buffer.rs` caps uniform arrays at
  4 KB on WebGL2); Heaps (`25f9a88f`) for render concepts (`Engine.hx:90-111` picks its driver
  with `#if`, as `device.ms` does); Mach sysgpu (`4be8e50`) for the shader compiler.

### 2026-10-23

- **Goldens recorded:** the 18 Apple GPU rows are `golden:<scene>@metal` budgets in
  `tests/PENDING.md` (the person chose per-row budgets); on the 2026-10-22 captures the comparator
  gives `15 pass, 105 pending, 0 fail of 120`. A fresh run waits for the msc header fixes.
- **3D harness renamed:** `tests/capture3d/capture.{c,h}` is now `capture3d.{c,h}`, and
  `scripts/gate3d.sh` writes `@include("capture3d.h")`. Two headers named `capture.h`
  (`tests/capture/`, `tests/capture3d/`) in one program let the C compiler take the wrong one
  through the `-I` order; msc 2a4be982a changed that order and the textured entry stopped
  compiling. It also reads the macOS Metal drawable back now. Run gate3d once after the rebase.
- **3D consumers on Metal:** texturedFrame, unlitFrame, cameraRigFrame, perspectiveFrame,
  reparentFrame, gltfFrame, gltfColour and viewTeardown accept backend 5 and pass on the M1
  (gltf ones built with the msc before 2a4be982a, whose header bug they hit). Their frames do not
  match the D3D11 hashes in `docs/baselines3d.sha256`: that manifest is D3D11 bytes, and how
  gate3d judges a Metal frame is an open question for the person.
- **iOS from main:** the iOS app driver and its follow-ups (`a32dd50`, `3ac71dd`, `9d451e3`,
  `b6798c9`, `1a70a1c`, the demo `cb32d23`/`31de1bc` and its docs) are cherry-picked here.
  `src/platform/appEvent.h` gained `touchCount` and `touches[VOID_MAX_TOUCHPOINTS]`
  (`VoidTouchPoint`: identifier, x, y, changed), and `appWindow.c` the touch, safe-area and
  keyboard getters. The win32, linux and web drivers memset the event, so they report 0 touches;
  the Android driver (`86425bf`, yours) fills them when you pick it. `bridgeIosApp.m` builds
  `VoidAppEvent` and runs on the iOS simulator (iPhone 17 Pro, iOS 26.5): it draws, delivers
  focus/suspend/resume, and `loseContext()` rebuilds the door (generation 1 → 2). Touch and keys
  were not driven: the Mac has no tool here that taps the simulator.
- Partial `writeTexture` on Metal: ported since, see `docs/GPU.md` "Metal".

### 2026-10-23, main merged into the branch

The person's call: merge main in now, and land the whole branch as the step that retires sokol
everywhere. The merges take main up to `cc2dae57` (platform faces included). What changed
for you:

- **Frame admission from main (`e65f562a`):** `voidViewReady`/`viewReady`, and
  `voidPlatformSurfaceReady` in `frameView`. The D3D11 DXGI frame-latency waitable is
  `voidWindowAwaitFrame` in `windowSurface.h`. Metal's `tick` admits a frame through
  `presentGate.m` before `nextDrawable`. The simulator SDK has no `addPresentedHandler:`, so on
  the simulator the gate admits every frame.
- **Web MSAA from main:** `bridgeWeb.c` takes `voidViewsSampleCount()` for both views. The WGPU
  render view is the MSAA view when there is one, and `viewResolveView` gives the resolve target.
- **Kept deleted:** `src/gpu/door.c` and `shader2d.glsl.h`. Main's "no shader variant" message
  (`086de590`) has nothing to port, because a missing target is now a compile error: there is no
  `when` branch in the generated module.
- **Goldens:** main's single `conformance:metal-gpu-rounding` row is replaced by the branch's 18
  `@metal` budgets, which cover the same scenes. `regen-shaders.sh` reads its language list from
  `src/shader/program.ms` `SHDC_LANGUAGES`, as main does.
- **Capture:** `voidMetalReadDrawable` was the only macOS readback (since 26da77a9 the Apple capture reads through `doorReadScreen`). Main's sokol
  `voidWindowReadRgba` is gone, and `VOID_CAPTURE_SLOTS` is 3, as on main.
- **Measured on the Mac (msc `fce7770d3`):**
  - `msc test src/test/index.ms`: all-off 1931/1931, all-on 2323/2323.
  - `webgpuMetalCheck`: 304/304.
  - framePacing, layerSlot, paintedSlots, screenOver: PASS on Metal.
  - The iOS demo draws on the simulator.
  - `scripts/build-web.sh`: both backends built.
  - `nm` sokol count 0 on the mac and iOS builds.
- **Golden metal on the merged tree:** `15 pass, 105 pending, 0 fail of 120`. gltfColour and
  viewTeardown PASS on Metal. The other 3D frame consumers were not run this time: they need
  gate3d's generated entries.
- **`viewTeardown` was red after the merge, on main's side:** since main `65d44234` a
  `ForwardRenderer` holds two materials (copy and over), but the test checked for one.
  `3fc22de6` compares the survivor with the counts it had when it was made. On D3D11 the
  `views` row of gate3d should have been red the same way.
- **Metal adopts `src/webgpu/pool.ms`** (`31966549`): the same diff shape as D3D11. Pool
  exhaustion now stops by name instead of returning id 0.
- **Not measured on Windows:** the merged tree.
  - Please run your index and the WARP pins.
  - Watch `windowSurface.h`, `bridgeWin.c`, `windowGl.c` and `views.h`: they auto-merged the DXGI
    waitable.

### 2026-10-23, gate3d on Metal: please commit the 3D baseline images

The person chose how gate3d judges a Metal frame: as golden 2D does. The D3D11 frames are the
authored set, and a Metal frame passes within the cross-backend bound (docs/TESTING.md
"Guardrail 9") or within its own `golden3d:<baseline>_<frame>@metal` budget row in
`tests/PENDING.md`. That needs the D3D11 images, and only your machine renders them.

- **Ask:** commit `tests/golden3d/d3d11/<baseline>_<frame>.png` for every key in gate3d's
  `baseline_names` (18 baselines × frames 1 6 11 16, at their capture size: 1280x720 for the
  campfire entries), converted from the
  `out/tmp/capture/<key>.ppm` copies whose SHA-256 matches `docs/baselines3d.sha256`. Please
  convert only a matching copy, and check that each PNG decodes back to those bytes. For a key
  `tests/PENDING3D.md` holds (`capture-m14forward`, `capture-m16anchor`), please also commit
  `<key>.held.png` from the frame whose hash is the row's held fingerprint. While the row holds,
  Metal is judged against what D3D11 draws now.
- **The Mac side:** gate3d's capture stage on Darwin compares against those PNGs instead of the
  hashes, through the 2D comparator's judgement and budget parsing. Until the PNGs exist, every
  Metal capture row fails and names the missing image.
- **Haro and Neon on the branch (Mac, msc `fce7770d3`):**
  - Haro builds and runs `--smoke` on Metal, and the shell answers. It drew 965 frames;
    the same Haro on main's sokol drew 991, and both drew 169 frames in 2 s of idle.
  - Neon `voidFrames`: 60 frames at a mean gap of 8.3 ms. An idle window draws nothing, and
    60 frames that change nothing draw 0.
  - Neon `voidDraw` draws and receives pointer input.
  - `nm` finds 0 sokol symbols in all three.

### 2026-10-23, the first full Mac gate on the branch

Run on `17c5a033`, msc `a0eba215c`. `gate.sh`: 17 FAIL, and 6 of them were not in main's Mac
baseline (`~/metascript/.wt/baseline/void-mac-5dfb8ed.fails`). Golden metal: 15 pass, 105
pending, 0 fail of 120. `gate3d.sh` had never run on a Mac: 51 FAIL. The fixes below are on the
branch. Each one is checked here per file; the full gate has not run again yet.

- **Changes that reach your side:**
  - `d30e92cd`: `src/sokol/gpu.ms` imports `../gpu/doorGpu`. The bridges call the door, and an
    entry that imported only `gpu.ms` (`fbTrap`, `viewIdAfterRecreate`, `viewSlotsRetired`,
    `mainCardTable`) failed to link. On Windows, `bridgeWin.c` calls `doorShutdown` the same way.
  - `403ebda7`: the `tests/aborts/writeBufferRewrite*` programs open `openTestDevice()` from
    the new `src/test/testDevice.ms`. That is WARP on Windows, built as before, and the system
    device on macOS. Not built on Windows yet.
  - `c571a1ae`: the multi-line HLSL and GLSL literals in `webgpuD3d11Check.ms` and
    `webgpuGlCheck.ms` now use `\n`. gate.sh's string-literal style check refused them.
  - `4c041828`: `doorShortPassDescriptor` and `doorShortPipelineDescriptor` import
    `doorBeginPass`/`doorMakePipeline` from `doorGpu`. They had declared them as C externs, and
    clang refused the implicit declaration.
  - `15b1a429`: `mrtBlend` accepts the facing normal as either `0x7F7FFF71` (D3D11) or
    `0x8080FF71` (Metal). The value 0.5 is a unorm8 tie, and the two backends round it apart.
  - `ae4ec7af`, gate3d:
    - Every `msc build` there now names its `.exe`, because msc on the Mac writes no suffix.
    - On macOS the capture entries run `voidRunConfigured(1280, 720, 1, 0, …)`: the Mac window
      driver renders at 1 sample, and a retina screen would double the size. Windows still
      runs `voidRun`, so your hashes stay the same.
  - Earlier on the branch: the `stopOnUnported*` helpers in `types.ms` are gone, except
    `stopOnUnportedShaderBindings`. `voidMetalReadDrawable` is gone. Compute-pass timestamps
    stop by name on Metal: Metal samples a compute timestamp only at a dispatch boundary.
- **Still red, needs you or the person:**
  - **Pool exhaustion as a test trigger:** `RenderTarget refused-pool` (gate.sh and gate3d) and
    `churn` (gate3d). Both expected the backend to run out early and return id 0, which the
    door then names. Since `0c9b0fe8`, the 65535-slot pool stops in the backend instead (on
    Metal: `view pool exhausted`), and memory never runs out first. Do these pass on D3D11? If
    so, what runs out there? Either the expectations follow the pool's own stop, or the tests
    need a smaller pool. Which do you prefer?
  - **gate3d `allocation`:** it looks for `<fn>__M…` in the emitted C. msc `a0eba215c` names a
    function `<fn>__srcZvoid3dZsceneOms_u0`, so `syncWorld` "has no body". This is a harness
    against compiler naming, the same on any host with this msc.
  - **gate3d `style`:** 15222 lines over 100 columns. Most of them are in the generated
    `src/void3d/programModules.ms`.
  - **gate3d `oracle`:** six `tests/oracle/*.cases` disagree with real Heaps. Not traced from
    the Mac.
  - **Known on main's Mac baseline, not chased:** view paint, two views, host-view samples
    1/2/4/8, D3D11 golden and its TESTING.md row, GL core 4.3, wasm delta, bare build, and the
    fb trap's clamped-window message (it builds again now).
  - **gate3d captures:** they run and are compared on Metal, and fail only on the missing
    `tests/golden3d/d3d11/*.png`. Perspective, textured, gltf, pick and bench pass their
    semantic checks on Metal.

### 2026-10-25, after `a93fda2b`

- `a93fda2b` passes `msc check` on all eight targets. Metal now has the same refusal
  (`37b0351c`), pinned through `draw` and `drawIndexed` by `src/test/metalFirstInstanceProbe.ms`.
- MSL `[[instance_id]]` includes `baseInstance`: on an M3 Max, `baseInstance` 5 reads 5. The
  comment in `types.ms` now puts MSL beside WGSL (`9e634be0`). Metal refuses anyway, as wgpu
  does, so a program gets the same result on every backend.
- **Needs you:** nothing sets `GPUShaderModuleDescriptor.readsInstanceIndex` yet, and Shady's
  reflection does not either. Until it does, the refusal fires on no backend for a Shady shader.
- From the "known on main's Mac baseline" list above, these now pass on the Mac when run directly:
  - two views, and host-view samples at 1/2/4 (`12235d6d`, `a1b1414b`);
  - 8 samples, which Apple GPUs refuse by name; gate.sh passes that refusal (`6a1ba44d`);
  - the fb trap: a 1x1 window is not clamped on macOS, so the Mac asks for one larger than the
    screen (`1537d62b`).

- `scripts/gate.sh` ran no backend check: `webgpuMetalCheck.ms`, `webgpuD3d11Check.ms` and
  `webgpuGlCheck.ms` ran only by hand, so a backend regression reached the gate only through the
  goldens. On the Mac the gate now runs `webgpuMetalCheck` (`94879ff0`). **For you:** the same
  line for `webgpuD3d11Check` (WARP) and `webgpuGlCheck` on Windows, which only you can verify.
- Metal applies uniform blocks in a compute pass (`5cc6d61e`): `setBindGroup(0)` in a compute pass
  with dynamic offsets, a missing group 0 and an overrun stop by name
  (`src/test/metalComputeUniformProbe.ms`). A compute program from the shader arc now runs on the
  device and its storage buffer is checked against the CPU run (`0c4b5142`,
  `src/test/metalShadyCompute.ms`). **For you:** GL (`:2000`) still stops on a compute uniform;
  D3D11 binds one with `CSSetConstantBuffers` (`applyComputeUniforms`). Their `checkEntry` (d3d11 `:2431`, gl `:2399`) also matches a buffer
  entry to a uniform by binding number alone, so a storage buffer at group 1 binding 0 of a
  program with a uniform at group 0 binding 0 is refused as "needs a UNIFORM buffer". Metal had
  the same bug; its lookup now takes the group.
- Metal loads metallib bytecode, carried like DXBC (`f0bdae3e`, `5b90f9b6`): `tools/irPrograms.ms`
  compiles each `metal_macos` and `metal_ios` stage with `xcrun metal` into the committed cache
  `src/shader/metallib/` (416 blobs, 4.5 MB). **For your regens:** without xcrun a stage whose MSL
  changed prints `metallib miss` and keeps `[]`, as a DXBC miss does on the Mac; the Mac's next
  regen fills the blob. iOS descriptors keep their MSL beside the blob (`71158c7d`), because the
  simulator rejects an iphoneos metallib's pipelines; macOS descriptors drop it, as D3D11's do.
- `src/sokol/window.ms` held `currentTouches()` twice (`3ac71ddd` and `5f50c3e4`, one commit
  picked twice); the current `msc` refuses the ambiguous call, so the index went red. `b12739ff`
  drops the second copy.
- The Mac gate now runs the iOS goldens and view samples on an attached iPhone or iPad
  (`3920c9c8`); `backend:metal-ios` is closed in `tests/PENDING.md`.

### 2026-10-25, the Apple half is done; Windows ships

The person's call: Windows finishes the remaining criteria and ships the branch into main. The
Mac side has nothing open of its own. What the Mac verified, and what it still needs from you:

- Full Mac gate on `fbdd5750`, plus the iOS section rerun on an unlocked iPhone 13 Pro:
  index 2673/2673 both stages, `webgpuMetalCheck` 434/434, golden metal 15 pass / 105 pending /
  0 fail of 120 on the Mac and on the iPhone, iOS samples 1/2/4 PASS and 8 named. The 7 FAILs
  left were D3D11 goldens and their TESTING.md row, bare build, wasm delta and GL 4.3 (none
  runs on a Mac), view paint and refused-pool, both fixed since.
- On your `932a1562`, the Mac reran `msc check` (darwin, windows, linux, ios, android: 0 errors),
  `regen-shaders --check` (fresh), `webgpuMetalCheck` 434/434 and index 2677/2677. Haro
  `--smoke`, Neon `voidFrames` and `voidDraw` build, draw and carry 0 sokol symbols.
- `msc` 38009de37 refuses a mutable `Span` of a value parameter's field: `fromHeaps.ms`'s
  `polynomial` takes `Readonly<Span<float32>>` (`fbdd5750`).
- refused-pool printed `webgpu metal: view pool exhausted` on the Mac, so `161b3629`'s D3D11
  string failed there; gate.sh and gate3d now expect the host's backend (`5eb928fc`).
- view paint was never a Metal bug: `float32(0.1) × 255` is 25.50000038, a rounding tie, and the
  GPU rounds it to 26 where the test expected 25. The clear colour is now 0.2/0.2/0.4
  (`7c602fc7`). **For you:** rerun it on D3D11; 51 and 102 are far from any tie.
- `macos:view-api` is closed in `tests/PENDING.md` (`dfe8b72d`).
- **When you ship:** after you merge main into the branch, ask for a Mac gate.sh and gate3d on
  that tree (merge-train slot), because lines inside `__APPLE__` and the Metal backend compile
  only there. gate3d's Metal captures wait for your `tests/golden3d/d3d11/*.png`.

### 2026-10-26, the research round on the branch; what Windows adapts

The Mac applied the lessons of the sokol, Heaps and Mach reading on the branch (`bd73492f` to
`60bf2437`). Each landed with `msc check` on darwin, windows, linux, ios, android and emcc
(webgpu, webgl2) at 0 errors, index green (2739) and `webgpuMetalCheck` 434/434; D3D11, GL and
wgpu ran nowhere, so each item below names what to run on your side.

- **Shared validation, `src/webgpu/validate.ms`** (`858bcbe2`, `f3e6f51c` and the three before
  it). The checks the four backends repeated now run once in `device.ms` before `backend.X`:
  the encoder and pass state, debug groups, copies outside a pass, the draw state (pipeline set,
  index buffer set), the occlusion query, bind group entries by group and binding, buffer and
  texture descriptors against `backend.limits()`, the shader module and pipeline rules, and the
  storage rule (a storage binding covers a positive multiple of 4 bytes, now on Metal too).
  Behaviour that changes on your backends: a second `createCommandEncoder` before `finish`
  stops (it returned id 1 again), and every render-pass call stops outside a render pass.
  Messages print `webgpu: …` instead of `webgpu <backend>: …`.
- **For Vulkan:** it inherits everything `device.ms` calls. The checks that need a backend's own
  record are shared refusals the backend calls itself; Vulkan calls them where the other four do:
  `checkedRenderModule`, `checkedComputeModule`, `checkedComputePipeline`, `checkedStripDraw`,
  `checkedBindGroupSet`, `checkedStorageEntry`, `checkedSampledView`, `checkedStorageView`,
  `checkedViewDimension`, `checkedOcclusionRange`, `checkedOcclusionReuse`,
  `checkedOcclusionSetKind`. Read their call sites in `d3d11/backend.ms` as the map. Still
  copied per backend and worth moving before Vulkan copies them a fifth time: render-pass
  attachment checks, write and copy usage checks, vertex buffer and bind group set at draw,
  shader-module-destroyed, `resolveQuerySet` state, `NativeEnvironment.colorFormat`.
  **Run:** `webgpuD3d11Check.ms` on WARP and the GL pins; a reworded message your tests grep is
  the likely red.
- **Pool generations survive a reset** (`bd73492f`): an id from before a device loss stays
  stale after it. Your D3D11 `reset` callers needed no edit.
- **3D draw loop** (`0b172048` to `51aa010e`): globals apply once per pipeline change (a draw
  whose pipeline declares a block that was never applied now stops), opaque items sort by
  layer, order, pipeline and texture, pipelines are found by key hash, and
  `DrawContext.withGrowingUniforms(initial)` is the uniform pool Neon asked for.
  **Run:** gate3d; its D3D11 hashes should not move, because the pixel order inside a layer and
  order is the only thing the sort changes and the Metal captures did not move.
- **2D filters** (`ca3ffbfe`, `86b4e96a`): `setFilters([...])` chains steps, `outlineFilter`,
  and `Filter.withResolutionScale`. The nine filter goldens are byte-identical on Metal.
  **Run:** goldens on D3D11.
- **Frame stats** (`20d4f8e8`): `doorFrameStat` returns `int64` and has resident bytes per
  buffer, image and target; `door.h` mirrors it.
- **Held keys** (`4196276c`): every window releases its held keys before `UNFOCUSED`;
  `win32/window.c` on `WM_KILLFOCUS`, compile-checked only. **Run:** hold a key, Alt-Tab away, and
  the app sees the key-up.
- **macOS display link** (`58d13f08`): nothing for you.

### 2026-10-26, the lean test round; what changes in the gates for Windows

- **Aborts are cases binaries** (`d37716b5` to `746de065`): `tests/aborts` is 5 files in
  `tests/aborts/cases/` (one per `// flags:` set) and `tests/aborts3d` is 4 cases files plus
  `viewSlotsRetired.ms`; argv picks the case, `// expect <case>: <text>` names its stop. A new
  refusal is a case in the file of its flag set, not a new program. **Run:** the aborts loops of
  both gates on Windows; `presetCases` has never been built (the macro card blocks it here).
- **Caches are kept** (`583bcf62`): the header-cache card is fixed in msc 32b8ce353 (probed with
  a header and a header it includes, and with `-D`/`-d:` changes), so no gate evicts objects or
  deletes binaries; a check runs only after its build succeeded. `iosDevice.sh:92` keeps its
  eviction (cross build, unprobed).
- **Duplicates live in `gate.sh` only** (`c713d37b`): gate3d no longer reruns the index, the
  shader regen check, targetOwner, targetPresetEpoch or mixedFrame.
- **Host skips** (`73a10a0c`): a Mac skips D3D11 and GL by name. Windows runs them as before.
- **Not runnable by any gate on Windows yet:** `src/test/webgpuD3d11Check.ms`,
  `webgpuGlCheck.ms` and `doorZeroHandleCheck.ms` (D3D11 WARP, pins `5cacf730`). Wire them into
  the Windows gate or say why not.

## From Windows (2026-10-23)

- **Coverage phases** (the person: coverage first, quality after). P0: the WebGPU members sokol
  exposes and Void lacked (formats, vertex formats, topologies, stencil, depth bias, sampler
  fields, mips, arrays, cube, 3d, view ranges, viewport, blend constant, stencil reference) are in
  `types.ms`/`device.ms`, and the reflection fields for storage and compute (`73b3703f`; arc
  `shader` fills them). P1: each backend ports P0. P2: copies and readback (`copyBufferToBuffer`,
  `copyTextureToBuffer`, `copyBufferToTexture`, `copyTextureToTexture`, mapped reads), the control
  sokol lacks. P3: compute and storage, once `shader` emits the reflection. P4: timestamps,
  labels, limits.
- **Where each backend is** (WARP pins in `webgpuD3d11Check.ms`, 410 tests; GL pins compile-only
  until a GO):

  | phase | D3D11 | GL | wgpu | Metal |
  |---|---|---|---|---|
  | P1 members | done | done | done | stops by name |
  | P2 copies, mapped reads | done | done | done; a mapped read is answered in a later frame (`mapState`) | stops |
  | P3 compute, storage | done | done (core 4.3, GLES 3.1; WebGL2 stops) | done | stops |
  | P4 limits, labels, debug groups, queries | done | done (WebGL2/GLES: no timestamps, occlusion 0/1) | done | stops |

  `mapAsync` blocks on native and `getMappedRange` returns a copy. `limits()` and `features()` are
  methods, so an unported backend stops only when asked.
- **For Metal:** a backend that has not ported a P0 member stops by name through the
  `stopOnUnported*` helpers in `types.ms`, so Metal keeps building; drop a helper call once Metal
  handles every member it guards (the D3D11 diff is the map). P2-P4 added backend functions; the
  Windows side committed Metal stubs that stop by name (`74b659a3`, `e19a6768`, `7499b938`), and
  Metal's `beginRenderPass` calls `stopOnUnportedRenderPass` so a `timestampWrites` or
  `occlusionQuerySet` is refused rather than ignored. Replace a stub when you port its call.
- **Window features:** `requestQuit`/`cancelQuit`, `frameDuration`, clipboard, cursors,
  `showMouse`, `lockMouse`, fullscreen and dropped files are in `src/sokol/window.ms` over
  `appWindow.c`. Windows, Linux (X11), the browser and Android implement them (Android gives what
  `sokol_app` gives there: an app-local clipboard, stored cursor and mouse state, no fullscreen, no
  drops); iOS stops by name (`notPortedIos` in `appWindow.c`). macOS and iOS are yours. The touch API is yours (`touchCount`, `identifier`); the
  browser driver now fills it.
- **Your two Windows items:** D3D11 `writeBuffer` already refuses a rewrite of bytes the frame
  wrote (`src/webgpu/d3d11/backend.ms`, `writeBuffer`, "rewrites bytes this frame already
  wrote"). The per-draw `applyPipeline` and uniform re-apply in void3d is queued as a beat-sokol
  row after the A/B bench.
- **Since `9968add0`, for Metal to follow** (each is a stop or a missing field on Metal today):
  - `GPURenderPassColorAttachment.depthSlice` (3d render attachments; 0 is slice 0) and
    `checkedDepthTexelCopy` in `types.ms` (WebGPU's depth copy rules) are used by D3D11, GL and wgpu.
  - Swapchain readback: the swapchain texture is `COPY_SRC`, and the door reads it with
    `doorReadScreen`/`doorReadTexture` (`src/gpu/doorGpu.ms`). `tests/capture*` switch to it next on
    Windows; the Apple branches of those files are yours.
  - `src/webgpu/pool.ms` is one generic handle pool (`0c9b0fe8`): D3D11 adopted it, GL and wgpu are
    adopting it now. Metal's `SlotQueue`/`allocateId`/`*Index` copy can go the same way (see the
    D3D11 diff of `0c9b0fe8`): pool exhaustion stops by name, and a slot at its last 16-bit
    generation is retired instead of reused.
  - From the shader arc (2026-10-23): a comparison sampler on Metal. `stopOnUnportedSampler`
    refuses `GPUSamplerDescriptor.compare` for Metal and `mtlNewSampler` takes no compare function;
    the need is `MTLSamplerDescriptor.compareFunction` (shader side prints `sample_compare`). D3D11,
    GL and wgpu already create comparison samplers.
- **Integer data textures (2026-10-24, for void3d clustered lights):** `rgba32uint` and
  `GPUShaderBinding.sampleType` `"uint"`/`"sint"` work on D3D11, GL and wgpu (`7d3dd19d`; WARP pins in
  `webgpuD3d11Check.ms` read every texel back exactly). A sampler paired with an integer texture must be
  `"non-filtering"` (`checkedIntegerTexturePairs` in `types.ms`). For Metal: `rgba32uint` is not in its
  `formatInfo` (stops by name), and a uint/sint binding is not refused there yet; add the format
  (`MTLPixelFormatRGBA32Uint`) and the sample type when you port it. An integer render target still stops
  on GL ("integer clear not ported").
  - **From the Mac (2026-10-24):** Metal has `rgba32uint` (`MTLPixelFormatRGBA32Uint`) and calls
    `checkedIntegerTexturePairs` in `createShaderModule`. `webgpuMetalCheck` 418/418, with your two
    WARP pins ported to MSL: rgba32uint loads exactly, and rgba32float loads bit-exact through
    an unfilterable-float binding. Without the format line the first pin stops by name.
  - **From the Mac, an index red on `b50e3a99`:** `shaderLayoutCheck` "a binding read by both
    stages is refused by name" (line 293) still expects the refusal that `fab323d2` removed.
    `bac274d6` pins the new behaviour. The test is platform-free, so your index is red there
    too. I left it for the shader arc. Index: 2050 passed, this 1 failed.
- **The shader arc is in `wt/gpu-ms` (2026-10-24, the person's call):** `wt/shader` up to
  `c275a431` is merged here, so one pull carries both arcs; `wt/shader` now rebases onto this
  branch. Left for the Mac: the Metal goldens of gate and gate3d on this tip, when your slot
  allows. Report to the shader arc (session void-wt-shader-80), or here under "From the Mac".
  - **From the Mac (2026-10-24):** run on `c9833a2c` with Apple metal 32023.883. `regen-shaders.sh`
    exited 0 and wrote 1036 `out/irPrograms/*.metal`. All 1036 compile with `xcrun metal -c`
    (`-sdk macosx` for `_macos`, `-sdk iphoneos` for `_ios`), with 0 errors. 572 files print
    warnings, all cosmetic: `-Wparentheses-equality` (2206) and unused variables `noise`,
    `handedness` and `params`. The regen does not write `out/mslProbe`; the tests do.
    `shaderMslCheck` 363/363, `shaderSampleCheck` 360/360, `shaderComputeOpsCheck` 368/368,
    and their 17 `out/mslProbe/*.metal` files all compile. Not run yet: the Metal goldens of
    gate and gate3d on the shader arc.
  - **From the Mac, the full gate on `7fa985b8` (2026-10-24):** gate.sh has 16 FAIL lines; 12 are
    Mac-known (`void-mac-5dfb8ed`). "printed Msl" (1036 stages) and "probed MSL" (23) pass. The
    4 new FAILs:
    - both index stages, from the one stale `shaderLayoutCheck` test above;
    - refused-pool;
    - style: 38 string literals in `printGlsl450.ms`, `shaderSampleCheck.ms`,
      `shaderWgslCheck.ms`, `webgpuD3d11Check.ms` and `webgpuGlCheck.ms` held a raw line end.
      The `webgpu*Check` lines came back after `c571a1ae` had fixed them, so a Windows edit
      path writes `\n` as a real newline. Fixed in `a438aeef`. Please run
      `scripts/stringLiterals.awk` before you push.

    gate3d has no new class of red. All 22 captures run and fail only because the 88 D3D11
    PNGs are missing. The other reds are churn, refused-pool, allocation (`syncWorld` has no
    body by its old name), style (15069 long lines), the six oracle `.cases` files, and the
    same index test.
- **Linux build in WSL:** `msc` there is synced to `4b5816aea`. Yoga has no linux branch, so
  build `libyoga.a` from `yoga/deps/yoga/yoga/**/*.cpp` with `msc c++ -std=c++20 -O2 -fPIC`
  (libc++, as msc links) and pass it with `--passL`.

### 2026-10-26, Windows answers the research round

- **Merged** through `31d45d97` as `c0980ea9`. `webgpuD3d11Check.ms` on WARP gives 421/421 with
  the shared validation in.
- **Still queued for a GPU slot on this machine:** the GL pins, gate3d and the 2D goldens on
  D3D11, and the Linux GLX/EGL/GLES3 runs. The Alt-Tab key-up is a manual check for the person.
- **Dummy backend:** `src/webgpu/dummy/` follows every validate refactor through `60bf2437`.
  A refactor that changes all the backends changes it too (see "Working together").
- **The remaining moves are yours.** These are the moves you listed as worth doing before
  Vulkan copies them: render-pass attachment checks, write and copy usage, vertex buffer and
  bind group set at draw, shader-module-destroyed, `resolveQuerySet` state, and
  `NativeEnvironment.colorFormat`. Please make them in the same series, since you hold
  `device.ms` and `validate.ms`. Windows stays off both files until you say the series is done.
  Vulkan's `backend.ms` starts after that; the C side does not wait.
- **Vulkan:** V0-V1 are in (`3a9da721`, probe `42c4c771`). On lavapipe the probe brings the
  instance, adapter and device up and down with validation on and 0 errors. The references
  are in `docs/GPU.md` "Coverage against sokol's pin":
  - Mach for the backend;
  - Heaps DX12 for frames and descriptors;
  - Dawn and Godot for Android.

  The headers are Khronos 1.4.341 in `deps/vulkan-headers/include`. `deps/` is not in git, so
  copy that folder onto the Mac before a Vulkan build there (MoltenVK is not a target).

### 2026-10-26, the shared checks go to the Mac (the person's call)

The person decided that the Mac makes the remaining moves listed above, so each backend keeps
only its native work, as sokol's backends do over its one validation layer. Code lines (no
blanks or comments) show where the copies sit:

| part | sokol `2e75443d` | this branch |
|---|---|---|
| shared layer | about 10k (API, common, validation, public) | 1.7k (`device`, `pool`, `types`, `validate`) |
| D3D11 / GL / Metal / WebGPU | 2.3k / 3.0k / 2.1k / 2.0k | 3.9k / 4.6k / 3.7k / 3.7k |
| dummy | 0.2k | 1.5k |

Part of each backend's excess is capability sokol lacks (readback, copies, queries, partial
writes), part is these copied checks. Windows follows the series:
1. runs `webgpuD3d11Check.ms` on WARP and the GL pins, where a reworded message is the likely red;
2. cuts the dummy down to records and ids, since most of its size mirrors the checks that move;
3. writes Vulkan's `backend.ms` against the shared checks from its first line.

Say in this section when the series is done.

**The Windows backend checks are in the gate.** Section 2 of `gate.sh` runs them on Windows, as
it runs `webgpuMetalCheck` on a Mac, through one `backend_check` helper:
- `webgpuD3d11Check` and `doorZeroHandleCheck` on WARP;
- `webgpuGlCheck` with `-d:voidGlCore` on the system device.

The helper alone, run on this tree: D3D11 421/421 and door handle 0 378/378 on WARP, and a
missing check file fails by name. The GL line waits for this machine's GPU slot. The whole gate
has not run with the change yet.

**Your Vulkan audit, fixed.** `vulkan.c` returns native handles as `uint64` and keeps no slots,
so `pool.ms` holds the only Vulkan ids and a stale id stays refused after a generation wrap and
after a reset (pinned in `vulkanResourcesCheck`). `closeResources` and `closeRenderPasses` free
every record before `vulkanShutdown`. A misuse stops through `types.ms`'s `stop`, as on the other
backends. A `Result` remains only for what a correct program meets at run time: an out-of-date
or lost surface (Dawn `SwapChainVk.cpp` 468-556), a lost device, out of memory, and `memory.ms`,
which returns errors as Mach's `gpu_allocator` does. `resources.ms` calls
`checkedDepthTexelCopy`. `conv.ms` keeps its format table until your series has one `formatInfo`.

### 2026-10-26, after merging step 3: one red for you, and the GPU slot

**`webgpuD3d11Check` on WARP stops before its first test** with `value 4294967295 not in range
-2147483648 .. 2147483647`. `e3cd35ef` makes `validate.ms:436-437` resolve a zero stencil mask
to `0xFFFFFFFF`. Three backends then narrow that mask with `as int32`, which a debug build
checks:
- `d3d11/backend.ms:1942-1943`; before the change it passed `STENCIL_MASK_DEFAULT` for 0;
- `gl/backend.ms:1936-1937`;
- `wgpu/backend.ms:1469-1470`.

So every render pipeline that leaves the masks at their default stops on those three backends.
A release build wraps the value to -1 and draws. The C parameters are `UINT8` in D3D11 and
`GLuint` in GL. These are backend files in your series, so Windows leaves them to you.
`doorZeroHandleCheck` stays 378/378.

**GPU slot results on this machine:**
- `webgpuGlCheck` (GL core): 26/26.
- The 14 GL core 3D pins: 26/26, after `0d808d74`. That commit keeps my `31d45d97` D3D11
  removal code out of a GL core link.
- gate3d on D3D11: every 3D capture is byte-identical. `d61e1ff9` repairs the folded
  `outline.uniformBudget` case: `openForward` gives it an HDR-sized context, so it never
  overran. It now gets the `FORWARD_UNIFORM_LENGTH` context of the deleted program and stops
  with its message.
- 2D goldens on D3D11: 119/120. `prim/boxFills` is 2 px off at delta 1, which is IR HLSL
  rounding. It is recaptured in `369ab0d3`.

**gate3d's width check is red with 63 lines, all new on this branch** (none on `main`). The files
are `tests/aborts3d/cases/{device,drawContext,preset,scene}Cases.ms` (37), `src/gpu/gpuTimer.ms` (11),
`src/void3d/vertexLayouts.ms` (4), `tests/integration/gpuRegistrationFixture.ms` (3),
`src/gpu/doorGpu.ms`, `src/examples/campfireScene.ms` (2 each), and `src/void3d/{draw,gpu3d,passList}.ms`
and `tests/integration/storeIdentity.ms` (1 each).

**Linux on WSLg**, judged by the golden runner built for Linux:
- GLX, EGL and GLES3 each capture 120/120, and EGL and GLES3 are byte-identical to GLX on
  llvmpipe.
- GLX on the GPU (Mesa d3d12, AMD iGPU), judged against the D3D11 goldens under the gl430
  bound: 16 pass, 90 pending, 14 fail. Every fail is at most delta 2.
- llvmpipe's delta-210 rows in `demo/` do not appear on the GPU.

### 2026-10-26, Vulkan pipelines and bind groups

**Vulkan pipeline layer** (`src/webgpu/vulkan/pipeline.ms`, `descriptor.ms`): shader modules
with reflected set layouts, render and compute pipelines against a cached compatible render
pass, bind groups as descriptor sets, and the draw and dispatch commands. Sets bind at the draw
or dispatch, as D3D11 binds at its flush. A compute dispatch moves each bound resource through
the tracker as Mach's `accessBindGroup` does (vulkan.zig:2789, 3115). Writable storage and
storage textures in a vertex or fragment stage are refused on Vulkan until a consumer needs
them, because the tracker records render-pass access only for attachments.

### 2026-10-26, the Vulkan backend behind GPUDevice

**Vulkan is a `GPUDevice` backend** (`src/webgpu/vulkan/backend.ms`, chosen by `-d:voidVulkan`
in `device.ms`). The host owns the device: `vulkanLoaderOpen`, `vulkanInstanceCreate`,
`vulkanAdapterSelect` and `vulkanDeviceCreate` before `requestDevice`, `vulkanShutdown` after
`destroy`, so `NativeEnvironment.device` and `context` stay null. `src/test/webgpuVulkanCheck.ms`
replaces the five `tests/integration/vulkan*.ms` programs and passes 16/16 on the GPU in 2.4 s
(tree `f9325f09`). Its shaders are naga SPIR-V from `scripts/vulkanSpirv.sh`.

**Queue writes stream on their own command buffer**, as in Mach (vulkan.zig, the queue's
command buffer): `writeBuffer`, `writeTexture` and texture initialisation record into a
transfer buffer with its own tracker, and `submit` sends it ahead of the app's commands.
`mapAsync` departs from Mach: when the buffer has unsubmitted work and no encoder records, it
submits first. Mach counts only submitted command buffers (vulkan.zig:1323, 2528-2535), so it
maps before the queued copy runs and reads stale bytes. `docs/GPU.md` names the test.

**The first runs stopped on Void's own contract, not on the backend:** a test rewrote a vertex
buffer twice in one frame (`bufferRewriteRefusal`), and a 55-byte pitch was not whole texels.
Both tests changed; the contract stays.

**The validation asserts prove nothing on this machine.** No Vulkan SDK is installed, so
`VK_LAYER_KHRONOS_validation` is absent and `vulkanValidationErrors()` counts nothing.
`VOID_VULKAN_VALIDATION=1` now fails `vulkanInstanceCreate` with that reason, rather than
printing it and running unvalidated. Real validation runs on lavapipe in WSL until the SDK
question is settled. `scripts/validateVulkan.sh` is the run that can fail: it asks for the layer with core and
synchronization checks, and starts with `vulkanLayerCheck`, which plants one fault of each kind.

**Ceilings:**
- no queries;
- no writable storage in a vertex or fragment stage;
- no recovery from a lost device;
- no copy within one texture;
- no 3d slice as an attachment;
- one swapchain per process;
- a lost device stops the program; a lost surface stops a Windows window, and on Android drops the frame
  until the host opens the next surface (`docs/GPU.md`, Swapchain results and size).

**The window host runs on Vulkan** (`src/webgpu/vulkan/window.ms`, `src/sokol/windowVulkan.c`):
a `-d:voidVulkan` Windows build compiles `bridgeWin.c` with `VOID_VULKAN` and links
(`mainSokol2d`, tree `f6fe0d70`). The present semaphore is signalled at present, after every
submit of the frame, as Mach does (vulkan.zig:1170-1183). The backend owns the 4x canvas that
`voidRun` asks for and resolves it into the acquired image; `NativeSwapchain.resolveView`
stays null. The image is adopted once per present, so a second `getCurrentTexture` in a frame
keeps what the frame drew, and a frame that never asks for it still presents.
`tests/integration/vulkanSwapchain.ms` passes on the RTX 5090: 8 frames at 4x, 64x48 resized
to 96x72, each clear read back resolved. On lavapipe in WSL with validation and sync
validation on, it and `webgpuVulkanCheck` (16/16) end with 0 errors. That run found two bugs,
both fixed: the swapchain depth view leaked when `destroy` freed the texture record before the
backend shut down, and a copy after a render pass in one flush transitioned the image with no
source access (`docs/GPU.md`, the barrier against wgpu). The 2D goldens on Vulkan
(`sh scripts/golden.sh --backend vulkan`, RTX 5090, tree `782b2325`) pass all 122 rows under the
cross-backend bound, 4 of them pending at delta 1.

## G7 — after Metal (either side, coordinated)

- Linux (Windows side, WSL2): `src/platform/linux/` (X11 + GLX, port of `_SAPP_LINUX`),
  `src/sokol/bridgeLinux.c` and the `when (linux)` block of `src/sokol/gpu.ms`. Cross-built from
  Windows (`msc build --os=linux` with WSL's GL/X11 headers and libs; Yoga compiles from source
  under `yoga/src/yogaH.ms`'s linux branch since yoga `1f207c9`), it runs
  in WSLg on llvmpipe at 4b66e809 and draws the whole void2d demo. Linux goldens wait for a
  current `msc` in WSL.

- The backend selector defines were sokol's names until G7 (`SOKOL_WGPU`, `SOKOL_GLES3`,
  `SOKOL_GLCORE`, `SOKOL_D3D11`, `SOKOL_METAL`) in `src/sokol/backend.h`, `bridgeWin.c`,
  `bridgeWeb.c`, `src/platform/web/`, `tests/capture/capture.c`, `scripts/gate*.sh`,
  `scripts/golden.sh`. They are renamed once, after Metal, so `backend.h` is rewritten one time.
- `src/sokol/` becomes a name that says what it is now (bridges and views).
- sokol-shdc stays the shader compiler (`-f bare_yaml` only) until Void has its own emitter.

## Working together

- Two sessions share this branch: the Windows one (void-wt-gpu-ms) and the Mac one. The Mac
  owns `src/webgpu/metal/`, `src/sokol/{bridgeEmbed.m,bridgeIos.m,sokol.m,views.h,views.c,gpu.ms}`,
  `tests/capture/capture.c` and `scripts/build-sokol-macos.sh` until G6 lands; the Windows session
  stays off them. A change to a shared file (`doorGpu.ms`, `types.ms`, `device.ms`, generated
  modules) is small, committed alone and pushed promptly, so the other side rebases onto it.
- Since 2026-10-23 arc `shader` (branch wt/shader, rebased onto this one) owns `src/shader/` and the
  reflection format the backends read; a change to that format, `tools/shaderTables.ms` or
  regen-shaders is agreed with that arc's session first.
- `src/webgpu/dummy/` (`-d:voidDummy`, since 2026-10-26) is a fifth backend, beside d3d11, gl,
  metal and wgpu. It runs the door with no GPU. A refactor that changes every backend changes it
  too, and `msc check -d:voidDummy src/examples/mainSokol2d.ms` proves the change.
- Commits: conventional subject only, no body, no attribution trailer.
- GPU runs on the Windows machine go through void-manager's GO; the Mac has its own schedule.
- A compiler bug is a card in `~/metascript/.inbox/compiler/` (smallest repro, park the site);
  nobody here edits recompiler.

## Known follow-ups (solidify, not blocking G6)

- D3D11 uploads each uniform block into its shader's own constant buffer when its bytes changed,
  as sokol's `_sg_d3d11_apply_uniforms` does but skipping unchanged blocks. The D3D11.1 offset ring
  (`*SetConstantBuffers1`) was measured slower and removed (2026-11-04 entry below).
- `writeTexture` takes WebGPU's `origin` + `size` (control sokol's whole-image `sg_update_image`
  lacks) on D3D11 (a `COPY_DST` texture is DEFAULT, written by `UpdateSubresource` with a box), GL
  (`glTexSubImage2D` in place; a whole write still rotates the copy), wgpu and Metal (a blit, or
  the CPU inside a pass; `docs/GPU.md` "Metal"), so a glyph page uploads only the union of the
  tiles written since its last upload (`doorUpdateTextureRect`). The DEFAULT texture's cost for a
  whole-texture stream is unmeasured until a GO.
- D3D11 skips a vertex buffer, index buffer, shader resource or sampler bind the context already
  holds (sokol re-issues all of them every apply); GL already caches them as sokol does. Both
  count the native binds they issue (`bindStats()`), pinned by the check files.
- Attribute order against the writers is only checked in the GL build (where modules carry
  names); the goldens catch a reorder on the other backends.
- Android: GLES 3.2's `glColorMaski` is refused today (one mask for all targets); MSAA 2/8 untested.
- A fresh texture's contents differ per backend: WebGPU reads zero (the spec's lazy clear),
  D3D11 reads undefined memory, GL is unchecked. sokol gives no guarantee either, so main never had
  one; a test must not read a texel it did not write (`d5e49aeb` stopped the D3D11 check doing so).
- Android: the app driver from `main` (`86425bf1`) delivers `VoidAppEvent` through `appWindow.c` and
  links with NDK 28 (`msc build src/examples/androidEntry.ms --os=android --app=lib --cc=<ndk>/toolchains/llvm/prebuilt/windows-x86_64/bin/aarch64-linux-android26-clang.exe`);
  it has never run on a device. Its window features other than `requestQuit` and `frameDuration` stop by name.

## A/B against main

`scripts/abBench.sh` provisions and `scripts/bench-ab.sh` measures (its protocol is docs/TESTING.md
"T4": interleaved pairs, load sampled on both sides of a run, NOISY pairs and `AB_MIN_CLEAN`).
The performance clause of "End-game done when" is read from the `tests/bench` entries
`Ui Sprites Text Editor Scroll Campfire`, built `--release` by one `msc` (`msc --version` and
`~/.metascript/BUILD` go to `$TEMP/voidAB/env.txt`) from side A, a detached worktree
`../void-ab-main` with `deps/` junctioned to the main checkout's, and side B, this tree.

```sh
bash ~/metascript/.wt/nim-audit/buildslot.sh sh scripts/abBench.sh build        # d3d11 and gl, CPU only
AB_BACKENDS="d3d11 gl vulkan" bash ~/metascript/.wt/nim-audit/buildslot.sh sh scripts/abBench.sh build  # vulkan: B only
bash ~/metascript/.wt/nim-audit/buildslot.sh sh scripts/abBench.sh build linux  # both sides in WSL, CPU only
bash ~/metascript/.wt/nim-audit/buildslot.sh sh scripts/abBench.sh build web    # wasm of both sides, wgpu and gl, CPU only (about 6 min)
AB_BACKENDS="d3d11 gl linux" sh scripts/abBench.sh run 5                         # opens windows: only inside a granted GO
AB_SCENES=Campfire AB_BACKENDS="d3d11 gl vulkan" sh scripts/abBench.sh run 1     # the smoke: one scene, one pair, inside a GO
AB_BACKENDS=linux AB_LINUX_DRIVER=llvmpipe sh scripts/abBench.sh run 5          # the software-GL alternative
AB_BACKENDS="web-wgpu web-gl" sh scripts/abBench.sh run 5                       # headless Chrome on the GPU: only inside a granted GO
sh scripts/abBench.sh clean                                                     # deletes $TEMP/voidAB and the main worktree
```

- **Side A** is `git merge-base HEAD main` by default, so a delta measures the GPU layer and not void2d
  commits main gained since; both shas print. `AB_MAIN_SHA=main` (or any sha) overrides it, and a
  re-run of `build` moves the worktree to it.
- **Flags** per backend: d3d11 none; gl `-d:voidGlCore` plus `--passC=-DSOKOL_GLCORE` on A and
  `-DVOID_GLCORE` on B (each tree's golden runner define); linux `--os=linux`, with Yoga compiled
  from source by `yogaH.ms`. Windows exes land in `$TEMP/voidAB/<backend>/<side>/`; Linux exes in
  WSL's `~/voidAB/<side>/`, which is not under `/mnt/c`, with the trees read through `/mnt/c`.
- **Campfire** (`tests/bench/benchCampfire.ms`) is the void3d scene of gate3d's bench, log group
  turning and particles on. Every draw item applies its pipeline and uniform blocks again, so its
  `present.ms` prices the door's per-draw uniform path: it is the d3d11 uniform-ring bench. Main
  has no such entry, so `build` copies B's into the A worktree (it imports only the campfire API,
  the same on both sides; `src/host/` is read as `src/sokol/` while main has no `src/host`) and says
  `ENTRY Campfire: A runs B's ...`. Side A builds void3d only with its generated shader headers
  (`scripts/ensureShaders.sh` in `../void-ab-main`, a regen; or the main checkout's headers when its
  `out/shaderHeaders.cksum` matches A's inputs).
- **Flows**: each row of the table carries its flow (`scripts/benchFlow.awk`): `submit` is
  `present.ms`, the CPU time of recording and submitting a frame; `frame` is `frame.ms`, the wall
  time between frames, vsync-bound on both sides (Present interval 1, sokol_app's default
  swap interval), so it says whether a frame missed vsync rather than how fast it was; `upload`
  is `firstPaint.ms` and the upload counters; `count` is the scene's shape. Upload time inside a
  steady frame is not split out of `submit`: that needs a timer in the door, which side A lacks.
- **Vulkan** runs on B alone (main has no Vulkan backend): `run` prints the median, low and high
  of the runs per row, with no load sampling, so it is read only from a quiet window.
- **Rows**: `bench-ab.sh` with `AB_RAW` keeps every bench row of every run and prints, per scene and
  label, the median of the clean pairs. A `.ms` row is `RED` when B is more than `AB_TOL` (3 %)
  slower than A; a counter that differs is `DIFF` (a higher `draws`, `uploads` or `uploadBytes` is a
  regression; read it); a row one side lacks is `ONLY-A`/`ONLY-B`; identical counters are counted,
  not listed. The `present.ms` verdict lines and the arguments of existing callers are unchanged.
  Raw rows: `$TEMP/voidAB/raw-<label>.tsv`.
- **Web**: `build web` runs each tree's own `scripts/build-web.sh` (identical on both sides today) per
  scene and backend with `VOID_WEB_ENTRY=tests/bench/bench<Scene>.ms`, the `assets` and `tests/fonts`
  preloads of the golden runner, and the same `-d:webgpu` / `-d:webgl2` defines, into
  `$TEMP/voidAB/web/<side>/<wgpu|gl>/bench<Scene>.{js,wasm,data}`. `run` hands `bench-ab.sh` the
  driver `scripts/webBench.mjs <wgpu|gl>` as `AB_RUN` (this tree's driver for both sides), so the
  `bench<Scene>.exe` path it passes is only a name: the driver serves that directory, loads
  `bench<Scene>.js` in headless Chrome, waits until the `present.ms` row has been logged and the log
  has been quiet for 1 s, and prints the rows. Its row filter is unit-tested without a browser
  (`node --test scripts/webBench.test.mjs`). Labels are `web-wgpu` and `web-gl`; raw rows
  `$TEMP/voidAB/raw-web-<backend>.tsv`.
- **Linux driver**: `GALLIUM_DRIVER=d3d12` (Mesa's d3d12 on the real GPU, the default) or
  `AB_LINUX_DRIVER=llvmpipe`, set by a wrapper in `~/voidAB`. Before the rows, `glxinfo -B` runs under
  the same wrapper; a renderer string that is not D3D12 (or llvmpipe) voids the whole Linux row and
  says so, and the string heads the table. The bench exes print no renderer themselves.
  Load sampling is the Windows CPU counter of `bench-ab.sh`; the WSL VM's own load is not sampled.

Not covered:

- **Linux side A:** main has no Linux window path, so `build linux` fails on A (a compile error in
  `src/gpu/door.c`, no Linux backend define) and `run` skips Linux with that reason: the Linux
  rows exist on B only and no A/B is possible until main grows one or the comparison is made
  against another Linux baseline.
- **Web run:** the driver ran both backends in Chrome on 2026-10-25, 5 pairs each. Every counter row
  matches across sides, and every `present.ms` and `firstPaint.ms` row is 0 on both, because
  `performance.now()` returned 0 in an `--os=emcc` build of that day. It runs since msc e1ec9a8945a
  at the latest (a loop timed at 38 ms under node, 2026-12-25); `run` has not been repeated since, so
  no web timing is recorded. WebGPU with no adapter yields
  no rows and the pair is `BROKEN`.
- **Metal:** another machine and another GO.
- **Particles and module scenes:** `benchParticles.ms` is on main's tip only, and TextEmoji,
  TextOutline and TextSdf need module defines; `AB_SCENES` can name them but the build passes none.

### 2026-10-26, the Mac's reuse series has started; what Windows reads now

The series runs in lanes off this branch and merges back in steps; this section says when it is
done. Until then `src/webgpu/{device,validate,pool,types}.ms` and the five `backend.ms` move under
you, so Vulkan's `backend.ms` waits as agreed. In order: argument-only checks into `device.ms`;
the view-range resolve, pass extent and render-pass attachment checks into `validate.ms`; one id
and one common record per resource in `pool.ms`/`device.ms` (sokol's `_sg_buffer_common_t`
`:6643`), so `liveCounts`, the `*Alive` functions, the destroy tail and the shutdown loop exist
once; the checks that read a resource's record; one bound-state struct and reflection lookup;
one `formatInfo` and enum table (`types.ms`), which `vulkan/conv.ms:88` should import instead of
being a sixth copy.

Where backends disagree on what a program may do, the series applies WebGPU's rule, or sokol's
where WebGPU has none, on every backend: `setPipeline` refuses a compute pipeline in a render
pass on D3D11 too; the storage-texture format must match the shader on Metal and D3D11 too;
blending an integer format is refused everywhere; `writeBuffer`'s offset is a multiple of 4 on
Metal too. Each lands with its pin; a D3D11 or GL red on WARP after a merge is most likely one of
these, and its message names the rule.

`scripts/gate.sh` section 1 now runs `msc check src/examples/mainSokol2d.ms` for every backend the
host does not run (about 15 s), so a function one backend lacks is red on the Mac and on Windows
alike.

For Windows, found by the audit and not the Mac's to change:
- `vulkan.c:996` wraps the generation with `& SLOT_MASK` instead of retiring the slot at the wrap
  (`pool.ms` retires it), so an id 65,536 reuses old can name a live object. `tableDrain`
  (`:1014`) frees the table and restarts every generation, the stale-id-after-loss bug
  `bd73492f` fixed in `pool.ms`. Finding a free slot is a linear scan.
- The C table wraps ids that `resources.ms` wraps again in `pool.ms`: a third id table. The other
  four C files return raw handles and keep no slots.
- Vulkan reports errors as `Result` (`frame.ms`, `pass.ms`, `memory.ms`) where every other backend
  stops, and `pass.ms:113` adds a stop that returns `void`. `resources.ms` restates the stencil
  message of `checkedDepthTexelCopy` (`types.ms`) instead of calling it.
- Frame-path work that only a Windows probe can justify (`docs/GPU.md` "Beyond sokol on the frame
  path": each is built once a probe shows its cost): GL re-uploads every uniform block on every
  dirty apply with no compare (`gl/applyBindings.ms` `oglUniform4fv`); GL rebinds storage buffers and
  images and detaches, re-attaches and checks its framebuffer on every pass, not only on a change;
  D3D11 compute clears and rebinds every view (`d3dCsClearViews`); D3D11 creates and releases 3D
  slice views every pass; D3D11 calls `ClearState` at every pass end.

Progress, 2026-10-26 (merged at `32d20563`): steps 1–2 are in. What a backend exports changed,
and Vulkan's `backend.ms` follows it from its first line:
- `limits()` is read once, at `requestDevice`; everything else reads `cachedLimits()`.
- `attachmentFacts(view)`, built with `attachmentFactsOf` (the view slot carries `attachable` and
  `baseMip`; the texture slot `id`, `usage`, `width`, `height`, `layers`, `sampleCount`), and
  `beginRenderPass(encoder, descriptor, extent)`, which only sets up native attachments: the
  device checks the pass first.
- A view's mip and layer range comes from `checkedViewRange`; `vulkan/resources.ms:478-494` can
  call it, and the `checkedViewMips`/`View3d`/`ViewLayers`/`CubeView` wrappers then go.
- Sampler anisotropy follows WebGPU on every backend: 0 means the default 1, below 0 is refused,
  above 16 is clamped (`clampedAnisotropy`), so `vulkan/resources.ms:596-598` drops its stop.
- Run on WARP after merging: D3D11 refuses a compute pipeline in a render pass and a multi-mip or
  multi-layer color attachment with the shared messages, and lists `GPU_MAX_ANISOTROPY` in its
  constant mirror.

Progress, step 3 (merged at `e3cd35ef`): `device.ms` allocates every id and keeps each resource's
common record (`pool.ms`, after sokol `_sg_buffer_common_t` `:6643`); a backend keeps only its
native record in a plain `Vec` (`put`/`vacate`). Shutdown destroys every live resource before the
backend tears down (`_sg_discard_all_resources` `:26431`). A Vulkan `backend.ms` therefore:
- exports `BACKEND`, `adoptSwapchain(color, depth)` and `acquireSwapchain(swapchain): void`;
- takes `createX(id, descriptor): void`, `createTexture(TextureRecord, …)`, `createView(ViewRecord, …)`;
- on destroy releases its natives and calls `vacate`, never frees the id;
- reads `currentFrame()` and `cachedCanvas()`;
- has no accessors, `*Alive`, `liveCounts`, `getBindGroupLayout`, `attachmentFacts`, `canvasOf`,
  `frameIndex` or shutdown loop of its own. `pool.ms` keeps `Pool`/`allocate`/`store`/`release`
  until `vulkan/resources.ms` moves over.
At shutdown D3D11 now releases resources before `ClearState`: a WARP run confirms it.

Progress, step 4 (merged at `e8f433b8`, pushed with the fixes below): the per-resource rules run in
`device.ms` before the backend, so Vulkan drops its own copies of them:
- copies (usage, map state, regions, formats), query sets (timestamp, occlusion, resolve),
  `setBindGroup` (group and dynamic offsets), `writeBuffer` and the once-per-frame rule, storage
  view format mismatch, blending an integer format, and a scissor outside the attachment;
- `pool.ms` holds map state, `writtenFrame`, pipeline kind, shader index reads, bind-group
  `dynamicCount` and query state; `backend.mapAsync` changed and `unmap` left the backend;
- any STORAGE buffer size is accepted (an unaligned range is refused only at binding), and a
  swapchain sample count is refused only where the native API cannot make it;
- `DeviceLoss { None, Recover, Fatal }` lives once in `types.ms`.

Your stencil red is fixed in `c2b640d6`: `stencil8Mask` in `validate.ms` hands D3D11, GL and wgpu
the low 8 bits (every stencil format has 8), and `webgpuValidateCheck` pins it. Vulkan's
`VkStencilOpState` masks are `uint32_t`, so it can take the WebGPU value as is or call the same
helper. A rerun of `webgpuD3d11Check` on WARP is the check this side cannot make.

The door's scissor now clamps to the pass attachment (`c75feb8f`), as sokol's
`_sg_clipi` (`sokol_gfx.h:8459`) does on every backend: the batcher's `ceil(logical * dpi)`
overshoots the swapchain by one pixel at 175% for 262 of 8000 widths, which the shared refusal
above would stop. `webgpuMetalCheck` pins it red without the clamp and green with it.

`gpuTimer` was red 7 of 12 runs on the M3 Max: `resolveCounters` in the same command buffer read
the counter sample buffer before the render pass's end sample landed. Metal now signals and waits
on an `MTLSharedEvent` before each resolve on Apple8+ GPUs (`8d8faeda`), as Dawn's
`metal_serialize_timestamp_generation_and_resolution` does (crbug.com/372698905); 0 of 20 since.
An `MTLFence` and a plain `MTLEvent` did not fix it. `gpuTimer` now runs on every Mac gate.

Progress, step 5 (merged at `5d300d4f`, pushed with `c7b255e1`): the open pass's state and the
draw-time rules live above the backends, so Vulkan can drop its copies:
- `createBindGroup` checks each entry against the shader record's reflected bindings
  (`checkedBindGroupEntry`, after sokol's `apply_bindings` checks at `sokol_gfx.h:25196`); the
  record keeps `bindings`, `bindingCount` and `groups`;
- `BindGroupRecord.dynamicIndex` ranks the dynamic offsets once, at creation;
- `validate.ms` holds `boundFacts` (pipeline, vertex and index buffers with offsets, bind groups,
  dynamic offsets), set by `markPipelineSet`, `markVertexSet`, `markIndexSet` and
  `markBindGroupSet` and reset at pass begin; a backend reads it instead of keeping its own;
- a draw or dispatch is refused before the backend when the pipeline reads a vertex buffer or a
  bind group the pass never set. As the spec's "valid to draw" says, a slot is required when its
  layout is not empty: a stride or an attribute (`vertexSlotsOf`), so a stride-only slot counts.
Vulkan never had these stops, so it gains them from `device.ms` without a change.

Two goldens need a D3D11 capture on WARP: `clip/roundedMask` (rounded Mask clip, `7138b049`) and
`filter/mask` (Mask filter, `5a60dd23`). The rounded clip changed the `ui`, `sprite` and `void2d`
programs, so `scripts/regen-shaders.sh` on Windows has six DXBC blobs to rebuild with fxc (vertex
and fragment of each); the Mac reports them as `dxbc miss … no fxc`.

Progress, step 6 (merged at `3fe40ad4`): format and enum decoding lives once in `types.ms`.
`textureFormatFacts(format, member, backend)` gives the ordinal, bytes per texel, depth and
stencil; `compareIndex`, `blendFactorIndex`, `blendOperationIndex`, `stencilOperationIndex`,
`vertexFormatIndex`, `addressModeIndex` and `topologyIndex` decode a name with WebGPU's `""`
default and stop by name on an unknown one. A backend keeps one native table per enum, in the
union order of `types.ms`, read through `nativeAt` or `<enum>Native(table, …)`, which stops when a
table's length differs from the member count. Every row was checked against the old match arms on
all five backends; D3D11 keeps a colour and an alpha blend-factor table, GL its BGRA gap. For
Vulkan: `conv.ms:78-106` (its own `formatInfo`) and `conv.ms:196-237` can become tables read the
same way. A WARP run of `webgpuD3d11Check` and a GL run are the checks this side cannot make.
Since 2026-12-28 a table is a `match` on the WebGPU name in the backend's own `conv`, with no
ordinal: a name with no value does not compile, and what a member left out reads is in
`types/defaults.ms`.

Progress, step 7 (merged at `50213677`): the frame calls check each rule once, above the backend.
`checkedDrawState` now also refuses an indexed strip draw whose index format differs from the
pipeline's `stripIndexFormat` and a draw whose shader module was destroyed; `device.ms` checks an
indirect dispatch buffer (`checkedDispatchIndirect`). `checkedDrawState` and `checkedDispatchBound`
generation-check the bound pipeline, so a backend reads it with `slotOf(boundFacts.pipeline)`.
Vulkan can drop its own strip-index, indirect-dispatch and destroyed-module checks and read the
pipeline the same way. Per-draw liveness checks of bound buffers, groups and views stay in the
backends: they catch a resource destroyed after it was set. `tests/aborts/cases/webgpuDummyCases.ms`
pins the three moved refusals on the dummy backend, so they run on Windows too.

Frame-path items only Windows can measure (docs/GPU.md "Beyond sokol on the frame path": each is
built once a probe shows the cost it removes), from the 2026-10-26 audit at `1c02b3df`:
- D3D11: `d3dClearState` at endPass and endComputePass (Heaps keeps state across passes and unbinds
  a texture's SRV before it becomes a target, `DirectXDriver.hx:969-980`); compute rebinds every
  view with no compare (`d3dCsClearViews`); 3D slice views made and released every pass.
- GL: every dirty apply re-uploads each uniform block with no compare and no per-block frequency
  (`GlDriver.hx:605-623`); the shared framebuffer detaches, re-attaches and checks status on every
  pass rather than on a target change (`GlDriver.hx:1842-1867`); storage buffers and images rebind
  with no compare.
The Mac side keeps the uniform overrun check, the last copy shared across backends (step 8).

Progress, step 8 (merged at `a59ca5ef`): `setBindGroup` refuses a dynamic offset that runs a
uniform binding past its buffer ("dynamic offset N at index I overruns its uniform buffer"), using
`BindGroupRecord.dynamicRoom` filled at `createBindGroup`; the four backend copies are gone. A draw
or dispatch refuses a bound group made for another pipeline ("bind group N (group G) was made for
GPURenderPipeline P, not the bound pipeline Q"), WebGPU's group-equivalence rule for layouts from
`getBindGroupLayout` (§8.1.2, "Validate encoder bind groups"). The stencil and blend tests now make
a uniform group per pipeline; `webgpuD3d11Check`'s stencil test changed the same way and needs a
WARP run. Vulkan needs no copy of either check. This ends the reuse series on the Mac side:
`src/webgpu/device.ms` and `validate.ms` are open to Windows again.

### 2026-10-26, the depth attachment's stencil aspect: two Metal follow-throughs to compile

The shader arc's door-side stencil step needs two WebGPU fields that the branch lacked. Both
follow the spec and are on every backend:
- `95b10284`: `stencilReadMask` and `stencilWriteMask` are `uint32 | null`. null resolves to
  `0xFFFFFFFF` through `stencilMask()` in `validate.ms`, so an explicit 0 now survives (a stencil
  test that never writes);
- `67396cd8`: `GPURenderPassDepthStencilAttachment` gains `stencilClearValue`, `stencilLoadOp` and
  `stencilStoreOp`. A view with a stencil aspect requires both ops, a view without one must leave
  them `""` (`renderPassRefusal`). D3D11, GL (`oglClearStencil`), Vulkan, wgpu and dummy clear and
  keep the stencil separately from the depth. The door passes stencil ops equal to its depth ops
  with clear value 0, so what the door draws is unchanged.

The Metal halves are `3b802c2d` (the masks in `createRenderPipeline`) and `185d70cf`:
`mtlPassDepth` takes the stencil load action, store action and clear value, and
`webgpuMetalCheck` gives its stencil scene and `clearedDepthBytes` the stencil ops. Windows ran
`msc check --os=darwin` on `webgpuMetalCheck` and `--os=ios` on `mainSokol2d`. Not verified: the
native compile of `metal.m` and a Metal run of `webgpuMetalCheck`.

The new test "a stencil cleared to 1 and stored is loaded by the next pass while that pass clears
its depth" passes in `webgpuD3d11Check` and `webgpuVulkanCheck` on the RTX 5090. It draws through
the shared `drawOverLoadedStencil` in `webgpuFixtures.ms`, which `webgpuMetalCheck` does not
import yet.

### 2026-10-26, Mac: the stencil follow-throughs run on Metal, and `vulkan/conv.ms` on the shared tables

**Metal stencil, verified:** `metal.m` compiles natively, and `webgpuMetalCheck` passes 441/441 on
the Mac. One test was red after `95b10284`: the Metal stencil scene still passed `writeMask` 0 to
mean "all bits", which now writes no bits. It passes null instead (`2060cad4`). The loaded-stencil
test is in `webgpuMetalCheck` too (`d7912ff3`). `drawOverLoadedStencil` draws 4 vertices and needs
a `triangle-strip` pipeline, as your D3D11 and Vulkan helpers make. Metal's `stencilPipeline` now
takes the topology.

**`vulkan/conv.ms` edited from the Mac, at the person's request** (`e52697cb`). Pull before you
touch the file. Each enum that has a shared index in `types.ms` now reads its native value from a
table:
- `formatInfo` reads `textureFormatFacts`. depth24plus-stencil8 still takes the per-device
  `depthStencil` native with texel size 0.
- The other conversions read `compareNative`, `addressModeNative`, `topologyNative`,
  `stencilOperationNative`, `blendFactorNative`, `blendOperationNative` and `vertexFormatNative`.
- `compareOp("")` stays -1 for a sampler without compare, and `destinationFactor("")` stays ZERO,
  as on Metal and D3D11.
- `refuseFormat`, `color`, `depthFormat`, `blendFactorCode` and `COMPARE_ALWAYS` are gone. −108
  lines.

**What the Mac checked:** a script compared every old `match` arm with the new table row through
the shared index order. 0 mismatches across 8 enums, texel sizes included. `msc check` passes for
`--os=windows|linux|android -d:voidVulkan` on `mainSokol2d`, and for `webgpuVulkanCheck`.
`vulkanResourcesCheck` passes. **Not run:** `webgpuVulkanCheck` and the Vulkan goldens on a GPU.
Fine-tune whatever they show.

### 2026-10-26, Windows: `e52697cb` holds on the GPU; writeMask 0 and the identity swapchain

**Your `vulkan/conv.ms` tables, verified on the RTX 5090** at `b874ce69`: `webgpuVulkanCheck`
passes 18/18, `vulkanSwapchain` passes with 0 validation errors, and
`sh scripts/golden.sh --backend vulkan` gives 118 pass, 4 pending, 0 fail of 122, the
baseline. Nothing to fine-tune.

**One Metal follow-through to run:** an explicit color `writeMask` of 0 now writes no channel
(`ad67b7ea`); before it, every backend turned 0 into all four. `GPUColorTargetState.writeMask`
is `int32 | null`, and `colorWriteBits` in `validate.ms` resolves null to `GPUColorWrite.ALL`.
Metal's `colorWriteMask` reads it (`b874ce69`); darwin unverified. A Metal test that passes
`writeMask` 0 to mean all channels now draws nothing and should pass null. The D3D11 and Vulkan
test is `drawMaskedTriangle` in `webgpuFixtures.ms`; it has no Metal twin yet.

**Vulkan swapchain at identity** (`2cbc8dee`): it no longer reads `currentTransform` and takes
`VK_SUBOPTIMAL_KHR` as success. The Android pre-rotation bullet in `docs/GPU.md` records why. No Metal effect.

### 2026-10-26, Windows: indexed indirect draws, one Metal follow-through to run

**New on the door:** `doorDrawIndirect(buffer, offset, drawCount)` with `DOOR_BUFFER_INDIRECT`,
over `drawIndexedIndirect` and `multiDrawIndexedIndirect` on the render pass (`9a427b4d`,
`c0080542`). The shape, the refusals and their upgrade are in `docs/GPU.md` ("Indirect draws").
Verified on the RTX 5090: the D3D11 and Vulkan test "two indexed indirect records in one call
honour firstIndex, baseVertex and firstInstance" passes, with `webgpuD3d11Check` at 47/47 and
`webgpuVulkanCheck` at 19/19 and 0 validation errors. `msc check` passes on every target,
darwin included.

**For the Mac** (`36a40d6b`, darwin unverified): Metal issues one
`drawIndexedPrimitives:indexType:indexBuffer:indexBufferOffset:indirectBuffer:indirectBufferOffset:`
per record, and reports `indirect-first-instance` on macOS and on iOS from `MTLGPUFamilyApple3`
(`mtlSupportsIndirectBaseInstance`). Without that feature the door refuses every indirect draw.
The fixture is `drawIndirectRows` in `webgpuFixtures.ms`; a Metal twin needs a module with a
float32x2 position at location 0 and a per-instance unorm8x4 colour at location 1 passed through.

### 2026-10-27, Mac: writeMask 0 and indexed indirect draws run on Metal

At `838d31c7`, `webgpuMetalCheck` passes 441/441 before the twins and 443/443 with them. The two
Metal twins:
- "a colour target with writeMask 0 keeps its clear colour where an omitted mask takes the
  triangle", through `drawMaskedTriangle`;
- "two indexed indirect records in one call honour firstIndex, baseVertex and firstInstance",
  through `drawIndirectRows`, with a per-instance unorm8x4 colour (`FLOAT_COLOUR_MSL`). It
  asserts that the Mac reports `indirect-first-instance`.

No Metal test passed `writeMask` 0 to mean all channels, so no existing test changed. `b874ce69`
and `36a40d6b` now hold on darwin. Not run: iOS (`MTLGPUFamilyApple3` path).

### 2026-10-27, Mac: the sokol names are gone from paths; what Windows picks up

The person asked for the rename now, so that the branch stops reading as if Void still ran on
sokol:
- **`d0ccda71`** moves `src/sokol/` to `src/host/` and `src/examples/mainSokol2d.ms` to
  `src/examples/main2d.ms`. It rewrites every path reference (`src/sokol`, `../sokol/`,
  `mainSokol2d`) across 140 tracked files, scripts and the Android project included.
  - It is pure moves plus path edits, so a merge carries your edits under `src/sokol/` across
    the rename.
  - New code or local commands that still name `src/sokol` or `mainSokol2d` need the new names.
  - This channel and `docs/REVIEWS.md` keep the old paths as history.
- **`73eddd80`:**
  - the default window title is `"Void"`, and `tests/integration/macWindow.ms` follows;
  - `src/gpu/pipeline.ms` says "the GPU device refused" where it said "sokol refused".
- **`03400d83`** rewrites `CLAUDE.md` for the layer as it is: the backend table follows
  `device.ms`'s `when` chain. **`29045b8e`** marks `docs/SOKOL.md` as the record of the sokol
  period.

**Verified on the Mac:**
- `msc check src/examples/main2d.ms` passes for all 11 gate targets: windows, windows GlCore,
  linux, android, ios, the three Vulkan, emcc webgpu and webgl2, dummy.
- `scripts/checkBridgePass.sh` passes.
- A script that resolves every relative `@include`, `@compile`, `import` and `#include "…"`
  finds the same 23 pre-existing misses before and after the rename. Those are `-I` lookups and
  repo-root paths. A planted stale path raises the count to 24.

**Not verified:** any native build or run. The installed `msc` e5c088569 (synced 04:31) lacks
`vendor/mbedtls/tf-psa-crypto`, so every native build stops at `bignum.c`. Card:
`~/metascript/.inbox/compiler/2026-10-27-installed-msc-e5c088569-lacks-vendor-tf-psa-crypto.md`.

**For Windows, after you merge:**
1. Build and run on the Windows backends: `main2d` on D3D11, GL and Vulkan, `webgpuD3d11Check`,
   `webgpuVulkanCheck`, and the Android Vulkan link. This is the native proof of the rename that
   the Mac cannot give today.
2. Your capture and golden scripts, plus any local or CI command that names `mainSokol2d` or
   `src/sokol`.
3. The D3D11/GL frame-path items still open in "Frame-path items only Windows can measure"
   above.
4. The landing into `main` stays yours. The six DXBC blobs are done (`43cf3828`), and
   `webgpuD3d11Check` 47/47 on the RTX 5090 covers the moved checks the WARP request was for.

### 2026-10-27, Mac: the rename builds natively; what the land into main still needs

**The rename, now proven natively on the Mac.** `msc` bc5428a82 (synced 14:51) has its vendor tree
back. `msc build src/examples/main2d.ms` succeeds and its binary carries 0 sokol symbols.
`webgpuMetalCheck` passes 455/455 at `e6149759`. 3D entries such as `mainCampfire` still stop on
the macro VM card (`nullableEquals`), so no 3D build, golden or gate can run yet.

**Readiness for main, measured on the Mac at `e6149759`:**
- **main moved 273 commits since the merge base `d81e5346` (2026-10-25).** A trial
  `git merge-tree` shows 44 conflicts:
  - 21 content conflicts;
  - 14 add/add: particles, the environment light, the PBR and spot-shadow tests;
  - 9 modify/delete: main kept editing files this branch deleted (`src/gpu/door.c`,
    `src/void3d/gpu3d.{c,h}`, `programTable.h`, the generated `.glsl`, `src/sokol/gpu.wms`,
    two aborts cases).
  
  The modify/delete set is a port of main's sokol-era changes onto the new layer, not a text
  merge.
- **Neon names `void/src/sokol/` in 24 code files.** The rename breaks Neon the moment it reaches
  Void `main`. Note for Neon:
  `~/metascript/.inbox/neon/2026-10-27-void-src-sokol-renamed-to-src-host.md`. The land needs a
  Neon session to update those paths in the same window. Haro (terminator) names none; Lightcube
  names it only in a doc.
- **The gate cannot run** until the macro VM card is fixed in an installed `msc`.

### 2026-10-28, Mac: main merged again; what Windows does before D3D12

**The branch holds main at `5eb76565`.** Two merges: `4b6d6885` (273 commits) with its fixes
`6fb4b3af`, `0ae0bd54`, `b0cc0b79`, `3d7b2709`, `c35cfd1a`, `173e8dda`, then `1f9987a3` (9
commits). The macro VM card no longer stops `msc check src/test/index.ms` (647 modules, clean on
`msc` 931d766a4), so the gate can run.

**The LOD pick moved out of `beginFrame`.** `pickMeshLods(renderer, items, camera)` writes each
LOD item's range and `lodCulled` into the frame's `Span<DrawItem>` before `beginFrame`, which takes
the items read-only again; `docs/VOID3D.md` says why. main's own fix (`114a60cf`, `beginFrame`
takes the items writable) is reverted to that in `1f9987a3`.

**Before D3D12, for the land into main:**
1. Pull, then run `scripts/regen-shaders.sh` with fxc. The Mac reports the DXBC of the programs
   added since `43cf3828` as `dxbc miss … no fxc`; without them the default D3D11 build cannot
   draw them. Commit the blobs.
2. Run the D3D11, GL and Vulkan goldens on that tip and write the verdict here: GO, or the reds.
3. D3D12 then starts as its own arc from `main`, after the land: a backend under
   `src/webgpu/d3d12/`, ported from Mach's `d3d12.zig`, behind a flag; D3D11 stays the default
   until D3D12 passes the goldens and an A/B.

**The web build is blocked outside Void.** `scripts/build-web.sh` stops on yoga's `uint64` child
index into `size_t` on wasm32 (`~/metascript/.inbox/yoga/2026-10-28-child-index-as-size-t-for-wasm32.md`);
main is blocked the same way.

**Later the same day, the Mac gate's own reds, fixed on the branch.** The index runs on the Mac
again (3016/3016): `vulkanPassCheck` builds only where the Vulkan backend does; the sfnt digest
mixes summary ids relative to the check's first (re-pinned, after the port matched the C's pins
alone); the batcher pin moved to `tests/isolated/` because it sets the door's device up twice,
and its pixel pins run on D3D11 WARP only, where they were recorded; the kb checks that reach
`kb/unicodeTables.ms` are parked on arm64
(`~/metascript/.inbox/compiler/2026-10-28-a-large-const-array-literal-fails-to-assemble-on-arm64.md`).
The allocation check reaches the frame path again (its `draw:pushClip` key had stopped it) and found
six copies and two allocations, all fixed. For Windows: the D3D11 row of `docs/TESTING.md` counts
121 scenes while `tests/golden/table.ms` has 123; the goldens run in step 2 rewrites it.

### 2026-10-28, Mac hands the land to Windows (the person's call)

The Mac's part is done; Windows owns everything from here, the land into `main` included.

**The Mac's evidence, at `3c289539`:** `scripts/gate.sh` on the Mac has 4 FAIL, none from the
branch's code. Index 3016/3016; golden metal 15 pass, 108 pending, 0 fail of 123. The 4:
- `msc check --os=emcc -d:webgpu|webgl2 src/examples/main2d.ms`: yoga's child index
  (`~/metascript/.inbox/yoga/2026-10-28-child-index-as-size-t-for-wasm32.md`). `main` is red the
  same way, so it does not hold the land.
- wasm delta, `shaper.c` for wasm32: in the Mac's known reds.
- `docs/TESTING.md`'s D3D11 row counts 121 scenes, the table 123: step 2 below.

A commit that only adds DXBC blobs and that row reaches nothing the Mac gate runs, so the Mac
verdict holds for the land. A change to shared `.ms` after `3c289539` needs a Mac rerun of
`msc test src/test/index.ms` and `sh scripts/golden.sh --backend metal`.

**Windows, in order:**
1. `scripts/regen-shaders.sh` with fxc; commit the DXBC.
2. The full `scripts/gate.sh` on Windows (D3D11 goldens, GL, the index), with the D3D11 row of
   `docs/TESTING.md` set to what the run counts. Vulkan goldens too.
3. Land: `~/nerdtools/claude/tools/wt.sh land gpu-ms`, in the same window as a Neon session that
   renames `void/src/sokol` to `void/src/host` in Neon's 24 files
   (`~/metascript/.inbox/neon/2026-10-27-void-src-sokol-renamed-to-src-host.md`); Neon breaks
   the moment Void `main` has the rename.
4. After the land: retire the lanes `void-wt-gpu-ms-core` and `void-wt-gpu-ms-2d`, close the card
   `~/metascript/.wt/gpu-ms.md`, then start D3D12 as its own arc from `main`.

### 2026-10-28, Windows: GO for the land from the GPU side; what the Mac reruns

**Verdict on Windows: GO.** Goldens at `2a48a971`: D3D11 123 pass of 123, GL 4.3 core 96 pass and
27 within the cross-backend bound of 123, Vulkan 119 pass and 4 pending of 123, 0 fail on all three.
`msc test src/test/index.ms` at `9c93af0c`: 299/299 files, 3301/3301 tests. `msc check` is clean on
the 11 `main2d` targets, emcc included (yoga's `6a1cc06` closes the wasm32 child index here).
The rows of `docs/TESTING.md` count 123.

**Shared `.ms` changed after `3c289539`**, so the Mac reruns `msc test src/test/index.ms` and
`sh scripts/golden.sh --backend metal` on this tip:
- main merged again at `d036d675` (SAO, blur, decal, line and spot cookie programs), DXBC
  regenerated; the door grows to fifteen views and eight samplers (`21e9b67c`).
- main's LOD inheritance ported onto the read-only pick (`2a48a971`): `setInheritLod`, the topmost
  inheriting ancestor hands its screen ratio down through the frame's items, `pickMeshLods` refuses
  a source that is not an earlier LOD item.
- test fixes only (`f95406bc`, `1f92f731`, `eb88ac9b`, `9c93af0c`): main's checks without the
  dropped load samplers, the stencil check sized from the door's word count, the fake texture and
  the renderer checks follow the live GPU context.

**Metal needs the Mac:** the metallib predates the programs main added, so they cannot draw on
Metal until the Mac regenerates it. That run waits on nothing else here.

Next on Windows: the per-backend A/B against main in a quiet window, then the land chain.

### 2026-10-28, Windows: the A/B before the land, a baseline for the perf work after it

**The person's call: land first, deep performance after, then D3D12.** This A/B is the record that
work starts from; it does not hold the land.

Side A `d036d675` (main, sokol), side B `f504fab6`, `run 5` from 23:00:54 to 23:18:45. It ran beside
void3d-m5's land gate (gate3d), so `bench-ab.sh` kept too few clean pairs for a verdict on every
d3d11 and gl scene. The medians below are from all five pairs per side, so they are indicative only.
In every scene, B's `present.ms` (the CPU time to record and submit a frame) is higher than A's
in nearly every pair. Campfire's A side includes `src/sokol/bridge.h` and B's includes
`src/host/bridge.h`, with the same scene code.

| scene | d3d11 A | d3d11 B | gl A | gl B |
|---|---|---|---|---|
| Ui | 0.023 | 0.040 | 0.019 | 0.058 |
| Sprites | 0.020 | 0.040 | 0.030 | 0.078 |
| Text | 0.019 | 0.042 | 0.023 | 0.037 |
| Editor | 0.019 | 0.033 | 0.015 | 0.035 |
| Scroll | 0.047 | 0.062 | 0.041 | 0.053 |
| Campfire | 0.332 | 0.385 | 6.022 | 6.026 |

(ms, `present.ms` median.) GL Campfire's 6 ms is a blocking swap on both sides. Vulkan on B alone:
present 0.12-0.16 ms on the 2D scenes, 0.44 ms on Campfire; first paint 50 ms on Ui and 6-14 ms elsewhere.

Next, after the land: rerun the A/B in a quiet window for a verdict, then split `submit` per flow
(the door's per-draw path, the uniform ring, the 2D batch upload) to find where the 0.01-0.04 ms
per frame goes, before any fix.

### 2026-10-29, Mac: the shared per-draw path trimmed on wt/gpu-perf, and what is left for gl and d3d11

Branch `wt/gpu-perf` (off `wt/gpu-ms`, lands after it) trims the code every backend runs per draw
and per pass:

- `src/webgpu/` reads pool records in place, so no `PipelineRecord` or `BindGroupRecord` copy per draw.
- Draw readiness is kept until a set call changes it, as Dawn's `ValidateOperation` does. Every
  refusal still fires; the pins are in `tests/aborts/cases/webgpuDummyCases.ms`.
- The pass facts reuse one scratch.
- `src/gpu/` skips bindings that did not change since the pipeline was applied, allocates no arrays
  per apply, caches a view's colour-attachment class, and reuses the screen pass descriptor.

gl and d3d11 get the shared part without an edit. These are for the Windows side to judge. Each
was read in code by a Mac research lane and was neither measured nor rechecked by the Mac:

- d3d11: with `offsetUniforms` on, each uniform apply maps the 4 MiB dynamic ring, and each draw
  calls `VSSetConstantBuffers1` and `PSSetConstantBuffers1` (`d3d11/backend.ms` ~1126-1136,
  ~2238-2253). sokol does one `UpdateSubresource` per block and binds the constant buffers in
  `apply_pipeline` (`sokol_gfx.h` 15170-15181, 14997-15003). This was the strongest d3d11 candidate.
- d3d11: `nativeBinds = { indexFormat: 0 }` builds a struct with arrays on each pass (~1936).
- gl: `applyStencilState` (~2257-2275) issues `glStencilOpSeparate` and `glStencilFuncSeparate`
  on every pipeline apply. sokol compares against its cache first (12361-12407).
- gl: per bound unit, `cacheClearUnits` also unbinds the multisample target (~1033-1047).
- gl: attribute and blend state copy a struct per slot (~2583-2610, ~2300-2310).

The Mac A/B against sokol has no verdict yet: the shared Mac's load moved the same scene's B/A
from 1.02 to 1.22 between runs. A quiet-window rerun is next.

### 2026-10-30, Mac: writeBuffer keeps the bytes it does not write, on every backend

`wt/gpu-perf` gives buffers WebGPU's meaning: a `writeBuffer` changes only its own range. A buffer
created with `transient: true` keeps the old behaviour, sokol's `write_transient`, where bytes last
one frame (`docs/GPU.md` "Two kinds of buffer"). The door's uniform ring, its append buffers and
void2d's frame vertex buffer are transient. Two new refusals are shared by every backend and pinned
in `tests/aborts/cases/webgpuDummyCases.ms` (`writeAfterRead`, `transientUnwritten`).

The Mac verified Metal: `webgpuMetalCheck` passes, and every bench scene runs without a refusal.
The gl and d3d11 edits are only type-checked on the Mac. Please run them on Windows:

- gl (`gl/buffer.ms` `writeBuffer`, `claimBufferCopy`): only a transient buffer, or a write from 0
  over every byte ever written (`replacesWrittenBytes`), rotates the slot. Any other write is
  `glBufferSubData` in place, as Dawn's `QueueGL.cpp:99` writes it.
- d3d11 (`createBuffer`, `writeBuffer`): a `COPY_DST` buffer that is not transient is now
  `USAGE_DEFAULT`, written by `UpdateSubresource`, as Dawn's `BufferD3D11.cpp:1548-1600` writes a
  partial range. A transient buffer stays `USAGE_DYNAMIC` with discard or no-overwrite. A partial
  first write of the frame to a constant buffer that is not transient (the `offsetUniforms` path)
  stops by name, because D3D11.0 cannot update part of a constant buffer.
- New tests: `webgpuGlCheck` and `webgpuD3d11Check` "a later frame's first writeBuffer of a range
  keeps the bytes around it". They are red on the old code by construction, because the old first
  write moved to a fresh copy.
- Also on Windows: the d3d11 and gl goldens, and the 2D bench frame time, to judge
  `UpdateSubresource` against the old map-discard on a vertex buffer void2d rewrites.

### 2026-10-30, Windows: gpu-ms landed; D3D12 is its own arc

gpu-ms landed into main as `9255aa33` after a green gate: gate.sh, gate3d.sh, and web3d.sh with
WebGL2 at 42/42 and the WebGPU campfire presenting. The card `~/metascript/.wt/gpu-ms.md` is
closed. Open items stay under "Known follow-ups" above. The perf work after the land starts from
the A/B section above, with main `0cc6351b` as the last sokol side.

D3D12 runs on branch `wt/d3d12`, card `~/metascript/.wt/d3d12.md`. Two of the person's decisions
from 2026-10-28 replace step 3 of the Mac's 2026-10-28 list:
- D3D12 replaces D3D11 on Windows, and D3D11 is deleted once D3D12 covers it, not kept as the
  default.
- The port follows Heaps `h3d/impl/DX12Driver.hx` with hashlink `libs/directx/dx12.cpp`. Dawn
  `native/d3d12` and wgpu-hal `dx12` are cross-read. Mach's `d3d12.zig` is not the reference.

The Mac owns no D3D12 file.
### 2026-11-04, Windows: D3D11 uniforms per shader constant buffer, the offset ring removed

Quiet d87 (AMD Vega, msc 10a28a971, 9 rounds, pacing 16.688 ms on both sides), present ms median,
A sokol 0cc6351b / main 658ad56a / `wt/d3d11-uniforms`: Ui 0.036 / 0.045 / 0.041, Text 0.057 / 0.062
/ 0.061, Editor 0.049 / 0.066 / 0.055. firstPaint: Text 6.6 / 7.2 / 6.0, Editor 15.5 / 17.1 / 15.9,
Ui 59.6 / 76.3 / 75.0. drawScreen now matches sokol; the gap left is `beginPass` (+3 to +7 us per
frame) and Ui's firstPaint (+26%). Rig: `~/metascript/.scratch/voidab-win` 9c3b318, `w3-run.log`.


### 2026-11-08, Windows: D3D12 is the default backend, D3D11 is deleted

The person's order (2026-11-06): switch once D3D12 is correct and the consumers build and run,
then optimize. Beating sokol is milestone 2, not a condition of the switch. Measured on d87 (AMD
Vega), msc 10a28a971:
- Logic, `-d:voidD3d12` on 884d5907, WARP with the debug layer: index 3577/3581. The four reds
  (sfntPort, trueTypePort, kbFontPort digests; motionConformance, inbox
  `void/2026-11-06-pulse-on-interrupt`) fail the same way on D3D11. webgpuD3d12Check 493/493,
  doorZeroHandle 417, pipelinePrewarm 429.
- Pixels: D3D12 against D3D11 captured in the same run, 120 identical, 3 at max delta 1
  (filter/dropShadow, prim/effectOnUi, prim/shadowStack), 0 fail. The committed D3D11 goldens had
  been recorded on another GPU: D3D11 itself passed only 16/123 against them (max delta 1 in 73
  scenes, 2 in 34, no structural change), so the goldens are re-recorded on D3D12.
- Consumers: main2d, mainCampfire, mainCardTable and Neon voidWindow, voidDraw, voidInputs open,
  resize three times, close and exit 0. Neon voidCanvas exits 1 on a double door destroy on D3D11
  as well (inbox `neon/2026-11-07-voidcanvas-close-door-destroy-and-windowsnative-link`).
- Default path, no flag, after the switch and deletion: index 3577/3581 with the same four reds,
  doorZeroHandle 417, pipelinePrewarm 429, isolated 434/433, twoViews and viewSamples 1/2/4 pass.

GL core and Vulkan on Windows keep their flags (`-d:voidGlCore`, `-d:voidVulkan`) and refuse a
host view surface with an error. Speed, the baseline milestone 2 starts from (2026-11-04, quiet
d87, before the switch; present us median, sokol 0cc6351b / main D3D11 / D3D12 with three frames
in flight): Ui 24 / 52 / 104, Text 48 / 54 / 196, Editor 49 / 56 / 186, Sprites 31 / 41 / 143,
Scroll 79 / 99 / 176. firstPaint D3D12 against D3D11 (before the frame-count fix): Ui +1%,
Text +55%, Sprites +79%, Editor +27%, Scroll +23%. Where the time goes per frame on D3D12 (us):
commit 77-89 (ExecuteCommandLists 30-54, allocator and list reset 10-19, close 5-8); beginPass
OMSetRenderTargets and clears 24-25, barrier flush 8-10, RTV create 7-8, DSV create 3.5. That is
where the cost sits, not yet why D3D12 is slower; the cause is unproved. Rig
`~/metascript/.scratch/voidab-win`, logs `d7c-run*.log`.

Then, same day, on the default path with no flag (msc 10a28a971 on d87):
- Goldens re-authored on D3D12 (`96989a6e`): against the D3D11 set 16 scenes identical, 73 at max
  delta 1, 33 at 2, `prim/shadowStack` at 3, no shape moved. Metal on a Mac against the D3D12 set:
  17 identical, 106 within the bound or their budgets, 0 fail of 123.
- gate3d (`8013406f`): main's D3D11 on the same d87 and msc is the control. All 108 frames of the
  27 captures are byte-identical between D3D11 and D3D12, both fail the same stages, and both
  differ from the manifest recorded on the old box, so the 16 baselines are re-adopted on D3D12. `m14forward` and
  `m16anchor` stay on their held 0.3.0 rows (compiler card `2026-10-03`).
- The gate on Windows found four D3D12-only reds, fixed and rerun: a forced context loss destroyed
  the device with the window's swapchain open (`d7379419`, device loss 2D, colour and 3D pass);
  the batcher pin set the device up twice without shutting it down (`6f8db24a`, 435/435);
  corrupted DXBC is refused only at `CreateGraphicsPipelineState`, which now names the pipeline
  and module (`b6e95a6d`, `2a53673e`); `gate.sh` and 13 readback tests still named D3D11
  (`dd8d75e4`). webgpuD3d12Check 493, door checks 417/429/433/429, shaderBytecodeDeviceCheck 424.
- Consumers: main2d, mainCampfire, mainCardTable and Neon voidWindow, voidDraw, voidInputs load
  `d3d12.dll`, resize three times and exit 0; voidCanvas exits 1 as before.
- Not D3D12: the four index reds (the same on D3D11), JS budgets (main is over them too: windowJsEntry
  1377873 B on main, 1377993 B here, recorded 1353519 B), the gl430 runs (d87's AMD driver lacks `WGL_ARB_create_context_robustness`), and the
  `text/filteredDpi125` invariant (the AMD GPU draws the filtered copy one level off; D3D11 on d87
  captured the same bytes).

### 2026-11-11, Windows: why `present.ms` is higher on D3D12, measured to the driver

The `present.ms` row stops its timer before the swapchain's `Present`. D3D11 does almost nothing
before that call and the rest inside it and on a driver thread; D3D12 has no driver thread and pays
`ExecuteCommandLists`, the list reset and the clears on the calling thread, before `Present`. Two C
programs with no Void code reproduce the whole gap, so it is the API on this driver, not the layer.

Measured on d87 (Radeon RX Vega), msc `0e04806d3e52` on every side, quiet window
(`desk.sh run --quiet 12`, 2026-11-10T17:05Z), six rounds with the side order rotating, 120 frames a
run, medians, us a frame. A is sokol D3D11 (tree `361d2dc75786`), M is main's last D3D11
(`aebeccb17cc1`), B is main D3D12 (`e7f91cf76349`). The original rows and timers are untouched; a
probe adds `QueryPerformanceCounter` and `QueryThreadCycleTime` around the timed region and around
the native `Present`, and `QueryProcessCycleTime` over the 120 frames.

| scene | `present.ms` row A / M / B | through `Present`, wall A / M / B | through `Present`, calling-thread CPU A / M / B | process CPU a frame A / M / B |
|---|---|---|---|---|
| Ui | 38 / 44 / 160 | 407 / 508 / 227 | 155 / 153 / 228 | 596 / 586 / 579 |
| Text | 46 / 59 / 180 | 363 / 377 / 253 | 165 / 176 / 254 | 287 / 297 / 287 |
| Editor | 52 / 52 / 163 | 429 / 432 / 228 | 184 / 165 / 228 | 321 / 289 / 260 |
| Sprites | 41 / 53 / 162 | 384 / 399 / 218 | 146 / 175 / 219 | 285 / 320 / 284 |
| Scroll | 64 / 70 / 193 | 393 / 404 / 229 | 159 / 159 / 230 | 301 / 302 / 287 |

So on the row B is 3.0 to 4.2 times A; through `Present` B returns 30 to 47% sooner; on the calling
thread B spends 24 to 54% more CPU; over the process B spends the same or up to 19% less. The native
`Present` alone: A 316 to 376 wall of which 106 to 131 is CPU on the calling thread (the rest is
blocked), B 66 to 74. firstPaint is 26 to 71% higher on B (2.5 to 10 ms); this entry does not explain it.

The floor (`floor12.c` and `floor11.c` in the rig's `floor/`, untracked, built with `zig cc -target x86_64-windows-gnu -O2 floor12.c -ld3d12
-ldxgi -ldxguid -luser32`, `floor11.c` with `-ld3d11`): the same swapchain (FLIP_DISCARD, 2 buffers,
latency waitable), one pass with colour and depth clears, one instanced draw, three runs each, medians:

| | before `Present`, CPU | `Present` wall / CPU | through, wall / CPU | process CPU a frame |
|---|---|---|---|---|
| D3D11 | 15 | 312 / 131 | 327 / 144 | 243 (calling thread 155) |
| D3D12 | 131 | 70 / 71 | 200 / 202 | 228 (calling thread 228) |

D3D12's 131 us: `ExecuteCommandLists` 42, `OMSetRenderTargets` and two clears 32, allocator and list
`Reset` 16, RTV and DSV creation 13, the first barrier 11, `Close` 6, state and draw 6, `Signal` 3.
Void's B sits 18 to 46 us above that floor in the timed region, sokol's A 22 to 37 us above D3D11's,
so the two layers cost about the same and the row's gap is the floors' (131 against 15).

Tried on the floor and rejected, before-`Present` CPU against the base's 131 (runs differ by about
10): RTV and DSV created once 143 (the views drop from 13 to 4, the total does not), `BeginRenderPass`
in place of `OMSetRenderTargets` and clears 160, no depth attachment 134, a spinning wait in place of
the latency wait 141 (so the cost is not a cold CPU). No per-call change moves the floor.

Not measured: another GPU vendor's driver, Campfire and Particles, and D3D11 on a driver without a
worker thread. Rig: `~/metascript/.scratch/gpu-ms-wholeframe` (`quiet-run1.log`).

### 2026-11-11, Windows: the rows that compare backends, and a submit thread on the floor

`present.ms` stays as a same-backend regression row. Three rows now say what a frame costs whatever the
driver defers (`reportFrameCost` in `src/examples/bench2d.ms`, clocks in `src/examples/benchClock.c`):
`frameThreadCpu.ms` and `frameProcessCpu.ms` are CPU over the 120 measured frame periods, the calling
thread's and every thread's, and `frameWork.ms` is the calling thread's wall time from the frame
callback's start until the swapchain's present returned (`voidFrameWorkMs`, measured by `bridgeWin.c`
only; a host that does not measure it prints no row). They include the scene's own tick, so a side is
compared with a side on the same scene. First run on d87, D3D12, not quiet, three runs, medians: Ui
frameWork 0.711, frameThreadCpu 0.717, frameProcessCpu 0.717; Text 0.308, 0.309, 0.309 (thread and
process agree because D3D12 has no driver thread). The sokol side of an A/B is an old tree and gets
the same three rows from the rig's patch, not from this bench.

What D3D12 still loses to sokol D3D11 is calling-thread CPU, and the floor says how to take it back:
`floor12 --submitThread` records and closes the list on the calling thread and hands it to a thread
that runs `ExecuteCommandLists`, `Signal`, `Present` and the allocator and list `Reset`. Quiet d87
(`desk.sh run --quiet 5`, 2026-11-11T09:22Z), four runs, medians, us a frame:

| floor | calling-thread CPU through present | wall through present | process CPU a frame |
|---|---|---|---|
| D3D11 | 151 | 334 | 341 |
| D3D12, one thread (Void today) | 200 | 198 | 274 |
| D3D12, submit thread | 77 | 75 | 292 |
| D3D12, submit thread, RTV and DSV created once | 70 | 68 | 285 |

The handoff costs the calling thread 3.5 us and the wait for the submit thread at the next frame's
start 2.2. The submit thread adds 18 us of process CPU over one thread and stays 14% under D3D11.
With the submit calls off the calling thread, creating the views once shows (11 to 2 us), which it did
not on one thread. Not built in Void; no reference read yet (candidates: O3DE's DX12 `CommandQueue`
thread, bgfx's and Filament's render thread). sokol_gfx cannot do this: its calls belong to one thread.

### 2026-11-12, Windows: the submit thread in Void takes calling-thread CPU below sokol's

Design and the reference it ports: `docs/GPU.md` "The D3D12 submit thread". The calling thread records
and closes the list; a thread runs `ExecuteCommandLists`, `Signal` and `Present`.

Measured on d87 (Radeon RX Vega, 60 Hz), msc `e21c6e7c3666` on every side, quiet window
(`desk.sh run --quiet 12`, 2026-11-12T04:14Z to 04:19Z, round loads 1 to 15%), six rounds with the
side order rotating, 120 frames a run, medians, us a frame. A is sokol D3D11 (tree `361d2dc75786`,
rows from the rig's probe), T is tree `15e5f866020d` with the submit thread, I is T's exe with
`VOID_D3D12_INLINE_SUBMIT=1`, which is the one-thread D3D12 of the entry above.

| scene | calling-thread CPU a frame A / I / T | process CPU a frame A / I / T | calling thread's wall until present returns I / T | `present.ms` row A / I / T | firstPaint ms A / I / T |
|---|---|---|---|---|---|
| Ui | 603 / 614 / 509 | 734 / 614 / 700 | 608 / 496 | 39 / 163 / 127 | 34 / 44 / 44 |
| Text | 261 / 319 / 160 | 389 / 320 / 338 | 307 / 147 | 42 / 179 / 127 | 6 / 8 / 8 |
| Editor | 256 / 302 / 159 | 385 / 302 / 342 | 294 / 149 | 41 / 173 / 129 | 12 / 15 / 15 |
| Sprites | 282 / 334 / 185 | 408 / 334 / 361 | 324 / 173 | 40 / 172 / 125 | 4 / 7 / 7 |
| Scroll | 292 / 369 / 184 | 419 / 369 / 368 | 366 / 178 | 78 / 237 / 158 | 12 / 16 / 15 |

The two CPU columns are the same quantity on every side: cycles over the 120 measured frame periods
(`frameThreadCpu.ms`, `frameProcessCpu.ms`; on A the probe's `wf.batch.frame.*`). Against sokol the
calling thread spends 16% (Ui) to 39% (Text) less CPU a frame with the thread, where one-thread D3D12
spent 2 to 26% more, and the process spends 5 to 13% less. The thread itself costs the process 0 to
14% over one-thread D3D12. The calling thread is free 112 to 188 us sooner (`frameWork.ms`); A's
probe times from the scene's present, not from the frame callback, so A has no value in that column:
its 394 to 444 us there exclude the scene's tick that I and T include. No dropped frame on any side;
min-max per cell is in the log.

Not moved: firstPaint is the same with and without the thread, 2 to 10 ms behind sokol, unexplained.
`present.ms` stops before the present call and still holds the recording, the close, the hand-off and
the next slot's fence wait and resets, so it stays 2 to 3.3 times A; it remains a same-backend row.

Checked on tree `15e5f866020d`, d87, the thread and `VOID_D3D12_INLINE_SUBMIT=1` each:
`webgpuD3d12Check` 594/594 on WARP with the debug layer; `deviceLoss` (`-d:voidSvg`), `deviceLoss3d`
forward, pixelArt and outlined, `twoViews`, `viewSamples` 1, 2 and 4 pass; main2d and mainCampfire
open, resize three times, close and exit 0. `scripts/golden.sh` with the thread: 123 pass, 0 fail.
`src/test/index.ms` with the thread: 3645 of 3682 pass; the 37 reds are the recorded ones, the four
of the 2026-11-08 entry and the 33 of `~/metascript/.inbox/void/2026-11-04-particle-checks-red-on-main.md`
(particles2dCheck 32, particleTrailCheck 1, CPU checks with no device). `msc test` itself exits 127 on
d87 with this msc before it runs the binary it built (compiler inbox
`2026-11-12-msc-test-exits-127-on-windows`), so each check here is that binary, `out/debug/_test_*.exe`,
run through Desk.
Not run: a real device removal (the pins force a context loss), another GPU vendor, Campfire and
Particles timings, exclusive fullscreen (Void opens none; DXGI may send the window thread a message
from a `Present` on another thread, and the drain blocks without pumping).

Rig: `~/metascript/.scratch/gpu-ms-wholeframe` (`run2.sh`, side `T`, `quiet-run3-submit-thread.log`,
`tab3.py`).

### 2026-11-12, Windows: what firstPaint holds on D3D12, and the time to the first frame

firstPaint is the first `benchScene.present()`. A probe that times every `dx12*` call on the calling
thread (rig side `P`, `prepareP.py`) puts 4.3 to 7.9 ms of it in creation calls, three runs a scene,
tree `15e5f866020d`, d87, not quiet:

| inside the first present | ms |
|---|---|
| the swapchain depth, made at the first `getCurrentTexture` (`CreateCommittedResource`) | 1.6 to 1.8 |
| the frame slot's shader-visible heap pair, made at the first bind (2048 views, 2048 samplers) | 1.4 to 1.7 |
| buffers: upload pages and the scene's vertex and uniform buffers | 0.8 to 3.1 |
| atlas textures | 0 to 1.0 |

The pipelines are not in it: the bench makes them before the first present (2.7 ms with the driver's
shader cache warm, 24 to 25 ms on the first run after a build), so "PSO creation inside the first
frame" does not explain the row. Frames 1 and 2 each make their slot's heap pair again (1.3 to 2.0 ms)
and frame 1 waits 1.3 to 1.6 ms for the submit thread to finish the first present. Before the first
frame: `D3D12CreateDevice` 62 to 67 ms (103 to 119 on a first run), the queue 3 to 6, the swapchain 4.

Fixed here: each surface keeps its own depth and multisample canvas, made when the surface opens
or is fitted (`sizeCanvas` in `d3d12/backend.ms`), as sokol_app makes them with its swapchain
(`_sapp_d3d11_create_default_render_target`, `sokol_app.h` at `2e75443d`). One canvas shared by
every surface was also remade at each `getCurrentTexture` when two surfaces differ in size.

Measured on d87, msc `e21c6e7c3666`, quiet windows 2026-11-12T04:58Z (six rounds: A, T, F) and
05:08Z (three rounds: A, M, F), medians. A is sokol D3D11 `0cc6351b`, M is Void's own layer on D3D11
(`5d02d3f0`), T is tree `15e5f866020d`, F is tree `b608378e3d1e` with the fix. "Launch to first
frame" runs from just before the process starts to the end of the first present (`runE.sh`: the bench
prints `Date.now()` there; the launch adds about 30 ms of noise).

| scene | firstPaint ms A / M / T / F | launch to first frame ms A / M / T / F |
|---|---|---|
| Ui | 34.4 / 45.7 / 44.7 / 43.1 | 774 / 219 / 213 / 216 |
| Text | 5.7 / 4.4 / 7.5 / 5.9 | 737 / 161 / 189 / 183 |
| Editor | 12.9 / 10.6 / 15.2 / 13.8 | 735 / 165 / 178 / 196 |
| Sprites | 4.3 / 3.5 / 7.2 / 5.5 | 742 / 203 / 190 / 198 |
| Scroll | 12.1 / 10.9 / 15.2 / 13.3 | 742 / 160 / 209 / 173 |

(M's column is from the second window, where A read 35.0, 5.8, 11.8, 4.2, 11.9 and 749, 743, 723, 719,
736, and F 43.5, 6.1, 13.6, 5.3, 13.7 and 229, 202, 180, 214, 212.)

- The fix takes 1.4 to 1.9 ms off firstPaint; it moves the work to the surface's opening, so the time
  to the first frame does not change. F is 0.2 to 1.2 ms behind sokol on four scenes and 1.7 to 3 ms
  behind Void's own D3D11; what is left is the heap pair and the committed resources above.
- Ui's 9 ms is not the backend: Void's D3D11 has it too (45.7 against sokol's 34.4).
- The window opens its first frame 540 to 570 ms sooner than the sokol build on every scene, on D3D11
  and D3D12 alike, so that is the tree and its layer, not the API; where sokol's build spends it was
  not profiled. D3D12 is 10 to 50 ms behind Void's D3D11 there, within three rounds' spread.

Checked on tree `b608378e3d1e`, d87: `webgpuD3d12Check` 595/595 with the thread and inline (one new
test: two surfaces of different sizes keep their depth handle across three frames, nothing retired),
the window pins of the entry above both ways, `scripts/golden.sh` 123 pass, the index at its 37
recorded reds.

Not done, in the order the numbers suggest: one shader-visible heap pair bumped across frames and
recycled by serial, as Dawn's `ShaderVisibleDescriptorAllocator` does (not read line by line yet),
in place of a pair per frame slot; buffers and textures placed in pooled heaps instead of one
committed resource each; `D3D12CreateDevice`'s 62 ms.

Rig: `quiet-run4-first-frame.log`, `quiet-run5-first-frame-d3d11.log`, `probe1-first-frame-calls.log`,
`probetab.py`, sides `EA`, `EM`, `ET`, `EF`.

### 2026-11-12, Windows: one shader-visible heap of each kind, handed out as a ring by submit serial

The pair of shader-visible heaps a frame slot made at its first bind (the 1.4 to 1.7 ms row of the
entry above, paid again in frames 1 and 2) is gone. The device makes one view heap (4096) and one
sampler heap (256) when it opens and hands ranges out as a ring keyed by the submit serial, a port of
Dawn `da6952f30` read line by line (anchors and what is not ported: GPU.md, "Where it differs from
Heaps"). A probe of every `dx12*` call (rig side `PR`, three runs a scene, in the window below): the
two heaps cost 0.95 to 1.27 ms together at device open, before the first present, and frames 1 and 2
create no descriptor heap.

Measured on d87, msc `e21c6e7c3666`, one quiet window 2026-11-12T06:23Z to 06:29Z (load 6% before, 0%
after), six rounds, sides interleaved with the order rotating, medians. A is sokol D3D11 `0cc6351b`,
F is tree `b608378e3d1e` (a pair per frame slot), R is tree `a0fcdfe59852`.

| scene | firstPaint ms A / F / R | launch to first frame ms A / F / R | calling-thread CPU a frame ms F / R |
|---|---|---|---|
| Ui | 34.3 / 42.8 / 41.3 | 746 / 212 / 204 | 0.463 / 0.465 |
| Text | 5.9 / 6.1 / 4.4 | 694 / 179 / 179 | 0.158 / 0.153 |
| Editor | 11.8 / 13.4 / 11.7 | 726 / 191 / 187 | 0.156 / 0.159 |
| Sprites | 4.3 / 5.5 / 3.7 | 723 / 190 / 187 | 0.171 / 0.172 |
| Scroll | 11.8 / 13.5 / 11.6 | 736 / 188 / 177 | 0.178 / 0.184 |

- firstPaint drops 1.4 to 1.9 ms on every scene; R's highest round is below F's lowest on four, and on
  Ui the ranges overlap (40.7 to 42.9 against 42.1 to 44.9). Against sokol R is level on Editor and Scroll (0.1 and 0.2 ms ahead) and 0.6
  and 1.5 ms ahead on Sprites and Text; Ui stays 7 ms behind, which Void's D3D11 had too.
- The time to the first frame and the frame rows (`frameThreadCpu.ms`, `frameWork.ms`,
  `frameProcessCpu.ms`, `present.ms`) do not move: every R median lies inside F's range.
- Not measured: memory (three pairs of 2048 + 2048 descriptors became 4096 + 256, by the sizes
  alone), and any scene that fills a heap. No bench does, so growth and the pool run only in the
  checks below, on WARP.

Checked on tree `1319b2ed921b` (R plus a counter of heaps made and its pin), d87:
`webgpuD3d12Check` 598/598 with the submit thread and inline. Two ring tests replace the cursor
test; 300 groups in a frame grow the sampler heap once and five such frames grow it at most twice;
4200 groups a frame fill the 2048-sampler heap twice, the first frame makes five heaps and three more
frames make at most three, where making two a frame would give eleven. `deviceLoss`, `deviceLoss3d`
forward, pixelArt and outlined, `twoViews`, `viewSamples` 1, 2 and 4, main2d and mainCampfire resize
three times and close, both ways. `scripts/golden.sh` 123 pass on tree `a0fcdfe59852`. The index was
not rerun: only `d3d12/descriptor.ms` changed, and its consumers are the backend these checks drive.

Rig: `quiet-run6-visible-heap-ring.log`, `tabE.py`, sides `ER`, `PR`, `runP2.sh`.

### 2026-11-12, Windows: what creating a buffer or texture costs, committed against placed

Before choosing how to stop paying one `CreateCommittedResource` per buffer and texture (4 to 7 ms
of buffers and 2 to 3 ms of textures before the first present, probe side `PR`), a C program creates
the sequence the 2D benches create and keeps it alive, one variant a process: committed as Void does
now, committed with `D3D12_HEAP_FLAG_CREATE_NOT_ZEROED`, and placed in heaps of at least 4 MB per
kind (buffers, upload, textures) with and without that flag, the shape of Dawn `da6952f30`
`ResourceAllocatorManagerD3D12.cpp` (`CreatePlacedResource`, `kMinHeapSize`). d87 (AMD Vega), six
rounds interleaved, medians in microseconds, not a quiet window:

| created | committed | committed, not zeroed | placed | placed, not zeroed |
|---|---|---|---|---|
| upload buffer 2 MB (first in its heap) | 863 | 843 | 995 | 1047 |
| texture 2048 x 2048 rgba8 (first, 16 MB) | 2754 | 2757 | 2762 | 2791 |
| default buffer 64 KB, first | 814 | 762 | 1332 | 1337 |
| default buffer 64 KB, next three | 450 to 525 | 423 to 466 | 1 to 4 | 1 to 2 |
| texture 512 x 512, first | 624 | 564 | 1104 | 1112 |
| texture 512 x 512, second | 555 | 512 | 12 | 11 |
| upload buffer 1 MB, two | 500, 424 | 452, 393 | 3, 1 | 2, 1 |
| all ten | 7994 | 7578 | 6244 | 6370 |

- A committed resource costs 0.4 to 0.9 ms whatever its size up to 2 MB; the same resource placed in
  a heap that already exists costs 1 to 12 us. The first placement of a kind pays for its heap (1.0
  to 1.3 ms for 4 MB), more than the committed resource it replaces.
- The 16 MB texture costs 2.75 ms every way: that is the memory, not the call, and pooling does not
  touch it.
- Skipping the zero fill is not where the time goes: 5% on the committed sequence and nothing on the
  placed one, inside the rounds' ranges. Dawn sets the flag because it clears resources itself
  (`Toggle::D3D12CreateNotZeroedHeap`); Void does not track initialisation, so the flag would show a
  new texture the process's old memory for no measured gain. Rejected.
- So pooled heaps are worth about 1.7 ms of this 8 ms sequence at launch, and their larger effect is
  on a resource created while the app runs: 0.4 to 0.9 ms inside a frame becomes microseconds.

What Void itself creates before the first present, one run a scene on the probe side `PR` printing each
size (tree `a0fcdfe59852`, d87, not quiet), with its cost in milliseconds:

| created (every 2D bench unless named) | size | ms |
|---|---|---|
| upload buffer, a transient buffer's three frame copies | 12 MB | 1.3 to 2.6 |
| the canvas depth texture, 1280 x 720 | 3.7 MB | 1.4 to 2.1 |
| upload buffers, three frame copies each | 3 MB, 2 MB | 0.5 to 0.8 each |
| default buffers | 48 B, 96 B | 0.3 to 0.5 each |
| textures | 1 x 1, then 1024 x 1024 r8 (Sprites 128 x 117) | 0.4, then 0.7 to 1.0 |
| one or two more buffers, by scene | 1 MB to 8 MB (Ui 8 MB default and 6 MB upload) | 0.6 to 1.9 each |

- Dawn places a resource only when its size, rounded up to a power of two, fits one 4 MB heap
  (`BuddyMemoryAllocator::Allocate`), and commits the rest. Here that leaves the 12 MB, 8 MB and 6 MB
  buffers committed, gives the 3 MB buffer and the depth texture a heap each, and shares heaps only
  between the 48 B and 96 B buffers, the two textures and the 1 to 2 MB buffers. By the table above
  the three first heaps (1.0 to 1.3 ms each against 0.4 to 0.9) cost what the three or four shared
  creations save: about nothing at launch on these scenes, for 12 MB of heaps held. Estimated from
  the two tables, not built.
- The time before the first present follows the megabytes created (roughly 0.4 ms a resource plus
  0.05 to 0.2 ms a megabyte), and most of them are the frame copies of transient buffers: three
  copies of every such buffer are made at once.

Rig: `floor/create12.c`, `floor/runCreate.sh`, `create1.log`, `runSizes.sh`, `sizes1.log`.

### 2026-11-12, Windows: buffers up to 4 MB in shared heaps, and what a buffer made while running costs

A buffer of 4 MB or less is now placed in a 4 MB heap that buffers share, instead of one committed
resource each (design, Dawn anchors and what stays committed: GPU.md, "Where it differs from Heaps").
The person's rule for the choice, 2026-11-12: follow an earlier design when its gain is larger or
reaches further. Read for it: Dawn `da6952f30` places every resource up to 4 MB
(`ResourceAllocatorManagerD3D12.cpp`, `BuddyMemoryAllocator.cpp`, `PooledResourceMemoryAllocator.cpp`);
O3DE `f3a23b1` creates buffers through D3D12MA (`Device::CreateD3d12maBuffer`, `USE_AMD_D3D12MA` in
`RHI/Device.h`) and commits images (`ImagePool.cpp`); bgfx `0d1856c` (`renderer_d3d12.cpp`) and Kore
`b75594b` (`backends/gpu/direct3d12/sources/device.c`) commit everything, as Heaps does.

What a buffer created while the app runs costs: a program with no window opens the real adapter,
creates 64 vertex buffers of 64 KB, destroys them and submits six empty frames, twelve rounds
(rig `benchChurn.ms`). d87 (AMD Vega), msc `e21c6e7c3666`, six runs a side interleaved, in the window
below, microseconds for one `createBuffer`, median [lowest to highest]:

| round | committed (tree `1319b2ed921b`) | shared heaps (tree `74c5665039f0`) |
|---|---|---|
| 0, the first heap is made | 330 [289 to 377] | 17.7 [16.6 to 20.3] |
| 1, the first reused ranges, an upload heap for the zeros | 327 [305 to 380] | 26.7 [25.7 to 34.0] |
| 2 to 11, every range reused and zeroed | 299 to 328 | 3.6 to 4.0 |

The 2D benches, same window (2026-11-12T08:29Z to 08:35Z, six rounds, sides interleaved with the
order rotating, medians). A is sokol D3D11 `0cc6351b`, R is tree `1319b2ed921b`, H is this tree. The
window was not clean: load read 52% as it opened and 8% after, and R's firstPaint medians are 1.2 to
4.9 ms above its own in the 06:23Z window, so read H against both.

| scene | firstPaint ms A / R / H | R in the 06:23Z window | launch to first frame ms A / R / H | calling-thread CPU a frame ms R / H |
|---|---|---|---|---|
| Ui | 38.4 / 46.2 / 43.9 | 41.3 | 832 / 230 / 206 | 0.539 / 0.532 |
| Text | 6.5 / 5.7 / 4.2 | 4.4 | 801 / 161 / 176 | 0.176 / 0.178 |
| Editor | 12.6 / 14.5 / 11.4 | 11.7 | 833 / 202 / 178 | 0.174 / 0.175 |
| Sprites | 4.5 / 5.5 / 3.1 | 3.7 | 775 / 203 / 170 | 0.191 / 0.192 |
| Scroll | 12.9 / 13.3 / 11.1 | 11.6 | 766 / 193 / 177 | 0.199 / 0.190 |

- firstPaint does not get worse: H is below R on every scene in this window and 0.2 to 0.6 ms below
  R's cleaner 06:23Z medians on four, with Ui 2.6 ms above that one. The ranges of R and H overlap on
  every scene, so the size of a gain at launch is not established; the earlier estimate of about
  nothing stands.
- The frame rows do not move: every H median of `frameThreadCpu.ms`, `frameWork.ms`,
  `frameProcessCpu.ms` and `present.ms` lies inside R's range, except the two rounds below.
- Editor's `present.ms` read 0.47 and 0.88 in two of H's six rounds (0.13 to 0.15 in the other four
  and in all six of R). A probe of every `dx12*` call that takes 2 ms or more (rig sides `SR`, `SH`,
  `prepareSlow.py`, eight runs a scene, not quiet) puts it in one call, `dx12SubmitDrain` at
  `getCurrentTexture`, 43 to 93 ms once near the 52nd to 58th present, and on both trees: one of
  sixteen runs of R (Editor, `present.ms` 0.95) and one of sixteen of H (Scroll, 0.59). So it is the
  submit thread's wait for the previous present, not the heaps. What holds it, and whether sokol's
  build stalls there too: the 2026-11-13 entry (not the present; another session's job on the host).

Checked on tree `74c5665039f0` (d87; H was built from `9dbc666523d8`, the same code with the GPU.md
entry): `webgpuD3d12Check` 601/601 on WARP with the debug layer, with the submit thread and inline;
three new tests (buffers up to 4 MB share one heap and a 5 MB one makes none; a destroyed buffer's
range is handed out only after its serial completes and the emptied heap is reused; a buffer placed
where a destroyed one lived reads zero). With the zero fill switched off the check stops at its
first failing test, so the fill is what the third test observes. `deviceLoss`, `deviceLoss3d`
forward, pixelArt and outlined, `twoViews`, `viewSamples` 1, 2 and 4, main2d and mainCampfire resize
three times and close, both ways; `scripts/golden.sh` 123 pass. The index was not rerun: the change
is in `d3d12/` and the checks above drive that backend.

Not done:
- Textures stay committed (0.4 to 1.0 ms each at creation). Placing them needs a zero fill of each
  mip and layer of a reused range, and a placed render target needs a clear or discard first.
- The Vulkan backend places buffers and textures in shared blocks (`vulkan/memory.ms`) and no code
  there clears a reused range (read, `vulkan/resources/buffer.ms` and `texture.ms`; not
  run), so a new Vulkan resource can show a destroyed one's bytes where D3D12 and Metal read zero.
- An emptied heap is never released while the device lives; no measurement of an app that grows and
  shrinks. One GPU vendor. No memory measurement.

Rig: `quiet-run7-pooled-buffer-heaps.log`, `smoke7.log`, `slow1.log`, `benchChurn.ms`,
`runChurn.sh`, `prepareSlow.py`, `runSlow.sh`, sides `EH`, `SH`, `SR`.

### 2026-11-13, Windows: the 43 to 93 ms wait at `getCurrentTexture` is the host under another session's job

The wait the entry above left open is not a blocked `Present` and not the frame design. It appears
only while another session's job runs on d87, sokol's build stalls in the same moments, and on the
empty host neither does.

Read first, for where a project waits for its present: Dawn `da6952f30` and sokol at the pin call
`Present` on the calling thread with two flip-discard buffers (`native/d3d/SwapChainD3D.cpp`
`PresentModeToBufferCount`, `sokol_app.h` `_sapp_d3d11_present`); O3DE `f3a23b1` presents on its queue
thread and waits for it at the end of the frame (`CommandQueueContext::End`); bgfx `0d1856c` is the
one that uses the latency waitable, waiting on it right after `Present` (`renderer_d3d12.cpp`). In
all four a slow present or a late thread lengthens the frame outside what `present.ms` times; in Void
the next frame's `getCurrentTexture` waits for the submit thread, inside it.

Probe (rig `prepareStall.py`, sides `SA` = sokol D3D11 `0cc6351b`, `SQ` = void `3075c9c0`, whose
`d3d12.c` and `bridgeWin.c` equal `fc3f60ec`, `SQP` = `SQ` with the submit thread at
`THREAD_PRIORITY_ABOVE_NORMAL`; msc `1b493b622aca`): the bench prints every gap of 30 ms or more
between two frame callbacks, on both builds; the D3D12 build also keeps its last 128 events (wait on
the latency waitable, frame callback, `dx12SubmitDrain`, `dx12FenceWait`, `ExecuteCommandLists`,
`Present`, and for the last two the time from the call that queued the item to its start) and prints
them around any event of 25 ms or more. Editor and Scroll, d87, 2026-11-12T16:15Z to 17:07Z. Runs
with a gap of 40 ms or more after the third frame, over runs:

| what ran beside the bench | sokol | D3D12, submit thread | D3D12, inline | D3D12, thread above normal |
|---|---|---|---|---|
| nothing (27 rounds of a quiet window) | 0 / 54 | 0 / 54 | | |
| 12 spinning processes, load 100% | 0 / 24 | 0 / 24 | 0 / 24 | |
| the rig's own build in a loop (side EH, three scenes; 8 rounds) | 0 / 16 | 0 / 16 | 0 / 16 | 0 / 16 |
| another session's 8-core job on d87 (the ledger rows below) | 5 / 38 | 5 / 38 | 1 / 20 | 0 / 16 |

- The last row is the rounds that overlap another session's 8-core job in
  `~/metascript/.gate-host/ledger.tsv`: both smoke rounds (compiler-worker-B, from 16:13:41), the
  first nine rounds of the quiet window (compiler-worker-B, 16:21:59 to 16:27:12; the window opened
  at 16:25:14 beside it) and rounds 9 to 16 beside the looping build (managed-toolchain, from
  17:02:36). Every stalled run is in those rounds and most of those rounds do not stall: beside the
  last job the stalls came in its final minute only. Which part of such a job does it (the tree
  copied over scp, a toolchain install, a test phase) was not traced, and the rig's own looping
  build did not reproduce it.
- sokol's largest gaps there are 4.4 and 9.5 s, D3D12's 0.9 and 1.9 s. The counts do not separate the
  two builds, so nothing here says the submit thread makes Void stall more.
- `Present` itself took 4.7 ms at most in a stalled run (0.1 ms otherwise). The time is in the
  submit thread starting its item 10 to 66 ms after it was queued, in the wait on the latency waitable
  (up to 340 ms) and in whole frames that do not run. The probe reads `GetFrameStatistics` after each
  `Present` before the thread goes idle, so part of a long drain may be that call.
- The two windows where the stall was first seen had the same cause: pixel-art-over-2's 8-core D3D12
  gate ran on d87 from 08:18:44Z to 09:06:31Z, across the 08:29Z quiet window of the entry above and
  the 08:43Z probe. The firstPaint and frame rows of that entry were taken beside it.
- A stalled run reads differently on the two builds: sokol's `present.ms` stays at its usual value
  (0.05 to 0.13) because its present is outside the timer, D3D12's rises (0.44 to 50). A `present.ms`
  outlier on D3D12 is therefore checked against the frame gaps before it is read as a cost.
- Above-normal priority for the submit thread (Flutter `b98afb5`,
  `shell/platform/windows/flutter_windows_engine.h` `WindowsPlatformThreadPrioritySetter`, for its
  raster thread) had no stalled run in 16, against 5 in 38 without it; the stalls cluster in time,
  so that does not show an effect. Not adopted.

Nothing in Void changed. Rig: `prepareStall.py`, `runStall.sh`, `stall2.sh`, `stall4.sh`,
`tabStall.py`, `stall-smoke1.log`, `stall-quiet1.log`, `stall-load1.log`, `stall-build1.log`. The quiet
window that opened beside a running job is reported in
`~/metascript/.inbox/landing/2026-11-13-quiet-window-on-d87-opens-beside-a-running-job.md`.

### 2026-11-13, Windows: Ui's firstPaint gap to sokol is in `Scene2D.paint`, above every backend

The Ui scene's firstPaint is 5 to 8 ms behind sokol's build on both D3D11 and D3D12 (the 2026-11-12
firstPaint entry). Where it sits, d87, msc `1b493b622aca`, ten runs a side interleaved with the order
rotating, medians, not a quiet window (another session's jobs ran there; the two sides share it):

- Same work on both sides: 40 glyph rasterizations, 48,890 UI instances, 20,000 nodes. Upload bytes
  differ, 5,280,120 against 6,062,360, by exactly 16 bytes an instance: the clip-rect lane of
  `3a3794ae` (`UI_STRIDE` 108 to 124, `instanceLayout.ms`; VOID2D.md records it).
- That lane is not the gap. `3a3794ae^` against `3a3794ae`, both built here, ten runs: firstPaint
  50.2 against 50.9 ms, ranges 43.1 to 54.0 and 43.8 to 77.9.
- Timers inside `Scene2D.presentAt` (rig `preparePhases.py`, sides `TA` = sokol `0cc6351b`, `TH` =
  `fc3f60ec`; the first call only): `prepare` 34.2 against 40.9 ms, and the screen pass begin, draw,
  end and commit together under 0.3 ms on both. The backend's part of firstPaint is not the gap.
- Inside `prepare`: `paint` 29.3 against 36.9 ms (+7.6), `context.prepare` 5.1 against 3.8 (-1.4),
  scopes, clear and retry 0.
- A bisect of the 1,603 commits between `0cc6351b` and `3a3794ae^` was not possible: seven evenly
  spaced points do not build with the current msc (type errors the compiler now reports: a nullable
  `hit`, `cstring` to `string`, a struct field holding a `Readonly<Span>`), and an older compiler
  would put its own change in the comparison.

Cut further, same sides and recipe, ten runs each, medians (2026-11-14; timers add about 2 ms on
both sides):

| inside `paint`, first frame | sokol `0cc6351b` | `fc3f60ec` |
|---|---|---|
| `syncOrder` | 14.3 | 20.1 |
| of it: `shapeIfChanged`, 10,000 labels | 14.3 | 20.7 |
| of it: world matrices, mesh bounds | 0.8 | 0.8 |
| `drawOrder` | 15.7 | 18.1 |
| `openBracket`, `refreshOrder`, `finishRecording` | 0.3 | 0.3 |
| inside `shapeLabel`, 10,000 calls: the shaping call | 9.9 (`shapeText`) | 13.6 (`shapeLines`) |
| the wrap call | 2.4 (`wrapOnGrid`) | 5.9 (`wrapLines`) |
| `runDecorations` | 0.2 | 0.2 |

- The labels are the numbers 0 to 9999, one line of 1 to 4 characters each, so the gap is a fixed
  cost a label pays, about 0.7 us more: `shapeLines` and `wrapLines` (the per-hard-line shape,
  wrap and kept lines of the keystroke work) against the whole-text `shapeText` and `wrapOnGrid`.
  Read, not measured: `shapeLines` makes a `Map` (`byText`) and several `Vec`s on every call, also
  for a one-line label that never uses them (`textLayout.ms` `shapeLines`).
- `drawOrder`'s 2.4 ms was not cut.

Not done: which allocations or steps inside `shapeLines` and `wrapLines` hold the 7 ms, and the
fix. `paint` and `syncOrder` are the same code in both trees; `shapeIfChanged` differs only in how it
takes the ink box (per glyph against per wrapped row), and that rest of it (ink box, selection) is
3.3 ms against 2.0, faster here (`ui-phases5.log`: `shapeIfChanged` less the three calls above).

Rig: `uiRows.sh`, `uiBisect.sh`, `preparePhases.py`, `prepareShape.py`, `tabPhases.py`,
`ui-rows1.log`, `ui-bisect1.log`, `ui-bisect2.log`, `ui-phases1.log` to `ui-phases5.log`, sides
`EA`, `EH`, `Ec`, `Ed`, `TA`, `TH`.

### 2026-11-14, any platform: a label's first shape and wrap allocate less

The 7 ms of the entry above is the fixed cost per label of `shapeLines` and `wrapLines` against the
older `shapeText` and `wrapOnGrid`, and most of it is allocation. A CPU bench of 10,000 one-line
labels `0` to `9999` through both paths (rig `~/metascript/.scratch/gpu-ms-shape`, `shapeMicro.ms`),
same binary, the old path as its control:

- The gap reproduces off Windows: rtx, shape 5.4 against 6.7 ms, wrap 2.4 against 4.9; on d87 the
  same bench gives +2.3 and +3.4, larger where an allocation costs more.
- DRC counters (`-DMS_DRC_STAT`, exact): 2 objects a label on the old path, 9 on the new (the
  bench's own empty layout per label included). They do
  not count Vec buffers: a Vec's first `push` allocates room for 1 and grows to 2 and 4
  (`msArrayPrepareAdd`, `msArrayResizeCap`, as Nim's seq), so a label's `ink` row (4 floats) took
  3 allocations and its copy into the flat layout another 3 to 4. Reference counting adds 13
  operations a label and no cycle collection.
- Not the cause, measured: `perf` is closed on rtx (`perf_event_paranoid` 4) and valgrind is not
  installed; cuts were placed by `performance.now()` timers and then confirmed by A/B.

Changed in `textLayout.ms`, each without a change in result: `shapeLines` builds its by-text `Map`
and slices the line's text for it only when the cache holds lines; a one-line text keeps the
caller's string; `wrapLine` fills the line's own `LineWrap` instead of replacing it; `rowInk` sizes
`ink` once; `wrapLines` overwrites the flat glyphs and rows in place, grows them only when short and
truncates at the end. The last is the second try: sizing the flat arrays with `length =` after
clearing them zero-filled every glyph on each keystroke, and EditorTyping's `frameWork` rose 1.97 to
2.07 ms.

| d87, msc `1b493b622aca`, ten runs a side interleaved, medians | sokol `0cc6351b` | `5410e3af` | this change |
|---|---|---|---|
| `ui.firstPaint.ms` | 35.4 | 42.3 | 40.4 |
| `editorTyping.frameWork.ms` | | 1.75 | 1.76 |
| `editor.firstPaint.ms`, `scroll.firstPaint.ms` | | 11.3, 11.3 | 10.9, 11.1 |
| `ui.frameWork.ms` | | 0.45 | 0.44 |

Checks on rtx, `-d:voidDummy`: the text index (lineShapes, textLayout, labelText, bidi layout, caret
and selection, node, metrics, nerd font) 763/763, and with `-d:voidShaper -d:voidTextOutline`
(shapedLayout, textCache, bidiShaped, labelOutline) 597/597.

Left of the Ui gap, 5 ms, located but not cut (2026-11-14, same rig):

- Allocation calls a label, counted with the runtime heap routed to malloc (`-DMS_HEAP_USE_MALLOC=1`,
  an LD_PRELOAD counter, rtx; `allocCount.c`, `allocRun.sh`): shape 11 against 17, wrap 5 against 9,
  26 against 16 in all; 8 of the old path's 16 are `realloc` from Vec growth, in code both trees
  share.
- Rejected, measured: one Vec of per-line starts in place of `runMapStarts`, `glyphStarts` and
  `rowStarts` took two of those calls off a label and moved nothing: Ui firstPaint 40.36 against
  40.32 ms, EditorTyping `frameWork` 1.71 against 1.75, a d87 quiet window, ten runs a side
  (`quiet-rows4.log`). A small allocation from the runtime heap is cheap; what the cut above
  recovered came with the growth chains, zero fills and the `Map`, so a count of calls does not
  predict time and a public Vec `reserve` is not argued by it.
- `drawOrder`, timers on both trees (rig `prepareDraw.py`, `prepareLabel.py`, sides `DA` = sokol,
  `DF` = this change; `draw-phases1.log`, `draw-phases2.log`): `drawOwn` 16.3 against 18.5 ms, of it
  `emitLabel` 11.6 against 13.4 and `emitBox` 2.5 against 2.7. Inside `emitLabel`, `placeLabel` 3.7
  against 4.8 (its per-line `placedLines` and the kept-line check), the glyph emits 6.5 against 5.9,
  and the line-emit keys of the keystroke work 0.3 plus 0.2, timer cost included.
- Not traced further: no sampling profiler on the hosts (rtx `perf_event_paranoid` 4, no valgrind;
  d87 none installed), and the timers' own cost is near the per-label differences left.

Rig: `shapeMicro.ms`, `instrument.py`, `ab.sh`, `shapeMicroAb.sh`, `shapeMicroStat.sh`, `tab.py`,
`timers1.log`, `ab1.log`, `ab-d87-1.log`, `ab-d87-2.log`, `stat1.log`; whole-frame rig
`sceneRows.sh`, `tabRows.py`, `shape-rows1.log`, `shape-rows2.log`, sides `UH`, `UF`.

### 2026-11-15, any platform: a sampling profile of label shaping, and glyph indices cached per face

A sampler of our own (rig `~/metascript/.scratch/gpu-ms-shape`, `sampler.c`, an LD_PRELOAD
CLOCK_MONOTONIC timer at 20 kHz walking frame pointers, `symbolize.py`; `perf` stays closed on rtx)
over the 10,000-label bench, 17,000 to 21,000 samples a path:

- `findGlyphIndex`, stb_truetype's cmap search (`trueType.ms`), held 18.5% of the old path and 15.6%
  of the new, all of it called from `shapeText`: about two searches a codepoint (`coversGrapheme`
  choosing the cluster's face, then the glyph), with no cache. Both trees pay it.
- Vec growth (`msArrayPrepareAdd`) 12 to 13%, most of it inside `shapeText`; `ensureDefaultFont`
  4.3% inclusive, of which a `FontEntry` destroy on its early return: compiler inbox
  `2026-11-15-early-return-destroys-an-unbuilt-call-temp`.

Changed: `findGlyph` (`glyph/faces.ms`) keeps each face's codepoint to glyph answers in
`GlyphFace.glyphIndices`, as the face already keeps `kernUnits`; the colour and browser paths are
not cached. A face's bytes and layout are set before it enters `state.faces` (`copyFace` builds a
new face), so an answer cannot outlive its table. Prior art for caching per-codepoint answers,
misses included: Ghostty `src/font/SharedGrid.zig:139-180` (765ee6842), which void already follows
for the face (`faceSlotFor`'s `resolved`).

| d87 quiet window, msc `1b493b622aca`, ten runs a side, medians | sokol `0cc6351b` | `4680151b` | this change |
|---|---|---|---|
| `ui.firstPaint.ms` | 35.0 | 40.1 | 37.1 |
| `editor.firstPaint.ms` | | 10.95 | 9.95 |
| `editorTyping.firstPaint.ms` | | 11.05 | 10.20 |
| `editorTyping.frameWork.ms` | | 1.65 | 1.64 |
| `ui.frameWork.ms` | | 0.41 | 0.42 |

On rtx the bench's shape step fell 4.85 to 3.30 ms (old path) and 6.08 to 4.34 (new). Checks on
rtx: the text index 764/764, with `-d:voidShaper -d:voidTextOutline` 598/598.

A first quiet window was discarded: another session's 2-core job ran on d87 through it (ledger
20:22:23 to 20:32:03Z against the window 20:24:34 to 20:31:37Z; `.inbox/landing/2026-11-13-quiet-window-on-d87-opens-beside-a-running-job.md`).

Left of the Ui gap, 2.1 ms. Next in the profile: `void2dGlyphAdvance` 4.9% and
`void2dGlyphFaceMetrics` 2.9% (each call rebuilds a `FontInfo` through `fontOver` and reads `hmtx`,
`hhea` and `head` again), and the `ensureDefaultFont` destroy above.

Rig: `sampler.c`, `symbolize.py`, `profRun.sh`, `abFiles.sh`, `prof1.log`, `prof1-callers.log`,
`glyphcache1.log`; whole-frame rig `quiet-rows5.log` (discarded), `quiet-rows6.log`, side `UC`.

### 2026-11-15, any platform: a face's scale, advances and vertical metrics read once

The profile after the glyph cache put `void2dGlyphAdvance` at 4.9% and `void2dGlyphFaceMetrics` at
2.9% of the bench, and `fontOver` at 2.8%: `void2dGlyphScale` rebuilt a whole `FontInfo` on every
call to read `unitsPerEm` from `head`, and advances and `hhea` were read again per glyph and per
wrap. `GlyphFace` now keeps `unitsPerEm`, the advance per glyph (`advanceUnits`, as `kernUnits`) and
the vertical metrics after their first read; the scale stays `sizePx / unitsPerEm`, so every result
is the same float. Afterwards `fontOver` and `void2dGlyphAdvance` leave the profile's top entries.

| d87 quiet window, msc `1b493b622aca`, ten runs a side, medians | sokol `0cc6351b` | `13f7b394` | this change |
|---|---|---|---|
| `ui.firstPaint.ms` | 38.0 | 40.6 | 39.6 |
| `editorTyping.firstPaint.ms` | | 11.1 | 10.1 |
| `editor.firstPaint.ms` | | 10.4 | 10.2 |
| `editorTyping.frameWork.ms` | | 2.06 | 2.07 |

The whole host ran slower in this window than in the one before (sokol 38.0 against 35.0, no other
job in the ledger), so compare the columns of one table only. Checks on rtx: the text index
764/764, with `-d:voidShaper -d:voidTextOutline` 598/598. Rig: `metrics1.log`, `quiet-rows7.log`,
side `UM`.

### 2026-11-17, Windows: textures that are not render targets in shared heaps; Vulkan zeroes every new resource

A single-sampled color texture of 4 MB or less that is neither a render target nor a depth target is
now placed in a 4 MB heap that such textures share (`ALLOW_ONLY_NON_RT_DS_TEXTURES`, Dawn
`da6952f30` `Default_OnlyNonRenderableOrDepthTextures`), instead of one committed resource each. A
texture placed on a range an earlier one used is written with zeros in every mip, layer and slice
from one zeroed upload of its largest mip, as Dawn's `ClearTexture` copies (design and what stays
committed: GPU.md, "Where it differs from Heaps"). Render targets, depth and multisampled textures
stay committed: a placed render target must be cleared before its first use, and the canvas depth
of a window above about 1365 x 768 does not fit a 4 MB heap anyway.

d87 (AMD Vega), msc `2e3db04cfb2` on both sides, quiet windows 2026-11-16T19:02Z (six rounds),
19:16Z (six) and 19:19Z (ten), sides interleaved with the order rotating, no other d87 job in the
ledger inside any window. `UM` is main `42f804a7`, `TH` this change; `EUM` and `ETH` the same with
the launch epoch printed. Medians [lowest to highest]:

| | `UM` / `EUM` | `TH` / `ETH` |
|---|---|---|
| `createTexture` 64 KB while running (`benchChurnTex.ms`: 64 a round, destroyed, six frames), rounds 2 to 11, us | 290 to 310 | 13.7 to 16.3 |
| the same, round 0 (first heap) and round 1 (first reused ranges, an upload page for the zeros), us | 312, 312 | 27.0, 40.8 |
| `text.firstPaint.ms`, 19:19Z | 3.35 [3.10-3.48] | 2.71 [2.57-2.78] |
| `editor.firstPaint.ms`, 19:19Z | 9.47 [9.20-9.59] | 8.59 [8.42-8.97] |
| `ui.firstPaint.ms`, 19:19Z | 35.9 [35.0-37.8] | 33.9 [33.2-36.4] |
| `sprites.firstPaint.ms`, 19:19Z | 2.68 [2.60-3.32] | 2.77 [2.67-3.15] |

- Text and Editor drop 0.6 to 0.9 ms with disjoint ranges, Ui 2.0 ms with overlapping ones; the 19:02Z
  window agrees (Text 3.54 to 2.82, Editor 9.76 to 9.26, Ui 37.4 to 35.9). Sprites is 0.08 to 0.16 ms
  slower in all three windows, inside the ranges: its one texture now pays for the texture heap.
- Launch to first frame does not move: over 16 rounds the medians differ by -11.5 to +9.5 ms with
  the signs mixed across scenes, inside the 135 to 456 ms ranges. The frame rows (`frameThreadCpu`,
  `frameWork`, `present`) are equal within 0.006 ms.

Vulkan: every new image went from `LAYOUT_UNDEFINED` straight to its resting layout and no new
buffer was filled, and Vulkan promises no zeroed memory from `vkAllocateMemory`, so a new resource
could show any bytes, not only a destroyed one's (the finding of the 2026-11-12 entry, wider than
read then). Now, as Dawn does at first use (`ClearTexture` in `TextureVk.cpp`, `InitializeToZero`
in `BufferVk.cpp`), every image is created with `TRANSFER_DST` and cleared to zero
(`vkCmdClearColorImage`, `vkCmdClearDepthStencilImage`) before it reaches its resting layout, every
device-local buffer is filled with `vkCmdFillBuffer` (its size rounded up to 4) and a mappable one is
zeroed through its mapping. Not measured: what the clear costs per creation.

Checked on d87: `webgpuD3d12Check` 604/604 on WARP with the debug layer, with the submit thread and
inline; two new tests (textures share one heap while a render target and a 16 MB texture are
committed; a texture placed where 64 destroyed ones lived reads zero in every mip, layer and slice
of a 2D array and a 3D texture) and the second goes red with the zero fill turned off.
`webgpuVulkanCheck` (`-d:voidVulkan`, AMD) 19 tests in the file, 512 with its imports, pass; its new
test (buffers and textures made where destroyed ones lived read zero) goes red with both fills
turned off. rtx cannot build the Vulkan check (no `X11/Xlib.h`). `scripts/golden.sh` 123/123 on D3D12.

Not done: render targets and depth in heaps (each needs a clear at creation); a heap larger than
4 MB for larger resources (the size is the person's call); textures for Metal and GL are untouched.

Rig: `quiet-run8-texture-heaps.log`, `quiet-run9-texture-heaps-launch.log`,
`quiet-run10-texture-heaps-launch.log`, `benchChurnTex.ms`, `runChurn.sh` (`BENCH=ChurnTex`), sides
`UM`, `TH`, `EUM`, `ETH`.

### 2026-11-19, Windows: render target and depth views made once

A texture with one subresource and `RENDER_ATTACHMENT` (a 2D render target, each swapchain back
buffer, the canvas depth and MSAA textures) gets its RTV or DSV when it is made, as O3DE makes them
in `ImageView::InitInternal` (`RHI/DX12/Code/Source/RHI/ImageView.cpp` at `f3a23b1`), in a CPU heap
with a free list (`makeAttachment` in `src/webgpu/d3d12/descriptor.ms`). A pass no longer writes
them, which on the floor took 11 us to 2 (the 2026-11-11 entry). A texture with mips, layers or depth
slices keeps the per-pass views; Dawn writes every view per pass (`CommandBufferD3D12.cpp`
`AllocateTransientCPUDescriptors`), and its views reach every subresource.

Quiet d87 (`desk.sh run --quiet 15`, 2026-11-19T09:27Z), six rounds with the side order rotating,
msc `eb182f146fe` on both sides, medians and ranges, us a frame. TH is main 0fd37459's D3D12 code,
TV the same with this change (void tree `788c6566627d`):

| scene | `frameThreadCpu` TH / TV | `frameProcessCpu` TH / TV | `frameWork` TH / TV | firstPaint ms TH / TV |
|---|---|---|---|---|
| Ui | 483 [470-530] / 481 [460-500] | 599 / 599 | 476 / 475 | 34.9 [34.0-41.2] / 35.6 [35.2-41.3] |
| Text | 162 [160-160] / 154 [150-160] | 282 / 273 | 154 / 147 | 2.78 / 2.77 |
| Editor | 161 [160-160] / 158 [150-160] | 282 / 280 | 153 / 149 | 8.74 / 8.87 |
| Sprites | 177 [160-190] / 171 [170-170] | 296 / 288 | 170 / 165 | 2.93 / 2.79 |

The calling thread spends 3 to 8 us less a frame in the three small scenes, short of the floor's 9;
Ui does not move beyond its range. firstPaint stays inside each side's range. No dropped frame.

The allocator and list `Reset` stay on the calling thread, before recording: every project read
resets where the list is recorded (O3DE `ObjectPool::Allocate` through `CommandAllocatorFactory::ResetObject`,
Dawn `Queue::RecycleUnusedCommandLists` in `QueueD3D12.cpp`, bgfx `CommandQueueD3D12::alloc` in
`renderer_d3d12.cpp`, The Forge, Diligent). Moving them to the submit thread took 16 us on the floor
and is not done: no reference does it, and the shape that does take that work off the calling thread
(bgfx's and Filament's render thread, which records too) replaces the immediate backends.

Checked on d87, the final tree: `webgpuD3d12Check` 609/609 on WARP with the debug layer, with the
submit thread and inline (a new test keeps 70 render targets alive past the heap's first 64 views
and clears one made where a destroyed one lived); `scripts/golden.sh` 123/123.

Rig: `quiet-run11-attachment-views.log`, sides `TH`, `TV`.

### 2026-11-19, Mac: Metal against sokol Metal, and where the GPU time goes

On CPU Void's Metal is on par with sokol or better; on the GPU a frame takes 33 to 54% longer, and
almost all of that is void2d's shaders, not the backend. Measured on m1m (M1 Pro, 1280x720 window,
60 Hz), msc `eb182f146fe` on every side, NOT quiet (Spotlight indexing, loadavg 15 to 27 on 8
cores; run-remote's `nice 10` puts the bench where macOS sends low-priority threads when cores are
busy, so a side's CPU rows moved twofold between runs while its GPU rows stayed within 5%), three
rounds with the side order rotating, 120 frames a run, medians, us a frame. MA is sokol Metal (tree
`361d2dc75786` with the rig's patch: font and glyph-atlas `Map.get` for this msc, and the three
frame-cost rows of `bench2d.ms` timed at the same boundaries as main's `src/host/bridgeEmbed.m`
`tick`); MV is main (tree `d62c9958c201`). Rig probes on both sides add the frame semaphore wait,
the wall time of `[MTLCommandBuffer commit]`, encoder counts and `GPUEndTime - GPUStartTime` from
the frame command buffer's completion handler.

| scene | `frameThreadCpu` MA / MV | `frameProcessCpu` MA / MV | GPU MA / MV |
|---|---|---|---|
| Ui | 2466 / 2075 | 3614 / 2943 | 3507 / 5395 |
| Text | 672 / 632 | 1723 / 1493 | 386 / 512 |
| Editor | 596 / 600 | 1668 / 1456 | 831 / 1130 |
| Sprites | 784 / 610 | 1992 / 1437 | 524 / 755 |
| Scroll | 681 / 541 | 1765 / 1321 | 747 / 1030 |

CPU columns from `mac-quiet1.log`, GPU from `mac-clip1.log`. Both sides: one command buffer and one
render encoder a frame, 1280x720, one sample, no depth attachment, no upload command buffer, no
staging buffer, no blit, the semaphore wait under 1 us. The wall time some runs showed above sokol
in `present.ms` (Text +40 to +76%) was inside `commit` (Text 441 to 489 us against 118 to 133,
with the thread's CPU lower): commit hands the queue's work thread a wake (`kevent_id` under
`commitCommandBuffer:wake:` in a wall-clock `sample`), and it tracked load; in the least loaded run
(`mac-math3.log`) MV's `present.ms` was below MA's in four scenes.

Where the GPU time goes, by changing one thing at a time on MV (GPU us a frame, `mac-clip1.log`):

| scene | MA | MV | MR: relaxed math | MC: MR without the rounded-clip coverage |
|---|---|---|---|---|
| Ui | 3507 | 5395 | 5436 | 5094 |
| Text | 386 | 512 | 465 | 408 |
| Editor | 831 | 1130 | 1034 | 896 |
| Sprites | 524 | 755 | 765 | 546 |
| Scroll | 747 | 1030 | 980 | 847 |

- Math mode. Void compiles MSL with safe math (`metalFlags` in `src/shader/metallibCache.ms`,
  `-fno-fast-math`, and `mtlNewLibrary` in `src/webgpu/metal/metal.m`), chosen so the IR's NaN guard
  (`x == x` before a float-to-int conversion) holds on Metal as elsewhere. sokol loads MSL with
  `options:nil`, fast math (`_sg_mtl_compile_library`, sokol_gfx.h 2e75443d). Dawn da6952f3
  (`ShaderModuleMTL.mm`, the `math_mode` pragma and `fastMathEnabled = !GetStrictMath()`) defaults
  to relaxed unless the module asks for strict math; Apple's `MTLMathModeRelaxed` "allows
  aggressive, unsafe floating-point optimizations but preserves infs and nans". Relaxed
  (`-fmetal-math-mode=relaxed`) and fast (`-ffast-math`) measured the same (`mac-math3.log`), 4 to
  10% off Text, Editor and Scroll, nothing on Sprites. Changed 2026-12-13 by the person's decision
  ("theo Dawn đúng rồi bro": the safe-math contract followed no reference): relaxed by default,
  `strictMath` on a module for safe math, and float-to-int as Tint's clamp then convert. Measured
  first on m1m's GPU: fast and relaxed both break the x == x guard (892/893), so the guard holds
  only under `strictMath` (`webgpuMetalCheck.ms` "a module that asks for strictMath keeps the
  x == x guard of a NaN"); precise `pow` had cost UnderRealm's board 52.8 ms of GPU a frame
  against 6.7 ms relaxed (`.inbox/void/2026-12-13-metal-precise-math-makes-lit-pbr-7x-slower.md`).
- The rounded clip. void2d's sprite, ui and void2d fragment stages run `roundClipCoverage` (Mask
  `setMaskRadii`, added after the sokol tree) on every fragment, with two more varyings, whether
  or not any rounded mask is drawn. MC replaces its result with 1.0 (a measurement, never a change
  to ship) and brings Text, Editor and Sprites within 4 to 8% of sokol and Scroll within 13%.
- Ui keeps 45% after both; not traced. Its uber fragment stage has the same functions as sokol's
  printed one plus the rounded clip; the vertex stage changed with the clip carried per instance
  (`3a3794ae`).

Rejected: sokol's `[cmd_buffer enqueue]` right after the command buffer is made (`_sg_mtl_begin_pass`)
made commit slower, Text 555 us against 485 (`mac-enqueue1.log`); and it would order Void's
separate upload command buffer behind the frame's.

Not measured: a quiet window (m1m never fell below loadavg 12 in 30 minutes), iOS, another Apple
GPU generation, firstPaint beyond its row (MV within -20 to +5% of MA in every run).

Rig: `~/metascript/.scratch/gpu-ms-wholeframe` (`macBuild.sh`, `macRun.sh`, `macMathSides.sh`,
`macClipSide.sh`, `tabMac.py`; sides `MA`, `MV`; `MR`, `MF`, `MC` are made on the Mac by the scripts).

### 2026-11-20, web: WebGPU and WebGL2 against sokol's web builds

On the web Void draws a steady frame at sokol's cost or close to it, but shows its first frame 6 to
43 ms later on every scene and both backends, and that gap is web-only: on the Mac the same
`firstPaint` row is on par (Sprites 2.21 / 2.33 ms, Text 2.45 / 2.29, `mac-quiet1.log`). Measured on
m1m (M1 Pro), headless Chrome 149 on the GPU with vsync and the frame limit off, as `bench/web/run.mjs`
runs it, msc `042e4d5e23e`, emscripten 5.0.5, `--release`, the five bench2d scenes of the Mac entry
(`tests/bench/bench<scene>.ms`, 1280x720, one sample). WA is sokol (`git archive 0cc6351b` plus the
font and glyph-atlas `Map.get` patch of the Mac entry's MA, nothing else); WV is main `45776cee`.
Both pages load the same preload (`assets/test.png`, `assets/font.ttf`) and the same driver, a copy of
`bench/web/driver.js` that wraps `requestAnimationFrame`, so no side carries a probe. NOT quiet:
loadavg 12 to 328 (Spotlight indexing the per-run Chrome profiles until they moved under a
`.noindex` directory); the GPU-paced rows stayed within 5 to 10% across rounds at every load.

| scene | backend | CPU/frame us WA / WV | GPU-paced frame ms WA / WV | firstDraw ms WA / WV | firstPaint ms WA / WV |
|---|---|---|---|---|---|
| Ui | WebGPU | 85 / 110 | 2.81 / 3.10 (+11%) | 142 / 185 | 49.5 / 65.7 |
| Ui | WebGL2 | 65 / 95 | 2.92 / 3.09 (+6%) | 160 / 183 | 46.0 / 66.0 |
| Text | WebGPU | 35 / 40 | 0.90 / 0.88 (-3%) | 96 / 134 | 10.5 / 20.1 |
| Text | WebGL2 | 10 / 15 | 0.83 / 0.88 (+6%) | 113 / 132 | 10.2 / 18.6 |
| Editor | WebGPU | 30 / 35 | 1.55 / 1.60 (+4%) | 112 / 119 | 20.8 / 27.1 |
| Editor | WebGL2 | 10 / 20 | 1.46 / 1.55 (+7%) | 124 / 141 | 20.1 / 27.9 |
| Sprites | WebGPU | 50 / 50 | 1.00 / 1.29 (+29%) | 106 / 112 | 9.2 / 15.7 |
| Sprites | WebGL2 | 30 / 40 | 1.18 / 1.31 (+11%) | 121 / 141 | 8.7 / 17.3 |
| Scroll | WebGPU | 35 / 45 | 1.50 / 1.50 (0%) | 112 / 126 | 21.7 / 27.4 |
| Scroll | WebGL2 | 15 / 20 | 1.43 / 1.51 (+6%) | 128 / 148 | 20.9 / 28.9 |

Medians: CPU and GPU of five rounds with the side order rotating (`web-ab1.log`), firstDraw of three
(`web-first2.log`), firstPaint of ten. The quantities:
- CPU/frame: time inside the frame's animation-frame callbacks, median of bench2d's 120 measured
  frames. Main-thread JS and wasm only.
- GPU-paced frame: the same frames with the next frame held until the GPU finished this one (WebGPU
  awaits `queue.onSubmittedWorkDone()` of the last queue that submitted, WebGL2 reads one pixel back;
  Chrome's `gl.finish()` returned in 5 us and does not wait). Unpaced, headless Chrome runs frames
  every 0.1 ms without waiting for the GPU, so the frame interval measures nothing there.
- firstDraw: from navigation start to the end of the first frame whose callbacks drew (a WebGPU
  `queue.submit` or a WebGL2 draw call). The first callback on WebGPU draws nothing, so "first frame"
  alone reads 1 ms there.
- firstPaint: bench2d's own row, the first `Scene2D.present`, timed at the same lines in both trees.
- Pixels: each scene's last-frame screenshot is byte-identical between WA and WV on both backends.
- Size: WV's wasm is 1.19 MB against 0.57 to 0.60 MB (Ui), the same on both backends.

Where the first frame goes, from a sampling profile (`console.profile` from driver load to the end
of the first drawn frame, `--profiling-funcs` builds, six pages a cell, `profFirstDraw.py`):
- void2d's text path on wasm. Text and Ui spend 6 to 17 ms more in `shapeLines` (absent from the
  sokol tree), `codepointFaceFor` (Ui 0.8 to 3.9 ms), `assignGrapheme`, `fontFace` and
  `shapeIfChanged`, and Void's own `rasterize` costs 15 to 16 ms of self time over the warm-up
  sweep against stb_truetype's 10.8. Routed to void2d with the numbers.
- Backend and door on WebGL2. Each create and copy read `glGetError` at once: fifteen synchronous
  GPU-process round trips in the first frame, 5.3 ms of WebGL calls (`GL_CALLS=1`). sokol never
  reads it on emscripten (`_SG_GL_CHECK_ERROR`, sokol_gfx.h 2e75443d: "a too big performance hit").
  Now a create or copy only records its name and `submit` reads the error once
  (`readDeferredGlError`; `mapAsync` reads at once, it returns the bytes): two reads in the first frame,
  0.9 to 1.7 ms; firstDraw 2 to 4 ms earlier over five rounds (Ui 185.6 to 183.1, Text 136.3 to
  132.0, Sprites 143.2 to 141.4). firstPaint did not move: the remaining read waits for the
  GPU-process work the earlier reads waited for. A GL error still stops the program, now naming the
  creates and copies since the last read (checked by raising INVALID_ENUM after the first
  `bufferData` in the page: WV stopped at `createBuffer of 'makeBuffer vertex'`, the change at the
  next submit, naming the 14 creates and copies since the last read with that create first). Screenshots byte-identical to WV's. Native GL
  was not built; the code has no per-platform branch.
- Also in WV's first frame on WebGL2: 12 MB of CPU shadow zeroed for the door's uniform ring
  (`__memset` 1.8 to 3.4 ms, the open uniform-ring decision), `bufferData` 3.2 ms (Ui), and
  `resolvePipelines` 1.2 to 1.5 ms of self time against 0.2. On WebGPU, `doorUpdateBufferRangeOf`'s
  `writeBuffer` takes 3.1 ms of Ui's first frame. Void's PNG decoder (`parsePngFile`) adds about 2
  ms to init where sokol's tree used stb_image. None traced further yet.
- The link-status wait (`glGetProgramiv`) took 8 or 78 ms per page on either side at random; it is
  the driver's link, not a side.

The GPU rows against the Mac entry: Sprites keeps its gap on the web (+29% WebGPU, +11% WebGL2),
as the rounded-clip coverage explains on Metal. Ui is +6 to +11% here against +54% on native Metal,
on the same GPU with the same scene and void2d shader logic. Only the shader printer and its
compile options differ: Tint prints the MSL from Void's WGSL for WebGPU, ANGLE from Void's GLSL for
WebGL2, while native Metal runs Void's own MSL printer with safe math. Relaxed math did not move Ui
on Metal (MR 5436 us), so Ui's residual on Metal points at Void's MSL output or the native Metal
backend, not at void2d's shader. Not traced yet.

Not measured: another browser, a discrete GPU, the `--target=js` builds, WebGPU timestamp queries
(the paced wait includes Chrome's IPC on both sides), a quiet window.

Rig: `~/metascript/.scratch/gpu-ms-wholeframe` (`webSides.sh`, `webBuild.sh`, `webDriver.js`,
`webRun.mjs` with `PACE`, `PROF`, `GL_CALLS`, `GL_INJECT`; `tabWeb.py`, `profFirstDraw.py`;
sides `WA`, `WV`, `WG` = WV with the deferred GL error read).

### 2026-11-20, Metal, WebGL2, Vulkan: what the Ui residual is, two web first-frame costs, Vulkan's per-frame calls

**Metal, Ui's +45%: Void's printed MSL, not the backend.** Measured on m1m (Apple M1 Pro, the Mac entry's
1280x720 bench, NOT quiet, loadavg 14 to 30), the main side `MV` rebuilt with msc `042e4d5e23e`, and the ui
program's two stages replaced at load by MSL text from a file (`RIG_MSL_FS`, `RIG_MSL_VS`, `macMslRun.sh`),
each variant a single change, sides rotating, medians of the GPU time a frame (`GPUEndTime - GPUStartTime`),
us. `nil` is sokol's `newLibraryWithSource` with `options:nil` (fast math), `safe` is main's options.

| variant | run 1 (`mac-msl2.log`, 3 rounds) | run 2 (`mac-msl3.log`, 5 rounds) |
|---|---|---|
| MA, sokol Metal | 4174 | 3527 |
| MV, main as built | 5448 | 5260 |
| Void's MSL at load, safe | 5431 | 5273 |
| Void's MSL, `nil` | 4943 | |
| sokol-shdc's MSL for both stages under Void's layout, `nil` | 4098 | |
| sokol-shdc's fragment, Void's vertex, `nil` | 4202 | |
| Void's MSL with every helper `always_inline`, safe | | 4648 |
| the same, relaxed | | 4588 |
| the same, `nil` | 4190 | 4311 |
| Void's MSL, `fast::` min/max/clamp only, safe | | 5280 |
| Void's MSL without the rounded clip, `nil` | 4778 | |
| Void's MSL without the NaN guards on float-to-int, `nil` | 4900 | |

So with sokol-shdc's text the Metal backend draws Ui at sokol's cost (4098 against 4174), and the one change
that moves Void's own text is `static inline __attribute__((always_inline))` on every helper function: 12%
under safe math, and with fast math the whole gap (4190 against 4174). That is how SPIRV-Cross, the printer
inside sokol-shdc, writes every MSL helper (`force_inline`, `spirv_msl.cpp:37`, bgfx's copy at `0d1856c`); Tint
(Dawn `da6952f30`) does not, and Dawn compiles its text with relaxed math (`math_mode` pragma,
`ShaderModuleMTL.mm`); why Ui is only 6 to 11% behind on the web with that text is not traced. Under safe math 7% of Ui stays with the math mode (4648 safe, 4311 `nil`); relaxed takes only 1%
of it. The printer change (`FORCE_INLINE` in `src/shader/printMsl.ms`, the three MSL text pins updated, 501 tests
pass on rtx) waits on branch `park/msl-always-inline`: msc `f4731dcbe68` segfaults on every `glslStage`
expansion, so no module can be regenerated (`.inbox/compiler/2026-11-20-every-glslstage-macro-call-segfaults-the-checker.md`).
Not measured: the always_inline modules as shipped (they cannot be generated yet), the other four scenes, iOS.

**WebGL2, the first frame.** Two costs sokol never pays, both in the GL backend:
- A new buffer was created with a `calloc`ed block of zeros (`oglBufferData`, added for WebGPU's zeroed new
  buffer). WebGL already zero-fills `bufferData(target, size, usage)`, and sokol passes no data
  (`glBufferData(gl_target, buf->cmn.size, 0, gl_usage)`, sokol_gfx.h 2e75443d:11169), so on emscripten the
  data is now NULL. Checked in the page: 24 new buffers made by size over Ui, Text and Sprites read back all
  zero (`GL_ZERO=1`, `getBufferSubData` right after each `bufferData`). Native GL keeps the zeros.
- The door's 4 MB uniform ring was a 4 MB CPU shadow on GL, zeroed when made. The shadow now grows to the bytes
  written or bound (`growUniformShadowTo`), doubling, at most the buffer's size; bytes never written read zero
  as before.

Main `WM` against `WH` (both changes), m1m, headless Chrome on the GPU, `--release`, msc `f4731dcbe68`, five
rounds, medians, ms: first frame's callbacks 116.0 to 111.8 (Ui), 61.3 to 59.7 (Text), 67.2 to 65.8
(Sprites); `firstPaint` 66.9 to 64.2 (Ui), Text and Sprites within 0.3. Screenshots byte-identical on the three
scenes; `scripts/golden-web.sh` on m1m (ANGLE on Metal, run with `CHROME` set to the Mac's Chrome) gives WM and
WH the same 17 pass, 99 pending, 7 fail of 123, with the failing scenes' captures byte-identical, so the 7 are
ANGLE-Metal against the Windows goldens, not this change. Not run: native GL (below).

**Vulkan on Windows: the frame is the driver's calls.** d87 (Radeon RX Vega), not quiet, `-d:voidVulkan`, the
five scenes. A probe side swaps 29 entries of the device dispatch table for wrappers that time each call
(`QueryThreadCycleTime`, `VP` in the rig). Text, per frame: `vkQueuePresentKHR` about 50 us of CPU, two
`vkQueueSubmit` about 40, `vkCmdBeginRenderPass` about 40, `vkAllocateCommandBuffers` plus
`vkFreeCommandBuffers` plus `vkResetCommandPool` about 40, six to seven barriers 17, `vkAcquireNextImageKHR` 33
of CPU (16 ms of wall, vsync); together about the whole 243 us the thread spends. Void's own code is the rest.

- Kept: the queue-stream command buffer (uploads through `writeBuffer`) was allocated from the shared pool for
  each frame and freed when its submit finished. Each frame slot now allocates one beside its frame commands
  and begins it at the first upload of the frame; the slot's `vkResetCommandPool` resets it, as sokol keeps a
  `stream_command_buffer` per frame slot (`_sg_vk_acquire_frame_command_buffers`, sokol_gfx.h 2e75443d:22026).
  Calling-thread CPU 5 to 9% lower (13 to 31 us a frame), `present.ms` 4 to 14% lower, firstPaint unchanged
  (`win-vt1.log`, four reps). `webgpuVulkanCheck` on d87: 41 files, 516 tests pass.
- Rejected, no change outside the noise (`win-vfs1.log`, four reps, -5 to +7% with mixed signs): keeping
  framebuffers by attachments instead of making one per pass (Filament's `VulkanFboCache` shape; Dawn makes one
  per pass too), and signalling the present semaphore from the frame's submit instead of a second, empty
  submit (sokol's shape; Dawn submits again at present, as Void does).
- Not taken: sokol's dynamic rendering (`vkCmdBeginRendering`) needs Vulkan 1.3, and Void asks for 1.1.

There is no sokol Vulkan side: the sokol tree `0cc6351b` never built `SOKOL_VULKAN` (no SPIR-V in its generated
shaders, D3D11 and GL only in its Windows bridge), so Vulkan is compared with Void's D3D12 and sokol's D3D11 on
the same machine: A sokol D3D11 (rig tree of `0cc6351b`), VD main D3D12, VT main Vulkan with the per-slot
stream buffer, four reps rotating, medians (`win-final1.log`); A prints no CPU rows.

| scene | calling-thread CPU us VD / VT | process CPU us VD / VT | `present.ms` us A / VD / VT | firstPaint ms A / VD / VT |
|---|---|---|---|---|
| Ui | 395 / 425 | 500 / 637 | 26 / 84 / 99 | 34.0 / 36.1 / 35.0 |
| Text | 141 / 171 | 259 / 358 | 45 / 115 / 102 | 5.6 / 2.6 / 3.8 |
| Editor | 135 / 170 | 253 / 365 | 42 / 112 / 100 | 11.5 / 8.5 / 8.6 |
| Sprites | 151 / 180 | 261 / 370 | 37 / 103 / 97 | 4.3 / 2.8 / 4.3 |
| Scroll | 147 / 186 | 255 / 377 | 66 / 125 / 118 | 12.0 / 8.5 / 8.6 |

Vulkan spends 8 to 26% more calling-thread CPU than D3D12 (26 to 57% before the stream buffer, `win-vk1.log`) and
27 to 48% more process CPU; its `present.ms` is D3D12's within -11 to +18%, and its firstPaint is sokol's or
lower except Ui (+3%). Against sokol D3D11 on the calling thread this puts Vulkan at about 0.76 to 1.03 of it,
taking D3D12's 16 to 39% below sokol from the 2026-11-12 entry: a judgment across runs, not one measurement.
The floor bounds the remainder. `floorVk.c` (rig `floor/`, built as `floor12.c` with
`-I deps/vulkan-headers/include -luser32`) makes Void's Vulkan calls for one pass and one instanced draw and
nothing else: slot fence wait, `vkResetFences`, `vkResetCommandPool`, begin, acquire, barrier, a framebuffer
and `vkCmdBeginRenderPass`, dynamic state, draw, end, barrier, submit, the empty signal submit, present, fence
poll (FIFO, 2 images, 2 slots, colour and depth cleared). On d87 one desk job ran each floor beside its Void
side, six reps, order rotating (`vk-matched1.log`), medians, us a frame:

| | calling-thread CPU | process CPU |
|---|---|---|
| `floorVk` | 196 | 461 |
| VT Text / Ui | 243 / 590 | 501 / 881 |
| `floor12` | 263 | 263 |
| VD Text / Ui | 175 / 618 | 322 / 774 |

So on Text Void's Vulkan frame is 48 us of calling-thread CPU and 40 us of process CPU above a program that
draws once; that is the scene's own draws and uploads, not attributed further. The process-CPU gap to D3D12 is
the driver's: AMD's Vulkan driver spends about 265 us a frame on its own threads with one draw (461 against 196),
where D3D12 spends none (263 against 263). `floor12` is Void's D3D12 sequence of 2026-11-11, since changed by the
texture heaps and attachment views, which is why VD sits below it. On the floor, framebuffers kept per image,
one submit and no depth attachment each move nothing beyond the run spread (190 to 212 us, `vk-floor1.log`),
and `vkCmdBeginRenderPass` alone is about 43 us with or without a kept framebuffer. Not built: a sokol Vulkan
side. It would differ from this floor only by its call shape, whose one difference that Void could take
(dynamic rendering in place of the render pass and framebuffer) needs Vulkan 1.3; not measured on the floor.

**GL native: still no verdict.** d87's AMD driver has no `WGL_ARB_create_context_robustness`, so every GL core
program stops at context creation, and `src/test/webgpuGlCheck.ms` opens its context through `src/test/glWindow.c`,
which is Windows only; rtx's Xvfb serves GLES3 to `-d:voidGles3` programs (EMBED.md) but not that check. The GL
backend's code runs on WebGL2 above; the native-only path changed by nothing here but the shadow's growth.

Rig: `~/metascript/.scratch/gpu-ms-wholeframe` (`macMslRun.sh` and `msl/`; `webSides.sh` sides `WM`, `WH`,
`webRun.mjs` `GL_ZERO`; `winRows.sh`, sides `VD`, `VK`, `VG`, `VP`, `VT`, `VF`, `VS` with their `MSCFLAGS`).

### 2026-11-21, Windows: firstPaint beside sokol in a quiet window

A sokol D3D11 (rig tree of `0cc6351b`) and VD Void D3D12 (rig copy of main `9a249319`; main has since changed
only GL, Vulkan, one line of `src/void2d/textLayout.ms` and tests), both built by msc `26f8f1c3374` `--release`,
run on d87 in one quiet window (`desk.sh run --quiet 15`, 2026-11-21T00:59Z to 01:03Z), six reps, side order
rotating, medians with the range (`win-firstpaint2.log`), ms:

| scene | firstPaint A | firstPaint VD | VD / A |
|---|---|---|---|
| Ui | 55.6 (46.2 to 67.3) | 53.3 (43.9 to 63.4) | 0.96 |
| Text | 7.5 (6.7 to 8.5) | 3.5 (2.9 to 8.3) | 0.47 |
| Editor | 16.8 (14.6 to 18.4) | 13.3 (12.3 to 21.0) | 0.79 |
| Sprites | 6.1 (4.7 to 7.0) | 4.9 (4.1 to 5.4) | 0.80 |
| Scroll | 17.9 (14.8 to 20.5) | 13.4 (9.1 to 14.7) | 0.75 |

D3D12 reaches the first frame sooner than sokol D3D11 on every scene; on Ui the ranges overlap, so Ui is on par,
not ahead. Both sides' Ui is about 20 ms above the non-quiet runs of 2026-11-20 (`win-final1.log`, A 34.0, VD
36.1), not explained. `present.ms` stays a same-backend row: D3D11 returns from `Present` before its driver
thread has done the work (2026-11-11 entry on `present.ms`), so A's 0.05 to 0.10 against VD's 0.17 to 0.21 says nothing about
cost; the calling-thread CPU rows of the 2026-11-12 entry do.

### 2026-11-21, web: what the backend and door add to the first frame

Most of the web first-frame gap is V8 compiling wasm lazily, on each function's first call, so it scales
with code size; the backend and door add no avoidable work. m1m, headless Chrome, msc `26f8f1c3374`, emcc
5.0.5, `--profiling-funcs`, WA = sokol tree `0cc6351b`, WM = main `4c9b599d`, three pages a cell, not quiet
(rig `web2/`, `web2-run2.log`, `web2-run3.log`). firstPaint gap WM - WA, medians, ms:

| scene | backend | Chrome default (lazy) | `--js-flags=--no-wasm-lazy-compilation` |
|---|---|---|---|
| Text | WebGPU | +7.4 | +0.9 |
| Text | WebGL2 | +9.3 | +3.1 |
| Ui | WebGPU | +15.3 | +9.9 |
| Ui | WebGL2 | +26.0 | +14.8 |

Eager compilation is a control, not a fix: it moves the compile into instantiation and firstDraw does not
improve consistently. With it, init is on par (WebGPU 3.05 / 3.21 ms, WebGL2 35.3 / 34.5) and Ui's remainder
is void2d's text path (`.inbox/void/2026-11-20-web-first-paint-text-path.md`).

- `resolvePipelines`: 0.96 to 1.49 ms self lazy, 0.00 to 0.25 eager (WA 0.16 to 0.42, then about 0). Binaryen
  inlines single-caller functions, so the cache miss path (`buildPipeline`, `doorMakePipeline`, `@noinline` in
  the C) is compiled inside it: 55.6 KB against WA's 22 KB. Compile cost, no repeated work.
- WebGPU `writeBuffer` in Ui's first frame: 2.94 ms against 2.63, the same call as sokol's
  (`_sg_wgpu_update_buffer` -> `_sg_wgpu_copy_buffer_data`, sokol_gfx.h 2e75443d:19929); the 12% matches the UI
  instance stride, 124 B against 108 B (void2d's).
- Size, Ui WebGPU: 1,233 KB against 628 KB, code section 1,010 against 462. By function name: the device and
  door about +200 KB (door 48, device 38, types 30, validate 15, wgpu backend 13, void2d batcher 32, which was C
  in sokol's tree, pipelines, programs and views 21) plus the inlined pipeline creation; void2d's text stack about
  +300 KB; the web host's `translateKey` 12.6 KB (compiled only at the first key event); runtime +8 KB. The
  shared `validate.ms` also runs over the browser's WebGPU, which validates again; it is the design's one place
  for checks every backend shares, kept.
- `parsePngFile` (Sprites): 0.8 to 1.9 ms against stb_image's 0.2 to 0.3, also eager: execution of its checked
  indexing on unoptimized wasm (`.inbox/void/2026-11-21-png-decoder-first-frame-on-wasm.md`).

### 2026-11-21, Windows: native GL against sokol GL

Native GL is on par with sokol GL on d87 (AMD Vega) after one change: a new desktop GL buffer is zeroed by
the GPU instead of uploaded from a calloc'd copy. Void still refuses a GL context without robust buffer
access (Dawn `opengl/BackendGL.cpp:94`, da6952f30); d87's driver has none, so the Void sides are rig copies
with that requirement removed for measurement only, which changes behaviour only on out-of-bounds access.
Both sides make the same context, 4.3 core forward-compatible (sokol_app.h 2e75443d:3570, :9377-9386). AG =
sokol tree `0cc6351b` with `-d:voidGlCore --passC=-DSOKOL_GLCORE`, VGR = main `4c9b599d`, VGRF = VGR with the
change; msc `26f8f1c3374`; four reps rotating, not quiet; medians.

| scene | firstPaint ms AG / VGR / VGRF | thread CPU us AG / VGR (`gl2-rows2.log`) | process CPU us AG / VGR |
|---|---|---|---|
| Ui | 31.7 / 40.1 / 32.9 | 341 / 329 | 1381 / 1333 |
| Text | 2.81 / 3.94 / 3.12 | 96 / 103 | 1151 / 1137 |
| Editor | 8.98 / 9.47 / 7.96 | 91 / 92 | 1140 / 1110 |
| Sprites | 2.64 / 3.69 / 2.73 | 96 / 107 | 1097 / 1121 |
| Scroll | 8.70 / 9.34 / 7.92 | 105 / 106 | 1103 / 1101 |

firstPaint from `gl2-rows3.log`, CPU from the quieter `gl2-rows2.log` (in rows3 process CPU swung 1.1 to 2.4
ms on every side). The calling thread is on par (0.97 to 1.11); AMD's GL driver spends about 1.1 ms a frame on
its own threads on both sides. `present.ms` is timed at different points in the two trees and is not compared.

- The firstPaint gap was buffers made inside the first frame (two a scene, 1 MB, or 8 MB for Ui): zeroing them
  through a calloc'd upload took 0.85 ms (Text, Sprites) and 9.3 ms (Ui), the gap. Shader compile and link were
  measured equal (four programs a side, about 77 ms each, at init). sokol passes no data
  (`_sg_gl_create_buffer`, 2e75443d) and zeroes nothing; Dawn passes none (`opengl/BufferGL.cpp:84`) and zeroes
  lazily at first use (`InitializeToZero` :184), skipped when the first write covers the buffer (:144). Void keeps
  WebGPU's zeroed new buffer: `glBufferData(NULL)` then `glClearBufferData(GL_R8)` on desktop GL, which Void
  requires at 4.3 where that call exists. GLES (Android, Linux GLES3) keeps the calloc upload; WebGL2 zeroes by
  itself. Checked: `webgpuGlCheck` with `-d:voidGlCore` on d87 (robustness removed as above), 41 files, 529
  tests, including a new one that a fresh 1 MiB buffer reads zero where four marked buffers lived.
- After it, firstPaint is on par or lower except Text, 0.3 ms (11%) above. Traced with every GL call timed on both
  sides (rig copies AGP and VGRP, six reps, `gl2-prof2.log`, medians): the first frame's GL calls take the same time
  (1334 / 1336 us from the first call to the last, 489 / 463 us inside GL, 95 / 97 calls), and Void's excess is the
  146 us before the first GL call, void2d recording the scene and laying out its text (63 glyphs rasterized on
  both). Sprites, without text, is 110 us faster there. The text path is void2d's
  (`.inbox/void/2026-11-20-web-first-paint-text-path.md`). Not measured: pixels (no
  GL capture in the rig), a quiet window, Linux desktop GL.

### 2026-11-22, D3D12 and Metal: a growing uniform ring, relaxed Metal math, always_inline MSL helpers

Three changes, measured beside main `136b98fa` and the sokol tree `0cc6351b`, msc `746ddd7bf0c` on every side.

**The uniform ring starts at 64 KiB and doubles when a frame fills it** (`growUniformRing` in `src/gpu/doorGpu/uniforms.ms`).
On D3D12 a transient uniform buffer gets one upload-heap copy per frame slot when it is made
(`createBuffer` in `src/webgpu/d3d12/resources.ms`), inside `doorSetup`, so the ring costs nothing inside
firstPaint and a firstPaint A/B cannot see it (`win-ring1.log`: every row of VM = main and VR = the change inside
the other's range). Timed around the ring's creation (rig `6eeec3c`, `win-ring2.log`, d87 quiet window
2026-11-22T03:42Z, six reps rotating), ms, VM / VR medians: Ui 1.57 / 0.72, Text 1.43 / 0.72, Editor 1.35 / 0.76,
Sprites 1.35 / 0.77, Scroll 1.71 / 0.74; the ranges do not overlap (1.30-2.32 against 0.66-1.19). The upload heap
the ring holds goes from 12 MiB to 192 KiB. No scene filled 64 KiB in a frame (no growth in 60 runs). A ring
retired by a growth is destroyed after the frame's submit and lives until the GPU is done through each
backend's deferred release (`metal.m` serial garbage, d3d12 and vulkan `retire`, GL's own object lifetime,
the browser's WebGPU); the growth itself runs in `doorUniformCheck` on Metal and on D3D12 WARP only.

**Metal compiles MSL with relaxed math**, Dawn's default (`-fmetal-math-mode=relaxed` in
`src/shader/metallibCache.ms`, `MTLMathModeRelaxed` at load), and **every MSL helper is
`always_inline`**, as SPIRV-Cross prints it. GPU time a frame on m1m (rig `25cbbb1`, `mac-park1.log`), us, MA
sokol / MM main / MQ the three changes: Ui 3799 / 5626 / 4534, Text 414 / 583 / 491, Editor 874 / 1203 / 1063,
Sprites 543 / 805 / 815, Scroll 827 / 1131 / 1025. Ui comes down 19% and the small scenes 6 to 16%, except
Sprites. That run had loadavg 150 to 180 (system daemons after the host restarted); its MA / MM ratios match
the 2026-11-19 entry's within a few percent. Golden metal 17 pass, 0 fail (106 pending), so relaxed math keeps
every captured scene inside the cross-backend bound. Relaxed math was taken back out on 2026-11-23 (next entry):
it folds `x == x`, so a NaN compare no longer gives the other backends' result.

**Where Ui's remaining GPU time is.** Variants of park's own ui fragment stage loaded into MQ at runtime
(`macMslRun.sh`, `msl/q*.fs.metal`, each differing from the shipped text by one change; m1m quiet, loadavg 10
to 15, 5 and 8 rounds, `mac-park-msl2.log`, `mac-park-msl3.log`), us: the shipped text compiled at load 5089,
with fast math 4818, without the rounded clip 4313, without the float-to-int NaN guards 5035, without clip and
guards 4459, without the two clip varyings as well 4462; sokol's own fragment text in MQ 4470 relaxed, 4233
fast; MA 3299. The rounded clip costs 12 to 15% (ranges disjoint), math mode about 5% (ranges overlap), the
guards nothing measurable. Sokol's fragment text in Void's pipeline is as slow as Void's, so what remains is
outside the fragment text: Void's vertex stage or the backend. On 2026-11-20 sokol's fragment text was on par
with Void's vertex stage compiled from source with fast math; here the vertex stage is the shipped metallib.
A run-to-run move of MA's own median (3299 to 4358 across runs) means only comparisons inside one run count.
Superseded by the 2026-11-23 entry: every Metal GPU row above was paced 60 Hz on the sokol side against 120 Hz
on Void's, and that alone moves the per-frame GPU time.

Rig: `~/metascript/.scratch/gpu-ms-wholeframe` (`winRows.sh`, `tabRows.py`, sides `VM`, `VR`; `macBuild.sh`,
`macRun.sh`, `macMslRun.sh` with `VDIR`, sides `MA`, `MM`, `MQ`, `msl/`).

### 2026-11-23, Metal: the Ui residual was pacing; at matched pacing the backend is on par with sokol

Park tree `d09906caeb11b0124839023144eeee95a5f9b560` (park/msl-always-inline 25dd97f0), main `136b98fa` as MM,
sokol `0cc6351b` as MA (sokol_gfx.h pin `2e75443d`), m1m with a 120 Hz panel. One msc on every side of a run:
`746ddd7bf0c` for `mac-dump2.log` and `mac-60hz1.log`, `589c3698053` for `mac-stride1.log` and `mac-stage2/3/4.log`.

**The two sides were not paced alike.** sokol_app's MA presents every 16.68 ms (60 Hz); Void's display link asks for
the screen's maximum (`startDisplayLink` in `src/platform/macos/window.m`, `maximumFramesPerSecond`), 8.34 ms on
this panel (rig `macStageRun.sh`, per-pass CPU intervals in `mac-stage3.log`). The GPU runs the same pass in two
clock states: stage-boundary timestamps (start of vertex to end of fragment, `MTLCounterSamplingPointAtStageBoundary`,
`rigDump.h` `rigStagePass`) cluster at about 2.4 ms and 4.6 ms. In the slow state MA takes 4566 to 4579 us and
sokol's own ui text loaded into park's pipeline 4580 to 4590 us, the same work; at its own pacing MA spends about
half its passes in the fast state, Void about 14% at 120 Hz (`mac-stage2.log`, 6 rounds). Every earlier Metal GPU
comparison here mixed 60 against 120 Hz.

**At matched 60 Hz** (rig `RIG_FPS=60` holds Void's display link, `mac-60hz1.log`, 8 rounds, quiet window), GPU us a
frame, Ui scene: MA 3485; main 4726; park as shipped 3748 (+8%); park's backend with sokol's text for both ui
stages 3328 (-5%); park's text compiled at load with Metal's default (fast) math 3725, with relaxed math 3922
(ranges 3587-4487 and 3773-4094 overlap). Park is 21% below main at matched pacing, as the 120 Hz rows said.
What park still spends over sokol is its ui text: the rounded clip (12 to 15%, 2026-11-22 entry) and its math mode.

**Metal compiles with safe math, not relaxed.** Relaxed math, Dawn's default (`#pragma METAL fp math_mode(relaxed)`
unless `strictMath`, `ShaderModuleMTL.mm` in `~/projects/dawn` at `da6952f30`, lines 446-450), folds `x == x`
to true: the kernel `uint(x == x ? clamp(x, 0.0, 9.0) : 7.0)` over NaN, 3, 20, -NaN returns 0 3 9 0 under
`MTLMathModeRelaxed`, `MTLMathModeFast` and nil options, and 7 3 9 7 under `MTLMathModeSafe` or
`fastMathEnabled = NO` (probe on an M3 Max, macOS 26.6.2; `webgpuMetalCheck` fails the same way on m1m's M1
Pro, macOS 26.5.1, msc `f66a1b9997f`). WGSL lets an implementation assume no NaN, which is why Dawn may; Void
keeps the stronger contract `metalFlags` in `src/shader/metallibCache.ms` states, a NaN compare giving the
result the other backends give, so Metal stays on `-fno-fast-math` and `fastMathEnabled = NO`, and the pin
"keeps the x == x guard of a NaN: fast math is off" holds it. What that costs, same ui text compiled at load at
60 Hz (`mac-60hz-math1.log`, 8 rounds, msc `f66a1b9997f`), GPU us: safe 3991, relaxed 3862, fast 3757, MA 3351;
safe is about 3% over relaxed (ranges 3876-4156 and 3789-3960 overlap) and 6% over sokol's fast math. Recovering
it without losing the contract means NaN tests that survive relaxed math in place of `x == x`: the same probe
with `(as_type<uint>(x) & 0x7fffffffu) <= 0x7f800000u` returns 7 3 9 7 under all six settings (M3 Max only);
not done.

Out of date since the relaxed math and the shorter fragment paths of December: main is 31 to 60% below sokol on
the GPU (docs/VOID2D.md "Beside the sokol tree, 2026-12-28").

**The verdict, park as it lands** (safe math, rebased on main `c8f34a4b`, rig side `MF`; `mac-60hz-final1.log`,
60 Hz, 8 rounds, quiet window, msc `f66a1b9997f` on every side), GPU us a frame, Ui: MA sokol 3470; main 4689
(+35%); park with relaxed math on the older base 3777 (+9%); park as it lands 4099 (+18%, range 3891-4858);
park's backend with sokol's ui text 3433 (-1%). The backend does sokol's work in sokol's time; park lands 13%
below main; the 18% over sokol is Void's ui text, the rounded clip and safe math, both kept. Between the two
park rows only the math mode and main's 35 newer commits differ, and those touch no source on the ui path
(regenerated blobs and `src/webgpu/gl/glCalls.jms`).

**Ruled out on the way**, each by a run where only that state differed: the ui draw is the same on both sides by a
state dump (`RIG_DUMP`, `mac-dump1.log`, `mac-dump2.log`, `mac-uniforms1.log`: instance bytes equal by
per-attribute checksum, uniforms, blend, pass target, texture, sampler, one draw of 6 x 48890); the 124-byte ui
instance against sokol's 108 (sokol padded to 124 runs as fast as unpadded, `mac-stride1.log`); the declared but
unread `iClipRect` attribute (same run); vertex buffers marked `MTLMutabilityImmutable` as
`_sg_mtl_create_pipeline` does at sokol_gfx.h:16829 (no change, `mac-immutable1.log`); the vertex stage text
(`mac-park-msl4.log`).

Measuring Metal GPU time against sokol needs matched pacing on a ProMotion panel: `RIG_FPS=60` for Void, or
sokol held at 120. A per-frame GPU time taken at different refresh rates compares clock states, not work.

### 2026-11-24, any platform: the arc closes; WebGPU judged against the goldens; what stays open

**WebGPU in the browser now has a golden verdict.** `sh scripts/golden-web.sh --wgpu` on main `23c4ca74`
(msc `f66a1b9997f`, headless Chrome on this Mac's Apple M3 Max, since no remote Mac had the cores):
`golden webgpu: 17 pass, 99 pending, 7 fail of 123`. The 7 are WebGL2's seven, and each sits inside
its `@metal` budget in both pixels and delta, so they are the Apple GPU floor, not the backend
(pixels at max delta, WebGPU against the `@metal` budget): `filter/blur` 4481 at 2 / 7861 at 2,
`demo/frame001` 29358 at 3 / 36914 at 3, `frame030` 29821 / 37182, `frame090` 30484 / 37979,
`frame200` 29753 / 37281, `text/sdfZoom4` 736 at 3 / 1244 at 4, `text/outlineSdfZoom4` 851 at 4 / 2365
at 4. No `@webgpu` rows were added: the `@webgl2` rows for the same scenes are on `wt/void2d-gpui`
(`0f3bd13a`, measured on m1m), so the WebGPU rows go beside them from an m1m run
(`.inbox/void/2026-11-24-webgpu-goldens-share-the-webgl2-floor.md`). `docs/GPU.md` "Coverage against
sokol's pin", `docs/TESTING.md` "Guardrail 9" and the README now name D3D12 and the current verdicts.

**Not run on the installed msc:** `webgpuD3d12Check` (609/609 on WARP on 2026-11-19), because it opens
swapchains on the d87 console and the console was in use (`desk.sh status`: session active, idle
none). It runs through `desk.sh run` once the console is free.

**Open, none blocking the arc:**
- Metal on relaxed math once the NaN guards test bits rather than `x == x` (about 3% of Ui GPU at
  load; "Metal compiles with safe math, not relaxed" above). The relaxed-math history was on
  `park/msl-always-inline-pre-safe` `ea78fe9d` and `-pre-rebase` `e010103b`, deleted 2026-11-24.
- The GPU layer's wasm size: about 240 KB against sokol's 55 KB (void2d-gpui's measurement,
  2026-11-23), 37 KB of it string-enum compares inlined as `memcmp` chains (`src/webgpu/types.ms`
  `featureBit`, `textureFormatFacts`, `vertexFormatBaseType`, `vertexFormatIndex`;
  `src/platform/web/keyNames.ms` `translateKey`). `docs/GPU.md` "String enums cost a compare"
  weighed only time; how a string `match` lowers is the compiler's, so it starts with a trace.
- The rounded clip's 12-15% of Metal Ui GPU belongs to void2d (`.inbox/void/2026-11-19-rounded-clip-gpu-cost.md`).
- Coverage cells never run: GLES3 and Vulkan on an Android device (the person's, `docs/TESTING.md`
  T5), WebGPU native on the desktop. GL core on Windows, Vulkan, GLX on Linux and Metal on iOS were
  last judged against the D3D11 set.
