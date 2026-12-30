# Drawing void2d on the CPU

For a device whose SDK declares no Metal (Apple Watch) and for image tests on a machine without a GPU. It draws no shape yet: `-d:voidCpu` gives a device that keeps, clears and copies texels (`src/webgpu/cpu/`) and stops at a draw, and refuses an app shader (`src/void2d/appShader.ms` `shader2d`) and void3d (`src/void3d/refuseCpuBuild.ms`). This file holds what was decided, measured and rejected.

## Where the CPU takes over

Shapes are drawn by a CPU replay of the display list, in place of `src/void2d/batcher/replay.ms` and `runs.ms`. Pixels (images, targets, the screen) are kept by a `src/webgpu/cpu/` that starts from `dummy/`.

- **Rejected: the whole device.** At the device a command is instance bytes, uniforms and a scissor. Commands, scopes, node ranges and covering boxes are gone, so a box cannot be told from a glyph without decoding vertex layouts, and a shader module carries text and no function.
- **Rejected: the door (`src/gpu/`).** `doorDraw` has lost the same things.
- **What would reverse it:** app shaders or 3D on the CPU, which only the device seam serves.
- Flutter splits at the same place: one display list, two replays (`display_list/skia/dl_sk_dispatcher.h`, `impeller/display_list/dl_dispatcher.h` at `6c7c938f`).

## One colour formula

`uiVs` and `uiColor` (`src/void2d/shader2d/`) run as ordinary functions. Called for every pixel they are the slow path and the reference. The fast path calls `uiColor` once per distinct pixel and copies the result:

- **Box:** the corners, one pixel per row between them, and one interior row reused.
- **Glyph:** a table of 256 entries per text colour, filled through a 256x1 texture, then one lookup a mask byte.
- **Shadow:** a cached card, keyed without its position. The key must not depend on how the screen edge clips it: the first probe did, shaded three cards a frame and read 5.8 ms in place of 0.25.

New code is needed only for blending, the span geometry, and SDF text, because `dpdx` stops on the CPU.

## Measured

Eight 392x54 cards of radius 16 at 416x496, p50 of 40 frames, `--danger`, probe over tree `1b2b5cb4e8c7`, msc `3d107e05216`, rtx (Linux x86_64, shared with other jobs), 2026-12-30. The ranges are four runs under different load, so read the ratio.

| scene | `uiColor` a pixel | direct loops |
|---|---|---|
| boxes | 2.8 to 5.9 ms | 0.51 to 0.66 ms |
| and 216 glyphs | 3.5 to 5.3 ms | 0.57 to 0.77 ms |
| and a shadow, its card cached | 11.9 to 17.2 ms | 0.25 ms |

- The two differ by at most 1 level, on 86 of 206336 pixels.
- `prim/perCornerRadii` and `text/code13Dpi100` are within 1 level of the D3D12 goldens both ways. Text needs `-d:voidShaper`, as the goldens were made: without it `=` sits a pixel lower.
- Without LTO both ways are 2 to 3 times slower (one run). `@inline` on the vector operators, `commonMath` and `shapes.ms` wins that back for the direct loops and changes nothing under thin LTO, so it is owed only if a host links without LTO.
- **Not measured:** arm64, a watch, showing the buffer, filling the shadow cache.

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
- **Crown:** `.digitalCrownRotation` with `by: 0.05` needs the system haptic off, or it stutters the scroll (flutter-watchos, on a device).
- **Rounded box:** LVGL `2d4f6d4` (`src/draw/sw/lv_draw_sw_fill.c`) draws the top rows and mirrors them to the bottom.
- **Shadow:** LVGL (`lv_draw_sw_box_shadow.c`) blurs one corner, then mirrors and stretches it, so its cache does not depend on the card's size.
- **Changed region:** ThorVG `75f0860` collects old and new boxes in 16 partitions (`src/renderer/tvgRender.h` `RenderDirtyRegion`); PebbleOS `7e78a6d` keeps one union (`framebuffer.c`).
- **Scroll:** LVGL redraws the whole scrolled object. InfiniTime `5a06dbe` uses the panel's scroll register, which a watchOS app cannot reach. Void's scroll shifts are whole device pixels (`src/void2d/render/scopes.ms` `localShift`), so moving the old pixels stays possible.
- Slint's software renderer is under the GPL or Slint's own licences: read it for ideas, port nothing.
