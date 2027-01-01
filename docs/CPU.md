# Drawing on the CPU

For a device whose SDK declares no Metal (Apple Watch) and for image tests on a machine without a GPU. `-d:voidCpu` draws every void2d and void3d program (`src/webgpu/cpu/raster.ms`) and an app's own: `shader2d`, `shaderProgram`, a material's effects. What it cannot draw stops with an error that names it, at build time where the shader asks for it (`tests/refusals/cpu/appShader.ms`); "Refused" below lists it. `sh scripts/golden.sh --backend cpu` judges void2d, `msc build captures3d` on Linux void3d's frames, and `msc build readbackCpu` what each void3d program must show. This file holds what was decided, measured and rejected.

**A build without the flag carries nothing of it.** `main2d --release` has the same machine code as before the CPU renderer (6f4f77fcf), and its WebGL2 and WebGPU JavaScript is the same byte for byte, 2026-12-31. What only a CPU build needs goes into a type of its own (`GPUCpuModuleDescriptor`): a field of the shared shader descriptor once put 32 bytes into every program.

## Where the CPU takes over

At the device's draw call, `src/webgpu/cpu/raster.ms` `drawTriangles`. The CPU is one more target of the shader build, beside WGSL and MSL: where another target's module holds text, this one holds MetaScript functions a macro makes from the same linked IR. The node tree, display list, batcher, door, clips, targets and validation serve both. The macro is `cpuShaderModule` (`src/shader/program/cpuModule.ms`), over the printer `src/shader/printCpu.ms`, which writes every vector as its scalars and every helper where it is called. It makes one function a vertex, one a pixel and one that tells what the colour depends on over a rectangle ("Whole areas" below).

- **Rejected: replaying the display list with loops of its own**, this file's first decision. It was chosen because a shader module carries text and no function, and because a box cannot be told from a glyph at the device. The macro ends the first, and the shader's own `mode` branch answers the second. Its box, glyph and shadow loops each repeat in other words what `uiColor` says, and blur, meshes and app shaders would each need another.
- **Rejected: a macro statement that declares module functions.** It expands before the stages have types, so it is handed the calls that lower them and not their IR. An expression macro gets the IR, and a function it returns takes its parameter's type from the field it fills.
- **By hand, once, because no shader states them:** which pixels a quad or triangle covers, blending, and texel reads.

## void3d

The device follows D3D11.3's rules, as sokol sets them; each file under `src/webgpu/cpu/` names its section. `webgpuCpu3dCheck` and `webgpuCpuTexturesCheck` (`msc build cpu`) hold them. A clear waits for the first draw that tests depth, so a 2D pass pays nothing for its depth texture. A draw that tests depth is shaded pixel by pixel: `area` is not asked, and a surface's program carries none.

- **One program for all the rows that share two stages.** `programKeys.txt` has 1,747 rows and only 33 pairs of stages. Another target prints a text for each row; here the row's features are flags the program reads while it runs (`src/shader/openFeatures.ms`, `src/void3d/cpuPrograms.ms`). The pixels are the same and only the emitted code differs.
- **Slopes come from quads, and only where something asks.** A fragment that reads a texture with levels, or calls `dpdx` of a computed value, is run three times more a quad of 2x2 pixels (`src/webgpu/cpu/quad.ms`). A varying's slope is known from its triangle and costs nothing.
- **A program is not linked again for a frame's lights,** as on Metal (`linksWhileRunning`), because a CPU build compiles nothing while it runs.
- **`min` and `max` of a number and NaN give the number.** The light clusters lean on it: the point light of `tests/integration/texturedFrame.ms` was black without it.

**Against the D3D12 frames** (rtx, msc 6d2d7fca562, 2027-01-01): every configuration of `captures3d` with a committed frame is nearer to it than Metal is or as near, 273 pixels to 108,712 against 273 to 109,120. The differing pixels are blades and outlines that land on the next texel, and colours one level off.

**Cost of a build:** `levelChurn --release` with all 33 programs takes 47 to 138 s on rtx by its load and gives 9.5 MB. Each material family adds its own programs: `physicalMaterials` alone takes 129 s and 12.2 MB. All the readback programs in one binary take 208 s at `-O2` without link-time optimisation. With it the linker was stopped after 20 minutes, and unoptimised (196 s) some of them ran for over 6.

## Refused

- **At build time:** compute, so GPU particles; `dpdxFine` and its kin; a texture sample with an offset, a gradient or an implicit level in a comparison; arrays of cubes, volumes and multisampled loads; integer bit, pack and atomic functions; a storage buffer whose elements hold a matrix or an array.
- **While it runs:** lines and points; a target in sRGB or integers; indirect draws; occlusion queries.
- **Said before anything is drawn:** block-compressed textures, which `hasFeature` answers no to, so `gltfBlocks` and `blockFrame` load nothing here.
- **Drawn with one sample:** a multisampled target, whose edges are then not smoothed.

