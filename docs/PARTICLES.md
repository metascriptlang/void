# Particles — design

One particle system for void2d and void3d. Authors write Unity's ParticleSystem modules, the engine
is shaped like Heaps, and performance is measured against Bevy and bevy_hanabi. Trails are part of
the system. This doc records the decisions and why they were made. Evidence lives in four research
reports, each carrying `file:line` citations into the pinned reference checkouts:

| report | owns |
|---|---|
| [PARTICLES-AUTHORING.md](PARTICLES-AUTHORING.md) | the Unity modules mapped against Heaps, Godot and void3d; `MinMaxCurve`/`MinMaxGradient`; YAML import; the velocity model; the `EmitterState` mapping |
| [PARTICLES-RUNTIME.md](PARTICLES-RUNTIME.md) | the SoA layout, hash randoms, update loop, sorting, bounds, upload, cost estimates |
| [PARTICLES-RENDER.md](PARTICLES-RENDER.md) | render modes, texture sheets, trails/ribbons, the shady kernel, GPU tiers T0–T3 |
| [PARTICLES-SIM.md](PARTICLES-SIM.md) | emission, shapes, collision, triggers, sub-emitters, forces, noise, stepping, determinism |

Reference pins (all on this machine under `~/projects`): UnityCsReference `bf60283` (sparse,
`Modules/ParticleSystem*`), heaps `b9aa6dcb`, godot `876b290` (sparse), bevy `84e2d2c` (sparse),
bevy_hanabi `77630ff`, mach `4be8e50f` (has no particles). The Unity simulation is native code and
is not in the reference. A Unity behaviour the reports mark **(mem)** comes from memory of the
manual and stays an assumption until a Unity capture measures it.

## Decisions

**Authoring is Unity's.** Each module is a struct with an `enabled` flag, and it uses Unity's field
names, defaults and enums. The only animatable types are `MinMaxCurve` and `MinMaxGradient`, with
four modes each and a stable random factor per particle. Unity's serialized names map 1:1, so a
`.prefab` importer reduces to a field rename plus a curve converter, and a Unity-style inspector
ports module for module. Why: adoption, and existing tools and UI port as they are
(AUTHORING §0, §3).

**The engine structure is Heaps'.** The caller owns the emitter, state is kept separate from the
simulation, randoms are seeded and deterministic, and a writer fills an instance stream. Heaps'
`Data.Value` vocabulary stops being an authoring type. Every curve it can express is also a Unity
curve. Unity's per-particle two-mode random cannot be expressed in Heaps' `VRandom`
(AUTHORING §0).

**Velocity follows Unity's model.** A stored velocity (`direction * startSpeed`, plus forces and
gravity) is combined with an animated velocity that is not stored. Godot uses the same model.
Heaps' `speed` curve lowers to `startSpeed` + `velocityOverLifetime.speedModifier`, which is exact
when no force acts (AUTHORING §5.3).

**One model covers 2D and 3D.** A `space2D` flag zeroes z in the integrator, following Godot's
`PARTICLE_FLAG_DISABLE_Z` (`scene/2d/gpu_particles_2d.cpp:164-166`), so there is no second type
family (AUTHORING §4). For 2D, instances go into void2d's 64 B sprite instance through a new
DrawKind. For 3D, all emitters share one stream per frame.

**`EmitterState` becomes a Heaps compatibility front end.** `fromHeaps(state)` lowers it into the
new asset. The Heaps oracle `tests/oracle/particles3d.cases` runs through that lowering
(AUTHORING §5.5). The person chose per-particle hash randoms over Heaps' single stream on
2026-10-23, for performance and the Unity ecosystem. The oracle cases that depend on Heaps'
draw order become declared divergences. The cases without randoms still prove the lowering.

**Only Unity modules are authored.** The person decided on 2026-10-23 to keep no Godot or Heaps
extras beside them, because each extra duplicates a Unity module. That decision removes
`turbulence`, `linearDamping`, `directionalSpeed`, `angleCurve` and `HeapsCone`. `fromHeaps`
lowers onto the nearest Unity module:
- Heaps' cone becomes a Unity cone with radius 0;
- the angle curve becomes angular velocity, its derivative;
- damping becomes `limitVelocity.drag`.

Where that lowering is not exact, the case is a declared divergence.

Godot's turbulence came back as its own module, `ParticleSystemAsset.turbulence`, on 2026-12-11:
the person asked UnderRealm's torches and dust to move as Godot's do (via alloium-ur, card
`.wt/void-godot-particles.md`), and Noise cannot express a field that steers the velocity while
keeping its speed. `fromHeaps` lowers Godot turbulence onto it, exactly. Pins:
`src/test/particleTurbulenceCheck.ms`.

**Gradients carry a `colorSpace`.** The importer reads it from the Unity project's colour space,
a hand-written asset defaults to Linear, and `fromHeaps` sets sRGB. The person decided this on
2026-10-23. It changes only the LUT bake.

**Runtime.** The CPU simulation stores SoA columns per emitter, about 44–60 B per particle. Each
particle carries one `uint32` seed, and its k-th random is `hash(seed, k)`; Godot and hanabi do
the same. That seed replaces the 52 B block of stored draws. Compaction happens inside the update
and keeps order. Radix sort runs only when the material sorts. Bounds are per emitter and are
computed during the update.

**One kernel, written once.** The appearance function `look(particle, params, lut)` is ordinary
MetaScript. On the CPU it fills void2d's instances and serves as the oracle. The shady macro emits
the same function as void3d's particle vertex shader. The emitter already gathers an entry's
helpers and runs entries on the CPU, so this needs no new emitter mechanism (RENDER §0, §B.3).
`textureSample` is refused outside fragment stages (`src/shader/emit.ms:1528`), so LUTs are read
with `textureLoad` plus a mix.

