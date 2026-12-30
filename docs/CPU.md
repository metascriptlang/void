# Drawing void2d on the CPU

For a device whose SDK declares no Metal (Apple Watch) and for image tests on a machine without a GPU. `-d:voidCpu` draws every void2d program, a pixel at a time (`src/webgpu/cpu/raster.ms`), and refuses an app shader (`src/void2d/appShader.ms` `shader2d`) and void3d (`src/void3d/refuseCpuBuild.ms`). `sh scripts/golden.sh --backend cpu` judges it. This file holds what was decided, measured and rejected.

## Where the CPU takes over

At the device's draw call, `src/webgpu/cpu/raster.ms` `drawTriangles`. The CPU is one more target of the shader build, beside WGSL and MSL: where another target's module holds text, this one holds MetaScript functions a macro makes from the same linked IR. The node tree, display list, batcher, door, clips, targets and validation serve both. The macro is `cpuShaderModule` (`src/shader/program/cpuModule.ms`), over the printer `src/shader/printCpu.ms`, which writes every vector as its scalars and every helper where it is called. It makes the slow form, one function a vertex and one a pixel; the rows and the axis test below are written by hand and measured, not yet made.

- **Rejected: replaying the display list with loops of its own**, this file's first decision. It was chosen because a shader module carries text and no function, and because a box cannot be told from a glyph at the device. The macro ends the first, and the shader's own `mode` branch answers the second. Its box, glyph and shadow loops each repeat in other words what `uiColor` says, and blur, meshes and app shaders would each need another.
- **Rejected: a macro statement that declares module functions.** It expands before the stages have types, so it is handed the calls that lower them and not their IR. An expression macro gets the IR, and a function it returns takes its parameter's type from the field it fills.
- **By hand, once, because no shader states them:** which pixels a quad or triangle covers, blending, texel reads, and the cache of finished cards.
- **Still refused:** void3d, which needs depth, clipping and perspective.

## What the macro has to make next

For each program: the attributes read from instance bytes, a part evaluated once an instance, a row of pixels, and a test that says which axes the colour depends on over a rectangle. The test is the same IR over intervals. A walk halves the quad until the test answers:

- **neither axis:** shade one pixel and fill the rectangle;
- **x only or y only:** shade one row or one column and repeat it;
- **both:** halve, and shade every pixel at 16 pixels or fewer.

What the test cannot bound counts as both, so a missing rule costs time and never a wrong pixel. `std/meta` parses no text, so the printer builds nodes.

Text needs one texel read a pixel, then the formula. A 256-entry table for each colour is 10 to 20% faster and is left out until a scene needs it. A shadow has no such shortcut at its corners: its first draw is the slow case, so a finished card is kept, keyed by what the instance's part holds and the subpixel phase, never by how the screen's edge clips it.

## Measured

Eight 392x54 cards of radius 16 at 416x496, p50 of 40 frames, `--danger --lto=thin`, msc `3d107e05216`, 2026-12-30, two runs each on rtx (Linux x86_64) and an M3 Max, both shared with other work. "Made" is the macro's output written by hand, for even borders, a solid fill and glyphs on the pixel grid.

| scene | machine | `uiColor` a pixel | loops by hand | made |
|---|---|---|---|---|
| boxes | x86_64 | 3.9 to 4.1 ms | 0.53 to 0.61 ms | 0.46 to 0.51 ms |
| | arm64 | 4.7 to 5.5 ms | 0.83 to 1.14 ms | 0.66 to 0.92 ms |
| and 216 glyphs | x86_64 | 5.1 ms | 0.69 to 0.72 ms | 0.73 to 0.76 ms |
| | arm64 | 7.0 to 7.3 ms | 0.98 to 1.30 ms | 1.03 to 1.19 ms |
| shadowed boxes, first draw | x86_64 | 15.3 to 15.4 ms | 17.5 to 17.9 ms | 3.7 to 3.8 ms |
| | arm64 | 19.7 to 22.4 ms | 23.3 to 25.0 ms | 5.2 to 6.1 ms |
| the same, cards kept | x86_64 | | 0.24 to 0.29 ms | not measured |
| | arm64 | | 0.67 to 0.76 ms | not measured |

- The made form is within 1 level of `uiColor`, on at most 46 of 206336 pixels. For the eight boxes it shades 8128 pixels of about 176000 and runs 1208 tests.
- The loops by hand are within 1 level of the D3D12 goldens on `prim/perCornerRadii` and `text/code13Dpi100`. Text needs `-d:voidShaper`, as the goldens were made: without it `=` sits a pixel lower.
- **Not measured:** a watch, showing the buffer, scrolling, and the macro's real output, which also carries clips, effects and the other modes.

## On the watch simulator

`scripts/watch-sim.sh` builds a program into the SwiftUI shell of `src/platform/watchos` and runs it on a Mac's simulator; with `input` it taps, drags and turns the crown through XCTest. `scripts/watch-neon-tree.sh` lays a Neon worktree beside this one first. `-d:voidWatch` makes `voidRun` leave its closures for the shell (`src/host/bridgeDummy.c`).

