# GPU — Void's own WebGPU-shaped layer, replacing sokol (branch `wt/gpu-ms`)

This branch replaces everything Void takes from sokol (`sokol_gfx`, `sokol_app`, `sokol_glue`,
`sokol_time`, and the `-f sokol` output of sokol-shdc) with a GPU layer written in MetaScript.
sokol at pin `2e75443d` stays the reference: every backend body is a port of the matching
`_sg_<backend>_*` function, and a difference from it is written down here with its reason.
The branch is an experiment kept off `main` until sokol is fully replaced; main stays on sokol
(`docs/SOKOL.md`).

## What the author writes

The surface reads like WebGPU, with TypeGPU's names where Void has the concept
(`docs/VOCABULARY.md`, GPU layer row):

```ts
const buffer = device.createBuffer({ size: 4096, usage: GPUBufferUsage.VERTEX | GPUBufferUsage.COPY_DST });
device.queue.writeBuffer(buffer, 0, vertices);
const encoder = device.createCommandEncoder();
const pass = encoder.beginRenderPass({ colorAttachments: [{ view, loadOp: "clear", storeOp: "store", clearValue }] });
pass.setPipeline(pipeline);
pass.setVertexBuffer(0, buffer, 0);
pass.setBindGroup(0, uniforms, offsets);
pass.draw(6, count, 0, 0);
pass.end();
device.queue.submit(encoder.finish());
```

The inventory of sokol uses was the first scope. The end-game adds the WebGPU calls a Void
caller needs and sokol refuses, listed under "Control sokol refuses" below with the caller that
uses each; a call with no caller is listed there too and is a backend-coverage item, not a use.

## Why this shape

- **Backend chosen at compile time, the way sokol does it.** sokol's public call is one
  function whose body picks the backend with `#if` (`_sg_create_buffer`,
  `sokol_gfx.h:23373`: `_SOKOL_ANY_GL` → `_sg_gl_create_buffer`, `SOKOL_METAL`, `SOKOL_D3D11`,
  `SOKOL_WGPU`). Here the facade's body is a `when` over the target and `-d:` defines, and
  each backend lives in its own module. Measured 2026-10-22 (msc 0.3.4, BUILD `afcd22f19`):
  `when (x) { import … } else { import … }` at module level imports only the chosen module
  (3 modules built, not 4), and `-d:name` sets `name` for `when`.
- **No runtime interface.** The C backend has no vtables: an interface with closure fields
  dispatches through an `msClosure` call, and class override dispatch is an if-chain per
  method whose dispatcher ignores the calling convention of struct returns and `Vec` params
  (probe repros in the compiler inbox). A GPU call happens thousands of times per frame, so the
  dispatch costs nothing only when it is decided at compile time.
- **Handles and descriptors are values.** A `GPUBuffer` is a struct holding a pool id, as
  sokol's `sg_buffer` is; a descriptor is a struct literal. A struct over 24 bytes passes as
  `const T*`, so a large descriptor costs a pointer. An interface or class would put each one
  on the heap under DRC.
- **Fields left out of a descriptor are WebGPU's defaults.** A struct literal zero-fills an
  omitted field (measured: `int` 0; a string-literal-union field is `""` on C and `undefined`
  on JS). So a backend reads `""`/`undefined`/0 as WebGPU's default for that member, and any
  other unknown value is an error naming the member. Struct fields cannot be written `x?: T`
  (does not parse); a nullable field is `x: T | null`.
- **String enums cost a compare.** `"clear" | "load"` lowers to `msString`, and a `match` on it
  is a string compare (emitted C, 2026-10-22). Descriptors are built at creation time, so this
  is paid once; a per-draw string (`setIndexBuffer`'s format) is the one to measure if a
  profile ever shows it.
- **Native backends run pass commands immediately, as sokol does.** WebGPU records commands
  and runs them at `submit`, and orders `queue.writeBuffer` before the commands it submits.
  Two rules keep the two orders drawing the same frame, so D3D12, GL and Metal take each call in
  the order it comes (D3D12 records a write's copy into the command list between the draws around
  it) and only the WebGPU backends reorder: each buffer region is written once per frame,
  in rising offsets, and a `writeBuffer` after a command of the frame read the buffer stops,
  unless the buffer is transient (`validate.ms` `markBufferRead`).
- **Two kinds of buffer.** A buffer keeps every byte no write replaced, as WebGPU says, on every
  backend. `GPUBufferDescriptor.transient` is sokol's `usage.write_transient`
  (`sokol_gfx.h:310-330`): its bytes last one frame, so the frame's first write moves it to a
  fresh copy and nothing is kept; each write of the frame goes to a fresh range, also after a
  draw read an earlier one, and a draw that reads one before the frame wrote it stops. The door's
  uniform ring, its append buffers (`makeTransientBuffer`) and void2d's frame vertex buffer are
  transient. Before 2026-10-30 every `COPY_DST` buffer behaved as transient on Metal, GL and
  D3D11, so a partial write lost the bytes around it there and kept them on Vulkan and WebGPU
  (`webgpuMetalCheck` "a later frame's first writeBuffer of a range keeps the bytes around it").

## Uniforms and bind groups

WebGPU's shape is kept: uniforms live in a uniform buffer, reached through bind group 0 with a
dynamic offset per block; textures and samplers are bind group 1. That is sokol's own WebGPU
layout (`_sg_wgpu` uniform system, `sokol_gfx.h:18387`; group 0 uniforms, group 1 views and
samplers, `:7263`). Each backend maps it with sokol's mechanism for that backend:

| backend | uniform buffer | at draw | sokol anchor |
|---|---|---|---|
| WebGPU | real buffer, 256-aligned offsets | `setBindGroup` with dynamic offsets | 18387, 19882 |
| Metal | real buffer, 256 macOS / 16 iOS alignment | `setVertexBufferOffset` | 16958, 17557 |
| D3D12 | real buffer, 256-aligned offsets | `SetGraphicsRootConstantBufferView` at the block's address, up to 8 root views | none: sokol has no D3D12 |
| GL | CPU shadow only | `glUniform4fv` of the flattened FLOAT4 array | 12687 |

A binding number reaches a register through the shader module's reflection, which shdc
already emits per language (`hlsl_register_b/t/s_n`, `msl_buffer/texture/sampler_n`,
`wgsl_group0/1_binding_n`, GLSL names).

Per-draw texture bindings (glyph pages, render targets) become bind groups through a cache
keyed by their contents, which is how sokol's WebGPU backend meets the same need
(`_sg_wgpu_bindgroups_cache`, `sokol_gfx.h:18462-18763`). On GL and Metal a bind group is its
slot list and costs no driver object; on D3D12 its descriptors are copied into the shader-visible
heap once per submit that uses it ("D3D12" below).

## Shaders

Void's own printers write each language from the shader IR (`src/shader/CLAUDE.md`), with the
reflection `sokol-shdc` used to give, which `scripts/regen-shaders.sh --oracle-shdc` still compares.
The generated table is Void's `GPUShaderModule` descriptor, so nothing includes `sokol_gfx.h`. D3D12 compiles HLSL
source at load with `D3DCompile`, as sokol's D3D11 backend does (`sokol_gfx.h:14127`, `:14143`), only for a
program built without fxc: a stage with precompiled DXBC skips it (`docs/SHADER-IR.md` "A program
the app builds").

## Window, surface and time

The device and the per-frame target were already Void's on every platform except two:
`sokol_app` drove the Windows window (`SOKOL_NOAPI`, `docs/SOKOL.md`) and the web window path
(with `sokol_glue`). The Windows window is ported from `sokol_app.h` (Win32 `:8635-10514`) into
`src/platform/win32/`, keeping `sapp_event`'s fields and ordinals in `src/platform/appEvent.h`
because `src/host/window.ms` `AppEventType` mirrors them. The frame clock is
`src/platform/clock.h`, sokol_time's four readings (`QueryPerformanceCounter`,
`mach_absolute_time`, `emscripten_get_now`, `clock_gettime`) behind one function. The web window
is ported from the emscripten backend (`:7466-8350`, the WebGPU device and surface `:3909-4366`)
into `src/platform/web/`: it delivers `VoidAppEvent`s itself, makes the WebGPU device and surface
or the WebGL2 context, and gives the door its swapchain views (WebGL2 draws framebuffer 0).

The screen pass discards its samples once resolved, on every backend that resolves them itself, because each
screen pass starts from a clear; Metal and Vulkan then write back 1x where they wrote 5x. In a browser `destroy`
destroys the object after the submit that may name it (`src/webgpu/wgpu/queue.ms`): releasing the last
reference frees nothing until the page collects its garbage, so a page resized five times held six sets of screen
attachments (`tests/integration/pageMemory.ms`, 2026-12-27).

## The door on this layer

The render layers above keep the door's contract (`src/gpu/door.h`, `door.ms`): typed pipeline and
pass descriptors, a flat bindings descriptor, `uint32` ids, programs and layouts registered by index. `src/gpu/doorGpu.ms` carries that
contract onto the WebGPU-shaped API, adding the two things WebGPU leaves to its caller and
sokol's WebGPU backend does for it:

- **Uniforms** go to one uniform buffer at 256-aligned offsets, rewound at commit, and
  reach the shader through the pipeline's group 0 with one dynamic offset per block (sokol's
  uniform system, `_sg_wgpu_uniform_system_*`, `sokol_gfx.h:18387`). sokol sizes it once
  (`sg_desc.uniform_buffer_size`, 4 MiB); Void starts it at 64 KiB and doubles it when a frame
  fills it (`growUniformRing` in `src/gpu/doorGpu/uniforms.ms`), because its three frame copies of 4 MiB
  cost 1.3 to 2.6 ms before the first present on D3D12 (`docs/GPU-MS.md`, the creation-cost table
  of 2026-11-12). A block applied before a growth stays in the old buffer until the frame's
  submit, and a draw whose blocks sit in both binds a group made for that frame.