**Tiers, all on the WebGL2 floor except T2** (RENDER §B.5):

| tier | what | when |
|---|---|---|
| T0 | CPU simulation; appearance computed in the vertex shader from a 48 B state instance | first; every effect can use it |
| T1 | procedural: closed-form motion in the vertex shader; a looping emitter uploads nothing in steady state (Heaps `GpuParticles`) | automatic per emitter when every enabled module is closed-form |
| T2 | GPU-stateful simulation | built (below), WebGL2 by transform feedback |
| T3 | ribbon trails over CPU point rings: Unity Trails (both modes), Heaps `Trail`, 2D | with T0 |

**T2, the GPU simulation (arc `void-particles`, 2026-12-20).** The person set the bar at Unity VFX
Graph / Unreal Niagara level, with one simulation written in MetaScript for the CPU and the GPU. The
T0 bench above caps the CPU at ~54k plain or ~7k turbulent particles in 2 ms on one thread; the GPU
engines run 100k to millions. The shape, read from Heaps `61ac399b`, bevy_hanabi `e5d3279` (Bevy
itself has no particles), Unity Graphics `09e812d` (`Packages/com.unity.visualeffectgraph`), Godot
`f62fdbde`, and Niagara through Epic's public documentation only (its source is not reachable):

- **One module source, two targets: Niagara's model.** Niagara cross-compiles a module to HLSL for
  GPU emitters and to a SIMD VM for CPU emitters ("With a VM that mimics the SIMD nature of the GPU,
  we can have all our Niagara scripts work for both CPU and GPU by default", Epic, *Scalability and
  Best Practices for Niagara*); Heaps, hanabi, Unity and Godot have no such pair (Heaps' and Godot's
  CPU emitters are separate code). Only the per-particle stages switch target; the system and
  emitter logic (spawn counts, rate, burst, distance) runs on the CPU for both, as in every reference.
