# Shader IR — what is fixed before any printer

The authoring side (macros, vocabulary, entry convention) is [src/shader/CLAUDE.md](../src/shader/CLAUDE.md);
the tiers are [SHADER.md](SHADER.md). This note holds the decisions the IR (`src/shader/ir.ms`)
and its printers rest on, which the code shows only as their result.

## One IR, five printers

The macros lower a typed MetaScript body once, into plain data (`ShaderModule`), and each target
is a printer of its own: `printGlsl450` (sokol-shdc's dialect, kept as the regression text),
`printGlsl` (GLSL 430 and ES 3.00), `printHlsl` (SM5), `printWgsl`, `printMsl`. This is Mach
sysgpu's split: `src/sysgpu/shader/Air.zig` is the one IR, `CodeGen.zig` `generate` dispatches to
one file per language under `codegen/` (`glsl.zig`, `hlsl.zig`, `msl.zig`, `spirv.zig`; Mach
`4be8e50f`). The alternative, one GLSL source cross-compiled by sokol-shdc (glslang + SPIRV-Cross),
went with sokol: Void's own GPU layer ([GPU.md](GPU.md)) takes a `GPUShaderModuleDescriptor`, and
an author error now stops at the author's line instead of in SPIRV-Cross's output.

A rule every target shares is an `irErrors` invariant, checked on every program
`descriptor.ms` builds (`checked`) before any printer runs; a rule only one language has is a refusal in that printer, naming the language. When
two printers would need the same lowering, it is an IR rewrite ahead of all of them
(`descriptor.ms` `colourWritten` is the pattern), not a copy per printer.

## Layout and binding before any printer

Slots, groups and uniform block offsets are decided once on the IR (`layout.ms` `bindingSlots`,
`uniformBlockLayout`) and every printer and the reflection read that decision; no printer numbers
a binding of its own. This is Heaps' order: `hxsl/Flatten.hx` `Flatten.flatten` packs the globals
before `GlslOut`/`HlslOut` run (Heaps `b9aa6dcb`). The WebGPU shape is kept for every backend:
uniform blocks in group 0, textures and samplers in group 1, a sampler at `MAX_VIEW_SLOTS` plus
its binding; HLSL and MSL take a uniform block's or sampler's native register from the
author's `@binding`. GL numbers a program's storage buffers densely, one point for both stages, as
Dawn does (`src/dawn/native/opengl/PipelineLayoutGL.cpp`, `ssboIndex`): a binding is a slot of the
door and may pass `GL_MAX_SHADER_STORAGE_BUFFER_BINDINGS`, 8 at least.

Two resources of one kind may share a binding in a module, as `LitBindings` gives one view slot
to `backTexture` and to `metalRoughTexture`, because each program key reads at most one of them:
sokol-shdc laid out each `#ifdef` variant alone, and Heaps flattens each variant alone. The
check that holds is per program after specialization (`bindingSlots`: "this program reads
both"); `irErrors` refuses only two kinds at one binding.

## An index stays inside what it indexes

WebGPU keeps a shader's storage access inside the bound range; a driver gives that only on GL
(a robust context) and Vulkan (`robustBufferAccess`), and Metal binds a pointer, so a read past a
sub-range binding returned the bytes after it (measured 2026-12-06 on m1m: 12 of 12 reads past a
16-byte binding returned the next bytes). `stageSource` and `stageWords` therefore print
`robust(m)` (`robust.ms`), Tint's `ClampAccessIndices` (Dawn `da6952f30`,
`src/tint/lang/core/ir/transform/robustness.cc`): an index into a storage buffer's runtime array,
read or written, atomics included, becomes `min(u32(i), arrayLength - 1)` on every target. MSL
reads `arrayLength` from the binding sizes the Metal backend sets with `setBytes` at
`GPU_MSL_LENGTHS_SLOT` (22), indexed by each binding's buffer slot, as Dawn's
`StorageBufferLengthTracker` does; the MSL printer threads that table into each function that
reads a length. Pinned by `src/test/webgpuMetalCheck.ms` (a length of 4 and 64, and a read past a
16-byte binding clamped to its last element).

The same pass clamps an index into a vector, a matrix's columns or a fixed-size array, in every
address space, to `count - 1`, as `ClampAccessIndices` does for a constant count: a uniform array
read past its length on Metal returned the bytes after it (measured 2026-12-06 on m1m, red before,
clamped after, `webgpuMetalCheck`). An index whose range already fits keeps its text, as Tint's
`integer_range_analysis.cc` proves for a literal and a u32 `% n`; its loop-counter ranges are not
ported, so a `for (i < 64u)` body still clamps (cost only, never the result). A literal index past
the count is refused by `irErrors`, as WGSL refuses a constant one.

A `textureLoad` is clamped as Tint's `ClampTextureCallArgs` (`robustness.cc:357-435`) clamps it:
its layer, level and sample index to their counts less one, then its coordinates to the size at
the clamped level less one, all as u32, so a negative coordinate reads the last texel as Tint's
does. Metal returned 0 for a load past a texture's size (measured 2026-12-06 on this Mac,
`webgpuMetalCheck`, red before, clamped after). Tint skips the clamp on HLSL, where D3D returns
zero; Void clamps on every target so every backend reads the same texel. A literal 0 layer, level
or sample index always fits and keeps its text, so a program whose levels are all 0 needs no level
count. GLSL ES 3.00 has no `textureQueryLevels`, so `printGlsl` reads a level count there from
`uniform highp int <pair>_levels` (`GL_LEVELS_SUFFIX`, `src/webgpu/types.ms`), which the GL backend
resolves at link and sets to the bound view's mip count when it binds the pair: Tint's
`texture_builtins_from_uniform`, which Dawn's GL backend fills per view
(`CommandBufferGL.cpp` `UpdateTextureBuiltinsUniformData`), with a named uniform in place of
Tint's block because Void's GL backend sets every uniform by name. GLSL 4.30 keeps
`textureQueryLevels`, which counts the view's levels because the backend sets
`GL_TEXTURE_BASE_LEVEL` and `GL_TEXTURE_MAX_LEVEL` per view. glslang accepts the ES text; no
device has run a non-literal level on GLES or WebGL2 yet. A level that calls a function or
writes is refused by `irErrors`, because the clamp reads it twice.

