# Embedding Void in a host

A host that owns the window and the frame clock (Ion on Windows, macOS and Linux, a React-Native
`VoidView` on iOS, a `SurfaceView` on Android) drives Void through **views**. The entry points are in
`src/host/bridge.h` (`voidEmbedRegister`, `voidViewCreate`, `voidViewResize`,
`voidViewFrame`, `voidViewDestroy`, `voidViewSwapChain`, `voidCurrentView`), and MetaScript
reaches them through `src/host/gpu.ms` (`embedRegister`, `viewCreate`, …). The shared part is
`src/host/views.ms`, its C names in `viewsExports.cms`; each platform's half is the `voidPlatform*` set in `bridgeWin.c`,
`bridgeIos.m`, `bridgeEmbed.m` (macOS), `bridgeLinux.c`, `bridgeAndroid.c` and `bridgeWeb.c` (browser). macOS and iOS share
one Metal surface (`metalSurface.m`), and the iOS and Android app shells share their events, typed
text and framebuffer getters in the mobile section of `src/host/appWindowPlatform.c`.

The split follows `neon/docs/VISION.md` "Many Void areas in one app": the device, pipelines,
shaders, glyph atlas and textures exist once per process, and each view owns its surface, its
pixel size, its DPI scale and its frame policy.

## The frame scope

`voidViewFrame(v)` makes `v` the current view, calls the registered frame closure, and
expects the closure to end in `commit()`, which presents `v` and clears the current view.
`fbWidth`, `fbHeight`, `dpiScale` and `beginPass` read the current view. Called outside a view
frame, they abort with a message that names the call. A closure that returns without
`commit()` also aborts.

Void2d's API did not change for this: `Scene.present()` reads the size and the DPI scale of
whatever view is current.

Several layers can share one view frame. Each layer's offscreen passes run first, then one screen
pass that a 3D preset and void2d both draw into, then the one `commit()` (docs/VOID3D.md, M18 as
built). A layer that refuses its frame skips only its screen half: the screen pass and the commit
still happen, or the view frame aborts.

**Why this shape.** Three options were weighed on 2026-09-24:

- *A current view that persists across frames*, as `wglMakeCurrent`/`eglMakeCurrent` and D3D11's
  `OMSetRenderTargets` do. Rejected: a caller that forgets to switch draws into the wrong
  window, and nothing reports it.
- *The view id passed to every call* (`fbWidth(v)`, `beginPass(v, …)`, `commit(v)`), as bgfx
  views and Flutter's multi-view `render(scene, view)` do. Rejected: every signature in
  void2d, the examples and the bridges would change, and Neon's use of void2d with them.
- *Explicit at the start of the frame, implicit inside it, cleared at its end* (chosen). This
  is sokol's own model: `sg_begin_pass` takes the swapchain, and every call up to
  `sg_end_pass` means that pass. Metal and WebGPU do the same through their drawable and
  pass encoder.

Of these references, only sokol was read at source (`sg_swapchain` in the pinned
`sokol_gfx.h`). The others are cited from their documented models.

## Before the first frame

`holdFirstFrame(ready)` (`src/host/firstFrame.ms`, exported by `src/host/gpu.ms` on every target) keeps
what stood before the app on the screen until every `ready` has answered true: the system's splash on
Android and iOS, the page behind `voidRun`'s canvas in a browser. A host that shows its own window asks
`viewShows(v)` when to show it. A view the page starts itself (`Module.voidStart`) is not covered,
because its page has a placeholder of its own.

## Frame admission

A view starts a frame only when its surface can take one without waiting for the display.
`viewReady(v)` answers that without blocking, on macOS after at most 4 ms, and `viewFrame(v)` returns
false without calling the frame closure when it is not. A host that gets false keeps the frame owed and asks its clock
for the next tick; it never retries in a loop, because the answer changes only when the display
shows a frame.

| platform | admitted while | primitive |
|---|---|---|
| macOS | the window is visible and the layer gives a drawable within 4 ms of the tick; a tick that finds none is skipped at once, at most every 0.25 s | `drawableRequest.m`: one `nextDrawable` ahead on a worker, asked for as a frame ends, as GPUI's `drawable_request.rs` (@a923622); `maximumDrawableCount` 3 |
| iOS | frames acquired and not yet shown < `maximumDrawableCount` (set to 3) | `presentGate.m`: an atomic count, `addPresentedHandler` |
| Windows (D3D11 flip) | the frame-latency waitable object is signalled (latency 2) | `SetMaximumFrameLatency`, `GetFrameLatencyWaitableObject`, polled with timeout 0 |
| Web | always | `requestAnimationFrame` already holds one frame in flight |
| Android | always, not measured yet | `eglSwapBuffers` still blocks when the queue is full |