## The window

A CPU build opens the window core of the other backends on macOS, Windows and Linux (X11), with their input and frame loop; only the last step differs, a copy of the screen's texels into what the system shows. `-d:voidHeadless` draws `VOID_DUMMY_FRAMES` frames into memory and ends, which the goldens use. A watch, a phone and a page have no such window: there `-d:voidCpu` stays headless.

- **The mechanism is SDL's window surface** (dafe73f): a DIB section and a blit on Windows (`src/host/windowCpu.c`), a shared-memory `XImage` on X11, sent over the connection when the server is on another machine (`src/platform/linux/window.c`). On macOS the layer shows an `IOSurface`, three in turn (`src/host/bridgeMacCpu.m`).
- **The screen is BGRA8**, the byte order all three systems show, so a present is a copy and no conversion.
- **One sample, whatever `voidRunConfigured` asks for** on Windows and Linux: the raster has no multisampling. macOS refuses another count, as its Metal window does.
- **No host views** (`voidViewCreate`): a CPU build draws in Void's own window only.
- `tests/integration/cpuWindow.ms` judges it from outside Void: what the system shows, a click and a new size. It passes in Xvfb on Linux and on macOS 2x, 2027-01-01. **Windows is compiled and has never been shown**: d87, the only Windows desk, is held for windows because of its graphics card.

## Whole areas

The third function of a program, `area`, is the fragment's own IR over ranges in place of numbers (`src/shader/printCpu/areaPrinter.ms`, rules in `range.ms`). `src/webgpu/cpu/fill.ms` halves a shape until `area` answers:

- **neither axis:** one pixel is shaded and laid over the rectangle;
- **x only or y only:** one row or one column is shaded and repeated;
- **both:** the rectangle is halved again, down to 16 pixels, or shaded at once where a texel decides it.

A branch the rectangle leaves open is run both ways (`askArea`), and what decides it joins the answer: giving up there cut every straight edge of a card down to 16 pixels and asked 5 times as often. An operation without a rule still depends on no more than its operands. So a missing rule costs time and never a wrong pixel; `src/test/shaderCpuPrintCheck.ms` holds the answers to the pixels.

- **A rectangle of 16 pixels** is the measured choice, taken before open branches were followed: at 32 a frame of boxes took 1.5 times the instructions, at 8 a frame of shadows 1.2 times.
- **Two triangles that make a quad are walked as one shape,** 4 to 8% fewer instructions.
- **Not made: a part evaluated once an instance.** Of a frame with text the pixel function takes 20% and `area` with its reads 15%; the part would take away some of both, for a few hundred lines in the macro. Take it up when a scene shows more.
- **Not made: a cache of finished shadow cards.** The device sees colours that may depend on `vPixel` and the clip, so two equal cards at two places are not equal to it, and an unmoved card is a frame not to draw at all. A shadow's corners stay the slow case, about 10,000 pixels a card.

Text needs one texel read a pixel, then the formula. A 256-entry table for each colour is 10 to 20% faster and is left out until a scene needs it.

## Measured

The renderer itself, `tests/cpu/frameTime.ms`, 416x496, `--danger --lto=thin`, msc `a0f5c79d9cb`, 2027-01-01, p50 of 40 frames. A frame includes the clear and the copy to the caller. Judge a change by the instructions: they do not move with the load.

| scene | a pixel at a time, M3 Max | whole areas, M3 Max | whole areas, rtx (x86_64) | and open branches, rtx |
|---|---|---|---|---|
| 8 boxes | 32.3 ms, 530 M | 3.5 ms, 42 M | 1.8 ms, 32 M | 1.3 ms, 15 M |
| and 216 glyphs | 37.3 ms, 620 M | 6.1 ms, 67 M | 3.0 ms, 53 M | 3.1 ms, 36 M |
| 8 shadowed boxes | 46.5 ms, 966 M | 12.0 ms, 89 M | 5.5 ms, 74 M | 6.7 ms, 70 M |

The boxes shade 8488 pixels a frame, 8128 by hand.

Since the reads serve every format, level and layer (ad108d089) a frame of text costs more. Both trees built with msc 6d2d7fca562, on rtx, 2027-01-01: 36.3 M instructions before it, 42.2 after, 39.0 now that a texture of one byte a texel has its four texels weighed at once (`addReds`) and an attribute of plain floats asks its format once (`floatLanes`). The boxes take 15.24 and the shadowed ones 72.25. By function (`perf record -e instructions:u`), what is left over the old tree is in `addLevel`, which works out the level's size and layer for every read. The time of a frame hardly followed: 2.07 to 2.21 ms before, 2.22 to 2.30 now.