## Reflection and its markers

The reflection is the `GPUShaderModuleDescriptor` of `src/webgpu/types.ms`, written by
`reflect.ms` `reflectProgram` and `reflectCompute`, the format gpu-ms's backends read. A change
to it is agreed with the gpu-ms arc first ([GPU-MS.md](GPU-MS.md) "Working together"), because
a backend reading a field the printer no longer writes fails only at draw time.

A binding is one entry per `(group, binding)`: its `visibility` is WebGPU's `GPUShaderStage`
mask of the stages that read it, and a view both render stages read takes the first native
slot free in each, the same in both stages' text, so D3D11 and Metal bind it once per stage
at one register. GL gives a combined sampler one unit for the whole program, since a linked
program refuses one uniform declared at two bindings.

- `DUMMY_SAMPLER_BINDING` (`-1`): GL has no fetch without a sampler, so a `textureLoad` texture
  that its stage samples through no sampler is paired with this binding, and the GL backend
  binds a sampler of its own there (`src/webgpu/gl/applyBindings.ms`). No other backend sees it.
- `NUM_WORKGROUPS_BINDING`: reserved, not yet in code. HLSL has no system value for
  `numWorkgroups` (`printHlsl` refuses it by name); when a compute program needs it on D3D11,
  the count arrives in a uniform at this binding, which the backend fills at dispatch (Tint's
  `NumWorkgroupsFromUniform` does the same for Dawn; not read here). The binding number is
  chosen with gpu-ms, not by the printer.

## Conventions the IR fixes

- **One clip space, WebGPU's.** The IR holds the position the author computed, y up and z from 0
  to w, and an app builds one projection for every backend. GLSL turns it where the entry returns
  (`printGlsl.ms` `toGlClip`): y by the way the target's rows run, and z to GL's -w..w, as Tint
  writes `2 * z - w` (Dawn `da6952f30`, `src/tint/lang/glsl/writer/raise/shader_io.cc:273-284`). So
  GL's depth buffer holds what every other backend's does. sokol-shdc left both alone unless a
  program asked for `fixup_clipspace` or `flip_vert_y` (sokol-tools `0c591c3`
  `src/shdc/spirvcross.cc`), and while Void did the same with z, GL kept clip z in the upper half
  of its depth range and each reader of a depth texture had to undo it.
- **Matrices are column-major,** as WGSL, GLSL and MSL hold them, and the host uploads them so.
  HLSL prints each matrix transposed under `row_major`, so `M * v` becomes `mul(v, M)` on the
  same bytes (`printHlsl.ms`, the note above `printHlsl`).