Why: a loop that makes one frame per vsync never drains a queue it once overfilled. On an M1 at
120 Hz, a Haro window that typed into continuous frames kept a 5–7.5 ms wait in
`nextDrawable` on the main thread every frame after the typing stopped, with 4 vsyncs from
acquire to screen instead of 3 (2026-10-22). Admitting at 3 in flight: 0.03 ms waits, 119 fps,
3 vsyncs. Admitting at 2, or giving the layer 2 drawables, dropped to 40–80 fps. On a GPU-loaded scene the
count was the wall instead: a presented handler runs on glass, about 31 ms after present in a
composited window at 120 Hz, so the cap of 3 refused 56% of UnderRealm's ticks (67.9 fps) where
no gate gave 119.2 fps with about 0.9 ms of `nextDrawable` wait (m1m, 2026-12-13,
`.inbox/void/2026-12-13-present-gate-refuses-half-the-ticks-on-a-gpu-loaded-table.md`); the
person dropped the gate on macOS that day, and with it a late frame again left one drawable more
queued for as long as every refresh had a frame.

Since 2026-12-24 macOS asks for its drawable off the main thread, as GPUI does, and only a skipped tick
takes the extra one out again. GPUI skips every tick that has no drawable. On UnderRealm's table that
drew 81 to 85 fps, because under a loaded GPU the drawable comes back a little after the tick. Waiting
up to 4 ms for it drew 111 to 113 but never emptied the queue. So a tick that finds none is skipped,
then none for 0.25 s, twice as long each time the queue fills again soon, up to 64 s, and the late ticks
between wait their 4 ms; Chromium's `ShouldRecoverImplLatency` (`cc/scheduler/scheduler.cc:780`
@60.0.3112.113) skips a frame for the same reason. The table then drew 113.3, 116.8 and 115.0 fps
against 109.2, 114.5 and 114.8 of a blocking `nextDrawable` (m1m, one binary, three rounds), and an
edit in every frame reached the display after 24.2 to 24.4 ms where the blocking call took 31.5 to
32.0 in half the runs (VOID2D.md row T2). Haro's case above is not measured again.

The shape is Flutter's (`animator.cc`: a frame whose pipeline is full is skipped and a new frame requested)
and Chromium's pending-swap limit; wgpu caps latency the same way per backend.

Void's own window driver (`voidRun`) skips its tick on the same gate on macOS. The Windows window
driver waits for the latency object with `MsgWaitForMultipleObjectsEx`, so input still wakes it;
the GL window driver (`windowGl.c`) admits every frame and blocks in `SwapBuffers`.

## Windows: two drivers in one binary

`bridgeWin.c` holds both the sokol_app window driver (`voidRun`, used by the demos, the golden
runner and the benches) and the host-view driver. The first of `voidRun` or `voidViewCreate`
chooses the driver for the process. The other then aborts, and every frame call that runs
before either aborts too.

A `-d:` build flag that picked one of them at compile time was rejected: each consumer
(Neon, Terminator) would have to pass it, and the gate would need two builds to cover both
drivers.

The view driver creates one `ID3D11Device` (feature levels 11.1 then 11.0, like sokol_app),
and one `IDXGISwapChain1` per view through `CreateSwapChainForComposition`: B8G8R8A8,
premultiplied alpha, flip-sequential, two buffers, `DXGI_SCALING_STRETCH`. Ion creates no surface
for it: a window is an empty DirectComposition root (`ionWindowRoot`, `ionWindowDevice` and
`ionWindowCommit` in `ion/src/platform/bridge.h`; why, in `ion/docs/WINDOW-CONTENT.md`). The host
creates a visual on `windowDevice(win)`, `SetContent`s the view's `viewSwapChain` onto it, parents
it under `windowRoot(win)` and calls `commit(win)`: `swapChainVisualAttach` in
`examples/swapChainVisual.cpp`, and Neon's `voidVisualAttach` in
`neon/src/platform/ion/voidVisual.cpp`. `AddVisual` with a NULL reference inverts `insertAbove`
(Ion's "Traps"), so `FALSE` puts the new visual in front of its siblings. Each view presents with
sync interval 1. With two views redrawn in the same tick, each `Present` waits for vblank, and
that has not been measured. Ion's per-window frame clock (`setFramePolicy`, `requestFrame`,
`onFrame`) owns pacing.