- **Textures and samplers** of a draw become a group 1 bind group looked up in a cache keyed
  by the pipeline and the bound ids (`doorGpu/bindGroups.ms` `cacheGroup`). Keys of one hash live side by side
  and a full cache gives up the group used longest ago, bgfx's `StateCacheLru` (`renderer.h:578-600`
  @0d1856c). sokol's cache keeps one key a bucket and replaces it (`:18754`, `:18868-18925`), which
  the door did until 2026-12-22: with 1024 buckets, 100 live keys then remade about 8 groups every
  frame and 200 keys about 31 (a model of `keyHash` on void3d-shaped keys; sokol's own hash gives 10
  and 37), and bind groups made in the draw took 3% of the main thread of an UnderRealm duel on a
  Mali-G615 (simpleperf, 2026-12-21).
- **Compressed images** (`makeBlockImage`, `src/gpu/texture.ms` `uploadBlocks`) are uploaded as they
  were baked: Void neither encodes nor decodes blocks at run time. A device has BC, or ETC2 with
  ASTC, seldom all three, so an asset ships a file for each family, as Godot does
  (`resource_importer_texture.cpp:959-992`), and picks by `Feature`. D3D12 reads BC only. The formats
  are linear: an sRGB image is decoded in the shader, as Void's RGBA8 ones are. `writeTexture` is the
  one call that takes a compressed format; copies from or to another buffer or texture stop by name,
  because nothing calls them. The pins draw one solid block of each format and read its colour back:
  `src/test/compressedTextureCheck.ms` on Metal, Vulkan and D3D12, `tests/integration/blockFrame.ms`
  on WebGL2 and WebGPU.
- **A pipeline that draws depth alone keeps its fragment stage** on WebGPU as on every other backend: a
  caster that is cut out or dissolves casts only what it keeps. sokol leaves the stage out when a
  pipeline has no colour target (`:19608-19613`), and Void did until 2026-12-25, so in a browser with
  WebGPU a cut-out card cast its whole quad. Bevy keeps it for a material that may discard
  (`bevy_pbr/src/prepass/mod.rs:626` @451aa55b1). The pin is `tests/integration/pbrEffects.ms` on WebGPU.
  What the stage costs a solid caster, which discards nothing, is not measured on any backend.
- **Frame statistics** (draws, pipelines, passes, uploaded bytes) are counted through a frame and
  handed over at commit, sokol's `prev_frame` (`_sg_update_stats`); `src/void2d/frameClock.ms`
  reads them through `doorFrameStat`.

C reaches the door through `@exportName` functions, whose prototypes are `door.h`, so no C
includes `sokol_gfx.h`. Programs register with a function from index to
`GPUShaderModuleDescriptor` (`doorRegisterPrograms`), which void3d's generated
`gpu3dShaderModule` is.

## Control sokol refuses

Each row is a WebGPU-shaped call Void uses where `deps/sokol/sokol_gfx.h` refuses or lacks it
(lines are in the vendored header). The pin is the check file's test title: `D3D12` is
`src/test/webgpuD3d12Check.ms` (WARP), `GL` is `src/test/webgpuGlCheck.ms`, `Metal` is
`src/test/webgpuMetalCheck.ms`, `Vulkan` is `src/test/webgpuVulkanCheck.ms`.

| call | sokol | caller | pin |
|---|---|---|---|
| `queue.writeTexture` with `origin` and a sub-rect `size` | `sg_update_image` takes whole mips: `VALIDATE_IMAGEDATA_DATA_SIZE` `:24035` through `_sg_validate_update_image` `:25492`; the D3D11 path maps and rewrites every mip `:15249` | glyph page dirty rect: `batcher.c` `doorUpdateTextureRect` → `doorGpu.ms` `doorUpdateTextureRect` | D3D12 "a 3x2 writeTexture at 2,1 from a data offset fills that rectangle…"; GL "a partial writeTexture changes only its sub-rect…"; Metal "writeTexture writes a sub-rectangle in place over a whole write of the same frame…" |
| `queue.writeBuffer(buffer, offset)` beside other writes in a frame | `sg_update_buffer` writes from 0 once per frame `:25468`, and refuses an append in the same frame `:25487` | `doorGpu.ms` `doorAppendBuffer`, the uniform ring in `doorApplyUniformsOf` | D3D12 "two writes of 300 and 40 bytes at offsets 20 and 400 copy back through one upload page"; GL and Metal "an indexed uint16 quad draws from a vertex buffer written twice in one frame" |
| `copyTextureToBuffer` + `mapAsync`/`getMappedRange`: GPU→CPU readback | no readback or copy function; `readback`, `ReadPixels`, `CopyResource`, `CopySubresourceRegion` and `D3D11_MAP_READ` have no match | `doorGpu.ms` `readTexture` behind `doorReadScreen`: `tests/capture/capture.c`, `tests/capture3d/capture3d.c` | D3D12, GL and Vulkan "a writeTexture sub-rect reads back through copyTextureToBuffer…"; GL "a cleared render target copies to a buffer…"; D3D12 "a pass that clears an rgba8 target reads back the clear colour", "the door reads a cleared bgra8 target back as RGBA…" |
| `setBindGroup(group, bindGroup, dynamicOffsets)` on a uniform ring | `sg_apply_uniforms` copies the block into the shader's own constant buffer on every call `:15170` | `doorGpu.ms` `doorApplyUniformsOf` | D3D12 "two draws with group 0 at dynamic offsets 0 and 256 take two colours"; D3D12 and Metal "a bind group entry offset selects the second uniform block"; GL, Metal and Vulkan "a … triangle takes its colour from the uniform block at the dynamic offset" |
| a bind the backend already holds is not issued again; on D3D12 a group already copied for this submit is not copied again; `bindStats()` counts native binds | `_sg_d3d11_apply_bindings` clears its bind cache and re-issues all `:15035-15053`; sokol has no D3D12 | `doorGpu.ms` `doorApplyBindings`, every draw | D3D12 "a resource group bound again in one frame copies no descriptors…"; GL and Metal "a bind that did not change issues no native call…" |

A bind skip saves time and adds no capability; it is here because the end-game's performance
clause reads it. `bindStats()` has no reader but the check files.

Not a control: `setVertexBuffer`/`setIndexBuffer` offsets (sokol has `vertex_buffer_offsets`
`:3309`, `index_buffer_offset` `:3311`). The rule that bytes written this frame are not written
again is sokol's once-per-frame rule enforced as a stop (`:25468`), kept because Metal and WebGPU
need it; the stop ends the process, so no test pins it.

### No caller yet

These exist and are pinned, and nothing in `src/` outside the backends and the check files calls
them. A caller that arrives gets a row above.

| call | sokol | pin |
|---|---|---|
| `depthSlice` of a colour attachment on a 3D texture | slice must be 0 on a 3D image `:24734` | D3D12 "a colour attachment with depthSlice 2 clears that slice of a 3d texture alone" |
| copy of a depth texture, and of the swapchain texture, to a buffer | no copy (see readback) | D3D12 "a depth16unorm texture round-trips a buffer copy…", "the swapchain texture copies out of a composition back buffer…" |
| `copyBufferToBuffer`, `copyBufferToTexture`, `copyTextureToTexture`, `writeMappedRange` | no copy | GL and Vulkan "a buffer range copies to a MAP_READ buffer…", "a MAP_WRITE buffer filled through a mapped range…", "a buffer region at an offset…"; D3D12, GL and Vulkan "copyTextureToTexture copies mip 1…"; D3D12 "a MAP_WRITE buffer filled through writeMappedRange copies to a MAP_READ buffer", "copyBufferToTexture from offsets 4 and 504…" |
| `dispatchWorkgroupsIndirect` | `sg_dispatch` `:27469` only; `indirect` has no match | D3D12, GL and Metal "a compute pass doubles a storage buffer, directly and through an indirect dispatch" |
| `drawIndexedIndirect`, `multiDrawIndexedIndirect`, `doorDrawIndirect` | `indirect` has no match | D3D12, Vulkan and Metal "two indexed indirect records in one call honour firstIndex, baseVertex and firstInstance" |
| timestamp writes, occlusion queries, `resolveQuerySet` | `timestamp`, `occlusion` have no match | D3D12 and GL "two timestamps around a render pass…"; D3D12, GL and Metal "an occlusion query counts samples…" |
| `doorReadTexture` (any texture, door level) | no readback | D3D12 "the door reads a cleared bgra8 target back as RGBA…" |
| `GPUBuffer.mapState`, `doorStartRead`/`doorFinishRead`: a readback nobody waits for, the only kind a browser's WebGPU has | no readback | `doorUniformCheck` compares its bytes with the waiting read's on D3D12 and Metal; `scripts/webViews.mjs` "first view reads a rgba8 target back" on wasm and JS, WebGPU and WebGL2 |

## Native calls

A backend's logic (state caches, descriptor translation, the sokol mechanism) is MetaScript.
The driver call goes through a thin C file, one function per driver method, because COM and
Objective-C methods cannot be called from MetaScript directly (measured 2026-10-22: a COM
vtable call emits an `msClosure` call; importing `d3d11.h` by absolute path makes `msc check`
exit 127 with no message). The pattern: a `.h` with opaque typedefs and plain prototypes, a
`.c` with `#define COBJMACROS` and `#include <d3d12.h>` (`d3d12/dx12.c`), and
`import {…} from "./x.h"` in the backend module. Metal follows it with a `.m`.