- **A module is a block function: Unity's mechanism.** Unity compiles each block to `void
  Block(inout attributes..., params...)` and calls the blocks in graph order between a generated
  load and store inside one kernel per context (`VFXShaderWriter.cs:573`, `VFXCodeGenerator.cs:708`,
  `VFXUpdate.template`). In Void a block is a MetaScript function in the shader vocabulary
  (`src/shader/std.ms`): the CPU executor calls it over the columns, the GPU kernel between the load
  and store of a slot. The turbulence field is the first (`src/particles/noise/samples.ms`
  `turbulenceDirection`, pinned as a kernel in `src/test/particleTurbulenceCheck.ms`). A block hot on
  the CPU keeps flat `float32[N]` locals, which clang vectorizes (a `Vec4f[16]` form measured
  1.5-2x slower).
- **Storage: the SoA columns T0 already uses**, holding only the attributes the enabled blocks use,
  so an emitter switches target without a converter. Unity buckets attributes by access and Niagara
  keeps one column per component; T0 measured SoA 30-35% faster than AoS. hanabi's AoS 16 B rows
  (`attributes.rs:1672`) are not followed.
- **Alive and dead**: a dead-slot stack popped by Init and pushed by Update with atomics
  (`VFXInit.template:187`, `VFXUpdate.template:122`), and the survivors appended to a compacted index
  list that is also the indirect draw list; indirect args are written on the GPU, nothing is read
  back (`VFXFillIndirectArgs.compute`). Update walks the slots in order and passes by the empty ones, as
  Unity's does (`VFXUpdate.template:67-105`), not the last step's list as hanabi's does
  (`vfx_update.wesl:171-189`): atomics shuffle that list, and reading columns through it cost 1.98 ms at
  1M where slots in order cost 0.42 (m1m; ledger `vfx-graph-speed.md` R13). Godot draws dead slots
  degenerate instead; not followed.
- **Randoms** stay a stateless hash of the particle's seed, as T0's already are (Unity WangHash of
  id and system seed, hanabi PCG, Godot hash of NUMBER).
- **Sort** (`gpuDraw.ms`) is Unity's: a key per live particle from `renderer.sortMode`, blocks of 1024
  sorted bitonically in workgroup memory, then merge-path merges (`Sort.compute:159`), every dispatch
  indirect on the live count. The instances are written in that order and compacted, so a blended
  system draws back to front with nothing read back.
- **Sub-emitters** (`gpuEvents.ms`): an update appends the births, landings and deaths of its particles
  to an event list, a kernel turns each event into children by the child's bursts or rates, and the
  child's birth is dispatched indirectly over them (Unity `VFXGPUEvent.hlsl`, hanabi `event.rs`;
  Niagara GPU emitters have no events). A child's seed is T0's, so both targets bear the same children.
  A whole effect runs on one target. Under Auto it takes the GPU on a single system's conditions, with the mean
  of its systems' capacities against `GPU_SIM_MIN_CAPACITY`, because each system brings passes of its own; the
  mean was reasoned from that, not timed. Neon's `Particles` draws either target through the streams (neon
  a6158613), and a 2D scene keeps its effects on the CPU, whose columns it draws from. Manual and Trigger
  sub-emitters keep an effect on the CPU: the app picks a particle for the one, and reads the other. The GPU
  reads nothing back, so there `updateEffect` answers 0 and `events` stays empty: an app that reads either asks
  for Cpu. On WebGL2 an effect stays on the CPU, a system of its own does not.
- **Collision, triggers and fields** (`collisionBlock.ms`, `fieldBlock.ms`; ledger `interaction.md`)
  are one set of blocks: planes, spheres, boxes and capsules, triggers that kill, force fields,
  Godot's accelerations, and Unity's vector field, conform to a sphere and to a distance field, and
  collision with one (`CollisionSDF.cs`, a march both targets run). The camera's depth buffer is read
  on the GPU alone (`CollisionDepth.cs`). All of them answer with Void's Shuriken response. A system
  that uses none runs the smaller update kernel; `gpuInteract.ms` holds the other.
- **CPU and GPU agree within a per-step tolerance**, not bitwise; Niagara claims determinism per
  target only.
- **The executor** (`src/particles/simBlocks.ms`, `cpuExecutor.ms`, `gpuExecutor.ms`; ledger
  `~/metascript/.wt/traces/void-particles/gpu-executor.md`): a step is four dispatches in one compute
  pass, init up to a snapshot of the dead count (`VFXInit.template:117-121`), args, an indirect update
  over the slots up to the highest ever held (Unity walks the whole capacity; here a system pays for the
  most particles it has had alive), and finish. `src/test/particleExecutorCheck.ms` on Metal (m1m, 2026-12-21): without turbulence
  the two targets follow each other for 90 steps (1272 live particles, worst 1.2e-6); with
  turbulence one step from the same state stays within the curl's float32 precision (p99 6.5e-4,
  worst 3.6e-3 of the vector's length), since a chaotic field parts two targets an ulp apart over
  many steps, as Niagara's per-target determinism allows.
- **Curves and gradients are T0's own segments and keys on the GPU** (`src/particles/curveRows.ms`,
  `simTables.ms`; ledger `gpu-executor.md` R15), not Unity's baked curve texture, so the targets
  agree. A segment is three vec4 rows (start and span, the cubic, a weighted Bezier) and a gradient
  key one row; T0's `CompiledCurve` holds those rows and evaluates them through `curveRows.ms`, and
  a GPU-target system copies them once into 3 KB uniform blocks (`SIM_TABLE_ROWS` 192, void3d's
  skin-row size) that the kernels search as T0 does: the start values' for init, the lifetime
  modules' for update. A constant is folded into a row on the CPU and only a value that varies is an
  "ask", a row naming its curve, so a kernel evaluates curves in one loop whatever modules an asset
  turns on. An asset whose curves overflow a table stays on the CPU, `gpuBlocksGap` naming the row
  count. `particleExecutorCheck` holds the table to T0's values bit for bit over every segment kind and
  gradient mode.
- **Spawning is one emitter clock and one block** (`spawnRun.ms`, `shapeBlock.ms`; ledger
  `gpu-executor.md` R18, R19). T0's clock runs for both targets and hands a step's spawns over as
  runs (a rate's, a burst's, a distance's); T0 births them, a GPU system uploads up to 16 runs a
  dispatch and each thread finds its own by the spawns before it, as Unity's `VFXInit.template`
  searches the prefix sum of its spawn events. The run gives a particle's birth instant and cycle
  time, `shapeSpot` its place and heading, both the source T0 calls. `particleExecutorCheck` steps
  one asset on both targets for 40 frames, the emitter moving and turning, for every shape: the same
  1373 particles by seed, within 1.9e-6 on Metal and 4.7e-6 on D3D12's software device (2026-12-22).
- **Start values are T0's draws at each particle's cycle time**: lifetime, speed, size (each axis)
  and colour, over constants, curves and gradients, with T0's salts (`simBlocks.ms` `DRAW_*`). The
  start size and colour stay in their columns and the update multiplies them, as T0's does. With all
  four over the cycle the same check matches 1385 of 1385 particles, their sizes and colours too,
  within 4.6e-6 on D3D12's software device (2026-12-22). A start rotation and a sheet frame show in a
  `Program.ParticleVisual` stream, which the kernels write float for float as `writeParticles` does.
- **Either simulation space runs there**, the emitter's (the default) or the world's. As Unity's
  `ConvertSpace` (`VFXModel.cs:471`) and T0 do, the CPU carries gravity and forceOverLifetime's axes
  into the simulation's space once a step, a local system spawns at its own origin, and only the
  copy into the instances applies the emitter's matrix, so particles follow an emitter that moves. With
  the emitter scaled, turning and moving, `particleExecutorCheck` matches 1385 of 1385 particles and
  the instances they are drawn from for each pairing of system and force space, within 2.2e-6 on
  Metal and 3.8e-6 on D3D12's software device (2026-12-22, on e685bc1e1). What the matrix adds to the
  copy's cost was not measured.
- **Velocity, drag and limits over lifetime, and size and colour by speed, run there** through the
  blocks T0 calls (`simBlocks/velocity.ms` `orbitVelocity`, `dragged`, `limited`). All eight pairings of system
  space, velocity space and kind of limit matched 1385 of 1385 particles, within 2.9e-6 on Metal and
  7.6e-6 on D3D12's software device (2026-12-22, tree 0d1b50bdf); `particleExecutorCheck` keeps four,
  since the eight took that device many minutes. An orbit is computed as the offset the turn adds,
  not as the turned point less the old one: over the short step of a newborn that difference, divided
  by the step, was rounding, and on Metal it put looks by speed 7e-3 off. A limit per axis whose space
  is not the simulation's is clamped along the axes of its own space on both targets, which no Unity
  capture has measured.
- **The draw** (`gpuDraw.ms`; ledger `vfx-graph-speed.md` R15 to R17): a kernel writes the living, in the
  order they are drawn, into the instance rows the CPU target fills, 8 floats for `Program.Particle` and 36 for
  `Program.ParticleVisual`, and the count into the draw's indirect record, so one shader and one renderer draw
  both targets and the CPU never learns the count. Unity's output reads the simulation's own rows instead
  (`VFXParticleCommon.template:162`). Void drew from the columns that way too, until an app's stream was timed
  beside it: at 1M 6.0 ms against 6.1 to 6.2 (m1m, 2026-12-23), so the second path was dropped. A quad's two
  triangles share two of its corners in the index buffer (`QUAD_INDICES`), which took 1.6 ms off that frame and
  5.8 off the 36-float one.
- **Which target runs a system** (`src/particles/simTarget.ms`; ledger `sim-target.md`):
  `asset.simTarget` is Auto, Cpu or Gpu, chosen once by `ParticleSystem.create` and read back as
  `sys.simTarget`. Cpu and Gpu are obeyed, as Niagara's Sim Target is; Gpu that cannot run is an
  error naming why (`GpuTargetWithoutCompute`, `GpuTargetCannotRun` with `gpuSimGap`), as Babylon
  refuses a GPU system the device lacks. Auto takes the GPU on a backend whose two targets have been held to
  each other on a graphics card and timed (`AUTO_GPU_BACKEND`; the person, 2026-12-22); a forced Gpu runs on
  every backend with compute, and on WebGL2. Even there Auto takes the CPU on a device that is itself a CPU
  implementation (`GPUAdapterInfo.isFallbackAdapter`: on WARP the GPU target is the slower one), when the
  asset uses a part the GPU target lacks (PlayCanvas's rule, `particle-emitter.js:358,562`), and below
  `GPU_SIM_MIN_CAPACITY`, a count threshold as Niagara's `CPUToGPUThreshold` moves sort and cull: 256 on
  Metal, D3D12 and Vulkan, 1024 on GL core and in a browser. Measured on m1m (M1,
  Metal, `benchParticlesTarget.ms`): T0 pays ~0.12 us a particle on the main thread, ~0.44 us with
  turbulence; the GPU target ~7-10 ns and 0.02 ms of encoding; one system costs the same frame on
  both at 128-256 particles, and at 64k the GPU's frame is 1.0 ms against T0's 31 ms with turbulence.
  On d87 (Radeon RX Vega, D3D12, quiet, 2026-12-22) the GPU's frame is the shorter one from 64 particles
  on: with turbulence 0.43 ms against 0.61 at 256 and 0.46 against 14.2 at 16k, and 6.6 against 15.0
  for 64 systems of 256, so both backends share the threshold. Vulkan's was timed on rtx's NVIDIA card
  (`sim-target.md` R18).
  In Chrome (m1m, 2026-12-23, `benchParticlesStreams.ms`, the median of a system's cost in ms, CPU and GPU
  target; two runs agree within 0.2 up to 4k):

  | live | WebGL2, turbulence | WebGL2, plain | WebGPU, turbulence | WebGPU, plain |
  |---|---|---|---|---|
  | 256 | 0.21, 0.14 | 0.00, 0.09 | 0.26, 0.29 | 0.04, 0.24 |
  | 1024 | 0.85, 0.24 | 0.06, 0.13 | 0.83, 0.32 | 0.11, 0.24 |
  | 4096 | 3.3, 0.46 | 0.30, 0.25 | 3.4, 0.43 | 0.35, 0.29 |
  | 65536 | 54, 2.3 | 4.9, 2.8 | 53, 2.4 | 6.2, 2.1 |

  So 1024 costs a plain system 0.13 ms at most and saves a turbulent one half a millisecond.
  The Metal and D3D12 figures are from before the CPU step was rebuilt over batches. After it (m1m, 2026-12-23) one system
  still costs the same frame on both at 256, 0.33 ms, and at 16k 1.8 against 0.48 ms, or 3.1 against 0.58
  with turbulence.
- **The systems of a frame run side by side on the GPU** (`src/particles/gpuTurns.ms`). A step's
  dispatches wait until something reads the particles, or the frame's submit, and are then recorded
  turn by turn, each standing one turn after the last that touched its system, so a turn's share no
  buffer; the Metal and D3D12 backends put a barrier only between two that do. 64 systems of 256 with
  turbulence cost 6.65 ms a frame one after the other and 1.30 so (m1m, 2026-12-21 and 2026-12-23).
  Unity merges an asset's instances into one dispatch over shared buffers instead; here a system keeps
  its own, and pays 9 us of encoding for it.
- **The app code is the same on both targets** (`src/void3d/particleWriter.ms`,
  `particleMeshWriter.ms`): `addParticleStream` and `writeParticleStream` draw quads,
  `addTrailStream` and `writeTrailStream` trails and ribbons, `addParticleMeshes` and
  `writeParticleMeshes` meshes. On the GPU target the stream is one a compute pass writes
  (`StreamWriter.Gpu`) with the instance count of its indirect record, as Unity's outputs are drawn;
  the forward renderer draws it as any stream. A mesh system has a stream per mesh, each particle
  keeping its place in the draw order in all of them, so blended meshes stay sorted. `writeParticles`
  and `writeParticlePoints` refuse a GPU-target system by name. A context loss restarts a GPU-target
  system empty. `tests/integration/particleScene.ms` draws one scene on both targets and holds the two
  pictures to each other.
- **An app's own module** (`src/particles/particleModule.ms`) is a MetaScript function in the shader
  vocabulary, the counterpart of VFX Graph's Custom HLSL block and of a Niagara module script:

  ```ts
  function swirl(p: SimParticle, m: ModuleInput): SimParticle {
  	const around = vec3f(-p.position.z, 0.0, p.position.x) * (m.a.x * m.dt);
  	return moved(p, p.position + around, p.velocity);
  }
  particleModule(swirlModule, swirl);
  asset.modules.push({ module: swirlModule, values: [vec4f(2.0, 0.0, 0.0, 0.0)] });
  ```

  It runs after the asset's own modules on whichever target has the system: a call a particle on the
  CPU, a compute pass a module on the GPU.
- **Collision with what the camera drew**: `asset.collision.depth` with
  `sys.sceneDepth = renderer.depthSeen()` before each update. The depth is the last frame's, as the
  one Unity's effects read is; the first call asks the renderer to keep it. No CPU can read it, so
  Auto puts such a system on the GPU at any capacity, and a forced Cpu is refused.
- **Spawns on what the app placed**, as VFX Graph's Set Position blocks: `ShapeType.Mesh` with
  `placeSpawnMeshData(sys, meshData)` (or `placeSpawnMesh` with arrays) before `playSystem`,
  `ShapeType.DistanceField` over `sys.distanceField`, on its surface at `radiusThickness` 0 and through
  its inside at 1, and `ShapeType.SceneDepth` over `sys.sceneDepth`, which the GPU target alone runs. A
  particle born on the depth leaves along the surface's normal, as one born on a mesh does; VFX Graph sets no
  direction there, and Void's start speed needs one. A
  mesh is drawn as Unity's captures show (`tests/unity/goldens/shape_mesh_*`): a vertex alike, a triangle
  by its area, then one of its edges or a point on it. A skinned mesh is given again each frame with its
  posed positions. Unity's mesh colours, material index and spawn modes are not read.
- **The noise field hashes integers** (`src/particles/noise.ms`; ledger `gpu-executor.md` R8-R12,
  the person's choice 2026-12-21). Godot's `grad` is `fract` of float dot products: its error grows
  with the coordinate and `noise_3x`'s sheets sit at w = +-3547.8, so the same GLSL on Metal and in C
  pointed 0.55 apart (unit vectors). The corner hash is FastNoiseLite's (`FastNoiseLite.glsl:341-357`
  @785f37a, Godot's own CPU noise), the sheets differ by salt, and the time drift is split on the CPU
  in float64 into whole lattice cells (mod 2^16) and a fraction. Godot's skew, fade, central
  differences and contrast stay, and the swirl keeps its size (curl cosine 0.912 against Godot's
  0.902 at 0.1 apart). The field is a different random pattern of the same kind; the Noise module
  samples it too. Cost: 294-297 ns per curl on the CPU against Godot's 256-260 (m1m, `--release`,
  1M curls); the GPU side is unmeasured.
- **Strips**: a ring of slots per strip with an atomic head and count (Unity `UpdateStrips.compute:27`).
- **T1** is Heaps `GpuParticles`: a 48 B record per particle, the motion in closed form in the vertex
  shader (`h3d/shader/GpuParticle.hx:59-109`), dirty-range upload, analytic bounds; new randoms per
  loop cycle come from a hash of slot and cycle, where Heaps replays the same path.
- **WebGL2** has no compute, so its GPU target steps a system in a vertex stage and captures it by transform
  feedback (`gpuFeedback.ms`, as Godot GLES3 `particles_storage.cpp:779-785` and Babylon
  `webgl2ParticleSystem.pure.ts` do; the person, 2026-12-21), in its own `when (webgl2)` arm: no other build
  carries it, and it carries no compute kernel. The blocks are the same functions. Without atomics a slot is
  given out in turn, so when births outrun `maxParticles` a new particle takes the oldest one's slot where
  the other targets drop the birth. Sort, trails, meshes, sub-emitters, collisions, fields and an app's module
  need compute (`deviceGap` in `simTarget.ms`): Auto keeps such a system on the CPU, and a forced Gpu names
  the part.

**Simulation.** It uses a fixed step `h = 1/60` that carries a remainder, at most 8 sub-steps, with
the frame dt clamped to 0.1. Emission uses Unity/hanabi floor carry (Heaps uses ceil). Bursts split
across a loop boundary into two spans. Collision starts with Unity Planes, then Godot's analytic
colliders (sphere, box, heightfield; capsule is an addition), then an app hook batched over
columns. Collision is swept, with one hit per step. An asset's `World` collision resolves to those
colliders, because Void has no physics. Triggers keep a bitmask of which particles are inside.
Sub-emitters spawn children in the same update: parents run first, the child seed is a hash, and a
cycle is refused when the tree is built. Orbital velocity uses Godot's exact rotation. Limit
Velocity applies drag first, then the clamp. Unity Noise uses Godot's curl source with Unity's parameters. ForceField
ships Godot's attractor plus the Unity names that map 1:1. A skinned mesh's spawns need its posed
positions from the app, because void3d skins on the GPU. The fixed 15-step order is in
SIM §6.3. The CPU step runs it as passes over batches of 128 particles, a module at a time, as Niagara's
vector VM does, and shares the noise, the one part dearer than handing it out, among the threads
(`noiseFanOut.cms`).

**Determinism contract.** Every column is a pure function of the asset, the seed, the per-update
inputs and the fixed step. That holds across frame rates and across native and emcc. A
cross-target column hash pins it (SIM §6.4).

## As built

The simulation lives in `src/particles/` and depends only on `src/math/math3d`. Its writers are
`src/void2d/particles2d.ms` (a TileGroup cell per particle, trails as Graphics strips) and
`src/void3d/particleWriter.ms` (ParticleVisual instances, trails as segment quads). Assets come from
code, from `importUnityPrefab` (AUTHORING §3) or from `fromHeaps`.

The Heaps-port CPU emitter (`src/void3d/particles.ms`, `particleVisual.ms`) is retired. `EmitterState` and its
value and shape types live in `src/void3d/fromHeaps.ms` as the input of `fromHeaps`; `Program.Particle`
instances are written by `writeParticlePoints` and `Program.ParticleVisual` instances by `writeParticles`
(both in `particleWriter.ms`), and the instance strides are in `gpu3d.ms` beside `VertexLayout`.

Measured facts that shaped the code:
- A dead particle's slot takes the last live particle, which then updates in that slot, as Unity
  does. Slot order is therefore not emission order, so Ribbon trails order particles by age.
- Reading a module through `const asset = sys.asset` copied the whole asset once per particle:
  497 ms per step at 100k particles. Reading in place, or through a `Borrow`, brought it to
  4.5 ms; swap-remove brought it to 2.46 ms (about 25 ns per particle; 1.83 ms with no modules
  enabled). These are light probes on Windows with clang thin-LTO, not the bench. Without LTO the
  math3d operators are not inlined across modules: 7.6 ms against 4.5 ms before swap-remove.
- `ParticleSystem` holds its asset and compiled curves by value, so creating one is stack-heavy:
  on wasm32 at `-O2`, `ParticleSystem.create` takes 27 KB of frame, `compileCurves` 25 KB and
  `ParticleSystemAsset.defaults` 14 KB. A caller that builds an asset and creates a system needs
  about 88 KB, past emscripten's 64 KB default stack, and the overflow corrupted the heap instead of
  trapping (web3d "memory access out of bounds" in a gradient's free). `src/host/gpu.wms` links
  the browser builds with a 1 MB stack, the native Windows main-thread size. Part of the frame is a
  deep copy of `compiled.value` that the compiler would move at its last read
  (`.inbox/compiler/2026-10-24-field-last-read-in-sink-copies-where-reference-moves.md`).
- The CPU bench (`tests/bench/benchParticles.ms`, docs/TESTING.md "Particle bench") on
  2026-10-23, Windows, clang thin-LTO, one run each. The machine sat at 22-30 % load from other
  sessions throughout, so these are provisional; the A/B verdict needs a window under 25 %.
  Milliseconds per step:

  | | 10k | 100k | 1M |
  |---|---|---|---|
  | update, SoA | 0.28 | 2.68 | 27.2 |
  | update, the retired AoS emitter (d76e89bd) | 0.38 | 3.91 | 38.3 |
  | sort, merge (AoS and SoA alike) | 0.56 | 8.3-9.2 | 120-199 |
  | sort, radix | 0.10 | 1.24-1.34 | 100-108 |
  | write, SoA (16 floats) | 0.10 | 0.90-1.08 | 11.4-12.7 |
  | write, AoS | 0.05 | 0.55 | 10.0 |

  The sort row is the sorted write less the unsorted one, so it holds the key, the sort and the
  gather in draw order. A probe of the radix passes alone gives 0.35 ms at 100k and 4.2 ms at
  1M, so at 1M the row is the gather: 64 MB of instances read in draw order is bound by memory
  latency, and writing rows in slot order before permuting them measured no faster. Sorted
  particles past about 100k per system are where the T2 GPU sort is first needed.

  Rerun on 2026-10-26 on main 5f6c6212 (msc f2debffda) in a quiet window: load 22-23 %, no other
  GPU, bench or WSL gate job, three runs each. Update, SoA: 0.25-0.33 / 2.53-2.85 / 25.9-27.6 ms;
  sort, radix: 0.06-0.07 / 1.09-1.12 / 101-103 ms (one run of each larger count was an outlier,
  4.4 and 142); write, SoA: 0.12-0.13 / 1.17-1.33 / 12.3-15.7 ms. The provisional rows hold: SoA
  updates 30-35 % faster than the AoS arm at 100k and 1M, which was measured only on 2026-10-23
  since it is retired. Unsorted update and write at 100k cost about 3.7 ms, so 2 ms covers about
  54k particles on one thread, a quarter to a tenth of RUNTIME §3.9's 200k-500k estimate.

Parity:
- `tests/unity/goldens` through `src/test/particleUnityCheck.ms`, with the tie cases in
  `tie_*` as counts and remaining time. Unity splits a step into `ceil(dt/0.03)` equal sub-steps
  and keeps its clock in float32; a rate spawns from a float32 carry of `rate * (t1 - t0)` per
  sub-step; a burst fires in the sub-step with `t0 <= time < t1`, its first occurrence placed at
  its time and its repeats and later cycles at the start of the sub-step; prewarm is one duration
  in `ceil(duration/0.03)` steps; a World-space spawn sits at the step end moved back by the
  emitter velocity. A particle that reaches its lifetime exactly stays alive. Still pending: four
  `tie_death` cases (life 0.1 at 60 and 120 Hz, 0.3 at 100 Hz, 1.0 at 120 Hz) where Unity removes
  a particle one frame before every float32 age or remaining chain tried does, and the three
  goldens that depend on that death (prewarm_rate10_life1, ring_pause_until_replaced_max4,
  texture_sheet_4x4_wholesheet, which also has a frame tie). `tests/unity/AgeProbe.cs` captured
  why, on 2026-10-26: Unity keeps a normalized age (the AgePercent vertex stream) and reads
  remaining as `L * (1 - age)` (680 of 682 frames bit-exact), and in all four cases its age passes
  1 a step early because it runs a few ulps ahead of `age += dt / L` (life 1.0 at 120 Hz: 0.99166733
  at step 119 against 0.9916661). The increment itself is not reproduced: against the previous
  captured age, `dt * (1 / L)` gives the next one in 488 of 682 steps and misses by one ulp
  otherwise, under no rounding, sub-step, clock or double model tried. Storing a normalized age
  in Void would not close the cases (counts 894 of 903 against 895 for seconds), so the
  seconds model stays.
- `tests/oracle/particles3d.cases` through `fromHeaps`. A case declares what it cannot match with
  `carries=`: `EmissionCeil`, `SpawnAge`, `GradientSampled`, `RandomStream` (Heaps draws from one
  stream, Void from a hash per particle) and `OneShotClock`.
- `msc build captures3d`. Moving the campfire's snow and embers onto the particle system
  re-baselined `m11particles_*` and re-held the 0.3.0 fingerprints of `m14forward_*` and
  `m16anchor_*`, all four frames each. Measured on main 075e0660: the scene without particles
  stayed byte-identical to `before_*`, and each particle frame differs from it in 1756 to
  1768 pixels, the snow and the embers. Emitting on Unity's float32 sub-step clock moved frames
  1 and 11 of all three again (measured on deb0fe55 over main 4e94dd3d): the scene without
  particles still byte-identical, the particle frames 1740 to 1776 pixels from it, frames 6 and
  16 unchanged.

Ceilings, each with what lifts it:
- An event sub-emitter child emits only time-0 bursts; anything else is
  `EffectErrorKind.ChildEmission`. Lifted by giving a per-event rate a meaning.
- All systems of an effect share the effect's world matrix; a child system cannot be placed apart.
- World colliders are given in the system's simulation space.
- Collision is swept with one hit per step.
- InheritColor multiplies the child's start colour by the parent's colour at the event.
- A full trail ring drops its oldest point. A ribbon that splits into sub-emitter children is
  refused (`ParticleSystemError.SplitSubEmitterRibbons`).
- 3D trails are one view-facing quad per segment, with no mitre at the joints and one colour per
  segment. Lifted by the ribbon program below.
- 2D trails are mitred strips (mitre limit 4) with no antialiasing fringe, drawn under the
  particles. The Tile and repeat texture modes need the tile to be the whole texture.
- Noise follows a curl field with Unity's parameters, not Unity's own pattern.

## Against Unity VFX Graph and Unreal Niagara

Unity is read from `com.unity.visualeffectgraph` at 09e812d; Niagara from Epic's public documentation, its
source being closed to us. "Both" is the CPU and the GPU target from one asset.

| | Unity VFX Graph | Niagara | Void |
|---|---|---|---|
| Spawn: rate, burst, over distance, prewarm | yes | yes | both |
| Shapes | sphere, box, circle, cone, line, torus; mesh, SDF, depth | the same families, mesh through a data interface | both, 12 analytic shapes, a mesh and an SDF; depth on the GPU |
| Start values, curves and gradients | yes | yes | both, to the same bits on the CPU's table |
| Forces: constant, drag, gravity, turbulence, limit, orbital, inherit velocity | yes | yes | both |
| Fields: force fields, vector field, conform to sphere and SDF | yes | yes | both |
| Looks: size, colour, rotation, flipbook, over life and by speed | yes | yes | both |
| Collision: plane, sphere, box, capsule | yes (cone, no capsule) | CPU ray traces, GPU analytic planes | both |
| Collision: SDF | GPU | GPU global distance field | both |
| Collision: scene depth | GPU | GPU | GPU; a CPU cannot read it |
| Triggers that kill, by overlap | kill shapes | kill volumes | both |
| Sub-emitters on birth, over time and distance, on death and collision | GPU events | CPU events only | both; a child of an event bursts, only a Birth child has a rate |
| Output: quads, stretch, alignments, mesh, trails, ribbons | yes | yes | both; trails are view-facing quads without mitres |
| Soft particles | yes | in the material | both, forward renderer |
| Sort | GPU | GPU or CPU by count | both, six modes |
| Indirect draw, no readback | yes | yes | GPU |
| An author's own module | Custom HLSL | module scripts | both, one MetaScript function |
| Which side runs it | GPU only | per emitter, the author picks | the system picks, or the author |
| Bounds | authored or recorded; automatic by a readback, which Unity advises against | fixed for GPU emitters | the node's culling collider, given by the author; with none an effect is always drawn, and the camera's view leaves out its particles one by one |
| Events or data the app reads | the CPU's spawn events (`VFXOutputEvent`); no particle's | data interface readback | CPU only: collision messages, trigger callbacks, custom data, lights |
| Lit particles | lit quads and meshes, six-way smoke | in the material | both: a quad takes the sun, the ambient and the clustered lights as it faces the camera, a mesh is shaded as any mesh; no six-way maps |
| Shadows | cast when asked, off by default | in the material | both: mesh particles cast and receive. A quad casts none: one that must is a mesh particle of a quad mesh, aligned to the view |
| Leaving out what the camera does not show, a particle at a time | asked, off by default | asked, sprites | GPU, given the camera's view; the CPU writes them all. As in Unity, what is left out casts no shadow either |
| Fewer or no effects by distance, count or budget | the asset's culling flags and mesh LOD by screen size | effect types | refused: it ranks a whole game's effects, which is the layer above Void; an app stops an effect or leaves it unstepped |
| Distortion, decals, volumetric fog | HDRP outputs | in the material | the app's own material |
| One dispatch for many systems of an asset | instancing | system batching | a dispatch a system, all of a frame's side by side |
| CPU simulation over threads and SIMD | none on the CPU | VectorVM on workers | batches the compiler vectorizes; noise over threads |
| Grids and simulation stages (fluids) | none | yes | not built; the person decides |
| Browsers with no compute | none | none | both, same asset: the GPU by transform feedback, without what needs compute |

How fast the GPU target is beside Unity's VFX Graph (m1m, an M1 Pro held quiet; 6000.6.0f1 URP; the same torch, 1080p
offscreen, opaque and unsorted, every particle counted alive on both sides and the plain rows' lit pixels within 1%; 60
frames to one wait; `tests/bench/benchParticlesTarget.ms` with `BENCH_BATCH=60`; 2026-12-23, milliseconds a frame, the
medians of three rounds; ledger `vfx-graph-speed.md` R18):

| | 16k | 262k | 1M |
|---|---|---|---|
| turbulence, step and draw, Void | 0.30 | 2.45-2.46 | 9.20-9.23 |
| the same, VFX Graph | 0.30-0.36 | 2.40-2.43 | 8.63-8.72 |
| turbulence, step alone, Void | 0.19 | 1.39-1.40 | 5.20-5.21 |
| the same, VFX Graph | 0.28-0.31 | 1.62-1.63 | 5.77-5.83 |
| gravity alone, step and draw, Void | 0.22-0.23 | 1.69 | 6.11-6.21 |
| the same, VFX Graph | 0.32-0.37 | 0.98-1.04 | 3.64-3.92 |
| gravity alone, step alone, Void | 0.12-0.17 | 0.43 | 1.52-1.53 |
| the same, VFX Graph | 0.29-0.34 | 0.50-0.52 | 1.22-1.26 |

A `Program.ParticleVisual` stream, whose rows are 36 floats, costs 0.32 ms at 16k, 2.95-2.97 at 262k and 10.97-11.00 at 1M
with turbulence, and 0.24-0.25, 2.29 and 8.88-8.96 without. The same stream with velocity, limits, noise, rotation, looks by
speed and a sheet on top of the turbulence costs 0.37, 3.75-3.77 and 14.2 (not held quiet). So under turbulence Void is
level with VFX Graph up to 262k and 6% behind at 1M; where nothing but gravity runs it is faster at 16k and takes 1.6 to 1.7
times as long from 262k on. The step is not the reason, except by 0.3 ms at 1M. Taken apart, that frame's draw is 3.1 ms and
its kernels 2.1, and about 1 ms more goes because they do not overlap. How a quad reaches the vertex stage, how its colour
is passed, depth, the buffer's storage and the order of the passes were each timed and do not explain it (R16, R17). Niagara
has not been timed.

The CPU target there (`benchParticles.ms`, 2026-12-23, the step before it was rebuilt in brackets):

| | 16k | 100k |
|---|---|---|
| step, size and colour over life | 0.20-0.24 (0.83) | 1.23-1.25 (5.1) |
| step, the same with the Noise module | 0.50-0.52 | 2.93-2.96 |
| write of `ParticleVisual` rows | 0.17 (0.66) | 0.89-0.93 (4.1) |
| sort by distance | 0.19 (0.23) | 1.5-2.0 (3.1) |
| step and write, turbulence | 1.94-2.00 (7.7) | |

So 100k cost the main thread about 2.15 ms, over the 2 asked. 17 of a row's 36 floats, and its anchor, are the same for
every particle of a system. A row of 20 with those in a uniform block was timed (m1m, 2026-12-24; `vfx-graph-speed.md` R19):
0.13 ms off the CPU's 100k, and 5 to 7% off a GPU frame from 262k up. It was not built, because it prints every particle
program again on every backend for that.

On Windows (d87, a Radeon RX Vega, 2026-12-23, 1M particles with turbulence, every one counted alive on the GPU; two rounds
in turns, milliseconds; before the update walked its slots in order, and drawn from the columns):

| | D3D12 | GL core |
|---|---|---|
| step and draw | 3.7-3.9 | 4.9-5.0 |
| step | 2.7-3.1 | 3.6 |

GL core took 35 until its kernels' buffers were made `GL_STATIC_DRAW`, as Dawn makes every buffer.

Beside Unity's own CPU system (`ParticleSystem.Simulate`, 6000.6.0f1, batch mode; `tests/unity/SpeedProbe.cs`
and the same system in Void, in turns on one M3 Max with 14 threads and other work running, 2026-12-23; the
best step of each run in milliseconds):

| | Void | Unity |
|---|---|---|
| 16k, size and colour over life | 0.26-0.44 | 0.35 |
| 100k, size and colour over life | 1.77-2.56 | 2.31-2.73 |
| 16k, with the Noise module, high quality, one octave | 0.84-1.29 | 0.87-0.97 |
| 100k, with the same Noise module | 4.38-5.92 | 4.91-5.16 |

So the CPU step is level with Unity's: the two ranges overlap in every row, and the other work on the machine moved each
by more than they differ.

What holds the "both" rows: `particleParityCheck`, `particleExecutorCheck` and `gpuTrailsCheck` play one asset on
the two targets and compare every particle, instance and trail; `particleUnityCheck` holds the CPU target to
Unity's own captures. The first three pass on Metal (M3 Max), D3D12, GL core and Vulkan (a Radeon RX Vega, d87).

## New mechanisms

| item | adds | can regress |
|---|---|---|
| Ribbon neighbour taps: one instance buffer bound at four vertex slots with different offsets (three.js instanced segments) | trails with no storage buffer and no duplicated points | the shape of the vertex-buffer binding in the void3d door; a probe on every backend comes first |
| `Program` key widened by one bit (15 of 16 slots are used, `src/void3d/gpu3d.ms:46-62`) | the particle and ribbon programs | every program table: regenerate, never hand-merge |

Soft particles are `Program.SoftParticle` with `softParticleBlock(near, far)`
(`src/void3d/softParticle.ms`; ledger `soft.md`): URP's fade over a copy of the opaque depth, made once
in a frame that draws one. The pixel-art preset has none. The Lights module is capped by void3d's four
forward point lights.

## Measurement plan

The cost table in RUNTIME §3.9 is an estimate: 200k–500k unsorted particles in 2 ms native,
100k–250k on wasm. The bench replaces it. Each tier is benched at 10k, 100k and 1M against today's
AoS simulation, with update, sort, write and upload timed separately, on native and emcc.

Oracles (SIM §8):
- unit oracles per module on the CPU simulation with a fixed `h`;
- frame-rate independence: byte-equal columns at frame dt 1/30 and 1/144;
- the cross-target column hash;
- the Heaps oracle through `fromHeaps`;
- the shady kernel's CPU result against the GPU result within tolerance.

Unity parity comes from capture scenes run on this machine's Unity 6000.6.6f1 through the
`unity` CLI in batch mode. They record per-module numbers that are committed as goldens together
with the Unity version. Until a formula has its capture, it is documented as "Unity-shaped".