A view's clear alpha reaches the compositor. Clear to `rgba(0, 0, 0, 0)` to let the visuals
below show through, as the overlay in `examples/ionViews.ms` does.

## macOS: two drivers in one binary

`bridgeEmbed.m` follows `bridgeWin.c`: `voidRun` (a Cocoa window, no sokol_app) and the host-view
driver share one process, the first of the two chooses, and the other aborts. Both draw through
the door's Metal backend (`src/webgpu/metal/`); `bridge.c` is compiled beside it and `viewsExports.cms` carries the views.

`native` in `viewCreate` is an `NSView*` or 0. With a view, Void adds a `CAMetalLayer` as a
sublayer of the view's layer (it sets `wantsLayer`), sized to the view's bounds at every
`viewResize`, and removes it on `viewDestroy`; the host's own layer is not replaced. With 0, Void
makes the layer and attaches it nowhere: `viewSwapChain` returns the `CAMetalLayer*`, as it returns
the `IDXGISwapChain1*` on Windows, and the host adds it to its own layer tree. `w` and `h` are
pixels. `tests/integration/macViews.ms` creates both and checks sizes, resize and destroy, with no
pixel readback, because the Metal readback reads only the window driver's drawable.

## Linux: two drivers in one binary

`bridgeLinux.c` follows `bridgeEmbed.m`: `voidRun` (an X11 window) and the host views share one
process, and the first to start chooses. The views draw through the door's GL backend on one
context that Void makes on its own X11 connection: GL 4.3 core over EGL by default, over GLX with
`-d:voidGlx`, GLES 3.1 over EGL with `-d:voidGles3` (`voidLinuxView*` in
`src/platform/linux/window.c`). The config is RGBA8 with no depth; the screen pipelines are made
without depth, as for the D3D11 and Android views.

The host's thread may run GL of its own: GTK 4's GDK renders through EGL there and caches its
current context. So Void's context is current only while Void works, and the host's EGL context
is given back after each device call and each view frame, as Dawn's `bindContextOnlyDuringUse`
does (`voidLinuxUseBegin`/`End`). EGL is the default because libglvnd refuses an EGL context while
a GLX one is current on the thread, which crashed GTK's GL renderer under UnderRealm on rtx
(2026-12-15). `tests/integration/viewsDeviceFirst.ms` pins it: a GLES context stands in for GDK's,
stays current across Void's calls, and is not current inside a view frame.

`native` in `viewCreate` is an X11 `Window` of the host, or 0. With a window, Void creates a child
of it at (0, 0) in the GL config's visual, sized to the view and resized at every `viewResize`; the
child selects no events, so pointer and keys still reach the host's window. The host places and
sizes its own window. With 0, the view is a pbuffer. `viewSwapChain` returns the child's XID, or
the pbuffer's. Alpha does not reach the screen: X11 has no compositing between a child and its
parent, so a view over another view covers it.

`tests/integration/linuxViews.ms` stands in for Ion (`x11Host.c`): one top-level window with two
child areas, a view in each (480×300 at 1.0, 360×240 at 1.25), then the left area resized to
400×260 at 1.25. It reads pixels from the X server, so they are what the window shows. It needs
`DISPLAY`; on Xvfb the default EGL build or `-d:voidGles3` runs, while `-d:voidGlx` stops because
Xvfb's GLX server lacks `GLX_ARB_create_context_robustness`, which Void requires. Measured on rtx's Xvfb (Mesa 26.0.8,
llvmpipe) on 2026-11-05: PASS with EGL and with GLES3; red when the child skips its resize
(bottom edge) and when it sits 40 px into the area (right edges). Not run on GLX or on a GPU.

`twoViews.ms` runs on Linux with `-d:voidGles3` (PASS on that Xvfb). With desktop GL over EGL its
pbuffer clear is lost: on Mesa llvmpipe, `glClearBufferfv(GL_COLOR, 0)` into an EGL pbuffer of a
desktop-GL context writes nothing while `glClear` and draws do, so the board's clear colour reads
0. A window surface clears normally on the same server.