## Metal

`src/webgpu/metal/` ports `_sg_mtl_*`. Where it differs from sokol, the reason is Void's:

- **Two copies of a writable resource, until a GPU copy writes it.** A transient buffer, a
  `writeBuffer` from offset 0 over every byte the buffer ever held, and a whole single-subresource
  texture write move to the other copy at the frame's first CPU write, so the frame in flight
  keeps reading the old one (sokol's `num_slots`, `_sg_mtl_update_buffer`). Any other first
  `writeBuffer` of a frame keeps the bytes around it: a staging buffer and a blit on an upload
  command buffer that commits ahead of the frame's own, as Dawn (`Buffer.cpp:1192`, commit
  `465f8e5`) and wgpu's `PendingWrites` (`wgpu-core/src/device/queue.rs:482`, `4fb3cca`) order
  queue writes. A resource that a GPU copy has written, a mappable buffer, and an
  attachment texture keep one live copy: a CPU write to them is a staging buffer and a blit in the
  frame's command buffer, ordered behind the frame's earlier reads. Inside a pass no blit can be
  encoded, so there a texture no GPU work has used yet is written by the CPU and any other stops.
  A `writeTexture` that is not a whole single-subresource texture, or a second one in a frame,
  takes the same blit path; a whole write of a mipped, array or 3d texture is a sub-rectangle write
  of its subresource. A second `writeBuffer` over bytes the frame already wrote stops, as before.
- **Staging memory is kept from frame to frame.** A write that blits goes through a page of
  `metal/staging.ms`: the smallest free one the frame may write, none over twice the write unless it is
  the least size, 64 KB. A page is free again once the GPU is done with the frame that wrote it, and is
  released after three frames without a write, so a load's staging leaves with the load. A new buffer for
  each write, as wgpu makes, costs the zeroed pages of it: 0.5 ms for 1.5 MB against 0.07 (2026-12-27, a
  loaded M-series Mac). Dawn keeps rings of 4 MB (`DynamicUploader.cpp:43`, `da6952f30`); a ring counts whole
  toward the app's memory once the GPU has read any of it, so an app that writes little would pay for all.
- **A readback never waits behind an open command buffer.** `mapAsync` waits for the last
  committed command buffer, and stops by name when the buffer's copy is still in the frame's
  uncommitted one: Metal runs a queue in order, so waiting would deadlock.
- **CPU writes wait on the frame semaphore.** Two frames in flight; the command buffer begins at
  the frame's first write or pass and waits for the oldest frame there, as sokol waits in
  `_sg_mtl_begin_pass`.
- **Frames with a drawable run in turn.** Before its first pass into the drawable a frame waits on an
  `MTLSharedEvent` for the last frame that had one, signalled at that frame's end, as wgpu-hal can chain its
  submits (`metal/mod.rs:495`). sokol lets them overlap: each has a drawable of its own, so nothing orders
  them, and the window server, which composes in the gaps, shows them in bursts. 100k sprites kept to a
  120 Hz display (m1m, 2026-12-25), the gaps between shown frames at half, 90% and 99%: 8.3, 50 and 63 to
  75 ms overlapping, 20.8, 29 and 33 in turn; nothing changes while the GPU has time to spare. Passes into
  textures do not wait: with the GPU full, frames in turn take 1.08x as long on pixels alone and 1.36x on
  3M small triangles under 60 layers. void3d draws its scene into a texture and only the copy waits:
  100k lights take 10.7 to 11.0 ms a frame in turn and 10.9 to 11.4 without (m1m, 2026-12-25). A command
  buffer that errors never signals, so its completion handler does, and the next frame runs.
- **Command buffers retain their references** (`[queue commandBuffer]`, where sokol takes
  `commandBufferWithUnretainedReferences`), so `destroy*` releases the object at once and needs
  no deferred-release queue keyed on the frame.
- **The drawable comes from the window.** The bridge hands it over with `mtlSetDrawable` when it
  acquires; the pass that renders to the swapchain presents it at `endPass`.
- **Uniform offsets are 256-aligned on iOS too** (sokol: 16), because the door hands every
  backend 256-aligned offsets. It costs uniform-buffer space only.
- **Compute and storage run on the frame's command buffer.** A compute pass, a render pass and a
  blit share it, so Metal orders them by the resources they touch. Inside a compute pass the encoder is
  concurrent, and a dispatch waits for the ones before it only when it reads what one wrote or writes
  what one touched (`waitForEarlier`; `webgpuMetalCheck` goes red without it). A compute module takes MSL
  (`computeCode`) and its `workgroupSize`; the shader arc prints both (`main0`), and a pin runs
  such a program on the GPU. A compute stage reads uniform blocks from group 0 as a render stage
  does, through `setBindGroup(0, group, offsets)`, and the pass stops on a missing group or an
  offset past the buffer. Storage bindings are never clamped to the device's range, and a
  storage range's offset is a multiple of 32.
- **A stage loads from metallib bytes when the descriptor has them, else compiles its MSL.**
  `createShaderModule` takes `vertexBytecode`, `fragmentBytecode` and `computeBytecode` through
  `newLibraryWithData` (sokol `_sg_mtl_library_from_bytecode`, `sokol_gfx.h:16565`), and
  `tools/irPrograms.ms` fills them for `metal_macos` (MSL 2.4, macOS 12) and `metal_ios` (MSL 2.4,
  iOS 15) from `src/shader/metallib/`, as it does DXBC. A cold Metal cache spends 160-240 ms per
  module on source and 0.03 ms on a metallib. The iOS simulator takes no bytecode: an iphoneos
  metallib loads there but its pipelines fail, so a stage with no source stops by name.
- **Timestamps need `MTLCounterSamplingPointAtStageBoundary` and are refused on Intel.** A render
  pass writes them; `timestampWrites` on a compute pass stops by name, because on an Apple GPU the
  compute sample is not written before a resolve that follows it in the same command buffer
  (a second dispatch after the pass makes it appear).

On the Apple GPU the goldens differ from the D3D11 set by up to 4 levels on text, filter and
shadow rows; a sokol Metal build of the merge base captured the same 58 rows byte-identical to
this backend (2026-10-22), so the difference is the GPU, not the port.

The JS target calls `navigator.gpu` through `extern class` declarations in a `.jms` file. A
`Vec<float32>` is a plain JS Array there and only a fixed `float32[N]` is a `Float32Array`, so
`writeBuffer` copies a growable array into a typed array on JS.

## D3D12

`src/webgpu/d3d12/` replaced `d3d11/` on Windows in main `6fa8e13e` (2026-11-08, `docs/GPU-MS.md`).
Its gold standard is Heaps `h3d/impl/DX12Driver.hx` at `b9aa6dcb` together with its C layer,
hashlink `libs/directx/dx12.cpp` at `d7c31e6`. Dawn `native/d3d12` at `1716e88` covers what the
WebGPU facade asks for and Heaps' API never needed. The file split follows `vulkan/`: `frame`,
`tracker`, `descriptor`, `resources`, `pipeline`, `pass`, `conv`, `surface` and `window` .ms
files over a thin `dx12.c`, where every call returns an `int32` status and native objects come
back as `uint64` out-params. Heaps uses committed resources everywhere (`DX12Driver.hx:2245-2259`,
`:2554`); `memory.ms` is the part taken from Dawn instead (below, "Buffers and textures up to 4 MB").