- **No watchOS target is needed in msc.** `--os=ios --app=staticlib` with Xcode's clang and a `watchsimulator` triple compiles and links. So `when (ios)` holds on a watch, and code that reaches UIKit has to exclude `voidWatch`.
- **A frame takes 61 ms** (p50 of 211, 62 at most) at 416x496 for `src/examples/watchList.ms`, `--release`, simulator on an M1 Pro shared with other work, 2026-12-31, tree of eac87af3d with the shell. An unchanged frame costs the same: it is drawn, then compared. In a sample the time goes to `fillTriangle`, then `factorOf` and `blendTexel`.
- **The crown:** an unbounded `digitalCrownRotation` crashes watchOS, so the shell uses a wide range that wraps. A Void scroll event counts wheel notches of 120 points.
- **Safe area:** the shell reports SwiftUI's insets, 53, 2, 36 and 2 points on the 46mm (top, leading, bottom, trailing), and Neon's `useSafeAreaInsets` gives them to the app. The system clock's middle is the middle of the top 53.
- **Not wired:** text input, a pause of the frame clock when nothing changes. **Not proven:** a physical watch, a cancelled touch, a lowered wrist, other sizes.

## Metal on the watch instead

`-d:voidWatch -d:voidWatchMetal` draws the same program with `src/webgpu/metal`, unchanged, into a texture that `voidWatchFrame` reads back for SwiftUI (`src/platform/watchos/metalScreen.m`). Without that flag or `-d:voidCpu` a watch build stops (`src/host/refuseWatchBuild.ms`).

- **Measured** on the same simulator, one after the other, `watchList`, `--release`, 2026-12-31: Metal 3.1 ms a frame (60 a second), of which 2.8 ms is the wait for the GPU and the read back; the CPU 56 ms (15 a second). The images after start, a tap and a drag are equal below the system clock. The simulator draws with the Mac's GPU, so neither number is a watch's.
- **Metal is not a public framework on watchOS** (an Apple engineer in WebKit pull request 36538), and App Review Guideline 2.5.1 and section 3.3.1 of the developer agreement allow public ones only. Two games by the author of flutter-watchos, whose default renderer is Metal, are on the App Store (`6781305815`, `6824624773`, looked up 2026-12-31). The upload scan refuses `UIScreen` and `UIApplication` on a watch (SDWebImage issue 3863); no report of it refusing Metal was found. Electron's private calls passed for years until 2019, so an approval does not bind the next one.

## Through SceneKit on the watch

The person chose this for the watch on 2026-12-31, and no Neon component on SwiftUI. `-d:voidSceneKit` on top of `-d:voidCpu` sends each draw that reaches the screen to a SceneKit node (`src/webgpu/scenekit/draw.ms`); a draw into a texture stays on the CPU, and its texels reach SceneKit as an image. The thin SwiftUI shell stays, because watchOS opens an app and shows a scene through it.

- **Why it is public:** the watchOS 3 release notes name shader modifiers as the way to a custom shader there, in place of `SCNProgram` and `SCNTechnique` (quoted by a SceneKit engineer, Stack Overflow 38889264). `SCNShadable.h` documents the snippets' arguments, a struct as `NSData`, and varyings.
- **Measured** on an M3 Max, offscreen, 2026-12-31: `uiPlainVs` and `uiPlainFs` as `printMsl` prints them, 416x496, one draw. None of 825344 values differs from the same list on Metal at 84, 304 and 414 instances. GPU time is equal (0.12 to 0.15 ms); the CPU takes 0.2 to 0.6 ms a frame against 0.1 to 0.2.
- **On the watch simulator**, 2026-12-31, `watchListApp`: the pictures at the start, after a tap and after a drag equal Metal's in every value below the system clock; the crown reaches it. Neon's `examples/watch/app.ms` takes a tap, a drag and the crown too. No physical watch was tried.
- **Time**, the same simulator on an M1 Pro at load 23 to 70, `watchListApp`, `--release`, 2026-12-31, CPU time of the thread, p50 (`~/metascript/.wt/traces/void-watch/timing.patch` holds the clocks):

| | SceneKit | Metal and read back | CPU |
|---|---|---|---|
| a scrolling frame, the app's step | 0.42 ms | 2.0 ms (3.7 ms with the wait for the GPU) | 57 ms |
| and SceneKit's render thread | 0.42 ms | | |
| the process, scrolling | 10.5% of a core | 18.0% | 86.6% (15 frames a second) |
| the process, still | 3.7%, no frame rendered | 12.9% | 78.6% |
| first picture | 151 ms after init | not measured | not measured |