The host may destroy its window before it calls `viewDestroy` (Ion's `closeWindow` does): X
destroys Void's child with it, and the release absorbs the BadWindow that follows instead of
leaving it for the next request on Void's connection. Void's X error trap restores the handler it
found, as GLFW 3.4 does, so a host's own handler (GTK installs one) stays in place.
`tests/integration/linuxViewsParentGone.ms` destroys the area first, then makes a second view and
reads its pixels. Measured on rtx's Xvfb on 2026-11-10 (msc `ca0999a4aae`): red on main (the
handler was replaced at the first `viewCreate`, and the second aborted in `XCreateWindow`), PASS
with EGL and with GLES3; the GLX build compiles but was not run.

## iOS: an app driver on the host views

`bridgeIosApp.m` gives iOS a `voidRun`, so an entry written for `voidRun` (Neon's `runCanvas`)
runs as a full-screen UIKit app. sokol_app's iOS path was not used: it has no marked text and no
hardware-key presses, which a terminal and an editor need. The driver is a host of the view
driver in `bridgeIos.m`: its one `UIView` calls `viewCreate`, `viewResize` and `viewFrame` from a
`CADisplayLink`, and it builds `VoidAppEvent` values (`src/platform/appEvent.h`) and hands them to `src/host/appWindow.ms`, so
`window.ms` reads them as on Windows and the web.

- `voidRun` enters `UIApplicationMain` and does not return. The app's `main()` calls `MsMain`
  (`src/examples/iosAppEntry.m`), as Neon's iOS entry does.
- Touches arrive in framebuffer pixels in `AppEvent.touches`, with `changed` set on the touches
  that moved; `safeArea()` gives the insets in pixels and `keyboardHeight()` how far a docked
  software keyboard covers the view (0 hidden or floating), both changing with a `Resized` event.
- A hardware key gives `KeyDown`/`KeyUp`; Backspace repeats while held. Typed text gives `Char`
  per codepoint while text input is off, and `TextInput` plus `Preedit` for marked text while
  `setTextInput(true)`; only then does the software keyboard show. The view stays first responder
  for those `Char` events, so its input assistant has no button groups: with any, iPadOS draws its
  shortcut bar across the bottom of the canvas (iOS 26.5 simulator, a `UITextView` probe with and
  without them; inbox `void/2026-11-19-ipad-assistant-bar-over-a-canvas-with-no-text-focus`).
- A URL or web link that opens the app goes to the handler given to `voidIosSetUrlHandler`
  (`iosApp.h`); `scripts/iosOpenUrl.sh` checks both on a simulator.
- Demo: `src/examples/iosApp.ms` logs every event; a tap toggles text input.
- `voidRunConfigured(w, h, samples, 0, …)`, highDpi 0, is the capture configuration: the
  framebuffer is `w`x`h` pixels, as a desktop window gives it, and the screen shows it scaled
  to fit. The frame a `commit()` presented stays readable until the next frame, so a capture
  after commit reads what was shown (`scripts/iosDevice.sh` runs the goldens this way).

## Android: an app driver on the host views

`bridgeAndroidApp.c` is the Android twin of `bridgeIosApp.m`, for the activity Ion's Android
generator emits. Its one view, `VoidAppView` in the Java library `src/host/android/app`, is a
`SurfaceView` that hosts the view driver in `bridgeAndroid.c` (EGL, GLES3) from Choreographer
frames, and sends touches, keys, IME text and window insets back as `VoidAppEvent` values for
`src/host/appWindow.ms`. Everything the program runs goes through the view's app handler, and the
UI thread never waits for it, so a surface can go away in the middle of a frame: that frame is
dropped.

- The app compiles `src/host/androidAppEntry.c`, which defines Ion's `NativeApp` entry points,
  and declares the Java library with Ion's `androidLibrary`. `NativeApp.start` adds the
  view and queues `MsMain`, whose `voidRun` records the closures and returns. The
  program lives as long as the process: an activity started again shows the running program. Void imports
  nothing from Ion; a Neon widget app defines the same entry points, so only a `voidRun` app
  compiles this file.
- The working directory is the app's files dir; APK assets are not extracted there.
- Touches, `safeArea()` and `keyboardHeight()` (the IME inset, 0 when hidden or floating) are in
  framebuffer pixels and change with a `Resized` event, as on iOS. Pause and resume give
  `Suspended` and `Resumed`; the surface is dropped while the activity is stopped and the view
  recreated on its return, with the same context.
- A frame closure that has nothing new to show calls `skipFrame()` (`gpu.ms`) instead of drawing: no
  GPU work and no swap, and the screen keeps its picture. It returns false when the frame must draw.
- A hardware key gives `KeyDown`/`KeyUp` with its modifiers; while text input is on, the IME may
  take a letter's `KeyDown` and send its text alone. Nothing is committed while ctrl or meta is
  held. `setImeRect` has no effect: the IME places its candidates itself.
- `voidAndroidEnv`, `voidAndroidClassLoader` and `voidAndroidActivity` (`androidApp.h`) let code
  above Void reach Java. Views and the activity's window belong to the UI thread, so Java called
  this way posts what touches them; a Java callback on the UI thread reaches the program with
  `voidAndroidPostToApp`.
- An intent that reaches the running activity goes to the handler given to
  `voidAndroidSetIntentHandler`, whole, because a notification tap carries extras and no URL.
- Demo: `src/examples/iosApp.ms` is built the same way on Android.

## Web: a view per canvas

`bridgeWeb.c` follows `bridgeWin.c` too: the sokol_app canvas (`voidRun`) and the host-view
driver share one document, and the first chooses. A page does not call `viewCreate` itself.
The entry calls `embedRegister` (`gpu.wms`), which also defines `Module.voidStart(canvas)`; that
starts a view on the canvas and returns its `stop`. A page may start and stop views any number
of times in one document, as a Neon route does when it is left and entered again.

The shape is React Three Fiber's (d604b18): one runtime per document, one root per canvas
(`core/root.tsx:31,235-260`), one animation-frame loop over the live roots that cancels itself
when none is left (`core/loop.ts:95-130`), and an unmount that disposes the renderer and forces
its context lost (`core/renderer.ts:22-42`). Emscripten's `MODULARIZE` was rejected: it builds a
second runtime per mount, which none of R3F, Three.js or Heaps does.

- The canvas reaches C as an id. `voidStart` registers it in emscripten's `specialHTMLTargets`
  under `#void-view-<id>`, the selector both the WebGPU surface and the WebGL2 context resolve.
- WebGPU: one device for the document, requested by `voidStart` into
  `Module.preinitializedWebGPUDevice` unless the page put one there, and read by
  `emscripten_webgpu_get_device()` (emdawnwebgpu `library_webgpu.js:650`). Each view configures
  its own canvas surface; `stop` unconfigures it.
- A browser can list WebGPU and still give no device: Chrome on some Macs rejects
  `requestDevice()` with "Failed to create MTLSharedEvent" (Geass, 2026-10-20). `voidStart(canvas,
  onError)` then calls `onError` with an `Error` naming the cause and starts nothing, so the page
  can load the WebGL2 build instead; without `onError` the cause goes to `console.error`. The
  WebGPU build cannot fall back by itself, because sokol fixes its backend at compile time.
- WebGL2: a context belongs to its canvas, so the device is the one live view's context, and a
  second live view aborts by name. `stop` shuts sokol down, calls
  `WEBGL_lose_context.loseContext()` and destroys the context. The next view sets sokol up on its
  own context and bumps the GPU generation, as Android's context restore does
  (`bridgeAndroid.c` `restore_context`): `contextGeneration()` owners drop their old ids.
- The view's pixel size follows the canvas's CSS size times `devicePixelRatio`, read every frame.
- `setViewSampleCount(n)` holds on the web as on native. WebGPU renders into an `n`-sample
  texture per view and resolves it into the canvas texture, as sokol_app's own WebGPU swapchain
  does; WebGL2 asks the context for `antialias`, so the browser picks the sample count.
- `setScreenDepth(true)` gives each view's screen a depth buffer, for `drawDepthToScreen` to fill or
  for a 2D scene that skips what its boxes hide (`setSkipsHidden`, VOID2D.md). It
  is off as made because a screen pays for it in memory: at 1800x1080 a 32-bit depth is 7.8 MB.
  A Metal device of the Apple family holds it memoryless, so nothing outside the tile is stored.
  It is fixed before the device is made, since a screen pipeline is built for the pass's depth format.
  A browser window that runs through `voidRun` follows it too, up to its `gfxSetup`.
- `embedRegister` does not return on the web. Like `voidRun`, it ends in
  `emscripten_exit_with_live_runtime()`: a `main` that returns destroys the program's module
  globals before the first `voidStart`, and the first `init` that touches one fails.
- On the `--target=js` build the entry imports `embedRegister` from `host/gpuViews`, the module
  that carries the views driver, because a JS entry imports only the driver it uses
  (`src/examples/webViewsWeb.jms`, the twin of `webViews.ms`). It defines `globalThis.voidStart`
  and calls `globalThis.onVoidReady`; the rest above holds as written, including the context a
  WebGL2 `stop` loses and the `Error` a refused WebGPU device hands to `onError`.
- Neon has no DOM host yet: its void areas run on the native and Ion platforms only
  (`neon/src/platform/native/voidArea.ms`, `neon/src/platform/ion/window.ms`), so no Neon page
  calls `voidStart` on either web build. That consumer is parked until Neon has a web platform.

## What proves it

- `tests/integration/twoViews.ms` in the gate: two windowless views (480×300 at scale 1.0,
  600×330 at 1.5) in one process, each read back after its own frame. Pixels at the board's
  edges and at the overlay panel's corners are placed by that view's size and scale, the
  board drawn again after the overlay is byte-identical, and a resize to 360×240 at 1.25
  reaches the swapchain. `VOID_VIEWS_OUTSIDE=1` checks that `fbWidth` outside a frame aborts.
  Three mutations, measured red on 2026-09-24: `dpiScale` pinned to 1, `ResizeBuffers`
  skipped, and a readback of buffer 0.
- The readback uses **buffer 1**. After `Present` on a two-buffer flip-sequential swapchain,
  buffer 0 read back as all zeros and buffer 1 held the frame just presented (measured on this
  box, D3D11, 2026-09-24).
- `examples/ionViews.ms` is the Ion host: a board of tiles and an overlay panel, two views whose
  visuals sit under one window's root. Each redraws only when a click changes it or the window
  resizes. On Ion's earlier render-surface API, driven by synthetic clicks and `SetWindowPos` from
  1000×640 to 700×820 on 2026-09-24, both views followed the resize, and the board's 3 px edge
  frame stayed on the window's edges. On the window-root API it builds (msc v0.3.4, BUILD
  `5631dd3e5`, ion `b9b5e8b`, 2026-10-16) and has not been run.