What it takes from Heaps:
- **Frames.** Two frames in flight, each with its own command allocator. One fence carries a
  serial per submit, and a resource destroyed during a frame is released once that frame's
  serial completes (Heaps' `toRelease`, `:306-344`, `:1117-1176`, `:3639-3653`).
- **Resource states.** Each resource has a state and a target state. A transition is queued
  and only issued, as one batch, before the next clear, draw, copy or dispatch (`:1354-1431`);
  a dispatch that binds what an earlier one wrote queues a UAV barrier the same way (`:3693-3701`).
- **Descriptors.** Persistent views and samplers live in CPU heaps (a block free list, samplers
  deduplicated, `:531-571`, `:2909-2921`). A bind group's descriptors are copied into the
  shader-visible heaps once per submit that uses the group (`:3592-3637`, `:2770-2773`).
- **Uploads and readback.** Upload pages are 256-aligned and reset after the frame's fence
  (`:182-304`). A transient buffer that no shader writes and no copy targets lives in an
  upload heap with one copy per frame slot, so `writeBuffer` is a memcpy and a draw reads it in
  place, with no copy or barrier inside the pass (`:235-304`, `:2963-2976`); a copy into it stops,
  as on D3D11. Textures are written through `GetCopyableFootprints` (`:2685-2707`). Readback
  uses a READBACK resource and a wait (`:1693-1742`).
- **Swapchain.** `CreateSwapChainForHwnd` on the direct queue, FLIP_DISCARD with tearing
  allowed (`dx12.cpp:518-539`). Resize waits for the GPU, releases the back buffers and calls
  `ResizeBuffers` (`:1230-1296`).

Where it differs from Heaps, and why:
- **The frame slot is not the back-buffer index** (Heaps `:1119`). Void submits without a
  window (tests, `mapAsync`) and to several surfaces, so frames go round a serial ring, as in
  `vulkan/frame.ms` and Dawn's allocator pool (`QueueD3D12.cpp:232-276`).
- **One shader-visible heap of each kind for the device, handed out as a ring by submit serial**
  (`VisibleHeap`, `allocate`, `reclaim`, `switchVisible` in `d3d12/descriptor/visibleHeap.ms`), as Dawn
  `da6952f30` does: `ShaderVisibleDescriptorAllocatorD3D12.cpp` (`AllocateGPUDescriptors`,
  `AllocateAndSwitchShaderVisibleHeap`, `IsAllocationStillValid`), `RingBufferAllocator.cpp`
  (`Allocate`, `Deallocate`) and `BindGroupStateTracker::Apply` in `CommandBufferD3D12.cpp`. Heaps
  keeps scratch heaps per frame (`:147-180`); a pair made at each frame slot's first bind cost 1.3
  to 2.0 ms in each of the first three frames (GPU-MS.md, 2026-11-12). The two heaps are made with
  the device at Dawn's sizes (4096 views, 256 samplers). A range belongs to the submit that copied
  it and is free once that serial completes. A full heap is replaced by one twice its size, up to
  D3D12's limits (1,000,000 views at tier 1, 2048 samplers); at the limit full heaps wait in a pool
  and the oldest is taken back once its serial completes. Two parts of Dawn are not ported: its
  `SamplerHeapCache` (groups with the same samplers share one sampler table; here each group
  copies its own, so many groups in a frame grow the sampler heap sooner), and its residency
  manager.
- **Buffers and textures up to 4 MB are placed in shared 4 MB heaps** (`allocateBuffer`,
  `allocateTexture`, `releaseAfterUse`, `reclaimMemory` in `d3d12/memory.ms`), the policy of Dawn
  `da6952f30` `ResourceAllocatorManagerD3D12.cpp` (`AllocateMemory`, `CreatePlacedResource`,
  `DeallocateMemory`, `Tick`, `kMinHeapSize`) with `PooledResourceMemoryAllocator.cpp`: a larger
  resource is committed, a destroyed resource's range is free once the serial of the frame that
  could still read it completes, and an emptied heap is kept for the next resource until the device
  closes. Buffers and textures take separate heaps, as Dawn's resource heap tier 1 kinds do
  (`GetResourceHeapKind` in `BufferD3D12.cpp` and `TextureD3D12.cpp`). Three differences:
  - The ranges inside a heap come from the offset allocator the Vulkan backend already has
    (`vulkan/memory/offsetAllocator.ms`), not a port of Dawn's `BuddyAllocator.cpp`, so a size
    is rounded to D3D12's 64 KB placement alignment and not to a power of two.
  - Dawn tracks which bytes of a resource were written and clears the rest at first use
    (`EnsureSubresourceContentInitialized` and `ClearTexture` in `TextureD3D12.cpp`). Void has no
    such tracking and relied on a committed resource arriving zeroed, so a resource placed on a
    range that an earlier one used is written with zeros when it is created (`zeroBuffer`, and
    `zeroTexture` for every mip, layer and slice from one zeroed upload of the largest mip, as
    `ClearTexture` copies); a range never handed out is still the zeroed heap D3D12 made.
  - Only textures that are neither render targets nor depth targets are placed, in heaps made with
    `ALLOW_ONLY_NON_RT_DS_TEXTURES` (Dawn's `Default_OnlyNonRenderableOrDepthTextures`), and only
    single-sampled color ones at D3D12's default 64 KB alignment; Dawn's 4 KB small-resource
    alignment is not tried, so a small texture takes 64 KB of its heap. A placed render target must
    be cleared, discarded or copied over before its first use, so render targets, depth textures
    and multisampled ones stay committed, and MAP_READ and MAP_WRITE buffers too. Dawn's
    residency manager is not ported.
- **Group 0 is root CBVs.** Uniform blocks bind as up to 8 root constant buffer views,
  addressed by buffer address plus dynamic offset (Dawn, `PipelineLayoutD3D12.cpp:61-64`,
  `CommandBufferD3D12.cpp:631-641`). Heaps copies its uniforms into root constants on every
  draw (`:1885-1906`, `:2955-3027`), because its shaders get their constants from the CPU. A
  WebGPU uniform block is a GPU buffer at a dynamic offset, which root constants cannot carry
  without a CPU copy. Group 1 uses Heaps' per-stage tables (SRV/UAV and samplers, `:1984-2036`),
  because HLSL view registers are counted per stage (`shader/layout.ms:329-370`).
- **Feature level 11_0** (Dawn, `BackendD3D12.cpp:86`), not Heaps' 12_0 (`dx12.cpp:434`).
  Heaps needs 12_0 for DXIL at shader model 6; Void keeps DXBC from fxc, and the backend must
  run on the D3D11 backend's hardware floor (`host/bridgeWin.c:283`).
- **A PC without a GPU draws on WARP,** Windows' own CPU renderer, and the app says nothing for it:
  `dx12DeviceCreate` takes `IDXGIFactory4::EnumWarpAdapter` once no hardware adapter opens a device, as
  Diligent (`EngineFactoryD3D12.cpp:393`), bgfx's D3D11 backend (`renderer_d3d11.cpp:1076`) and Ion's
  window do. Heaps skips software adapters (`dx12.cpp:423-428`) and The Forge stops. The checks ask for
  WARP by name. It writes one line to stderr, and an app asks `onFallbackAdapter()` to leave out what
  costs too much there; GPU particles do so by themselves. A device lost for good is rebuilt the same way.
  Cards of void2d (`tests/cpu/frameTime.ms`'s scenes, off screen with the read back, d87's i7-8700K, 2027-01-01):
  3.4 to 5.0 ms a frame at 416x496 and 15 to 21 at 1280x720, against 4.9 to 14.3 and 20 to 69 for a
  `-d:voidCpu` build, over six to seven threads where that build takes one. A PC with a GPU pays nothing:
  `main2d --release` is the same 2,906,112 bytes, and WARP is asked for only after the last adapter refused.
- **The software flag alone does not tell WARP.** Where no display driver works, Windows lists the Basic
  Render Driver a second time as the display's own adapter, without the flag (Microsoft, "DXGI
  overview"; wgpu skips it too, `auxil/dxgi/factory.rs:34`), and Void once took it for a GPU. Vendor 0x1414
  with device 0x8C names it (`dx12RunsOnCpu`). `EnumWarpAdapter` gives the render-only one, which
  Microsoft recommends and which is never lost when a driver is installed.
- **A buffer's state decays to COMMON after a submit** (Dawn, `BufferD3D12.cpp:361-436`). Heaps
  keeps the recorded state across `ExecuteCommandLists`. Once a promoted resource has decayed, a
  barrier issued from that recorded state names the wrong before-state.
- **PSOs are built at `createRenderPipeline`.** A WebGPU pipeline already names its formats,
  layout and blend (Dawn, `RenderPipelineD3D12.cpp:414`), so Heaps' lazy pipeline cache
  (`:3326-3451`) is not needed.
- **From Dawn, because Heaps has none of it:** MSAA resolve, a copy splitter for buffer
  offsets that are not 512-aligned (`TextureCopySplitter.cpp`; Void only asks for a texel
  multiple), MAP_READ and MAP_WRITE buffers on READBACK and UPLOAD heaps, occlusion queries,
  and `DEVICE_REMOVED` reported as device loss along with its reason
  (`DeviceD3D12.cpp:777-783`).
- `dx12.cpp:886` passes `&data` to `CheckFeatureSupport`, so the caller's buffer is never
  written; the port passes `data`.
- **Device removal.** Heaps treats every failed call as fatal (`dx12.cpp:57`) and Dawn loses the
  device on any `DEVICE_REMOVED`. Void recovers a removal found in two places. The host asks
  `GetDeviceRemovedReason` after the wait for a frame and before the app draws it
  (`windowDeviceRemoved` in `host/bridgeWin.c`), as GPUI's `device_monitor` does before each frame,
  so no frame starts on a dead device. A removal in the middle of a frame is kept by the submit
  that meets it, and the next Present returns the code. Both rebuild through `deviceRemoved` with the
  action from `webgpu/dxgi/removal.ms`, as on D3D11. A creation or a readback that meets the removal
  first, in the rest of the frame it happened in, stops the app by name.
- **Swapchains.** The window chain is Heaps' FLIP_DISCARD; a composition chain (host views)
  keeps D3D11's FLIP_SEQUENTIAL with premultiplied alpha (`voidPlatformSurfaceCreate` in
  `host/bridgeWin.c`). Both have 2 buffers, as Heaps on desktop (`DX12Driver.hx:845`); there is
  no mailbox, which Dawn gives 3 (`d3d/SwapChainD3D.cpp:46-58`). Heaps sets ALLOW_TEARING on
  every chain and on every Present at interval 0 (`dx12.cpp:522`, `:532`, `:1136`); Void sets it
  as Dawn does, only under the immediate mode (`SwapChainD3D.cpp:72-80`, `:296-297`), and only
  when DXGI reports `DXGI_FEATURE_PRESENT_ALLOW_TEARING`.
- **The surface closes before `doorShutdown`.** The backend refuses to shut down with a surface
  open, because a swapchain holds the queue and its back buffers; D3D11's `_cleanup` shut the
  door first.

Where it differs from Dawn, and why:
- **A global UAV barrier, between two dispatches that bind one resource for unordered access**
  (`tracker.ms`), where Dawn issues one per written resource (`BufferD3D12.cpp:389-397`,
  `TextureD3D12.cpp:510-512`) and Heaps one after every dispatch (`:1417-1421`). Dispatches that share
  nothing run side by side; `webgpuD3d12Check` holds three on one buffer to their order.
- **Occlusion queries count samples** (`D3D12_QUERY_TYPE_OCCLUSION`), the contract the D3D11
  backend and its pins hold; Dawn uses `BINARY_OCCLUSION` (`CommandBufferD3D12.cpp:78-84`).
  Heaps has no occlusion query (`:3471-3473`).
- **Timestamps become nanoseconds on the CPU**, with Heaps' formula (`:3524`), after a blocking
  wait; Dawn converts them in a compute pass on the GPU (`QueryHelper.cpp:193`). So
  `resolveQuerySet` submits the encoder's work so far, waits for it, and writes the values into
  the destination through `writeBuffer`, the same ceiling as D3D11's `resolveQuerySet`. The
  upgrade, once a caller resolves every frame, is Dawn's `ResolveQueryData` into the destination
  (`CommandBufferD3D12.cpp:1364`) followed by its conversion pass.

Where it differs from D3D11, and why:
- **A vertex shader that reads a binding visible only to the fragment stage fails PSO creation**,
  where D3D11 reads zero (the second half of "a texture and sampler visible to vertex and
  fragment are bound in both stages" in `test/webgpuD3d11Check.ms`). A root signature table
  exists only for the stages its visibility names, so `webgpuD3d12Check.ms` does not port that
  half.
- **Views, samplers and shader modules carry no native name.** On D3D12 they are descriptors and
  DXBC blobs, not `ID3D12Object`s, so labels reach only buffers, textures, pipelines and query
  heaps.

## Threads and the frame

Void's device is called from one thread, which records native commands as the calls come and submits
and presents itself. Twelve projects were read for where they put that work (2026-11-11; Dawn
`da6952f30`, wgpu `4fb3cca`, Bevy `2bddbdfd7`, bgfx `fddd700`, Filament `0c00399`, Godot `e7cfa29`,
Flutter `b98afb5`, Zed `985bbf4`, O3DE `f3a23b1`, Diligent `2421a07`, The Forge `cd50468`, Heaps
`25f9a88f`, sokol at the pin). They fall into four shapes:

| shape | who | what crosses to the other thread |
|---|---|---|
| one thread records, submits and presents | sokol, Heaps, The Forge, Diligent's immediate context, Dawn native, wgpu, Zed gpui | nothing |
| the whole renderer on its own thread, above the GPU layer | Flutter (raster thread), Bevy (render world) | the scene: Flutter's `LayerTree` through a `Pipeline` of depth 1 or 2 (`shell/common/animator.cc` `Animator` constructor), Bevy's render `SubApp` through two `bounded(1)` channels (`bevy_render/src/pipelined_rendering.rs`) |
| the calling thread encodes a backend-neutral stream, a render thread replays it into native calls, submits and presents | bgfx (`src/bgfx.cpp` `Context::frame`, `Context::renderFrame`), Filament (`backend/include/private/backend/CommandStream.h` `DECL_DRIVER_API`), Godot's separate thread model (experimental, off by default) | the encoded frame; bgfx holds exactly one between two semaphores |
| threads record native lists, the queue's own thread executes and presents | O3DE (`RHI/DX12/Code/Source/RHI/CommandQueue.cpp` `ExecuteWork`) | a closure holding the lists, the fence value and the swapchains to present |

What they agree on, and where Void stands:
- **Neither WebGPU implementation has a thread inside it.** Dawn replays its stream and calls
  `ExecuteCommandLists` on the thread that called `submit` (`native/d3d12/QueueD3D12.cpp`
  `SubmitImpl`, `SubmitPendingCommandsImpl`); wgpu does the same at `finish` and `submit`. Threads are
  added above (Bevy) or around (Chromium's wire). Void's one-thread device is this shape, so the
  direction of the layer stands; a thread is an addition per backend, not a redesign.
- **A handle exists before its object** wherever creation is deferred (bgfx's handle index, Filament's
  `createXS` then `createXR`). Void's handles are pool ids made in `device.ms`, so a deferred backend
  would not change the surface.
- **Destruction waits for a submission serial and a fence** in every project that defers it. Void's
  `retire` and `collect` in `d3d12/frame.ms` are that. Diligent states the rule Void must keep once
  submitting is on another thread: a release is stamped with the next submission number, and the
  fence is signalled atomically with the execute (`GraphicsEngineD3D12/src/CommandQueueD3D12Impl.cpp`
  `Submit`).
- **Resize, readback, wait-idle and shutdown drain first.** Each one flushes what is pending, waits a
  fence, drops the back-buffer references and only then calls `ResizeBuffers` (Dawn
  `d3d/SwapChainD3D.cpp`, wgpu `wgpu-core/src/instance.rs`, O3DE `SwapChain_Windows.cpp`
  `ResizeInternal` after `WaitForIdle`, Diligent `SwapChainD3D12Impl.cpp`).
- **One code path serves threaded and unthreaded runs**: bgfx runs `renderFrame` inline from `swap`
  when `m_singleThreaded`, Filament's `flush` calls `execute` when `UTILS_HAS_THREADING` is 0, Godot's
  `draw` runs `_draw` inline.
- **A frame does not compile.** Flutter and gpui ship compiled shaders and make their fixed pipelines
  at start, Flutter on workers; Dawn's `CreateRenderPipelineAsync`, Godot and Filament compile on a
  worker pool. Void
  makes a PSO at `createRenderPipeline` on the calling thread, inside the first frame that asks,
  unless `askRenderPipeline` came before it and its compile has ended. What that starts differs by backend, and
  `renderPipelineWaits` says when it is done:
  - Vulkan compiles the pipeline into the device's `VkPipelineCache` on a pool thread and drops it, one job at a time
    for what was asked so far, in that order (Filament's one compiler thread,
    `VulkanPipelineCache.cpp:219-232, 346-385` @0c00399); `createRenderPipeline` then hits the cache. What is asked while a
    job runs starts with the next poll or the next frame's end.
  - D3D12 runs the same job and keeps the pipeline, as Dawn's worker does, because D3D12 promises no
    cache: `createRenderPipeline` takes it by the ticket in its descriptor (`asked`).
  - Metal compiles on threads of its own (`newRenderPipelineStateWithDescriptor:completionHandler:`), and the state it answers with
    is kept for the ticket (Dawn `metal/RenderPipelineMTL.mm:481-482` @da6952f30).
  - WebGPU asks the browser (`createRenderPipelineAsync`), at most 4 to 32 at once by the processor count, each that
    ends starting the next, and takes the pipeline by its ticket (PlayCanvas `webgpu-render-pipeline.js:177-188, 601-646` @e8346e7).
  - GL compiles and links without asking for the result where the driver has
    `KHR_parallel_shader_compile`, and finishes the program when a pipeline is made of it (PlayCanvas
    `webgl-shader.js:316-466`); a program that does not link stops the app there and no longer at
    `createShaderModule`. Without the extension it answers 0 and compiles in place.

  void3d's `precompileFrame` is the caller and holds a draw until its pipeline is ready. UnderRealm's
  longest launch frame with no kept file, on the Seeker: 2018 ms before, 1038 to 1063 ms after in four
  launches, 1038 with the file (2026-12-23, void tree of b3509efeb, before one job took what waited). The thread
  sanitizer reports no access of Void's on Mesa's lavapipe (2026-12-23), only the driver's own between two
  `vkCreateGraphicsPipelines` at once; NVIDIA's driver crashes under it with or without the worker.
- **void2d asks for its own pipelines at start**, the plain programs first (`draw.ms` `preparePipelines`), as
  Impeller lists the pipelines it will need. UnderRealm's launcher after an install, no kept file, on the
  Seeker (2026-12-23, one game on two Voids, by turns): the first picture 1194, 1161, 1175 ms after the
  process start before and 804, 795, 788, 767 after, and the longest gap after it 781, 905, 1113 ms and 590,
  565, 540, 565. Refuted there: two threads, 831 to 926 ms, and four, 931 to 1086; likely each target's pipeline
  of a shader then compiles it, where the second in order takes 0.2 ms. An actor made by the drawing thread:
  it runs its jobs on that thread when it yields, a gap of 1.69 s.
- **On Android the compiled shaders stay on disk between runs**, one `VkPipelineCache` file on Vulkan
  (`vulkan/pipelineCache.ms`) and one file a linked program on GLES (`gl/keptPrograms.ms`), both in
  the app's files folder. Port of Filament's `VulkanPipelineCache.cpp` and `OpenGLBlobCache.cpp`
  @0c00399. Time making pipelines in UnderRealm's duel on the Seeker (Mali-G615, Android 16,
  2026-12-22, a probe build carrying the port):

  | | nothing kept | Android's own GL cache | Void's files |
  |---|---|---|---|
  | Vulkan, 35 pipelines | 2046 ms | none exists | 16, 14 ms |
  | GLES, 31 pipelines | 2264, 2248 ms | 335, 279 ms | 16 ms |

  The first launch after an install or a driver update still pays the whole price. On Vulkan the file
  is written once 120 frames pass without a new pipeline (Filament's `PIPELINE_CACHE_SAVE_QUIET`) or
  at shutdown, so an app killed before that keeps nothing. `glPrograms/` is never cleaned: an update
  that changes shaders leaves the old files. Not checked: a Void view inside another app's activity,
  where the files folder may not be the working folder.
- **A damaged file of compiled shaders is not given to the driver** (`src/webgpu/keptFile.ms`): a CRC-32 ends the
  file and starts from the driver's version on Vulkan, as Godot, Dawn and ANGLE guard theirs. Such a file reads as
  absent and its pipelines are compiled again, as they are once after the update that brought the checksum.
  Not taken to the other platforms: bgfx, Dawn and O3DE keep D3D12 pipelines where Godot and wgpu do
  not, only O3DE keeps Metal's, and D3D12's driver already does (24 ms on the first run, 2.7 ms after,
  on d87).

### The D3D12 submit thread

Measured need and gain: `docs/GPU-MS.md`, the two 2026-11-11 entries and the 2026-11-12 one. The
design is O3DE's queue thread with bgfx's and Bevy's depth of one frame. The thread and its queue are
`dx12Submit*` in `src/webgpu/d3d12/dx12.c`, a port of O3DE's `CommandQueue::ProcessQueue`,
`QueueCommand` and `FlushCommands` (`Gems/Atom/RHI/Code/Source/RHI/CommandQueue.cpp` at `f3a23b1`):
one lock, one condition the thread sleeps on, one the callers sleep on, and idle meaning the queue
is empty and no item runs.

- The calling thread records and closes the list as before. Work items then cross to the submit
  thread, served first in, first out: `submit` queues one that runs `ExecuteCommandLists` and
  `Signal`, `presentSurface` queues one that runs `Present`. O3DE carries all three in one item
  (`RHI/DX12/Code/Source/RHI/CommandQueue.cpp` `ExecuteWork`) because its frame graph knows the
  swapchains at submit; Void's host presents in a call of its own, so the order is kept by the queue.
  The queue holds 8 items and a caller waits when it is full; the fence wait on a slot's reuse holds
  it to two submits, since reopening a slot waits for the submit two before.
- At most one frame waits. The calling thread waits for the submit thread to be idle when the next
  frame acquires its back buffer; with vsync pacing it already is (2 us on the floor). O3DE waits at
  the end of the frame instead (`CommandQueueContext::End` calls `FlushCommands`), which takes the
  CPU off the frame thread but not the wall time; bgfx and Bevy let the caller build the next frame
  meanwhile.
- The list travels with its item and the next frame records into another, one list per ring slot.
  The fence wait for a slot and its allocator and list `Reset` stay on the calling thread, before
  recording (The Forge `01_Transformations.cpp` `Draw`, Diligent `CommandListManager.cpp`, O3DE
  `ObjectPool.h`). The floor's variant reset on the submit thread (16 us of the calling thread's
  CPU); no project read does that, so the resets stay (`docs/GPU-MS.md`, 2026-11-19).
- `GetCurrentBackBufferIndex` is read only while the submit thread is idle. No project reads it with
  a `Present` queued: The Forge and Diligent read it on the presenting thread, O3DE counts it itself.
- `getCurrentTexture`, `fitSurface`, `closeSurface`, `mapAsync`, `idleSerial` and `destroy` drain the
  submit thread first (`drained` in `d3d12/backend.ms`).
- The first failed `Present` or `Signal` is kept by the submit thread and read at the next drain, where
  the backend marks the device removed; the host's next present then gets the code, the path
  `presentSurface` already had. O3DE's handler is once-only under a mutex because several threads
  report (`Device_Windows.cpp` `OnDeviceRemoved`). The frame the device goes in is recorded to its end
  on a removed device, where a creation call stops the process; the next frame starts on a new one. Pin:
  `tests/integration/deviceLoss.ms` with `VOID_DEVICE_LOSS_REMOVED=1`, which removes the real device.
- The failure also sets an event the host waits on beside the swapchain's latency waitable
  (`surfaceReady` and `voidWindowAwaitFrame` in `src/host/bridgeWin.c`). Without it the report depends
  on the latency waitable being released after a `Present` that failed, which nothing here measured.
- A removed device completes every fence value, so the fence wait that reopens a slot no longer proves
  its list was executed; `reopen` in `d3d12/frame.ms` drains before it resets that list.
- `VOID_D3D12_INLINE_SUBMIT=1` starts no thread and runs each item where it is queued, through the
  same code and the same kept failure, for the checks and for the A/B.

No project hands closed native lists to a thread that only submits while the caller runs a frame
ahead; O3DE does the first half, bgfx and Bevy the second, each on its own kind of hand-off. The
larger shape, a stream and a render thread as in bgfx and Filament, would also move the 60 us of
native recording off the calling thread and is the only one that reaches GL, whose context belongs to
one thread; it replaces the immediate backends, so it waits until a second backend shows the same
loss.

The one-thread contract is asserted as Filament asserts its single writer (`CommandStream.h`
`allocateCommand`, `assert_invariant(isThisThread(mThreadId))`): `requestDevice` keeps its thread and
every call in `src/webgpu/device.ms` stops, naming itself, on any other (`onDeviceThread`; pin:
`tests/aborts/cases/webgpuDummyCases.ms` `offThread`). Filament checks in debug builds only; Void checks
in every build, as every other refusal in `validate.ms` does.

Not solid yet, found by this read: PSOs built inside the first frame that asks (the benches make
theirs before the first present, so this is not what firstPaint measured: `docs/GPU-MS.md`, the second
2026-11-12 entry); device removal recovered only when a submit reports it, and not for host views;
every backend but D3D12 judged against sokol on `present.ms` alone (each host now prints
`frameWork.ms`, `voidFrameWorkMs` in `src/host/bridge.h`; no A/B taken with it yet).

## Coverage against sokol's pin

The layer covers every backend and platform that sokol `2e75443d` covers, Vulkan included and
supported in full rather than as sokol's experimental backend. A cell counts once goldens run
on it. Each cell names its last run; the entries of `docs/GPU-MS.md` carry the tree and toolchain.
Goldens are the 123-scene set authored on D3D12 since `96989a6e` (2026-11-08) unless the cell
names the D3D11 set it replaced.

| backend | platform | state |
|---|---|---|
| D3D12 | Windows | goldens 123/123 (2026-11-19); `webgpuD3d12Check` 609/609 on WARP with the debug layer (2026-11-19) |
| GL core 4.3 | Windows (WGL) | goldens 96 pass, 27 within the cross-backend bound, 0 fail of 123, D3D11 set (2026-10-28) |
| GL core | Linux X11 (GLX) | captures 120/120 on llvmpipe in WSLg; on the GPU (Mesa d3d12) 16 pass, 90 pending, 14 fail at delta 2 or less, D3D11 set (2026-10-26) |
| GLES3 | Linux (EGL) | captures 120/120 on llvmpipe in WSLg, byte-identical to GLX (2026-10-26) |
| GLES3 | Android | links with NDK 28, never run on a device (`docs/TESTING.md` T5: a device's first run is the person's) |
| Vulkan | Windows | goldens 119 pass, 4 pending of 123, D3D11 set (2026-10-28); `webgpuVulkanCheck` on AMD and NVIDIA |
| Vulkan | Linux X11 | device, copy, clear, draw, compute and swapchain tests on lavapipe with sync validation; no goldens; no window yet, `voidRun` stops at `requestDevice` (docs/VOID2D.md row P3) |
| Vulkan | Android | the default; UnderRealm's launcher and duel on one phone, the Seeker (Mali-G615); no Adreno yet, no goldens |
| WebGL2 | browser | goldens 17 pass, 99 pending, 7 fail of 123, ANGLE on Metal (2026-11-20; the 7 are the Apple GPU floor Metal budgets, whose `@webgl2` rows wait on `wt/void2d-gpui`); JS equals wasm on 123/123 (2026-11-22, `docs/WEB-JS.md`) |
| WebGPU | browser | goldens 17 pass, 99 pending, 7 fail of 123, Chrome on an Apple M3 Max (2026-11-24, main `23c4ca74`); the 7 are WebGL2's seven, each inside its `@metal` budget, so the same Apple GPU floor; JS equals wasm on 123/123, Dawn on Metal (2026-11-22, `docs/WEB-JS.md`) |
| Metal | macOS | goldens 17 identical, 106 within the bound or their budgets, 0 fail of 123 (2026-11-22), 0 fail again at the 2026-11-23 land; `webgpuMetalCheck` 591/591 (2026-11-23) |
| Metal | iOS device | goldens 0 fail of 120 on an iPhone 13 Pro and an iPad Pro, D3D11 set (2026-10-25) |
| Metal | iOS simulator | demo only |
| WebGPU native | desktop | missing (sokol: experimental) |
| dummy | any | `-d:voidDummy`: the index's checks without a GPU; draws nothing, so no goldens |

Beyond sokol: the JS target (`src/webgpu/js/`, `navigator.gpu`) draws the browser goldens byte for byte as the wasm build does.

GL core on macOS is deprecated by Apple and stays out unless asked. Wayland is beyond sokol,
whose `sokol_app.h` has no Wayland path.

Mach (`4be8e50f`) and Heaps (`b9aa6dcb`) are the references for this layer. Another source
decides a concern only where both lack it, and the text names why.

The Vulkan backend ports Mach's `src/sysgpu/vulkan.zig`:
- the tables of `vulkan/conv.zig`;
- Vulkan 1.1 with a negative viewport height (vulkan.zig:14, 3320);
- the render-pass key cache (vulkan.zig:726-863);
- the barrier tracker's hazard rules with resting layouts (vulkan.zig:2755-3088);
- the swapchain handoff through `oldSwapchain` (vulkan.zig:1001, 1117);
- one swapchain per surface, so a window and every host view present on their own
  (vulkan.zig:388, 983). The adapter's queue family must present to the surface named at
  `vulkanAdapterSelect`, and a surface made later is refused when that family cannot present to
  it, as Dawn checks a configured surface (`SwapChainVk.cpp:168`); Mach checks neither.

The port leaves Mach where Mach's code is wrong, each case pinned by `vulkanResourcesCheck.ms`,
`vulkanMemoryCheck.ms` or `webgpuVulkanCheck.ms`:
- a buffer-to-image row length counts texels of the format, not `bytes_per_row / 4`
  (vulkan.zig:2625; Dawn `UtilsVulkan.cpp:262-267`);
- `rgb10a2unorm` is `A2B10G10R10` (64), where `conv.zig` gives the red-blue swapped 58
  (Dawn `TextureVk.cpp:480`);
- copy usages add the transfer stage to a resource's resting state, and a layout change waits on
  the stages it leaves rather than on top-of-pipe, because either gap leaves a copy hazard
  unordered; the synchronization validation layer reports it when the fix is reverted;
- a cube-compatible image needs one sample (VUID-VkImageCreateInfo-samples-02257);
- a texture written twice in an unchanged layout gets a memory dependency, as Mach's buffer path
  already has; Mach's texture path has none, and sync validation reports write-after-write;
- a swapchain image enters the tracker at acquire as a write from `UNDEFINED`, and each image has
  its own present semaphore (Dawn `SwapChainVk.cpp:233-235`), where Mach transitions images at
  creation, before any acquire, and shares one semaphore;
- an integer target clears with integer values, where Mach clears every format as float;
- every new image is cleared to zero and every new buffer filled with zeros at creation, as Dawn
  does at first use (`ClearTexture` in `TextureVk.cpp`, `InitializeToZero` in `BufferVk.cpp`), so
  every image carries `TRANSFER_DST` and a buffer's size is rounded up to 4; Vulkan does not zero
  what `vkAllocateMemory` returns, and an image taken from `UNDEFINED` keeps no contents (Mach's
  code for this was not read);
- a viewport flips to `y + height` with a negative height, as Dawn does
  (`CommandBufferVk.cpp:2066-2069`), where Mach's `setViewport` flips to `extent.height - y`
  (vulkan.zig:3459-3466), which is right only for a viewport that reaches the bottom edge;
  a zero-width viewport becomes an empty one of width 1 and height 0, because Vulkan requires
  a positive width (VUID-VkViewport-width-01770);
- a `mapAsync` after a `writeBuffer` that no submit has carried yet submits the queue's own
  command buffer first, as WebGPU orders the map after the write, where Mach's `gpu_count`
  counts only submitted command buffers (vulkan.zig:1323, 2528-2535) and maps before the copy
  runs.

Render-pass layouts follow Dawn (`RenderPassCache.cpp:176-208`): a pass starts and ends in the
attachment layout and the tracker moves the texture before the pass, where Mach's passes move
it inside the pass from top-of-pipe.

A layout transition starts from the state the texture is really in, the write it follows
included, as Heaps `b9aa6dcb` does. `DX12Driver.hx` keeps each resource's `state` and
`targetState` (573-576); a transition requested before the flush only moves `targetState`
(1371-1395), and the flush emits one barrier from `state` (1397-1430). wgpu `100c142` does the
same on Vulkan: the barrier comes from the texture's current use
(`wgpu-core/src/track/texture.rs:1341-1363`), and a colour target maps to
`COLOR_ATTACHMENT_WRITE` at colour output (`wgpu-hal/src/vulkan/conv.rs:345-347`). Mach is prior
art with the hazard: it transitions a texture at rest with no source access
(vulkan.zig:2910-2943), and its `endPass` settles a write that keeps its layout through stages
alone (3001-3040), so a copy in the same flush shares one `vkCmdPipelineBarrier` with that
settling, and sync validation reports the write-after-write on lavapipe. The tracker keeps each
write it settled until the flush, and a transition in that flush takes the write's access and
stage.

A resource whose driver requires its own allocation gets a dedicated block, and one that only
prefers it gets one until a quarter of `maxMemoryAllocationCount` is left, as VMA does (Godot
`876b290` `vk_mem_alloc.h` 13274-13280, 13555-13590, 13726). Mach, Heaps and Dawn do not read the
dedicated requirements of ordinary resources.

Mach's Vulkan file has gaps, filled from Mach and Heaps first:
- **Memory:** Mach allocates per resource (vulkan.zig:1247, 1416). The backend suballocates
  through Mach's own `gpu_allocator.zig`, which only its D3D12 backend uses (d3d12.zig:696-872).
  Its 256 MB blocks are not taken: a phone paid 512 MB before the first frame. Blocks open at 4 MB, then
  8, inside ANGLE's 1 to 8 MB, and what is over half a block gets its own. Uploads go through pages of 4 MB
  that outlive a submit, as Dawn's ring buffers do; a page of 64 MB for each submit that uploaded, never
  returned, was the rest. UnderRealm's duel on the Seeker (2026-12-23, three rounds by turns, one game on two
  Voids): GL memory 1961 to 1964 MB before, 306 to 312 after; fps and GPU time the same. The launcher uses 23
  to 60 MB of 33 to 69 opened.
- **Frames and descriptors:** Mach has one descriptor pool per bind group (vulkan.zig:1731),
  a framebuffer per pass (vulkan.zig:3295) and a fence per submit (vulkan.zig:3531). The backend
  follows Heaps' `DX12Driver.hx` instead: a per-frame bump heap reset each frame (243-296, 1127)
  and descriptor tables built only when the bindings change (2770-2783, 2872-2931).

Where neither has the concern, the backend goes elsewhere. Mach has no Android platform
(`Core.zig:816`). Heaps has a Vulkan driver since `208b0d0e` (2026-10-22, desktop); read at `61ac399b`
it stores every attachment, waits in every shader stage and presents at identity, so nothing was ported
from it (`~/metascript/.wt/traces/void-vulkan/vulkan-gpu-refs.md`):
- **Swapchain loss and present mode:** Dawn `1716e88` `SwapChainVk.cpp` covers SUBOPTIMAL,
  OUT_OF_DATE, SURFACE_LOST and the Adreno/Mali acquire timeout (468-556), and present modes
  fall back to FIFO (245-275).
- **Render-pass dependencies and per-image present semaphores:** Dawn.
- **Mobile driver workarounds:** Dawn's vendor toggles (`PhysicalDeviceVk.cpp:1025-1417`).
- **Validation layer:** wgpu `100c142` probes for it before enabling it (`instance.rs:847-915`),
  which also works from an APK.
- **Transient attachments:** a texture of usage `TRANSIENT_ATTACHMENT` is lazily allocated and never
  zero-filled, as Dawn `465f8e5` (`TextureVk.cpp:695-697, 1525-1546`), under Dawn's rules
  (`Texture.cpp:484-504`, `CommandEncoder.cpp:735-748, 848-870`). The canvas depth is such:
  12.8 MB at 2670x1200 by its size, not read apart from a phone's memory report. The other backends allocate it as an ordinary attachment;
  Metal's memoryless storage (`TextureMTL.mm:240`) is not ported.
- **Android pre-rotation:** the swapchain takes the surface's `currentTransform` as its
  `preTransform` and the window's extent swapped for a quarter turn, and the backend turns what is
  drawn, as ANGLE `dd43f14` does (`TranslatorSPIRV.cpp:415-557`, `RewriteDfdy.cpp:46-120`,
  `ContextVk.cpp:5353-5380`): `printSpirv/turn.ms` turns the clip position, the fragment position and the
  derivatives by push constants, `src/webgpu/vulkan/turn.ms` holds them with the viewport and scissor
  rects, and only a pass on the swapchain gets a turn. So the door, the shaders' authors and the other
  backends see the window's size. Three models were measured on the Seeker (Mali-G615, MediaTek):
  - Identity, as Dawn (`SwapChainVk.cpp:326-331`), Impeller and Heaps present: SurfaceFlinger goes to
    its decoupled timing and a frame is shown 30.6 ms after its queue, against GLES's 14.7.
  - Godot's, an upright texture and a full-screen pass that turns it (`e7cfa29`,
    `renderer_compositor_rd.cpp:86-95`), what Void had until this: 15.0 ms, one more pass and its target.
  - ANGLE's: 15.1 ms with no pass. Same tree and compiler, three alternating rounds of UnderRealm's
    duel at 2670x1200, 1047 MHz: GPU done 11.53, 11.55, 11.47 ms after the queue before and 10.91,
    11.11, 10.61 after; GPU busy 863, 862, 859 and 832, 841, 824 ms a second; GL memory 2028 and 1949 MB.

  A turned swapchain image cannot be copied out (`refuseTurned`); nothing on Android asks for it.
  `tests/integration/vulkanTurn.ms` compares every turn with the upright picture. Ledgers:
  `~/metascript/.wt/traces/void-vulkan/vulkan-present-latency.md`, `angle-prerotation-port.md`.