Before the areas were made, by hand: eight 392x54 cards of radius 16 at 416x496, p50 of 40 frames, `--danger --lto=thin`, msc `3d107e05216`, 2026-12-30, two runs each on rtx (Linux x86_64) and an M3 Max, both shared with other work. "Made" is the macro's output written by hand, for even borders, a solid fill and glyphs on the pixel grid.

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
- **Not measured:** a watch, showing the buffer, scrolling.

## On the watch simulator

`scripts/watch-sim.sh` builds a program into the SwiftUI shell of `src/platform/watchos` and runs it on a Mac's simulator; with `input` it taps, drags and turns the crown through XCTest. `scripts/watch-neon-tree.sh` lays a Neon worktree beside this one first. `-d:voidWatch` makes `voidRun` leave its closures for the shell (`src/host/bridgeDummy.c`).

- **No watchOS target is needed in msc.** `--os=ios --app=staticlib` with Xcode's clang and a `watchsimulator` triple compiles and links. So `when (ios)` holds on a watch, and code that reaches UIKit has to exclude `voidWatch`.
- **A frame takes 61 ms** (p50 of 211, 62 at most) at 416x496 for `src/examples/watchList.ms`, `--release`, simulator on an M1 Pro shared with other work, 2026-12-31, tree of eac87af3d with the shell, before whole areas. An unchanged frame costs the same: it is drawn, then compared. In a sample the time goes to `fillTriangle`, then `factorOf` and `blendTexel`.
- **The crown:** an unbounded `digitalCrownRotation` crashes watchOS, so the shell uses a wide range that wraps. A Void scroll event counts wheel notches of 120 points.
- **Safe area:** the shell reports SwiftUI's insets, 53, 2, 36 and 2 points on the 46mm (top, leading, bottom, trailing), and Neon's `useSafeAreaInsets` gives them to the app. The system clock's middle is the middle of the top 53.
- **Not wired:** text input, a pause of the frame clock when nothing changes. **Not proven:** a physical watch, a cancelled touch, a lowered wrist, other sizes.

## Metal on the watch instead

`-d:voidWatch -d:voidWatchMetal` draws the same program with `src/webgpu/metal`, unchanged, into a texture that `voidWatchFrame` reads back for SwiftUI (`src/platform/watchos/metalScreen.m`). Without that flag or `-d:voidCpu` a watch build stops (`src/host/refuseWatchBuild.ms`).

- **Measured** on the same simulator, one after the other, `watchList`, `--release`, 2026-12-31: Metal 3.1 ms a frame (60 a second), of which 2.8 ms is the wait for the GPU and the read back; the CPU 56 ms (15 a second). The images after start, a tap and a drag are equal below the system clock. The simulator draws with the Mac's GPU, so neither number is a watch's.
- **Metal is not a public framework on watchOS** (an Apple engineer in WebKit pull request 36538), and App Review Guideline 2.5.1 and section 3.3.1 of the developer agreement allow public ones only. Two games by the author of flutter-watchos, whose default renderer is Metal, are on the App Store (`6781305815`, `6824624773`, looked up 2026-12-31). The upload scan refuses `UIScreen` and `UIApplication` on a watch (SDWebImage issue 3863); no report of it refusing Metal was found. Electron's private calls passed for years until 2019, so an approval does not bind the next one.

## SceneKit on the watch, built and dropped

The person chose SceneKit on 2026-12-31 and dropped it the same day: on a watch, SwiftUI draws the UI (Neon's work) and Metal draws 3D, in the apps that ask for it. The code is at 762f4cc86 (`src/webgpu/scenekit/`, `src/shader/printSceneKit.ms`, `sh scripts/golden.sh --backend scenekit`). It drew every 2D golden within Metal's bounds, and a scrolling frame of `watchListApp` cost 10.5% of a core, against 18.0% for Metal with its read back and 86.6% for the CPU (simulator, M1 Pro under load).

- **Its worth:** the one public way to run a shader on a watch, through `SCNShadable`'s snippets.
- **Its limits:** deprecated since the 26.0 systems with critical fixes only (WWDC25 session 288), "over" as the only blend, no scissor, no read back on a watch, and void3d was never tried on it.
- **Before anyone returns to it,** read what it does without a message in this file at 762f4cc86: each point there was first a wrong or empty picture.
- **Rejected beside it:** SpriteKit, whose `SKShader` has no vertex stage.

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
