# Void

A thin cross-platform GPU layer, written in [MetaScript](https://github.com/metascriptlang) on its own WebGPU-shaped layer, with each backend ported from [sokol](https://github.com/floooh/sokol).

Write rendering code once, run it on desktop, mobile and the browser — including browsers without WebGPU.

> **Status: early, internal.** Void is built alongside its own use cases, and the API still moves without notice. The Android shell and `void3d` are the newest and roughest parts. Read it, don't depend on it.

## What it is, and isn't

Void is the narrow waist between your code and the GPU: buffers, pipelines, passes, a window and a frame loop. It is **not** a game engine — no scene graph, ECS, physics, asset pipeline or editor. Those belong in layers above, pulled in per use case.

`void2d` is one such layer, shipped here: a quad batcher with a `Node2D` tree and text, drawing identical pixels on every backend. `void3d` (camera, mesh, fixed pipelines) is a spike, to be rewritten.

## Targets

| Platform | Backend |
| --- | --- |
| macOS, iOS | Metal |
| Windows | D3D12; GL core or Vulkan when asked |
| Linux | GL; Vulkan when asked |
| Android | GLES3; Vulkan when asked |
| Browser | WebGPU, plus a WebGL2 build for older browsers |

The backend is chosen at compile time, so the web ships two wasm artifacts and a loader that feature-detects `navigator.gpu`. The floor is GLES3 / WebGL2 — roughly 97-98% of browsers.

## Layout

```
src/webgpu/     the WebGPU-shaped device, one directory per backend
src/gpu/        the door: the calls void2d and void3d make
src/host/       per-platform host: window, frame loop, embedding
src/platform/   window core ported from sokol_app
src/void2d/     2D layer — batcher, Node2D tree, text
src/void3d/     3D layer — camera, mesh, fixed pipelines
src/examples/   thin entries: voidRun(w, h, init, frame)
android/        Kotlin shell — sample app and live wallpaper
```

## Build

Needs `msc`, the MetaScript compiler.

```sh
msc build src/examples/main2d.ms   # native
scripts/build-web.sh                    # both web backends → web/wgpu/, web/gl/
scripts/build-android.sh                # arm64 .so for android/; ENTRY= picks the demo
```

## Docs

[GPU layer](docs/GPU.md) · [void2d](docs/VOID2D.md) · [void3d](docs/VOID3D.md) · [shaders](docs/SHADER.md) · [C interop](docs/CINTEROP.md)

## License

MIT