- **Swapchain results and size:** `VK_SUBOPTIMAL_KHR`
  counts as success on acquire and present, as in Dawn (482-486) and Godot `876b290`
  (`rendering_device_driver_vulkan.cpp:2826-2842`). The swapchain takes the configured size whenever
  it lies in the surface's image-extent range, as Dawn does (279-286); only a size outside the range
  falls back to `currentExtent`.
- **The image is taken at the screen pass, and a frame without one is dropped.** `window.ms` acquires at
  the image's first use, as ANGLE defers it (`SurfaceVk.cpp:1498-1510`, `3143-3205` `dd43f14`), so a frame
  that ends in `skipFrame()` takes no image and submits nothing. When the surface is lost or out of date
  twice, the swapchain's width reads 0 and the door skips the pass's draws, as sokol skips those of an
  `sg_swapchain.invalid` (`sokol_gfx.h:27247-27310`); `views.ms` then draws the next frame instead of
  skipping it, because the screen never got the picture. On the Seeker (2026-12-23), HOME pressed inside a
  2.5 s frame closed a small Neon app 3 times of 4 before and never after, and a still screen drew 605 frames
  in 605 ticks before and none after, as on GLES. UnderRealm's duel, three rounds by turns: the GPU is done
  13.42, 13.46, 13.47 ms after the queue before, 13.31, 13.24, 13.27 after. Not tried: a driver that answers a
  timeout twice.