- `sh scripts/webViews.sh` builds `src/examples/webViews.ms` for WebGPU and WebGL2 and runs
  `tests/web/views.html` in headless Chrome: a view started, stopped, then started on a second
  canvas, both at 4 samples. Each view must show its clear colour in a screenshot and render
  multisampled (WebGL2 `getContextAttributes().antialias`, WebGPU a texture created with
  `sampleCount > 1`), and each stop must leave no animation frame requested in 300 ms and the
  canvas context released (WebGL2 `isContextLost()`, WebGPU `getCurrentTexture()` throwing). The
  clear colour's last channel is appended by `init` to a module-initialized global, so every frame
  reads what `init` wrote. 16 of 16 passed on 2026-10-20 (msc BUILD `177f04c27`,
  emscripten 5.0.5, Chrome 155 on macOS). Headless Chrome on macOS hands out neither WebGL2 nor a
  WebGPU adapter except on SwiftShader, so the run uses it, and SwiftShader takes seconds to hand
  out the WebGPU device. Measured red on mutation: `stop` no longer destroying the view (5 checks);
  `embedRegister` returning (both backends end in `Uncaught ExitStatus` before the first frame); the
  WebGPU resolve view dropped (both views white); WebGL2 `antialias` off (both views at 1 sample).
  The pixels of an edge drawn at 4 samples are not checked: the views only clear.
  Since 2026-11-22 it also runs the `--target=js` twin on both backends (`js-wgpu`, `js-gl`):
  38 of 38 passed (msc BUILD `45ec4b08095`, emscripten 5.0.5, headless Chrome on macOS,
  SwiftShader). The first JS run failed two checks the emscripten build passes, both fixed: a JS
  WebGL2 `stop` kept its context, and a refused JS WebGPU device was logged under another
  sentence.

Not verified:

- A view that draws more than a clear across a WebGL2 restart, in a Void test. The web test's
  views only clear. Outside this repo, geass-3d's mech redrew its void3d scene after a WebGL2
  restart in headless Chrome (2026-10-20, void `b464abd` with the live runtime added by hand).

- A live DPI change. This box has one monitor at 96 DPI. The scale path is covered only by
  `twoViews` at 1.25 and 1.5.
- iOS (`bridgeIos.m`, `ios/VoidView.m`): it has not been built, because this box cannot build
  for iOS. The drawable size is now set by Void from the view's pixel size, and `dpiScale()`
  returns the view's `contentScaleFactor` where it used to return 1.0.
- Android on a device. `dpiScale()` stays at 1.0 there, because `voidJni.c` passes 1.0 and the
  Kotlin side does not send the density yet.