- **Judged on a Mac** by `sh scripts/golden.sh --backend scenekit`, about 40 s: SceneKit draws every 2D golden without a window (`voidSceneRead`), each within the bound or budget Metal has. A draw it cannot make stops by name, so a new program or blend without a SceneKit form is red there.
- **Its risk:** SceneKit is deprecated since the 26.0 systems and gets critical fixes only, with no removal planned (WWDC25 session 288). The CPU is the way out.
- **Rejected:** SpriteKit, whose `SKShader` has no vertex stage and which has no controls to give Neon; SwiftUI's `Canvas`, which runs no shader of ours, though Bloom Engine ships on it (`docs/watchos-target.md` there).

What SceneKit does without a message, each found as a wrong or empty picture:

- A struct argument given fewer bytes than it has draws nothing, so a stream is always sent whole.
- A texture given as a custom `SCNMaterialProperty` draws nothing (macOS 26). The material's own slots work: `u_diffuseTexture` with `u_diffuseTextureSampler`, and `u_emissionTexture`.
- `SCNDisableLinearSpaceRendering` in the shell's `Info.plist` is what keeps the colours: without it SceneKit encodes them to sRGB once more and the picture is washed out.
- An image tagged linear is encoded to sRGB on its way to the shader and comes out pale; one tagged sRGB arrives unchanged. White glyph pages hide it.
- Anisotropic filtering is on until `maxAnisotropy` is 1.
- There is no scissor: the fragment snippet drops what lies outside `voidClip`.
- Two or more textures of a joined sprite run find no slot, so a SceneKit build joins none (`src/void2d/batcher/joins.ms`).
- It blends "over" alone as the pipelines mean it. Add and erase are written as "over" with no alpha or no colour, which holds while the screen is opaque; the other modes stop.
- A grey `CGImage` becomes `R8Unorm_sRGB`, which the simulator's GPU lacks, and the app aborts; glyph pages go up with four lanes.
- `SKTexture` as a slot's contents draws nothing.
- Without a run loop, changes wait for `SCNTransaction flush`.

## What a GPU does that a pixel loop must repeat

Each was found as a wrong golden.

- Corners snap to 1/256 of a pixel and edges are tested in integers. In floats, two triangles of one quad both miss a pixel on their diagonal.
- A colour is clamped to 0..1 before blending. A hard mask's shader returns 255.
- A linear filter weighs texels by fractions of 8 bits.

## Rules for a pixel loop

- Take a row as `Span<uint8>`, not `uint8[]`, whose data pointer is read again at each access.
- Build with `--danger`: `@checks(false)` is reserved for std.
- `uiColor` emits no refcount and no allocation, but 183 calls, most of them to vector helpers in other files. Decide the mode, the border and the clip once an instance, outside the loop.
- `@inline` on a struct's getter is refused, so read `.x`, not a swizzle.
- Blend with one rounding at 16.16. An 8-bit coverage or a separate rounding of source and target moves many more values by a level (found by enumerating the arithmetic, not by drawing).

## What others do

Checkouts of 2026-12-30.

- **Showing pixels on a watch:** Codename One `32805b7f` draws its UI into a bitmap and hands SwiftUI an image (`Ports/iOSPort/nativeSources/CN1WatchRenderingView.m`, `WATCHOS_PORT.md`). flutter-watchos `bdbe4ee` hands SwiftUI a `CGImage` a frame (`host/FlutterHostView.swift`); it draws on Metal, which the SDK does not declare, and keeps a software path.
- **Frame clock:** watchOS has no `CADisplayLink`. flutter-watchos ticks on `TimelineView(.animation)`, by their measurement 16.665 ms p50 and 17.22 ms p99 on a Series 10, and pauses it after 30 idle ticks. Only the leaf view may observe the frame, or SwiftUI evaluates the whole host each frame.
- **Crown as the system scrolls it:** flutter-watchos keeps a hidden SwiftUI `ScrollView`, as tall as the content, behind its picture and shows that view's position each frame, so acceleration, momentum, haptics, the spring at the ends and the indicator are the system's (`host/WatchCrownProxy.swift`). A finger still scrolls by Flutter's own physics.
- **Crown:** `.digitalCrownRotation` with `by: 0.05` needs the system haptic off, or it stutters the scroll (flutter-watchos, on a device).
- **Rounded box:** LVGL `2d4f6d4` (`src/draw/sw/lv_draw_sw_fill.c`) draws the top rows and mirrors them to the bottom.
- **Shadow:** LVGL (`lv_draw_sw_box_shadow.c`) blurs one corner, then mirrors and stretches it, so its cache does not depend on the card's size.
- **Changed region:** ThorVG `75f0860` collects old and new boxes in 16 partitions (`src/renderer/tvgRender.h` `RenderDirtyRegion`); PebbleOS `7e78a6d` keeps one union (`framebuffer.c`).
- **Scroll:** LVGL redraws the whole scrolled object. InfiniTime `5a06dbe` uses the panel's scroll register, which a watchOS app cannot reach. Void's scroll shifts are whole device pixels (`src/void2d/render/scopes.ms` `localShift`), so moving the old pixels stays possible.
- Slint's software renderer is under the GPL or Slint's own licences: read it for ideas, port nothing.