- **A frame's submits:** Impeller `6c7c938` (`context_vk.cc:726-748`,
  `khr_swapchain_impl_vk.cc:417-494`), as Godot splits the swapchain into its own command buffer
  (`rendering_device.h:203-207`). At `getCurrentTexture` the frame's work so far is submitted with
  a fence and no wait; the caller's `submit` inside a frame rides the frame's last submit, made at
  present, which waits on the acquire, signals the present semaphore and the frame fence
  (`src/webgpu/vulkan/queue/submit.ms`). Mach submits once at present with no wait on the acquire.
- **Two of Dawn's workarounds for Qualcomm's drivers run on every device** (`PhysicalDeviceVk.cpp:1059-1074`
  @da6952f30), because they cost nothing where they are not needed and a device at hand can then test them: a compute
  pass behind a render pass gets a command buffer of its own (`queue.ms` `computeBuffer`), and a pass that draws
  nothing into a multisampled target runs an occlusion query, or the driver skips its resolve (`pass.ms` `readyWork`).
  No Adreno has run either; the tests prove the split and the query, not that the driver is cured.
- **Lifecycle:** Void's own Android host owns it (`bridgeAndroidApp.c:277-298`). The swapchain
  and surface go down in `nativeSurfaceGone`, before the window is released.
- **The panel is asked for its fastest rate** (`VoidAppView.java` `askForFastestRate`), always; the person's
  choice, 2026-12-24. Rejected: Swappy's vote, the rate the last 2 s of frames could hold (`SwappyCommon.cpp:821-838`,
  `SwappyCommon.h:155-168` @044fd03). It feeds on itself: at a slower panel Android lowers the GPU's clock, the same
  frame takes longer, and the vote falls again until it stands at 60. UnderRealm's duel on the Seeker, tree
  `0076a2cc2`, thermal status 0, three fight rounds a turn:

  | | turns | fps | GPU busy a frame | GPU clock |
  |---|---|---|---|---|
  | asks 120 Hz | 1 | 70.5 | 10.5 ms | 1047 MHz |
  | the vote | 2 | 60.1, 60.1 | 15.1, 15.1 ms | 794, 942 MHz |

  Void's own timestamps gave the same GPU time as Android's within 0.5 ms, so a better timer does not mend it. A frame
  of 10.5 ms misses the 8.3 of 120 Hz and most show for 16.6. By AOSP's scoring a fixed ask near 90 would put the panel
  at 90 Hz (`RefreshRateSelector.cpp:307-325`, android16-release); read, not tried.