- **An array layer is an operand of its own,** after the coordinates, as WGSL's
  `textureSample(t, s, coords, layer)`. GLSL and HLSL pack it into the coordinate vector,
  MSL passes it as `uint`; the IR never holds the packed form, so no printer unpacks one.
- **A conditional is WGSL-safe.** WGSL's `select` evaluates both arms, so `printWgsl` hoists a
  conditional whose arm calls a function into a `var` assigned in an `if`, as Tint's
  `PromoteSideEffectsToDecl` does, and refuses one it cannot hoist without reordering an effect
  (`printWgsl/hoist.ms` `isHoisted`, `hoistReason`).
- **An attribute, varying or output is a scalar or vector,** WGSL's user-defined IO: refused at
  the author's field and in `irErrors` (src/shader/CLAUDE.md, "An author struct is a GLSL struct").
- **Integer operations have WGSL's result on every target.** `emit.ms` writes the rewrite into the
  IR, so no printer carries one (`ir.ms` `maskedShiftAmount`, `saturatingToInt`,
  `definedUnsignedDivisor`). A shift amount that is no literal is `amount & 31u`, as WGSL's
  shift takes it. `float32 as int32` is `Convert(Clamp(x, lo, hi))`, Tint's polyfill
  (`conversion_polyfill.cc:154-155` @da6952f30): WGSL saturates, and NaN is whatever the target
  converts it to, since the default math assumes no NaN (Dawn's, the person 2026-12-13). A uint32 `/` or `%` whose divisor is not a nonzero constant divides by
  `max(divisor, 1u)`, which is WGSL's `x / 0u == x` and `x % 0u == 0u` and evaluates the divisor
  once. The cost is the longer text of each.
- **Every IR type comes from a mapped source type.** `emit.ms` `looseType` maps float32 and
  float64 to f32 (a float literal and a constant fold of literals are float64 in the checker,
  and real shaders hold such expressions), and refuses any other type it cannot map, naming its
  kind; only a void call keeps the void type. `irErrors` refuses an expression of type void
  anywhere but a call statement, as the backstop.
- **A discard demotes the invocation to a helper,** WGSL's meaning: it runs on, so a derivative
  its quad takes afterwards stays defined. GLSL, HLSL and SPIR-V end the invocation instead, and
  the void2d checker's `fwidth` tie bias read undefined values beside a clipped neighbour on GL
  (the `clip/roundedMask` golden). `demote.ms` `demotedDiscards` therefore rewrites a discarding
  fragment program at the start of `printGlsl`, `printHlsl` and `printSpirv`, as Tint's
  `DemoteToHelper` does for those writers (Dawn `1716e88`,
  `src/tint/lang/core/ir/transform/demote_to_helper.cc`): a discard sets the private flag
  `demoted`, a storage write or effect intrinsic runs only while it is clear, and the entry
  discards before it returns. An effect intrinsic whose result is read is refused by name.
  MSL keeps `discard_fragment`, which is uniform from Metal 2.3 and Void compiles Metal 2.4;
  Dawn lowers it on Apple GPUs only against a per-sample-shading driver bug
  (`src/dawn/native/metal/PhysicalDeviceMTL.mm:454-465`), not measured here. SPIR-V keeps the
  flag rather than `OpDemoteToHelperInvocation`, which needs SPIR-V 1.6 or an extension where
  Void prints 1.3.

## Validators run beside the code, never in the app

fxc (`scripts/validateHlsl.sh`, the flags `D3DCompile` gets at load), naga for WGSL
(`scripts/validateWgsl.sh`) and naga's GLSL front end check printed text in the repository's
probe directories (`out/hlslProbe/`, `out/wgslProbe/`, `out/glslProbe/`, `out/shadyPrograms/`),
which the shader checks write. They are developer and CI tools: no binary carries a validator,
and an app's program is printed by `shaderProgram` while msc compiles it, then compiled by the
driver as any source. `msc build validators` prints every stage of every program and gives each
distinct text once to its language's compiler, on the system that has it: naga, spirv-val and
glslang (`scripts/validateGlsl.sh`, GL semantics, GLSL 430 and ES 3.00) on Linux, and
`xcrun metal -c` on a Mac (`scripts/validateMsl.sh`), the `_ios` stages against the iphoneos SDK
and with the relaxed math `newLibraryWithSource` gets. On Windows it is the `shaders` step, whose
`regen-shaders.sh --check` hands fxc every stage the DXBC cache below holds no blob for: a blob is
fxc's own answer to that text, profile and flags, so a stage that has one is not compiled again.
The shader checks' own prints go with them: `out/spirvProbe/` on Linux and `out/mslProbe/` on a Mac.
A missing compiler fails the step by name. Of 1869 stages a language, 493 texts are distinct
(2026-12-23).

## The DXBC cache

D3D11 compiles HLSL at load with `D3DCompile`, about 15 ms a stage (30 ms a program at first
use), so the generated modules carry each HLSL stage's DXBC precompiled. Heaps' `hxsl/CacheFile.hx`
caches the generated source text, one file per platform (`FILENAME` at `:23`, the platform tag at
`:49` and `:53-70`, the text written at `:584-607`); the bytecode cache is
`h3d/impl/ShaderCache.hx`, which keys a compiled blob by the MD5 of the source and a configuration
key (`resolveShaderBinary`, `:135-146`). Void's key is the same shape with the profile, entry point
and flags in it. `tools/irPrograms.ms` keys a stage by the SHA-256 (`std/crypto/sha256`)
of its profile, entry point, flags and printed HLSL, and reads `src/shader/dxbc/<key>.dxbc`; on a
miss it runs fxc with the backend's flags (`-Zpc -O3`, `d3d11.c` `d3dCompile`). The cache sits
with the shader layer because one blob serves every module that prints the same stage: 518 HLSL
stages are 168 blobs, 0.92 MB (2026-10-23). The `windows` arm holds each blob once as base64
(`shaderBytecodeFromBase64`, `src/shader/dxbc.ms`) and leaves that stage's HLSL text empty, which
cut forwardOutline.exe from 13.94 to 13.20 MB (2026-10-24); a stage with no blob keeps its text.
Every other arm writes `[]`, since gl, wgpu and metal stop on bytecode.

fxc and the runtime `D3DCompile` (`d3dcompiler_47.dll`) gave the same bytes for a 22-stage sample
(2026-10-23, fxc of Windows Kit 10.0.26100). `regen-shaders.sh` adds a compiled blob and deletes
one no stage uses; `--check` reports either as stale. Where fxc is absent (macOS, Linux) a miss is
printed, not stale: that stage keeps no bytecode and compiles at load until a Windows regen.

### A program the app builds

`shaderProgram`, `shaderModule` and `shaderCompute` (`src/shader/program.ms`) read and write the
same keys while msc compiles the app, through `stageBlob`. A stage's blob is looked up in
`<cwd>/shaders/{dxbc,metallib}` (tracked), then `<cwd>/out/shaders/...`, and compiled into
`out/shaders/` on a miss: nothing is ever written outside `out/`. `<cwd>` is the directory msc runs
in, so the cache is per project, not per module. A compute stage uses profile `cs_5_0`.

- fxc is the path `-d:fxc=<path>` names, else the newest Windows Kit's (`findFxc`). Metal compiles
  with `xcrun -sdk macosx|iphoneos metal` and `metallib` (`metallibStage`, flags in `metalFlags`).
- A host without the tool keeps that stage's text and says so in a warning naming the program, the
  stage and the tool. `-d:requireShaderBytecode` turns the warning into a compile error, for a
  build that must not ship text.
- `metal_ios` keeps its text beside the blob: an iphoneos metallib fails on the iOS simulator
  ("library was not compiled for the simulator", measured on iOS 26.5), so the simulator
  compiles the text (`mtlTakesBytecode`, `src/webgpu/metal/metal.m`). Every other language drops
  the text of a stage that has a blob. SPIR-V words are the stage, so no tool is involved.
- A tool that runs and refuses the source is an error at the program's name, never a keep-text.

Measured on Windows, a quiet box, 2026-10-26, at
branch tip `e7570edc` (the lane's probe, not kept): base64 of a 25 KB blob about 80 ms, SHA-256 of 25 KB about 1.3 ms,
fxc about 76 ms a stage. The key costs nothing next to fxc, so a warm build pays the key plus the
base64, and the base64 (`bytesBase64`, run in the macro VM) is what a cached 25 KB stage costs.

## The oracle

sokol-shdc is on no build or regeneration path, and `deps/sokol-tools-bin` is not fetched. The
golden captures (`tests/golden3d`, `scripts/web3d.sh`) drawn from the IR-printed modules
are the oracle; the GLSL 450 printer's text is only a regression pin.

## Decided at the arc's reviews

- **Three references, and the rest yield.** The person, 2026-10-23, after a four-agent survey:
  shady owns the author side (a function read through `getImpl`, `Uniform[T]` an alias so the CPU
  oracle runs), Mach sysgpu the backend (one IR, one printer per language), Heaps layout and
  caching (`hxsl/Flatten.hx`, `hxsl/CacheFile.hx`). TypeGPU (vocabulary), Makepad, naga, Tint,
  SPIRV-Cross and Slang are prior art. naga, glslang, fxc and `xcrun metal` validate printed text
  in CI and never run in the app or the author's build. Survey sizes by `wc -l`: Mach glsl 1001,
  hlsl 1213, msl 1244, spirv 2877; Makepad hlsl 606, metal 722, glsl 1147, wgsl 1236; Heaps
  HlslOut 1223, GlslOut 928. shdc's own code is slot tables, validation and YAML; its hard parts
  are glslang, SPIRV-Tools, SPIRV-Cross and Tint, about 500k lines of C++.
- **Rejected at the 2026-10-24 design review** (three read-only reference passes over Heaps,
  Godot, Bevy, three, Mach, Makepad, TypeGPU, shady, sokol and Zed GPUI): specialization constants
  and an ubershader (no D3D11 or GLES path), a runtime linker (it serves open-set materials only;
  composition links at compile time instead), persisted pipeline caches, one shared C-family
  printer core (it would leave Mach's split), f16 or mediump (no measured need) and deflated stage
  text. Text dedupe saves source size only: one arm held 652 stage texts, 199 distinct, and the
  linker already merges identical literals (`goldenRunnerGl.exe`, 167 strings = 159 + 8 distinct).
- **Reopened for two flags** (the person, 2027-01-02): a lit row's `NO_RECORD_MAPS` and
  `POINT_LIGHTS_ONLY` are specialization constants (`OpSpecConstant`, a `const` of the GLSL text),
  set before the module is made (`void3d/specialized.ms`), and no other feature is. A native
  build no longer links a shader while running, and storing the four forms of every lit row added
  about 10 MB to an app. The rejection's GLES reason does not hold for them: Godot @a7f39f7 puts
  `#[specializations]` defines in front of GLES text (`drivers/gles3/shader_gles3.cpp:180-182`,
  `scene.glsl`) and declares `constant_id` light switches on Vulkan
  (`scene_forward_mobile_inc.glsl:58-60`), and Filament @e617d5e does the same on GLES
  (`ShaderCompilerService.cpp:772-796`). Unity URP builds variants instead. The D3D11 reason left
  with sokol's D3D11 backend, and Metal and D3D12 builds draw a lit row whole: `linksWhileRunning`
  (`void3d/gpu3d/programs.ms`) is false for their targets, `Msl` and `Hlsl5`.
- **Reopened: compressed stage text** (the person, 2027-01-02: native builds compress the shaders they
  hold by default, a flag turns it off). Each stage of void3d's SPIR-V, GLSL ES and DXBC is a zstd
  frame unpacked when its module is made, as Godot @a7f39f7 stores one
  (`rendering_shader_container.cpp:999-1025`; its smol-v step before it,
  `rendering_shader_container_vulkan.cpp:54-79`, is not ported). UnderRealm's Android `.so` went
  from 44.6 to 38.4 MB and a Windows build holding every row from 84.5 to 29.5. void2d's are packed
  on Android alone ([VOID2D.md](VOID2D.md)), web and Metal hold theirs as printed, and
  `-d:voidRawShaders` embeds every stage as printed.
- **Dropped as a NEW MECHANISM no consumer needs.** A shared effect hoist for HLSL and GLSL: the
  IR has no statement-insertion slot and void2d's real arms would change bytes on every target,
  so HLSL keeps its refusal. A CPU grid-dispatch helper (shady's `runComputeOnCpu`): honouring
  barriers across invocations needs a phased scheduler, and no test hand-rolls a grid loop.
- **The first vertex and instance are refused, not emulated.** WGSL's `instance_index` includes
  `firstInstance`; HLSL, GLSL and MSL spell it without it (Mach `codegen/hlsl.zig:270`, shady
  likewise). D3D11's `SV_VertexID` excludes the start and base vertex while WGSL, GL and MSL
  include them (gpu-ms WARP probe `c1c34ffa`, 2026-10-25). A hidden offset constant would be a new
  mechanism, so reflection marks a stage that reads either builtin (`readsInstanceIndex`,
  `readsVertexIndex` on the descriptor) and the device stops a draw whose first one is not 0.