SPIR-V is printed from the shader IR as one more target, as Mach prints it from its Air
(`shader/CodeGen.zig:153-158`). Vulkan has no load-time compiler, so SPIR-V generated by an
external tool would leave a program dead on a cache miss. For each lowering, naga's
`back/spv` is the code read, because Mach's emitter ignores the array layer, lacks depth
compare, atomics and `switch`, and swaps `sample_index` and `sample_mask` (`spirv.zig:2773`).
spirv-val checks the printer's output (`scripts/validateSpirv.sh`, which says why naga's SPIR-V
reader is not used).

Sokol's `_sg_vk_*` is a comparison only. It requires Vulkan 1.3 and `VK_EXT_descriptor_buffer`
(sokol_app.h 4447, 4558) and calls itself highly experimental.

Every platform compiles the backend against one pinned copy of Khronos Vulkan-Headers,
v1.4.341, kept in `deps/vulkan-headers/include`. The OS's own headers are not used. Mach
(`build.zig.zon:52`), Dawn (`DEPS:396`) and Godot (`thirdparty/vulkan`) each pin their own copy
the same way. The Windows toolchain ships no Vulkan headers, and a pin keeps Windows, Linux
and Android on one API version.

## Beyond sokol on the frame path

Each item is built once a probe shows the cost it removes; the A/B against main decides.

- **Frame calls:** the door's frame calls (pass begin, pipeline, bindings, uniforms, draw) reach
  each backend as thin, unchecked calls, as Heaps' `Driver.hx:285-316` does. The WebGPU
  descriptors stay the surface for creation, as in Mach (`main.zig:976-1068`). A resource id
  in these calls indexes a dense array directly.
  Measured on Metal (2026-10-26, 10k draws a frame, release): a draw costs about 87 ns, of
  which the shared checks are about 35 ns, about 1 µs for a 36-draw frame. Each check runs once,
  in `device.ms`; a release build keeps them, because without them a stale id indexes out of
  bounds.
- **Uniforms:** stay on the ring with dynamic offsets. Mach binds every backend this way
  (d3d12.zig:3839-3848, metal.zig:2055, opengl.zig:1915), and so does Heaps on DX12 (243-296).
  - An upload whose bytes match the last one is skipped (Heaps `DirectXDriver.hx:1239-1253`).
  - Globals upload per shader switch and params per draw (Heaps `h3d/pass/Output.hx:103-118`).
  - A slot is rebound only when its buffer changes (`DirectXDriver.hx:1259-1281`).
  - GL uploads each block at its own frequency rather than under one dirty bit
    (`GlDriver.hx:605-623`).
- **Bindings:** compared against the last applied set, and work is done only on a change.
  Views and samplers are cached per resource rather than as whole groups (DirectXDriver.hx
  1336-1394, DX12Driver.hx 2770-2783). There is no hashed key per apply.
- **D3D12 state:** each resource keeps a state and a target state, and the transitions a pass
  needs go out as one batch before its next clear, draw, copy or dispatch (Heaps
  `DX12Driver.hx:1354-1431`; "D3D12" above).
- **Pass begin:** D3D12 makes a render target's view once, when a single-layer, single-mip
  target texture is created (`attachTexture` in `d3d12/backend.ms`; `docs/GPU-MS.md`
  2026-11-19). GL uses one shared framebuffer, re-attached on each target change
  (`GlDriver.hx:1842-1867`). Vulkan caches the render pass by key (Mach).
- **Rows on GL:** a texture drawn into has its top row first, as on every other backend, so no
  shader and no reader turns it. The printed GLSL turns the picture by a uniform the backend sets
  for each program and pass (`GL_TARGET_ROWS`), as ANGLE does. Dawn and wgpu turn every pass and
  blit the canvas back; drawing through a texture and blitting cost 0.18 ms a frame at 1800x1080 on
  an M1 Pro (Chrome, 2026-12-24), and would take more of a phone.
- **Draw order:** void3d sorts opaque draws by layer, shader and texture, using ids renumbered
  each frame. Alpha draws sort by layer, then depth back to front (Heaps `SortByMaterial.hx:15-29`,
  `scene/Renderer.hx:104-131`). Neither reference packs a radix key.
- **Indirect draws:** `doorDrawIndirect` is Heaps' `drawInstanced` with a command buffer, records
  of 20 bytes read on the GPU. D3D12 takes all of them in one `ExecuteIndirect`
  (`d3d12/backend.ms`), where Heaps' D3D11 issues one `DrawIndexedInstancedIndirect` per record
  (`DirectXDriver.hx:1426-1443`), and GL one `glMultiDrawElementsIndirect` for all of them
  (`GlDriver.hx:1664-1701`). Vulkan takes them in one `vkCmdDrawIndexedIndirect` when the device
  has `multiDrawIndirect`, else one call per record. The surface is Dawn's
  `multiDrawIndexedIndirect` without its count buffer.
  Dawn validates every record on the GPU (`IndirectDrawValidationEncoder.cpp`); the door refuses
  instead the three cases that pass would make safe: a device without `indirect-first-instance`,
  a vertex stage reading `instance_index` or `vertex_index`, and on GL an index buffer set at a
  nonzero offset, which Dawn folds into firstIndex (`:199-200`). Heaps binds its index buffer at 0
  (`DirectXDriver.hx:1431`). `doorDrawCounted` draws a record whose three offsets its maker keeps 0, a
  particle stream's, where every backend counts both indices alike, so its vertex stage may read
  them. The upgrade is that validation pass, once a caller needs one of the
  three; the count buffer waits on GPU culling (Heaps `h3d/shader/InstanceIndirect.hx`).
- **Instance data:** void2d builds instances in a CPU `Vec` and uploads once per flush, as Heaps
  (`h2d/RenderContext.hx:595-605`) and Mach (`gfx/Sprite.zig:540-561`) do. Writing straight
  into mapped memory (GPUI `metal_renderer.rs:1531-1574`) waits on a measured copy cost,
  because neither reference does it.

## Steps

The arc landed into main as `9255aa33`. D3D12 replaced D3D11 in `6fa8e13e` (2026-11-08), and
each backend's verdict against sokol closed the arc in `23c4ca74` (2026-11-23); both are in
`docs/GPU-MS.md`. The order was: the API module
and the D3D11 backend, then void2d, void3d and the door on it; WebGPU (C through
`webgpu.h`, JS through `navigator.gpu`); GL; window and time; shader tables without
`sokol_gfx.h`; Metal; delete every sokol include.
