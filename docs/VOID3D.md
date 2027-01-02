# void3d — 3D Render Layer

The opt-in 3D consumer above Void's GPU bridge, sibling to [void2d](VOID2D.md). It is a renderer for any game, ported from Heaps `h3d` (`~/projects/heaps`): Heaps owns the shape, and where Heaps has no answer, a reference engine does (Bevy first, read from its source). Hibernal is one customer. M1–M11 were taken in the order it needed them; from M16 the order is what any game needs.

**Status (2026-10-07):** M1–M36 are built and reviewed; M35, M36 and M37 passed native acceptance below. From M33 the rows build toward a URG-class game ("Roadmap from M33"). Their as-built sections own the evidence. The 3D gate is `msc build gate3d`, run beside `msc build gate` (docs/TESTING.md, "The gate"); a receipt below that names `scripts/gate.sh` or `scripts/gate3d.sh` is of the scripts they replaced; web/device coverage and deployment remain separate.

Earlier as-built sections record the APIs at their milestone. Current names and ownership
are mapped in "M19 as built", "M20 as built", "M21 as built" and "M35a as built"; old `pass.ms`,
`target.ms`, `pipelineCache.ms` and `programMap.ms` references below record historical APIs,
not current import paths.

## What Hibernal needs

The first customer's list, which set the order of M1–M11. None of it is a reason inside `src/void3d`; each item is a parameter any game gets. From `~/metascript/hibernal`: `docs/RENDERER-BRIEF.md`, `docs/BRIEF.md` §5.6 (which amends the brief), `docs/ROADMAP.md` V1–V6 and A3/A4/A10/A11.

- **One scene, two surfaces.** The campfire home scene renders in the live wallpaper and in the app, from the same native core (`libhibernal.so`); the HUD is void2d/Neon drawn on top in-app only.
- **The t3ssel8r look.** Render at **360×800** into offscreen targets, integer-scale **3×** to 1080×2400 with nearest sampling. Passes: color + depth, normals, outline from depth + normal edges, palette quantization through a LUT, blit.
- **Pixel-perfect camera.** Orthographic, fixed yaw/pitch, snapped to the low-res texel grid; the sub-pixel remainder is applied as an offset in the blit. Without it the image shimmers — the brief calls it the single most important item.
- **Content.** Low-poly meshes, ≤500 tris per pet, ≤200 per prop, position + normal + vertex color, no textures on the pet, loaded from a glTF subset exported by a Blender generator.
- **Lighting.** One directional light plus one campfire point light, a toon ramp in the color shader, fire flicker stepped at 10–12 fps.
- **Animation.** Vertex-baked keyframes stepped at 12 fps. No skinning.
- **Interaction.** Tap the pet (pick), tap-and-hold (the host deep-links).
- **State-driven looks.** Palette swap for day/night, Winter and a Fading pet; fire size from hearts; harvest objects appear in the scene; snow. The mapping from game state lives in Hibernal, void3d only has to make each of these a parameter.
- **Wallpaper constraints (V6).** 30 fps target, ~10 fps or on demand when idle, stop when invisible, no allocation in the frame loop, every GPU resource rebuildable after context loss, a reduced-fidelity preview path.

## Porting rules

sokol replaces `h3d/impl` (drivers) and `hxsl` (shader compiler), so the port covers the layers above them.

Kept from Heaps: row-vector matrices and `local * parent` world transforms; the `posChanged` lazy sync of `h3d.scene.Object`; Material → Pass → render state; a Renderer that owns an ordered list of passes; depth in `[0, 1]`.

Changed on purpose:

- **Y up, right-handed** (Heaps: Z up, left-handed). glTF, the Blender exporter and the spike are Y up.
- **Fixed sokol-shdc programs instead of hxsl shader lists.** A Material names one program and carries its uniform values. Programs are composed at build time from MetaScript shader functions (`docs/SHADER.md` Tier 3), not from a runtime shader list.
- **The renderer consumes a draw list, not the scene tree.** Heaps' `emitRec` fills per-pass object lists during the walk; here the scene flattens to `Vec<DrawItem>` only when its structure changes, and each frame only rewrites world matrices. The renderer works (and is tested) with no scene at all.

Not ported: `hxsl`, `h3d/impl`, PBR (`scene/pbr`, `shader/pbr`), shadow maps beyond M35's one directional map, skinning (`anim/Skin`, `scene/Skin`), `World`/`HierarchicalWorld`, `GpuParticles`, `MeshBatch`/`Batcher` beyond instanced billboards, `RenderGraph`, `CameraController`.

## Data types

Storage is a plain retained tree: a Hibernal scene is tens of objects, and at that size layout costs nothing measurable. What is taken from [SCENE-SCALE.md](SCENE-SCALE.md) is how the **types** are cut, so that the tree could be moved to columns later without changing callers:

- **Per-node state is value structs grouped by the pass that reads it.** `Transform3D { position: Vec3; rotation: Quat; scale: Vec3 }` is one field; `world: Mat4` is another. An `h3d.scene.Object` allocates four times (itself, `absPos`, `qRot`, `children`); here only the node and its `children` array allocate.
- **Small node, kind data in side tables.** `Object3D` carries `kind`, `flags` (visible, posChanged, culled as bits), `local`, `world`, `children` and a `payload: int32` indexing the scene's `meshes: Vec<MeshInstance>` or `lights: Vec<Light>`. The opposite of `Node2D`'s 71 fields.
- **Assets are CPU data plus GPU handles.** `MeshData` keeps its vertex/index arrays; GPU buffers are `BufferId` handles created from them and can be recreated from them after context loss. The same holds for what the library itself owns: the palette LUT, the render targets, the samplers and the pipelines. Textures and buffers a caller makes (the campfire's billboard atlases and instance buffers) are the caller's to rebuild; the example's `forceRebuild` is that work.
- **Frame state is preallocated.** Uniform blocks are `Vec<float32>` sized once; the draw list is rebuilt only on structural change; nothing in `frame` allocates.
- **Handles are values**, not references: a row of a scene table is an index, and a node, a mesh or a material is an index and a generation (M6, M17), so a draw item or a pick result is a plain value. A mesh, a material, a texture and a uniform block also carry the serial of the context or pool that issued them (M24), and a node the serial of its scene (M25); each is checked where an id comes in. A `NodeId3D` is 12 bytes and a `PickHit` carries two.
- **Owners are references.** The draw context and its pool (M24), a scene, the core renderer and both presets, a palette table, mesh frames and glTF assets (M25) are interfaces, so `let b = a` names the same owner and its holds count once. Each keeps the context it was made on and ends with a terminal `close`; dropping one releases nothing on the GPU.

**The scope of every pixel claim in this document.** Every byte-identity claim here is D3D11 swapchain readback on one Windows box. Nothing has been compared byte for byte on any other backend, and GLES3 — the backend Hibernal actually ships on, and the one most likely to contract floating-point arithmetic differently — has no byte-level numbers at all.

**What did happen, before M7 touches a shader: the GLES3 path ran.** Through M3, M4, M5 and M6 the `android` stage built the arm64 `.so` and never executed it, so nothing was known about whether the port even starts on GLES3. It does. `libVoidAndroid.so` loads, `libGLESv2_emulation.so` opens, the renderer attaches at 320x640 and holds ~30 fps, and the frame it draws is the campfire — ground, boxes lit by the fire with its falloff, grass billboards, the flame, the night palette — at 2830 unique colours against the D3D11 frame's 3041. The M6 model-matrix path is in that image, so the whole scene-to-shader chain works on GLES3 and not only on D3D11. `tests/device/gles3Campfire.png` is the frame, committed, with its recipe.

**What that run does not establish, stated so nobody reads it as more than it is.** It was the **Android emulator**, not a device: `ro.hardware.egl` is `emulation`, the GL is `libGLESv2_emulation.so` translating to the host's driver, and the CPU is x86_64 running the arm64 library under binary translation. So it says nothing about an Adreno or Mali driver, nothing about mobile float behaviour, and nothing about contraction on real hardware — the FMA result above stays a D3D11 result. Nor is it a pixel comparison: at 320x640 against 1280x720 there is no baseline to compare with, and the numbers above are colour statistics and a human looking at the image. The gap has gone from "never executed" to "executed, on an emulator, unverified against any baseline", which is narrower and is not closed. Tracked as `gles3-emulator-only` in [tests/PENDING3D.md](../tests/PENDING3D.md).

**Measured before M6 was written: placing the campfire by matrix moves no pixel.** The worry was concrete. `addBox` bakes each corner with `toWorld`, computing `base.x + local.x*yawCos + (local.y*tiltSin + local.z*tiltCos)*yawSin`; the same placement as a matrix computes `local.x*yawCos + local.y*(tiltSin*yawSin) + local.z*(tiltCos*yawSin) + base.x`, moving the translation from the front of the sum to the back and turning one product of a sum into a sum of two products. float32 addition is not associative, so the two are equal in real arithmetic and not in this one: `out/tmp/worldProbe` runs both over the leaning log from the pinned test and **4 of its 5 corners differ, by 1 or 2 ulps** — `0.12782013416290283` baked against `0.12782010436058044` by matrix.

That is a claim about vertex floats, and byte-identity is a claim about the image. They are different claims, so the second was measured rather than inferred from the first. `toWorld` was routed through a `Mat4` and the whole gate re-run: **all six capture configurations stayed byte-identical**, tests included. The null result is a real one and not a stale binary — the control, the same matrix with `+0.01` on its x translation, fails every configuration loudly: AE **1820, 1848, 1748, 1836** across the four palette-off frames at PAE 59110, and the arm64 `.so` changes size on both runs. A ~3e-8 world-space perturbation does not carry a triangle edge across D3D11's 1/256-pixel coverage boundary at 360x800, and what survives that is then quantized through the palette LUT.

**So there is no conflict and no baked fallback.** M6 puts the campfire's stones and logs on real nodes with real model matrices, and `DrawItem.world` is exercised by the actual scene rather than by one object built to exercise it. One caveat is left open rather than assumed away: this measurement multiplied on the CPU, and the shipped path multiplies in the vertex shader, where the GPU may contract `a*b + c` to an FMA and land on a different last bit. The same six configurations are what answer that, and they run before the milestone closes.

void2d took this cut in its P5: `Node2D` became rows of the scene's tables behind generational ids (VOID2D.md, P5 step 6, on `wt/void2d-gpui`).

## Shared with void2d (2026-09-29)

The human is unifying the two layers at repo level. Each decision below comes from the references. It was checked against void2d at `wt/void2d-gpui` `1a81e5e`, void3d at `974c9f2` and msc `35601908`. void3d's half is M18–M20; void2d's half lands in its own arc.

- **One frame, several layers (M18).** Heaps' `Engine.render` begins the frame and clears once (`h3d/Engine.hx:424-427`, `:315`), `hxd.App.render` draws `s3d.render(e); s2d.render(e);` (`hxd/App.hx:127-130`), and `end` presents: neither scene clears or presents. Bevy draws a higher `Camera.order` later, on top (`bevy_camera/src/camera.rs:388-389` at `0f38358f`), and an overlay camera sets `ClearColorConfig::None` (`clear_color.rs:19-22`). sokol adds that no pass may open inside another, so every layer's offscreen passes run before the one screen pass. void2d already splits its frame this way (`flushTargets`, then `end2d` inside the caller's pass). A preset does the same: `prepareFrame`, then `drawToScreen` into a screen pass the caller opened, then the caller's `endPass` and `commit`. `renderFrame` stays as the one-layer shorthand.
- **One name per meaning (M19).** A file that imports both layers breaks today. Both export `Scene`, `NodeId`, `NO_NODE`, `Bounds`, `BlendMode`, `Filter` and `AtlasError`. Importing `Scene` from both is a `Duplicate identifier` error (card `2026-09-29-duplicate-import-name-binds-first-silently.md`, fixed in msc c85d84fb8; it used to bind the first silently). With `as` aliases, `Scene3D.create()` is not ambiguous (card `2026-09-29-static-extension-on-aliased-same-name-type-ambiguous.md`, fixed likewise). Heaps keeps same-named types apart by package, and shares one type where the meaning is the same: `h3d.mat.BlendMode` is `typedef BlendMode = h2d.BlendMode` (`h3d/mat/BlendMode.hx:3`). MetaScript has no packages, so the rule is Bevy's, which has one prelude namespace and names by suffix (`Camera2d`/`Camera3d`, `bevy_camera/src/components.rs:16`, `:25`; `Mesh2d`/`Mesh3d`, `bevy_mesh/src/components.rs:46`, `:103`; `ImageFilterMode`, `bevy_image/src/image.rs:781`):
  - the suffix both layers already use (`Object3D`, `Transform3D`; void2d's `Local2D`, `Transform2D`) goes on every name the two share: `Scene3D`, `NodeId3D`, `Bounds3D`;
  - the sampler filter becomes `FilterMode`;
  - `BlendMode` becomes one enum, h2d's twelve members, which void3d already has, shared through the GPU door.
- **Conventions (M19).** Objects that own state are made by `T.create` (CODE-STYLE §5). Identity values are statics (`Transform3D.identity()`), and nodes are made on their scene in both layers. Misuse of a handle stops with a message naming the call and the node: Heaps throws (`throw "Recursive addChild"`, `h2d/Object.hx:416`), `World::entity` panics (`bevy_ecs/src/world/mod.rs:753`), and void2d's P5 decided the same. Code that keeps ids across removals asks first with `isLive`, as Bevy's `World::get_entity` answers a `Result` (`:934`). Queries and real failures keep `Result`: a full pool, a refused upload, too many lights.
- **One GPU door (M20).** Heaps' h2d draws through h3d's engine, textures and passes (`h2d/RenderContext.hx:22`, `:95`, `:144`, `:386`). Every Bevy renderer describes its pipelines through one `RenderDevice`, naming its shader by handle (`bevy_material/src/descriptor.rs:30`, `:70`). gpu3d's descriptor model becomes the door both layers make targets, passes and pipelines through, and `bridge.c` keeps the device, the swapchain, the views and the commit. Programs come in by registration, as Bevy's handles do: each layer registers its sokol-shdc table and layouts and gets program ids back. That closes "nobody outside `src/void3d` can add a program" (M14). **NEW MECHANISM**, taken on the references under the human's standing delegation of 2026-09-29.

## Milestones

M1–M11 are ordered by Hibernal's device lane (`ROADMAP.md` §4: … → V1/V2 → V5 → A3 → V3/V4/T1 → A4 → … → A10 → A11). The render passes on device come first because A3 gates the rest, and the renderer does not need a scene to be tested. M12–M15 are follow-ups the human picked one at a time. From M16 the order is what a renderer for any game needs; agreed on 2026-09-27: M16 the core's quad and a billboard's anchor, then resource lifetime (releasing meshes, materials and uniforms behind generational handles, as Bevy's `AssetIndex` and M6's node ids), then a perspective camera with frustum culling, then textured meshes. On 2026-09-29 the unification with void2d ("Shared with void2d") went ahead of the camera: M18 the frame shared by several layers, M19 the names and conventions, M20 one GPU door. After M22 the human picked M23, textured content from files (2026-09-30). On 2026-10-01 the human put the unify ownership work ahead of the list M23 left: M24 store identity, M25 owners and their teardown, then colour spaces, alpha as a material's, the device's largest texture and device runs. After M26 (2026-10-04) the coordinator routed Neon's needs (`docs/NEON.md` "What Void has to add") to this layer, in that list's order: M27 a material that samples a render target with the boundary's alpha and colour space settled, M28 a textured program without lights, M29 the UV of a pick hit, M30 a camera placed by a node's world transform, M31 a node created before its parent and moved between parents. M32 closes the MRT blend defect M27 found. From M33 the human's direction (2026-10-05) is a game like URG; "Roadmap from M33" orders the rows.

| # | Heaps source | Void deliverable | Unblocks | State |
|---|---|---|---|---|
| M1 | `Vector`, `Vector4`, `Matrix`, `Quat` | `src/math/math3d.ms`, 17 tests | V3 | **done** |
| M2 | `mat/Pass` (render state), `mat/Material`, `impl/PipelineCache`, `mat/Texture` (targets) | Pipeline/pass creation from MetaScript through a flattened-descriptor bridge (`src/void3d/gpu3d.c`); render-state → pipeline cache; offscreen targets with depth; `DrawItem { mesh, material, world }` | V2, V1 (offscreen depth) | **done**, 12 tests |
| M3 | `scene/Renderer`, `scene/fwd/Renderer`, `pass/PassList`, `pass/ScreenFx`, `pass/Copy`, `pass/Outline` | Renderer core (pass lists, context, screen passes) and a pixel-art preset on it, the look Hibernal needs: scene pass to MRT color + normal/depth, one post pass for outline + palette LUT, integer-scale blit with sub-pixel offset; preview path at reduced fidelity | V5, A3 | **done**, 16 tests |
| M4 | `Camera` (ortho `orthoBounds`, `makeCameraMatrix`, `project`, `rayFromScreen`) | Ortho camera with fixed yaw/pitch, texel-grid snap, remainder handed to the blit | A4 camera | **done**, 12 tests |
| M5 | `prim/Primitive`, `Polygon`, `Cube`, `Plane2D`, `col/Bounds` | `MeshData` (position, normal, color; uint16 indices), GPU upload and rebuild, bounds; box/plane builders moved from the spike | A4, T1 | **done**, 47 tests |
| M6 | `scene/Object`, `scene/Mesh`, `scene/Scene` | `Object3D` tree, lazy world sync, scene → draw list; **campfire rebuilt on M2–M6, spike deleted** | A4 | **done**, 25 tests |
| M7 | `scene/Light`, `fwd/DirLight`, `fwd/PointLight`, `shader/AmbientLight` | Directional + point light as scene nodes, toon ramp levels as a material parameter | A4 lights | **done**, 12 tests |
| M8 | — (Heaps loads HMD/FBX) | glTF subset loader: one buffer, positions, normals, `COLOR_0`, one mesh per node, node TRS | V4 | **done**, 10 tests |
| M9 | `anim/Animation`, `anim/LinearAnimation`, `anim/BufferAnimation` | Object keyframes and vertex-baked frames, both stepped at a fixed rate (12 fps) | A4 idle, replay | **done**, 27 tests |
| M10 | `col/Ray`, `col/Bounds`, `scene/Interactive` | Tap → ray → nearest object by bounds, then by triangle | A4 touch | **done**, 22 tests |
| M11 | `parts/Emitter`, `parts/Particles` (CPU), `Matrix.colorSaturate` | Snow and embers on the instanced billboard path; palette LUT swap and desaturation as renderer parameters | A11 | **done**, 23 tests |
| M12 | `shader/ColorMatrix` (per-pass colour matrix), `Matrix.colorSaturate` | Saturation as a lit-material parameter, applied to the material's colour before the lights, so one object greys while the scene keeps its colour; a CPU `colorSaturate` pinned against Heaps by the oracle | A11 Fading | **done**, 4 tests, 6 oracle cases |
| M13 | `shader/AmbientLight` (additive: `pixelColor.rgb *= ambient + lights`), `shader/DirLight` (`calcLighting`) | Every light multiplies the material's colour, point lights included, so a light scales with the object's colour: a dark object stays dark and a grey one takes the light's hue at its own brightness; the directional light is Heaps' Lambert, `max(n·l, 0) × power`, in place of the spike's step. The point lights' toon quantization and the billboard program are not touched: both are the pixel-art look in the core, `docs/REVIEWS-3D.md` "Audit before M13" findings 2–3 | A11 Fading, A4 lights | **done**, 0 tests, the baselines retaken |
| M14 | `scene/Renderer` (what a renderer's passes draw), `fwd/Renderer`, `pass/Copy` | The pixel-art look leaves the core programs. Core `Lit` and `Particle` shade the way Heaps' forward renderer does, into one colour target, the point lights no longer stepped; the pixel-art preset draws its own programs (toon ramp, normal and depth MRT) in their place through a program map. A frame is refused, by name, for a program the map does not draw or a material block that program does not read, before anything is written. A minimal forward preset (the scene into its own colour and depth targets, `Copy` to the swapchain) proves the core draws without the preset. The pixel-art frames stay byte-identical. `Program.Billboard` stays the preset's until M15 | generality: `docs/REVIEWS-3D.md` "Audit before M13" findings 2–3 | **done**, 11 tests, one new baseline |
| M15 | `parts/Particles` (`draw`, `hasColor`), `h2d/Tile.split`, `shader/BaseMesh` (`color`, `camera.dir`), `shader/Texture`, `shader/VertexColorAlpha`, `shader/GpuParticle`, `mat/Material` (`particles3D`) | A core `Billboard` in Heaps' textured-particle shape. Each instance is a position, a width and a height, the uv rect of its atlas tile and an rgba colour; a CPU split turns a frame into its tile, as `Tile.split` and `Particles.draw` do. The program multiplies the material's colour, the texel and the instance's colour, discards below half the texel's alpha as the particles do, and on a lit material multiplies in the ambient and the lights with the normal toward the camera (`GpuParticle`'s `camera.dir`). The pixel-art preset draws its own form in its place through the map: the grass-and-flame look (the point lights stepped and added at a point above the root, no normal; normal and depth MRT), its ramp levels in a float the core block reserves, as the lit block reserves `RAMP_LEVELS`. The grass and the flame stay byte-identical, measured before this row: 52 frames with the preset's form on the new layout. The forward preset draws them, and `m14forward_*` is re-baselined in its own commit | generality: `docs/REVIEWS-3D.md` "Audit before M13" finding 2 | **done**, 10 tests, one baseline retaken |
| M16 | `parts/Particles` (`draw`: the quad at ±0.5 around the particle); Bevy at `main`: `bevy_sprite` `Anchor` (`sprite.rs`), the quad from `vertex_index` (`sprite.wgsl`) | The core owns the quad, and a billboard carries its anchor. The two quad layouts, `Particle` and `Billboard`, lose their corner buffer: every program of them makes the six corners at ±0.5 from the vertex index, as Bevy's sprite shader makes its four from the index's bits, so no buffer is made, rebuilt after a context loss, or refused, and a stream is one buffer. A billboard instance carries Bevy's `Anchor`, the point of the quad that sits at its position, in quad units with the centre at 0, where Heaps' `Particles.draw` always centres; 15 floats. Their instances step in vertex buffer 0, and a quad mesh comes only from constructors that fix its layout; `beginFrame` refuses one off the quad's shape, by name. The campfire's grass and flame anchor at the bottom centre and drop their corner buffer. **NEW MECHANISM**, approved before the row: a vertex shader input made from the vertex index, not a buffer | generality: `billboard-anchor-is-the-callers`; the emitter's textured particles | **done**, 4 tests, one new baseline |
| M17 | `prim/Primitive` (`refCount`, `incref`, `decref`: disposed at zero), `scene/Mesh` (`onRemove` decrefs its primitive), `mat/Texture` and `Buffer` (`dispose`); Bevy at `main`: `bevy_asset` `AssetIndex` (index and generation, recycled with the generation bumped), the strong `Handle` that frees its asset when the last one drops, `Assets::remove`; `bevy_render` `RenderAsset` (a freed asset's GPU copy goes in the next `prepare_assets`) | Resources are released. A mesh and a material are named by `MeshId` and `MaterialId`, index and generation as M6's `NodeId` and Bevy's `AssetIndex`, from one slot table that the scene's moves into; `DrawItem`, a mesh node, the glTF bindings and a baked animation's frames carry them. Each slot counts its holders, as Heaps' `Primitive.refCount`: whoever adds a mesh or material holds one; a mesh node holds its mesh and material from `addMeshNode` until `remove`, or until `setMeshOf` swaps the mesh, so the scene calls that attach or detach one take the context; `releaseMesh` and `releaseMaterial` give one back, which a loader does with `defer`. At zero the id goes stale, the slot, its CPU data and the material's uniform range return to the context, and the buffers the context made for it are destroyed at the next `beginFrame`, or dropped when a context loss has already taken them; a caller's own buffers stay the caller's. A stale id is a named error at every entry point, and `beginFrame` refuses an item that names one. The uniform pool reuses a released range of the same length and never compacts, since a material holds its offset; a material owns the range it is added with, and a range under two materials is refused. An upload the driver refuses frees its slot, since the caller gets no id to release. `uploadMesh` destroys the live buffers it replaces (`upload-mesh-leaks-on-replace`), and a stream written twice in one sokol frame is `StreamError.WrittenThisFrame` rather than a validation panic. A `churn` stage adds and releases meshes, materials and streams every frame for 300 frames, with the tables, the pool and sokol's live buffer count flat; the same run without the releases runs out of sokol's buffer pool. Every capture stays byte-identical. **NEW MECHANISM**, approved before the row: reference counts on the context's tables | generality: loading and unloading a level, an effect that makes its own stream | **done**, 34 tests |
| M18 | `hxd.App.render` (`s3d.render(e); s2d.render(e)` inside one `Engine.render`, which clears once at `begin` and presents at `end`), `scene/Renderer` (`process` up to `resetTarget`, then `copy(from, null)` into the current target, the shape `pbr.Renderer` ends with); Bevy at `main`: `Camera.order`, `ClearColorConfig::None` | Several layers in one frame ("Shared with void2d"). Each preset splits its frame in two. `prepareFrame` runs every pass that is not the screen (the scene, the pixel-art post) and leaves no pass open. `drawToScreen` draws the last stage (`Copy`, `Blit`) into a screen pass the caller has opened. The caller owns that pass and the commit, so a 3D preset and void2d share one pass and one commit: the 3D image first, then void2d's `end2d` over it. `renderFrame` stays as the one-layer shorthand over the two halves. The core holds both halves to one sokol frame, and `endFrame` is gone. Calling out of order (a screen draw with no prepared frame or in a later frame, a second prepare before the screen draw) stops with a message naming the call, as a view frame does (`docs/EMBED.md`). `tests/integration/mixedFrame.ms` draws the forward preset under void2d in place of the spike cube. A campfire with a void2d HUD over the pixel-art preset is checked against the plain campfire: byte-identical outside the HUD, with no hash of its own. Every other capture stays byte-identical. Existing mechanism: void2d's split of its frame | generality: a HUD over any 3D scene, Neon over void3d | **done**, 4 abort tests, 2 gate stages |
| M19 | Heaps: packages keep `h2d.Scene` and `h3d.scene.Scene` apart, `h3d.mat.BlendMode` is h2d's (`h3d/mat/BlendMode.hx:3`), `h3d.scene.Object.toMesh` throws on a node that is not a mesh (`h3d/scene/Object.hx:668-673`), `h2d.Object.addChildAt` on a cycle (`h2d/Object.hx:416`); Bevy at `main`: `Camera2d`/`Camera3d`, `Mesh2d`/`Mesh3d`, `World::entity` panics and `World::get_entity` answers a `Result`, `Assets::get` answers an `Option` | Names and conventions shared with void2d ("Shared with void2d"). The names both layers export take the suffix void3d already writes: `Scene3D`, `NodeId3D`, `Bounds3D`, `NO_NODE_3D`; the sampler filter is `FilterMode` and the atlas split's error `AtlasTileError`. Identity values are statics, `Transform3D.identity()` and `Transform3D.fromTranslation(position)`. A call on a node handle that cannot be right stops with a message naming the call and the node: a stale node, the root removed, a mesh call on a node that is not a mesh; so the setters answer nothing. The questions (`nameOf`, `findByName`, `worldOf`; `isLive` answers a boolean), the context's ids (Bevy's `Assets::get`) and real failures keep `Result`. Every capture byte-identical | generality: void2d and void3d in one file, one error rule in both layers | **done**, 1 test, 20 abort programs, 1 gate stage |
| M20 | Heaps: `h2d/RenderContext.hx` inheritance, `pass`, `pushTarget`; Bevy at `0f38358f`: `RenderDevice`, shader handles and vertex layouts | One GPU door in `src/gpu`, void3d through it; programs/layouts by registration, checked pass ownership and an external shader consumer in both registration orders. **NEW MECHANISM**: bounded program registration, taken on the references under the delegation of 2026-09-29. Every standing capture stays byte-identical | generality: void2d's pipelines/targets and `BlendMode` adopt the door in its own arc | **done**, 14 new abort programs, 2 registration runs |
| M21 | Heaps at `b9aa6dcbb2307b03c1f435e87bdb036060100984`: `Camera.makeFrustumMatrix`, `col.Frustum`, `scene.Object.cullingCollider`; Bevy at `157e1ce6bc66fadca9f57260c18a16d743c11ed5`: `Projection`, `Aabb.relative_radius`, `Frustum.intersects_obb`, `check_visibility_cpu_culling` | One `Camera3D` with orthographic/perspective projection, vertical FOV in radians, finite near/far depth in `[0,1]`; snap remains orthographic only. View-local frustum filtering of pass lists each frame, using transformed CPU mesh bounds without changing scene visibility. Perspective capture, half-off-screen culling count and picking; every existing ortho capture byte-identical. Textured meshes remain the next milestone | generality: perspective scenes without the pixel-art camera | **built and reviewed SHIP**, 1004 suite tests, 35 aborts, 4 new baseline hashes |
| M22 | Heaps at `b9aa6dcbb2307b03c1f435e87bdb036060100984`: `prim/Polygon` (`uvs`, `getBufferFormat`: position, normal, uv, colour), `prim/Cube.addUVs`, `shader/Texture` (`pixelColor *= texture.get(uv)` after `BaseMesh`), `mat/Material.texture`, `mat/Texture` (`filter`, `wrap`, `realloc`, `dispose`), `hxd/BufferFormat.resolveMapping`; Bevy at `157e1ce6bc66fadca9f57260c18a16d743c11ed5`: `Image.data` and `Image.sampler`, `GpuImage` (texture, view, sampler), `StandardMaterial.base_color_texture: Option<Handle<Image>>` | Textured meshes. A mesh with UVs is its own vertex layout, `LitTextured` (position, normal, uv, rgba, Heaps' order), recorded on its `MeshData`; the lit programs get a textured twin, the core's `LitTextured` and the pixel-art preset's `PixelArtLitTextured`, which multiply the texel into the colour before saturation and the lights, where Heaps' `Texture` shader follows `BaseMesh`. A textured material on a mesh without UVs is the existing `RendererError.VertexLayout`, where Heaps throws "Missing buffer input 'uv'". A texture is the context's third asset beside meshes and materials: a `TextureId` from the same slot table, its RGBA8 pixels, filter and wrap kept as CPU data (Heaps keeps sampling on the texture, Bevy on the `Image`), its image, view and sampler made from them, remade after a context loss, counted by holders and doomed at zero. A material names at most one context texture, bound at view and sampler 0 when it draws, and pins it from `addMaterial` until the material is freed, as Bevy's material holds its image's strong handle; a material whose texture no longer names the one it holds is refused. Heaps binds a grey loading texture for a missing or disposed one; here a missing texture is refused by name. Acceptance: a textured cube drawn by the real renderer in perspective through both presets, its texel colours and UV orientation checked from the readback independently of the new hashes; a mid-run rebuild of every mesh and texture byte-identical; a churn run that adds and releases textures with sokol's live images, views and samplers flat; every existing capture byte-identical. Not in this row: glTF `TEXCOORD_0` and images, decoding an image file, mipmaps, sRGB, Heaps' `killAlpha`, moving billboard atlases onto context textures, and deleting the spike. Existing mechanisms: M5's rebuild, M17's holders and pins, M20's registration | generality: textured content for any game; the spike's textured cube on the real renderer | **built and reviewed**, 1022 suite tests, 35 aborts, 12 new baseline hashes |
| M23 | Heaps at `b9aa6dcbb2307b03c1f435e87bdb036060100984`: `hxd/res/Image.hx` (`getInfo` tells PNG from JPEG by their first bytes, `getPixels` decodes into `hxd.Pixels` with the first row on top, `toTexture` filters `Linear` by default), `hxd/fmt/hmd/Library.hx` `makeMaterial` (one material per material of the file, made through `MaterialSetup.current`, its `texture` from the caller's `loadTexture`), `h3d/shader/FlipBackFaceNormal.hx` and `PbrMaterial`'s `flipBackFaceNormal` beside `culling`; glTF 2.0.1 (2021-10-11): GLB (§4.4), `images` in a buffer view with `mimeType`, `samplers`, `textures`, `pbrMetallicRoughness.baseColorFactor` and `baseColorTexture`, `doubleSided`, `alphaMode`, `TEXCOORD_0`; Bevy at `157e1ce6bc66fadca9f57260c18a16d743c11ed5`: `bevy_gltf` `load_image` (one `Image` per glTF texture, its sampler on the image), `texture_sampler` (a mipmap min filter samples through its base filter), `load_material` (`base_color`, `base_color_texture`, `double_sided` with `cull_mode: None`) | Textured content from files. **Images:** `src/assets` decodes PNG and JPEG from bytes, told apart by their first bytes as Heaps does, through the vendored stb_image, into RGBA8 words with the first row on top: re-entrant (no C globals), GPU-free, and `ImageError` by name (not PNG or JPEG, undecodable, too large). The path loader void2d uses stays as it is, for its arc. **glTF:** `loadGlb` reads the binary container (magic, version 2, length, a JSON chunk then an optional BIN chunk, 4-byte alignment) into M8's `loadGltf`, whose subset grows: `TEXCOORD_0` as float VEC2 into a mesh with uvs (M22's `LitTextured`); `primitive.material`; each glTF texture decoded once into a `TextureData`, its image from a buffer view as `image/png` or `image/jpeg` and its sampler's filter and wrap. Heaps keeps one filter and one wrap per texture, so min and mag must name the same filter, a mipmap min filter counting as its base filter as in Bevy, and `wrapS` must equal `wrapT`; a texture with no sampler is `Linear` and `Repeat`. Each material's `baseColorFactor` is multiplied into its primitive's vertex colours: exact, since a primitive has one material, and the lit block has no colour. Its `baseColorTexture` is read at `texCoord` 0. Refused by name, before anything is made: an image by URI, a `texCoord` other than 0, extensions on a texture reference, `alphaMode` `MASK` or `BLEND`, normal, occlusion and emissive textures, a non-zero emissive (normal and emissive: superseded by M39), an integer `TEXCOORD_0`, a textured material on a primitive without `TEXCOORD_0`. Metallic and roughness are read by nothing, as in Heaps' forward renderer. **Into the context:** `addGltfAssets` makes one context texture per glTF texture, one material per glTF material as `makeMaterial` does (and glTF's default material when a primitive names none) from the caller's `GltfMaterialSetup`, which plays Heaps' `MaterialSetup`: the pass, and the lit block's values a preset gives a meaning to. It makes one mesh per decoded mesh, answers M8's bindings for `addGltfNodes`, holds each asset once, and `releaseGltfAssets` gives those holds back (M17). A refused upload or a full uniform pool releases what the call made and is named. **Double-sided:** a `doubleSided` material draws with culling off and sets the lit block's `MATERIAL_DOUBLE_SIDED`; the four lit programs reverse a back face's normal when it is set, as `FlipBackFaceNormal` and Bevy's `double_sided` do and glTF requires. Every existing material leaves it 0. Acceptance: a `.glb` fixture written by an independent generator (Python, committed beside it) is read from disk through std `readFile`, decoded headless with every refusal tested, and drawn by the real renderer through both presets. A textured cube's quadrants land on their texels' exact bytes and orientation, an untextured material shows its factor times its vertex colour, and a double-sided plane is lit from behind; each is checked from the readback independently of the new hashes. A context rebuild is byte-identical; the loader's assets release to the tables they started from, with sokol's live images, views and buffers flat in the churn run; every existing capture is byte-identical; the decoder stage links no GPU code. Not in this row: external image URIs and buffer data URIs (embedded PNG/JPEG image data URIs: superseded by the M6 native checkpoint below), `KHR_texture_transform`, a second uv set, alpha mask and blend (Heaps' `killAlpha`), normal, occlusion and emissive maps, sRGB (texels drawn as stored, as Heaps does by default; neither preset converts), mipmaps, a material colour uniform (Heaps' `BaseMesh.color`), a Blender export (`gltf-real-export-not-exercised` stays), decoding on the JS backend, and moving void2d's image loading. Existing mechanisms: M8's decoder, M22's textures, M17's holders, M12's material block floats | generality: textured models from files for any game | **built and reviewed**, 1037 suite tests, 35 aborts, 8 new baseline hashes |
| M24 | Heaps at `b9aa6dcbb2307b03c1f435e87bdb036060100984`: a handle is the object; a `Texture` keeps the `MemoryManager` it was made in (`h3d/mat/Texture.hx:129`) and disposes through it (`:358-360`), which ignores a texture it does not hold (`h3d/impl/MemoryManager.hx:229-230`); `Primitive.refCount` (`h3d/prim/Primitive.hx:58-71`). Bevy at `157e1ce6bc66fadca9f57260c18a16d743c11ed5`: `Assets<A>` is one resource per world and not `Clone` (`bevy_asset/src/assets.rs:288-296`); a strong handle carries its own store's drop channel and a clone is one more holder (`handle.rs:80-97`); `AssetIndex` names no store, the world's one store does. GPUI at `b961b4950febbc050081554bafe976b5d1b93f39`: the atlas is shared by `Arc`, never copied (`gpui_wgpu/src/wgpu_renderer.rs:215`), and its texture ids name tiles of that atlas only (`wgpu_atlas.rs:74-80`) | Store identity (the unify audit, `void/out/tmp/unifyAcceptanceD0/evidence.zip`). Today a `DrawContext` is a value: `let b = a` makes a second owner of the same buffers, views and holder counts, and an id of one context is taken by another, so `releaseTexture(b, idOfA)` destroys B's texture. **The store becomes one reference:** `DrawContext` and the `UniformPool` it holds are reference types, as `Scene2D` and `DrawContext2D` are, so `let b = a` and `let p = context.uniforms` name the same store, as the Heaps object and the `Arc` of Bevy and GPUI do; a second holder is still only `retain*` or `pin*` (M17). **Ids name their store:** each context takes a serial when it is made, from a module counter as `DrawContext2D` takes its id (`src/void2d/displayList.ms:348-356`), and `MeshId`, `MaterialId`, `TextureId` and `UniformBlock` carry it as `store`. The questions (`hasMesh`, `hasMaterial`, `hasTexture`, the pool's `holds` and `isOwned`) answer false for another context's id; every call that admits, writes, holds, releases, pins, unpins or draws one refuses it by name (`HandleError.ForeignMesh`, `ForeignMaterial`, `ForeignTexture`; `MaterialError.ForeignTexture`, `ForeignUniforms`; `UniformError.Foreign`; the scene's, the renderers' and the stream's), never as stale. A scene's unpin keeps skipping an id that was freed (`scene/remove.ms`) and stops, naming the call, on an id of another context. A zero-length block owns nothing and names no store. **NEW MECHANISM**, under the delegation of 2026-09-29: a store serial in every id. Neither reference has one, Heaps because a handle is the object, Bevy because a world has one store of a kind; void3d keeps ids as values ("Data types": handles are values), so `DrawItem` stays a plain value and the store is checked where an id comes in. It adds 4 bytes to an id and one compare to a check, and can regress an id written by hand, which a struct literal leaves at store 0, a store no context has. Acceptance: the audit's owner controls, red on `b4eb9af` (A's material taken by B and its release deleting B's; A's texture released in B destroying B's view), turn green and grow to every kind: two contexts × {mesh, material, texture, uniform block}, a foreign id refused by name on each path while each context's own ids are untouched and B's GPU view stays live; an alias of the context and of its pool releases once, `buryDoomed` counting one; a slot reused after a release refuses the old id as stale; the churn stage flat; every capture byte-identical. Not in this row: the owners that hold a context's ids (M25); the representation of `PipelineCache` and `RenderTarget`, which is the GPU door's, void2d's arc; one pipeline cache for every context (two caches make two shaders: Bevy's cache does not dedup, GPUI keeps pipelines per renderer). Existing mechanisms: M17's holders and pins, M6's slots, void2d's context serial | generality: two 3D views, or a loader and a renderer, on one device | **built and reviewed**, 1123 suite tests, 46 aborts, 1 new gate stage, no new baseline |
| M25 | Heaps at `b9aa6dcbb2307b03c1f435e87bdb036060100984`: scene objects and renderers are objects, `Mesh.onRemove` decrefs its primitive, `Texture.dispose` (`h3d/mat/Texture.hx:358-360`); `h2d/Tile.hx:248-261`, where a tile's `dispose` disposes the texture its clones still share, the alias disposal this row does not take; a primitive's collider is built from its CPU points (`h3d/prim/Polygon.hx:277`), apart from the buffers it allocates at its first render (`h3d/prim/Primitive.hx:113-114`). Bevy at `157e1ce6bc66fadca9f57260c18a16d743c11ed5`: an asset goes when its last strong handle drops (`handle.rs:80-97`), its GPU copy in the next `prepare_assets` (`bevy_render/src/render_asset.rs:443-445`); mesh picking reads the world's one CPU store, `Res<Assets<Mesh>>` (`bevy_picking/src/mesh_picking/ray_cast/mod.rs:177`, `:283`). GPUI at `b961b4950febbc050081554bafe976b5d1b93f39`: `destroy` takes the renderer's resource group in one step (`wgpu_renderer.rs:2041-2044`). void2d's door: `closePipelines` (`b324be1`), the targets' and sampler's `released()` (`src/gpu/target.ms:178-181`, `:275-278`) | Owners and their teardown. **Owners are references holding their context:** `Scene3D`, the core `Renderer`, `ForwardRenderer`, `PixelArtRenderer`, `MeshFrameAnimation` and `GltfAssets` hold ids, ranges or targets of a context. They become reference types that keep the context they were made on, as `Scene2D` keeps its `DrawContext2D` and a Heaps texture its `MemoryManager`, so a copy names the same owner and its holds count once. The pixel-art preset's `PaletteLut` (`palette.ms:27-35`) owns an image and its view the same way and becomes a reference type too, so `let p = renderer.palette` names the preset's table; it records the GPU generation its image was made under, as a `RenderTarget` does, so a close under a stale generation forgets and under the current one destroys once. Their calls lose the context a caller passed (every caller moved, no shim). A scene is made on a context even when it holds only groups and lights: there is no hidden store. An animation or a glTF model paired with a scene of another context stops, naming the call, as an owner paired with the wrong context does since M19. `pickNearest(scene, ray)` reads the geometry and materials of the scene's own context, as Bevy's picking reads the world's one store and a Heaps collider its primitive's CPU points; its headless tests give a context CPU geometry through a test helper beside `meshAt` (`src/test/drawHelpers.ms`), since picking reads only that table, and the `pick` and `perspective` stages keep proving the uploaded path. `NodeId3D` carries its scene's serial as a context's ids carry theirs: per-scene CPU identity, apart from the device's generation. **Teardown is explicit:** dropping an owner releases nothing on the GPU, and there is no finalizer, so each owner has a `close` made of the calls that exist (`remove`, `releaseMeshFrames`, `releaseGltfAssets`, `release*`, the palette's `releaseGpu`, the targets' and sampler's `released()`, `buryDoomed`), refused inside a pass. `Renderer.close` also destroys the screen triangle's vertex buffer it made, once and only under `renderer.generation` (the screen mesh is `EXTERNAL_GENERATION`, which `releaseMesh` leaves to its maker, `draw/doomed.ms`), and releases its `MeshId`. A closed owner refuses every later call by name, its queries answer false, it never rebuilds a GPU object, and closing it again through an alias stops by name; a parent skips a child that is already closed. `DrawContext` and its `UniformPool` close by a `closed` flag apart from the GPU generation, terminal as void2d's cache: `DrawContext.close` closes its pipeline cache once and stops by name, with the kind and the count, while a hold, a pin or a caller's uniform range is live. A misordered close stops rather than returning an error, as `closePipelines` does: the holds are the program's own state, not input. The caller closes renderers, then scenes, animations and glTF models, then gives back its own ids and ranges, then closes the context; there is no forced close. The device's shutdown stays the host's. **NEW MECHANISM**, under the delegation of 2026-09-29: an owner's terminal `close` and `closed` flag beside the GPU generation, as void2d's cache has; it can regress a caller that keeps using an owner after closing it, which now stops. Acceptance: red before, on `2be9cf5` with every release call that exists made, a view's create-draw-release-recreate cycle beside an independent surviving context leaks what no call releases; green after: each cycle makes a context with a scene, a renderer of each preset and a glTF model, draws a frame and closes them in that order while the survivor keeps drawing its own pixels; holders, pins, uniform ranges and sokol's live buffers, images, views, samplers, shaders and pipelines (the door's counters, `7f8507b`) return to the warm baseline, the palette's image and the screen buffer counted; a call after close is named, through an alias too; a close under a stale generation forgets and destroys nothing; no allocation or copy on the frame path; every capture byte-identical. Not in this row: the device's shutdown; void2d's scene teardown; the cache's own close (void2d's). Existing mechanisms: M17's release paths, M5's context generation, `Scene2D.context`, M24's store serial, the door's `released()` and void2d's `closePipelines` | generality: opening and closing views, levels and editors without restarting the device | **done**, 1138 suite tests, 84 abort programs and 98 abort cases, 1 new gate stage (`views`), no new baseline |
| M26 | Heaps at `b9aa6dcbb2307b03c1f435e87bdb036060100984`: `h3d/shader/ColorSpaces.hx:56-65` (`srgb2linear`) and `:67-76` (`linear2srgb`), the exact piecewise curve (0.04045, 12.92, 1.055, 2.4, 0.0031308) written for shaders and called by nothing in the legacy tree — the forward renderer void3d ports applies no conversion anywhere, and `hxd/res/Image.hx:743` loads every image into a plain texture (the `setupTextureFlags` hook empty), so default Heaps assets ride gamma-encoded bytes as void3d's do today; the PBR renderer is the in-shader precedent: albedo linearized in the shader (`h3d/shader/pbr/GammaCorrect.hx`, `color *= color`; `pbr/PropsImport.hx` FAST_SRGB beside the exact pair), lit in RGBA16F, `pow(x, 1/gamma)` at the end with gamma 2.0 (`pbr/ToneMapping.hx:63-68`; `h3d/scene/pbr/Renderer.hx:869-871`, targets `:643-655`). Bevy at `157e1ce6bc66fadca9f57260c18a16d743c11ed5`: the glTF factor is read linear (`Color::linear_rgba`, `bevy_gltf/src/loader/mod.rs:1435`); `bevy_color/src/srgba.rs:205-227` `gamma_function`/`gamma_function_inverse` carry the same piecewise constants; compositing defaults to the sRGB convention (`CompositingSpace::Srgb`, `bevy_camera/src/components.rs:102-110`); a 2D camera is held to no tone mapping (`Camera2d` requires `Tonemapping::Linear`, `bevy_core_pipeline/src/core_2d/mod.rs:56`); its sRGB surface and view formats (`bevy_render/src/view/window/mod.rs:405-415`) are the format-based mechanism this row does not take | Colour spaces: a linear excursion inside the lit programs, gamma-encoded bytes everywhere else. The shared shader blocks gain Heaps' pair as `@block colorSpace` and `math3d.ms` the CPU twins beside `colorSaturated` — one curve, the constants both references share. **One convention at the API:** every colour a caller hands void3d — texels, vertex colours, material colours, light colours — is sRGB-encoded, as its textures already are, and every scalar (a light's power, a falloff, a ramp level) is linear and never converted; the glTF loader converts the spec's linear `baseColorFactor` and `COLOR_0` to that convention at load, the CPU `linear2srgb` exact, and base-colour texels stay as stored, authored sRGB. **Every program that lights** — the core's `Lit` and `LitTextured`, the billboards' lit form, and the pixel-art preset's lit and toon programs — decodes its colour inputs to linear, lights in linear (the toon ramp quantizes the linear light term; M12's saturation stays Heaps' gamma-space matrix on the tinted surface, before the decode), and encodes the stored colour back. Every target, the post pass, the outline, the fog, the palette LUT of authored bytes, `Copy` and `Blit`, the shared screen pass and void2d's `end2d` keep gamma-encoded bytes, and no `src/gpu/` file moves: **void2d's own drawing sees nothing — of its 82 D3D11 goldens the 80 that draw no 3D stayed byte-identical, and the two `mixed/void3d*Target` scenes, which render this layer's lit content through the shared frame, were re-goldened by this milestone over a proof that names no hash: outside the 3D rect byte-identical to the old goldens, the rect equal to a fresh out-of-band capture of the same lit content (delta 0 opaque, 1 translucent), both backends green after it** — the row's first draft claimed all 82 and the web gate corrected it. The conversion rides void3d's own programs, as Heaps' PBR shaders carry theirs, and is the same arithmetic on every backend, where the format-based route is not (sokol has `SG_PIXELFORMAT_SRGB8A8`, but GL writes it through `GL_FRAMEBUFFER_SRGB`, `deps/sokol/sokol_gfx.h:12086`, `:12150-12152`, and the door's `PixelFormat` has no sRGB member — void2d's). Acceptance: red before — the M23 fixture's factor quad reads (128, 64, 128) against the spec's curve (measured, "Still missing after M23"); green after — the factor and `COLOR_0` quads read exactly (188, 137, 188) through both presets, the pair held at the hinge points both references share (0, 0.04045, 0.0031308, 1) with round-trip identity over a grid; each moved capture re-baselined in its own commit with its magnitude named, the unlit paths (copy, blit, the outline's edges) byte-identical, the count of moved hashes among the 72 in the as-built; no allocation or copy on the frame path, the CPU encode running at load only; the arm64 .so builds. Not in this row: tonemapping and exposure (Bevy's `TonyMcMapface` default, `bevy_render/src/view/mod.rs:324-325`, and Blender exposure belong to its HDR pipeline; Heaps' fwd has none and these targets are LDR); sRGB pixel formats at the door and an sRGB swapchain (`sapp_desc.srgb`); mipmaps and anisotropy; alpha as a material's (MASK, BLEND — the next row); void2d's own colour handling. Existing mechanisms: the shader blocks' colour math (M12's `@block saturation`), `math3d.ms`'s pinned colour functions, M23's loader paths | generality: glTF content that matches a spec viewer, lit looks that survive a palette swap; unblocks `gltf-real-export-not-exercised` on colour | **done**, 1148 suite tests, 84 abort programs and 98 abort cases, no new gate stage, 61 of 72 hashes and 2 of 82 goldens re-baselined |
| M27 | Heaps at `b9aa6dcbb2307b03c1f435e87bdb036060100984`: `h3d/mat/Texture.hx:257` and `:282` — the `Target` flag gates allocation and clear paths only, a target texture is sampled like any other, with no sampling-time semantics (`h3d/mat/Data.hx:82`); h2d's own targets are straight-alpha RGBA, premultiplied only inside filter compositing (`h2d/RenderContext.hx:384-426` `pushTarget`, `:621-629` — `Alpha` blends `SrcAlpha` for RGB and forces the alpha source to `One`, `inFilterBlend` is what turns the source to premultiplied) — void2d's targets differ from Heaps here by its own closed decision, and that is the boundary this row settles: a void2d target holds **gamma-encoded premultiplied RGBA8**, the clear multiplied by alpha, measured corner (0,0,0,0) and half-red (128,0,0,128) (`docs/NEON.md` items 1 and 5, void2d's reading). Bevy at `157e1ce6bc66fadca9f57260c18a16d743c11ed5`: `examples/ui/render_ui_to_texture.rs:42` makes the UI target `Image::new_target_texture(512, 512, TextureFormat::Bgra8UnormSrgb)` — a UI target carries sRGB encoding — and `:51-57` points a `Camera2d` at `RenderTarget::Image`, the texture a material then samples. three.js at `d4ea9b9`: `src/core/RenderTarget.js:31` and `:146-158` (a render-target texture defaults to `NoColorSpace` and comes back exactly as written — the anti-shape that says a gamma-encoded target must decode explicitly); `src/renderers/webgl/WebGLState.js:644-706` (a `premultipliedAlpha` material blends `ONE, ONE_MINUS_SRC_ALPHA` where a straight one blends `SRC_ALPHA, ONE_MINUS_SRC_ALPHA`); `src/renderers/shaders/ShaderChunk/premultiplied_alpha_fragment.glsl.js:2-5` (three premultiplies at the fragment OUTPUT, never in texture storage); `src/nodes/display/RenderOutputNode.js:115-137` (the WebGPU output node's order: unpremultiply, tone map, colour-space convert, re-premultiply — unpremultiply before the conversion is the order this row takes) | A material's texture that is a render target, and the boundary's alpha and colour space settled (NEON items 2 and 5). **The asset:** a context texture whose image is a render target — the material names it through the same checked `TextureId` as an uploaded image (M22's third asset), the context pins the target it was made from, and a resize that remakes the target's image is seen by the new image/attachment id it produces and re-bound, the `TextureId` staying valid the while: `RenderTarget.generation` names the GPU context and does not move on a resize, so the row keys on the image, not on the generation. **The boundary rule (item 5's answer):** premultiplied input is explicitly declared on the material or texture handle, never inferred. The program that samples that declared path unpremultiplies in the stored space and then decodes — `srgbToLinear(rgb / a)` with `a` read raw, `a == 0` contributing nothing. After lighting and sRGB encoding, the shader multiplies its output RGB by the final output alpha, and the material blends `ONE, ONE_MINUS_SRC_ALPHA` through the shared `BlendMode`: three's order (unpremultiply, convert, re-premultiply), with re-premultiplication at fragment output, never supplied by the blend factors or applied to the stored bytes. The lit programs' straight-alpha path is unchanged, and today's bug is named as the red: `litTexturedFs` in both shader files reads `texel.rgb` as straight before `srgbToLinear`, so a premultiplied half-red texel decodes to a linear 0.216 where the boundary's answer is 1.0. Acceptance: the half-alpha half-red texel (128, 0, 0, 128) sampled through the new path yields a straight gamma (255, 0, 0) and a linear albedo of exactly 1.0, pinned headless and from a readback of a target drawn into a scene; with identity lighting and colour, its premultiplied output over black is red 128, not 255, and zero alpha contributes nothing; a resize mid-run keeps the material drawing (the id survives, the image rebinds), a context loss rebuilds it (M5's generation), and the pin and hold counts are unchanged by either; every standing capture byte-identical (the new path is additive). Not in this row: drawing a `Scene2D` into the target (NEON item 1, void2d's); the unlit textured program itself (M28; this row adds its premultiplied twin); MASK/BLEND as a material's alpha; mipmaps. Existing mechanisms: M22's `TextureId` and holders, M26's `@block colorSpace`, M18's shared frame, void2d's premultiplied targets and `BlendMode` | Neon: UI on a mesh; generality: any screen, mirror or video surface drawn by one layer and sampled by this one | **done**, 1186 tests, four premultiplied programs (core + MRT twins), no new baseline |
| M28 | Heaps at `b9aa6dcbb2307b03c1f435e87bdb036060100984`: `h3d/mat/Pass.hx:22` (`@:bits enableLights`) and `h3d/pass/Output.hx:38-44` — `enableLights && lightSystem != null` is what splices `lightSystem.computeLight`'s shaders into the pass's list, so `false` simply skips the splice: no light shader, no light uniforms, the material still textured and coloured. three.js at `d4ea9b9`: `src/materials/MeshBasicMaterial.js:9` and `:14` — "This material is not affected by lights", the unlit textured material as a first-class thing beside the lit one. Bevy at `157e1ce6bc66fadca9f57260c18a16d743c11ed5`: `bevy_pbr/src/pbr_material.rs:677` (`pub unlit: bool`) and `:1109` (`if self.unlit` skips the lighting terms), the flag on the material, not the scene | A textured program without lights (NEON item 3). A core `Program.UnlitTextured` in Heaps' `enableLights=false` shape: it samples the texture, multiplies the material's colour and the vertex colour, and skips lighting entirely — no light block declared, so the cache's uniform-slot reflection binds none (the particle program's precedent), and M26's excursion rides the round trip: decode the colour inputs, multiply in linear, encode back, which under identity light is the identity — a screen in a dark scene keeps its authored bytes. The material chooses it like any program (M14's map); target texture input follows M27's later boundary rule. Acceptance: a textured quad under a scene whose sun and ambient are zeroed draws byte-identically to the same quad under full light (the lit twins darken, this does not); the emitted pipeline binds no light slot; every standing capture byte-identical against its current baseline. Not in this row: emissive and occlusion maps; fog on the unlit path (the pixel-art post's fog stays a preset look parameter). The pixel-art map requires the MRT twin, with the normal/depth output and full model/normal matrix. Existing mechanisms: M14's program map and per-program slot reflection, M22's textured layout, M26's colour block | Neon: a sign or screen that must not be darkened by the scene; generality: decals, UI textures in the world | **done**, 1157 tests, core + MRT programs, no new baseline; raw full gate style-only red then light style PASS |
| M29 | three.js at `d4ea9b9`: `src/objects/Mesh.js:460-495` — `checkGeometryIntersection` takes the hit's barycentric coordinate from `Triangle.getInterpolation`-style intersection and `src/math/Triangle.js:195-212` — `getInterpolatedAttribute` weights the three vertices' attribute values by the barycoord and sums, which is how three's Raycaster answers `intersection.uv` for every attribute a mesh carries. Heaps at `b9aa6dcbb2307b03c1f435e87bdb036060100984`: `h3d/scene/Interactive.hx:62` — a hit carries `hitPoint: h3d.Vector4` and nothing else; Heaps' picking never exposes a UV, which is the lack this row fills on three's shape | The UV of a pick hit (NEON item 4). `PickHit` carries the hit triangle's interpolated UV: the same barycentric weights that `MeshData.rayIntersection` already computes for the intersection weight the hit triangle's `TEXCOORD_0` values, three's `getInterpolatedAttribute` in scalar form; a mesh recorded without UVs (M22's layout is per-mesh) answers `uv == null` rather than a refusal, the hit itself standing. Picking reads the CPU tables it already reads (`pickNearest` since M25), so the interpolation is CPU arithmetic, pinned headless against three's formula on hand-set triangles. Acceptance: taps across a textured quad read back the pressed texel (the tap point's UV names the texel, checked against the drawn frame — Neon's use exactly); the interpolation pinned to 1e-6 on degenerate-free triangles including shared vertices; a no-UV mesh answers the distinguished value while its hit, distance and point are unchanged. Not in this row: a second UV set (none exists), the hit's interpolated normal or colour, hover semantics. Existing mechanisms: M10's `pickNearest` and triangle test, M22's UV layout recorded per mesh | Neon: a press on a mesh becomes a pixel of its texture; generality: retargeted hits on atlas-packed geometry | **done**, 1157 suite tests, four new behavior cases, no new baseline |
| M30 | Heaps at `b9aa6dcbb2307b03c1f435e87bdb036060100984`: `h3d/Camera.hx` `makeCameraMatrix:346-354` normalizes target-minus-position and the up-derived right axis; `h3d/scene/Scene.hx:75` owns a camera value separate from graph objects. `CameraController.hx` `syncCamera:227-241` writes spherical position, target and FOV, **not an Object world matrix**. three.js at `d4ea9b9`: `src/cameras/Camera.js:18` makes Camera an Object3D; `:116-126` excludes world scale from its inverse | Full world orientation including roll (NEON item 6), via `camera.ms` `Camera3D.fromWorld` and `scene/cameras.ms` `cameraOf`. The existing Group node carries a side binding, not a new NodeKind; active registration selects it after the existing `syncWorld`. Keep the old yaw/pitch request path, reject ambiguous simultaneous pose representations, and report a removed active node rather than use a stale matrix. Acceptance: rig/manual captures identical under translated/rolled parents and excluded scale; inactive registration preserves the default view; removed/closed/misbound nodes fail loudly. The pixel-art refusal is conditional on a demonstrated unsupported case: rolled camera-axis texel snapping works in the actual consumer, so no artificial refusal is added. Both projections share the same camera form. Not multiple ordered cameras, smooth follow, or controller input. Existing mechanisms: M21's view resolution, M6's world synchronization, M25's scene ownership | Neon camera mounts; generic cutscene and vehicle rigs | **done**, 1168 tests; final full gate GREEN, three unchanged known skips, no new baseline |
| M31 | react-three-fiber at `d604b18`: `packages/fiber/src/core/reconciler.tsx:161` — `createInstance` allocates the instance with no parent; `:203` — the object is constructed and linked in `handleContainerEffects`, deferred until the tree is complete; `:270` — `insertBefore` splices a keyed move in place, and a keyed list never removes and re-adds what it can move; `:310` — `removeChild`. Heaps at `b9aa6dcbb2307b03c1f435e87bdb036060100984`: `h3d/scene/Object.hx:539-566` — `addChildAt` takes the index, and on an object that already has a parent silently removes it from the old one and inserts it at the new index, the allocation and everything the object holds preserved; `:605-611` — `removeChild`. three.js at `d4ea9b9`: `src/core/Object3D.js:874-896` — `attach` re-parents while preserving the world transform; Heaps keeps the LOCAL transform on a move, and this row follows Heaps, the divergence named | Create a node before its parent, and move it — with its place among its siblings (NEON item 7). Nodes exist detached: every `add*Node` accepts no parent (a detached node lives in its scene's tables, syncs nothing, draws nothing — Heaps' allocated-but-unparented object), so a host creates first and attaches later, r3f's order. `attach(parent, node)` is the move: the node leaves its old parent's row and enters the new one's, and everything it holds survives — its pin, a bound animation, a material's holds — with no release and no re-add (r3f's splice, Heaps' silent move); `insertBefore(parent, node, before)` is `addChildAt`'s index: it places the node among its siblings, and the position is observable in void3d — the draw list's own words are "sibling order is draw order, and the draw list is what decides overdraw" (`scene/drawList.ms`, `collectDrawList`'s reverse push), and `sortBackToFront` is a stable insertion sort where "items at the same depth keep their order" (`passList.ms:85-87`), so equal-depth transparent items and opaque overdraw both follow the sibling index. A node of another scene is refused by name (`requireOwn`), the scene root refuses to be attached, and a cycle refuses as `addChild`'s check does today; `before` naming a node that is not a child of `parent` stops by name. Acceptance: the red is today's remove-and-add measured — a moved node's pin is released and a bound animation is dropped by the move, and the row's test shows both surviving `attach`; a subtree moved between parents draws byte-identically to one built in place; two equal-depth blended quads whose sibling index is swapped by `insertBefore` flip their draw order (read back), which is the keyed-list move Neon makes; the detached node's tables, holds and bounds are live the moment it attaches; abort cases for the foreign scene, the root, the cycle and the misplaced `before`. Not in this row: world-preserving attach (three's `attach` — Heaps keeps local, and so does void); moving a node's subtree into another scene (cross-scene stays refused); z-reordering by depth key (the sibling index is the only order void3d has). Existing mechanisms: M25's owners and `requireOwn`, M17's pins and holds, M6's tree, `collectDrawList`'s sibling order and `sortBackToFront`'s stability | Neon: the Host's create-then-attach, keyed moves and `insertBefore`, all native; generality: reparenting under a moving vehicle, scene graph editors, list reordering | **done**, 1176 tests; both presets 8 RGBA pairs + two negative controls, 21 named stops, final full gate GREEN |
| M32 | Heaps at `b9aa6dcbb2307b03c1f435e87bdb036060100984`: `h3d/scene/fwd/Renderer.hx:64-82` — `render()` draws `default`, then `alpha` back to front, then `additive`, each through `renderPass(defaultPass, get(name))` into the colour output, while the `depth` and `normal` maps come from passes of their own that translucent objects do not join; `h3d/mat/Material.hx:132-148` — `set_blendMode` is what puts a blended material in the `alpha` or `additive` list. sokol (vendored): `_sg_pass_action_defaults` (`deps/sokol/sokol_gfx.h:9295-9326`) stores colour and discards depth unless told otherwise; Metal (`:17068`) and WebGPU (`:19710`) honour the discard, GLES3 only for the swapchain's depth (`:12279`); the GL backend has no per-attachment blend and no independent write mask on WebGL2 (`:10626-10630`, `:11774`, `:12405-12466`) | Blended materials stay out of the pixel-art preset's normal/depth attachment (found at M27, pre-existing). The preset draws `Phase.Opaque` into its MRT pass and `Phase.Alpha` / `Phase.Additive` in a second pass over colour 0 and the depth attachment alone, both loaded; the core gains `drawPhase` (one list, Heaps' `renderPass`) and `phaseCount`. A depth attachment names its store action (`StoreAction`, sokol's own field) so the second pass loads what the first wrote; a blended material in `Phase.Opaque` refuses the pixel-art frame by name (`BlendedOpaque`), since that list still writes the normal attachment, and so does a depth-writing translucent material while the post pass samples the depth attachment (`TranslucentDepthWrite`). Not a door policy: the SENT BACK draft masked attachments 1+ in `door.c`, which WebGL2 silently drops | Neon: UI, glass and particles over a pixel-art scene without outline and fog artefacts; generality: any MRT preset with translucent content | **done**, see "M32 as built" |

### Roadmap from M33: a URG-class game (2026-10-05)

The human set the direction on 2026-10-05: with no roadmap of its own, void3d builds toward
what a game like URG needs (`~/projects/urg/godot`, Under Realm: a Godot 4.5 GL Compatibility,
3D turn-based card game). URG is the consumer this is measured against, never a source: its
code and assets stay out of Void, and every row is a primitive any game of the class needs.
The survey (2026-10-05, the live graph `scenes/duel.tscn` + `duel_base.tscn`) found:

- one directional light with shadows on (atlas 2048, opacity 0.8, shadow-only casters, a
  per-node off switch), four point lights without shadows, no ambient, fog, glow or post, a
  linear tonemap at exposure 1.5;
- one fixed perspective camera (authored FOV 35, refitted on resize), plus a tutorial-only
  second camera drawing a layer mask into a transparent target composited over the screen;
- translucency dominates: 22 of 44 standard materials alpha-blend (21 additive, unshaded,
  vertex-coloured), about 6 cut by discard, the card shaders blend; draw order is forced by
  `render_priority` (-128 to 127) and a `sorting_offset` on every card and effect;
- 8 shaders driven by time: scrolling and rotating UVs, noise dissolve with an emissive edge,
  front/back texture by facing, additive procedural fbm;
- 24 particle emitters, at most 520 alive: sphere, box, ring and point shapes, scale, colour and
  alpha curves, gravity, damping, turbulence, view-depth order; no collision, no sub-emitters;
- FBX models (converted offline here), node animation only, no skinning; a tower with two
  surfaces (opaque + blended); emission on 12 materials, normal maps on 3;
- every card a 450×575 transparent render target on a quad (void2d `drawTarget` + M27–M29),
  two Label3D (billboard, outline 5), MSDF text;
- no MSAA, FXAA, screen texture, decals, probes or lightmaps. A depth read for soft particles is
  declared (`transparent.gdshader:62,123`) and never runs: `proximity_fade` is off everywhere.

Rows, in order. A row's dependency is why it sits where it does.

| Row | Reference | What | Needed by |
|---|---|---|---|
| M33 | Heaps `b9aa6dcb` `h3d/mat/Material.hx:3-10` (`DefaultKind`: Opaque, Alpha, AlphaKill, Add, SoftAdd, Hidden), `:265-283` `refreshProps` (the kind decides blend, alpha kill at 0.5, culling, lights, shadows), `:132-148` `set_blendMode` (blend decides pass name and depth write) | **A material's kind.** One declaration derives phase, blend, depth write and, for AlphaKill, a cutout program whose threshold the material's block must hold, so phase and blend can no longer disagree through it (closes M32's follow-up). The explicit `Material.plain` stays for presets | every translucent or cut material; M35 needs it to pick casters and cut them in the shadow pass |
| M34 | Heaps `h3d/mat/Pass.hx:51` (`layer`), `h3d/scene/Renderer.hx:114-125` (lists sort by layer before depth) | **A sort layer inside a phase.** An integer on the material orders items before back-to-front depth, stable within a layer | URG forces order on nearly every card and effect; **done**, see "M34 as built" |
| M35a | Heaps `b9aa6dcb` `hxsl/Shader.hx:72-111` (`updateConstantsFinal`: constants select one variant), `h3d/shader/Texture.hx:11,26` (`killAlpha`); Bevy `157e1ce6` `bevy_pbr/src/render/mesh.rs:3093-3142` (`MeshPipelineKey`), `:3388` (`specialize`); the shady study (2026-10-06) | **A program key.** `gpu3d.ms` / `ProgramKey`, keyed materials and `programKeys.txt` replace hand-written twins and M14's `ProgramMap`. sokol-shdc compiles the declared set offline; `PipelineKey.program` stays a door id. **Done**, native gate 312 PASS / 0 FAIL; see "M35a as built" | M35 shadow receive, M36 dissolve, M37 normal and emission maps add a bit and declare keys, not a twin per program |
| M35 | Heaps `h3d/pass/DirShadowMap.hx` (`calcShadowBounds:53`, `draw:300`), `h3d/pass/Shadows.hx:24-33` (size, mode, bias), `h3d/shader/DirShadow.hx`, `h3d/mat/Material.hx:27-28,83-105` (`castShadows`, `receiveShadows`) | **A directional shadow map.** A depth-only pass from the light into a target sized by the caller, sampled by lit programs with a bias and an opacity; per-material cast and receive, a shadow-only caster. Must sample on GLES3/WebGL2 (depth texture path, M3 notes); a new shader keeps the highp qualifiers sokol-shdc writes on every variable (its `precision mediump float` line is only SPIRV-Cross's default). Shadow receive is a key bit, after M35a. **Done**; see "M35 as built" | the one sun in URG; any outdoor or tabletop scene |
| M36 | Heaps `h3d/mat/Pass.hx:174` `addShader`, `h3d/shader/UVScroll.hx`, `UVDelta.hx` | **Material programs that move.** A frame-time uniform in the scene block, a UV transform/scroll on the material, facing-selected front/back textures, and a noise-threshold dissolve with an edge colour; registered programs over M20's door, not a shader language. **Done**; see "M36 as built" | card surfaces, fire lines, beams, glows |
| M37 | Heaps `h3d/shader/NormalMap.hx`, `h3d/mat/Material.hx:35,174-195` (`normalMap`) | **Emission and normal maps** on the lit textured programs. **Done**; see "M37 as built" | 12 emissive and 3 normal-mapped materials |
| M38 | Heaps `h3d/parts/Data.hx:3-26` (`Value` curves, `Shape`), `h3d/parts/Emitter.hx` | **Particle parity** on M11's emitter: sphere, box, ring and point shapes, scale/colour/alpha over life, gravity, damping, turbulence, view-depth order. No collision, no sub-emitters (URG uses neither). **Done**; see "M38 as built" | torches, card effects |
| M39 | glTF 2.0 spec (meshes with several primitives, `material.pbrMetallicRoughness.baseColorTexture`, `emissiveTexture`, `normalTexture` and `TANGENT`); M8/M23 as built | **Fuller glTF**: several primitives and materials per mesh, base colour, emissive and normal textures. FBX stays an offline conversion **Done**; see "M39 as built" | a two-surface prop; any exported model |
| M40 | three.js `d4ea9b9` `src/core/Layers.js:13-100`, `src/renderers/WebGLRenderer.js:1877` (`object.layers.test(camera.layers)`) | **Visibility layers and a second camera** drawn into a target with a transparent clear, composited by the caller **Done**; see "M40 as built" | highlight and tutorial overlays, minimaps, portraits |
| M41 | void2d label → `drawTarget` → M27 target texture → billboard | **Text in the world**: a billboard label from a void2d scene, outline when void2d has it **Done**; see "M41 as built" | damage popups, labels |
| M42 | void2d P6 item 2 (Heaps-style `src/gpu` texture owner) | **void3d texture slots hold the `src/gpu` texture owner** and re-upload on device loss, as void2d does; after that lands **Done**; see "M42 as built" | every layer recovering textures the same way |
| M43 | three.js `d4ea9b9` `src/core/Object3D.js:327` (`renderOrder`), `src/renderers/webgl/WebGLRenderLists.js:7-9,37-39` (lists sort by `renderOrder` before z); Unity `Renderer.sortingOrder`; Unreal translucency sort priority. Heaps has only the material's `Pass.layer` (M34) | **A per-item render order**: an integer on the node/item, sorting after the material's layer and before depth, writable per frame without a new material. **NEW MECHANISM** against Heaps, backed by three references; Godot's world-unit `sorting_offset` bias is not built (URG maps it to an order) **Done**; see "M43 as built" | cards in a hand reordered every frame (URG `helpers/card_sorting_helper.gd:30`), UI on meshes, overlays, decals |
| M44 | — | **A URG-class sample**: a board, cards as render targets on quads, a sun with shadows, torches, particles, a card dissolve, a highlight overlay; placeholder assets, built only from Void; the end-to-end consumer of M33–M43 **Done**; see "M44 as built" | the proof |

Not planned until a consumer reads it: a depth texture for translucent materials (soft
particles), particle collision, MSAA. Exposure is one scale on the output; the sample bakes it.

Particle lifetime alpha fade is a separate follow-up, accepted on native D3D11 and GL
core: see "Particle alpha fade, as built". It replaces the unconditional half-alpha
cutoff with the billboard row's explicit cutout idiom; no sampled-depth or pass-order addition.

### M2 as built

- **Bridge.** `gpu3d.c` turns flat arrays into `sg_*_desc` and nothing else: a program table (`Program` → `*_shader_desc(sg_query_backend())`), three vertex layouts (`Lit`, `Billboard` with an instance buffer in slot 1, `Fullscreen`), and ordinal → sokol tables for every enum, each with a `_Static_assert` on its length against the MetaScript enum (order is still kept by hand). Descriptor layouts are `static const int32_t` in `gpu3d.h`, the one form of constant msc imports from a header. Front faces are CCW.
- **MetaScript side.** `gpu3d.ms` (enums, uniform slots, thin wrappers), `pass.ms` (`RenderState`: culling, depth, blend, colorMask, `setBlendMode`; `bits()`/`fromBits` like `Pass.bits`/`loadBits`), `target.ms` (`RenderTarget` with attachment + optional texture view, `Sampler`, attachments with load/clear, `TargetLayout`, `beginPass`), `pipelineCache.ms` (`PipelineKey`, 64 bits = layout, program, target formats, state bits, decodable back into its parts; lazy `pipelineFor`), `material.ms` (program + render state + textures + uniform block), `draw/` (`GpuMesh`, `DrawItem`, `DrawContext` with a uniform pool sized once, `drawItems`).
- **Diagnostics.** `toString` on `RenderState`, `TargetLayout` and `PipelineKey` prints one line (`program=Billboard layout=Billboard colors=Rgba8,Rgba8 depth=Depth sampleCount=1 culling=None …`), the role of Heaps' `CachedPipeline.getFields`: when a cache miss is unexpected, print both keys. It allocates, so it stays out of the frame loop.
- **Rebuild after context loss.** Targets keep size and format, samplers keep their settings, the pipeline cache keeps its keys (`forgetPipelines` drops handles, the next `pipelineFor` rebuilds). Meshes and data textures are uploaded from buffers the spike does not keep; their CPU copies come with M5.
- **Not yet used:** `DrawItem.world` (the programs take world-space vertices; the model matrix comes with M6), index buffers (M5 adds the pipeline index type), `Face.Both`, stencil, per-target color masks.
- **Acceptance.** The campfire's setup and frame order were in `src/examples/campfirePasses.ms` (replaced by the renderer in M3); `pass3d.c/.h` are deleted. A D3D11 readback of the resolved swapchain at 1280×720, frames 1, 6, 11 and 16 (different flicker and flame frames), is byte-identical before and after. The cache creates 4 pipelines over the run (grass and flame share one). The arm64 Android `.so` builds.

### M3 as built

- **Core and preset, as in Heaps.** Heaps splits its renderer into a base that draws nothing (`h3d.scene.Renderer`: pass lists, sorting, targets, `effects`), presets built on it (`fwd.Renderer`, `pbr.Renderer` with `RenderProps`; a game subclasses one, as `samples/Sao.hx` does for SSAO) and building blocks (`h3d.pass.*`). void3d keeps the same three layers, so Void stays a pure rendering library and no game is favored:
  - **Core** (`renderer.ms`, `scene/Renderer`). `Renderer` owns the pass lists, the camera and light uniform blocks, the screen triangle and the GPU context bookkeeping. A preset calls `beginFrame` (adopts a new context, uploads camera and lights, fills and sorts the pass lists; returns true when the preset must rebuild its own GPU objects), `drawPassLists` (Heaps' default, alpha, additive), `drawScreen` (ScreenFx over the current pass) and `endFrame`, in its own order. It takes a `Span<DrawItem>` and the camera block, never a scene. `markChanged` / `needsFrame` live here.
  - **Pixel-art preset** (`pixelArtRenderer.ms`, in the role of `scene/fwd/Renderer`). `PixelArtRenderer` wraps the core and owns the four low-res targets (color, normal, depth, post), the sampler, the palette LUT and the post/blit materials. `renderFrame(renderer, context, items, camera, lights, view)` runs the stages of `planStages(settings)`: `Scene` (the core's pass lists into MRT color + normal with a depth attachment), `Post`, `Blit`. `PixelArtSettings` and `PixelArtLook` (outline, fog, background) and the palette are all the caller's; Hibernal's numbers are only the defaults of `PixelArtSettings.full()`. `PixelArtRenderer.create` reserves `PIXEL_ART_UNIFORM_LENGTH` floats (core blocks included) and makes no GPU object; the first frame does.
  - **Building blocks**: `passList.ms`, `screenFx.ms`, `blit.ms`, `palette.ms` below, usable by any other preset.
- **Why composition, and where polymorphism goes.** Nothing calls "some renderer" yet: Hibernal and the campfire use `PixelArtRenderer` directly, so there is no polymorphic call site and the preset simply calls the core's functions (static calls, no allocation, value types throughout). Heaps' `process()` → abstract `render()` is the only template method in its base; here `beginFrame`/`endFrame` are its preamble and epilogue and the preset's `renderFrame` is `render()`. The static form of that template method (a generic `runFrame<P>(ref core, ref preset: P)` calling an exported extension on `P`) does not build on 0.2.53 (see "Waiting on a newer msc"). Polymorphism arrives with `h3d.impl.RendererFX` (M11: desaturation for a Fading pet, later bloom): effects plugged into the steps of any preset, a heterogeneous list at runtime, so an `interface` with function-typed fields as Neon's `Host` seam does, or a discriminated union if void3d keeps the set closed. Decided when M11 lands.
- **Pass lists** (`passList.ms`, from `pass/PassList`). `Material.phase` (`Opaque`, `Alpha`, `Additive`: fwd.Renderer's "default", "alpha", "additive") picks the list; `collect` keeps item order, `sortBackToFront` is `depthSort` (stable insertion sort on clip z of the item's world translation). Index storage grows only with the item count. Sorting has nothing to do until M6 fills `DrawItem.world`.
- **Screen passes** (`screenFx.ms`, from `pass/ScreenFx`, `Copy`, `Outline`). A screen effect is an ordinary `Material` on the `Fullscreen` layout drawn as one item over one triangle, so it goes through the pipeline cache like the scene. Materials now carry four textures and two samplers.
- **Post pass**, one program (`postFs`): outline from depth + normal edges, depth fog, then palette quantization, which reads only the outlined pixel, so one pass is enough. `features` switches outline, palette and the depth source per frame through uniforms; no switch makes a new pipeline.
- **Palette LUT** (`palette.ms`). `levels`³ cells (16 by default, up to 32) stored `levels²` × `levels`, cell (r, g, b) at x = r + b·levels, y = g; the post shader rounds each channel to a level and fetches. `fill` maps every cell to the nearest palette color (0xRRGGBB, weighted squared RGB 2:4:3, first wins a tie) into CPU pixels; `upload` sends them to one dynamic image, so a palette swap rewrites pixels and never touches a pipeline. An unfilled LUT is the identity at its level count. `setPalette` fills; the `palette` setting turns it on.
- **Blit** (`blit.ms`). `lowResView(framebuffer, shortSide, divisor, margin)`: scale = max(1, short side / 360) × divisor, the target covers the framebuffer rounded up to whole texels plus `margin` on every side, the overhang is split between both sides. `withRemainder(x, y)` adds the camera's snap remainder (true minus snapped position, low-res texels along the camera's right and up, each in [0, 1)) as `remainder × scale` framebuffer pixels; up is −y, as rows run down on every backend since 2026-12-24 (its last parameter, for rows that run up, stays until the callers outside void drop it). M4 supplies the remainder and sets `margin: 1`, and adds `texelAt` / `framebufferAt` so the shader's `texel = floor((fragment + offset) / scale)` is written once and the camera reads it back the other way. The blit writes alpha 1.
- **Preview** (`PixelArtSettings.preview()`, RENDERER-BRIEF §4.1): half resolution (180×400 at 6× on 1080×2400) and no outline, same palette and pipelines. `postPass: false` goes further: the blit reads the scene color directly, with no outline, fog or palette. Frame rate stays the host's.
- **Nothing changed** (V6). The core's `needsFrame()` is true after `markChanged` (which the scene calls until M6 tracks its own dirty state) or on a new GPU context; the preset's `needsFrame(view)` adds any setting, look or palette change and a new view (size or sub-pixel offset). `endFrame` clears it.
- **Acceptance.** With the palette off, a D3D11 readback of the campfire (1280×720, frames 1, 6, 11, 16) is byte-identical to M2 and to the pre-M2 images. With the sample night palette (`CAMPFIRE_PALETTE`, 21 colors) the frames are quantized as expected and stable across runs. Preview, `postPass: false` and `DepthSource.DepthTexture` were each captured and render correctly. The arm64 Android `.so` builds. `campfirePasses.ms` is deleted; the campfire's materials and meshes moved into `campfireScene.ms`, which calls the renderer (`configureCampfire(settings, palette)` selects a configuration for the checks).
- **On the new sokol pin.** After merging into `main`, which moved sokol to `2e75443d`, the gate ran again on that pin (C objects evicted from both msc caches first): tests pass, and all five campfire configurations read back byte-identical to the `6c3fa5ac` images; the arm64 `.so` builds.
- **HLSL note.** fxc warns `X4000: use of potentially uninitialized variable (depthAt)` when it inlines the post shader's `depthAt` into the edge loop; the generated HLSL initializes the variable on every path and the output is unaffected.

### M4 as built

- **Two structs, request and result.** `OrthoCamera` is what the caller wants: a `target`, a fixed `yaw`/`pitch`, `worldPerTexel` (world units one low-res texel covers), `nearPlane`/`farPlane` and a `snap` flag. `resolve(texelWidth, texelHeight)` returns a `CameraView`: the snapped eye and its basis, the `viewProj` the scene programs read, and the remainder the snap left over. Keeping them apart is the whole point — "where the camera wants to be" moves smoothly, "where it renders from" only ever sits on a texel.
- **No eye distance.** An orthographic camera has no position along its view direction: sliding it there moves the clip planes and nothing else. So the target *is* the eye, and `nearPlane`/`farPlane` say what is visible in front of and behind it (the campfire's spike camera, at distance 50 with a depth range of 100, is `nearPlane: -50, farPlane: 50`). Dropping the distance also removed a ~1.5e-7 phantom translation in the matrix, which was enough to flip 64 framebuffer pixels of the acceptance image.
- **The port.** `basisOf` is Heaps' lookAt basis with world up at +Y, written as trigonometry so the axes are unit-length with no normalize; `makeCameraMatrix` is the transposed lookAt; `orthoBounds` + `projectionMatrix` are `makeFrustumMatrix`'s `orthoBounds` branch; `viewProj = cameraMatrix * projection` with math3d's row-vector product. Heaps' `rightHanded` negates the camera matrix's third column and negates the projection's z back; both are folded away, so the third column is the view direction and z maps `[near, far]` onto `[0, 1]`. The result is Heaps with `rightHanded = true`.
- **The snap** (RENDERER-BRIEF §3.3). The grid is the camera's own: the eye's components along `right` and `up` are measured in texels and floored, and the component along `forward` is left alone. `remainder = true − snapped`, in texels, in `[0, 1)` by construction — a float minus its own floor is exact, in both directions. The caller passes it to `viewFor`, the blit shifts the image back by `remainder × scale`, and the two cancel: `cameraCheck.ms` projects a world point through the snapped view with the shifted blit and through the unsnapped view with the plain blit, in both row orders, and gets the same framebuffer pixel. That test is what pins M3's `withRemainder` sign convention to M4's definition of the remainder.
- **`project` and `rayFromScreen` speak framebuffer pixels**, not texels, because a tap arrives in framebuffer pixels. Both go through the blit's own mapping (`blit.ms` `texelAt` / `framebufferAt`, the shader's formula minus its floor), so the screen mapping is stated once and never restated against the shader. `rayFromScreen` inverts the viewProj and takes the points at z 0 and 1, as Heaps does; orthographic, so the direction is the view direction for every pixel, and reading it off the matrix anyway is what checks the matrix. `Ray` lives here until M10 gives it a module with the intersection tests.
- **`margin: 1` is the caller's, not `full()`'s.** A remainder shifts the image by up to a texel, so a snapping camera needs one texel of margin or the blit clamps and smears the outermost row. It is still not the default of `PixelArtSettings.full()`: the margin changes the low-res target size and therefore every pixel of the image, so making it default would silently change the output of a caller with a static camera, or one that snaps in its own way. `full()` stays the plain full-fidelity preset and a snapping caller writes `{ ...PixelArtSettings.full(), margin: 1 }`, which the camera picks up on its own — the ortho extents come from the target size, so the extra texel is rendered rather than invented (tested).
- **No module-level buffer.** The spike's `camera.ms` owned a `vertexParams: Vec<float32>` that every caller wrote through; `writeCameraBlock(view, out)` writes into the caller's span instead, and `CAMERA_BLOCK_LENGTH` is asserted against gpu3d's `VERTEX_UNIFORM_LENGTH` in the tests. Nothing in the camera allocates or touches the GPU, so a lost context costs it nothing and all twelve tests run headless.
- **The campfire** gets `configureCampfireCamera(snap, panPerFrame)` and builds its camera from `worldPerTexel`. The low-res size does not depend on the camera, so the frame makes the view twice: once with a zero remainder to learn the texel grid, once with the remainder the snap left.
- **Acceptance, no regression.** With `snap: false` and `margin: 0` all five capture configurations of M2 and M3 read back **byte-identical**: the palette-off frames 1, 6, 11, 16 against the pre-M2 `before_*`, the palette frames against `m3palette_*`, and preview, `postPass: false` and `DepthTexture` against their M3 images. Three of the 24 camera-block floats differ from the spike's by one ulp — the spike divided where a matrix product multiplies by a reciprocal — and no pixel moves. The arm64 Android `.so` builds.
- **Acceptance, the snap measured.** The campfire pans 0.3 texel per frame along the camera's right axis for 30 frames, captured with the snap on and off (`out/tmp/capture/campfire{Pan,Shimmer}[Texel].ms`, analysed by `out/tmp/pan/analyze.py`). The campfire re-rolls its flicker every 4 frames, so frames within one group have identical scene content; for each such pair the script searches the integer translation that lines the two up and reports the residual. **Snap on:** every pair is a translation, residual 0 to 176 pixels of 921600 (≤0.02%), and those are isolated single texels on geometry edges — 107 of them spread over 87 rows, at most 5 in any one row. **Snap off:** no pair is a translation at any offset; the best residual is 98k to 364k pixels (11–39%), which is the silhouette re-rasterizing, i.e. the shimmer. The same run at one pixel per texel (`lowResShortSide: 720`, where the swapchain *is* the low-res image) shows the same split: 19–107 pixels against 148k–196k. The measured shift sequence is the other half of the story: with the snap on the image advances by +1, +1, +2 framebuffer pixels over three frames — sub-texel motion at 2× — while with it off it only ever moves in whole texels, +0, +2, +2.
- **What the snap does not buy.** A translated matrix is not bit-identical to the original one, so a hundred-odd texels on geometry edges still flip between frames. That is 1500× smaller than the shimmer it replaces, and it is the same 8-bit knife edge the outline thresholds already sit on (Open questions), not a second mechanism.

### M5 as built

- **Two files, both pure CPU.** `bounds.ms` is `h3d.col.Bounds` and `meshData.ms` is the `h3d.prim.Polygon` role. Neither touches the driver, so both are covered headlessly (47 tests with the review's additions) and both are what a lost GPU context is rebuilt *from*. `src/void3d/mesh.ms` is deleted.
- **`Bounds` is a value struct, not a mutable object.** Heaps' `Bounds` is a class that mutates in place and hands out `clone()`s; here it is two `Vec3` (24 bytes), so it can be a field of `MeshData`, be returned, and be built in a loop without allocating. Empty is Heaps' empty — min at +1e20, max at −1e20 — so the first point lands on both sides and an empty box answers false to every containment test. `contains` keeps Heaps' min-inclusive, max-exclusive rule; `collide` keeps Heaps' touching-counts rule; `transformed` is `transform(m)` over the eight corners, and an empty box stays empty rather than collapsing onto the matrix translation. The builders that accumulate (`addPos`, `addPoint`, `addBounds`) take `ref`. **Heaps' `add` had to become `addBounds`**: a `ref`-receiver free function was not an extension, so it did not arrive with the module import and it competed in the ordinary overload set, where std's `Set.add` / `HashSet.add` already live (card `~/metascript/.inbox/compiler/2026-09-20-ref-receiver-not-an-extension.md`, fixed in msc c85d84fb8: `this ref` is an extension; the card lists every site that gets Heaps' names back).
- **Three places `Bounds` deliberately does not do what Heaps does**, all of them about emptiness. Heaps' `transform` tests empty with an **AND** over the three axes (`Bounds.hx:159`), so a box empty on one axis only is transformed anyway; `isEmpty` here is an **OR**, so `transformed` leaves it alone. Heaps' `add` merges axis by axis with no emptiness test at all (`Bounds.hx:205`), so adding an empty box drags the result out to ±1e20; `addBounds` returns early instead. And Heaps' `getSize` / `dimension` on an empty box answer −2e20 per axis (`Bounds.hx:329`, `:389`) where `size()` and `dimension()` answer zero. All three are the conservative reading and all three are tested; `boundingSphereRadius` diverges for a fourth reason — Heaps squares the edges directly because its floats are 64-bit, and `Bounds.all()` spans 2e20 per axis, whose square is infinity in float32, so the extent is scaled by its longest edge first.
- **Not ported from `Bounds`**, and none of it needed before M10: `rayIntersection`, `inFrustum`, `inFrustumDetails`, `intersection`, `transform3x3`, `addTransform`, `getVolume`, `toSphere`, `getBoundingRadius`, `distanceTo`, `scalePivot`, `scaleCenter`, `load`, `setMin`, `setMax`, `containsSphere`, `addSphere`, `addSpherePos`, and the `Sphere` / `Plane` / `Collider` types they need. `intersection` and `transform3x3` are the two M10 will actually want.
- **`MeshData` interleaves where Heaps parallelises.** `Polygon` keeps `points`, `normals`, `uvs` and `colors` as four arrays and interleaves them in `getCPUBuffer` at upload time; here one `Vec<float32>` in the `Lit` layout (position 3, normal 3, rgba 4) *is* the storage. There is one vertex layout and it is the one the fixed sokol-shdc programs and Hibernal's content have, so the four-array form would buy only a format switch that does not exist. No UVs and no tangents: the `Lit` program has no texture, and `addUVs` / `addTangents` are not ported.
- **Bounds are maintained, not computed on demand.** Heaps' `Polygon.getBounds()` walks the points each time it is asked. Here the builders are the only writers, so every `addVertex` grows `data.bounds` and it cannot go stale. `recomputeBounds` (Heaps' `getBounds`) stays for the one caller that will edit `vertices` itself: a vertex-baked animation frame in M9. A test asserts the two agree on a turned and tilted box.
- **uint16 indices, and the builders are indexed.** `addQuad` writes four vertices and six indices where the spike wrote six vertices — which is what an indexed mesh with per-face normals wants, since a corner cannot be shared across faces anyway. `addBox` is `Cube`'s role (five quads: top and four sides, no underside, as the spike had it) and `addPlane` is `Plane2D`'s, turned into the ground plane a Y-up world wants. **The arithmetic is the spike's, moved rather than rewritten** — the same `sinf`/`cosf` from `src/math/mat4.ms`, the same term order in `toWorld` — so the campfire's vertex floats are bit-identical and the byte-identity below proves the new plumbing rather than new math. 65536 vertices is the cap (`MAX_MESH_VERTICES`); Hibernal's budget is 500 triangles per pet, so a mesh that does not fit is a content constraint, not a reason to widen the format.
- **Index buffers through the bridge.** `gpu3dMakeIndexBuffer(const uint16_t *, int64_t)`, declared in `gpu3d.ms` as an `extern` taking `Span<uint16>` so it lowers to the pointer/length pair rather than the `Borrow` copy (Compiler notes). sokol bakes the index type into the pipeline, so `IndexType { None, Uint16 }` became a descriptor field (`GPU3D_PIPELINE_INDEX_TYPE`, descriptor length 18 → 19) with its own ordinal table and `_Static_assert`, and a bit of the pipeline key.
- **The pipeline key was exactly full, and the indexed flag took the bit next to the vertex layout.** The 64 bits were vertex layout (4) + program (4) + target formats (24) + `RenderState.bits` (32). `VertexLayout` has three members, so the layout field is now three bits and the fourth is `indexed`; `LAYOUT_LIMIT` is the constant that says so and a test holds all three layouts against it. The alternative — a second key word — costs a wider struct and a two-word compare on every cache lookup, for one bit. **The campfire still creates exactly 4 pipelines** (measured), because the `Lit` program is now always drawn indexed: the indexed variant replaced the non-indexed one rather than joining it. D1 replaced this bound on 2026-09-30 (VOID2D.md "D1 as built").
- **CPU data lives in the `DrawContext`, beside the GPU handles.** `meshes` and `meshData` are one index space: `meshData[i]` is the geometry `meshes[i]` was uploaded from, or an empty `MeshData` for a mesh whose buffers its owner keeps (the screen triangle, billboard corners, billboard instances). `addMeshData` takes a copy — a `MeshData` owns two `Vec` and a `Vec` assignment copies — uploads it, and returns the index both tables now share; `addMesh` is unchanged for the other kind and pushes an empty entry to keep the tables parallel. `meshFor(data, vertexBuffer, indexBuffer, generation)` is the pure half of an upload, so what the counts and the indexed flag are is decided by arithmetic a test can check with no GPU.
- **Rebuild is generation-guarded, which is what keeps it from being a leak.** `GpuMesh.generation` is the GPU context its handles belong to. The core's `beginFrame` calls `rebuildMeshes` on the frame that sees a new `contextGeneration`, and that re-uploads only meshes whose handles are older — `isStale(data, generation)` is CPU data plus an older generation. Without the guard the very first frame would re-upload everything: `renderer.generation` starts at 0 and `contextGeneration()` is 1 from the first frame, so frame 1 is always "fresh", and every mesh would have been uploaded twice with the first pair of buffers dropped and never destroyed. Handles are dropped rather than destroyed on a real loss, because after `sg_setup` an old id can already name a new object (Android lifecycle).
- **The campfire is one indexed `MeshData`.** Measured at frame 17: 26 stones, 3 logs and the ground plane give **584 vertices and 876 indices** (292 triangles) where the spike had 876 vertices and no indices — the same 292 triangles, 33% fewer vertices, 35 040 bytes of vertex data down to 23 360 + 1 752. Its bounds are (−40, −0.060, −40) to (40, 4.60, 40); the y minimum is below zero because one log leans past the ground plane. 7 meshes in the context (lit geometry, grass, four flame frames, the screen triangle), of which **1 is rebuildable** — and that one is the whole of the campfire's lit geometry.
- **Acceptance, byte-identical.** All five capture configurations read back byte-identical to their baselines with the campfire rebuilt on `MeshData`, indexed, and drawn through a new pipeline: frames 1, 6, 11 and 16 of palette-off against the pre-M2 `before_*`, palette-on against `m3palette_*`, and preview / `postPass: false` / `DepthTexture` against `m3preview_*`, `m3direct_*`, `m3depth_*`. **484 tests**, 437 before M5. A sixth configuration re-uploads the geometry mid-run and lands on the same `before_*` images. The arm64 Android `.so` builds.
- **On those three baselines.** `m3preview_*`, `m3direct_*` and `m3depth_*` did not exist in this worktree — the M4 worktree's copies were never carried over, and `out/tmp` is gitignored — so the gate was skipping three of its five configurations. They were **taken fresh at `16c6546`**, the M4 tip, before a line of M5 was written, with `GATE_ADOPT=1`. They are pre-M5 images of M4 code, which is exactly what M5 has to preserve, and their content was checked against what M3 claims: 21 distinct colours for preview and for palette-on (the 21-colour sample palette), 933 for `postPass: false` (no palette, no outline), and 3421 for `DepthTexture` against 3056 for the plain frame, which is the ~15% depth-source difference M3 measured. No baseline that existed was replaced. **Say plainly what that check is and is not**: adopting an image and then comparing against it is circular by construction, so it establishes that these three are *plausible* M4 images, not that they are the M4 images. The non-circular evidence — the M4 worktree's own copies — no longer exists. The two baselines that carry the real weight, `before_*` and `m3palette_*`, are the originals and were not touched.
- **The gate** (`scripts/gate3d.sh`, written and committed first, as the M5 brief required). Four stages, one PASS/FAIL/SKIP line each: **prepare** regenerates `out/tmp/campfireScene.ms` and all five capture entries from `src/`, and checks the patch by inverting it — the inverse `sed` has to reproduce the example byte for byte, which is what says nothing but the imports and the one `as int32` was rewritten; **tests**; **capture** builds, runs and `cmp`s all four frames of each of the five configurations, printing `magick compare` AE and PAE when one differs; **android**. A missing baseline is a loud SKIP and never a pass, and `GATE_ADOPT=1` is the only way one gets written. The gate exits 0 on a SKIP and says so in its last line (`GATE GREEN with N skipped stage(s)`), so "green" and "green with skips" are different sentences — M5's numbers below are from a run with **zero** skips. A sixth stage checks the twenty baselines against `docs/baselines3d.sha256`, which is committed: the images are gitignored, so without the manifest nobody could tell six months from now whether the files they hold are the ones a byte-identity claim was made against. The capture entries are generated rather than kept by hand, because an entry that lives only in gitignored `out/tmp` is one bad night from being lost or silently edited. The failure mode that would otherwise be silent is the object cache: `msc build` answers "Up to date" when only a header a compiled `.c` includes has changed, so the gate hashes `shader3d.glsl.h` and `gpu3d.h` together and, when that hash moves, evicts this checkout's build cache and the one global object that mentions `gpu3d`. It did exactly that on the M5 bridge change, and the images still matched. Green end to end in 17.5 s.

**Still missing after M5.** The campfire example's own GPU resources are still not rebuilt after a context loss: the billboard corner buffer, the grass instance buffer, the four flame instance buffers and the two generated textures (tuft, flame). They are the example's data rather than the renderer's, and regenerating them would re-roll the shared `nextRandom()` state and change the image, so closing it needs either kept pixels or a reset seed; M6 rewrites this example onto an `Object3D` tree and is where that belongs. Nothing in the rebuild path has run **on a device**: `voidEmbedLoseContext` is Android-only and on D3D11 `contextGeneration()` is the constant 1, so a real context loss has never happened here. The re-upload branch itself is no longer untried, though — the sixth capture configuration (`campfireRebuildCapture`) marks every mesh stale at frame 3 and lets `rebuildMeshes` run: it re-uploads exactly the one mesh that carries CPU data onto new buffer ids, leaves the five that do not alone, and frames 6, 11 and 16 captured after it are byte-identical to `before_*`. The guard against the opposite mistake is measured too: the lit mesh's buffer ids are unchanged from `addMeshData` through frame 3, so the always-fresh first frame does not upload it a second time.

**Two things the rebuild still does not do.** `uploadMesh` never destroys the buffers it replaces. That is right for a real context loss, where they are already gone, and nothing leaks today because no other path re-uploads a live mesh — but `recomputeBounds` exists for exactly such a path in M9, a vertex-baked frame swapping positions under a mesh that keeps its indices, and that would leak two buffers per swap. And `addMeshData` does not `markChanged` the renderer, so a mesh added after the first frame can be invisible for one frame to a host on the on-demand pacing (V6).

M3 and M6 end with the campfire running on D3D11 here and as a `.so` for Android. Every milestone adds headless tests to `src/test/` for whatever does not need a GPU (math, camera snap, bounds, sync, glTF parsing, animation stepping, picking).

### The Heaps oracle

Every claim in this document about what Heaps does used to rest on somebody having read the file — "Heaps' `getSize` on an empty box answers −2e20 per axis (`Bounds.hx:329`)" was a citation, not a measurement, and this is a document whose whole posture is that numbers are measured. `scripts/oracle.sh` closes that: cases are data rows with no expected answer, `regen` replays them through **real Heaps at `2b84cc2`** compiled to JS and run on node, and the answers are committed as `tests/oracle/bounds3d.snapshot`. An ordinary gate run checks the port against that snapshot and needs no Haxe. The harness is deliberately not h3d-specific — everything library-specific lives in the case file, because void2d will want the same thing against h2d.

A case may declare `diverges=<PENDING3D row>`, and those are checked **in both directions**: a declared divergence that starts agreeing fails the run and names the row to reconcile, exactly as a PENDING3D sentinel does. Verified by making `size()` answer Heaps' −2e20 and watching two cases graduate.

**Its first two runs corrected this document, which is the point of building it.** The initial `bounds-sphere-rescale` row was method-only: answers agreed to 4.6e-9 relative. M6 later returned the calculation to Heaps' float64 intermediates and removed that row after measured range failures; see the bounding-sphere precision acceptance below. And `bounds-transformed-or` was described as applying to a box "empty on one axis" — but a *flat* axis (min == max) is empty under neither Heaps' rule nor this port's, so the real divergence needs a genuinely negative extent: with one, Heaps answers `10 -1 0` where this port answers `0 0 0`. At that first checkpoint, thirty-three cases over two files gave thirty agreements and three declared differences.

**The scene tree is measured too, and it is where the M6 claims were.** `tests/oracle/scene3d.cases` is sixteen cases against a bare `h3d.scene.Object` tree, and all sixteen agree. They cover what M6 asserted only against itself: that `world` is `local * parent` and not the reverse (a quarter turn about Y on the parent takes a child at +X to −1 on Z, and the child's *basis* turns with it, not only its position); that the product associates the same way three levels deep; that `Transform3D.scale` composes as `S * R` and not `R * S`, which no test and no production caller had exercised at all; that `math3d.eulerQuat` is `h3d.Quat.initRotation` to nine matrix entries at three angles at once; and that a write to one node reaches its whole subtree, four levels down, without reaching a sibling subtree or its own parent.

**Three controls, because a green oracle proves nothing until it has been made red.** Making `syncWorld` compute `parent * local` reddens four cases (`child-under-rotated-parent`, `three-level-chain`, `non-uniform-scale-under-rotated-parent`, `rotating-a-parent-after-a-sync-turns-the-child`). Making `composeTransform` scale columns instead of rows — `R * S` — reddens `scale-is-prepended-to-rotation` and only that one, because it is the only case whose scaled node also rotates. Deleting the line in `syncWorld` that marks a changed node's children reddens exactly the three propagation cases that cross a level.

**What it still does not cover.** Heaps' own `syncRec` is out of reach headless: it needs an `h3d.scene.RenderContext`, which only `h3d.scene.Scene` builds, and `new h3d.scene.Scene(false, false)` calls `hxd.Window.getInstance()` — measured on node, `ReferenceError: window is not defined`. What runs is `getAbsPos()`, whose private `syncPos()` (`Object.hx:855`) recomputes the parent chain and yields the same *values* `syncRec` would. So the oracle asks for values and never for the *count* of nodes a sync recomputes: `syncPos` is lazy along one chain where `syncRec` and this port's `syncWorld` both descend the whole tree, and comparing those counts would compare two Heaps functions rather than the port against Heaps. Two consequences of that are therefore still source-derived: Heaps' `syncRec` returns early for an invisible or culled subtree and leaves its `absPos` stale where this port's `syncWorld` refreshes it regardless, and `emitRec` — the set of (mesh, material, world) a scene yields and the order it yields them in — is not asked at all. `emitRec` waits for M7 deliberately: "sibling order is draw order" is a claim about Heaps as much as about this port, but M7 is the milestone where sorting arrives and tree order stops being the answer, so that is when the comparison starts to matter.

### Running the Haxe side

Haxe was installed during this arc (scoop): `haxe 4.3.7`, `neko 2.4.1`, `format 3.8.0`. The
oracle reads Heaps from the clone the rows cite, `~/projects/heaps` at `b9aa6dcb` (`HEAPS=` names
another), as `tests/oracle/h2d.sh` does, so a case measures the code a row quotes. Snapshots taken
before 2026-10-24 ran the older haxelib `2b84cc2`; retaken at `b9aa6dcb`, all 42 files kept every
value.

Three traps, one of which no document had:

- `haxelib` prints nothing and exits silently unless **`~/scoop/apps/neko/current` is on PATH**.
  It is `0xC0000135`, a missing `neko.dll`, not the segfault `SCENE-SCALE.md` §204 diagnosed.
  So every oracle invocation needs `PATH="$HOME/scoop/shims:$HOME/scoop/apps/neko/current:$PATH"`.
- §204's warning is real and I walked into it while debugging: **node to a pipe reads as a hang**.
  Redirect to a file, including when tracing with `sh -x`.
- **Not in §204, and the expensive one: node never exits.** Heaps' JS keeps the event loop alive,
  so the program prints every value and then sits there forever, output already complete. The
  generated main ends with `js.Syntax.code("process.exit(0)")` and the node call is wrapped in
  `timeout` so a future recurrence fails loudly instead of hanging. This is what made item 1 cost
  more than "just wiring".

Two things about the case format that will bite whoever adds cases: the generated MetaScript
lands in `out/tmp/oracle-<cases>/`, so preludes import `../../../src/...`, three levels up; and the two
sides of a case must emit the **same number of values** under the same id, so a six-value Heaps
row and two three-value port rows silently mismatch rather than failing usefully.

### M6 as built

- **`scene/` is the tree, and the renderer never walks it.** `Object3D` carries `kind`, `flags`, `parent`, `payload`, `local`, `world` and `children` — the small node "Data types" asked for, against `Node2D`'s 71 fields. `Transform3D { position, rotation, scale }` is one field because every pass that reads one reads all three, and `world: Mat4` is another. Heaps' `h3d.scene.Object` allocates four times (itself, `absPos`, `qRot`, `children`); here only the node's `children` array allocates, and only when the structure changes — which was **false as first written**: `collect` and `refresh` bound each node's children to a `Vec` local, CODE-STYLE section 5's copy trap, and so allocated once per node visited per frame. Both now index through the field, and the `allocation` gate stage holds it. `MeshInstance { mesh, material }` is the Mesh side table; lights get their own in M7 rather than fields on the node.
- **`calcAbsPos` is `local * parent` in row-vector order**, Heaps' `multiply3x4inline` (`Object.hx:772`), via `Mat4.multiplyAffine`. `sync` is `syncRec` minus the animation, follow, culling-collider and fixed-position machinery M6 has no use for: it descends from the root, recomputes `world` only for nodes carrying `posChanged`, propagates the flag to their children and clears it on the way down (`Object.hx:833-841`). A test asserts a parent's quarter-turn takes a child at +X to −Z, which is what `parent * local` would get backwards.
- **Three things read out of Bevy at `2bddbdfd7` rather than invented.** Children are a contiguous `Vec<int32>` with no sibling links, the same reason the draw list is flat (`bevy_ecs/src/hierarchy.rs:154`); descent uses an explicit stack, preallocated as nodes are added, not `firstChild`/`nextSibling` pointer-chasing; and a node is addressed by index plus generation with a dense LIFO free list, a generation that would wrap retiring the slot instead of aliasing it (`entity/mod.rs:710-755`, `:885-892`). A silently reused node id in a scene graph is unfindable from its symptom, so the test that an old id is refused after its slot is reused is one of the load-bearing ones.
- **The renderer consumes a draw list, and only structural change rebuilds it.** `collect` is the walk `emitRec` does every frame in Heaps; here it runs when the structure moved and writes into a `Vec<DrawItem>` the caller owns. `refresh` is the steady path: it syncs, then rewrites `world` and `mesh` in place for each node the list was collected from (`Scene3D.drawNodes`), without walking the tree, because every write that changes which nodes the list holds sets `structureChanged`: adding, moving and removing nodes, `setVisible`, `setCulled`, layers and the active camera. `setCulled` is Heaps' `culled` behind a setter, as Bevy's change detection is: writing the value a node already holds changes nothing (approved by the person 2026-10-29). A raw write to `NodeFlag.Culled` is not seen until the next structural change. `collectLightsFor` keeps the visible light nodes in tree order the same way (`Scene3D.lightNodes`), walking the tree again only when `structureRevision` has moved, and tests each one's layers per call. Emptying the list pops rather than assigning a fresh array, so the capacity survives. The renderer still works, and is still tested, with no scene at all.
- **M6 introduced the lit model block.** Its row-major upload against GLSL's column-major read is the convention `viewProj` already used, and `Program.Lit` remains the only program that needs per-object placement; billboards carry world-space instance roots and screen programs have no object transform. M8 expands this block with the inverse-transpose normal transform rather than leaving M6's uniform-scale assumption in place; see "M8 as built".
- **The campfire is a tree, and the spike is gone.** `src/examples/campfireScene.ms` no longer holds a merged world-space `MeshData` or a hand-pushed draw list. Each of the ground, the 26 stones and the 3 logs is modelled at the origin, unturned, and placed by its node: `position` is the base and `rotation` is `eulerQuat(tilt, yaw, 0)`. That ordering was measured, not reasoned — `toWorld` tilts about X and then yaws about Y, and against the builder's own matrix that quaternion agrees to **1.19e-7**, one float32 ulp at that magnitude, while the three other orderings are wrong by 0.78 to 1.5 (`out/tmp/quatProbe`). The logs hang under their own group rather than off the root, so the tree carries a real two-level product.
- **Byte-identity, and what it cost to believe it.** The worry was that moving placement onto a matrix would change the picture: `toWorld` computes `base.x + local.x*yawCos + (…)*yawSin` and a matrix computes the same terms with `+ base.x` last, so the translation moves from the front of the sum to the back and float32 addition is not associative. That is true of the **vertex floats** — `out/tmp/worldProbe` shows 4 of a box's 5 corners differing by 1 or 2 ulps, `0.12782013416290283` against `0.12782010436058044`. It is not true of the **image**, and the difference between those two claims was measured rather than argued: routing `toWorld` through a `Mat4` left all six configurations byte-identical, and the control (`+0.01` on the same term) fails every one of them loudly at AE 1820, 1848, 1748, 1836 and PAE 59110. So there is no baked fallback and no divergence to carry: the campfire is placed by matrices and the six baselines are untouched.
- **On fused multiply-add, and how far that answer reaches.** Adding the model matrix while every item still passed identity proves nothing about contraction, because `1*x + 0*y + 0*z + 0*w` is exact whether the compiler fuses or not. Only a non-identity rotation discriminates — and **the campfire has fewer of those than the node count suggests**. `layoutStones` gives every stone `tilt: 0.0` and 22 of the 26 `yaw: 0.0`, so 22 stones and the ground plane carry an exactly-identity 3×3 with a translation, and by the argument in the previous sentence they settle nothing. The discriminating set is **7 boxes** — the 3 logs, which have both yaw and tilt, and 4 stones at yaw 0.02, 0.05, 0.10 and 0.12 radians — which is 140 of the 584 vertices. Those came through byte-identical, so on D3D11 the shader compiler does not contract in a way that moves a pixel *for rotations of that size*, and neither `precise` nor `invariant` is needed here. That is a narrower claim than "the compiler does not contract", and it is the one the evidence supports. **On D3D11**, which is the whole of the evidence — see the scope note above.
- **A seventh capture configuration**, `campfireSpinCapture`, turns the log group 0.11 rad every frame. It exists for what the other six cannot reach: they all render a scene placed once that never moves, so none of them exercises a node changing after setup or a child whose world matrix is its parent's times its own. Its baseline is **new** at M6, which is not re-baselining: comparing the same frame with the spin on and off isolates the rotation at AE 160, 548, 484 and 344 pixels, and the six standing baselines stayed byte-identical because an identity parent multiplies exactly.
- **`tests/PENDING3D.md` on rexa's rule.** A listed case that stops holding fails the run, and its row is deleted in the same commit as the fix. Eleven rows, each with a `// PENDING3D: <id>` sentinel at the site or a named sentence in this document. The `pending` gate stage fails in **both** directions — a row whose sentinel is gone is a graduated entry, a sentinel with no row is an undocumented divergence — and both directions were verified by breaking them.
- **A bench stage, and the number it first produced was wrong.** Frame-state growth is gated at zero: over 300 frames the draw list, node table, descent stack, uniform pool, mesh table and pipeline cache all grow by nothing. **That is not the same claim as "nothing in `frame` allocates", and M6 shipped believing it was.** An allocation that does not move a length is invisible to it, which is exactly how a per-node `msArrayCopy` in `refresh` survived a green gate until the review read the emitted C. The claim now has its own stage: `allocation` greps the emitted C for `msArrayCopy` inside `syncWorld`, `collectDrawList` and `refresh`, is deterministic, and fails — verified by putting the copy back — naming the function. The DRC ledger (`-DMS_DRC_LEDGER`) was tried first and rejected — it counts typed ref objects and reports `alloc=0` for a `Vec` and for a string, so on a renderer built from structs and `Vec` it would have passed while measuring nothing. The first wall-clock number, 6.06 ms/frame at a 0.02% coefficient of variation, was **vsync**: its reciprocal is 165 Hz exactly. Timing inside the frame callback instead gives the real figure, **0.0643 ms of CPU per frame** over ten runs, sd 0.0017, **CV 2.64%, spread 8.6%** — measured after the copy trap above was removed, which both lowered the cost (from 0.0727 ms) and steadied it, because the malloc and free were the noisy part. Before that fix a second ten-run sample taken by the reviewer gave CV 6.9% and spread 23.6% against the first sample's 4.38% and 14.9%, which is its own lesson: one sample of ten is not a variance. There is still no millisecond threshold in the gate, and the figure above is not yet a licence for one — a threshold needs the spread of *several* samples, not the best of two.

**Two things `remove` does not do.** It frees the node slot and bumps the generation, but it never reclaims the `MeshInstance` row in `scene.meshes`: `addMeshNode` pushes a fresh row on every call, including into a reused slot, so churning *n* mesh nodes grows that table by *n* forever while `nodeCount()` stays flat. Payload indices stay valid, so it is a leak rather than a correctness bug, and compacting it later needs a remap pass because `payload` is a raw index with no back-pointer. And a slot whose generation would wrap is retired rather than reused — that half was right — but M6 first shipped it without also invalidating the id, so `isLive` kept answering true for the retired node and every guarded entry point let a caller through, including adopting a child under a node unreachable from the root. The generation is now zeroed on retirement, which no id is ever issued with.

**Still missing after M6.** The campfire still cannot rebuild its billboard corner buffer, grass and flame instance buffers, or its two generated textures after a context loss, because regenerating them re-rolls the shared `nextRandom()` and would change the image; it needs kept pixels or a reset seed, and it is `example-billboards-not-rebuildable` in PENDING3D. `GpuMesh.generation` still says the wrong thing for an externally-owned mesh, with `isStale`'s length check on a sibling table standing in for an ownership field. `staleMeshes` still duplicates `rebuildMeshes`' loop. No node has a bounds, so nothing culls and M10's picking has nothing to test against. `remove` never shrinks `nodes`, so a scene that churns nodes keeps its high-water mark — right for this workload, wrong for a long-lived editor. And the draw list is emitted in tree order with no sorting: `Phase` exists on the material and `sortBackToFront` exists in the renderer, but the scene uses neither, which is fine while everything is opaque and is the first thing M7's lights and any transparency will break.


### M7 as built

- **A light is a node whose payload indexes a side table, not a field on the node.** `NodeKind.Light` with `lights: Vec<LightInstance>` (`kind`, `color`, `radius`, `power`, `priority`) is the same cut `meshes: Vec<MeshInstance>` already had, so `addLightNode`, `setLightPower` and `setAmbient` are the only new entry points and the tree's allocation profile did not move: 36 nodes, still 32 draw items, because a light is not a drawable — Heaps' `h3d.scene.Light` is an `Object` with an emit hook, not a renderer input. The campfire's moon and fire are `addLightNode` calls; the flicker that used to rewrite a hand-built `lightParams` array now does `setLocal` + `setLightPower` and nothing else knows a light moved.
- **`collectLights` is `fwd.LightSystem.computeLight` cut to one global block: ambient, one directional, four point slots.** It syncs first (a light's position and direction are its world matrix, so collecting before the sync reads the previous frame), walks the same explicit stack as `collectDrawList`, sorts the point lights by priority with a stable insertion sort, and writes the count into `ambient.a` — the shader loops `int(ambient.a + 0.5)`. Priority-descending is `sortLight`'s first key; the tie-break is this port's own — Heaps ties on `objectDistance` (`LightSystem.hx:52-55`), this port keeps declaration order, which only affects float summation order in the shader's sum. Also cut, both deliberate: a directional's `priority` is never read (the slot is singular), and `cullLights`' frustum drop by `cullingDistance` is not ported — visibility is the caller's flag here. A second visible directional or a fifth visible point light is `LightError.TooMany*`, an error the caller sees, where `fwd.LightSystem` silently keeps its top N: a shader quietly lighting less is the failure this port refuses. The divergence from Heaps' parameter shapes — `radius` and `power` rather than `params` (constant, linear, quadratic) and an unfolded DirLight intensity — is deliberate and written down (`light-params-divergence`, PENDING3D): this shader quantizes total energy before multiplying color, and folding power into color would quantize at a different place.
- **The directional light's direction is its front vector negated, set by the shortest-arc quaternion.** `fwd.DirLight.emit` reads `absPos.front()` normalized and negates; here "front" is the transformed **+Z** axis (`transformDirection(vec3(0,0,1), world)`), where Heaps' `Matrix.front()` is its **+X** row — Heaps is X-forward, this frame is Y-up right-handed with Z-forward, so a rotation copied verbatim from a Heaps scene aims a directional 90° off. The campfire's moon is `quatBetween(vec3(0,0,1), -moonToward)` (`math3d`, half-angle form, no arccosine — 3 tests, including the opposite-vector 180° case and the dot-past-−1 rounding case), and `collectLights` writes `front.scaled(-1).normalized()` so the block holds the vector pointing at the light, which is what `dot(n, dirLight.xyz)` wants.
- **The light block grew from 20 to 44 floats, and the layout is a fact about the generated header, not about std140 intuition.** `vec4 ambient, dirLight, dirColor, pointLight[4], pointColor[4]` packs to c0..c10 — one `vec4` per light per array, `packoffset(c3)`/`packoffset(c7)` in the HLSL — so the stride within an array is four floats. It was first written as eight, and the test suite caught it before the GPU did: `index 28 out of bounds (length 28)` is the color write landing past the end of a 28-float buffer. The toon levels and the grass tint moved out of the light block into the material's own (`toonParams`, binding 3; `spriteParams`, binding 2), so a material now carries its ramp the way Heaps' Material carries a Pass, and the renderer reserves and uploads it like any other block.
- **Byte-identity held where re-baselining was expected — and the reason is measured, not lucky.** The moon direction `(0.35, 0.9, 0.25)` has norm 0.99750, so normalizing it moves the vector by a quarter of a percent, and no quantization threshold crossed: all seven configurations stayed byte-identical to their M6 baselines with no baseline touched. Because "the lights did not change the image" and "the lights are not wired to the image" look identical in a `cmp`, the control was run: moon power 0.22 → 0.5 changes **225 928 px (24.51%)** at frames 1/6/11/16 of palette-off (AE, `magick compare`), power 0.22 changes 0. The lights drive the shader; the values arriving are the old values. Re-derivable: `sed -i 's/power: 0.22,/power: 0.5,/' out/tmp/campfireScene.ms`, rebuild and run `out/tmp/capture/campfireCapture.ms` with `CAPTURE_PREFIX=out/tmp/capture/ctrl`, then `magick compare -metric AE out/tmp/capture/before_1.ppm out/tmp/capture/ctrl_1.ppm null:`.
- **The campfire's own GPU resources rebuild from kept CPU copies, and nothing re-rolls the RNG.** `tuftPixels`/`flamePixels` are snapshotted after each texture build (the shared scratch is overwritten by the second build), `grassInstances` was already kept, the flame instances are `deterministicFlameInstance(frame)` — a pure function, no RNG — and the corners are a const. `forceRebuild` destroys the buffers, views, images and sampler it owns, re-makes them from those copies, and writes the new handles back into the external meshes and materials; `randomState` is untouched, and the frames after the mid-run rebuild are byte-identical to the frames before it (`campfireRebuildCapture`, rebuild at frame 3, captures 6/11/16). The destroy-first shape is not the renderer's context-loss shape — the renderer *drops* handles without destroying, because after a real loss they name dead objects (M3) — it is the shape of a rebuild simulated on a live context, where allocation without destruction exhausted sokol's buffer pool (`BUFFER_POOL_EXHAUSTED`, five allocations into the first rebuild). Both shapes are written here because a reader who copies one for the other gets either a leak or a validation error. `example-billboards-not-rebuildable` is paid and its row is gone from PENDING3D.

**Measured at M7, stated as of tree `3507f613`** — the tree of *refactor(void3d): the lit shader's moon local names the lambert term it holds*, the milestone's last code commit (the review's fixes included): **617 tests** (604 before M7: 10 scene tests, 3 quaternion tests), 30 oracle cases still agreeing and 3 diverging as declared, seven byte-identical configurations, no baseline replaced, PENDING3D at 10 rows (the review added `scene-side-tables-never-shrunk`), 36 nodes / 32 draw items / 36 meshes / 4 pipelines, bench zero growth over 300 frames at 0.0616 ms CPU per frame, arm64 `libVoidAndroid.so` 2 376 056 bytes (2 319 400 at M6 — the light block, the two material blocks and the rebuild path are the delta). Gate: nineteen PASS/SKIP lines, the `shaders` freshness stage among them.

### M8 as built

- **The decoder is a strict content boundary, not a general glTF library.** `src/void3d/gltf/load.ms` `loadGltf` accepts the Hibernal export subset named in the milestone and refuses inputs it would misrender: versions other than exactly `2.0`, non-triangle or non-indexed primitives, invalid integer/range/alignment/count fields, required extensions, matrix nodes, skins and morph targets, malformed or unsafe TRS, non-finite or non-unit normals, out-of-range `COLOR_0`, extra buffers, sparse/interleaved data and unsupported component shapes. `COLOR_0` remains optional and defaults to white. uint16 remains the content limit.
- **CPU decoding stays independent of sokol.** The exact little-endian float conversion moved from the GPU bridge to `src/void3d/gltfDecode.ms`; the gate now builds and runs an entry that imports only `loadGltf`. This closes the audit's hidden-linkage finding rather than teaching the corpus to link a renderer it does not use.
- **The decoded hierarchy enters the existing scene model.** `src/void3d/gltfScene.ms` `addGltfNodes` maps each decoded mesh ordinal to a caller-owned mesh/material binding, preserves root and sibling order, names every node, and hands TRS to `src/void3d/scene/` rather than creating a second tree. The hand-built two-node case proves the parent scale reaches the child's world basis and translation. The loader creates no GPU resource; its `MeshData` uses M5's existing upload and context-rebuild path.
- **Non-uniform scale is accepted only with correct normals.** The lit per-object block is now two matrices: the authored world transform and `math3d.normalMatrix`'s signed cofactor direction, equivalent to inverse transpose after the shader normalizes it and still defined for a rank-two transform. The generated header packs them as c0–c3 and c4–c7, and `gpu3d.c` statically holds the block at 32 floats. All 28 standing D3D11 frame comparisons remained byte-identical, so no baseline moved.
- **The audit's M8-local defects are closed.** Its LINES, escaped-buffer-view, `"2bad"`, GPU-coupling, missing-scene-consumer and non-uniform-normal findings now have code paths and regression checks. The broader clean-checkout baseline corpus, shared 2D/3D commit lifecycle, scene-diversity corpus and physical-device run are real findings, but they are not glTF decoder mechanisms and remain in the audit's QC order.

**Still missing after M8.** No Blender-generator export exists in this repository, so exporter compatibility, the on-disk path and a rendered glTF capture remain unproved. The pre-decided response was a hand-built binary fixture rather than inventing an asset; `gltf-real-export-not-exercised` in `tests/PENDING3D.md` removes only when a real generated fixture decodes headlessly, enters `Scene`, and renders.

**Measured at M8, stated as of reviewed tree `6d40d930e7a647731af48e0ad36d08f0c6df1028`:** 627 tests (617 before M8), 30 oracle cases agreeing with real Heaps and 3 declared divergences, 28 byte-identical frame comparisons over seven configurations against 24 baselines, PENDING3D at 11 rows, zero frame-state growth over 300 frames, and arm64 `libVoidAndroid.so` at 2,385,624 bytes. The standalone decoder smoke built 22 modules and printed `true`; its GPU-independence is now a permanent gate stage. The only gate skip was the physical-device run.


### M9 as built

- **One module, `animation.ms`, three types.** `AnimationClock` is `h3d.anim.Animation`'s timing state as a value: `frameCount`, `sampling` (keys per second), `speed`, `frame` (float64, as Heaps' Float — a wallpaper clock runs for hours), `loop`, `pause`. `ObjectAnimation` is `LinearAnimation`: one `Transform3D` key per frame per track, stored track-major in one `Vec`, each track bound to a node by name. `MeshFrameAnimation` is the vertex-baked half, which Heaps does not have (it animates vertices only through `Skin`): one uploaded mesh per frame, swapped onto a mesh node with `setMeshOf`. None of the three lives on the node — Heaps keeps `currentAnimation` on `Object`; here the caller owns its animations and calls `update` then `syncPose` / `syncMeshFrame`, the pair `Object.syncRec` runs, so the node stays the small node "Data types" asks for.
- **The port, and where it came from.** `update` is `Animation.update` minus events and `onAnimEnd`: a value clock has no callback to call, so it returns whether the sampled keys moved, which is what a host on the V6 on-demand pacing needs to decide whether to `markChanged`. `keys()` is `getIFrame` plus the clamps that open `LinearAnimation.sync`; `Transform3D.blendTo` is that function's blend — translation and scale as `f1 * k1 + f2 * k2`, rotation by nearest-hemisphere lerp then normalize, `math3d.nlerp`. `setFrame` is `Animation.setFrame`'s two `while` loops in one step, so a positive exact multiple lands on `frameCount`, and a clock at `frameCount` shows the last key whether or not it loops — `sync`'s `frame >= frameCount` clamp (`LinearAnimation.hx:153`); a loop's next `update` wraps it to 0 first. All three oracle cases agree with Heaps. `bindTracks` is `Animation.bind` over `findByName`, resolving every name before it writes any target, so a failed rebind leaves the previous binding whole. `syncPose` keeps Heaps' `syncFrame` cache as a `KeyPair` compare, so a pose that has not moved writes no node and marks nothing for `syncWorld`; it checks every target is live before consulting that cache, and `forgetSync` drops it when something else has written one of its nodes. `update` refuses a non-finite advance and leaves the clock where it was; a one-key clip never reports a change; a clock with no frames is refused by everything built on it.
- **Stepped sampling is this port's addition.** `Interpolation.Step` floors the frame before sampling, so a key is shown whole and never blended — the brief's 12 fps look — and `update` then reports a change only when a key boundary is crossed: 30 updates at 1/30 s on a 12-key, 12 fps clock report exactly 12 changes (tested). Mesh frames only step (`InterpolatedMeshFrames` otherwise): blending two baked frames would mean writing vertices into a live buffer every frame.
- **Three divergences, each written down, two measured against real Heaps.** `tests/oracle/anim3d.cases` runs fourteen cases through `LinearAnimation` at `2b84cc2`; eleven agree and three diverge as declared. The clock never samples outside its keys (`anim-never-extrapolates`): a one-shot inside its last interval holds its last key, where Heaps' `getIFrame` steps back a key and the weight runs past 1 — keys 0, 10, 20 at frame 2.5 give Heaps **25** and this port **20** — and a frame below 0, which a negative speed reaches, holds the first key where Heaps' truncating `Std.int` gives a negative weight — keys 0, 10 at frame −0.5 give Heaps **−5** and this port **0**. A negative speed on a loop never wraps, in Heaps or here: `update` wraps only past the end. A pose replaces the node's local transform, as a glTF channel does, where Heaps writes `defaultTransform` and prepends it to the object's own x/y/z — an object at x = 5 posed to x = 1 lands at **6** in Heaps and **1** here (`anim-pose-replaces-local`). `bindTracks` refuses a track whose name is missing where Heaps drops it and plays the rest (`anim-missing-target-refused`, source-derived). The control: swapping the blend to `slerp` mismatches `rotation-is-nlerp` (m11 0.9553 against Heaps' 0.9574); the other two rotation cases blend at the midpoint, where the two agree, so they cannot tell them apart.
- **Not ported**, none of it needed by the milestone: events (`addEvent`, `onEvent`), `onAnimEnd`, `LinearAnimation`'s alpha, UV and property curves, the single-frame-track shortcut, `BufferAnimation`'s float buffer with its `xyz`-only quaternion (an HMD storage detail — a `Vec<Transform3D>` is already one flat buffer), `decompose`, `SimpleBlend`, `Transition`, `SmoothTarget`, `BlendSpace2D` and `Skin`.
- **Baked frames never re-upload, which is what answers M5's leak.** `addBakedFrames` always takes `frames.length` contiguous slots starting at the context's mesh count; a refused upload keeps its CPU data for the next rebuild and the call reports it. M5 kept `recomputeBounds` and flagged `uploadMesh`'s missing destroy for "a vertex-baked frame swapping positions under a mesh that keeps its indices". M9 does not take that path: `addBakedFrames` uploads each frame once through `addMeshData`, so each is an ordinary rebuildable mesh with its own bounds (what M10 will pick against), and a frame change is one `setMeshOf` — no buffer is written in the frame loop, and nothing leaks. `checkBakedFrames` holds every frame to frame 0's vertex count and exact indices, so a swap moves vertices and never changes which triangles exist. The cost is one index buffer per frame, 3 kB at a 500-triangle budget. `upload-mesh-leaks-on-replace` stays in PENDING3D for whatever first re-uploads a live mesh.
- **The campfire runs on it.** The flame's atlas cell was `(frameIndex / 4) % 4` fed to `setMeshOf`; it is now a `MeshFrameAnimation` stepping 0.25 keys per frame. The spin capture's log group was turned by hand each frame; it is now an `ObjectAnimation` of 32 stepped keys at 0.11 rad per key, which then holds — the captures end at frame 16. One stone goes through `addBakedFrames` with two identical frames swapped by a `MeshFrameAnimation`, so upload, swap and the mid-run rebuild of baked frames run in every capture while the image cannot change; the swap itself is what the flame shows. The example's clock runs in frames, not seconds — `update(clock, 1.0)` per frame — because the captures are frame-indexed.

**Acceptance, byte-identical, with controls.** All seven capture configurations — 28 frames against 24 baselines — are byte-identical to their M8 images with no baseline touched, including `campfireSpinCapture`, whose rotation now passes through `blendTo`'s renormalization. Because "the animation reproduced the old motion" and "the animation is not wired" look the same in a `cmp`, both halves were broken on purpose in `out/tmp/campfireScene.ms`: keys at `0.11 * (i + 1)` move `campfireSpinCapture` at all four frames (AE 116, 124, 144, 132 against `m6spin_*`); a flame at 1/3 key per frame moves frames 11 and 16 of palette-off (AE 92, 120) and leaves 1 and 6 alone — frame 6 because six additions of 1/3 sum to 1.999…, which floors to the key 0.25 would also give.

**That last number is a caveat for any stepped clock.** A key boundary is decided by `floor` on an accumulated float, so a rate that is not a binary fraction can show a key one update late. The campfire's 0.25 is exact; Hibernal's 12 fps driven at 1/30 s accumulates 0.4 per tick, and the 30-tick test lands on 12 changes, but that is a measurement of those two numbers, not a guarantee for every pair.

**The allocation stage was blind in two ways, and both are closed.** It read the newest emitted C in the object cache by mtime: after an oracle build that file had no body for `refresh` or `collectDrawList`, and after a revert it held the reverted code — either way a pass. And it matched `msArrayCopy`, while a `Vec` of structs with owned fields copies through `<T>ArrayCopy` (measured: `ObjectTrackArrayCopy`). The stage now emits the campfire bench entry's C with `--emit=c` into fixed names, fails when a listed function has no body, matches both spellings, and covers `update`, `keys`, `blendTo`, `syncPose`, `syncMeshFrame`, `setLocal` and `setMeshOf`. The bench now turns the spin on, so `syncPose` runs across its 300 frames. Controls: green on this tree; red naming `syncPose` with a copied-and-written `Vec<ObjectTrack>` injected; green after the revert; red on a misspelled function name.

**Measured at M9, as of code tree `98781380` (the review's fixes included):** 654 tests (627 before M9, 27 new), 41 oracle cases agreeing with real Heaps and 6 declared divergences over three files, 28 byte-identical frame comparisons, PENDING3D at 14 rows, zero frame-state growth over 300 frames with 37 meshes of which 31 rebuildable, one bench sample of 0.0695 ms CPU per frame (one sample, and the bench now animates the spin, so not comparable with M7's 0.0616), arm64 `libVoidAndroid.so` 2,496,040 bytes — 110,416 more than M8, not yet attributed.

**Still missing after M9.** No glTF animation is decoded: M8 refuses morph targets, and T1's generator does not exist, so whether its nine baked animations arrive as morph targets, one mesh per frame, or node channels is undecided (Open questions). Nothing times a clock against a real host: the campfire drives it in frames, and no capture runs at seconds-based pacing.

### M10 as built

- **Four pieces, each the Heaps function it names.** `ray.ms` is `h3d.col.Ray`: `fromPoints`, `transformed` (`Ray.transform`: the origin as a point, the direction through the 3×3, renormalized) and `pointAt` (`getPoint`). It left `camera.ms`, and `rayFromScreen` now ends in `Ray.fromPoints`, as Heaps' does. `Bounds.rayIntersection` is Heaps' slab test. As in Heaps it answers a negative entry for a box behind the ray or around its origin. `MeshData.rayIntersection` is `PolygonBuffer.rayIntersection`, Möller–Trumbore with `hxd.Math.EPSILON`, over the `Lit` vertices and uint16 indices in place. It always takes the nearest triangle (`bestMatch`), because `rayCastEventTargets` refines every hit with `bestMatch = true` before it sorts. `pick.ms` `pickNearest` is that function's non-physics branch, per mesh `ObjectCollider` over `OptimizedCollider(bounds, polygon)`.
- **`Interactive` is cut to a flag, and that is a divergence, not an equivalence.** `setPickable` sets `FLAG_PICKABLE` on any node. A hit on a mesh belongs to its nearest pickable ancestor-or-self, and `PickHit` carries that `owner`, the `mesh` node actually hit, the distance and the world point. As in Heaps, a mesh with no pickable ancestor is not tested and does not stand in front of one that is. The `pick` stage measures this: a tap through a stone that is not pickable reaches the ground, which is not pickable either, and hits nothing. Three consequences differ from Heaps, where the shape is a collider built from `getCollider()` (`pick-owner-is-a-flag`):
  - a hidden mesh under a visible pickable node is not hit, where `getCollider()` gathers hidden children;
  - nested pickable nodes give the hit to the nearest one, where Heaps' outer shape also holds the inner meshes and ties;
  - the geometry is the live tree at the tap, where a Heaps shape is a snapshot taken when it was built.
  The walk skips every subtree under an invisible node, and `FLAG_CULLED` is not read.
- **Per mesh.** The world ray goes into the node's space through `inverseAffine(world)`. A singular world matrix, such as scale 0, yields the zero matrix, so the local ray has no direction and every triangle's determinant is 0: a miss. The bounds come next: a negative entry with the origin outside the box is a miss. **A ray that starts inside the bounds still reaches the triangles, and Heaps does not do that** (`pick-origin-inside-bounds`, measured against real Heaps). `rayCastEventTargets` sets `checkInside` only on an `OptimizedCollider`, and a shape from `getCollider()` is an `ObjectCollider`, so Heaps answers −1 where the port answers 1. The same collider with the flag set by hand agrees with the port. The triangle test keeps the faces the material draws, and swaps front for back under a mirroring world matrix, because a negative determinant turns the winding over on screen (`pick-culling-follows-material`, measured: Heaps always drops local back faces). The local hit point goes back through `world`, and the distance is measured from the world ray's origin on the near plane. **That is not Heaps' order** (`pick-distance-from-ray-origin`). Heaps sorts by distance from `camera.pos`, and the M4 camera's eye is its target, in the middle of the depth range, so an occluder just in front of the eye and the mesh just behind it would swap. The test pins the port's order with the two 0.8 apart across the eye.
- **The mesh read is the node's current one.** `pickNearest(scene, meshData, materials, ray)` takes the DrawContext's two tables as spans and reads `scene.meshes[payload]` at the moment of the tap. A baked frame that `syncMeshFrame` swapped in is the geometry tested, and an external mesh (empty `MeshData`, empty bounds) is never hit. A mesh or material index outside the tables is `PickError.MeshOutOfRange` / `MaterialOutOfRange`, not a miss. `pickNearest` syncs world matrices first, as `collectLights` does.
- **The box builders faced inward on three sides, and now face outward.** `addBox`'s top, right and left quads and `addPlane`'s quad were wound clockwise seen from outside, against the counter-clockwise front `gpu3d.c` sets. The front and back quads were already right. The campfire draws them with `Face.None`, so no image showed it; the triangle test found it. They are rewound by reversing each quad's corner order, and **all 28 capture frames stayed byte-identical**: a triangle's edges and its vertex attributes are the same in either order. "every face addBox and addPlane build faces outward" tests all five sides and the plane under both cullings.
- **`ray-bounds-parallel-on-face`**, measured against real Heaps. A ray with a zero direction component on an axis, running along that axis's face plane, divides 0 by 0 in Heaps. `hxd.Math.min`/`max` return their first argument against a NaN, so on the max face every such ray misses and on the min face every one hits. The port counts both faces as inside the slab. `bounds-ray-on-max-face-crossing` gives Heaps 0 and the port 1; `bounds-ray-on-min-face-outside` gives Heaps 1 and the port 0.
- **Not ported:** `Interactive`'s `showDebug` (its events, cursor, `priority`, `propagateEvents`, `shape` and `preciseShape` came later, in [Interactive: pointer events over picking](#interactive-pointer-events-over-picking-2026-11-04), with the all-hits list as `pickEachOn`; `pickNearest` still keeps only the nearest and allocates nothing); `bestMatch = false`; `Bounds.transform3x3` and `intersection`, which the pick path does not need; `Ray.collide`, `distance`, `intersect` and `collideFrustum`; `Polygon`/`TriPlane` (`PolygonBuffer` works on the index buffer directly and needs no per-triangle precompute); every collider but bounds and triangles; hlphysics.
- **No second screen mapping.** The campfire keeps the `CameraView` and the shifted `LowResView` the last frame was drawn with. `campfireTap(x, y)` takes host pixels, rows counted from the top as sokol_app and Android deliver them. It flips the row on GL, whose blit counts rows from the bottom, then calls `rayFromScreen` through that pair and `pickNearest`. `campfirePixelOf(node)` goes the other way, and is a `Result` that refuses a stale or non-mesh node.

**Acceptance, at tree `25796ff5`** (*test(void3d): pin mirrored parents and two-sided picks against Heaps*). The gate is GREEN with 1 skip (device).
- **Tests.** **767**, 22 of them new, all headless. They cover:
  - the ray, and the slab test in five cases;
  - the triangle test under all three cullings, and all five box faces plus the plane;
  - ownership, a hidden subtree, and a hidden part of a visible model;
  - a turned, scaled and moved node in world units, a mirrored node, a mirroring parent over
    a `Face.Front` child, and scale 0;
  - external meshes, out-of-table indices, and an origin inside the bounds;
  - the order across the eye, and a baked frame swapped by its animation;
  - a tap through a snapping `OrthoCamera` and a remainder-shifted blit.
- **Mutation controls**, each turned red and then restored:
  - inverting the `Face.Back` rule reddens 4 tests;
  - reading mesh 0 instead of the node's current mesh reddens 3;
  - returning every mesh as its own owner reddens 3;
  - dropping `checkInside` reddens the inside-start test;
  - dropping the mirror swap reddens the mirror test.
- **Oracle.** `tests/oracle/ray3d.cases` has 24 cases against real Heaps at `2b84cc2`: 20 agree and 4 diverge as declared. Over four files the oracle is 61 agreeing and 10 declared divergences.
- **The `pick` stage** runs the real renderer at 1280×720 with the snap on, a 0.3 texel pan, `margin: 1` and the logs turning, and taps at frame 12. The log group is hit through its first log (owner 1, a log mesh, distance 49.69). The baked stone is hit on its current frame (48.75). A stone that is not pickable hits nothing. Control: with the logs not pickable, the stage fails. What it does not prove: each tap is aimed with `project` through the same pair `rayFromScreen` inverts, so a mapping error the two share would pass, and nothing reads the tapped pixel back. It runs only the `originTopLeft` branch; GL's row flip is untested.
- **Allocation.** The `allocation` stage now also emits the pick entry's C and holds `pickNearest`, `pickableOwner`, `meshHit`, both `rayIntersection`s, `cornerOf` and `Ray.transformed` to no `ArrayCopy`.
- **Frame path.** The seven capture configurations, 28 frames, are byte-identical with no baseline moved, and there is zero frame-state growth over 300 frames.
- **Size.** arm64 `libVoidAndroid.so` is 2,508,392 bytes, 12,096 more than M9.
- **PENDING3D** has 19 rows.

**Still missing after M10.**
- **A hit proxy came later**, for pointer events: `InteractiveSettings.shape` ([Interactive](#interactive-pointer-events-over-picking-2026-11-04)). `pickNearest` still picks by exact triangles alone.
- **Nothing picks billboards:** the grass, the flame, and M11's particles have no CPU geometry.
- **Cost.** A pick walks the whole tree and re-walks each mesh's parent chain for its owner, O(nodes × depth), with one matrix inverse per pickable mesh. Untimed; at tens of nodes it is nothing.
- **No `DrawContext` overload.** Nothing yet stops a caller passing one context's `meshData` with another's `materials`.
- **Two thresholds are stricter than Heaps'.** `inverseAffine` treats a determinant below 1e-10 as singular, so a uniform scale under about 4.6e-4 is unpickable. `normalized` zeroes a direction below 1e-10 where Heaps' `EPSILON2` is 1e-20.
- **Device.** On the device, as for everything else, nothing has run.

### M11 as built

- **Retired (void2d-particles A4).** `src/void3d/particles.ms` and `particleVisual.ms` are deleted: the simulation is `src/particles/system.ms`, the writers are `particleWriter.ms` (`writeParticles` for `Program.ParticleVisual`, `writeParticlePoints` for `Program.Particle`), and the Heaps vocabulary below (`ParticleValue`, `EmitterShape`, `EmitterState`) lives in `fromHeaps.ms` as the input of `fromHeaps`. `updateEmitter`, `writeInstances`, `ParticleRandom` and the per-life Heaps draw order are gone; the last two M11 bullets that name them describe what was built then. The next bullets are history.
- **`particles.ms` is `h3d.parts` without the draw call.** `ParticleValue` is `Data.Value` and `EmitterShape` is `Data.Shape`, both as closed unions (`match (kind: …)`). `EmitterState` is `Data.State`, with `defaults()` as `setDefaults`. `updateEmitter` is `Emitter.update` with `initPosDir`, `initPart` and `updateParticle` in Heaps' order, so every random value is drawn at the point Heaps draws it. `writeInstances` is the half of `Particles.draw` that fills the buffer. It evaluates `globalSize` on every call, before it returns on an empty emitter, as `Emitter.draw` does (`Emitter.hx:272`), so a random `globalSize` consumes the sequence exactly as Heaps does. The emitter is a value the caller owns, as M9's animations are: it is not a node kind and has no side table. It takes the world matrix of the node that places it, and that node carries a stream mesh (below) the draw list already knows how to draw.
- **Frame, randomness and time.** Heaps is Z up and left-handed. Exchanging y and z maps it onto this frame, so the cone and the line point up +Y, the disc lies in XZ and gravity pulls along −Y. Heaps reads `Math.random`; the emitter owns an xorshift32 read as 24 bits (`ParticleRandom`), seeded by the caller, so a run is deterministic and the oracle can hand Heaps the same sequence. Every time that decides an event is `float64`, as Heaps' `Float` is: emitter time, the emission count, particle time, the life factor, `globalLife`, burst times and colour-key times. They were `float32` first, and the oracle measured the cost: the emission count and the moment a particle dies each drifted by one (`random-lives-keep-order` kept 13 particles against Heaps' 12, `color-keys-light-alpha` 9 against 8). The design review then found burst and key times still `float32`, and measured it: a burst at 0.1 fires one update late, because 0.1 in `float32` is 0.10000000149 (`burst-at-a-tenth` now agrees). Positions, sizes and colours stay `float32`, the vertex format.
- **M11 historical gaps, not current status:** `VPoly`, `VCustom`, `SCustom`, `ratio`, `rotation`, `frame` and textures, `emitTrail`, `collide` and `Collider`, `delay`, the `update` callback, `Emitter.speed`, `setState` on a live emitter, `offsetParticles`, `alloc`/`add`, `SortMode` and `BlendMode`. Rotation/aspect/atlas animation is superseded by `9596ac70` (`particleVisual.ms`, emitter fields, 16-float visual writer, both preset programs), with frame-copy fix `3e4a5048`; the legacy eight-float particle path remains separate. M38 below supersedes the older Poly/shapes/order gaps. The pool of `Particle` objects is a dense array of capacity `maxParts`, fixed at `create` in `capacity` so that a caller raising `state.maxParts` later cannot outgrow it, compacted in order as particles die, which is the order Heaps' list keeps.
- **Three divergences, one measured.** A particle draws its random values again every life, where Heaps' pool hands a reborn particle the values of its last one (`particle-random-per-life`: 0.18018 in Heaps for both lives, 0.16936 here for the second). A particle is a camera-facing square of side `size × globalSize` in world units, where Heaps' default sizes it in clip space with a factor of 0.4 (`particle-size-world-units`). The program discards below half alpha and writes depth instead of blending and sorting (`particle-alpha-tested`).
- **Two names moved for the compiler.** Heaps' `update` is `updateEmitter`, because `animation.ms` exports `update(ref clock, …)` and two `ref` free functions with one name resolved to the wrong one silently (`particle-update-name-collision`, card `2026-09-20-ref-receiver-not-an-extension.md`, fixed in msc c85d84fb8: `this ref` extensions dispatch by receiver). The random state is the field `sequence`: a field named `random` in the `Result.ok({…})` of `ParticleEmitter.create` made std's `Math.random` reachable, whose body calls an undeclared `time()` and failed clang (card `2026-09-23-literal-key-reaches-std-function.md`, fixed in msc c85d84fb8; Compiler notes).
- **Instance data: a stream mesh, not an `InstanceData` sibling** (Open questions, answered). `draw/streams.ms` `addStreamMesh(context, capacity)` puts a `GpuMesh` whose `instanceCapacity` is non-zero into the same table. Its instance buffer is made once at that capacity (`gpu3dMakeStreamBuffer`, sokol `dynamic_update`), and `writeStream` replaces its contents and sets the instance count, one `sg_update_buffer` per frame. A write the driver refuses (a buffer that is not valid, or more floats than it holds) is `StreamError.BufferRefused` and leaves the stream drawing nothing; a remake that gets only one of its two buffers destroys that one. It keeps no CPU copy: its owner holds the state it is written from and writes it every frame it draws, so a kept copy would be stale by construction. After a context loss, the loop that re-uploads meshes (`rebuildMeshes`) remakes a stream's buffers empty, with zero instances. A `writeStream` that finds its handles stale remakes them first, so the write after a loss is also the rebuild. The buffer is `dynamic_update` rather than `write_transient`: a transient buffer must be written every frame it is bound, and a host on the on-demand pacing redraws for a camera move while a paused emitter writes nothing new.
- **The particle program** (`particleVs`/`particleFs`) runs on the `Billboard` layout. Its corners sit around the root at ±0.5, as `Particles.hx` writes them, and each instance is eight floats, root and side then rgba, unlit. `gpu3d.c` asserts that its attribute slots are the billboard program's. Adding it found two defects in the bridge, both fixed at the source:
  - `PipelineCache.shaders` was sized by a hand-kept `PROGRAM_COUNT = 4`, so the fifth program indexed past it. The count is now `GPU3D_PROGRAM_COUNT` in `gpu3d.h`, the constant `gpu3d.c` asserts the `PROGRAMS` table against.
  - The core applied the camera and light blocks to every scene item. The particle program declares no light block, and sokol panics on `sg_apply_uniforms` for an undeclared slot. The cache now reads each program's declared slots off its shader description when it makes the shader (`gpu3dUniformSlotMask`), and `drawItem` applies a pass-wide block only where it is declared. That is reflection from the generated header, not a second hand-kept table.
- **Saturation is a look parameter; the palette swap already was one.** `PixelArtLook.saturation` is `h3d.Matrix.colorSaturate`: `rgb × (1 + s) − luma × s` with Heaps' `lumR/G/B`, where 0 leaves colour alone and −1 is grey. The post pass applies it after fog and before the palette LUT, so a greyed frame is still quantized to the palette. At 0 it is skipped, so the existing frames did not move. It sits in a new `colorAdjust` vec4 of the post block, which grew from 20 to 24 floats. The swap is M3's `setPalette`, which refills the LUT on the CPU and uploads it on the next frame. Measured: **2.33 to 2.46 ms** per refill at 16 levels and 21 colours (desktop, debug build, 200 refills per run, three runs). That is cheap for a day/night or seasonal change and too slow for a per-frame blend.
- **Effects stay a closed set, as fields of the look** (M3's question, answered; reopened for the forward preset on 2026-12-23, when `shaderProgram` let an app bring a program: `setEffects`, `src/void3d/screenEffect.ms`; the pixel-art preset keeps its look). Heaps' `RendererFX` is an open interface because a Heaps program can bring its own hxsl. The pixel-art preset's programs are members of the closed `Program` enum, so no caller brings one. Everything M11 needs folds into the one post pass M3 chose (outline, fog, saturation, palette), so the set is data, not a list. When an effect needs its own pass (bloom), it becomes a member of a closed union the preset matches on, not an interface.
- **The campfire has snow and embers, off unless configured.** `configureCampfireParticles(true)` adds two emitters, each on a stream mesh under its own node:
  - a disc 6 units up: 45 per second, 7 s lives, capacity 400, wind drift, fading;
  - a cone at the fire: 10 per second, capacity 48, rising, cooling from yellow to dark red.

  Both run for eight seconds of 1/30 s steps at setup, so snow is already falling in frame 1. `configureCampfireLookSchedule(true)` swaps to a cold palette at frame 5, sets saturation −1 at frame 10 and puts both back at frame 15. Every preset number lives in the example: nothing in `src/void3d` is named snow, ember or fading.
- **The scene's side tables shrink** (`scene-side-tables-never-shrunk`, which M7 assigned to this milestone). `remove` swap-removes a mesh or light node's row and repoints the node that owned the last row, through `meshOwners`/`lightOwners`. M11 adds no table, but it was done here rather than left: a wallpaper that adds and removes harvest objects for days is the churn the row describes, and the fix is local to `remove`. Draw order does not change, because every reader walks the tree and reads `payload`. The row is deleted.

**Acceptance, at tree `16e9bcbb`** (*fix(void3d): name the campfire's particle failures and put its comments back where they belong*, the review's fixes included). The gate is GREEN with 1 skip (device).
- **Tests.** **792**, 767 before M11. The 25 new ones are all headless:
  - 19 particle tests: values, the random sequence, emission and carry-over, `maxParts`, lifetime, bursts, order after deaths, determinism by seed, gravity on −Y, the cone and the disc, world against local emission, colour keys, the instance layout, per-life randoms, refused input, a capacity fixed at creation and `globalSize` drawn on an empty write;
  - 3 compaction tests, 2 stream-mesh tests and 1 on the program count.
- **Mutation controls**, each turned red and then restored:
  - gravity on +Y, the per-life reset dropped, the compaction's move dropped and the sphere's y term zeroed redden 1, 1, 3 and 1 particle tests;
  - dropping `releasePayload` reddens 3 scene tests, and dropping the repoint crashes the suite on an out-of-range row;
  - on the oracle, dropping the per-life reset makes `random-values-per-life` GRADUATE, and gravity on x mismatches `cone-forces-and-random-values`.
- **Oracle.** `tests/oracle/particles3d.cases` runs 9 cases through real Heaps at `2b84cc2` on node, with `Math.random` replaced by the port's generator after the `Emitter` is built. 8 agree and 1 diverges as declared. One of the 8 is a 20-step cone with random speed, random size, gravity and a force on three axes. Over five files the oracle is 69 agreeing and 11 declared divergences. Control: `Burst.time` back in `float32` mismatches `burst-at-a-tenth`.
- **Pixels.** The seven standing configurations, 28 frames, are byte-identical, and no baseline moved. Three configurations are new, and so are their baselines (32 in the manifest):
  - `campfireParticlesCapture` (`m11particles_*`) differs from `before_*` in 1816, 1820, 1756 and 1812 pixels: the snow and the embers;
  - `campfireParticlesRebuildCapture` rebuilds every mesh and both streams at frame 3 and is byte-identical to `m11particles_*`, so the stream rebuild draws the same particles;
  - `campfireLookCapture` (`m11look_*`) has 21, 16, 10 and 21 colours in frames 1, 6, 11 and 16. Frames 1 and 16 are byte-identical to `m3palette_*`, so the swap and the saturation come back exactly. The gate checks that (`capture look`).
- **Why `m11particles_*` was taken twice.** It was first adopted at `82e4e17` with `float32` particle time. The oracle then moved time to `float64`, which changes which particles exist in a frame (3340, 3288, 3168 and 3200 pixels against the first images), and the baseline was taken again in its own commit. Nothing else used the first images.
- **Saturation, measured with the palette off.** Setting −1 on the palette-off look changes every pixel of frame 11. No pixel's channels differ by more than one level, and the frame has 208 grey levels.
- **Allocation.** The `allocation` stage now holds `updateEmitter`, `spawn`, `stepParticle`, `colorAt`, `moveParticle`, `particleValue`, `emitterValue`, `writeInstances` and `writeStream` to no `ArrayCopy`. It reads them from the bench entry, which now runs with particles on. Control: a written `Vec<Particle>` copy injected in `stepParticle` fails it (`stepParticle=1`). A read-only `const` copy does not, because msc aliases it and emits no copy.
- **Bench.** No frame-state growth over 300 frames: 34 draw items, 38 nodes, 39 meshes, 5 pipelines. CPU per frame with particles on was 0.070, 0.109, 0.072, 0.079 and 0.080 ms over five gate runs, against 0.066 before M11 without particles. Those are five single samples, and there is still no threshold.
- **Size.** arm64 `libVoidAndroid.so` is 2,682,840 bytes, 174,448 more than M10. Not attributed.
- **PENDING3D** has 22 rows: `scene-side-tables-never-shrunk` is gone, and four are new.

**Still missing after M11.**
- **Nothing is translucent.** Particles pop out at half alpha. A blended particle needs sorting, and a decision about what the post pass does with a colour between palette entries.
- **Saturation is screen-wide.** Fading a single object would need a per-material parameter. M12 adds it for lit materials.
- **A palette swap costs a refill**, about 2.4 ms here and more on a phone. A cross-fade between palettes would need two kept LUTs and a blend in the post pass.
- **No particle is pickable**, and particles have no bounds for culling.
- **Particles have run on GLES3 only on the emulator.** After M11 landed, the palette-on campfire with snow and embers ran on the Android emulator (`tests/device/gles3Particles.png`: 21 palette colours plus the system navigation bar). That covers the stream buffer and the `Particle` program on GLES3. It does not cover the stream rebuild after a real context loss, which has still only been simulated on D3D11.
- **A stream mesh cannot be released.** Nothing removes a mesh from the `DrawContext`, so an effect made and dropped per event (a burst on each harvest) keeps its two buffers for the life of the context. The campfire makes two streams once.
- **Nothing enforces sokol's one update per buffer per frame.** A host that steps and writes an emitter twice in one frame hits a sokol validation error, not a `StreamError`.
- **Saturation has no CPU reference.** The formula lives only in `postFs` and is pinned by the `m11look_*` baseline, not by a headless test against `Matrix.colorSaturate`. M12 adds it: `colorSaturated` in `math3d.ms`, held to Heaps by `tests/oracle/color3d.cases`.

### M12 as built

- **Saturation is a lit-material parameter, applied to the material's colour before the lights.** The lit program reads it at `TOON_SATURATION` of the material's own block, the vec4 whose `TOON_LEVELS` already held the toon ramp levels, so the block keeps its size and layout and a caller that writes `[levels, 0, 0, 0]` sees no change. It greys `baseColor`, and the ambient and directional light are then applied to the grey. The point lights are not: `litFs` adds them without multiplying them by the material's colour, where Heaps multiplies every light in. That is M7's, recorded now in `light-params-divergence`, and it is why a greyed object still takes a warm tint from the fire. That is where Heaps' `h3d.shader.ColorMatrix` acts when it is added to a pass. It reads and writes `pixelColor`. `fwd/LightSystem.computeLight` puts `AmbientLight` at the head of the shader list, and `hxsl/Cache.compileRuntimeShader` reverses that list, so `AmbientLight`'s `pixelColor.rgb *= calcLight(…)` runs after the pass's shaders. That order was read from the Heaps source at the pin, not run: the node oracle calls Heaps' CPU code and never runs its shader linker. A Heaps object greys by adding that shader to its material's pass. Here it greys by having a material of its own, and the glTF path already takes a material per mesh from its caller (`gltfScene.ms` bindings).
- **Greying before the lights changes little on an object whose own colour is already grey.** Measured on the campfire's stones under the palette, frame 11: at −1, greying after the lights changes 88 216 pixels and greying before them 1 648, because the colour the stones show comes from the lights. The example greys the ground, whose own colour is blue. The first cut greyed after the lights; `docs/REVIEWS-3D.md` (M12) has why it moved.
- **One formula in the shaders.** `@block saturation` holds `saturated(rgb, amount)`, which skips at 0 and otherwise computes `rgb × (1 + s) − luma × s`. `litFs` and `postFs` both include it, and `postFs` lost its inline copy. The ten standing configurations stayed byte-identical through that move.
- **The CPU reference, pinned to Heaps.** `math3d.ms` `colorSaturated(this m: Mat4, amount)` is `Matrix.colorSaturate`: it builds the saturation matrix with Heaps' `lumR/G/B` and composes it after `m` through `multiplyAffine`, which is `multiply3x4`. `tests/oracle/color3d.cases` runs six cases through real Heaps at `2b84cc2` and all six agree: the matrix at −1, −0.5 and +0.4, a colour through it, the order of composition after a scale, and the offset row after a translation. A headless test ties the scalar form the shaders use to that matrix for four amounts and two colours, to 1e-6. It checks the formula, not the GLSL.
- **The GLSL, held to the reference byte for byte.** Because the saturation acts on the material's colour, the same grey can be made on the CPU. `configureCampfireGreyGround(s, true)` greys the ground's vertex colours through `colorSaturated` and keeps the scene's material. `configureCampfireGreyGround(s, false)` gives the ground its own material at `s`. At −0.75 with the post pass off, the two draw the same frames byte for byte. The gate holds both to one set of hashes (`m12greydirect_*`), as it holds the rebuilt campfire to `before_*`.
- **Not ported, and a PENDING3D row** (`material-saturation-only`). Heaps attaches a whole colour matrix to any pass. Here a material has a saturation amount on the lit program only. Billboards and particles have none, and nothing else of the matrix (contrast, gain, hue) exists.
- **The campfire greys its ground, off unless configured.** At 0 no material is added and the ground colour is untouched, so every older configuration builds the same scene. The pool grew by one toon block to hold the ground's.

**What the palette does to saturation, measured before any code.** A colour the palette cannot express is quantized to what the palette has, so whether a greyed object *reads* as grey is up to the palette, not the renderer. The screen-wide saturation of M11 measured it on the campfire palette at frame 11:

| saturation | pixels changed | colours |
|---|---|---|
| 0 | 0 | 20 |
| −0.25 | 251 396 (27%) | 20 |
| −0.5 | 198 796 (22%) | 18 |
| −0.75 | 535 840 (58%) | 15 |
| −1 | 897 152 (97%) | 9 |

The palette does not swallow saturation, but it takes it in steps, and not monotonically: −0.5 moves fewer pixels than −0.25. At −1 the frame turns brown rather than grey. The campfire palette has no neutral grey, and at 16 LUT levels the nearest entry to a mid grey is one of its warm browns rather than its bluish stone greys. A palette meant to show grey needs a grey ramp. That is content, and it belongs to the caller.

**Acceptance, at tree `76c4665b`** (*docs(device): record the ground greyed by its material on the GLES3 emulator*). The gate is GREEN with `GATE_DEVICE=1`.
- **Tests.** **828**, four more than the 824 before M12: `colorSaturate` at 0 is the identity, at −1 it gives the luma, the scalar form equals the matrix, and the matrix applies after the one it composes with.
- **Oracle.** 75 agree and 11 are declared divergences, over six files. `color3d.cases` adds six cases, all agreeing. Control: composing the saturation before `m` instead of after mismatches `saturate-after-scale` and `saturate-keeps-offset-row` on the oracle and reddens one headless test.
- **Pixels.** The ten standing configurations, 40 frames, are byte-identical. Three configurations are new, with eight new baselines (40 in the manifest):
  - `campfireGreyDirectCapture` (`m12greydirect_*`): the ground's material at −0.75 with the post pass off. It differs from `m3direct_*` in 162 824 to 162 836 pixels per frame.
  - `campfireGreyCpuCapture`: the ground's vertex colours greyed by `colorSaturated`, held to `m12greydirect_*`. It is byte-identical in all four frames. Control: −0.7 on the CPU against −0.75 in the material differs in every ground pixel (162 836 in frame 1).
  - `campfireGreyPaletteCapture` (`m12greypalette_*`): the ground's material at −0.75 with the palette on. It differs from `m3palette_*` in 13 192 to 13 424 pixels per frame, against 162 824 or more with the palette off: the campfire palette quantizes most of the greyed blue back to the blues it had.
- **GLES3, on the emulator.** The palette-on campfire with the ground at −0.75 ran on the `pixellight` AVD (`tests/device/gles3GreyGround.png`, recipe in `tests/device/README.md`). It differs from the same build at 0 in 20 789 pixels, against 274 between two shots of that ungreyed build. It is an emulator claim and not a pixel comparison with D3D11.
- **Allocation, bench.** Nothing new runs per frame, and both stages are unchanged.
- **Size.** arm64 `libVoidAndroid.so` is 2 704 216 bytes, +16 368 against the 2 687 848 before M12 on this msc. Not attributed.
- **PENDING3D** has 23 rows, one of them new.

**Still missing after M12.**
- **A greyed object reads as grey only under a palette with a grey ramp.** The campfire palette turns a grey brown.
- **Only lit materials have a saturation.** A billboard or particle cannot grey on its own.
- **No fade over time has run.** A caller fades an object by rewriting `TOON_SATURATION` of its block with `writeUniforms`, which the next draw applies with the rest of the block. No configuration here changes it after setup.
- **The GPU is held to the CPU for one colour at one amount.** The ground is a single colour and the configuration runs at −0.75; the oracle and the headless tests cover the formula at other amounts and colours, the GPU path only there.
- **The order against Heaps is read, not run.** No oracle case links `ColorMatrix` with `AmbientLight`; that needs Heaps' shader linker, which the node oracle does not run.

### M13 as built

- **Every light multiplies the material's colour.** `litFs` sums the ambient, the directional light and the point lights into one light and multiplies the (saturated) material colour by it. That is Heaps' default, `fwd/LightSystem.additiveLighting = true`: `AmbientLight.__init__fragment` starts `lightPixelColor` at the ambient, each light's `fragment()` adds to it, and `AmbientLight.fragment` ends with `pixelColor.rgb *= lightPixelColor`. Before M13 the point lights were added after the multiply, so a dark object took the fire's full colour and a greyed one kept the fire's colour on top of its grey; the M12 section above describes that state, and the sentence saying so left `light-params-divergence`. Now a light scales with the object: black stays black, and a grey object takes the light's hue at its own brightness, as in Heaps. Lighting is per pixel only, Heaps' default `perPixelLighting = true`; the billboard's `normalWeight` 0 is `PointLight.isAmbient`.
- **The directional light is Heaps' Lambert.** `max(n·l, 0) × power`, as `DirLight.calcLighting` computes `color × max(n·(−direction), 0)` without specular; `dirLight.xyz` already points toward the light. The spike's `step(0.35, n·l)` is gone and so is its row, `dir-light-stepped`. The human chose Lambert over keeping the step as a declared look on 2026-09-26: void3d is a renderer for any game, and a stepped or toon ramp is a look, which belongs to a preset.
- **Not touched, and why.** The point lights still quantize their energy to the material's toon levels with a 0.35 bias; that has its own row now, `point-light-toon-quantized`, and `Program.Billboard`, the grass-and-flame program, still adds the point lights to its colour (`billboard-points-added`). Both are the pixel-art look in the core, carried with `docs/REVIEWS-3D.md` "Audit before M13" findings 2–3. The campfire's light numbers were not retuned: how bright a light should be is the caller's.
- **What the palette does to Lambert.** A continuous light lands on palette entries the step never reached: on the campfire palette the stones' shaded sides fall to its blues and some tops rise to its red-browns. That is content. A palette that wants a smooth ramp needs one.

**The multiply, held on the GPU.** Under `material × light`, a pixel of the greyed ground is the same pixel of the plain ground times `grey / ground` per channel, whatever the light at that pixel. The ground is one colour (`0.15, 0.17, 0.30`), greyed at −0.75 to a ratio of `1.1256, 1.0226, 0.6878`. A probe held `campfireGreyDirectCapture` to `campfireDirectCapture` (post pass off) over every pixel that differs and is below 250:

| frames | ground pixels | within 1 of the ratio | off by more than 4 | worst |
|---|---|---|---|---|
| M13, frame 1 | 162 836 | 162 836 (100%) | 0 | 1 |
| M13, frame 11 | 162 832 | 162 832 (100%) | 0 | 1 |
| before M13, frame 1 (control) | 162 740 | 160 660 (98.7%) | 2 080 | 24 |

The control fails where the fire lights the ground and holds elsewhere, which is what an added point light predicts. The gate's `multiply` stage runs this check on every gate, in ImageMagick, reading the ground colour from the example and the luma weights from `math3d.ms`. Where it differs from the probe: it first fails, naming the clip, on any ground pixel that reaches 255 in the plain frame or in plain × grey/ground, where no ratio can hold (0 in the M13 frames, 72 to 96 near the fire before M13). Its counts: 0 of 162 824 to 162 836 ground pixels off in the four M13 frames, and 2 016 to 2 304 off in the four pre-M13 frames.

**How much of the change is which half.** Two trial shaders were rendered on the same tree: the multiply alone with the step kept, and the multiply with Lambert, which is byte-identical to the committed M13 frames. Frame 1:

| configuration | multiply alone | Lambert on top of it | M13 against before |
|---|---|---|---|
| palette off | 15 328 | 256 608 | 256 608 (27.8%) |
| palette on | 10 016 | 59 960 | 63 452 (6.9%) |
| ground greyed, palette on | 10 016 | 149 376 | 152 868 (16.6%) |

**Acceptance.** The baselines were retaken at `a170d81` with the gate GREEN and one SKIP (`device`). The last gate ran with `GATE_DEVICE=1` on the tree of `c7570af` (`03c134d`) and is GREEN with no SKIP; the commits after it are docs.
- **Pixels, re-baselined by design.** All 40 hashes of the ten baselines were retaken in `a170d81`, their own commit, with the names kept: `before`, `m3palette`, `m3preview`, `m3direct`, `m3depth`, `m6spin`, `m11particles`, `m11look`, `m12greydirect`, `m12greypalette`. Against the pre-M13 images, frame 1: palette off, postPass off, DepthTexture and spin 256 608 to 256 616 pixels (PAE 50 629); palette on and preview 63 452 and 65 280 (PAE 46 517); particles 255 852; greyed ground 256 608 (postPass off) and 152 868 (palette on). The relations the gate holds between configurations still hold byte for byte in every frame: the rebuilt campfire against `before`, the rebuilt particles against `m11particles`, the ground greyed on the CPU against the ground greyed by its material, and the look's frames 1 and 16 against `m3palette`.
- **Tests, oracle.** 864 tests and 75 / 11 oracle cases, unchanged: the lit formula lives only in the GLSL, and the node oracle does not run Heaps' shaders. The `multiply` stage is what checks the formula.
- **GLES3, on the emulator.** `tests/device/gles3Lambert.png`: the palette-on campfire under M13 differs from the pre-M13 build, both run in one boot, in 13 306 and 13 540 pixels (6.5%), against at most 1 245 between two shots of one build or 446 between two boots; D3D11 moves 6.9% of the same frame. An emulator claim, not a pixel comparison.
- **Size.** arm64 `libVoidAndroid.so` 2 791 992 bytes on msc `2925176a`, against 2 795 728 before M13 on msc `145f4a08`. The two were built by different compilers, so the −3 736 is not M13's, and nothing measured it on one.
- **PENDING3D** has 24 rows: `dir-light-stepped` deleted, `point-light-toon-quantized` and `billboard-points-added` added.

**Still missing after M13.**
- **The point lights are stepped** (`point-light-toon-quantized`), and the billboard program adds them unmultiplied. Both are the pixel-art look inside the core, carried with `docs/REVIEWS-3D.md` "Audit before M13" findings 2–3.
- **No specular.** Heaps' `DirLight` and `PointLight` have an `enableSpecular` branch; this port has none, and the lit material has no `specPower` or `specColor`. Built 2026-12-07 ("Forward specular" below).
- **The non-additive model is not ported.** `additiveLighting = false` scales the lights by `1 − ambient`; only the default exists here.
- **The formula has no CPU reference.** It is held by the `multiply` stage and the baselines, not by a headless test; a CPU copy of `litFs` would only check itself.

### M14 as built

- **The core and the pixel-art preset each have their own programs.** Three GLSL files replace one. Since then every stage is MetaScript (`shader3d.ms`, `post3d.ms`, `pixelArt3d.ms`, [SHADER.md](SHADER.md) Tier 3) and the three files are gone; the split below is the one they keep:
  - `shader3dBlocks.glsl`, included by both, holds every uniform block the CPU writes, so each layout has one definition.
  - `shader3d.glsl` is the core's.
    - `Lit` shades the way Heaps' forward renderer does, into one colour output: the (saturated) material colour times the ambient, Lambert and the point lights, the point lights no longer stepped. Their curve is still the spike's window, `(1 − d/radius)²`, not Heaps' `params` attenuation (`light-params-divergence`).
    - `Particle` writes one colour output.
    - `Copy` is `h3d.pass.Copy` for a source of the target's own size: it fetches the texel under the fragment, clamped to the source, and keeps the source's alpha as Heaps' `Copy` does (`h3d/pass/Copy.hx` `CopyShader`: `pixelColor = texture.get(calculatedUV)`), where Heaps samples at the fragment's UV. The Forward target holds premultiplied colour, so a `background` cleared to `(0, 0, 0, 0)` reaches the compositor as a see-through frame, the view contract of [EMBED.md](EMBED.md); the web driver asks for a premultiplied canvas for the same reason. Measured 2026-10-11 in Chrome on WebGL2 and WebGPU: a magenta page behind a glTF viewer shows through outside the model and not inside it. It wrote alpha 1 until then.
  - `pixelArt3d.glsl` (`@module pixelArt`) is the preset's. Its lit and particle programs are the ones the core had until now, with the toon ramp and the normal and depth target; then the billboard, post and blit programs.
  - `gpu3d.c` includes both headers. `_Static_assert`s hold three things at compile time:
    - every program of one vertex layout to the core's attribute slots;
    - the four shared blocks to one size and one slot in both headers;
    - the program count to the 16 that the pipeline key's and the map's four bits hold.
- **A program map says what a renderer draws for the program a material names** (`programMap.ms`). **NEW MECHANISM**, approved with the M14 row. Heaps' `Output.setupShaders` composes a pass from the material's shaders, the output shaders and the light system's (`computeLight`); a toon ramp belongs to that last part. Fixed sokol-shdc programs cannot compose, so a preset swaps the whole program instead.
  - The core draws `Lit` and `Particle` as themselves (`ProgramMap.core()`), and `Renderer.create` keeps its signature. A preset passes its own map to `Renderer.createDrawing`. The pixel-art map draws `PixelArtLit` for `Lit`, `PixelArtParticle` for `Particle`, and `Billboard` as itself.
  - `beginFrame` checks every item, and the camera and light lengths, before it writes anything; only then does it write the blocks and record each item's program in `Renderer.drawn`. It refuses an item whose material names a program the map does not hold (`RendererError.ProgramNotDrawn`). It also refuses a material whose block is not the one the drawn program reads (`RendererError.MaterialBlock`): the one slot that program declares that is neither pass-wide nor the model matrix, at the length its shader declares, or no block when there is no such slot.
    - That comes from the shaders themselves: `uniformBlockLength` reads the size off the program's shader desc, which is static data and needs no GPU.
    - A test holds every length the CPU writes to it: camera, lights, material, model, sprite, post and blit.
  - `drawPassList` then draws each item with its resolved program, and nothing can fail once a pass has begun. `drawPassLists` must be given the span `beginFrame` accepted.
  - The map is a value: a `BitSet<Program>` and four bits per program in a `uint64`. It allocates nothing; `Renderer.drawn` grows only when the item count does, like the pass lists. The `allocation` stage covers `drawnFor` and `blockFits`.
  - What it can regress: a preset whose map leaves out a program its scene uses, or gives a program a material whose block it does not read. Both are a refused frame before anything is drawn.
- **The model matrix follows its slot, not a program's name.** `drawItem` applied it when `material.program == Program.Lit`, which under a map would have skipped `PixelArtLit` without a word. The model block moved to binding 4, which no other block uses. `drawItem` applies it where the drawn program declares that slot, the idiom the pass-wide blocks already used.
- **The pixel-art preset refuses a stepped item without ramp levels.** This closes the M13 review's defect finding 8. For each item the preset draws with `PixelArtLit` or `Billboard`, `renderFrame` reads the levels in that program's block (`RAMP_LEVELS`, `SPRITE_RAMP_LEVELS`). Anything that is not at least 1, NaN included, answers `PixelArtError.RampLevels` before anything changes. A missing block is the core's `MaterialBlock`. The check reads the map the core holds, and its `match` names every program, so a program added later does not compile until someone says whether it steps its lights.
- **Renderers sharing a `DrawContext` forget its pipelines once per GPU context.** `PipelineCache.generation` records the context its handles belong to, so a second core adopting the same new context does not drop the pipelines the first one just made. It is read, not run: only the Android bridge ever changes the generation.
- **Names moved to what they belong to.**
  - `gpu3d.ms` keeps what the core reads: `MATERIAL_UNIFORM_SLOT`, `MATERIAL_UNIFORM_LENGTH` and `MATERIAL_SATURATION`. The `TOON_*` constants are gone.
  - The preset's `RAMP_LEVELS`, `SPRITE_*`, `POST_*` and `BLIT_*` live in `pixelArtRenderer.ms`.
  - `Program.Post` and `Program.Blit` are `PixelArtPost` and `PixelArtBlit`.
- **A forward preset** (`forwardRenderer.ms`), as `h3d.scene.fwd.Renderer` is on `h3d.scene.Renderer`: the default, alpha (back to front) and additive lists in one pass, with no depth or normal pre-pass.
  - It draws the core's programs into a colour and a depth target of its own, at the framebuffer's size, then copies to the swapchain. Heaps draws into whatever target is current. Here the scene needs targets of its own because the Android swapchain has no depth buffer (`bridgeAndroid.c` sets `depth_format` to none), and the GLES3 frame below is that path running.
  - It needs only the core's blocks (`FORWARD_UNIFORM_LENGTH`), and it refuses a `Billboard` material by the map.
- **The campfire through it.**
  - `configureCampfireForward(true)` draws the campfire through the forward preset at the framebuffer's resolution, with the configured pan and snap. The preset has no sub-pixel offset, so a snapped camera stays on the pixel grid. Pan and snap are read, not run: the forward capture has neither.
  - The grass and the flame are hidden, because their program is the pixel-art preset's until M15.
  - The frame records the view it drew, so `campfireTap` and `campfirePixelOf` map through it. That is read, not run either: the `pick` stage taps the pixel-art path only.
  - `stepScene` and `advanceClocks` were cut out of `frameCampfire` verbatim, so both presets run the same scene steps. The pixel-art frames staying byte-identical is what shows the cut changed nothing.
  - The example holds both renderers on one context whichever it draws with: one more mesh and one more material than before.
- **A compiler bug, carded and fixed in msc c85d84fb8, no longer parked here.** `return Result.err(…)` inside a statement `match` arm did not take the function's return type (`~/metascript/.inbox/compiler/2026-09-26-return-in-match-arm-loses-function-type.md`). The first cut bound the refusal to a typed local in the preset's stage loop. Resolving items in `beginFrame` left no arm that returns, so the local and its row are gone.

**Acceptance, at `ab43adc` (tree `1869a4c`).** The gate is GREEN with one SKIP (`device`). The log is not kept in the repository.
- **Pixels.**
  - The thirteen standing configurations, 52 frames, are byte-identical to the 40 hashes of M13. That is the claim M14 makes for the pixel-art preset: its programs are the core's old ones. The tree of the first code commit (`2e3830c`), without the forward preset, was gated on its own and held them too.
  - One configuration is new, `campfireForwardCapture` (`m14forward_*`, four hashes, 44 in the manifest): the forward preset with snow and embers, so both core programs draw. It is a new baseline, not a re-baseline. Every later gate drew it byte-identical, the clamped copy included.
- **Tests.** **882**, eleven more than the 871 of the M13 land. Of those 871, seven are void2d's, which landed between M13's first gate (864) and its land. The eleven:
  - three on the map: the core's, the preset's, and replacing an entry;
  - the reflected block lengths against every constant the CPU writes with;
  - the core refusing an unmapped material before it writes the camera, and refusing a lit material without its block while it takes one with it;
  - the forward preset's pool, copy material, size and map refusals, and its refusal of a lit material without its block;
  - the pixel-art preset refusing an unmapped program; a missing block, a zero ramp and a NaN ramp on a lit material; a zero ramp on a billboard.
- **Controls.** These were run in the session; their logs are not kept.
  - Leaving out the nibble clear in `drawing` fails exactly "drawing a name again…".
  - Leaving out `beginFrame`'s program check lets the refused frame reach sokol: the test binary dies in `_sg.valid`.
  - Leaving out its block check does the same.
- **GLES3, on the emulator.**
  - `tests/device/gles3Forward.png` is the forward preset: 385 colours, depth-tested, with the snow. Two shots differ in 7 914 pixels, the particles moving.
  - The pixel-art build of M14 against the M13 build differs in 522 to 1 577 pixels. Two shots of one build differ in 544 to 1 245. The evidence is where the differences are. Three pairs were located: M14 against M13, two M14 shots and two M13 shots. In all three the differences fall in the same box of about 195×120 pixels around the fire, which flickers, and nothing differs outside it. This is an emulator claim, not a pixel comparison, and it was taken before the review's fixes.
- **Size.** arm64 `libVoidAndroid.so` is 2 903 984 bytes, +111 992 against M13 on the same msc (`2925176a`). The embedded shader sources grew from 87 723 to 120 551 bytes (+32 828): the core's three programs in six backends. The rest is not attributed.
- **Bench.** `meshes=40`, one more: the forward core's screen triangle. There is no frame-state growth.
- **PENDING3D** has 23 rows:
  - `point-light-toon-quantized` deleted: the core no longer steps, and the preset's ramp is its look, with its levels checked;
  - `billboard-points-added` moved with its program to `pixelArt3d.glsl`;
  - `light-params-divergence` now says the point light's curve is the spike's, not Heaps'.

**Still missing after M14.**
- **`Program.Billboard` is still the pixel-art preset's.** Materials name it, so the forward preset refuses it. M15 is a core billboard in Heaps' textured-particle shape, and the preset's form of it. Its block will not be the core one's: the map swaps programs, and `beginFrame` refuses a block the drawn program does not read. So the M15 row decides how a material carries the preset's floats, for example reserved in the core block as `MATERIAL_UNIFORM_SLOT` does for `RAMP_LEVELS`.
- **Nobody outside `src/void3d` can add a program.** The program table is closed: a game with a look of its own adds its programs and its map here. Programs a caller owns would be a mechanism of their own.
- **The forward preset is minimal.** It has no sRGB conversion (neither has the pixel-art preset) and no MSAA, and it draws at the framebuffer's size only.
- **The forward preset's context-loss rebuild is read, not run.** The generation only changes on Android, and the emulator run did not force a loss.

### M15 as built

- **A core billboard in Heaps' textured-particle shape.** `Program.Billboard` is now the core's (`shader3d.glsl` `billboardVs`, `billboardFs`): `h3d.parts.Particles` drawn with a texture.
  - **The instance** is a position, a width and a height in world units, the uv rect of its atlas tile, and an rgba colour: 13 floats in the new `VertexLayout.Billboard` (`billboard.ms` `BillboardInstance`, `pushTo`). The quad faces the camera along `cameraRight` and `cameraUp`. Its root is in world space, as with Heaps' `isAbsolute`, so the program takes no model matrix. Where the quad sits around its position is the caller's corner buffer (`billboard-anchor-is-the-callers`).
  - **The colour** is the material's colour times the texel times the instance's colour, in Heaps' order: `BaseMesh` starts `pixelColor` at `color`, `Texture` multiplies the texel in, `VertexColorAlpha` the vertex colour. A fragment whose alpha, that same product, is under half is discarded (`particle-alpha-tested`), so a fading billboard vanishes at half alpha as a particle does.
  - **The light.** A lit material multiplies in the ambient, Lambert and the point lights, as `Lit` does, at the fragment's world position (Heaps' `pixelTransformedPosition`). The normal points toward the camera: Heaps' `GpuParticle` takes `camera.dir`, and `cross(cameraRight, cameraUp)` is its orthographic limit (`billboard-normal-toward-camera`, which also records that Heaps' CPU `ParticleShader` points the other way). `BILLBOARD_LIGHT` 0 leaves the lights out, as Heaps' `particles3D` material does with `light: false`; the flame is drawn that way. A zeroed block draws nothing: its colour's alpha is 0.
  - **The atlas.** `AtlasTile.split` is `h2d.Tile.split(frames)` across a whole texture, and `AtlasTile.ofFrame` one frame of it. The stride is truncated to whole pixels, the uv computed in float64 and stored as float32, as `Particles.draw` writes it. Both refuse no frames, a width under one pixel a frame (negative included), and `ofFrame` a frame outside the atlas. Heaps is laxer in two places: `split(0)` takes the frame count from the texture's aspect, and `Particles.draw` falls back to frame 0 for a missing one.
- **The frame is a uv rect per instance, not a count in the material.** sokol-shdc refuses a uniform block that the vertex and the fragment stage both read ("conflicting uniform block definitions"), and the uv is a vertex output. Heaps' CPU `Particles.draw` also writes each vertex's uv from the particle's `h2d.Tile`. `GpuParticle`'s frame divisions are shader parameters instead, which here would need a second material block for the vertex stage. gpui's sprites carry their `AtlasTile` per instance too.
- **The preset's floats live in the core block** (decided with the human before the row), as `RAMP_LEVELS` sits in the lit block. `billboardParams` (binding 2, eight floats) holds the colour at `BILLBOARD_COLOR`, then:
  - at 4 the pixel-art ramp levels (`BILLBOARD_RAMP_LEVELS`);
  - at 5 the core's `BILLBOARD_LIGHT`;
  - at 6 the pixel-art `BILLBOARD_LIGHT_HEIGHT`.

  A block per preset, the other route, would have been a new mechanism to carry two floats.
- **The pixel-art preset's form.** `Program.PixelArtBillboard` (`pixelArt3d.glsl`) reads the same block and layout, and the preset's map draws it for `Billboard`.
  - Its look is the old grass-and-flame shader's: the point lights stepped to the ramp and added, taken `BILLBOARD_LIGHT_HEIGHT` above the root with no normal; the normal and depth target; alpha 0, so the post pass does not outline it.
  - What was campfire vocabulary in the core is gone (`docs/REVIEWS-3D.md` "Audit before M13" finding 2). `grassColor` is the material's colour. The `texel.r` mask is the texel, because the tuft texture is grey. The `* 0.25` atlas is the instance's tile. The `0.25` above the root is a material float. `mix(…, emissive)` is `BILLBOARD_LIGHT`. The texture is `billboardTexture`, not `spriteTexture`.
  - The ramp check refuses a lit billboard without levels and lets an unlit one through; a block too short to hold them is the core's `MaterialBlock`.
- **`beginFrame` refuses two more things by name, before anything is written** (found by the review). It already refused a program the map does not draw and a block the drawn program does not read. Now:
  - a mesh whose vertex layout is not the drawn program's (`RendererError.VertexLayout`). `vertexLayoutOf` is an exhaustive `match`, so a new program does not compile until it names its layout. M15 made this matter: `Particle` and `Billboard` are two instanced layouts on the same corner buffers;
  - a material with half a raw binding, or without a texture that is no material role and that the drawn program declares (`RendererError.MaterialTexture`; a role left unset reads its stand-in, M22 below), read off the shader desc as the block lengths are (`textureSlotMask`, `samplerSlotMask`). `Billboard` is the first core scene program that samples a texture.
  - Both presets pass them on (`PixelArtError`, `ForwardError`).
- **Every vertex layout is held to its writer** (found by the review). sokol lays a buffer out in attribute slot order, so `gpu3d.c` asserts that order for `Lit`, `Particle` and `Billboard` at compile time. `layoutFloats` reads each buffer's floats back off `describeLayout`, and a test holds them to `LIT_VERTEX_STRIDE`, `STREAM_INSTANCE_STRIDE`, `PARTICLE_INSTANCE_STRIDE` and `BILLBOARD_INSTANCE_STRIDE`.
- **Names.** M11's stream layout (root, side, rgba) is `VertexLayout.Particle`; `Billboard` is the new layout. The preset's `SPRITE_*` constants are gone: `gpu3d.ms` has `BILLBOARD_UNIFORM_SLOT`, `BILLBOARD_UNIFORM_LENGTH`, `BILLBOARD_COLOR` and `BILLBOARD_LIGHT`, and `pixelArtRenderer.ms` has `BILLBOARD_RAMP_LEVELS` and `BILLBOARD_LIGHT_HEIGHT`.
- **The campfire.**
  - Its grass and flame are `BillboardInstance`s with their tiles from `AtlasTile.split`, one material block each, written by name.
  - It keeps the flame's instances, as it keeps its pixels, so a lost context replays them.
  - `configureCampfireForward` no longer hides the billboards: the forward preset draws them with the core billboard.
  - It is inside the gate's `style` stage now, as that stage's comment already said.
- **A compiler bug, fixed.** A `Result` narrowed by an early return or an `if (r.ok)` was not narrowed inside a loop nested in a loop; fixed in msc c85d84fb8, so the campfire's `buildGrass` reads `tiles.value[variant]` in its loops.

**Acceptance.** The gate at `6e1f1be`, before the rebase onto `main`'s void2d P4, is GREEN with one SKIP (`device`). The rebased tip gated the same, with the device (`docs/REVIEWS-3D.md`, M15, "Numbers"). The logs are not kept in the repository, and neither is the probe or its logs.
- **Pixels.**
  - The thirteen pixel-art configurations, 52 frames, are byte-identical to their hashes. That was measured before the row, on a probe of the preset's form on the new layout with no core program yet, and held at every commit after it, the review's fixes included.
  - The probe was controlled two ways. Reassociating the colour product, `color × (texel × instance)`, left all 52 frames identical, so the identity does not hang on one evaluation order. Scaling the grass colour by 1.002, about 0.15 of an 8-bit level, broke them: AE 213 208 to 228 616 in the palette-off configurations, 3 228 to 3 488 in the palette-on ones.
  - The committed form takes the light height from the block instead of the literal 0.25 and discards on the whole alpha instead of the texel's; both stayed identical.
  - `m14forward_*` is re-baselined by design in its own commit (`54a7716`), names kept: the forward frame now draws the grass and the flame. Against the old frames: AE 664 396 to 664 532 (72%), PAE 58 339. The control is the commit before it (`4f9c7ec`): the same code with the two billboard nodes hidden, which drew `m14forward_*` byte-identical.
  - The new `unlit` stage holds the core billboard's unlit path exactly: the flame is colour 1 and unlit, so each of its three texel colours must be in every forward frame (10 to 87 pixels each). None of them is in the frame without billboards: 0 in the four pre-M15 `m14forward` frames. The lit path has no such check; its look is held by the baseline alone.
- **Tests.** **892**, ten more than M14's 882:
  - five on the atlas: quarters, the float32 thirds, a width the frames do not divide, the refusals (a negative width included), and `split`;
  - the instance written in the layout's order, and every layout's floats against its writer's stride;
  - `right × up = −forward` for the camera's basis at four yaws and three pitches, the direction `billboardVs` relies on;
  - the core refusing a billboard without its texture and sampler;
  - a billboard block too short for the ramp levels, refused by the core through the preset.

  The map, block and ramp tests were rewritten for the new program, and the lit-block test now also refuses a lit material on the screen triangle's layout.
- **Controls.**
  - Removing the stride truncation fails "a width the frames do not divide…".
  - Leaving out the layout check fails "the core refuses a lit material without its block, or on a mesh of another layout".
  - Leaving out the texture check lets the refused frame reach sokol: the test binary dies in `_sg.valid`.
  - Swapping two `in` declarations of `billboardVs` fails the compile on both attribute asserts.
  - Lighting the flame fails `unlit` (and the captures).
- **GLES3, on the emulator** (`tests/device/README.md`, `gles3Billboard.png`).
  - The forward preset draws the grass and the flame at 30 fps, and the flame's three texel colours are there exactly; M14's `gles3Forward.png` has none of them.
  - The pixel-art build of M15 against M14's, both on msc `598ca62e` in one boot, differs in 666 to 2 034 pixels, against 374 and 1 792 between two shots of one build. In all five pairs the differences fall inside one box of about 197×125 pixels around the flickering fire, and nothing differs outside it. That is an emulator claim, not a pixel comparison.
- **Size.** The gate's arm64 `libVoidAndroid.so` is 2 990 464 bytes at `6e1f1be`, but msc was synced between M14's gate (`2925176a`) and this one (`598ca62e`), so the difference is not M15's. On one msc (`598ca62e`), the pixel-art device entry grows from 2 923 856 bytes at M14 to 2 992 216 at M15 (+68 360). The embedded shader sources grew from 120 551 to 145 494 bytes (+24 943): the core billboard in six backends, and the preset's rewritten one. The rest is not attributed.
- **Bench.** `meshes=40`, as in M14, and `pipelines=5`. There is no frame-state growth.
- **PENDING3D** has 25 rows:
  - `billboard-points-added` deleted: the core billboard multiplies the lights in, and the preset's add is its look;
  - `billboard-normal-toward-camera`, `billboard-anchor-is-the-callers` and `nested-loop-narrowing-bound` added;
  - `particle-alpha-tested` and `particle-size-world-units` now cover the billboard.

**Still missing after M15.**
- **Who owns a billboard's corners** is open (`billboard-anchor-is-the-callers`). Heaps centres the quad on its position; the campfire anchors it at the bottom, and moving it moves the campfire's pixels. That is the human's call, and an emitter that writes billboards should not come before it.
- **An emitter cannot draw textured particles.** (Historical; `writeParticles` now writes sheet frames on the visual layout.) `particles.ms` wrote the `Particle` layout. Heaps' `Emitter` animates a particle's `frame` over `frames` (`Data.frame`), which would need `writeInstances` for the billboard layout.
- **Two ports of `h2d.Tile`.** void2d has its own (`src/void2d/types.ms` `Tile`, with a texture view, `sub` and float32 uvs). void3d has never imported void2d, and merging them crosses into that lane, so `AtlasTile` is its own. `Tile.split`'s `vertical` and `subpixel`, and a grid of frames, are not ported.
- **Billboards have no rotation or ratio** (`particle-size-world-units`), **are alpha-tested** (`particle-alpha-tested`), and **have no saturation** (`material-saturation-only`).
- **The lit billboard has no exact check.** The `unlit` stage holds the unlit path; the lit one is held by the forward baseline only.

### M16 as built

- **The core owns the quad.** `Particle` and `Billboard`, the two quad layouts, have no vertex buffer. Every program of them includes `quadCorner` (`shader3dBlocks.glsl`) and reads its corner as `QUAD_CORNERS[gl_VertexIndex]`, one of six corners at ±0.5 over two triangles.
  - The corners are Heaps' quad: `Particles.draw` writes each particle's four corners at ±0.5 around it (`Particles.hx:301`). Reading them by the vertex index with no buffer behind them is Bevy's way: `sprite.wgsl` builds its four corners from the bits of `vertex_index` and has no vertex buffer. Here the corners are a table of six, so the two triangles need no index buffer.
  - This is a **NEW MECHANISM**, approved before the row: a vertex input made from the vertex index, not read from a buffer. It adds no GPU resource and removes three: the corner buffer each of the campfire's two streams made, and the one the campfire made and remade itself.
  - sokol-shdc translates `gl_VertexIndex` for every backend it emits: `gl_VertexID` on GLES3, `SV_VertexID` on HLSL, `vertex_id` on Metal, `vertex_index` on WGSL (probed before the row).
  - **The instances step in vertex buffer 0**, and no layout uses slot 1. sokol's WGPU and Vulkan backends end a pipeline's buffer list at the first slot with no stride (`sokol_gfx.h:19547`, `:22663`), so instances in slot 1 behind an empty slot 0, the first cut, would not have made a pipeline there. The design review found it; D3D11 and GL never noticed. `bindItem` binds a quad mesh's instance buffer into slot 0. A test holds that the quad layouts are exactly the layouts whose buffer 0 steps per instance (`layoutPerInstance`, read off `describeLayout`) and that no layout has floats in buffer 1.
  - What it can regress: a GLES3 driver that mishandles `gl_VertexID` under instancing, or a constant array indexed by it. The emulator ran all three programs of the pixel-art and forward presets (below); no phone has, and nothing has run on WGPU.
- **A billboard carries its anchor.** `BillboardInstance.anchor` is Bevy's `Anchor`: the point of the quad that sits at the instance's position, in quad units across and up, with the centre at 0 and a side at ±0.5. `billboard.ms` has Bevy's nine names (`ANCHOR_CENTER`, `ANCHOR_BOTTOM_CENTER`, …). Both billboard programs place a corner through one function, `billboardPoint`: `position + right × (corner − anchor).x × width + up × (corner − anchor).y × height`. The uv still takes each corner's tile edge by the corner's sign, so the anchor never moves the texture on the quad. An instance is 15 floats.
  - Heaps has no anchor for a particle: `Particles.draw` always centres, and `ANCHOR_CENTER` is that default. A literal that leaves `anchor` out gets it, since an omitted field is zero (Compiler notes). The anchor is an addition whose default is Heaps' behaviour, as M9's stepped sampling was, so it has no PENDING3D row.
  - Heaps' own pivot, `h2d.Tile`'s `dx` and `dy`, is not the anchor. It is a pixel offset of a 2D tile, and `Particles.draw` never reads it. The anchor is in quad units, so it holds at any size.
  - Bevy applies its anchor on the CPU, into a 2D sprite's model matrix. A billboard turns with the camera and has no model matrix, so the anchor acts along the camera's right and up, in the vertex shader. It is a per-instance attribute because the one block a billboard reads belongs to the fragment stage, and sokol-shdc refuses a block that both stages read (M15 as built).
  - The pixel-art preset takes its point lights `BILLBOARD_LIGHT_HEIGHT` above the instance's position, which is the anchor's point on the quad. The core billboard shades each fragment at its own world position and does not depend on the anchor. No test holds the preset's light point.
- **A mesh's constructor fixes its layout.** `meshFor` builds a lit mesh from its `MeshData`. `GpuMesh.fullscreen` builds the screen triangle. `GpuMesh.billboards` builds a billboard mesh whose instances the caller keeps, and `GpuMesh.streamMesh` builds the particle stream; the last two share one `quadMesh` shape. `GpuMesh.external`, which took any layout, is gone. It could build a quad-layout mesh with a vertex buffer and no instances, and nothing refused one.
  - `beginFrame` refuses a quad-layout mesh with a vertex buffer, with other than six vertices, or with instances and no buffer for them, by name (`RendererError.QuadMesh`, and `PixelArtError` and `ForwardError` pass it on) before anything is written.
  - `drawItem` skips a mesh with nothing to draw: no elements, or no instances. A stream whose remake the driver refused is such a mesh, and so is a lit mesh whose re-upload was refused (`drawsNothing`). Before M16 both reached sokol with an empty buffer slot, a validation panic in a debug build; now they draw nothing and stay stale for the next rebuild.
  - A struct literal can still build a per-vertex mesh with an instance buffer; nothing refuses that.
- **The campfire** anchors its grass and flame at `ANCHOR_BOTTOM_CENTER`, where its own corner buffer had put them, and drops that buffer and its rebuild. `configureCampfireFlameAnchor` moves the flame's anchor for the capture below.
- **The compiler changed under the milestone.** msc was synced to `c54a8671` on 2026-09-27, and it refuses a write through a `const` binding (Compiler notes). The sweep that makes every written binding `let` is its own commit, before the row, and it touches void2d's files as well as void3d's, because the gate runs both lanes' tests. The void2d lane made the same sweep on its branch (`6e90500`); the two change the same lines the same way except where the branches had already diverged.

**Acceptance.** The gate is on msc `c54a8671`; no number here compares with M15's msc (`598ca62e`). The logs are not kept in the repository.
- **Pixels.**
  - The fourteen standing configurations, 56 frames, are byte-identical to their 44 hashes. The quad from the vertex index, minus the bottom-centre anchor, gives exactly the corners the campfire's buffer held, and the frames bear it out.
  - One configuration is new, `campfireAnchorCapture` (`m16anchor_*`, four hashes, 48 in the manifest): the forward frame with the flame anchored at its bottom left. It is a new baseline, not a re-baseline. The new `anchor` stage holds it against `m14forward_*`. The box around the flame's three texel colours moves right by 18 pixels at both edges in all four frames, and its rows do not move. Every other capture anchors across the centre, so this is the only check of the anchor's x, and through `billboardPoint` it holds the pixel-art preset's placement too. The distance is pinned by the hashes.
  - `unlit` counts the same flame pixels as M15: 19 68 57 14 87 55 13 63 66 10 70 54.
- **Tests.** **956**, four more than M15's 952: a billboard or stream draws its instances on the quad and the screen triangle its vertices; a quad mesh off its shape; the quad layouts against `describeLayout`; Bevy's nine anchors. The map, block and texture tests were rewritten for the constructors, and one refuses three off-shape quad meshes by name and takes an unwritten one.
- **Controls.** These were run in the session; their logs are not kept.
  - The anchor left out of both billboard programs changes 694 920 to 694 924 pixels of the pixel-art palette-off frames and 692 408 to 692 502 of the forward frames: every tuft and the flame sink by half their height.
  - The anchor's x mirrored in the core billboard alone leaves every standing capture byte-identical, the forward one included, and fails `anchor` (the flame moves 16 pixels left). This is the slip no other capture can see.
  - Leaving out the quad-shape refusal lets the refused frame reach sokol: the test binary dies in `_sg.valid`.
- **GLES3, on the emulator.** `pixellight`, the instances in slot 0, one boot, cold starts; the screenshots are not kept.
  - The pixel-art build (`campfireGreyOffEntry.ms`) renders 23 colours. Against the M15 build that was still installed (msc `598ca62e`), two shots differ in 769 and 1 484 pixels, inside a box of about 190×125 around the flickering fire. Two shots of M15 differ in 1 970.
  - The forward build has the flame's three texel colours exactly (5, 14, 9 and 2, 16, 9 pixels), as `unlit` holds on D3D11.
  - The pixel-art build with snow and embers renders 24 colours.
  - `gl_VertexID` is in each `libVoidAndroid.so` 8 times.
- **Size.** arm64 `libVoidAndroid.so` is 3 023 208 bytes at `7f944d0`. The sweep commit (`967c6b7`), M15's code on the same msc, builds 2 996 992: +26 216. Not attributed.
- **Bench.** `meshes=40` and `pipelines=5`, as in M15, with no frame-state growth. The meshes are the same; the buffers under them are three fewer.
- **PENDING3D** has 24 rows: `billboard-anchor-is-the-callers` is deleted.

**Still missing after M16.**
- **No phone and no WGPU run.** Everything above is D3D11 and the emulator. `gl_VertexID` with every attribute stepping per instance, and a constant array indexed by it, are the new GLES3 risks.
- **The pixel-art preset's light point from the anchor has no check.** The campfire only draws bottom-centre anchors in that preset.
- **An emitter still cannot draw textured particles** (Heaps' `Data.frame` over `frames`). It can now write billboards whose anchor is the core's; `particles.ms` wrote the `Particle` layout only (retired; see the M11 note).
- **A struct literal can build a per-vertex mesh with instances** that nothing refuses.
- The rest of M15's list stands: two ports of `h2d.Tile`, billboards with no rotation, ratio or saturation, and alpha-tested only.

### M17 as built

- **A mesh and a material are named by a generational id.** `MeshId` and `MaterialId` are an index and the generation the slot had when it was handed out. They come from `Slots` (`slots.ms`), the table M6 wrote for the scene's nodes; it moved out of the scene and now serves the scene, the meshes and the materials (`e0a4135` changed no behaviour: the gate stayed byte-identical). Bevy's `AssetIndex` is the same pair (`bevy_asset/src/assets.rs:23`, recycled with the generation bumped at `:73-77`, read at `main` `0f38358f`).
  - `DrawItem`, `MeshInstance`, `GltfMeshBinding`, a baked animation's frames, the core's screen mesh and the presets' screen materials carry them. `PickHit` names nodes and did not change.
  - A stale id is a named error at every entry point that takes one: `HandleError.StaleMesh`, `StaleMaterial` (retain, release, pin); `StreamError.StaleMesh`, which replaces `MeshOutOfRange`; `SceneError.StaleMesh`, `StaleMaterial` (`addMeshNode`, `setMeshOf`); `AnimationError.BadMesh` (`forMeshes`), `StaleMesh` and `NotPinned`; `GltfSceneError.BadMeshBinding`; `RendererError.StaleMesh`, `StaleMaterial` from `beginFrame` and `drawScreen`, before anything is written, which `PixelArtError` and `ForwardError` pass on. A preset refuses its own screen material or mesh gone the same way.
  - The tables themselves are still written by index (a preset's textures, the example's rebuild), and such a write does not check the generation.
  - `drawItem` treats a stale id as a broken invariant (`unreachable`). `beginFrame` refused every stale item, and the presets and `drawScreen` their own ids, so only a release in the middle of a frame reaches it.
- **Each slot counts its holders, as Heaps' `Primitive.refCount`** (`Primitive.hx:23`, `incref` and `decref` at `:59-72`; pin `2b84cc23`). **NEW MECHANISM**, approved before the row.
  - Whoever adds a mesh or material holds it once. `retainMesh` and `retainMaterial` add a holder; `releaseMesh` and `releaseMaterial` let one go and answer how many still hold it.
  - **A pin is a hold that only its holder lets go.** A mesh node pins its mesh and its material from `addMeshNode` until `remove`, as `h3d.scene.Mesh` increfs its primitive in `onAdd` and decrefs it in `onRemove` (`Mesh.hx:127-137`). A baked animation pins every frame it steps through, the ones off screen too, from `forMeshes` until `releaseMeshFrames`. A caller release that would take a pin is `HandleError.OnlyPinned`, so a caller who releases once too often is refused where it happens instead of freeing a mesh under a node or an animation.
  - `setMeshOf` pins the new mesh before it unpins the one shown, so swapping a mesh for itself keeps it. Heaps' `set_primitive` decrefs first and skips a swap to the same primitive (`Mesh.hx:139-145`); the outcome is the same.
  - The scene calls that pin or unpin therefore take the context: `addMeshNode`, `remove`, `removeChildren` (Heaps' `Object.removeChildren`), `setMeshOf`, `syncMeshFrame`, `addGltfNodes`. `remove` gathers the subtree and counts the pins it will let go of before it changes anything, in one pass over a count per slot (`tallyMeshPin`), so unloading a level is linear in its nodes. A live mesh or material short of pins is `SceneError.NotPinned`, and nothing changes; `releaseMeshFrames` counts the same way and goes all or none (`AnimationError.NotPinned`). A freed id holds no pin: a node or frame whose mesh or material was freed under it lets go of nothing, so it can be removed once both are freed; while another holder keeps one of them live without the pin, it is `NotPinned`.
  - **Where this departs from Heaps.** Heaps counts no materials: `onAdd` increfs only the primitive. The node's hold on its material is Bevy's: an entity holds a strong handle to its material in `MeshMaterial3d` (`bevy_pbr/src/mesh_material.rs:41`) beside the one to its mesh in `Mesh3d` (`bevy_mesh/src/components.rs:103`). And Heaps' zero is not final: `decref` to zero disposes the GPU buffers, and the primitive allocates them again on its next render (`Primitive.hx:114`, `MeshPrimitive.hx:64`), so an over-release there costs an upload, not a mesh. Here zero is final: the CPU data goes and the id goes stale, which is Bevy's semantics under Heaps' name. That is why an over-release is refused here.
  - **This is one of Bevy's two layers.** Bevy's strong `Handle` is an `Arc` whose last drop frees the asset (`handle.rs:89-95`, `assets.rs:570-586`), and its draw path carries the plain `AssetId` (`bevy_pbr/src/render/mesh.rs:1019`, `mesh_asset_id`). Here the count lives in the context's table, not in an object per handle, so an id stays a value that copies for free.
  - **What value copies cost.** A holder that is not a node or an animation (a loader, an effect) releases by hand; `defer` makes that the loader's last line (`lifetimeCheck.ms`, "a loader that lets go of its own with defer"). A `Scene` or a `MeshFrameAnimation` is a value too, and a copy of one is a second holder that nothing counted. Its second release is refused when a live mesh has no pin left for it; when another node or animation still pins the same mesh, the copy takes that pin, and nothing can tell. The robbed holder's mesh may then be freed under it: its next frame is refused as `StaleMesh`, and removing it, which lets go of nothing, is how a game recovers. When another holder keeps the robbed mesh or material live, the robbed node stays `NotPinned` until that holder lets go. An id also carries no context: `{ index: 0, generation: 1 }` exists in every `DrawContext`, so a scene removed through another context unpins whatever that context holds there, or is refused.
- **What goes at zero, and when.** The id goes stale and the slot goes on the free list a generation later. A mesh's CPU data goes. Its buffers are doomed, not destroyed: `beginFrame` destroys a doomed buffer of the current GPU context and drops one of an older context, whose handle may name an object of the new one (M3's rule). That keeps destroy-or-drop in one place, decided by the context generation of the frame that buries them. Bevy likewise drops a freed asset's GPU copy in the next `prepare_assets` (`bevy_render/src/render_asset.rs:331-338`, `:443-444`). Destroying at release would be as safe for the frame in flight, because a stale item is refused before any draw; the deferral is the human's decision and is kept for the one place.
  - Whose buffers they are is the mesh's generation, as since M5: `EXTERNAL_GENERATION` (`fullscreen`, `billboards`) keeps them the caller's, never rebuilt and never destroyed here; any other generation makes them the context's. `addMesh` takes only a mesh that is the caller's or a stream, and no mesh that names buffers made in no context (generation 0); any other carries no CPU data or buffers nothing would destroy, and is refused (`MeshUploadError.Unrebuildable`) instead of drawing nothing, or leaking, without a word.
  - An upload (`ec145b9`) and a stream's remake doom what they replace; `upload-mesh-leaks-on-replace` is deleted from PENDING3D. No path uploads a live mesh or remakes a live stream today.
  - A material's uniform range returns to the pool: the range it was added with, which the context keeps apart from the material's public `uniforms` field (`materialBlocks`).
- **The uniform pool takes a range back** (`uniformPool.ms`). A released range goes to the next reserve of the same length, a generation later. The pool never compacts, because a material and a renderer hold their block's offset. `UniformBlock` carries the range's generation, so a released block is refused where it is written (`UniformError.Released`).
  - A range has at most one owner (`ownRange`, a flag per range, O(1)). A material owns the range it is added with: `addMaterial` refuses a released range (`MaterialError.ReleasedUniforms`) and an owned one (`SharedUniforms`). The core owns its camera and light blocks. `releaseUniforms` refuses an owned range (`UniformError.Owned`).
  - A material whose `uniforms` field no longer names the range it was added with is refused by `beginFrame` (`RendererError.UniformsReplaced`), before the block's slot and length are checked; the pixel-art preset's ramp check skips it so that the core names it.
  - The renderers check the pool with `fits`, which counts released ranges of each length before fresh floats. A renderer has no release, though, so a second renderer reuses only material ranges of its blocks' lengths; the first one's blocks and screen mesh stay held (below).
- **A refused add frees its slot.** `addMeshData` and `addStreamMesh` give the caller no id when the driver refuses, so the slot is freed at once. M5 kept a refused mesh's CPU data for the next rebuild; that retry only ran after a context loss, and it cost an entry nobody could release. `addBakedFrames` releases the frames it added when one is refused, and answers the frames' ids rather than the first index, since frames from a free list are not adjacent.
- **A stream takes one write per sokol frame.** sokol allows one `sg_update_buffer` per buffer per frame and panics on a second in a debug build (`VALIDATE_UPDATEBUF_ONCE`, `sokol_gfx.h:25468`). `writeStream` records sokol's own frame index (`gpu3dFrameIndex`: `sg_query_stats().prev_frame.frame_index + 1`, because `sg_commit` files the frame it ends and then counts on) and refuses a second write in that frame as `StreamError.WrittenThisFrame`. sokol's counter stays right when void2d commits the frame. The read copies a 1 344-byte struct, a few times a frame.
- **The churn stage** (`churnScene.ms`, gate stage `churn`). Every frame loads a box mesh, a stream, a lit material with a block of its own and a particle material under one group, writes the stream twice, draws the frame through the forward preset and removes the group; the loader lets go of its holds once the nodes pin them. The control never releases. The gate requires every growth row, flat in the releasing run and growing in the control except the two only a release moves (doomed buffers, free ranges).
- **The allocation stage** now also checks the functions M17 put on the frame, render and pick paths: `pinMesh`, `unpinMesh`, `letGoOfMesh`, `meshPinned`, `hasMesh`, `hasMaterial`, `keepsItsUniforms`, `buryDoomed`, `isCurrent`, `frameIndex`, the pool's `holds` and `writeRange`, and `nodeIdAt`. Only a release allocates: `doom`'s push and `freeMesh`'s empty `MeshData`.

**Acceptance.** msc `35601908`, D3D11. The device stage was skipped: the emulator had been shut down for memory.
- **Pixels.** The 15 configurations, 60 frames, are byte-identical to their 48 hashes: M17 changes no draw.
- **Churn.** 310 frames (10 of warm-up). Mesh and material slots, live meshes and materials, the pool's reserved floats and free ranges, doomed buffers, the scene's live nodes and its table, and sokol's live buffers end where they stood after the warm-up. That is 4 sokol buffers: the screen triangle and the three the last level doomed. All 310 second writes were refused. The control stops after 42 frames with `MeshRefused`, at sokol's pool limit: 127 live, `BUFFER_POOL_EXHAUSTED` in its log.
- **Tests.** **995**, 34 more than M16's 961 on the same msc: slots (5), the uniform pool (7), lifetime (18), the renderers' refusals (4). The drop branch of `buryDoomed` runs in a test; its destroy branch runs only in the churn stage. The scene, pick, animation, glTF, program map and renderer tests make their ids through a context (`drawHelpers.ms`).
- **Oracle.** 75 agree, 11 diverge as declared; `ray3d.cases` builds its pick scene through a context.
- **Bench.** `meshes=40 pipelines=5`, no frame-state growth. `growth.uniforms` had read the pool's capacity, which never moves; it reads the reserved floats now (`campfireStats`).
- **Size.** arm64 `libVoidAndroid.so` is 3 294 232 bytes, +128 800 on M16's 3 165 432 on the same msc: the slot table +8 800, the pool +21 112, ids and holders +63 136, the upload and stream fixes +2 688, the defect pass +16 400, the design pass +14 424, its re-reviews +2 240. Not attributed further.
- **PENDING3D** has 23 rows.

**Still missing after M17.**
- **Copies and contexts.** A copied `Scene` or animation is an uncounted holder, and an id names no context (above). A counted handle over the ids (Bevy's strong `Handle`) or a context stamp in the id would close them, at an object per handle or a wider id.
- **The tables are written by index.** A preset's textures and the example's rebuild write `context.materials[id.index]` and `context.meshes[id.index]` with no generation check; a checked setter would refuse a stale id there too.
- **Textures, images, samplers and views have no lifetime.** A material names views a caller made, and nothing lets them go with it. Next to textured meshes.
- **A renderer has no release.** Its blocks, screen mesh, screen materials, targets and pipelines live as long as the context, and a second renderer takes fresh ones.
- **The pool reuses a range only at its exact length** and never compacts; a game whose materials take many lengths fragments it.
- **Bevy's `MeshAllocator`** (`bevy_render/src/mesh/allocator.rs`) packs meshes into shared slab buffers, so sokol's pool of 128 bounds nothing there; here each mesh takes one to three.
- **No device run.** The destroy branch of `buryDoomed` has run on D3D11 only, and its drop branch across a real context loss nowhere.
- The rest of M16's list stands.

### M18 as built

- **Two halves, one owner.** Each preset exports `prepareFrame` and `drawToScreen` (`forwardRenderer.ms`, `pixelArtRenderer.ms`).
  - `prepareFrame` takes what `renderFrame` took and refuses what it refused. It runs every pass that is not the screen: the forward scene into its own targets, or the pixel-art Scene and Post stages. It leaves no pass open.
  - `drawToScreen` draws the last stage (`Copy`, or the pixel-art `Blit`) into the screen pass the caller has open.
  - The caller owns that pass and the commit, which is where Heaps puts them. `Engine.render` clears at `begin` and presents at `end`, and `hxd.App.render` only draws `s3d`, then `s2d` (`h3d/Engine.hx:424-427`, `hxd/App.hx:127-130`).
  - The split falls where Heaps' base renderer ends a frame: `process` up to `resetTarget`, then `copy(from, null)` into the current target (`h3d/scene/Renderer.hx:141-143`, `:203-217`). `fwd.Renderer` draws straight into the current target, and the copy is `pbr.Renderer`'s shape (`pbr/Renderer.hx:857`). The forward preset has had targets of its own since M14.
  - `renderFrame` is the one-layer shorthand: prepare, a cleared screen pass, the screen half, `endPass`, `commit`. Every capture configuration still goes through it and stays byte-identical, so the shorthand draws what the single call drew.
- **The core holds the halves to one frame** (`renderer/prepared.ms` `openPrepare`, `closePrepare`, `openScreen`; `endFrame` is gone). Each preset calls them, so a third preset gets the same rules.
  - A second `prepareFrame` before the screen draw stops, and so does a screen draw with no prepared frame, or one in a later sokol frame than its prepare (by `frameIndex`, the counter sokol's update-once rule uses). Each stop prints a message that names the call. That is how a view frame reports misuse (`views.c`, `docs/EMBED.md`), and how void2d does.
  - A refused prepare marks nothing, so there is nothing to draw and nothing to stop on.
  - The changed flag is cleared when the prepare succeeds, since that is when the frame's inputs are taken. A caller's code runs between the halves (a HUD's `begin2d` through `flushTargets`), so a `markChanged`, `setLook`, `setSettings` or `setPalette` made there survives into the next `needsFrame`. Clearing it in the screen half, as the first build did, erased it silently.
  - A screen material or mesh released between the halves stops with a message that names it.
- **The order a composing caller uses.** The HUD entry and `mixedFrame.ms` prepare the 3D frame before void2d's `begin2d`. void2d's `flushTargets` must run with no pass open, and it comes before the screen pass. sokol would take the two prepares in either order, since neither leaves a pass open. A layer that refuses its frame skips only its screen half: the HUD entry still opens the screen pass, draws void2d and commits, which an embedded view needs, since a closure that returns without `commit()` aborts.
- **The campfire exposes its halves.** `prepareCampfire` answers a `Result` with `CampfireError`, and `drawCampfireToScreen` draws the screen half. `frameCampfire` still calls `renderFrame`. The example does not import void2d, so the arm64 `.so` does not link it. The HUD lives in the gate's generated entry, as the pick entry does. The `.so` is 3 312 448 bytes, 18 216 more than at M17, most of it the refusal messages.
- **Acceptance.** Measured by the gate on the code of `e2c1184` (header diff hash `d57d28799fb2`, that commit plus the status line above; msc `35601908`, D3D11). Every number below is D3D11 only.
  - The fifteen existing capture configurations are all byte-identical, and the tests are unchanged at 995.
  - The allocation stage reads both halves of both presets and the core's three guards: no array copy.
  - `tests/integration/mixedFrame.ms`, in void2d's gate as before and in this one as the `compose` stage:
    - It draws a lit box through `ForwardRenderer` (where it drew the spike cube) and a half-transparent void2d quad over it, in one screen pass and one commit.
    - The quad sits off centre, so a flipped layer moves it.
    - It checks the frame with the quad against the frame without it. Outside the quad all 69 600 pixels are identical. Inside, all 7 200 are the quad's premultiplied colour over the pixel the 3D pass left, within 1 per channel. void2d's draw count is 1, 1 and 0 across the three frames.
    - Every frame marks the renderer changed between the halves and requires `needsFrame` after the commit. With the flag cleared in the screen half again, the run fails on it (checked by hand once, not a stage).
    - Controls, each a stage line: `VOID_MIXED_3D_OVER_2D=1` draws the screen half after `end2d`, and all 7 200 quad pixels fail. `VOID_MIXED_PREPARE_TWICE=1` stops on the second prepare. `VOID_MIXED_SCREEN_NEXT_FRAME=1` prepares, commits, and draws the screen half in the next frame, which stops.
  - The `hud` stage draws the palette-off campfire with an opaque bar and a half-black panel over it:
    - Outside the two rectangles it is byte-identical to `campfireCapture` in all four frames.
    - The bar is its exact colour.
    - The panel is half of the campfire under it within 1 per channel (0 on D3D11).
    - The control entry draws the campfire's screen half after void2d's. It fails the bar check in all four frames: all 10 240 bar pixels are wrong.
    - The stage has no hash of its own. What the frame must be follows from the campfire's baseline, so a change of void2d's pixels fails void2d's gate and not this manifest.
  - `tests/aborts3d/`, run by the `aborts` stage with void2d's `// expect:` protocol: for both presets, headless, a screen draw with no prepared frame stops, and so does a second prepare.
- **Not done here.** The first two are rows of `tests/PENDING3D.md` (`screen-pass-unchecked`, `screen-output-swapchain-only`). `screen-output-swapchain-only` closed with the M44 gaps lane: `endPrepared` ends a frame whose `colorTarget` the caller composites, and the card table sample draws its overlay preset that way. A third row, `copy-opaque` (the pixel-art `Blit` covered the layer under it), closed when the pixel-art preset gained `drawOverScreen`, blending from the scene's own opaque coverage; `tests/integration/screenOver.ms` checks both presets.
  - **Which pass is open is not checked.** A `drawToScreen` into an offscreen pass, or a `prepareFrame` inside the screen pass, is caught only by sokol's debug validation; a release build draws the wrong image. Tracking the open pass needs every pass to open in one place, which is M20's door; void2d opens its target passes itself today.
  - **`drawToScreen` is the full swapchain only.** Heaps can render a scene into any target (`Scene.setOutputTarget`, picture-in-picture, `h3d/scene/Scene.hx:586`); a 3D view as a panel of a UI waits for M20's shared targets.
  - void2d's `Scene` has no halves of its own. `present()` still opens its pass and commits, so today a composing caller uses the immediate face (`begin2d` … `end2d`). A `Scene` over 3D waits for void2d's arc (P5, the host contract).
  - The embed entries draw one layer and keep `renderFrame`. A refused `renderFrame` returns without committing, and in an embedded view that aborts as "returned without commit()", which names the wrong cause. That was so before M18.
  - The screen pass still opens through the bridge's `voidBeginPass`, which always clears. M20's door owns it.

### M19 as built

- **The names void2d also exports take the suffix.** `Scene` → `Scene3D`, `NodeId` → `NodeId3D`, `Bounds` → `Bounds3D`, `NO_NODE` → `NO_NODE_3D`. The sampler filter `Filter` → `FilterMode`, which is Bevy's and wgpu's word; void2d's `Filter` is a node filter, a different thing. `AtlasError` → `AtlasTileError`, beside `AtlasTile`. The as-built sections above keep the names they were written with.
  - The rename is mechanical, and every capture is byte-identical across it.
  - Heaps' names in comments and in the oracles' `haxe>` lines are untouched. `Stage.Scene`, the pixel-art stage, is not the type and keeps its name.
  - `BlendMode` is not renamed: it becomes the one type both layers share, in M20's door.
- **Identity values are statics** (CODE-STYLE §5): `Transform3D.identity()` and `Transform3D.fromTranslation(position)`, Bevy's `Transform::IDENTITY` and `Transform::from_translation`, in place of `identityTransform()` and `transformAt()`. A static named `identity` on `Transform3D` lives beside math3d's free `identity()` for `Mat4`. That was measured on C (`out/tmp/staticProbe`) before it was relied on, since CODE-STYLE warns of same-named statics in one module.
- **A call on a node handle that cannot be right stops.** It stops with a message naming the call and the node, in void2d's format. `scene/state.ms` `liveRow` (exported, as void2d's is) and `kindRow` check; the messages are built in `stopOnDeadId` and `stopOnWrongKind`, which only the stopping path calls. An id that names no row at all (`NO_NODE_3D`, an index past the table) says so rather than calling itself stale. Heaps' own precedent for the kind check is `h3d.scene.Object.toMesh`, which throws on a node that is not a mesh (`h3d/scene/Object.hx:668-673`). The cases:
  - a stale node given to a setter, to `remove` or `removeChildren`, or as the parent of `addGroup`, `addMeshNode`, `addLightNode` or `addGltfNodes`;
  - `remove` of the root;
  - `setMeshOf` on a node that is not a mesh, and `setLightPower` on one that is not a light.

  So `addGroup` and `addLightNode` answer the id, and `setLocal`, `setVisible`, `setPickable`, `setLightPower` and `setName` answer nothing. `SceneError` loses `RootCannotBeRemoved`, `NotAMeshNode` and `NotALightNode`.
- **What keeps `Result`, and why.**
  - The questions (`nameOf`, `findByName`, `worldOf`): Bevy's `World::get_entity` answers a `Result`.
  - The context's ids (`StaleMesh`, `StaleMaterial` from `addMeshNode` and `setMeshOf`): Bevy's `Assets::get` answers an `Option`, and an asset may go while a scene still names it.
  - `NotPinned`: a pin taken through a copy of a scene is state the caller could not have seen.
- **Code that keeps ids across removals asks first.** `syncPose` and `syncMeshFrame` check their targets with `isLive` before anything moves, as they did before M19, and still answer `AnimationError.StaleTarget`, since an animation outlives the nodes it drives; `syncMeshFrame` now names a pin taken through a copy `NotPinned`, where it answered `StaleTarget`. The test loader `loadRocks` asks `isLive(under)` before it attaches, and its `defer`s still hand back what it made. The campfire runs no frame after a refused setup (`setupDraws` answers `CampfireError.SetupRefused`), so its flicker never drives an id that was never set; that is read from the code, since no gate run makes the setup fail. `campfirePixelOf` answers its own `PixelOfError`.
- **Acceptance.** Measured by the gate on tree `5238df235a32` (commit `1a4dbc0`, msc `35601908`, D3D11). Every number below is D3D11 only.
  - The fifteen capture configurations are byte-identical, and so are the HUD and compose checks.
  - The oracles: 75 cases agree with Heaps and 11 diverge as declared, their MetaScript preludes on the new names.
  - Tests: 993. Three that asserted refused misuse became abort programs, and one was added: a frame swap on a node whose pin a copy of the scene took answers `NotPinned`. `tests/aborts3d` holds twenty, one per entry that stops: every setter and structure call on a stale node (`setLocal`, `setVisible`, `setPickable`, `setName`, `setLightPower`, `setMeshOf`, `remove`, `removeChildren`), a stale parent for `addGroup`, `addMeshNode`, `addLightNode` and `addGltfNodes`, an id that names no row, the root removed, a mesh call and a light call on a group, and M18's four.
  - The allocation stage now also fails a frame- or render-path function that builds a string (`msStringConcat`, `msNumberToString`, an enum's `toString`), and reads `liveRow` and `kindRow`, which `setLocal` and `setMeshOf` call every frame.
  - `tests/integration/bothLayers.ms`, the `both layers` stage: a file that imports void2d's node, render, types, display list and glyph atlas beside void3d's scene, animation, bounds, mesh data, renderer and target, and calls every function name the two layers both export (`removeChildren`, `update`, `center`, `vertexCount`; `draw`, `beginFrame` and `release` compiled only, since they need a GPU). Each resolves to its own layer. That is void2d as it is on `main`; its P5 names (`setVisible`, `remove`, `setName`, …) join the test when its arc rebases.
- **Found on the way:** `try … catch` on a call that no longer answers a `Result` kept type-checking. C then failed in clang, and JS took the fallback silently. Card `2026-09-29-try-on-a-non-result-passes-the-checker.md`, fixed in msc c85d84fb8: it is a checker error now. The callers drop the `try`.
- **Not done here.** void2d's side of the names (`Scene2D` and the rest, `scene()` → `Scene2D.create`) is void2d's arc. The context's ids keep their M17 contract.

### M20 as built

- **The door is layer-neutral; void3d is its first migrated layer.** Current owners are
  `src/gpu/door.{c,h,ms}`, `state.ms`, `target.ms` and `pipeline.ms`.
  The old void3d `pass.ms`, `target.ms` and `pipelineCache.ms` imports are gone.
  `src/void3d/gpu3d.c` remains the layer's registration/upload/draw unit; platform
  device, swapchain, host views and commit remain under `src/host`.
  This is Heaps' shared engine/texture/pass boundary: `h2d.RenderContext` inherits
  h3d's context and uses its `pass` and `engine.pushTarget` (`h2d/RenderContext.hx`).
  Bevy's [RenderDevice](https://github.com/bevyengine/bevy/blob/0f38358f/crates/bevy_render/src/renderer/render_device.rs)
  and [shader-handle descriptors](https://github.com/bevyengine/bevy/blob/0f38358f/crates/bevy_material/src/descriptor.rs)
  supply the open registration precedent, not the literal implementation.
- **NEW MECHANISM: registration.** See `door.h` `doorRegisterLayouts` /
  `doorRegisterPrograms` and `gpu3d.c` `registerOnce`. Register once per layer on the
  renderer thread. Returned ids live for the process and depend on import order;
  they are not serialized asset ids. CPU registrations survive GPU context loss;
  `pipeline.ms` `forgetPipelines` and `target.ms` `resize` retain the rebuild convention,
  with stale target epoch adoption inside the owner.
  The door is open to other C units; void3d's `Material` / `ProgramMap` still name
  its local `Program` enum. No arbitrary external-program support is claimed for
  those two types.
- **A deliberately bounded key.** `gpu/pipeline.ms` `PipelineKey` keeps the full
  64-bit signature: sixteen programs, eight layouts, the existing state/target
  domain. Void3d occupies nine programs/four layouts, leaving seven/four.
  A seventeenth program or ninth layout requires an identity/storage cutover, not truncation;
  its later agreed direction is VOID2D.md "D1 direction agreed for the fresh session". D1 replaced this bound on 2026-09-30 (VOID2D.md "D1 as built").
  Negative/overflowing counts and unregistered ids stop by name. Reflection still
  reads D3D11 metadata without a GPU, so a registered sokol-shdc table must include
  `hlsl5` as well as every backend the consumer targets; `scripts/regen-shaders.sh`
  supplies that set.
- **Pass ownership is checked at the door boundary.** Preset calls are held by
  `renderer/prepared.ms` `openPrepare` / `openScreen`; the pass methods are in `gpu/door.ms`,
  with the typed attachment scratch in `gpu/target.ms`. A prepare with any pass
  open, a screen draw outside a screen pass, a nested pass and an unmatched end
  stop before the offending sokol call. The screen-pass check precedes the frame
  counter read: a headless misuse stops by name rather than asserting inside
  `sg_query_stats`.
- **Registration order was a real defect, not a theoretical edge.** The first
  reviews returned SEND BACK: program layouts and cached uniform-mask queries
  mixed local ordinals with global ids. `VOID_GPU_REGISTRATION=2` stopped the
  actual lit draw with `VALIDATE_DRAW_REQUIRED_BINDINGS_OR_UNIFORMS_MISSING`.
  The repairs are in `gpu3d.c` `registerOnce`, `gpu3d.ms` `vertexLayoutOf` and
  `draw/drawItem.ms` `drawItem`; the duplicate layout map is gone.
  `tests/integration/gpuRegistrationFixture.c` now registers its own generated
  `gpuCopy` shader outside void3d. `mixedFrame.ms` replaces the preset's copy
  with it in one frame and compares the complete readbacks, independently
  requiring a visible lit box and correct quad blending.
- **Acceptance, 2026-09-30, D3D11 only.** `sh scripts/gate3d.sh`, code tree
  `2d357a5ffe7de6c3eea20f4759427b213f41e7c9` (`3388622`, msc `35601908`):
  **GATE GREEN with 1 skipped stage**. 990 tests (three incidental text/table tests
  removed), 34 abort programs, 25 PENDING3D rows; 15 capture configurations /
  60 frames byte-identical against 48 hashes, with HUD/compose/both-layers/picking
  checks passing. Both fresh-process registration orders pass at sixteen
  programs/eight layouts and reuse the foreign pipeline.
  Listed frame/render/pick functions have no array copy or built string;
  310 churn frames keep tables, uniform pool and four live buffers flat.
  The oracle remains 75 agreeing / 11 declared divergences.
  Android arm64 builds at **3,324,648 bytes**, +22,976 on M19 with the same compiler.
  `docs/REVIEWS-3D.md` records the two initial SEND BACKs and repaired verdicts.
- **Boundary still open.** void2d's `batcher.c` pipelines/targets and its
  independently ordered five-member `BlendMode` have not migrated; the shared
  twelve-member enum is ready in `gpu/state.ms`. Raw bridge/void2d passes are
  invisible to door state until that arc's cutover, so the closed
  `screen-pass-unchecked` row means door-mediated calls, not every raw sokol call.
  Swapchain-only full-screen output, opaque copy, scene halves in void2d and
  M17's lifetime follow-ups remain. The spike is untouched. No GLES3/device
  or real context-loss run was added; the camera follows M20.

### M21 as built

- **One request, one resolved view.** `camera.ms` `Camera3D` replaces the orthographic-only
  request; the project callers migrate without an alias. A tagged projection follows Bevy's
  [Projection](https://github.com/bevyengine/bevy/blob/157e1ce6bc66fadca9f57260c18a16d743c11ed5/crates/bevy_camera/src/projection.rs),
  while the finite, non-reversed `[0,1]` depth matrix follows Heaps'
  `Camera.makeFrustumMatrix` at `b9aa6dcbb2307b03c1f435e87bdb036060100984`.
  FOV is vertical radians instead of Heaps' degrees; aspect comes from the resolved target.
  `position` names the eye before snapping, replacing M4's orthographic `target`.
  Snap and texel scale belong only to the orthographic branch: perspective has no uniform
  world-space texel size. Both projections reuse the basis, camera block and blit-based
  project/unproject path. `CameraView`'s unread texel-scale field is removed.
- **Culling is per view, not retained scene state.** `renderer/frame.ms` `beginFrame` and
  `passList/collect.ms` `filterFrustum` filter each pass after validating the complete input.
  This is Bevy's
  [check_visibility_cpu_culling](https://github.com/bevyengine/bevy/blob/157e1ce6bc66fadca9f57260c18a16d743c11ed5/crates/bevy_camera/src/visibility/mod.rs),
  placed at this renderer's draw-list boundary rather than Heaps' tree walk.
  A camera or node can move back into view without rebuilding the structural list, and
  one view does not write another's visibility. Each preset reports the filtered count.
  The test is the current CPU mesh bounds transformed by the item's world matrix, not
  an origin test or an expanded world AABB.
- **Planes and bounds.** `frustum.ms` `Frustum3D.fromMatrix` takes Heaps'
  `col/Plane.hx` `frustumLeft` through `frustumFar`; `intersectsBounds` takes the support
  radius from Bevy's
  [Aabb.relative_radius / Frustum.intersects_obb](https://github.com/bevyengine/bevy/blob/157e1ce6bc66fadca9f57260c18a16d743c11ed5/crates/bevy_camera/src/primitives.rs).
  Normalizing is unnecessary for a sign test: signed value and support radius scale
  together. Touching remains visible, Heaps' strict-negative rejection instead of
  Bevy's non-positive rejection. Reflection, nonuniform scale, rotation and shear use
  the transformed local axes; no inverse, eight-corner expansion or new frame scratch.
  The sphere pre-test before the box (Bevy `check_visibility`, unit planes, a corner radius
  that holds under shear) was measured and dropped on 2026-11-01: flowCubes at 1.6M items,
  all in view, collectVisible 11.0/12.0 ms without it and 23.1/23.2 ms with it, because a
  visible item pays both tests.
  Alpha sorting now uses Heaps' `scene/Renderer.hx` `depthSort` (`z / abs(w)`), not the
  orthographic-only clip z.
- **D3D11 consumer measured before the full gate.**
  `msc build out/tmp/capture/perspectiveCapture.ms` followed by
  `CAPTURE_PREFIX=out/tmp/capture/perspectiveSmoke ./out/debug/perspectiveCapture.exe`
  on msc `35601908`, 2026-09-30: eight retained boxes; visible/culled counts
  **4/4, 4/4, 5/3, 4/4** at frames 1/6/11/16. The camera shifts from x=0 to x=20,
  a previously excluded node moves into view without a structural change, then both
  return. Center rays aimed at the far box pick the nearer box (nodes 2, then 6);
  off-center rays pick nodes 3, then 7. Readbacks independently check lit front-face RGB
  and background, so a blank new baseline fails. Frame 11 was visually inspected.
  With `filterFrustum` temporarily bypassed, the real consumer exits 1 at frame 0:
  `opaque=8 culled=0, expected opaque=4 culled=4`. The bypass is removed.
  The distant-camera control also exits 1 at its intended count proof.
- **Refuse unsupported finite views at resolution, not during a tap.** The design review
  found near/far `1/100000000` and `0.1/10000000` rounding the float32 depth coefficient
  to one: the far plane disappears, an object beyond far remains visible, and the far
  endpoint unprojects to infinity. `resolve` refuses this as `UnrepresentableDepthRange`;
  the two-variant regression was red before the guard and green after.
  The owning defect pass also measured a zero inverse at near/far `1e-12/1e-10`, from
  the existing `Mat4.inverse` precision threshold. The `1e-12` and `2e-12` scale variants
  were red before `UnprojectableView`. The center and four corner screen rays must be
  finite and nonzero before a perspective view is accepted. A separate test refuses
  overflowing corner rays at FOV `3.1415925`, near/far `1e9/1e15`, while the same range at
  FOV `1.0` retains a unit corner ray.
  The resolved view retains the inverse used for this check and reuses it for picking:
  Heaps' `Camera.getInverseViewProj` cache, eagerly filled here because acceptance needs
  it, instead of recomputing the inverse at every tap. No matrix threshold is loosened,
  no zero inverse is repaired, and the orthographic snap/projection arithmetic is unchanged.
  A resolved `CameraView` is a snapshot: change the request and resolve again rather than
  editing one of its derived matrices independently.
- **Final gate, 2026-09-30.** `sh scripts/gate3d.sh`, installed msc `35601908`, D3D11
  on the shared Windows workstation: **GATE GREEN with 1 skipped stage** (`device`).
  The tested source and baseline snapshot is committed as `44f2f3c`, tree
  `95d9475bfaf2a2d248287ec80f934452b57d0bb6`; the run preceded those commits and its
  header records `d688548` plus tracked diff `da63d5f8ed3a`.
  **1004/1004 tests**, +14 net on M20 (eight camera cases and seven frustum cases added,
  one forwarding-only camera case removed); **35 abort programs**, +1.
  **16 configurations / 64 frames match 52 hashes**: every original ortho frame is
  byte-identical, and only the four `m21perspective` hashes were added in their own commit.
  HUD/compose/both-layer/registration-order checks and three campfire picking probes pass.
  The perspective consumer reports **4/4, 4/4, 5/3, 4/4** visible/culled, with nearest
  and off-center picks, lit RGB and the distant-camera control passing.
  Listed frame/render/pick/perspective paths contain no array copy or built string;
  steady frame state stays flat over 300 frames, and 310 churn frames retain four live
  buffers and flat tables/pool. The oracle remains **75 agree / 11 declared divergences**;
  PENDING3D stays at 25 rows. Android arm64 builds at **3,372,240 bytes**, +47,592 on M20
  with the same compiler. Timing is report-only, not a controlled performance lane.
  The fresh design re-review is **SHIP** after the numeric repairs; landing is not implied.
- **Deliberately not included.** Automatic mesh-bounds culling is Bevy's shape; Heaps'
  optional collider and inherited group-collider interfaces were not ported at M21. They are
  now (2026-11-30, `setCullingCollider` in `src/void3d/scene/visibility.ms`, `CullingCollider` in
  `frustum.ms`): a node's world-space Sphere, Box or OrientedBox decides its items'
  visibility alone, `!lodCulled && collider.inFrustum(frustum)`, the mesh bounds unread,
  because Heaps culls by the collider and by nothing automatic (`h3d/scene/Object.hx:165-175`,
  `h3d/scene/pbr/Renderer.hx:211-221` at 25f9a88f; its `Mesh.hx` has no cull of its own) and
  Bevy's author-set `Aabb` likewise replaces the computed one. A descendant takes the nearest
  ancestor's collider when that ancestor has `inheritCulled`, its own collider winning
  (`Object.hx:802-811`); nothing is copied down, so clearing needs no un-inheriting. Shadow
  casters are culled by the same collider against each light frustum through
  `filterFrustumInto` (`h3d/pass/Shadows.hx:156-165`, `CascadeShadowMap.hx:259-266`). A row
  with a collider takes no cull sphere and is culled item by item in the batched walk. The
  author keeps the collider in step with the node's motion, as in Heaps. Occlusion culling
  (`setOcclusionCulling`) tests the mesh bounds, collider or not. Pinned by
  `src/test/cullingColliderCheck.ms`: 7 of its 8 cases red with the collider line removed
  from `visibleIn`; the eighth pins that clearing restores bounds culling.
  Empty CPU bounds mean unavailable, so external GPU-only meshes, particle and billboard
  streams remain drawn, as Bevy's no-Aabb branch does. Their shader still clips geometry.
  No hierarchical/group culling, dynamic stream bounds, textured meshes, shader changes
  or new GPU resources. The constant billboard normal remains a declared divergence in
  PENDING3D with perspective too. No GLES3 or real context-loss claim is added.

### M22 as built

- **A mesh with uvs is its own vertex layout.** `meshData.ms` `MeshData.hasUvs` (set by
  `MeshData.withUvs()`) picks the stride, 10 or 12 floats, and `draw/gpuMesh.ms` `meshFor` the layout,
  `Lit` or `LitTextured`. The textured layout is position, normal, uv, rgba: the order Heaps'
  `Polygon.getBufferFormat` appends them in, colour last. Heaps' format is per primitive and the
  shader asks for its inputs by name; here the two formats are the two layouts the fixed programs
  read, and M15's `RendererError.VertexLayout` already refuses a textured material on a mesh
  without uvs, where Heaps throws "Missing buffer input 'uv'" (`hxd/BufferFormat.hx:302`).
  - `addTexturedVertex` takes a `Uv` (Heaps' `h3d.prim.UV`); `addVertex` on a mesh with uvs and
    `addTexturedVertex` on one without are `MeshError.UvMismatch`, before anything is written.
  - `addTexturedQuad` maps the whole texture onto `a b c d`, counter-clockwise from the bottom
    left, face on: the texture's first row runs along `d c`. `addTexturedCube` is Heaps' `Cube`
    with `addUVs` (`h3d/prim/Cube.hx`): every face the whole texture, from the origin to `size`
    or centred, 24 vertices and 36 indices. The orientation per face is this port's: every face
    reads upright and unmirrored face on, the top with its first row at the back, the bottom with
    it at the front. Heaps' table is laid out for its own frame, Z up and left-handed by default
    (`h3d/Camera.hx:69`, `rightHanded = false`), and its top and bottom both put the first row
    toward its +y.
  - Bounds and picking read the mesh's own stride. glTF still produces `Lit` meshes.
- **Two programs, each preset's.** `shader3d.glsl` `litTextured` and `pixelArt3d.glsl`
  `litTextured` sample view and sampler 0 and multiply the texel into the vertex colour before
  saturation and the lights, where Heaps' `Texture` shader follows `BaseMesh`
  (`pixelColor *= texture.get(uv)`, `h3d/shader/Texture.hx`). The core map draws
  `LitTextured` as itself; the pixel-art map draws `PixelArtLitTextured`, whose point lights step
  to the material's ramp levels and which writes the normal and depth target, so its ramp check
  covers it. `gpu3d.c` holds both to the core's attribute slots and the slot order to the writer.
  - The registry now holds void3d's 11 of 16 programs and 5 of 8 layouts. The registration
    fixture registers 5 programs and 3 layouts, so both orders still meet the limits exactly.
    void2d's pipelines join the same registry in its arc; five programs remain. D1 replaced this bound on 2026-09-30 (VOID2D.md "D1 as built").
- **A texture is the context's third asset** (`texture.ms`, `draw/textures.ms`).
  - `TextureData` is the CPU copy: RGBA8 pixels as 0xAABBGGRR words, first row on top, and the
    filter and wrap Heaps keeps on the texture (`Texture.filter`, `Texture.wrap`) and Bevy on the
    `Image` (`image.rs:639`, `:654` at `157e1ce6`). It imports nothing of the GPU:
    `FilterMode` and `Wrap` moved from `gpu/door.ms` to `gpu/state.ms`, beside the other
    `h3d.mat.Data` enums.
  - `addTexture` takes a copy, uploads the image and view at once and answers a `TextureId` from
    a `Slots` table of its own, as meshes and materials have. A size that does not match its
    pixels is `TextureUploadError.BadSize`, before anything is made; a refused upload frees the
    slot. Upload is eager, as `addMeshData` is, so a refusal is reported where it happens. Heaps
    allocates on first use and Bevy prepares the next frame; neither reports to the caller.
  - Holders, pins and doom are M17's, extended to a new holder: a material. The caller holds a
    new texture once; `retainTexture` and `releaseTexture` count; a caller release that would take
    a material's pin is `OnlyPinned`; at zero the id goes stale and the image and view are doomed
    and destroyed by the next `beginFrame` (`buryDoomed`), or dropped when they belong to a lost
    context. Heaps counts no textures (`dispose`, the resource cache, auto-dispose by
    `lastFrame`); the count is Bevy's strong `Handle`, as M17 took for materials.
  - `beginFrame` remakes every texture of an older context from its `TextureData`
    (`rebuildTextures`), beside `rebuildMeshes`. Heaps' `Texture.realloc` is a callback its
    caller supplies; here the context keeps every texture's pixels for the texture's whole life,
    which costs their size in RAM (Bevy's `RenderAssetUsages` is the way to drop the copy, not
    ported).
  - Samplers are shared, one per filter and wrap, made on first use; like `PipelineCache` the
    cache carries the GPU context it belongs to and forgets its handles on a new one
    (`samplerFor`). At most six live per context and none is destroyed while it lives, as with
    pipelines. Heaps' `DirectXDriver` caches one sampler state per setting (`samplerStates`,
    `h3d/impl/DirectXDriver.hx:104`, `:1352-1368`); Bevy's default-sampled images share one
    (`gpu_image.rs:165-175`). A sampler per texture would exhaust sokol's 64-entry pool at 64
    textures.
- **A material holds its texture.** `Material.texture` is Heaps' `Material.texture`, drawn at
  view and sampler 0; Bevy's `StandardMaterial.base_color_texture` is the same slot
  (`pbr_material.rs:58`).
  - `addMaterial` refuses, before it owns the uniform range: a material that also names a view or
    sampler at slot 0 (`MaterialError.TextureNamedTwice`), one whose program samples nothing at
    slot 0 (`TextureNotSampled`: sokol validates only the bindings a shader expects, so the texture
    would be bound nowhere and still pinned), and a texture that is not live (`StaleTexture`). It
    pins the texture; freeing the material lets it go. Any program that samples slot 0 takes one,
    the billboards and screen programs included.
  - A material's texture is fixed when it is added, as its uniform range is: `beginFrame` and
    `drawScreen` refuse a material whose field no longer names the texture it holds
    (`RendererError.TextureReplaced`, passed on by both presets, whose `prepareFrame` checks their
    own screen materials the same way), and `texturesFit` holds the drawn program to view and
    sampler 0. Heaps' setter is not ported; another texture is another material.
  - `bindItem` resolves the id to the texture's view and the shared sampler. A texture whose
    remake the driver refused has no view, and its items draw nothing until the next rebuild,
    as a mesh with nothing to draw does (M16); the count `rebuildTextures` answers is not reported.
  - Heaps binds a grey loading texture for a missing or disposed one
    (`h3d/impl/DirectXDriver.hx:1308-1312`); here a role left at `NO_TEXTURE` reads the context's
    1x1 white, or the flat normal for a normal map, as Godot's `get_default_texture_id` does
    (`material_storage.cpp:1077` @ e7cfa29), so the material draws its colour. A stale, foreign or
    replaced id is still refused, and so is a slot no role owns (a cube map) left empty.
- **Found on the way.**
  - The gate's `style` stage counted bytes, so a line with four `…` passed under a UTF-8 locale
    and failed without one (`src/gpu/pipeline.ms:157`, 94 columns, 102 bytes). It counts
    characters now (`332d25b`).
  - The pixel-art post pass does not outline a perspective scene. Measured: the outlined
    capture run with the perspective camera fails its silhouette check, no texel shaded where
    the cube meets the background. Read from the source, not measured: the pixel-art programs
    write `gl_Position.z` as their depth, which is `[0, 1]` only when `w` is 1, and the post pass
    compares it with the cleared 1.0. This predates M22 (M21 claimed perspective without the
    pixel-art post pass); it is the PENDING3D row `pixel-art-depth-orthographic`, and the
    outlined textured capture looks orthographically.
  - msc `35601908` exits 127 with no diagnostic on a C-style `for` inside `if (false)`, in
    `msc check` too. Hit by a hand-made control, rewritten as a live condition; card
    `2026-09-30-c-style-for-under-if-false-exits-127.md`, repro in `out/tmp/ifFalse`; fixed in msc c85d84fb8.

**Acceptance.** `sh scripts/gate3d.sh` on the committed code (`c67b5e5`), installed msc
`35601908`, D3D11 on the shared Windows workstation: **GATE GREEN with 1 skipped stage**
(`device`). **1022/1022 tests**, +18 on M21: 7 for meshes with uvs, 11 for texture refusals and
the sampler key. **35 abort programs**, unchanged. **20 configurations / 80 frames match 64
hashes**: all 52 earlier hashes unchanged; `m22textured_*` and `m22texturedpixelart_*` added in
their own commit (`a142397`), `m22texturedoutline_*` in another (`b9be806`). Oracle 75 agree /
11 declared divergences; PENDING3D 26 rows (`pixel-art-depth-orthographic` added). The
allocation scan adds `keepsItsTexture`, `namesTexture`, `isTexture` and `stride`. Churn: 310
frames, 6 live sokol buffers, 3 images and 2 samplers flat; the control, never releasing, runs
out of sokol's pools after 25 frames. Android arm64 builds at **3,479,656 bytes**, +107,416 on
M21 with the same compiler: two programs in six backends and the texture tables, not attributed
further. Timing is report-only.

- `tests/integration/texturedFrame.ms`, four gate configurations at 320×240: a 1.2-unit textured
  cube from a 2×2 texture (red, green / blue, yellow), nearest, clamp. Forward and pixel-art
  (post pass off) look in perspective; the outlined pixel-art one orthographically.
  - Frame 1, face on at full ambient: each quadrant of the front face projects onto its texel's
    exact bytes. Frames 1, 6 (turned 0.6 rad) and 11 (turned and tipped, three faces), forward and
    pixel-art: every pixel is the background or one of the four texels, and all four show.
  - Frame 16, forward: ambient 0.25 and a directional light of 0.25 toward the face give each
    quadrant half its texel, within 1. Pixel-art, both: one point light, stepped by the preset:
    every pixel of the red quadrant is red at a ramp level k/4, at least two levels showing.
  - Outlined: frame 1 has texels at the depth shade (0.55) while its quadrant centres stay exact,
    which needs the program's depth in the normal target; frame 11 has texels lifted by
    `rgb * 1.35 + 0.02`, which needs its normals. The checks count such texels anywhere in the
    frame; that they sit on the silhouette and on the creases is held by the hashes, not by a
    readback check.
  - Before the first frame, on the real driver: two textures on one setting make two images, two
    views and one sampler, and two more settings one sampler each; retain and release; a
    material's pin and `OnlyPinned`; two materials on one texture, the texture outliving the first
    and freed with the second; a material freed while the caller still holds its texture;
    the stale id refused; `buryDoomed` destroys four images and views and keeps the samplers.
  - `texturedRebuildCapture` loses the context at frame 3 through `beginFrame`'s own
    new-context branch: every mesh with data, the texture and the sampler cache marked as
    another context's, the core as not having seen this one. The texture comes back on a new
    view and a new sampler, and the frames match the forward hashes.
  - The pixel-art frames 1, 6 and 11 equal the forward ones byte for byte: with no point light
    and no post pass the two programs compute the same thing.
- Controls, run in the session: the quad's v flipped fails quadrant 0 (blue where red is); the
  texel dropped from the core program fails quadrant 0 (white); the pixel-art map drawing the
  core `LitTextured` fails the stepped check (red 140, not a ramp level); a constant normal from
  `PixelArtLitTextured` fails the crease check; a sampler cache that ignores a new context fails
  the rebuild (`sampler 65537` kept). Before the point light was added, the program-map control
  passed: the pixel-art configuration could not tell the two programs apart.
- Churn: every frame also loads a textured cube, a texture and a textured material, and
  releases them.

**Still missing after M22.**
- glTF `TEXCOORD_0` and images; decoding an image file into `TextureData` (the spike loads
  `assets/test.png` through stb; no loader turns that into a texture here).
- Mipmaps, anisotropy, sRGB (neither preset converts), Heaps' `killAlpha` and `additive`.
- Billboard atlases are still the caller's views (M15), though a billboard material now takes a
  context texture.
- A material's texture cannot be swapped in place; the `Material.texture` setter is not ported.
- Texture lifetime is proven in the GPU consumer on D3D11, not headless: `addTexture` uploads at
  once and the suite has no device. The headless tests cover the refusals and the sampler key.
- Every texture keeps its CPU pixels; nothing drops the copy.
- The pixel-art preset's depth under a perspective camera (above).
- No GLES3/device run and no real context loss; the rebuild is the simulated one.

**The spike is gone.** After the M22 reviews the human asked for it to be deleted: the textured
cube demo (`rendererSokol.ms`, `cubedata.ms`, `mainSokol.ms`, `androidCubeEntry.ms`), its shader
(`src/host/shader.glsl`), the cube-only bridge calls in `bridge.c`, `bridgeEmbed.m`,
`bridge.h`, `gpu.ms` and `gpu.wms` (vertex and index buffers, the cube shader and pipeline, the
sampler, bindings, the MVP upload, the draw), the global MVP matrices in `src/math/mat4`, and
`web/index.html`, which loaded it. `build-android.sh` now builds the campfire entry by default.
The textured cube of `tests/integration/texturedFrame.ms` is the real renderer's replacement.

### M23 as built

- **Images decode from bytes, sized per call** (`src/assets/image.ms`, `image.c`).
  `imageFormatOf` tells PNG from JPEG by their signatures, as `hxd.res.Image.getInfo` does.
  `decodeImage` asks stb for the size first (`void_image_size`, `stbi_info_from_memory`), refuses
  a side over 16384 (`D3D11_REQ_TEXTURE2D_U_OR_V_DIMENSION`) or an encoded length over `INT_MAX`
  as `TooLarge`, and decodes into a `Vec<uint32>` it sized itself (`void_decode_image`,
  `stbi_load_from_memory` to four channels, copied only when the decoded size is the one asked).
  The words are `hxd.Pixels`' RGBA8, first row on top. Nothing is kept in C globals: a refusal
  after a decode answers its own error, not the last size. The path loader void2d calls
  (`void_load_image` and its width and height globals) is untouched, with its stale-size defect,
  for its arc.
- **glTF grows by textures and materials** (`src/void3d/gltf/load.ms`). `loadGlb` reads GLB 2 (magic,
  version, total length, the JSON chunk first, an optional BIN chunk second, every chunk length a
  multiple of 4) into M8's `loadGltf`. The subset adds `TEXCOORD_0` as float VEC2 into a mesh with
  uvs, `primitive.material`, and `materials`, `textures`, `samplers` and `images` from a buffer
  view. Each glTF texture is decoded into one `TextureData`, as Bevy's `load_image` makes one
  `Image` per texture. Min and mag must name one filter, a mipmap min filter counting as its base
  (Bevy `texture_sampler`), and `wrapS` must equal `wrapT`, because Heaps keeps one of each per
  texture; a texture with no sampler is `Linear` and `Repeat`. A sampler with no `magFilter` takes
  its min filter's base, where Bevy keeps its default mag filter
  (`bevy_gltf/src/loader/gltf_ext/texture.rs:20-25`). A material's `baseColorFactor` is multiplied
  into its primitive's vertex colours, with alpha 1 for an `OPAQUE` material. Texels keep the
  file's alpha, so one texture can serve an `OPAQUE` and a `BLEND` material. glTF ignores an
  `OPAQUE` material's alpha (§3.9.4) and the pixel-art post pass reads the colour target's alpha as
  its outline mask, so `gltfBlockOf` sets `MATERIAL_SOLID` for `OPAQUE` and `MASK` and the program
  writes alpha 1 (`shader3d/materialFlags.ms` `writtenAlpha`), as Bevy does
  (`bevy_pbr/src/render/pbr_functions.wesl:101-104`). Refused by name before anything is
  made: `ImageByUri`, `BadImage`, `UnsupportedSampler`, `UnsupportedMaterial` (`MASK`, `BLEND`,
  normal, occlusion and emissive textures, a non-zero emissive (normal and emissive: superseded by M39), `texCoord` other than 0,
  extensions on a texture reference), `MissingTexCoord`, `BadReference`, `NotGlb`. A node scale
  whose product is not positive stays `Unsupported`, so the loader makes no mirrored node.
- **Shaders.** `addGltfAssets` adds every shader row a glTF can be drawn with to a native build;
  `addRegisteredGltfAssets` is the same call for a caller that registered its model's rows. `loadGltfFile`,
  `prefetchGltfFiles`, `loadModelFile` and `prefetchModelFiles` add them too, and
  `loadRegisteredGltfFile` and `prefetchRegisteredGltfFiles` do not. The loaders that answer a
  `GltfData` from bytes add none: reading a model is not drawing it with its own materials.
- **Into the context** (`src/void3d/gltfScene.ms`). `addGltfAssets(context, data, setup)` refuses
  a lit block of the wrong length (`BadSetup`) and inconsistent data (`InvalidData`) before it
  makes anything. It makes one context texture per glTF texture, one material per glTF material
  and glTF's default material when a primitive names none, all from `GltfMaterialSetup`, which
  plays Heaps' `MaterialSetup` (the pass, and the lit block's values), and one mesh per decoded
  mesh. A setup that sets the double-sided flag itself is `BadSetup`: the material decides it. It
  answers M8's bindings for `addGltfNodes`. A refusal after the first upload releases everything
  the call made and names what refused. `releaseGltfAssets` gives back the loader's hold on each
  asset; the nodes keep theirs, so the model draws on, and removing its nodes frees it (M17's
  holders).
  - Every mesh that names a glTF material shares its one `MaterialId`. **That is Bevy's loader,
    not Heaps'.** `makeMaterial` caches one material per file material and hands each object a
    `deepCopyMaterial` (`hxd/fmt/hmd/Library.hx:355`), so a change to one object's material stays
    on that object. Bevy loads a material once per label and every primitive shares the handle
    (`bevy_gltf/src/loader/mod.rs:1639-1646`), and void3d's nodes already share materials by id
    (M17's holders). A game that greys one node of a model gives that node its own material.
- **Double-sided** (`shader3dBlocks.glsl` `facingNormal`, used by the four lit programs). A
  `doubleSided` material draws with culling `None` and sets `MATERIAL_DOUBLE_SIDED` in the lit
  block, and the programs reverse a back face's normal when it is set: Heaps'
  `FlipBackFaceNormal`, Bevy's `double_sided`, and what glTF requires. Refusing `doubleSided` was
  rejected because it refuses Blender's default material. Every existing material leaves the flag
  0, and every capture from before M23 keeps its hash.
- **The fixture** `tests/fixtures/gltf/texturedScene.glb`, 4,172 bytes, is written by
  `makeTexturedGlb.py`, which shares no code with the loader: five nodes (a textured cube, a
  tinted quad with a factor, a double-sided quad, a double-sided textured quad, a single-sided
  quad), five materials, one 2×2 PNG (red, green / blue, yellow), nearest and clamp. Khronos
  glTF-Validator 2.0.0-dev.3.10 reports 0 errors, warnings, infos and hints. `.gitattributes`
  keeps `*.glb` byte for byte.

**Acceptance.** `sh scripts/gate3d.sh` on the reviewed code (`b9860c0`), installed msc
`5791eadd`, D3D11 on the shared Windows workstation: **GATE GREEN with 1 skipped stage**
(`device`). Every gate named here ran before the rebase over void2d's D1; the commits are named
as they are on main. The new hashes were adopted on `e6563c4` in their own commit (`b77bff2`).
The first gate with the `gltf` stage running, on `bde391d` without adoption, failed only on the
missing `m23gltf*` hashes, and its readback checks passed. **1037/1037 tests**, +15 on M22:
5 image decoding, 7 glTF reading,
3 glTF into the context. **35 abort programs**, unchanged. **24 configurations / 96 frames
match 72 hashes**: all 64 earlier hashes unchanged. Oracle 75 agree / 11 declared divergences;
PENDING3D 26 rows. Churn: 310 frames, now also loading and releasing the glTF model every frame,
10 live sokol buffers, 4 images and 2 samplers flat; the control, never releasing, runs out of
sokol's pools after 14 frames. Android arm64 builds at **3,469,312 bytes**, +14,184 on the M22
land gate (`9f41458`), which msc `35601908` built; not attributed further. Timing is report-only.

- `tests/integration/gltfFrame.ms` reads the fixture from disk (`readFile`, then
  `loadGlb` over `const bytes: Vec<uint8> = [...file.value.asBytes()]`) and draws it through the real renderer in three configurations
  at 320×240: forward, pixel-art with the post pass off, and forward with the context lost at
  frame 3. Frames 0–4 are face on at full ambient, 5–9 lit, 10–14 turned 0.6 rad, and from 15 the
  model's group is removed.
  - Frames 1, and 6 forward (ambient 0.25 and a sun of 0.75 toward the faces): each quadrant of
    the cube is its texel's exact bytes; the double-sided textured quad, seen from behind, shows
    the same texels mirrored; the white double-sided quad's back is white; the factor quad is
    (128, 64, 128) within 1, its tint (1, 0.5, 0.5) times the factor (0.5, 0.5, 1); the
    single-sided quad's back is culled to the background.
  - Frame 6, pixel-art: two lamps (x 0.4 and 2.0, power 3) light the double-sided backs only
    through their reversed normals; every pixel there is a ramp level and at least two show.
  - Frame 11: every pixel is the background or a colour of the model. Frame 16: nothing draws,
    the context's meshes, materials and textures are back where they started, and the burial took
    the model's 10 buffers, 1 image and 1 view.
  - Before the first frame: five materials in a uniform pool sized for two are refused as
    `UniformsFull`, leave no asset live and bury what was uploaded; the model makes five
    materials and five meshes; two textured materials pin its texture twice; releasing the
    loader's holds keeps what the nodes draw.
  - The context-loss configuration marks every mesh with data, the texture and the sampler cache
    as another context's at frame 3; the texture comes back on a new view and sampler, and the
    frames match the forward hashes. The pixel-art frames 1, 11 and 16 equal the forward ones byte
    for byte: no light reaches those stages and the post pass is off.
- `gltf-cpu` builds a smoke of `loadGltf` and `loadGlb` (the image decoder with them), runs it,
  and fails when `sg_setup` is in the binary.
- Controls, run in the sessions, each failing at the named check and then restored: the image
  decoded upside down (`imageDecodeCheck`); the factor not baked (`gltfMaterialCheck`, two tests;
  the consumer's factor quad, 0xFF7F7F); `MASK` accepted; a mipmap filter mapped to the wrong
  base; a BIN chunk accepted third; double-sided culling left on (headless, and the consumer's
  mirrored quadrant shows the background); the normal not reversed (the consumer's quadrant 0 is
  red at ambient only, and a lamp shows 0 levels on a back face); `addGltfAssets`' rollback
  skipped; a texture release skipped (the consumer's refused load leaves an asset live); the
  consumer never releasing its holds (removing the nodes frees nothing); churn without
  `releaseGltfAssets` (tables grow, stops at frame 29, `MeshRefused`); the `gltf-cpu` smoke
  importing `gltfScene`, which links sokol (the stage fails); a texel's alpha kept at load
  (`gltfMaterialCheck`, two tests); a setup's own double-sided flag accepted (the setup test).
- **Found on the way.**
  - msc `35601908` put the byte view where the span belongs for `asBytes()` into a `Span`
    parameter (Compiler notes). The consumer kept the direct form and was parked on the card,
    with the gate's stage skipping by the card's name; msc `5791eadd` builds it.
  - The gate's `GATE_ADOPT=1` reported "recorded 4 new hashes" for the M23 baselines and wrote
    none: `record_hash` rebuilds the manifest from `baseline_names`, which did not list them. The
    names are listed now, and a key the list lacks fails its capture (`e6563c4`).
  - Three gate lines counted "twenty-two" capture entries, right at `9f41458` and wrong once M23
    added three; they give no count now.

**Still missing after M23.**
- External image URIs and buffer data URIs; embedded PNG/JPEG image data URIs now have the
  [M6 native checkpoint](#embedded-image-data-native-checkpoint). `KHR_texture_transform`,
  a second uv set, alpha mask and blend
  (Heaps' `killAlpha`), normal, occlusion and emissive maps, mipmaps, a material colour uniform
  (Heaps' `BaseMesh.color`; the factor is baked instead), a Blender export
  (`gltf-real-export-not-exercised` stays), decoding on the JS backend, and moving void2d's image
  loading.
- Colour spaces. Texels, factors and `COLOR_0` are all drawn as stored, as Heaps does by default,
  and neither preset converts. glTF's base colour texture is sRGB, while its factor and `COLOR_0`
  are linear, and Bevy reads the factor with `Color::linear_rgba`
  (`bevy_gltf/src/loader/mod.rs:1435`). So a factor draws darker here than in a viewer that
  follows the spec: the fixture's factor quad is (128, 64, 128) here and about (188, 137, 188)
  there. Decide this before `gltf-real-export-not-exercised` closes.
- Textures a caller adds (M22) feed the outline mask with their alpha, as Heaps multiplies the
  texel's alpha in (`h3d/shader/Texture.hx:30`), unless the material's block sets `MATERIAL_SOLID`.
- `addTexture` does not check the device's largest texture. GLES3 guarantees 2048 per side, the
  decoder takes up to 16384 (D3D11's), and sokol reads the limit (`sokol_gfx.h:10436`) but
  validates only a size above 0 (`:24073-24074`). On such a device an oversized image is not
  refused by name.
- A decode has no memory budget beyond the 16384 side, as neither reference has one (Bevy's
  loader calls `no_limits()`, `bevy_image/src/image.rs:1632`): the largest accepted image takes
  1 GiB for its words and as much again in stb while it decodes.
- Two glTF textures on one image decode it twice and upload two images, as Bevy does.
- A mirrored node made through the scene API over a double-sided material reverses the normals
  of the faces it shows, as Heaps' `FlipBackFaceNormal` does; the loader makes no mirrored node.
- No GLES3/device run and no real context loss; the rebuild is the simulated one.

### M24 as built

The rows are `500cc09` and `0048b18`; the milestone is the commits after them on `wt/void3d-m5`,
rebased over main `122e515`, void2d's GPU-door closure. The before control is the unify audit's
(`void/out/tmp/unifyAcceptanceD0/evidence.zip`, run by the main Void session) and this
milestone's consumer run on `0048b18`.

- **The store is one reference** (`src/void3d/draw/context.ms`, `uniformPool.ms`). `DrawContext` and the
  `UniformPool` it holds are interfaces, as `Scene2D` and `DrawContext2D` are, so `let b = a` and
  `let p = context.uniforms` name the store they were read from. Every store parameter lost its
  `ref`: a value parameter of an interface is the reference. A second holder is still only
  `retain*` or `pin*` (M17). The store goes by value for a measured reason as well: void2d's
  compiler card `2026-10-01-ref-struct-interface-field-c-member-access.md` (an interface field
  read through a `ref` struct parameter did not compile in C; fixed in msc c85d84fb8) does not reach this shape, and
  `out/tmp/m24/probe/ifaceProbe.ms` measured it on real sokol buffers before any source changed:
  the inner pool read and written through value and `ref` parameters, the pool aliased, an alias
  releasing two buffers once while a second store's buffer stayed live.
- **Ids name their store.** A context takes a serial when it is made, from a module counter as
  `DrawContext2D` takes its id; a pool takes its own. `MeshId`, `MaterialId`, `TextureId` and
  `UniformBlock` carry it as `store`, and `issuedMesh`, `issuedMaterial` and `issuedTexture` say
  whether a context made an id. The questions stay questions: `hasMesh`, `hasMaterial`,
  `hasTexture` and the pool's `holds` and `isOwned` answer false for another store's id. A call
  that admits, writes, holds, releases, pins, unpins or draws one refuses it by name, never as
  stale: `HandleError.ForeignMesh`, `ForeignMaterial`, `ForeignTexture`;
  `MaterialError.ForeignTexture`, `ForeignUniforms`; `UniformError.Foreign`;
  `StreamError.ForeignMesh`; `RendererError.ForeignMesh`, `ForeignMaterial` and both presets';
  `SceneError.ForeignMesh`, `ForeignMaterial`; `AnimationError.ForeignMesh`;
  `GltfSceneError.ForeignMeshBinding`. `drawItem`, which is public, stops by name before any
  table index or GPU call on an item or a pass-wide block its context does not hold, and on a
  material whose block or texture is not the one it was added with (`keepsItsUniforms`,
  `keepsItsTexture`, as `beginFrame` checks): a block of a larger pool would otherwise be read
  past the end of this one's values, and a rewritten texture id would index the texture table
  with another store's, a stale or an out-of-range index. `drawScreen` checks
  that a material keeps its block, as `beginFrame` does, and both presets check their own screen
  materials' blocks beside their textures in `prepareFrame`, so a replaced block is refused as
  `UniformsReplaced` before any pass.
- **Which misuse is a `Result` and which stops.** An id a caller passes and another context
  issued is a `Result`, as Bevy's `Assets::get` answers an `Option` and M19 keeps queries and real
  failures in `Result`. An owner whose own ids another context issued is M19's misuse and stops,
  naming the call: a scene's `remove` and `setMeshOf`, `releaseMeshFrames`, and the pin tallies;
  until M24 those skipped such an id as if it had been freed, and leaked its pins in the context
  that did issue it. A freed id is still skipped. A renderer, a preset or `GltfAssets` used
  through another context answers a `Result` until M25, since their own ids are checked as a
  caller's are; a preset's `drawToScreen` stops and says so.
- **Mappings name their cases.** A mapping from one layer's error to another's is an exhaustive
  `match`, and a case it cannot meet stops through a helper that names it (`uniformsError` in
  `draw/materialFits.ms`, `frameError` in `animation/meshFrames.ms`); the exhaustive `match` in the churn example caught
  the new `GltfSceneError` member in the first gate run. A zero-length block owns nothing and
  names no store. `NO_MESH`, `NO_MATERIAL` and `NO_TEXTURE` are store 0, which no context has, and
  the id literals in the tree write their store, since a struct literal leaves a field it omits at
  0. A serial counter stops by name rather than wrap.
- **NEW MECHANISM**, under the delegation of 2026-09-29: the store serial in every id. Heaps' and
  Bevy's handles carry their store too, a `Texture` its `mem` (`h3d/mat/Texture.hx:129`) and a
  strong handle its store's drop channel (`bevy_asset/src/handle.rs:80-97`), and route a release
  to it; neither checks an id against a store, because a handle is the object or a world has one
  store of a kind. void3d keeps ids as values ("Data types"), so the store is checked where an id
  comes in. Where Heaps' `MemoryManager.deleteTexture` ignores a texture it does not hold
  (`h3d/impl/MemoryManager.hx:230`), void3d refuses it by name. Cost: 4 bytes an id, so
  `DrawItem` grows from 80 to 88 bytes and `Material`, `MeshInstance` and `GltfMeshBinding` by 8;
  one compare a check; a context is two heap objects, itself and its pool. The bench and
  allocation stages stay flat.

**Acceptance.** D3D11 on the shared Windows workstation, msc 0.2.55 at `5791eadd`.
- Before: the audit's owner controls printed `BUG owner namespace` for a material and a texture.
  On `0048b18`, `tests/integration/storeIdentity.ms` in its first form, which checked only that a
  call was refused and had no mesh-alias checks (its source was not kept), failed 23 checks
  (`out/tmp/m24/red-431dc90.log`): B took each of A's four kinds; every retain, pin and release of
  A's ids went through on B's slots, so B's own block was released; B accepted a material naming
  A's texture and drew A's item; and through a copy of A, a release went unseen by A, A buried
  nothing, the view stayed live, a second release through A went through, and the pool's copy did
  not hold A's new block.
- After: the consumer passes as the gate's `stores` stage. Two contexts that name the same slots
  refuse each other's meshes, materials, textures and blocks by name on every path; B's buffer and
  view stay live and B buries nothing; B draws its own item and refuses A's (`ForeignMesh`) and A's
  material on its own mesh (`ForeignMaterial`). An alias releases a texture and a mesh, the
  context sees both, `buryDoomed` counts 1 and then 2, once, and 0 through the alias, and the view
  and buffers are dead. A reused slot refuses the old id as stale.
- Controls on the new tree, one kind each: `issuedMesh` forced true fails exactly the consumer's
  five mesh checks; `issuedTexture` forced true fails exactly its four texture checks; the pool's
  store check removed fails its three block checks and the check that B's own resources are
  untouched, since A's
  block then releases B's range; `issuedMaterial` forced true fails four suite tests.
- Suite 1123/1123 (1114 + 9 in `src/test/storeCheck.ms`). 46 abort programs (35 + 11): a
  scene's `remove` and `setMeshOf`, `releaseMeshFrames` and the two pin tallies through another
  context, and six on the public `drawItem`: another pool's pass-wide block; a material's
  texture rewritten to another store's id, past the table, or to a released id; its block
  rewritten to another live block of the same pool or to a released one. Each `drawItem` case
  has a control with its check removed: it then runs past and stops later without the message,
  reads index 99 of a table of one, or, for the released texture, returns having drawn nothing.
  The presets' screen-block checks are measured on D3D11 in the `stores` consumer: after a good
  frame from each preset, the forward copy's, the pixel-art post's and the blit's block replaced
  in turn is `UniformsReplaced` with no pass open, no new sokol buffer, image, view, sampler or
  pipeline, and the core's generation untouched, and a second context's frame drawn in the same
  sokol frame reads back as its own background. Their controls, each check removed in turn, run
  into the frame's passes and fail late: the copy's and the blit's at `drawToScreen`'s stop, the
  post's on a bare stop with no message (exit 132), where `drawPost` meets `drawScreen`'s refusal.
- Every run and control named here ran before the rebase over `122e515`; the commits are named
  as rebased.
- `sh scripts/gate3d.sh`: the receipt is in `docs/REVIEWS-3D.md` "M24", "Final acceptance". Two
  runs failed on the way. On `a2d8cb6` the churn example's exhaustive `match` over
  `GltfSceneError` missed `ForeignMeshBinding` and the example did not build (`6acafbd`). On
  `b86bac7` the allocation stage found a string built inside `drawItem`, and the style stage four
  long lines (`90b4cbd`).

**Still missing after M24.**
- Owners are still values: `Scene3D`, the renderers, `MeshFrameAnimation`, `GltfAssets` and
  `PaletteLut` copy their holds and handles, and a node id names no scene (M25).
- `pickNearest` reads two tables a caller passes, not a context, so it cannot check their store:
  a scene picked against another context's tables answers that context's geometry. M25's row
  takes it onto the scene's own context; how its headless tests then give a context mesh data
  without an upload is M25's to settle. `collect` and `filterFrustum` take tables too, but only
  `beginFrame` calls them, after it has checked every item.
- `PipelineCache` is a reference owner since void2d's door closure F (VOID2D.md "Door closure"),
  so `let c = context.pipelines` names the one cache; M25's `DrawContext.close` closes it with
  `closePipelines`.
- `RenderTarget` is now a reference owner with in-place resize, terminal close and `isClosed`
  (`src/gpu/target.ms`, VOID2D.md "RenderTarget reference owner"); Sampler remains a value.
  Their generation and checked borrows are the shared door contract.
- The store serials and owner contexts are readonly after the compiler-debt unpark on
  BUILD `5039c014`. Debt-only tree `b84286ecb0817b504f498c5608c17a05dcbc2db9`:
  `msc test src/test/index.ms` 1472/1472 and `msc test src/test/layoutCheck.ms` 324/324.
  Native evidence carried from `out/tmp/pairBloom`, commit `999d7333`, tree
  `fd3fdf87dd764b8612b95c5f914d5a1c2a0a0eca`, on the same BUILD: gate.sh GREEN
  (D3D11 golden 120/120, GL430 92 pass / 26 pending / 0 fail); gate3d 347 PASS,
  3 skips, with only its two bloom stages red. That superset contains the identical debt
  tree; bloom is opt-in and off in the carried checks. Bloom remains unaccepted.
  WebGL2 is still 0/17 on the recorded emcc global-teardown card; the text-drawing
  entries remain parked on the Yoga web-link card.

### M25 as built

The row is `b4f7fc5`; the milestone is the commits after it on `wt/void3d-m5`, over main `2be9cf5`
(void2d's `PipelineCache` owner). Its reviews and the gate receipt are `docs/REVIEWS-3D.md` "M25".

- **Owners are references holding their context.** `Scene3D`, the core `Renderer`,
  `ForwardRenderer`, `PixelArtRenderer`, `PaletteLut`, `MeshFrameAnimation` and `GltfAssets` are
  interfaces, as M24 made the store one ("Data types"). Each keeps the context it was made on, and
  every call that took a context beside the owner lost it, with every caller moved and no shim.
  `Scene3D.create(context)` takes one even for a scene of groups and lights: there is no hidden
  store. `NodeId3D` carries its scene's serial beside index and generation (`NO_NODE_ID`); a setter
  or structure call given another scene's node stops as "of another scene", and so do
  `bindTracks`, `syncPose`, `bindMeshFrames` and `syncMeshFrame` (`requireOwn`), where they
  answered `StaleTarget`.
- **Picking reads the scene's own context.** `pickNearest(scene, ray)` reads the geometry and
  materials of `scene.context`, as Bevy's mesh picking reads the world's one store
  (`bevy_picking/src/mesh_picking/ray_cast/mod.rs:177`, `:283`) and a Heaps collider its
  primitive's CPU points (`h3d/prim/Polygon.hx:277`). Its headless tests write a context's tables
  through `writeTables` beside `meshAt` (`src/test/drawHelpers.ms`). A CPU-only upload path, Heaps'
  allocation at first render (`h3d/prim/Primitive.hx:113-114`), was not taken: `rebuildMeshes` runs
  only on a new GPU generation, so a deferred mesh would never upload. `PickError.MeshOutOfRange`
  and `MaterialOutOfRange` went: a node's ids are its context's, pinned, so always in range.
- **Teardown is explicit, and terminal.** Each owner has a `close` made of the release calls that
  existed (`closeRenderer`, `closeForward`, `closePixelArt`, `closePalette`, `closeScene`,
  `closeMeshFrames`, `closeGltfAssets`, `closeContext`, `closeUniformPool`), refused inside a pass.
  `closeRenderer` destroys the screen triangle's buffer it made, once and only under
  `renderer.generation`, and releases its `MeshId`. `closeContext` buries the doomed, destroys its
  samplers under their generation, closes its pipeline cache once (`closePipelines`) and its pool,
  and stops naming the kind and count of any hold, pin or range still live. A preset skips a core or
  palette an alias closed first. A closed owner stops every later call by name (`requireOpen` on
  scenes and contexts, a `closed` check at each entry elsewhere), its queries answer false, it
  never rebuilds a GPU object, and a second close through an alias stops. `closeGltfAssets` and
  `closeMeshFrames` empty their id lists. There is no finalizer and no forced close; the device's
  shutdown stays the host's.
- **The palette table's GPU generation.** `PaletteLut` records the generation its image was made
  under, as a `RenderTarget` does: `releaseGpu` and `closePalette` destroy under the current one and
  forget under a stale one, and `upload` forgets a stale image itself. A preset's first frame no
  longer forgets the table, which leaked a table the host uploaded or shared before it.
- **Holds are the program's own state, so losing one stops.** A missing pin under a scene's node
  stops `remove`, `removeChildren`, `closeScene` and `setMeshOf` ("found a node's pin taken through
  the context"), as `closeMeshFrames` stops for a frame. M19 kept it a `Result`, `NotPinned`, because
  "a pin taken through a copy of a scene is state the caller could not have seen" ("M19 as built",
  "What keeps `Result`"); a scene is one reference now, so no copy exists, and the row's rule for
  holds applies. `SceneError.NotPinned` and `AnimationError.NotPinned` are gone, and `remove` and
  `removeChildren` answer the count, as M19's setters answer nothing once they cannot fail. M17's
  "a copy took the pins" tests became a pin taken through the context; the two that answered
  `NotPinned` became abort cases. A scene whose context was closed under it (one of groups and
  lights holds nothing, so `closeContext` lets it) stops `addMeshNode`, `addGltfNodes` and
  `setMeshOf` naming the closed context, where they answered `StaleMesh` or `BadMeshBinding`.
- **Divergences, argued.**
  - A second close stops. Heaps' `Texture.dispose` is idempotent (`h3d/mat/Texture.hx:358-360`,
    and `MemoryManager.deleteTexture` ignores a texture it no longer holds, `:229-230`), as GPUI's
    `destroy` is (`resources.take()`, `gpui_wgpu/src/wgpu_renderer.rs:2041-2044`). void3d follows
    void2d's `closePipelines`: an owner is shared by reference, so a second close is a second
    holder believing it still owns what the first ended.
  - `closeContext` refuses live holds. Heaps' `MemoryManager.dispose`, reached from
    `Engine.dispose`, is a forced close that disposes every texture and buffer
    (`h3d/impl/MemoryManager.hx:259-275`). A forced close here would leave every owner holding
    stale ids, so the caller closes renderers, then scenes, animations and glTF models, then its
    own ids and ranges, then the context.
  - `closeScene` is Heaps' `Scene.dispose` (`h3d/scene/Scene.hx:412-419`) without the renderer:
    a Heaps scene owns its renderer and disposes it, and a void3d scene does not own one.
  - A palette shared between presets (`b.palette = a.palette`) is closed by whichever preset
    closes first, and the other's next frame stops naming the closed table. That is the alias
    disposal of Heaps' `Tile.dispose` (`h2d/Tile.hx:248-261`), which the row does not take silently:
    here it is loud.
  - The row stops a glTF model paired with another context's scene; as built it is a `Result`.
    `addGltfNodes` pairs no owner with the scene: it takes the ids a caller passes
    (`GltfAssets.bindings`), the shape of `addMeshNode`, so M24's rule answers
    `GltfSceneError.ForeignMeshBinding`. The check runs before any node is added, so a refusal
    leaves the scene untouched (`gltfCheck`'s foreign-bindings case). The row's stop holds for mesh
    frames, an owner whose own ids another context issued (`requirePaired`). An `addGltfNodes` that
    took the `GltfAssets` owner, as Heaps' `Library.makeObject` builds from its library
    (`hxd/fmt/hmd/Library.hx:477`), is where a stop would be right; it was not taken.
- **Every stopping entry has a runtime proof, one build per owner module.** M19 writes one abort
  program per entry that stops. M25's closed checks reach about eighty entries, and a program costs
  one `msc` build, about 11 s on the shared workstation under load (measured 2026-10-03), in every
  gate. The `aborts` stage therefore also reads `tests/aborts3d/cases/*.ms`: each names its cases
  as `// expect <case>: <line>` beside the one-case `// expect:` form, is built once, and is run
  once per case with the case's name as its argument, which calls only that entry. Each run must
  stop with its own line. That is how Rust's test harness carries `#[should_panic]`, which Bevy's
  panicking calls are tested with: one binary built once, each case run on its own. A stop here is
  `unreachable`, which ends the process, so each case is its own process. A case that does not
  stop fails the stage (the protocol's control is in REVIEWS-3D "M25"). The one-case programs
  stay as they were.
- **NEW MECHANISM**, under the delegation of 2026-09-29: an owner's terminal `close` and `closed`
  flag beside the GPU generation, as void2d's cache has. It regresses a caller that keeps using an
  owner after closing it, which now stops. Cost: a `NodeId3D` grows from 8 to 12 bytes and a
  `PickHit` by 8; each check is a field load and a branch, its message in a stop helper off the
  frame path, and the allocation stage lists `requireOpen`, `requireOwn` and `requirePaired`.

**Acceptance.** D3D11 on the shared Windows workstation, msc 0.2.55 at `5791eadd`.
- Red before: the `views` consumer's first form on the row's code (`b4f7fc5`, docs only over
  `2be9cf5`), making every release call that existed, leaks 2 buffers and 1 sampler a cycle:
  +10 buffers and +5 samplers over five cycles (`out/tmp/m25/red/`).
- Green after: `tests/integration/viewTeardown.ms`, the gate's `views` stage, makes a context with
  a scene, a renderer of each preset and a glTF model six times beside a surviving context, draws
  each through both presets, checks the model's pixels and the survivor's, and closes them in
  order. Holders, pins, uniform ranges and sokol's live buffers, images, views, samplers, shaders
  and pipelines return to the first cycle's counts after each of the other five.
- Controls, one mechanism removed each: the screen buffer's destroy, +10 buffers; the context's
  samplers, +5; the cache's close, shaders 7 to 31 and pipelines 11 to 51 before sokol refused a
  shader; the palette's close, +5 images and +5 views. The preset's old first-frame forget, put
  back, +5 images and +5 views. closeCheck's two stale-close tests, each with the destroy forced,
  stop the test binary on sokol's `_sg.valid`: only those tests hold a handle headless.
- The gate on the reviewed tree: REVIEWS-3D "M25", "Final acceptance".

**Still missing after M25.**
- The palette's stale paths are read, not run: on D3D11 `contextGeneration()` is always 1
  (`src/gpu/door.c`), so `upload`'s forget-and-remake and `closeContext`'s stale-sampler branch
  never execute. closeCheck reaches the stale `releaseGpu`, `closePalette` and `closeRenderer`
  with fabricated handles. A device run (V6) is what runs them.
- Owner `context` fields and the scene's `serial` are now readonly; the debt-unpark
  acceptance above records the synced compiler and the checked scope.
- An interface literal that leaves out a reference field compiles, the field null
  (`src/examples/campfireScene.ms` had one; compiler card
  `2026-10-03-interface-literal-omitted-reference-field.md`).
- Not in this milestone: the device's shutdown; void2d's scene teardown; the DRC cost of owners as
  references, beyond the bench stage's frame time.
### M26 as built

The row is `1be67a6`, corrected by `f5e21d4` over main `75b0d19` (void2d's premultiplied-alpha
land, which moved the D3D11 goldens from 78 to 82); the milestone is the commits between on
`wt/void3d-m5`, rebased over that main before its gates. Its reviews and the gate receipt are
`docs/REVIEWS-3D.md` "M26".

- **The pair, twice.** `@block colorSpace` carries Heaps' exact `srgb2linear`/`linear2srgb`
  constant for constant (`h3d/shader/ColorSpaces.hx:56-76`), and `math3d.ms` the CPU twins
  beside `colorSaturated`, one channel at a time. Heaps' encode exponent is `0.41666`, not
  1/2.4, so the pair inverts to about 2e-5 rather than float32 epsilon — a byte is 3.9e-3, and
  the round-trip test says so at the tolerance. The GLSL pow operands clamp at 0: fxc's X3571
  warning on `pow(f, e)` with a possibly-negative `f` was printed into consumer stdout at
  startup, which glued itself to the perspective consumer's first report line and broke the
  stage's exact grep. The clamp is output-neutral — the selects route every input at or below
  the hinge, all a saturation matrix can make negative, to the linear branch — and Bevy's own
  `gamma_function` guards at 0 the same way.
- **One convention at the API.** Every colour a caller hands void3d — texels, vertex colours,
  material colours, light colours — is sRGB-encoded, and every scalar — a light's power, a
  falloff, a ramp level, a saturation amount — is linear and never converted. The glTF loader
  encodes the spec's linear `COLOR_0 × baseColorFactor` once at load (`gltf/vertices.ms`, beside the
  vertex colour it composes), so a file's linear values and a game's authored values meet the
  shaders in one space. `tests/integration/gltfFrame.ms` proves it from the readback: the
  fixture's factor quad reads exactly (188, 137, 188) through both presets, against (128, 64,
  128) before — the numbers "Still missing after M23" predicted from the spec's curve.
- **The excursion is inside the lit programs.** The core's `Lit`, `LitTextured` and the
  billboard's lit form, and both of the pixel-art preset's lit programs and its toon point
  light, decode their colour inputs to linear, light in linear — the toon ramp quantizes the
  linear light term, the stepped levels are scalars — and encode the stored colour back.
  Saturation stays M12's gamma-space matrix on the tinted surface, before the decode; the
  defect pass caught the first cut narrowing its operand from the tinted surface to the tint
  alone (`sat(b·t) ≠ sat(b)·t`), and `35047db` put the texel back. Every target, the post pass,
  the outline, the fog, the palette LUT of authored bytes, `Copy`, `Blit`, the shared screen
  pass and void2d's `end2d` keep gamma-encoded bytes. The unlit paths are passthrough: the
  particles, the billboard's unlit branch — a sprite tint, as void2d's and Heaps' h2d multiply
  theirs in gamma — `copy` and `blit`. That is why the forward flame's three texel colours
  still reach the frame byte for byte (`unlit` stage), and why 11 of the 72 standing hashes did
  not move at all.
- **void2d's own drawing sees nothing; two of its mixed goldens do, and this milestone
  re-goldened them itself.** No `src/gpu/` file moves, and of void2d's 82 D3D11 goldens the 80
  that draw no 3D stayed byte-identical. The first web gate was red on exactly two:
  `mixed/void3dTarget` and `mixed/void3dTranslucentTarget`, void2d scenes that render this
  layer's lit content through the shared frame (`tests/golden/mixedScenes.ms` lights a sun
  and draws the forward preset), on both backends — the row's first draft had claimed all 82
  and the gate corrected it. The coordinator's routing: what M26 changed, M26 re-records, with
  a proof that names no hash. The proof, measured before the update
  (`out/tmp/m26/proof.py`): outside the sprite's 160×120 rect at (48, 20), zero of 256×160
  pixels differ from the old goldens in either scene, so void2d's own drawing did not move;
  the opaque scene's rect equals an out-of-band capture of the same lit content — the scene's
  3D half rebuilt verbatim in a stand-alone consumer and read back through the capture harness
  (`out/tmp/capture/m26proof3d.ms` → `proof3d_1.ppm`) — with a maximum channel delta of 0;
  the translucent scene's rect equals that same capture composited over the known 2D base
  (the clear and the stripe) with the documented premultiplied 0.5 blend, maximum delta 1, a
  rounding level, and its 2,273 box pixels match the old golden's opaque scene one for one.
  After the update both scenes pass byte-identically on D3D11 and WebGL2, and Guardrail 9's
  rows match the run unedited. void2d's own private conversion pair in `gradient.ms` (encode
  exponent 1/2.4, about 2e-5 from Heaps') stays: its files are its arc's, and it cannot
  import void3d's math; a unification would move its goldens and belongs to it.
- **The gate's `multiply` stage now predicts in linear.** The greyed ground is the plain
  ground's linear light scaled by the saturation ratios and encoded back, so the stage decodes
  the plain frame, scales per channel, encodes, and compares — the ratios themselves
  (`1.235011683 1.041520487 0.479481280`) come from the same saturation formula as before,
  wrapped in the decode. Two gate facts were learned the hard way and are written here for the
  next stage author: ImageMagick's `-threshold N%` is relative to the image's own range, not
  the quantum range, so a 0.6% threshold on a diff whose maximum is 0.3% flags nearly every
  pixel (the stage's masks use absolute `-fx` tests now), and the intermediates must be written
  at 16-bit depth, because an 8-bit stop in linear space rounds the prediction by whole
  levels. Clipping is now expected — a linear light above 1 encodes to 255 — so the clip mask
  excludes its pixels from the ratio check instead of failing the stage, and a guard fails the
  stage if the greying's every changed pixel clips, which would verify nothing.
- **Found on the way.** The sRGB curve's constants now live in four places — the GLSL block,
  the CPU twins, the gate's awk `dec()` and its two `-fx` expressions — because the stage
  cannot link the shader's code; if the curve ever changes, the gate parses them out of
  `math3d.ms` the way it parses `LUMA_*` today. The defect pass also caught the row counting
  void2d's goldens at 78 after main had moved them to 82; the row was corrected and the branch
  rebased before the gates.

**Acceptance.** D3D11 on the shared Windows workstation, msc `5791eadd`, on the reviewed tree.
- **Tests.** **1148** suite tests (M25's 1138, plus 3 for the pair and 7 of void2d's main);
  **84 abort programs and 98 abort cases**, unchanged — the milestone adds no stopping entry.
- **The fixture.** The factor quad reads exactly (188, 137, 188) through both presets; the
  hinge points (0, 0.04045, 0.0031308, 1) and the 256-value round trip are held headless, as
  is `linearToSrgb(0.5) × 255 → 188` and `0.25 → 137`.
- **Baselines.** **61 of 72 hashes re-recorded** in `a0d7dc2`, their own commit; **11 stayed
  byte-identical** — `m22textured*` frames 1, 6 and 11 (the unlit stages of that consumer) and
  `m23gltf*` frame 16 (the emptied scene) — the round trip under identity light, proven, not
  lucky. The moved frames' magnitudes against their old baselines, measured before adoption:
  the forward and anchor frames move ~919.6k of 921.6k pixels by under one level (the ground
  under a sun and ambient that no longer sum to one); the palette frames move ~134k pixels
  (14.6%), with peaks where the LUT snaps a lit colour to the next entry; `m3direct`/`m3depth`
  ~302k (32.8%); the grey-palette frames ~35k (3.8%); the glTF fixtures 1.5k–3.2k pixels —
  the factor quad and the lit stages; perspective ~5k per frame.
- **The relations held through the change.** The rebuild configurations are byte-identical to
  their fresh frames; `campfireGreyCpuCapture` stayed byte-identical to the re-baselined
  `m12greydirect` (the CPU grey and the material grey still agree, both before the decode);
  frames 1 and 16 of `m11look` are still the palette-on image after the swap and back; the
  `unlit`, `anchor`, `hud` and `compose` stages pass unchanged.
- **Everything else.** Oracle 75 agreements / 11 declared divergences (no case touches the
  pair); bench flat (34 items, 38 nodes, 40 meshes, 31 rebuildable, 5 pipelines) with no
  frame-state growth over 300 frames; churn flat; the allocation scan clean; arm64
  `libVoidAndroid.so` 3,693,840 bytes (the gate's build), about 63 kB more than M25 — the
  pair compiled into six more programs.
- **The gates.** `sh scripts/gate3d.sh` **GREEN with 1 skip** (device), on the reviewed code
  (`296dff4`, over main `75b0d19`): 1148 tests, 84 abort programs and 98 abort cases, 72
  hashes one per baseline, oracle 75/11, bench and churn flat, the allocation scan clean,
  arm64 3,693,840 bytes. The first `sh scripts/gate.sh --web` on that tree was red on exactly
  the two mixed goldens (above), which the coordinator routed back to this milestone; after
  the re-golden and its proof, on the tree that adds only those two PNGs and these docs,
  `sh scripts/gate.sh --web` is **GREEN with 8 loud skips**: D3D11 **82 pass, 0 pending, 0
  fail of 82**; WebGL2 **60 pass, 18 pending, 4 fail** — its four standing
  `conformance:webgl2-pixel-centre` reds, Guardrail 9's rows matching the run unedited; both
  web backends build and the GL demo draws. Logs: `out/tmp/m26/gate/gate3d.log`, `gateWeb.log`
  (the red first run) and `gateWeb2.log` (the green re-run), each stamped with its tree.

For BUILD `4573591e`, see [0.3.0 baseline: literal promotion control](#030-baseline-literal-promotion-control); the M26 receipts above remain historical.

### M29 as built

Picking does not depend on an unlit program or target ownership, so this row can precede
M28 and M27 while the shared target owner is built. The numeric milestone ids remain
stable. The reference addition is three.js `Mesh.js` `checkGeometryIntersection` and
`Triangle.js` `getInterpolatedAttribute` at `d4ea9b9`: an attribute is the weighted sum
of its three vertices, and the missing attribute does not discard the geometric hit.

`src/void3d/meshData.ms` `rayIntersection` carries its nearest triangle's UV in
`MeshRayHit`; `src/void3d/pick.ms` `pickNearest` carries it through the world-space hit.
The existing Möller–Trumbore weights are retained with the winner, then interpolation
runs once after selection. No second intersection, texture lookup, UV wrap/clamp or
new GPU resource is introduced. The named Heaps picking divergences remain unchanged.
Scalar mesh-query consumers now read `.distance`; the old scalar return has no shim.

**Measured proof**, msc 0.3.0, binary/support BUILD `4573591e`, shared Windows workstation:

- **Before source:** four new behavior cases stop with exactly four missing `PickHit.uv`
  diagnostics. **After the final shared-edge fixture correction:** `msc test
  src/test/index.ms` reports **1157/1157** (1153 plus four), receipt
  `out/tmp/m29/unitCorrected.log`. The cases cover indexed/unindexed triangles, vertices,
  an edge and interior at `1e-6`, unclamped authored UVs, no-UV hit preservation, nearest
  triangle selection under a mirrored nonuniform world transform, and both contributors
  to a shared edge by reversing triangle order.
- **Reference arithmetic:** real three.js on Node answers the five authored triangle
  samples exactly: UVs `(-1,2)`, `(3,-2)`, `(0.5,0.25)` at the vertices, `(1,0)` at the
  bottom-edge midpoint and `(0.75,0.125)` at the origin. These are the headless case's
  independently measured expectations, not values taken from the port.
- **The real consumer:** `tests/integration/texturedFrame.ms` `checkQuadrants` projects
  front-face samples, reads that integer framebuffer pixel and picks through its centre.
  The returned UV must name the uploaded texel actually captured beneath the press.
  `sh out/tmp/m25/stages.sh textured` ran the forward perspective, pixel-art, outlined
  orthographic and rebuilt consumers: **four consumers × four frames byte-identical**,
  all pixel checks passed. The first full gate repeated those checks on the winner-only
  source; no hash or golden was adopted.
- **The old picking oracle:** after migrating its seven scalar queries, `sh
  scripts/oracle.sh check tests/oracle/ray3d.cases` exits 0: **24 cases**, 20 agreements
  and four declared divergences. The real-Heaps snapshot is unchanged. Receipt:
  `out/tmp/m29/rayOracleCorrected.log`.
- **Final reviewed gate:** `sh scripts/gate3d.sh` is **GREEN with three loud skips** on
  source tree `f9733309ea5c1cfdb238bbc71c227526a86f2f8f`, committed as `1623c03`:
  **240 PASS lines**, **1157/1157 tests**, **85 abort programs + 98 cases**, **72
  baseline hashes** (none adopted), oracle **75 agreements / 11 declared divergences**,
  no array copy on the picking path including `interpolateUv`, and no frame-state growth
  over 300 bench frames or the 310-frame churn. Android arm64 is **3,774,392 B**.
  The skips remain the two exact-held Forward/Anchor configurations (not correctness
  acceptance) and the unrun GLES3 device lane. BUILD `4573591e` was read before and after.
  Receipt: `out/tmp/m29/gate3dFinal.log`.
- **Web boundary:** this milestone did not rerun the known Yoga provider link failure or
  claim a successful web gate. The dependency's web acceptance remains required before land.

The first full gate was red on two session-owned fixture/consumer oversights, described
in REVIEWS-3D "M29", not on renderer output. Native D3D11 readback does not establish
device coverage; the Yoga web-provider blocker is separate from this CPU feature.

The M29 receipts above precede the target-owner cutover. Its current rebased implementation
is `4ce6f8f`; the later joint gate belongs to M28, not a rewrite of those historical receipts.

### M28 as built

Heaps `Pass.enableLights` / `Output.setupShaders` at `b9aa6dcbb` decides whether light
shaders enter a pass at all. three.js `MeshBasicMaterial` at `d4ea9b9` is the unlit
diffuse-colour/texture precedent. The fixed-program implementation uses the existing
registration, `ProgramMap`, shader-description reflection and material-owned uniform
range; no new GPU-door API or resource kind.

`src/void3d/shader3d.glsl` `unlitTexturedVs` / `unlitTexturedFs` supply the core program;
the pixel-art file has its own pair. Vertex, material and texel RGB are decoded separately,
multiplied in linear space and encoded back, with alpha multiplied separately. No light
block is declared, so the existing reflection binds none. The program preserves authored
bytes under white vertex/material colour regardless of the scene's lighting.

The material uses the same slot and ownership as existing material/billboard data, with
the existing parameter vector followed by an RGBA colour vector. `gpu3d.ms`
`UNLIT_MATERIAL_UNIFORM_LENGTH` and `UNLIT_MATERIAL_COLOR` name that ABI;
`renderer.blockFits` refuses a missing or old-sized block before drawing. The unlit
program does not interpret a colour channel as a toon-ramp level.

**Model cost and preset limit** (superseded: the model block is gone, see "Every mesh draw
reads an instance row"). The core declares only a model matrix: 16 floats.
`draw/drawItem.ms` `drawItem` uses the actual reflected length, so it does not compute a normal
inverse or upload its second matrix for that program. **MRT32 still needs the normal**:
the pixel-art twin writes the preset's normal/depth attachment and retains the 32-float
model/normal block. That is a stated cost limit, not an unfinished optimization or a new
mechanism. Its vertex output must match the unlit fragment interface; reusing the lit
vertex stage failed SHDC on the unmatched world-position output, so a dedicated stage
keeps only what the MRT fragment reads.

**Observed native consumer**, BUILD `4573591e`, shared Windows D3D11 workstation:
`tests/integration/unlitFrame.ms` draws an authored-texture unlit quad, a vertex/material
tinted alpha-blended unlit quad and a lit comparison quad. Sun power changes between
zero and one. Full RGBA regions of the two unlit quads stay byte-identical; sampled RGB
checks the independent linear product and alpha-compositing effect within one byte;
the lit quad darkens. The two actual renderers each complete frames 1, 6, 11 and 16.
Substituting the old lit program for the first quad fails at the authored texel in each
binary. The initial API check was red on five absent enum-member diagnostics before
implementation; the targeted suite is 1157/1157 (two incidental map-copy/count tests
removed, two reflected-ABI/material-refusal cases added), and the relational stage
reports zero failures/skips. No baseline was adopted.

**Final joint proof.** Source `e80a077`, tree `3827c399d0b47cc161c4e10b07b2f85f675a0d20`,
is rebased over void2d's target-owner `3d03020`. The measured full-gate tree
`80d0c640a9524c7873c1a776036fb1065ab2728b` differs only by wrapping one 102-column
assignment: every functional stage passed, **253 PASS lines**, **1157/1157 tests**,
**85 abort programs + 98 cases**, **72 hashes** with none adopted, oracle **75/11**,
allocation clean, 300-frame bench and 310-frame churn flat, Android **3,849,512 B**.
Both registration orders and both reversed-range failure controls pass. Three known
skips remain exact-held Forward/Anchor and the unrun device lane.

The raw `out/tmp/m28/gate3dFinal.log` says **GATE FAILED**, solely the column-width
check, not GATE GREEN. After the whitespace-only wrap, the actual `run_style` reports
**PASS on 31 paths** (`styleOnly.log`). This acceptance follows the target-owner slice's
same bounded whitespace-only protocol; no new heavy native run is substituted or claimed.
The earlier `gate3d.log` is the one with the incidental fixed-id registration failure,
corrected to actual disjoint registry ranges and held by wrong-order controls.

**Evidence limits.** The consumer compares RGBA across lighting changes, not a separately
specified framebuffer alpha value; the RGB blend proves alpha's compositing effect.
It does not directly read back the MRT normal/depth values or exercise a new unlit-only
context loss. Existing cache/context-generation ownership is unchanged. Premultiplied
target input remains M27's boundary; emissive maps, unlit fog and device/web runtime
coverage are not claimed here. Six-target SHDC generation is compilation, not execution.


### M31 as built

**The old path, measured first.** `out/tmp/m31/removeAddLoss.ms` made a mesh node
under a group, bound a two-frame `ObjectAnimation` to it, and then did what a host
without a move must do: `remove` and `addMeshNode` under the new parent. The run
printed `removed=1 pinsAfterRemove=0`, `sameNode=false`, and `syncPose` answered
`StaleTarget` before its own stop (`removeAddLoss.log`, exit 2147483648). That is
the red the row named: the move released the node's sole mesh pin and orphaned the
animation's target.

**Detached is a parent state, not a node kind.** The four factories (`addGroup`,
`addMeshNode`, `addLightNode`, `addCameraNode`) widen `parent` to `NodeId3D | null`;
old callers compile unchanged. A detached node lives in its scene's tables with its
payload, pins and camera binding: it syncs, draws, lights and picks nothing because
every walk starts at the root. `worldOf` answers `SceneError.DetachedNode`; an
active camera mount that is detached answers `CameraError.DetachedCameraNode`. Both
are refusals with a reason, not silent fallbacks. `addGltfNodes` keeps its container
parameter — it returns a count, not a node id, so the container is where the caller
chooses attachment.

**`attach` and `insertBefore` are one validated move.** `placeNode` checks scene
openness, parent/node ownership and liveness, refuses the root, walks the
destination's ancestors for a cycle, and — for `insertBefore` — that `before` is live
and a child of the same parent; only then does it unlink and re-link. There is no
index clamp; every refusal names the operation. Same-parent `insertBefore(node,
node)` is a no-op after validation. `attach` appends; the `before` search runs after
unlinking, so a forward move needs no adjusted index (r3f `reconciler.tsx:270`
splices the same way). Local pose, id, pins, animation targets, camera binding and
pick ownership all survive: the move writes topology, a `PosChanged` flag and — when
it lands under a detached parent — cleared world matrices for the subtree. The moved
node's world is recomputed in the same `syncWorld` pass; no later local write is
needed. Three's world-preserving `attach` is deliberately not taken; Heaps keeps
local (`Object.hx:547-558`), and so does void, the divergence named in the row.

**Closing owns every row the scene issued.** `closeScene` now collects all live,
non-retired, non-free slot indices — root reachability is no longer the boundary —
compacts them in the preallocated scene stack, checks their pins as `remove` does,
and releases them. A never-attached forest, a subtree created detached and dropped,
and the camera-mount binding all release; `remove` on a detached subtree frees it
without touching another detached owner's pins. After `closeScene`, an emptied
context closes.

**Consumer defect, not library.** The first consumer run stopped bare (exit 132,
empty log): it released a uniform range `addMaterial` had adopted, was answered
`Owned`, and trapped unnamed. The caller release is deleted and every consumer
refusal now names operation and error; see REVIEWS-3D "M31". No GPU resource,
program or pipeline changed in this row.

**Final acceptance.** Source `32f0f9c`, tree
`016722a76b96a565ba7bbd467f367b8048a14db5`, binary/support BUILD `4573591e`,
native D3D11, one native job on the shared Windows workstation. The full gate is
**GREEN**: **1176/1176 tests**, **295 PASS / 0 FAIL / 3 unchanged known skips** in
1695.44 s; **85 abort programs + 129 cases**, **74 manifest hashes** with none
adopted; oracle **75/11**. Both reparent consumers passed eight full-RGBA
moved-versus-built-in-place pairs, the skip-move control failed at the moved pose
and the skip-order control at the equal-depth pixel; sixteen never-attached owner
close cycles and terminal closes ran per consumer. The allocation stage holds every
new move/close body to no array copy or string build. Bench/churn held flat;
Android arm64 built at **3,861,536 B**. The three skips remain the held
Forward/Anchor fingerprints and the unrun GLES3 device lane; web is recorded NOT
RUN for the Yoga provider. Receipt: `out/tmp/m31/gate3dFinal.log`.
### M30 as built

**Reference correction.** Heaps' `CameraController.syncCamera` at `b9aa6dcbb`, lines
227–241, derives spherical position/target/FOV; it does not synchronize its Object
world matrix. Its role as a graph controller over the separate scene camera remains
the shape reused here. Orientation comes from `Camera.makeCameraMatrix`, lines
346–354: normalized forward and up-derived right. Three's `Camera.js:116–126` at
`d4ea9b9` excludes world scale. Void keeps its already-decided Y-up right-handed,
row-vector frame, not Heaps' default frame.

`src/void3d/camera.ms` `Camera3D.fromWorld` and `src/void3d/scene/cameras.ms` `cameraOf`
are the implementation pointers. The factory replaces request pose, preserving the
projection/depth request. Back and up determine the view: bound each world axis
before crossing, normalize back and right, reconstruct up, and discard scale.
Thus sheared/reflected inputs are interpreted by those two directions, not by
the first row's handedness.

**Numerical refusal, not axis repair.** The scale-free squared-sine test reuses
the existing `math3d.ms` `EPSILON = 1e-10`: cross² ≤ epsilon × up² × back²
is `BadWorldPose`, including zero axes. This corresponds to a separation around
`1e-5` radians near parallel, independent of parent scale. The cross is taken
before either bounded axis is normalized, so normalization rounding cannot
manufacture a direction from an identical/proportional pair. Two square roots
suffice; no redundant normalization of wanted-up and no residual-amplifying
`unitAxis` remains.

The relative gate alone did not make float32 cross products accurate enough:
UP `(0.37002,0.63,1)` / BACK `(0.37,0.63,1)` passed construction but failed
view resolution as `BadOrientation`. `camera.ms` `preciseCross` uses local
float64 products/subtractions, as Heaps' `Vector.hx:9–11,48–50` uses Haxe
Float, then returns float32 components. Global Vec3 arithmetic and the epsilon
are unchanged. The measured counterexample now resolves the analytic right
axis; UP `(0.370005,0.63,1)` stays refused on the other side of the gate.

Heaps `Vector.hx:65–75` normalizes with `hxd.Math.EPSILON2 = 1e-20`
(`hxd/Math.hx:7`) before Camera's zero-length fallback (`Camera.hx:355–359`).
Void's existing float32 math uses `1e-10` instead; the camera carries that
degeneracy gate into scale exclusion and **refuses rather than inventing the
fallback axis**. Actual identical/proportional and `1e-6`-separated rows were
accepted before the correction; afterward they are refused, while `1e-2`
separation yields the expected orthonormal view. That intermediate suite passed
1167/1167; the final precision correction and full acceptance below pass 1168/1168.

Keep a value camera rather than a second GPU owner. A Group side binding reuses
scene identity and world synchronization without adding a NodeKind. Removal releases
the binding; active selection remains stale until the caller explicitly clears it,
so a removed mount cannot silently return yesterday's matrix or the fallback view.
The old yaw/pitch path is unchanged when orientation is null. Nonzero yaw/pitch
beside a full orientation is refused, rather than silently ignoring later writes.

**Rejected changes.** A `CameraBasis?` struct field is deliberately refused by
`recompiler/docs/LANG.md:603`; this is not a compiler defect. An explicit nullable
field omitted from an old literal was measured as null by installed BUILD `4573591e`
(observed output: `NULLABLE_STRUCT_PASS omitted=null present=1,2`).
Fifteen unnecessary caller-literal changes were reverted. Reciprocal axis scaling
failed on finite `1e-40`: the view was refused, 1162 tests passed and one failed.
Component division before normalization fixes that overflow and also handles `1e30`;
the corrected suite passed 1163/1163 before the review's extra safety pins.

**No invented preset restriction.** Eight full-RGBA rig/manual pose pairs matched
on native D3D11 in each of forward and pixel-art, including rolled snapped
orthographic poses. A dropped-roll control differs at frame 3 in both consumers.
Snapping is already in camera right/up axes; roll does not make that grid undefined.
Those targeted captures preceded the final subnormal fix; final-revision evidence
belongs to REVIEWS-3D's M30 acceptance, not to these earlier receipts.

**Final acceptance.** Source `971ee3d`, tree
`2695dea414b06791eb0e71fce3e6672901be566e`, over committed target-owner
`3d03020`; binary/support BUILD `4573591e`, checked before/after, native D3D11
on the shared Windows workstation. `sh scripts/gate3d.sh` is **GREEN**:
**1168 tests**, **268 PASS / 0 FAIL / 3 unchanged known skips** in 591.83 s;
**85 abort programs + 108 cases**, **72 manifest hashes**, none adopted;
oracle **75/11**, all allocation paths clean including the camera binding,
bounded-axis and precise-cross functions. Eight full-RGBA rig/manual pairs
match in each preset, and both lost-roll controls fail at the intended pair.
Accepted standing captures remain byte-identical; Forward/Anchor stay exact
held fingerprints, not accepted as correct.

Bench and churn hold flat; Android arm64 builds at **3,861,440 B**.
Bench CPU was **0.086862 ms/frame**, one shared-machine sample on the existing
old-camera bench path, not a cameraOf performance comparison. No GPU resource
or new context-loss obligation is introduced. The rig's own context-loss path,
web and GLES3 execution are not claimed. Full receipt:
`out/tmp/m30/gate3dFinal.log`; the first red and successive numerical proofs
are accounted for in REVIEWS-3D "M30".

### 0.3.0 baseline: literal promotion control

On BUILD `4573591e`, the unmodified example's float32 evaluation differs from M26's receipt
on BUILD `5791eadd`. The cause is intended for eight capture configurations: recompiler
`5c2dc30e` makes a literal beside a float32 operand float32 (LANG.md "Type Promotion Rules").
The control keeps the compiler, shaders and library fixed and widens only fourteen inspected
sites in a generated copy of `src/examples/campfireScene.ms`: the log yaw; stone x/z margins;
grass x/z jitter, size and tint; blade root, height and lean; flame sway, half-width, centre and
spread. Each expression narrows at its old final store or argument boundary.

All four frames return to the old committed hashes for `campfireCapture`, `Direct`, `Rebuild`,
`Spin`, `Particles`, `ParticlesRebuild`, `GreyDirect` and `GreyCpu`. Against those hash-validated
reference frames, the current float32 example differs in exactly **4 pixels per frame**, with
**PAE 257/65535 = 1/255** (one 8-bit level), in every one of those configurations.
Only their **20 unique hashes** (`before`, `m3direct`, `m6spin`, `m11particles`,
`m12greydirect`, four frames each) are adopted. The permanent example is not widened to emulate
old output. Fresh controls remove the executable first, disable the global object cache, and
require build and run exit 0 before trusting capture output.

**Forward and Anchor remain open**, with their original hashes unchanged. The fourteen-site
control, its four-site extension for fire offset/flicker, and an additional transient widening
control for projection/normalisation/quaternion/animation/particle-colour expressions do not
return their old hashes. `forwardRenderer`, the billboard anchor writer and shader-block
writers have no literal arithmetic to widen; the relevant path diff from `7f014ff` to
`582e539` is empty apart from the particle byte-scale cast at its final store. No permanent
library widening was kept. A compiler cause for these two remains unproven.

Receipts on the same D3D11 box and compiler: `out/tmp/sceneTarget/literalControl.json`,
`flickerControl.json`, `libraryWidth.patch` and `libraryControl.json`; controlled capture PPMs
are in `out/tmp/sceneTarget/controls/`. The unresolved configurations are now held by
`tests/PENDING3D.md` rows `capture-m14forward` and `capture-m16anchor`, not adopted as correct.
Their M26 hashes remain the accepted baselines. Four exact current 0.3.0 fingerprints per
configuration are enforced separately: unknown bytes fail, and a return to any old hash fails
`row stale: remove it`. Matching the held bytes is a loud SKIP. No tolerance against missing
old images is invented; the measured two-pixel control delta was not an old-baseline bound.
The protocol controls exercise acceptance, changed bytes, stale old hashes and malformed rows.
Yoga's web linker gap remains the migration's external land blocker.


**Still missing after M26.**
- The converted programs have run on D3D11 only; GLES3 and a device have not run them (the
  standing device gap, `tests/device/README.md`).
- The curve's constants live in four places (above); the gate parses `LUMA_*` from source and
  could parse these the same way.
- void2d's private pair in `gradient.ms` (1/2.4) coexists with this one by layering, not by
  agreement; unifying them is void2d's to do and will move its goldens.
- Tonemapping, exposure, sRGB texture formats at the door, an sRGB swapchain, mipmaps and
  anisotropy stay out, as the row records; alpha as a material's is the next row.

### Android lifecycle (V6), alongside from M3

- The shell already renders one engine at a time through one shared EGL context (`VoidRenderer.show/hide`), so preview and live never draw concurrently; the preview uses `PixelArtSettings.preview()`.
- **Context loss, done in M3 without a device.** A view's present checks `eglSwapBuffers` (`bridgeAndroid.c` `voidPlatformSurfacePresent`); on `EGL_CONTEXT_LOST` the next frame calls `sg_shutdown`, destroys every view's surface and the context, makes new ones on the same windows (or pbuffers), runs `sg_setup` again and bumps a generation (today the door's `doorContextGeneration`, after `bridge.c` `voidRestoreContextIfLost`). `voidEmbedLoseContext()` forces the same path, to exercise it on a device. After `sg_setup` sokol hands out ids from fresh pools, so an old handle can name a new object: the renderer **drops** its handles without destroying them (`RenderTarget.forgotten`, `forgetGpu`, `forgetPipelines`) and rebuilds targets, sampler, screen triangle, pipelines and the palette LUT from CPU data on the frame that sees the new generation.
- **Meshes, done in M5.** A mesh added through `addMeshData` keeps its vertex and index arrays in `DrawContext.meshData`, and the core's `beginFrame` re-uploads every mesh whose `GpuMesh.generation` is older than the current context. The campfire's lit geometry is one such mesh. Since M17 a freed or re-uploaded mesh's buffers are doomed with the generation they were made in, and `beginFrame` drops those of an older context instead of destroying them.
- **Still missing:** void2d's own resources, and any of this on a device. The campfire's billboards and generated textures now rebuild from kept CPU copies (M7 as built) — that path is simulated on D3D11 by destroy-and-remake, since `contextGeneration()` never changes there; on GLES3 only the mesh half of the rebuild has ever run for real.
- `EGL_DEPTH_SIZE` is 0 unless the app calls `setScreenDepth(true)`: the scene renders offscreen with its own depth attachment, and the swapchain only receives the blit, so a screen depth is paid for only by an app that calls `drawDepthToScreen`.
- Frame pacing (30 / ~10 / on demand) is the host's call; `needsFrame` says whether the next frame would differ from the last (M3 as built).

### M27 as built

**The old path, measured first.** Heaps samples a `Target`-flagged texture like any other
(`h3d/mat/Texture.hx:257`, `:282`; `h3d/mat/Data.hx:82`), and a void2d target stores
gamma-encoded premultiplied RGBA8. Read as straight, the half-red texel (128, 0, 0, 128)
decodes to linear **0.2158605** where the boundary's answer is **1.0**
(`src/test/textureCheck.ms`, printed by the test). Under identity light the error cancels
(decode then encode is the identity), so the red needs a light below one: at an ambient
of linear 0.05 the old `LitTextured` over the raw target view draws red **27** where the
boundary draws **32** (`out/tmp/m27/red/real.*.log`, both presets).

**The asset is the draw context's, the target stays its owner's.** `draw/textures.ms`
`addTargetTexture(context, target, filter, wrap, alpha)` claims a slot in the same
`TextureId` space as M22's uploads. The slot keeps a reference to the `RenderTarget` owner
(`textureTargets`), its sampler and its declared `TextureAlpha`; the view is read off
`target.asTexture()` at every bind (`viewAt`). A resize that remakes the image keeps the id
drawing with no rebind call: `RenderTarget.generation` names the GPU context, so the slot
keys on the owner, never a saved raw id. Holds and pins are M22's: a material pins the slot,
freeing the slot drops the owner reference. A target of an older context draws nothing until
its owner resizes it, the refused-upload rule (`textureReady`); `rebuildTextures` refreshes
only the slot's sampler. Close is the owner's terminal act (M25, door closure C), so a bind
through a closed owner stops by name instead of refusing the close. No target state is
copied into void3d.

**The boundary rule, declared twice and checked twice.** The producer declares what it
stores on the texture (`TextureAlpha`), the material declares what it samples through its
program. Four programs — `LitTexturedPremultiplied`, `UnlitTexturedPremultiplied` and their
pixel-art twins — reuse the straight vertex stages and change only the fragment ends:
`straightTexel` unpremultiplies in the stored encoding (`a == 0` gives zero), the straight
math runs unchanged, and the output RGB is multiplied by the final alpha (vertex × material ×
texel). three's order (`RenderOutputNode.js:115-137`), with re-premultiplication at
fragment output, never in the blend factors or the stored bytes. `addMaterial` refuses a
premultiplied texture under a straight program (`PremultipliedTexture`), the reverse
(`StraightTexture`), and a premultiplied program whose pass is not ONE, ONE_MINUS_SRC_ALPHA
for colour and alpha (`StraightBlend`, i.e. `BlendMode.AlphaAdd`). `drawItem` checks again
against the program the renderer actually draws, because a material's fields and a preset's
map can change after add; a mismatch stops by name. three and Bevy key the same choice as a
material shader variant (`premultipliedAlpha`, `AlphaMode::Premultiplied`); void3d's variant
key is its fixed program, so this is M14/M28's mechanism, not a uniform flag a later write
could flip.

**Lifetime rules a caller must know.** The view is read at bind, the target's own liveness
checks run there (`asTexture`), and a stale target is never compared with the open pass: an
older context's attachment id may name an object of the new one (`buryDoomed`). A slot whose
sampler is refused on a new context stays dark and retries at the next context change, as an
uploaded slot does. `needsFrame()` does not see a target being redrawn: the caller that redraws
a sampled target calls `markChanged` (item 1's rule, scheduling stays the caller's). The raw
`texture0` path takes a view id and none of these checks; it stays the presets' escape hatch.

**Capacity, not a new mechanism.** Seventeen programs no longer fit `ProgramMap`'s sixteen
4-bit entries. The map now packs 5-bit entries in two words, twelve programs each, and stops
by name on a program beyond 24.

**Feedback, door side.** Sampling a target inside the pass that renders into it is undefined:
measured with the check removed, debug sokol panics with
`VALIDATE_ABND_TEXTURE_BINDING_VS_COLOR_ATTACHMENT` and a release build draws on, silently
wrong (`out/tmp/m27/red/noFeedback*.log`). void2d's target passes begin through `door.c`
`doorBeginColorPass`, not `target.ms`, so the check lives in the door: it records the open
offscreen pass's attachment views on both begin paths and clears them at `endPass`
(`doorPassAttachesView`, `RenderTarget.isAttachedToOpenPass`, comparing the attachment view,
never the sampled one). `textureReady` stops by name before sokol. Written by void3d under
the coordinator's handover with the human's word, recorded in `VOID2D.md` door closure.

**Native consumer**, `tests/integration/targetTexture.ms`, D3D11, both presets: a void2d
`Scene2D` draws a half-alpha red rect into the left half of a transparent 64×32 target; an
unlit and a lit premultiplied quad sample it through one `TextureId`, each over an opaque
backdrop behind its right half. Five stages: identity light (both quads red exactly **128**,
G = B = 0, over black; the zero-alpha half leaves the backdrop byte-exact), low ambient (lit
within one byte of the computed 32, unlit still 128), a resize to 96×48 (same id, new image,
redrawn, still 128), a simulated lost context (the target quads draw nothing, backdrop
intact), the owner's resize after it (128 again); the target's pins and holds are unchanged
throughout, and teardown releases the slot with the caller's hold as the last. Both open-pass
paths report the target's attachment and `endPass` clears it. Controls in each preset: the
straight-read control fails at stage 1 (27 vs 32); dropping output re-premultiplication draws
**255** and fails (`red/noOutputPremultiply.forward.log`); a closed owner, a program swapped to straight
after add and the preset's own scene target sampled in its scene pass each stop by name.
Headless: the arithmetic above, both refusals of `addTargetTexture`, the blend refusal, the
24-program map in identity and reversed order, and the premultiplied twins' block lengths.

**MRT under blending, carried.** `door.c` applies one blend state to every colour attachment,
so in the pixel-art scene pass a blended material also blends its normal/depth output, with that
attachment's own alpha (`depth01`) as the coverage. That predates M27 and holds for every
blended pixel-art material; the premultiplied twins write `(n·0.5+0.5)·depth01` so that, under
ONE, ONE_MINUS_SRC_ALPHA, they produce exactly the straight twins' result rather than a new,
saturating one. No capture checks attachment 1 under a blended material. M32 closes it with
Heaps' pass order and drops the weighting (M32 as built).

**Final acceptance.** Replayed onto the combined tip `cab05eb` (void2d `ec4da0d`, M28–M31,
the span-rule migration), BUILD `5c4246fb` (v0.3.2), unchanged before and after the run, one
announced native job on the shared Windows D3D11 workstation. `gate.sh` GREEN: 1181/1181,
golden green, 8 known skips. `gate3d.sh` GREEN: **303 PASS / 0 FAIL / 3 known skips**,
**1186/1186 tests**, **216 abort PASS lines** (two new programs: `programMapAlphaMismatch`,
`targetTextureClosedOwner`), **72 manifest hashes, none adopted** — every standing capture
byte-identical, including the textured and unlit ones whose straight programs now share the
`litTexturedShade` / `unlitTexturedShade` blocks with their premultiplied twins — oracle
75/11, allocation clean with the new bind path listed, bench and churn flat, Android arm64
**3,859,800 B** (the four programs' six-backend shaders). The RED-before probes were re-run on
`5c4246fb` (`out/tmp/m27/red/`); receipts `out/tmp/m27/final/`. The three skips are the held
Forward/Anchor fingerprints and the unrun GLES3 lane; web is NOT RUN for the Yoga provider.

**Not in this row.** Drawing a `Scene2D` into the target is void2d's item 1; mipmaps;
MASK/BLEND as a material's alpha; a premultiplied *uploaded* texture (`TextureData` stays
straight); sRGB-format attachments. The consumer simulates context loss by generation writes,
not a device loss, and reads no MRT normal/depth value. Web/device runs are not claimed.


### M32 as built

**Defect.** `door.c` gives every colour attachment the material's blend, so in the pixel-art
scene pass a blended material also blended the normal/depth attachment the outline and fog
read. `tests/integration/mrtBlend.ms` copies the normal target to the screen and reads it back:
on the single-pass tree the backdrop is `0x7F7FFFFF` and the normal under an Alpha quad
`0xB17FCDFF` (`out/tmp/m32/red.log`).

**Fix: Heaps' pass order, not a door policy.** `pixelArtRenderer.ms` `drawScene` draws
`Phase.Opaque` into the MRT pass (`SCENE_LAYOUT`), then, when culling left any alpha or additive
item, a second pass over colour 0 and depth alone (`TRANSLUCENT_LAYOUT`, both `LoadAction.Load`)
for `Phase.Alpha` back to front and `Phase.Additive`: fwd.Renderer's default, alpha and additive
outputs, with the normal target playing Heaps' separate normal pass that translucent objects do
not join. The core exposes the lists one at a time (`renderer/passes.ms` `drawPhase`, Heaps'
`renderPass(output, get(name))`, and `phaseCount`); `drawPassLists` is the three in order and the
forward preset is unchanged. Pipelines are keyed on the layout, so the translucent pass builds
its own one-attachment pipelines from the same programs.

**Depth is stored on request.** sokol discards a depth attachment at the end of its pass unless
the pass stores it; Metal and WebGPU honour the discard, while D3D11, desktop GL and GLES3
offscreen keep the contents, which is why no capture here could see it. `DepthAttachment` now
carries a `StoreAction` (`asDepth(load, clear, store)`, `DOOR_PASS_DEPTH_STORE`), sokol's own
per-attachment field in the door's `LoadAction` idiom. The pixel-art preset sets it each frame:
the opaque pass stores when a translucent pass follows or the post pass samples the depth
attachment (`DepthSource.DepthTexture`, which before this sampled a discarded depth on Metal and
WebGPU), the translucent pass only for the latter, and both discard otherwise. The forward
preset and the tests pass `DontCare`, today's behaviour. Colour attachments keep sokol's
default (store) and have no field until a pass needs to discard one.

**Refused combinations.** The opaque list still writes the normal attachment, so a material in
`Phase.Opaque` whose `RenderState.blends()` (door.c's `blend.enabled` rule) refuses the
pixel-art frame with `PixelArtError.BlendedOpaque` before anything changes, as `RampLevels`
does. With `DepthSource.DepthTexture` and the post pass on, a translucent material that writes
depth refuses it with `TranslucentDepthWrite`: it would move the depth the outline and fog read
without moving the normal, where Heaps' depth map comes from a pass translucent objects do not
join. The phase stays the material's choice, as Heaps' pass name is (a constructor deriving it
from `BlendMode`, `set_blendMode`'s shape, is not in this row); nothing in the repo used either
combination, and the forward preset accepts both. The premultiplied twins' normal is no longer
weighted by `depth01`: that only matched a blended normal attachment, which nothing reaches
now, so all scene programs write `n * 0.5 + 0.5`.

**Acceptance.** `mrtBlend.ms` (gate stage `mrt-blend`): an Alpha, a premultiplied AlphaAdd and
an Add column over an opaque backdrop. Two frames read the normal target: the backdrop is
`0x7F7FFFFF` and so is the normal under each quad. Two frames read the colour target: each quad
changes the colour under it, and an Alpha quad behind the backdrop stays hidden. RED on the
single-pass scene (above); the control with the translucent pass's depth `Clear` fails at
"depth was not kept" (`out/tmp/m32/clear.log`). The probe cannot see the store action: every
backend here keeps an offscreen depth. No standing capture runs the preset with translucent
items and the post pass on, so the visible effect (outline and fog under glass) rests on the
probe's read of the normal target. Headless: `blends()` for every `BlendMode`, both refusals,
`closed.drawPhase` and `closed.phaseCount` among the abort cases; the allocation stage lists
the new frame-path functions.

**Final acceptance.** On `1a3f0dd`, BUILD `5c4246fb` (v0.3.2) unchanged before and after, one
announced native job on the shared Windows D3D11 workstation: `gate.sh` GREEN 1189/1189 + 299 +
318, golden 82/82, 8 known skips (run on `3909dd5`; the one later commit touches only an abort
test `gate.sh` does not read); `gate3d.sh` GREEN **306 PASS / 0 FAIL / 3 known skips**,
1189/1189 tests, 218 abort PASS lines, 72 manifest hashes none adopted (every standing capture
byte-identical), oracle 75/11, Android arm64 3,401,520 B. The first `gate3d.sh` on `3909dd5`
was red only on `doorShortPassDescriptor`, whose expected message still counted ten pass
words. Receipts `out/tmp/m32/`. Web NOT RUN for the Yoga provider.

**Open.** The scene programs still write `fragNormal` at location 1 in the translucent pass,
where the pipeline has one attachment. D3D11 and GL drop it; Metal and WebGPU are not measured
and web cannot run here, and neither has run the store action. `colorMask` is one value for
every attachment of a pipeline.

### M33 as built

**A material's kind.** `material.ms` `MaterialKind` is Heaps' `DefaultKind` without Hidden (a
node that draws nothing is removed instead): Opaque, Alpha, AlphaKill, Add, SoftAdd.
`Material.ofKind(program, kind)` derives the pass, the list and, for AlphaKill, the program:
`passFor(kind, base)` sets blend and depth write on every kind as `set_blendMode` does (None and
Alpha write depth, the additive modes do not) and keeps the base's culling, depth test and
colour mask; `phaseFor(kind)` picks the list as `refreshProps` does. `Material.plain` stays for
presets and for anything a kind does not name.

**Cutout programs, not a discard everywhere.** Heaps compiles `killAlpha` as a constant of its
Texture shader (`h3d/shader/Texture.hx`), so only cutting materials carry a discard; a discard
in a shader can switch off early depth and hidden-surface removal on tile-based GPUs. void3d
does the same with twins, as M27 did for premultiplied input: `LitCutout`,
`LitTexturedCutout`, `UnlitTexturedCutout` and their pixel-art twins (23 programs, under the
map's 24) are the uncut programs plus `if (fragColor.a < material.w) discard;`. The lit
shading moved into a `litShade` block both share. `cutsAlpha(program)` names the class, the
program map refuses to draw a cutout as a whole program or back (`stopOnCutMismatch`), and
`cutoutOf(program)` is what AlphaKill draws: the twin, or a stop by name, including for the
billboard and particle programs, which already cut at a fixed alpha and whose blocks hold
colour where a material block holds the threshold.

**The threshold is a material value.** Float 3 of the lit and unlit material blocks
(`MATERIAL_ALPHA_KILL`, `material.w`), where Heaps keeps `killAlphaThreshold`, Bevy
`alpha_cutoff` and glTF `alphaCutoff`: per material. `alphaKillFor(kind)` is the value a kind
starts from (0.5, Heaps' `defaultKillAlphaThreshold` and glTF's default); the caller writes it
into the block like any other uniform. A cutout program whose block has no positive threshold
is refused by `addMaterial` (`MaterialError.NoAlphaKill`), so the kind and its threshold cannot
part. The cut compares the final alpha (vertex × texel × material colour), as glTF and Bevy
do; Heaps compares the texel's alpha alone, so a Heaps-style sprite fading through vertex alpha
is cut here once it falls below the threshold.

**glTF alpha modes.** `gltf/materials.ms` reads `alphaMode` into its own `GltfAlphaMode` (the decoder
links no renderer; `gltfScene.ms` maps OPAQUE, MASK and BLEND to Opaque, AlphaKill and Alpha;
anything else is `Unsupported`) and `alphaCutoff` under MASK (default 0.5, negative or
non-finite `OutOfRange`, 0 an Opaque material since it cuts nothing). Alpha now reaches the
program, as the M23 notes asked: under MASK and BLEND the vertex alpha is `baseColorFactor`'s,
and a texture keeps its own under every mode; OPAQUE and MASK write alpha 1 in the program
(`MATERIAL_SOLID`).
`COLOR_0` stays VEC3. `addGltfAssets` takes culling, depth test and colour mask from the
setup's pass and blend and depth write from the kind, draws MASK with the cutout twin, writes
the cutoff, and refuses a setup whose block sets the alpha-kill float (`BadSetup`), as it does
for the double-sided flag: both come from the document.

**Final acceptance.** On `276afa0`, BUILD `5c4246fb` (v0.3.2) unchanged before and after, one
announced native job on the shared Windows D3D11 workstation: `gate.sh` GREEN, golden 82/82, 8
known skips; `gate3d.sh` GREEN **310 PASS / 0 FAIL / 3 known skips**, 1195/1195 tests, 221
abort PASS lines, 72 manifest hashes none adopted (every standing capture byte-identical),
`gltf-cpu` and `alpha-kill` green, oracle 75/11, Android arm64 3,439,872 B (six more programs on
six backends). The first `gate3d.sh` on `1910cf0` was red on `gltf-cpu` (the decoder imported
`material.ms` and linked sokol; it now has `GltfAlphaMode`) and on one 108-column expect line.
Receipts `out/tmp/m33/`. Web NOT RUN for the Yoga provider.

**Kept from the defect pass.** The program table holds 23 of the map's 24 entries; every
feature so far has been a full twin (premultiplied, cutout), so a premultiplied cutout cannot be
named and stops in `cutoutOf`. The next variant needs a feature axis on the program table, a
new mechanism of its own, raised when a row needs it.

**Carried to M34.** Alpha writes depth, as Heaps' does; Godot's transparent materials do not,
and URG orders its overlapping cards by priority instead. One glTF setup pass serves every
material of a document, so a document mixing OPAQUE and BLEND cannot turn depth write off for
BLEND alone, and under `DepthSource.DepthTexture` the pixel-art preset refuses its BLEND
materials (`TranslucentDepthWrite`). The sort-layer row decides the per-kind override.

**Acceptance.** `tests/integration/alphaKill.ms` (gate stage `alpha-kill`), in both presets:
an unlit textured, a lit textured and a lit vertex-alpha column, each with a quarter-alpha
half and a three-quarter half, kind AlphaKill, in front of an opaque backdrop drawn after
them. The quarter-alpha halves show the backdrop (so a cut pixel wrote no depth, or the
backdrop would have lost the depth test to it), the three-quarter halves draw, the unlit one
unblended white. The control, the same scene with kind Opaque, draws the quarter-alpha halves
and fails in both presets. Headless: the kind table against Heaps', `passFor` over a blended
base, the cutout twins' class, layout and blocks in both maps, the `NoAlphaKill` refusal,
the glTF modes and cutoff with their refusals and the cutout program they choose, texture and
factor alpha kept under MASK and BLEND, the factor's ignored under OPAQUE, a texture shared by
both loaded once; aborts `programMapCutMismatch`, `kindWithoutCutout` and `kindOnBillboard` (`kindOnParticle` since a billboard cuts by its key, follow-up stack row 3). Not drawn: a glTF MASK file end to end (its
material is pinned headless), the pixel-art normal target under a cut pixel (a discard drops
every output).

### M34 as built

**A sort layer.** `Material.layer` is Heaps' `Pass.layer` (`h3d/mat/Pass.hx:51`), 0 by
default. Every pass list draws lower layers first: `passList.ms` keeps each collected item's
layer beside its index (compacted with it by `filterFrustum`), `sortByMaterial` orders the opaque
list by layer, render order, pipeline, texture, then material, mesh and range, and `sortByLayer`
orders the additive and decal lists by layer and keeps item order inside a layer (the first key of
Heaps' `SortByMaterial`, `h3d/pass/SortByMaterial.hx:24`),
and `sortBackToFront` orders the alpha list by layer, then far to near, as `depthSort` does
(`h3d/scene/Renderer.hx:114-125`). Every sort is a stable merge of positions; the layer
storage grows only with the item count. A URG-style `render_priority` maps to the layer.

**Alpha's depth write stays Heaps'.** M33 carried the question: Heaps' Alpha writes depth
(`set_blendMode`) and so does three.js (`depthWrite` stays true on a transparent material);
Bevy's Blend and Godot's default `depth_draw_opaque` do not. The kind keeps Heaps' default. A
material that must not write depth overrides its own pass, as the probe below does
(`{ ...Material.ofKind(p, MaterialKind.Alpha), pass: base.pass.withDepth(false, ...) }`): that
is every port of a Godot transparent material, every translucent drawn under the pixel-art
preset's `DepthSource.DepthTexture` (refused otherwise, `TranslucentDepthWrite`), and any
far translucent a layer must draw over a nearer one — a layer orders drawing, it cannot beat a
depth test. No new API: the pass is already the material's. A glTF document still gets one
setup pass for all its materials.

**Not a layer: URG's `sorting_offset`.** Godot's per-node `sorting_offset` biases the depth an
item sorts by, in world units, and URG's scripts rewrite it at runtime for every card in a hand
(about 80 uses, against 4 non-zero `render_priority`). A per-material layer cannot carry it
without one material per card per position. The general mechanism under it is a per-object
render order (three.js `renderOrder`, Unity `sortingOrder`, Unreal's sort priority), which
Heaps does not have: a **NEW MECHANISM**, row M43, not built here. Godot's world-unit bias
itself is not ported; a hand of cards maps to an order.

**Acceptance.** `tests/integration/sortLayer.ms` (gate stage `sort-layer`), in both presets: two
coplanar opaque quads, the second in layer -1, show the second (it draws first and keeps the
equal depth); a near red and a far green half-alpha quad, the far one in layer 1 and neither
writing depth, show green over red. The control, every layer 0, shows the first opaque quad and
red over green, and fails on both halves (the gate requires both messages). Headless
(`frustumCheck.ms`): the three lists ordered by layer, the alpha list with its layer-1 item the
farthest (depth alone would draw it first), a culled item's layer compacted away.

### M35a as built

**A key, not twins.** `src/void3d/gpu3d.ms` / `ProgramKey` follows Heaps' constant bits
(`b9aa6dcb`, `hxsl/Shader.hx` / `updateConstantsFinal`, lines 72–111) and Bevy's
`MeshPipelineKey` specialization (`157e1ce6`, `bevy_pbr/src/render/mesh.rs:3093,3388`).
The shady study selected this before shadow receive: another shader axis adds a key bit,
not another enum twin and map entry. `drawnIn` carries a material's features into either
preset; screen materials keep their complete key. M14's `programMap.ms` is removed.
The public construction and admission rules live in `gpu3d.ms` and `material.ms`.

**Declared offline.** Heaps and Bevy compile when a key first appears; sokol-shdc compiles
before the app runs. `src/void3d/programKeys.txt` therefore declares only the shipped set:
the same 23 keys, in the same door order. Premultiplied + cutout is nameable but not declared
until a consumer needs it; `addMaterial` refuses it with `UndeclaredProgram`, and a direct
door lookup stops naming the key. No `src/gpu` change: the door id remains the pipeline key.
`scripts/regen-shaders.sh` writes `programModules.ms` and `programTableData.ms` from the same
rows and refuses rows that disagree on a layout's attribute slots or a shared block's size and
slot (`tools/irPrograms.ms` `agree`); its `--check` covers both files. A row whose stages never
read its declared feature is refused rather than compiling a plain shader under that key.

It also prints every stage of `programStages.ms` as IR text into `programStageTexts.ms`, which the web
arms, an app material family and a frame without record maps link their programs from, so the build
of an app lowers no stage of void3d. A stage edited without `regen-shaders.sh` therefore draws the old
shader on every backend, WebGPU included; `--check`, the gate's `shaders`, names the stale file.

**A native build holds only the registered rows.** Web and CPU builds make a program while
running and hold all of them; a native build holds a row's shaders only if the code registers it,
so that what ships is what the source can draw (camp's arm64 `.so`: 58.9 MB with every row, 6.7 MB
with its own, tree of `4d7d5a64e`). A row nobody registered stops at its first draw and names
itself. The maker of a key registers its rows, and most makers do it for the author
(`Material.plain` and `ofKind`, every pass and effect, `addGltfAssets`, Neon's `createMaterial`
and `useGltf`). An author registers when they build a key themselves (`Material.keyed`, a `with*`
on a key, a feature or a skin on a `plain`/`ofKind` material), with `registerStockRows` by name or
`registerStockGroup` by program, preset and features (`src/void3d/stockRows.ms`; names are the
first column of `programKeys.txt`). Registration is a runtime call on the thread that draws, made
before the first draw; `scripts/regen-shaders.sh` writes the per-row files in
`src/void3d/stockStages/` that it reads.

**SPIR-V, GLSL ES and DXBC stages are stored compressed** (`scripts/pack-stages.sh`,
`src/shader/packedStage.ms`): a zstd frame a stage, unpacked when the row's module is first made.
Metal stays as printed: an installed app would shrink 1 to 3% and its download grow. A frame a
stage, not one for several rows: eight rows in a frame are 3.4 MB of DXBC against 8.7 a stage each,
but the frame is fixed by `regen-shaders.sh` and would bring rows an app did not register. The
hash in a file's name is of the stage as printed and a packed file is kept while that hash is, so
the zstd of the host that regenerates does not change the tree. `-d:voidRawShaders` embeds the
stages unpacked; the build then unpacks them itself and is much slower, not hung: a check of the
textured lit rows went from 5 s to 67 s.

**One source per base and preset.** The shader sources use sokol-shdc's `--defines` and
`--module`, not a separate shader language. A per-key input includes only its two stages:
sokol-shdc otherwise embeds every stage it receives. The earlier stage-source comparison
recorded 252 of 276 sources byte-identical to the old twins; the other 24 are premultiplied
fragment sources where SPIRV-Cross reads the written output instead of a temporary.
The native captures below, not that textual comparison, hold the unchanged pixels.

**Acceptance, 2026-10-07.** On commit `021f525`, code tree
`2146496d998ee74d168435c2cb1f8574e1a549a7`, Windows D3D11, BUILD `244ef48c` unchanged
before/after, `MSC_NO_GLOBAL_CACHE=1`, both gates ran serially:
- `sh scripts/gate.sh`: GREEN, 82/82 golden, 0 failures, 8 known skips.
- `sh scripts/gate3d.sh`: GREEN, 312 PASS / 0 FAIL / 3 known skips; 1197 tests,
  72 baseline hashes, none adopted; accepted capture frames stayed byte-identical.
- `programKeyCheck.ms`: all 64 combinations of the eight bases, two presets and two feature
  flags pack distinctly into the 128-slot key space; 23 are declared with their base's layout.
  Both presets preserve features, reject screen keys, and check the blocks.
  An undeclared material is refused. Aborts `keyWithoutPremultiplied` and `keyUndeclared`
  stop with the key named.
- Allocation guard covers the key's frame-path helpers; no array copy or string builder
  in the guarded paths. No frame-state growth over 300 frames; 310-frame churn stays flat.
  Android arm64 `libVoidAndroid.so`: 3,454,016 bytes (build only).

The three 3D skips remain two held captures (`capture-m14forward`, `capture-m16anchor`)
and no GLES3 device. Web is NOT RUN pending Yoga's emcc provider. Recompiler work overlapped,
so timings are not quiet-box evidence. The first two runs were red only on obsolete
allocation-guard targets and two overlong imports; `docs/REVIEWS-3D.md` records the fixes.

### M35 as built

**A directional shadow map.** `dirShadowMap.ms` / `DirShadowMap` ports Heaps `b9aa6dcb`
`h3d/pass/DirShadowMap.hx` as `DefaultShadowMap` runs it: Dynamic mode, `autoShrink`,
`SAMPLING_NONE`, a `Depth32` target of the caller's size. `calcShadowBounds` (`:53`) is
`shadowBounds`: the visible casters' box in light space, cut to the camera's frustum across the
light and on its far side, keeping the casters' near side, then widened by 1%. A flat caster
facing the light gets a minimum depth extent so the projection stays finite; no caster in view
leaves the map cleared to the far plane, which shades nothing. `draw` (`:300`) culls the casters
to the light's frustum and draws their depth in a depth-only pass; the light camera and the
direction come from the frame's own camera and light blocks, so a frame takes no new input.

**Where it plugs in.** `attachShadow(renderer, map)` on the core (null detaches it), then each
preset draws `drawShadowPass` after `beginFrame` and before its scene pass, as fwd.Renderer
draws its `shadow` pass first. `beginFrame` refuses a caster whose material has no shadow
output (`ProgramNotCast`, also in `ForwardError` and `PixelArtError`). The map binds to the
receivers as an hxsl global does (Heaps' `shadow.map`): `SceneTexture` at view slot 4 and sampler
slot 2, past a material's, and the shadow block at uniform slot 5 among the scene globals.
`gpu3d.h` grew to five views and three samplers.

**Casting is a preset, receiving a key bit.** M35a's key carries both: `Preset.Shadow` is the
depth h3d.pass.Shadows writes (`castIn`: cut where the material cuts, premultiplied input and
receiving dropped, since depth has no colour), drawn with the "shadow" Pass's state (Heaps'
defaults with the main pass's culling, `refreshProps`). `shadowed` darkens the directional light
of a lit program; `drawnIn` drops it in a frame with no map, as DirShadow's `enable` constant
compiles the sampling away. Fourteen keys are declared: six casters (Lit, LitTextured,
UnlitTextured, each whole and cut) and eight receivers (Lit and LitTextured, whole and cut, in
both presets); 37 in all. Premultiplied receivers are nameable and undeclared.

**What darkens.** Heaps' forward `Shadow` shader tints the whole pixel by an ESM factor; its pbr
`DefaultForward` multiplies each shadowed light's contribution (`c *= evaluateDirShadow(l)`).
void3d's lit programs keep ambient and the directional term apart, so the pbr placement is
taken: only the directional term is multiplied, by `mix(1, lit, opacity)`. The opacity is
Godot's `shadow_opacity` (URG uses 0.8); 1 removes the light. Point lights and billboards do
not receive. The bias is Heaps' 0.01 in map depth, scaled into the depth the backend stores.

**Per backend.** The world-to-map matrix folds in the NDC-to-texel mapping and the stored depth:
rows top-down and depth zero-to-one, as every backend has them since 2026-12-24. The map is read with `texelFetch` through an `unfilterable_float`
image and a `nonfiltering` sampler, the depth-texture path M3 measured for GLES3; the GLSL ES
output keeps `highp` on the shadow sampler and block. Only the D3D11 path ran.

**Material defaults.** `Material.ofKind` follows `Material.create`'s default props
(`shadows: true`, `h3d/mat/Material.hx:255`): a program with a shadow output casts, a lit one
receives; Billboard and Particle neither (`particles3D`). `Material.plain` and `keyed` stay off,
as `new Material` is. `withShadows(cast, receive)` is the setters' pair; `ShadowCasting.Only`
is Godot's and Unity's shadows-only mode, left out of the colour lists by `collect`.

**A GPU door fix.** sokol defaults a pipeline's `color_count` to 1 unless `colors[0]` is
`SG_PIXELFORMAT_NONE` (`_sg_pipeline_desc_defaults`), so the first depth-only pass failed
`VALIDATE_APIP_COLORATTACHMENTS_COUNT`. `door.c` now says NONE when a layout has no colour.

**Not built.** PCF and ESM sampling, cascades, static and mixed modes, a shadow colour, a
per-node off switch (a material-level one covers URG), and a receive bias by slope. A large
caster box spends Heaps' constant bias over its whole depth range, so a tall scene peter-pans.

**Acceptance, 2026-10-07.** Over `b278254`, Windows D3D11, BUILD `244ef48c` unchanged
before and after, `MSC_NO_GLOBAL_CACHE=1`, the two gates serially: `gate3d.sh` GREEN, 318 PASS /
0 FAIL / 3 known skips (the two held captures, no GLES3 device), 1205 tests, 72 baseline hashes
none adopted, so every accepted capture is byte-identical with no map attached; `gate.sh` GREEN,
golden 82/82, 8 known skips (`src/gpu/door.c` is shared with void2d). Android arm64
`libVoidAndroid.so` 3,626,208 bytes (build only, fourteen more programs on six backends).
- `tests/integration/dirShadow.ms` (stage `dir-shadow`), in both presets: a white ground and a
  red caster 1 above it, the sun toward (1, 2, 0). Under the caster the ground reads 0x4C4C4C,
  the ambient alone; the open ground 0xFBFBFB, so the ground casting onto itself shows no acne.
  Cast off and receive off leave the ground under the caster equal to the open ground;
  shadow-only keeps the shadow and leaves the caster undrawn; opacity 0.5 reads 0xBFBFBF. The
  control, the same scene with no map attached, fails on the missing shadow.
- Headless (`dirShadowCheck.ms`, `programKeyCheck.ms`): every key of the three presets and three
  flags packs into 512 slots, 37 declared; receivers drawn shadowed only with a map and declare
  the shadow block, view and sampler past a material's; casters keep their layout, read the
  material block only when cut, and refuse Billboard and Particle; the material defaults; the
  light basis; `shadowBounds` cut, kept near side, empty cases and the flat-caster extent; the
  owned blocks and the `ProgramNotCast` refusal before anything is written. Aborts
  (`shadowCases.ms`): a foreign or closed map, closing twice, an unlit receiver.
- The allocation guard covers the shadow path (`drawShadows`, `castsAll`, `shadowBounds`,
  `casterBounds`, `drawShadowPass`, `collectCasters`, `castIn`, `drawItemWith` and their helpers);
  the bench and the 310-frame churn stay flat.

GLES3 and web are NOT RUN: the GL row order and stored-depth mapping are reasoned from sokol's
backends, not measured. The first gate run was red on two items the change made: the bindings
abort still expected 9 words, and five lines over 100 columns.

### M36 as built

**Three key bits, not three programs.** M35a's key takes `uvTransform`, `backTexture` and
`dissolve` (`gpu3d.ms`, bits 9–11, 4096 slots) on `LitTextured` and `UnlitTextured`; another
program stops by name. Heaps adds a shader to the pass (`Pass.addShader`, `h3d/mat/Pass.hx:174`)
and hxsl links it; sokol-shdc programs cannot link, so each bit is a `#ifdef` in the textured
fragment stages of both presets and 26 declared keys: each feature alone and all three together,
for both programs in both presets, the lit ones also shadowed, and the two dissolving casters
(63 keys in all). Two features without the third, and any moving key that is also cut or
premultiplied, are nameable and undeclared until a consumer needs them (M35a): `addMaterial`
refuses them with `UndeclaredProgram`.

**One block for whichever features a key has.** A moving key reads its program's block followed
by 24 floats (`MOVING_*` in `gpu3d.ms`, `movingMaterialParams` and `movingUnlitMaterialParams`
in `shader3dBlocks.glsl`), so a material still brings one block and `blockFits` is unchanged.
`movingDefaults(key)` gives the block with both UV transforms the identity and an unlit key's
colour white; the caller writes its values over it, as it writes the alpha-kill threshold.

**UV transform: Bevy's shape, Heaps' scroll.** Heaps' `UVDelta` scales and offsets
(`calculatedUV * uvScale + uvDelta`) and `UVScroll` adds `uvSpeed * global.time`. The matrix is
Bevy's `StandardMaterial.uv_transform`, an `Affine2` (a 2×2 matrix by columns and a translation),
which also rotates; the scroll is added after it. Heaps applies both in the vertex stage; here
they run in the fragment stage, where the material block already is (a sokol uniform block
belongs to one stage). The result is the same, since perspective-correct interpolation commutes
with an affine map. A rotation over time is not built: a caller rewrites the matrix.

**Frame time: Heaps' `RenderContext.time`.** The core owns a frame block (slot 6, a scene global
beside the camera, light and shadow blocks). Each `beginFrame` adds `elapsedTime` to `time`, as
`RenderContext.start` does, and writes it into the block; `setElapsedTime` is
`Scene.setElapsedTime`. Both are float64 like Haxe's `Float` and narrowed to float32 only in the
block: in float32 at 1/60 s a step rounds by about 0.7% after an hour and stops advancing after
about three days. Void keeps no clock, so the elapsed time is 0 until the caller sets it.
`needsFrame` asks for a frame while time passes and the last frame drew a material whose scroll is
not zero; a scroll written later, as any block write, needs `markChanged`. Not built: Bevy wraps `globals.time` at an hour to keep the shader's `speed * time`
precise; Heaps does not, and void3d follows Heaps until a consumer runs that long (an opt-in wrap is in "Carried follow-ups, as built").

**Back texture: Godot's `FRONT_FACING`.** Heaps has no texture chosen by facing, only
`FlipBackFaceNormal`. A back face reads `backTexture` at view slot 1 through its own affine
transform (no scroll), with the base texture's sampler, so the back texture's own filter and wrap are not used; Godot's card mirrors u for its back
(`1.0 - uv.x`), which here is a matrix of -1 and an offset of 1. Both texels are read and one is
kept: WGSL refuses a sample under non-uniform control flow, and `gl_FrontFacing` is not uniform.

**Dissolve: Heaps' alpha map, Godot's edge.** Heaps' `AlphaMap` multiplies the alpha by a map's
channel, and `KillAlpha` discards below a threshold. Here the noise's red channel, read on the
mesh's own UV (`AlphaMap`'s `useSourceUVs`), is compared with the threshold directly, before
shading, so a dissolved pixel costs no lighting, and the material's own alpha is left to its
kind. Above the threshold, a band of the edge width takes the edge colour mixed by its alpha
while the threshold is above 0, the guard Godot's card shader has; the colour is gamma-encoded
and unlit, written after shading and before a cutout and the premultiply. The band is a hard
step where Godot's card uses `smoothstep`. A caster keeps the dissolve (`castIn`), so the shadow
loses what the colour loses; a cut that moves its UV is refused as not cast rather than cut at
the wrong texel.

**Back and noise textures are context textures.** `Material.backTexture` and
`Material.dissolveTexture` are `TextureId`s beside `texture`, as Bevy's `StandardMaterial` names
each map by handle. `addMaterial` checks each by role as it checked the base texture (sampled by
the key, not also a raw view, live in the context, and for the back texture the key's alpha),
pins it, and `releaseMaterial` lets it go (headless tests cover the refusals; the pin counts
of a released moving material need live textures and are not asserted); `bindItem` binds each at its slot, so `rebuildTextures`
brings them back after a context loss. `materialTextures` keeps three per material.

**Acceptance, 2026-10-07.** On commit `40f4a5d`, code tree
`18c72e752cda1d42cc5ab0caf76ccc0b607eb197` over void2d's `88c8c4d`, Windows D3D11, BUILD
`4757fd37` unchanged before, between and after, `MSC_NO_GLOBAL_CACHE=1`, the two gates serially:
`gate3d.sh` GREEN, 321 PASS / 0 FAIL / 3 known skips (the two held captures, no GLES3 device),
1211 tests, 75 oracle cases agreeing with real Heaps and 11 declared divergences, 72 baseline
hashes none adopted, so every accepted capture is byte-identical with no moving material
attached; `gate.sh` GREEN, golden 82/82, 8 known skips. Android arm64 `libVoidAndroid.so`
3,326,704 bytes, 299,504 fewer than M35's, not attributed (the tree also carries void2d's
`88c8c4d`).
- `tests/integration/movingMaterial.ms` (stage `moving-material`), in both presets, six quads:
  an affine map onto one texel, a scroll that swaps two texels at 1 s and back at 2 s with the
  time 0.25 s a frame, a mirrored back texture on a quad facing away beside the front texture on
  one facing the camera, an unlit dissolve with its edge band and a lit one without. The
  featureless control fails on all six.
- `tests/integration/dirShadow.ms` case `Dissolve` (stage `dir-shadow`), both presets: the ground
  under the caster's dissolved half reads 0xFBFBFB, under its kept half 0x4C4C4C; the control
  with the dissolve off shades both.

GLES3 and web are NOT RUN.

The review sent the first cut back (`docs/REVIEWS-3D.md`): a gate line ending in a literal `\r`,
time in float32, and the back and noise textures as raw views a context loss would not rebuild.

### M37 as built

**Two key bits on `LitTextured`, after M36's.** `emissive` (bit 12) and `normalMap` (bit 13)
raise the key to 14 bits, 16384 slots; an unlit program stops by name, its colour being all
emitted already, and every other program stops as before. 13 keys are declared (76 in all):
each feature alone and both together, plain and shadowed, in both presets, and the normal-mapped
caster. A map key that also moves, cuts or premultiplies is nameable and undeclared until a
consumer needs it (M35a).

**Emission: three.js's and Bevy's shape.** Heaps' base `Material` has no emission; its
`PbrMaterial` has a scalar. three.js `d4ea9b9` starts the outgoing light at the emissive colour
(`meshphong.glsl.js:94`), multiplies it by the decoded `emissiveMap` (`emissivemap_fragment`),
and adds it after lighting; Bevy's `StandardMaterial.emissive` and `emissive_texture` do the
same. An emissive key's block ends in one vec4 (`EMISSIVE_COLOR`, gamma-encoded like every
colour input, and `EMISSIVE_STRENGTH`, the factor in linear light that three.js calls
`emissiveIntensity` and glTF `KHR_materials_emissive_strength`); `emissiveBase(key)` places it
after the moving floats a key has, though no moving emissive key, nor its block, exists yet. The map is required where three.js and Bevy make it optional, so one
program covers both: a colour alone takes a 1x1 white map (Heaps' `Texture.fromColor`,
`h3d/mat/Texture.hx:416`). The emitted light is added to the shaded
colour after it has been gamma-encoded, by decoding it again (`emittedOver`); the round trip
costs float error, not a byte.

**Normal map: Heaps' shader, glTF's tangent.** `h3d.shader.NormalMap` reads the map at the
surface's UV, unpacks `texel * 2 - 1`, and builds the frame from the vertex tangent; its sign
comes from the tangent's length, which Heaps' own `Polygon.addTangents` always normalises to
1. The tangent here is glTF's `TANGENT`, a vec4 whose w is the sign of the bitangent
`cross(normal, tangent)`, as three.js reads it (`normal_vertex.glsl.js:9`). A flipped back face
turns the whole frame with the normal (three.js `normal_fragment_begin`, `tbn *= faceDirection`).
The tangent is model-transformed (`transformedTangent` in three.js), not by the normal matrix.
The map's green runs toward the image's top: v grows downward, so the bitangent is the
position's derivative along -v, glTF's convention, and the same geometric frame as Heaps'
`n.cross(tanX) * -w` in its own handedness. The shader takes only w's sign, so a triangle whose
corners disagree on it cannot interpolate w through 0. A node with a mirroring scale turns the
bitangent with it, as in three.js: nothing here corrects the frame for a negative determinant.

**Tangents: a layout and a builder.** A normal-mapped key reads `LitTexturedTangent`, the
textured layout followed by the tangent (16 floats, `LIT_TEXTURED_TANGENT_VERTEX_STRIDE`); its
caster keeps the layout, so `castIn` keeps `normalMap` and drops `emissive`. `addTangents(mesh)`
is `Polygon.addTangents`' place in the build: after the textured vertices, once, closing the
mesh to more vertices (`TangentsAdded`). Its sum is Lengyel's per-vertex tangent and bitangent
over the triangles, Gram-Schmidt against the normal, w from the bitangent's side; a mirrored UV
island gets w -1. (Superseded by "MikkTSpace tangents, as built".) Not MikkTSpace, which glTF and Bevy ask for when a file has no tangents: the
two agree on a flat or uniformly mapped surface and may differ across a seam a vertex shares.

**Both maps are context textures by role.** `Material.emissiveTexture` and `normalTexture` are
roles 3 and 4 beside M36's, at view slots 3 and 5 (past the shadow map's 4), read with the
base texture's sampler as the back texture is; the normal map is data, so its alpha is not
held to the program's. `texturesFit` now walks the roles rather than naming each slot, and a
view past the material's raw ones can only be bound by a role. The bindings grew to six views.

**Acceptance, 2026-10-07.** Code tree of `f3e930d` over void2d's `5739f58`, Windows D3D11, BUILD
`4757fd37` unchanged before, between and after, `MSC_NO_GLOBAL_CACHE=1`, the two gates serially:
`gate.sh` GREEN, golden 83/83, 8 known skips; `gate3d.sh` 323 PASS / 3 known skips (the two held
captures, no GLES3 device) and one FAIL, the allocation stage naming `renderer:slotBound`, which
the review's `texturesFit` rewrite removed. `0f40e84` and `28d8922` change only the allocation
stage's name lists (the second stale name, `material:namesTexture`, became the role lookups);
gate3d's prepare and allocation stages were then rerun alone, GREEN, and every other stage's
result carries over. 1232 tests, 75 oracle cases agreeing with real Heaps and 11 declared
divergences, 72 baseline hashes none adopted; Android arm64 `libVoidAndroid.so` 3,434,776 bytes
(build only).
- `tests/integration/mapMaterial.ms` (stage `map-material`), both presets: a black quad emits
  its red and green halves, an orange emission at half strength reads its linear-half bytes, and
  four quads under one sun from (1, -0.5, 1.2) take the greys their mapped normals predict, the
  mirrored island turning its tangent and keeping its bitangent. The featureless control fails
  on all six; its flat grey is 0xDEDEDE where the light was (1, 1, 1.5), as predicted.

GLES3 and web are NOT RUN.

### M38 as built

**References.** Heaps `h3d/parts` at the pinned checkout owns the emitter's shape. Where Heaps has no answer, Godot 4.5's `ParticleProcessMaterial` settles it, read from source: `godotengine/godot` tag `4.5-stable` (`876b290332ec`), sparse clone at `~/projects/godot`, `scene/resources/particle_process_material.cpp` (the generated process shader) and `servers/rendering/renderer_rd/shaders/particles.glsl` / `particles_copy.glsl`. URG is a Godot 4.5 project and its scenes use these shapes, damping and turbulence. Below, `cpp:N` is that file's line.

**What M11 already had, measured first.** Sphere, cone, disc and line shapes, `size`, `colors` and `alpha` over life, `gravity` and the three-axis `force` stood, from Heaps `Emitter.hx:106-145` (shapes), `:198` (`size`), `:216-251` (colour keys, light, alpha) and `:189-197` (force, gravity, position). What it lacked: the point, box and ring shapes, damping, turbulence, a view-depth order, and `VPoly`. Heaps has none of the first five (`Data.Shape` is `SLine`, `SSphere`, `SCone`, `SDisc`, `SCustom`, `Data.hx:20-26`; `State` has no drag or noise, `Data.hx:70-129`); Heaps leaves them to `SCustom` (`Emitter.hx:146`) and the `update` hook (`Data.hx:126`), neither ported (a closure per particle). So Godot is the reference for each, and **no item here is a NEW MECHANISM without a reference**. Existing shapes and their random-draw order are untouched; every new field defaults to a no-op, and the M11 tests pass unchanged.

**Godot's velocity model against this emitter's, which decides three items.** Godot keeps one `VELOCITY` (initial velocity, plus accelerations and gravity as `VELOCITY += force * DELTA`) and a per-frame `controlled_displacement` (its direction, radial and orbit curves, recomputed every frame and never stored); the particle moves by `controlled_displacement + VELOCITY` (cpp:990, 1055, 1068). Heaps' model maps onto it: `direction * speed(life)` is the controlled displacement, and the `force` accumulator (`fx/fy/fz`, `Emitter.hx:187-191`) is Godot's `VELOCITY` once `initialSpeed` (below) seeds it. Damping acts on `VELOCITY`, turbulence on both.

- **Point** is `{}`: the origin, no random drawn (cpp:642-644). Godot's shape gives no direction (its velocity comes from the `direction` parameter); here, as in Heaps, a shape gives one, and a point's is +Y.
- **Box** is `extents: ValueXYZ`, **half-widths**, `pos = (rand * 2 - 1, rand * 2 - 1, rand * 2 - 1) * extents`, x then y then z (cpp:659-661); a test holds it to the same xorshift stream draw for draw. Direction is +Y. **Real divergence:** `emitFromShell` on a box picks a face by its area and a point on it. Godot has no shell mode on its box (it has a separate sphere-surface shape); the flag is Heaps' (`Emitter.hx:113,118,129,138`) and this is how it reads on a box. Tested on two seeds against the area weights.
- **Ring** is Godot's `emission_ring_*` (cpp:668-695), draw for draw: `radius`, `inner`, `height` along `axis` (the Godot default is +Z; set it to +Y for a ground ring), `coneAngle` in degrees (90 is a cylinder). The radius is area-uniform, `sqrt(u * (R² - r²) + r²)`, and narrowed along the height by `top_radius = max(R - tan(90 - cone) * height, 0)` with Godot's skew. Direction is the unit vector from the axis to the point (Godot's ring gives none). Tests hold: the area-uniform mean of r² (2.5 against 2.33 for a linear radius; a linear radius turns that test red), the height range, the cone's bound per height, and a tilted axis. **Real divergences:** `emitFromShell` is ignored on a ring (Godot's has no shell); Godot's `pi` is the literal 3.14159, the exact value is used here (the angle range is 1.3e-5 rad longer); `emission_shape_offset` and `_scale` are not ported.
- **Initial speed is a NEW MECHANISM against Heaps, backed by Godot.** `EmitterState.initialSpeed` is a `ParticleValue` drawn once at spawn, as `life` is, and seeds the velocity accumulator (`force`) as `direction * initialSpeed`; Godot's is `initial_linear_velocity_min/max` (cpp:204-205, 576, 893: `VELOCITY = direction * mix(min, max, rand)`). Heaps has none, its particle moves by `direction * speed(life)` only (`Emitter.hx:193-195`). The reason is URG: its emitters are Godot's, and Godot's damping and turbulence act on this velocity (below). It adds a field, one draw at spawn when the value is random, and one seed of `force`; what it can regress is M11's path, which it does not: it defaults to 0, a zero speed leaves `force` at zero, and a test holds a 54-particle run to the instances (a sum and four floats, to the bit) measured before the field existed. Heaps' `speed` curve stays Heaps' displacement, the analogue of Godot's `controlled_displacement`.
- **Damping** is Godot's linear form (cpp:993-1011): the speed falls by `damping * dt` per frame along its own direction and clamps to a stop. It is a `ParticleValue` on the particle's life (Godot: `damping_min`/`max`, drawn once per particle at spawn, times `damping_curve`, cpp:568, 849-850). It acts on the velocity accumulator, which now holds Godot's `VELOCITY`: the initial speed, the forces and gravity. A test holds an initial speed of 3 under damping 2 to a linear fall and a stop at 1.5 s, where it stays. The speed curve is Godot's `controlled_displacement`, which Godot does not damp either (cpp:1055). An earlier cut used `exp(-damping * dt)`; it was not Godot's and is gone. `damping_as_friction` (cpp:996-1001) is not ported.
- **Turbulence** is Godot's curl noise (cpp:405-481), transcribed in `src/void3d/particleNoise.ms`: the 4D gradient `grad` with its hash, the quintic-faded 16-corner `noise`, three decorrelated samples a fixed step along w (`noise_3x`), the normalized curl by central differences with step `0.001 + contrast` (`curl_3d`), and `get_noise_direction` (position times scale, plus time times `noiseSpeed` and `noiseSpeedRandom`, contrast `(strength - 1) * 70`). Its last line (cpp:479, `mix(0.9 * n, n, strength - 9.0)`) only scales the direction by `0.1 * strength` and both uses normalize it again (cpp:1050, 1052), so it is dropped. The noise scale property goes through Godot's remap (`shaderNoiseScale`, cpp:1812-1819). It is procedural, so it needed no texture. The use is cpp:1032-1053: the force accumulator is turned toward the noise direction, `mix(v, n * |v| * (1 + (1 - influence) * 0.2), influence)`, and so is the speed-curve displacement, with `influence` clamped to [0, 1] and 0 on a zero step. The state is Godot's `turbulence_*` with its defaults (cpp:2364-2420): `enabled`, `noiseStrength` 1, `noiseScale` 9, `noiseSpeed` 0, `noiseSpeedRandom` 0.2, `influence` 0.1. `TIME` is `emitter.clock`, the seconds the emitter has run. **Real divergences:** `influence` is one `ParticleValue` on the particle's life where Godot has a min/max pair times a curve; `turbulence_initial_displacement` and the turbulence colour ramp are not ported; a strength of 0 or less is treated as off (Godot's `normalize` of the zero vector it produces gives NaN); the arithmetic is `float32` on the CPU, where Godot's runs on the GPU, so a last-bit difference in the hash is possible and was not measured.
- **Poly** is Heaps' `VPoly` (`Data.hx:193-200`) by Horner, without its `points`, which `eval` never reads.
- **Order** is Heaps' `SortMode` (`Data.hx:65`, default `Back`). `writeInstances` writes `Back` and `Front` and returns `ParticleError.NeedsView` for `Sort` and `InvSort`; `writeSortedInstances(emitter, world, viewProjection, out)` writes all four. The key is Heaps' z over w through the camera matrix (`Particles.hx:164-166`), `Sort` farthest first (`:140-146`), by a stable merge over buffers made at `create`. Godot's key is `dot(sort_direction, position)`, linear along the view direction (`particles_copy.glsl:89`); it orders points in front of the eye as z over w does, and differs only behind the eye, where here a point with no depth counts as farthest. **Divergences:** under `Front` the simulation still steps oldest first (Heaps steps the newest first, `Particles.hx:108-116`, `Emitter.hx:90-96`), so a random draw order differs there; the order is rebuilt on each write instead of kept; equal depths keep emission order where Heaps' comparator (`p1.w < p2.w ? 1 : -1`) leaves them to the merge.

**M38 historical gaps, not current status.** Collision, `Collider`, sub-emitters, `emitTrail` (the row); `SCustom`, `VCustom` and the `update` hook; `ratio`, `rotation` and frame animation (subsequently implemented by `9596ac70`, frame-copy fix `3e4a5048`, as the separate 16-float visual particle program for both presets); soft particles; Godot's `emission_shape_offset`/`_scale`, `damping_as_friction`, initial displacement and the turbulence colour ramp; At M38 no new program or ProgramKey bit was added: those fields acted on the CPU side of the legacy eight instance floats. This describes that checkpoint, not current program/key ownership.

**Particle re-check, afcd22f19.** Existing `particleVisualCheck.ms` is **316/316**; actual
Heaps regeneration plus native `particles3d.cases` check gives **8 agreements + 1 previously
declared per-life random divergence**, unchanged snapshot and SDK. Receipt
`out/m6ParticleVisualRecheckAfcd22f1920261021.*`. The legacy oracle does not newly compare
rotation/frame fields; the dedicated CPU suite exercises them. No new fields, shader, ABI,
GPU run or performance claim was needed for this re-check.

**Allocation.** `scripts/gate3d.sh` holds `writeOrdered`, `sortByDepth`, `depthKey`, `placeOf`, `ringPoint`, `damped`, `bentToward`, `boxPosition`, `boxHalfExtent`, `polynomial` and, from `particleNoise.ms`, `noiseDirection`, `curl3` and `noise4` to no `ArrayCopy`, beside the M11 list. Those lines have NOT run through the gate (the `particle78oise` spelling is the gate's module-name encoding of `particleNoise`, not checked by running it). What was run: a probe entry built with `msc build --emit=c` and the gate's awk over the emitted C found no `ArrayCopy` in those functions, in `particleNoise.ms`'s others, or in `updateEmitter`, `spawn`, `stepParticle` and `writeInstances`. `writeSortedInstances` is not called by the campfire entry the gate builds, so it is not in the list; it is one call to `writeOrdered`. The noise does 288 gradient hashes per turbulent particle per step; no timing was taken.

**Native acceptance, 2026-10-07.** Tree `4707829` (M38 over void2d's `a39a4e6`), Windows D3D11,
BUILD `4137b382` unchanged before, between and after, `MSC_NO_GLOBAL_CACHE=1`, serially: `gate.sh`
GREEN, golden 83/83, 8 known skips; `gate3d.sh` 323 PASS / 3 known skips and one FAIL, style (two
lines over 100 columns); `88e2181` wraps them, and gate3d's style stage rerun alone is GREEN, every
other stage's result carrying over. 1320 tests, 75 oracle cases agreeing with real Heaps and 11
declared divergences (the M11 particle cases among them, so the no-op defaults hold against Heaps),
Android arm64 3,496,720 bytes. The allocation stage passed with the lists below.

**Acceptance on the branch, before the gates.**
- **Tests.** `msc test src/test/particlesCheck.ms`, that file alone: **345 passed**, 317 before. The 28 new are headless: point; box volume and half-width extents; box draw order against the stream; box shell faces weighted by area on two seeds; the ring's area-uniform radius, its cone bound and a tilted axis, and three exact ring points (a narrowing and a widening cone, a tilted and an x axis) against `tests/oracle/godotNoise.js`; Godot's damping, its stop and the untouched speed curve; a random damping drawn once per life; the unchanged no-initial-speed run, the damped initial speed to rest and a random initial speed drawn once per life; the noise direction at four points against `tests/oracle/godotNoise.js`; the noise-scale remap; turbulence on the velocity and on the speed-curve displacement against the same transcription; turbulence at influence 0 and switched off; a poly value and size curve; `Sort`, `InvSort`, a flipped view, equal depths, `Back`, `Front`, the refused write, 200 sorted particles, an `emitLocal` sort; and `Sort`/`InvSort` under the real perspective camera (`camera.ms`) with a particle behind the eye. Mutation controls: a linear ring radius turns the ring test red; dropping the `1 + (1 - influence) * 0.2` factor turns the turbulence test red. `msc check src/examples/campfireScene.ms` passes. `src/test/index.ms` and the other test files were not run.
- **The noise reference is a second transcription, not Godot's output.** `tests/oracle/godotNoise.js` (float32 via `Math.fround`) is written from the shader text; no Godot build ran. It checks the port against an independent reading of the text, not against Godot on a GPU. Retired 2026-12-21 with the noise field's move to FastNoiseLite's integer hash (`src/particles/noise.ms`; ledger `~/metascript/.wt/traces/void-particles/gpu-executor.md` R8-R12); git history holds it.
- **Not run.** `scripts/gate3d.sh`, `scripts/gate.sh`, the Heaps oracle (`tests/oracle/particles3d.cases` was not replayed: M11's behaviour is expected unchanged because every new field defaults to a no-op, argued from the code and the unchanged M11 tests, not measured against Heaps), captures, goldens, the web and Android builds, and any pixel. No example draws a box, a ring, damping, turbulence or a sorted emitter.
- **Merge.** This section sits where M37's will: both go before the audit section, a trivial conflict. M37's files are untouched.

### M40 as built

**Layers are three.js `Layers`, and Heaps has nothing to port.** A node and a camera each own a
32-bit mask (`layers.ms`, `uint32`); layer 0 is the default for both, as in
`Layers.js` `constructor` (`this.mask = 1 | 0`); `set`, `enable`, `disable`, `toggle`, `test`
and `isEnabled` are `layerBit`, `layersEnable`, `layersDisable`, `layersToggle`, `layersTest` and
`layersHas` (`src/core/Layers.js:13-100` at `d4ea9b9`, read from the clone at
`~/projects/three.js`). Heaps has `Object.visible` (`h3d/scene/Object.hx:92`, which hides the
whole subtree: `emitRec` returns at `:871`) and can render a `Scene` into a target
(`Scene.setOutputTarget`, `h3d/scene/Scene.hx:586`), but no per-object mask against a view, so a
second view of one tree cannot show a different set of nodes. three.js fills that gap. A layer
outside 0 to 31 stops by name: three leaves `1 << layer` to JavaScript's shift wrap, and the same
shift in C is undefined.

**Not inherited, as in three.js.** `WebGLRenderer.projectObject` (`:1873-1877`) returns for
`object.visible === false`, which drops the subtree, but a layer mismatch only skips that object:
the `children` loop at `:1981` runs either way. `collect` does the same: `Visible` ends a subtree,
while `Culled` hides only the node's own item or light and its children are still walked, as
Heaps' `emitRec` does (`Object.hx:871, 891-897`); `setInheritCulled` makes `Culled` end the
subtree too, as Heaps' `inheritCulled` does. A node whose own layers miss the camera's emits no
item and its children are still walked, each against its own mask. Each node tests only its own mask. A group's layer
therefore neither hides nor shows what is under it.

**The camera's mask is tested where the draw list is collected.** `scene/drawList.ms` `fillDrawList`
tests `layersTest(node.layers, mask)` before a mesh node emits its item, and `refresh`'s
in-place pass reuses the nodes it kept, so a node off the camera's layers never reaches the renderer: no pass list, no frustum
test, no uniform write. The mask is the active camera node's (`SceneCamera.layers`, set by
`setCameraLayers`), layer 0 when no camera is active or the active one was removed (`cameraOf`
still reports that removal). `Camera3D` is unchanged: it is a value built by literal in
thirty-odd places, and the binding is where the camera already meets the scene. A layer or
camera-mask write, and `setActiveCamera`, set `structureChanged` as `setVisible` does, so the
cached list is rebuilt and the steady path is unchanged and allocates nothing. Every node is on
layer 0 and every camera on layer 0 by default, so a scene that never touches layers draws what
it drew.

**A second camera is a second list and a second preset, with nothing new in the pass system.**
- `collectDrawListFor(scene, cameraNode, items)` and `refreshFor` collect into a list the caller
  owns for any camera node's mask. They walk the tree every call and never clear
  `structureChanged`, which belongs to the scene's own list. The in-place fast path is not
  repeated for a second list.
- `cameraViewOf(scene, cameraNode)` is the placement `cameraOf` gives the active camera, for any
  camera node; `cameraOf` calls it.
- The target and the transparent clear are `ForwardRenderer` as it is: a second preset on the
  same `DrawContext`, made with a background of alpha 0, draws its `prepareFrame` (M18's first
  half) into its own sampled `colorTarget`, cleared to that colour. Its pool must hold two
  presets' blocks (`2 * FORWARD_UNIFORM_LENGTH`; a pool sized for one refuses the second with
  `UniformPoolFull`). The caller then composites as for any sampled target (M27):
  `addTargetTexture(context, second.colorTarget, ..., TextureAlpha.Premultiplied)` once the first
  `prepareFrame` has allocated it, and draws it with a premultiplied textured program
  (`withPremultiplied()` on `LitTextured` or `UnlitTextured`) in a `BlendMode.AlphaAdd` pass,
  `ONE, ONE_MINUS_SRC_ALPHA`, which `addMaterial` requires of those programs, or through void2d.
  The target is premultiplied because `BlendMode.Alpha` writes colour with `SourceAlpha,
  OneMinusSourceAlpha` and alpha with source `One` (`gpu/state.ms:178-182`): over a transparent
  clear a blended pixel stores rgb*a with alpha a. A background of alpha 0 must therefore have
  rgb 0, or the clear itself is not a valid premultiplied pixel.
  `drawToScreen` is not that composite: its `Copy` is opaque, so it would cover the first view;
  `drawOverScreen` is, for a view that covers the whole screen. Order: both `prepareFrame`s, then
  the caller's screen pass.
- three.js renders a second camera by calling `render` again over the same canvas with
  `autoClear` off; here the second view is a target the caller composites, which the roadmap row
  asks for and Bevy's second camera with its own target does too.

**Pick follows the ray's mask, not the camera's.** `Raycaster` has its own `layers`
(`src/core/Raycaster.js:69`) and `intersect` tests `object.layers.test(raycaster.layers)`
(`:246`); `setFromCamera` (`:119`) copies the camera's pose and nothing of its layers. So
`pickNearestOn(scene, ray, layers)` takes the mask, and a caller who wants the camera's passes
`cameraLayersOf`. `pickNearest` is `pickNearestOn` with layer 0, the default `Raycaster.layers`,
so a node on layer 1 only is not hit by a plain pick, as in three.js. As in `intersect`, a miss
skips only that node. `Visible` still ends the subtree, as it did.

**Particles.** A particle emitter is a drawn mesh whose instances the caller writes, so it
reaches the list as a mesh node and its node's layers decide whether a camera draws all of it;
there is no per-particle layer.

**Lights are layer-filtered per node, as three.js does.** `projectObject` tests `object.layers
against camera.layers` before it pushes a light (`WebGLRenderer.js:1877-1898`; the lights are
then read at `:1414`, `:1432`). `collectLightsFor(scene, mask, out)` tests each light node's own
mask and still walks its children, so a mismatched light neither counts toward the one
directional or the four point slots nor hides lights under it; `collectLights` passes the active
camera's mask. A layer-1 directional beside a layer-0 one is no `TooManyDirectionalLights` for
either camera alone, and a fifth point light on another layer is no `TooManyPointLights`. A
second view's light block is the caller's: `collectLightsFor(scene,
cameraLayersOf(scene, second), block)`, not the active camera's block reused.

**`setLayers` on a camera node is the node's own mask.** What the camera draws is
`setCameraLayers`; a camera node is also a node, and `setLayers` on it decides whether other
cameras draw it, which draws nothing.

**Deliberately not done.**
- Layer tests on the shadow casters, which are any item of the list the shadow pass is given, and
  on  anything of a pixel-art preset beyond its item list and light block.
- A composite helper, blending in `Copy`, and clear-colour changes after the first prepare (the
  clear is baked into the attachments when the target is made or resized).
- Headless proof that `addMaterial` accepts the composite texture itself: a target slot needs a
  GPU-allocated target, so only the premultiplied program and pass are tested headlessly.
- Layers in the abort corpus (`tests/aborts3d`): the out-of-range layer stop is not under the
  gate's abort protocol.
- The in-place fast path for a second list.

**Acceptance, limited to what ran.** Headless only, on `msc` v0.3.2, BUILD `4757fd37`, from the
worktree, one test file at a time: `layersCheck.ms` 18 tests (masks, node layers and defaults,
camera mask and the draw list, non-inheritance, `Visible` against a layer, refresh's steady path
and layer change, a second list beside the first, `cameraViewOf`, two forward presets on one
context, the pool refusal, per-node light filtering in three cases, the camera node's own mask,
the premultiplied composite material and its straight-blend refusal), `pickCheck.ms` 30 (two new),
`scene3dCheck.ms` unchanged; `msc check`
of `src/test/index.ms` and `campfireScene.ms` clean. `gate3d.sh`, `gate.sh`, captures, goldens,
GPU windows, Android and the web build have NOT run, so no pixel of a second view or of a
composite is evidenced, and neither is `prepareFrame` of a second preset in one frame on a
device. The roadmap row is not flipped.

**Native acceptance, 2026-10-08, landed with the stack.** M40, M43, M39 and M41 were stacked in
that order on void2d's `96bb763` and gated as one tree, `db6c3ac`, Windows D3D11, BUILD `99a851d7`
unchanged before, between and after, `MSC_NO_GLOBAL_CACHE=1`, serially: `gate3d.sh` GREEN, 329
PASS / 3 known skips (the two held captures, no GLES3 device), 1395 tests, 75 oracle cases
agreeing with real Heaps and 11 declared divergences; `gate.sh` GREEN, golden 83/83, 8 known
skips. A first run of the same stack, voided by an msc resync mid-run, found three defects fixed
before this one: `collectLights` and `pickNearest` stopping under their inner names (`5ac265e`),
and the world-label straight control rewriting the label's material in place (`db6c3ac`). Its
stages: `layersCheck.ms` in the tests; the layer filter and the second view are exercised by the
M44 sample, not by a readback of their own.

### M43 as built

**A render order on the node, sorted after the layer and before the depth.** `Object3D.renderOrder`
is an `int32`, 0 by default; `setRenderOrder(scene, id, order)` writes it and `renderOrderOf`
reads it. A mesh node copies it to `DrawItem.order`, and every pass list sorts by layer, then
order, then (alpha only) far to near: `sortByLayer` for opaque and additive, `sortBackToFront`
for alpha, both still stable insertion sorts in place. `PassList` keeps `orders` beside `layers`
(filled by `collect` and `collectCasters`, compacted by `filterFrustum`) and grows with the item
count like the rest of its storage. A `DrawItem` literal that leaves `order` out is 0, so no
existing test literal changed. Non-test literals name `order: 0`: an omitted field being zero is
observed compiler behaviour (Compiler notes, the struct-literal entry), not a guarantee.

**NEW MECHANISM against Heaps, decided by the references.** Heaps has only `Pass.layer`
(`h3d/mat/Pass.hx:51`), which M34 ported. three.js `Object3D.renderOrder` (`src/core/Object3D.js:327`,
default 0, "sorting is from lowest to highest render order") reaches the list through
`WebGLRenderList.getNextRenderItem`, which copies `object.renderOrder` into the item
(`src/renderers/webgl/WebGLRenderLists.js:95,110`, called from `push` at `:122`; `projectObject`
`WebGLRenderer.js:1873` pushes at `:1917,1963,1971`). Both comparators test it before depth:
`painterSortStable` (opaque) is groupOrder, renderOrder, material id, variant, z, id
(`WebGLRenderLists.js:1-27`, renderOrder at `:7-9`) and `reversePainterSortStable` (transparent
and transmissive) is groupOrder, renderOrder, z descending, id (`:31-49`, `:37-39`). Unity's
`Renderer.sortingOrder` and Unreal's translucency sort priority are cited from their documentation
and were not read as source. A lower order draws first, as in three.js and Unity. Godot's
world-unit `sorting_offset` is not built; URG's per-card offsets map to an order (M34 note).

**Where it differs from three.js, on purpose.**
- three.js has no material layer, so it has no key between `groupOrder` and `renderOrder` for it
  to occupy. Here the material's layer (Heaps) stays the first key, as the row says: a layer is a
  coarse band of the frame (a background, a HUD), an order sorts inside it. An item of layer 1
  draws after an item of layer 0 whatever their orders.
- three.js sorts opaque by material id then by z, front to back. void3d does not sort opaque by
  material or depth (M34), so inside equal layer and order opaque keeps item order. A caller who
  wants an opaque quad to draw first gives it a lower order.
- three.js `Group.renderOrder` becomes `groupOrder` for all its descendants
  (`WebGLRenderer.js:1883`, passed down at `:1985`). Not built: the order is the mesh node's
  own and is not inherited, as a node's layers are not (M40).

**A write is not a structural change.** `setRenderOrder` does not set `structureChanged`. The
draw list keeps its shape when an order changes (same nodes, same positions), so `refresh`'s
in-place pass, which already rewrites `world`, `mesh` and `material` of every item each frame,
also writes `order`; `collectDrawList` and `collectDrawListFor` set it when they build an item. A frame that rewrites every order therefore allocates nothing
and does the same one pass and sorts as before. The sorts are insertion sorts, as they were:
O(items) for a list already in order, O(items squared) when a frame reverses it, which is not
O(items log items). That is M34's choice kept, not a new cost, and a hand of tens of cards
is far below where it matters; replacing it is a change of the sort, not of this mechanism.
A node that is not a mesh keeps the value and draws nothing with it.

**Deliberately not done.**
- Godot's `sorting_offset` in world units, and three.js `groupOrder` (above).
- Order in the shadow pass: `collectCasters` fills `orders` but nothing sorts the casters, which
  write depth only.
- `renderOrderOf` is not on the allocation gate's lists, since no frame-path entry calls it.

**Acceptance, limited to what ran.** Headless, on the `msc` on `PATH`, from the worktree, one
test file at a time: `frustumCheck.ms` 3 new tests (a lower order draws first in the opaque,
alpha and additive lists, after the layer and before the depth; equal orders keep item order and
the depth sort; a culled item's order is compacted away), `renderOrderCheck.ms` 7 tests (default
and per-node write, the item carries the order, a steady-frame write reaches the item in place
with `structureChanged` still false and the list length unchanged, a two-node swap re-sorts an
alpha list over four frames, an un-culled node comes back with its order, a second camera's list
and a reused slot, stable ties); `scene3dCheck`, `layersCheck`, `pickCheck`, `rendererCheck`,
`dirShadowCheck` and `storeCheck` pass unchanged; `msc check` of `src/test/index.ms` is clean.
`tests/integration/renderOrder.ms` (gate stage `render-order`, with its allocation list in
`run_allocation`) was written and BUILT, not run: two coplanar opaque quads and two overlapping
translucent quads over four frames, orders written on live nodes at each frame and swapped with
no new material, a control that never writes an order, in both presets. The emitted C of
`msc build tests/integration/renderOrder.ms --emit=c` has a body with no `ArrayCopy` for each
function the new allocation list names. `gate3d.sh`, `gate.sh`, captures, goldens, GPU windows,
Android and the web build have NOT run, so no pixel of the order is evidenced and the stage's
expectations (a lower order draws first and keeps equal depth, the higher order's alpha lands on
top) are unconfirmed. The roadmap row is not flipped.

**Native acceptance, 2026-10-08, landed with the stack.** M40, M43, M39 and M41 were stacked in
that order on void2d's `96bb763` and gated as one tree, `db6c3ac`, Windows D3D11, BUILD `99a851d7`
unchanged before, between and after, `MSC_NO_GLOBAL_CACHE=1`, serially: `gate3d.sh` GREEN, 329
PASS / 3 known skips (the two held captures, no GLES3 device), 1395 tests, 75 oracle cases
agreeing with real Heaps and 11 declared divergences; `gate.sh` GREEN, golden 83/83, 8 known
skips. A first run of the same stack, voided by an msc resync mid-run, found three defects fixed
before this one: `collectLights` and `pickNearest` stopping under their inner names (`5ac265e`),
and the world-label straight control rewriting the label's material in place (`db6c3ac`). Its
stage: `render-order` GREEN in both presets; the equal-order control fails as required.

### M39 as built

**Several primitives: one drawable each, under a group.** A glTF mesh's primitives decode into
one `MeshData` apiece, in file order, each with its own material index (`GltfData.meshes` and
`meshMaterials` are flat, one entry per primitive). A node whose mesh has one primitive is what
M8 made, byte for byte (the textured fixture decodes to the same meshes, nodes, textures and
vertex hash before and after). A node with several keeps its transform and becomes a group:
its children are one mesh node per primitive, ahead of its glTF children, named as three.js
`d4ea9b9` names a mesh's primitives (`createUniqueName`, `GLTFLoader.js:3817`: the mesh's name,
then `_1`, `_2`, counted over every mesh of the file; `mesh_<index>` when the mesh has none,
`GLTFLoader.js:4014`). Only mesh names are counted; three.js counts node names in the same table,
so a node named like a mesh would shift its suffix there and not here. three.js returns
the mesh itself for one primitive and a `Group` otherwise (`GLTFLoader.js:4035-4053`); here the
expansion is in the decoder (`placePrimitives`), so `addGltfNodes` is unchanged and a node
reaching one glTF mesh twice gets its own children each time. A node's mesh index past the mesh
array is still `BadNode`, from the same graph check.

**Emission: factor, map and strength through M37's key.** `emissiveFactor` (linear, default 0),
`emissiveTexture` and `KHR_materials_emissive_strength` (default 1) are read as three.js reads
them (`GLTFLoader.js:3774-3784` and `:878`): the colour is factor times map times strength, so a
factor of 0 or a strength of 0 emits nothing whatever the map, and the material then keeps no
emissive role and stays on its untextured program. An emitting material draws with the
`LitTextured` key plus `emissive`; its block is the setup's floats, then at `emissiveBase` the
factor gamma-encoded and the strength (`gltfBlockOf`). With a factor and no map the material
takes a 1x1 white texture, as M37 requires; the same white is the base texture of an emitting or
normal-mapped material that has none, and its primitives read no UV (zeros) when no real image
is named. `TEXCOORD_0` is required as soon as any role names an image
(`MissingTexCoord`).

**Normal maps: TANGENT when the file has it, `addTangents` when it does not.** `normalTexture`
selects `normalMap` in the key and the 16-float `LitTexturedTangent` layout. A primitive's
`TANGENT` (float VEC4: unit xyz, w exactly 1 or -1, glTF 2.0 section 3.7.2.1) is interleaved as
it comes (`addGivenTangents`); with no `TANGENT` the tangents are `addTangents`', which is
Lengyel's per-vertex sum (superseded by "MikkTSpace tangents, as built") and **not MikkTSpace**, which glTF asks of a loader that generates them
(section 3.7.2.1). A flat or uniformly mapped surface agrees; across a shared seam they can
differ, so a baked map authored against MikkTSpace may light slightly off at hard edges. three.js
makes the same trade the other way, deriving tangents in the shader when none is stored
(`GLTFLoader.js:3552`). A `TANGENT` on a material with no normal map is ignored, because the
layout follows the key.

**Refused rather than dropped.** `normalTexture.scale` other than 1 (the key has no scale;
three.js sets `normalScale` from it, `GLTFLoader.js:3747-3756`), a `texCoord` other than 0 or
an `extensions` object on any texture reference (the layout carries one UV set and no (since the follow-up stack a texture reference may carry KHR_texture_transform; see "Follow-up stack (2026-10-08), as built", row 2)
transform), an `occlusionTexture`, and a material whose base, emissive and normal textures do
not share one filter and wrap: M37 reads both maps with the base texture's sampler, so a file
that asks otherwise would be drawn with the wrong one (`UnsupportedSampler`; a white stand-in
takes its material's sampler). The kind of material must also have a declared key: a glTF
material is `LitTextured` (shadowed) plus its features, and `programKeys.txt` declares no row for
**emissive with `MASK`** (cutout) or **normal map with `MASK`**; `addGltfAssets` refuses either
with `GltfSceneError.UndeclaredProgram` before it uploads anything, and `BLEND` with either is
fine because blending is pass state, not a key bit. No key bit was added.

**Acceptance, 2026-10-07, headless only; the GPU gates have NOT run on this tree.** `msc` build
`4757fd37`, Windows, each file run alone: `src/test/gltfMaterialCheck.ms` 27 tests (14 new:
emissive with a factor, map and strength; the factor with no map and with no base; an emitting
material with no emission; refusals; the key and block for emissive, normal and both; `BLEND`
accepted and `MASK` refused for both; the normal map with `TANGENT`, a flipped sign, generated
tangents, a `TANGENT` with no normal map, the refusals; the shared sampler, the `TANGENT` length tolerance, a zero factor under `MASK`), `src/test/gltfCheck.ms`
10 tests (3 new: the group of primitives, its scene nodes with their own bindings, names unique across meshes), and
`src/test/meshDataCheck.ms` 31 tests (1 new: given tangents). `msc check` passes on
`tests/integration/gltfFrame.ms`, `src/examples/churnScene.ms` and
`tests/aborts3d/cases/gltfCases.ms`, which build `GltfMaterial` or match `GltfSceneError`. The
fixture `tests/fixtures/gltf/texturedScene.glb` decodes identically to `e6f2a94` (a probe over
meshes, nodes, textures, material indices and a vertex hash).

**Not done.** A glTF with these materials has not been drawn: `addGltfAssets` cannot upload a
texture headless (sokol asserts without a context), so the uploaded material, the white texture
and the tangent mesh reach no test beyond the pure `gltfProgramOf`, `gltfBlockOf` and
the refusal before upload; no `gltfFrame` stage, capture or golden was written or run, and
GLES3 and web are NOT RUN. Occlusion and metallic-roughness textures stay unloaded
(metallic and roughness factors are still ignored, as in M23), `emissive` with a cutout
or a normal map with a cutout needs two declared rows, a second UV set needs a layout, and the
primitive modes, `uint32` indices, sparse accessors and a real exporter's file stay as M8 and
M23 left them (`gltf-real-export-not-exercised`).

**Native acceptance, 2026-10-08, landed with the stack.** M40, M43, M39 and M41 were stacked in
that order on void2d's `96bb763` and gated as one tree, `db6c3ac`, Windows D3D11, BUILD `99a851d7`
unchanged before, between and after, `MSC_NO_GLOBAL_CACHE=1`, serially: `gate3d.sh` GREEN, 329
PASS / 3 known skips (the two held captures, no GLES3 device), 1395 tests, 75 oracle cases
agreeing with real Heaps and 11 declared divergences; `gate.sh` GREEN, golden 83/83, 8 known
skips. A first run of the same stack, voided by an msc resync mid-run, found three defects fixed
before this one: `collectLights` and `pickNearest` stopping under their inner names (`5ac265e`),
and the world-label straight control rewriting the label's material in place (`db6c3ac`). Its
tests: `gltfCheck.ms` and `gltfMaterialCheck.ms` in the 1395; no readback of a multi-primitive
file yet.

### M41 as built

**Text in the world is a void2d label drawn into a target, shown on a quad the camera turns.** `src/void3d/worldLabel.ms`; no shader, no ProgramKey bit, nothing under `src/void2d` or `src/gpu`.

- **References.** Heaps has no 2D-in-3D billboard: `h3d.parts.Particles` is the only camera-facing quad (M15), and 2D reaches a 3D scene as `h2d.Object.drawTo(texture)` (`h2d/Object.hx:560`) on a mesh the caller turns with `h3d.scene.Object.setDirection` (`h3d/scene/Object.hx:1022`); the rotation from the camera's matrix is `h3d.Quat.initRotateMatrix` (`h3d/Quat.hx:140`), ported as `quatOfRotation` (`math3d.ms`, round-trips `toMatrix` through all four branches). three.js `d4ea9b9` `Sprite` is plane-parallel to the view, not a look-at (`sprite.glsl.js:15-35`), and `SpriteMaterial.transparent = true` (`SpriteMaterial.js:107`). Godot `Label3D` is the URG reference but its source is not in the sparse clone and was not read; no Godot number below is from it. The Heaps checkout read is `2b84cc23`, not the `b9aa6dcb` of the other rows.
- **Why not `Program.Billboard`.** Two things it lacks: the `billboard` key row has no premultiplied variant, so `addMaterial` refuses a premultiplied target under it (`PremultipliedTexture`), and its fragment end discards under half alpha (`particle-alpha-tested`), so glyph edges would be one bit. Adding a premultiplied, blended billboard key is a ProgramKey bit and a shader edit; this lane may not, and no reference backs more than Heaps' particles, so it is reported and not built. The label is instead an ordinary mesh node on `UnlitTexturedPremultiplied` (M27, M28), blended `AlphaAdd`, `Phase.Alpha`, depth tested and not written.
- **Facing.** `faceCamera(label, position, basis)` takes a world pose: `facingRotation(basis)` maps the quad's x, y, z to the camera's right, up and back (`CameraBasis`, so a yaw/pitch camera and a `fromWorld` camera both work), and the scale is the quad's world size. The pose is kept on the label and written to the node in the parent's frame (`localFor`: `world * inverse(parentWorld)`, with the parent synced first, as `calcAbsPos` is `local * parent`); a parent that mirrors stops by name, and a non-uniformly scaled parent would shear, which is not handled. A redraw that changes the target's size rewrites the same pose with the new quad size. It is plane-parallel like three's sprite, so a label does not turn as it crosses the screen. The caller owns the call each frame; a static camera needs it once. It uses `setLocal`, so the scene's `posChanged` path does the rest.
- **Size.** `WorldLabelStyle.pixelsPerUnit` is texels per world unit; the target is `ceil(textWidth) + 4` by `ceil(textHeight) + 4` texels (`LABEL_PAD` 2 each side, so glyph overhang and a linear filter's bleed stay in transparent texels) and the quad is that over `pixelsPerUnit`. Font size is in texels, drawn by void2d at dpi 1. **Pixel-art preset and any pixel-exact use:** set `pixelsPerUnit = 1 / worldPerTexel` of the camera and `FilterMode.Nearest`, with the anchor on a whole texel (the test anchors `ANCHOR_TOP_LEFT` at a whole pixel), so one label texel is one low-res texel. At any other ratio the label is resampled with no mipmaps, so a label drawn much larger than it is shown aliases. Pixel size is the caller's number, as Godot's `pixel_size` is its own property.
- **Anchor.** Bevy's `Anchor` from `billboard.ms` (M16), baked into the quad's corners at create, so the node's position is the anchor point and the turn is about it. One quad mesh per label.
- **Alpha and colour.** The target is void2d's gamma-encoded premultiplied RGBA8 (M27), registered `TextureAlpha.Premultiplied`; M27's refusals stand. The tint is the unlit material's colour (`setLabelTint`): a fade is one uniform write and no redraw.
- **Redraw only on change.** `setLabelText` marks the label stale; `refreshLabel` redraws (resizing the target, whose texture id stays valid) when stale or when the target belongs to an older GPU context, and answers whether it drew, so the caller can `markChanged` the renderer. A static label costs `faceCamera` and an unset-flag test per frame. **`create` does not draw, and `refreshLabel` (the first call, then each change) draws a void2d target, so it runs outside an open pass, as M27's `drawTarget` requires** (the test calls it in `frame`, as `targetTexture.ms` does); the target holds nothing defined until that first call. Emit probe (`msc build --emit=c`, as `check_array_copies` reads it): no `ArrayCopy` and no string builder in `faceCamera`, `facingRotation`, `refreshLabel`, `setLabelTint`, `setLabelText`, `redraw` or `quatOfRotation`; the gate's `allocation` stage holds them plus `place`, `transformOf`, `localFor`, `setLocal`, `liveRow` and `syncWorld` (`quatOfRotation` lives in `src/math`, which the stage's file glob does not read).
- **A GL target is upside down.** void2d flips v when it samples a target where the origin is not top left (`batcher.c:1096`, `sampledTarget && !s_originTopLeft`); void3d had no such rule and M27's test is symmetric. The label quad's uv is built with v flipped on those backends (`labelQuad(anchor, flipV)` with `!originTopLeft()`). Headless-tested as data; never run on a GL backend.
- **Outline: void2d has none.** `TextStyle` is font, size, spacing, max width and align, and `labelText`, `node` and `render` have no outline or stroke, so none is built. `label.ui` is the label's own `Scene2D`, left public so a caller can compose what void2d can draw beneath the text; no offset-copy outline was written or tested. URG's outline of 5 needs a void2d item first.
- **Lifetime.** A label owns a `Scene2D`, a target, the texture, mesh and material holds, and its node's pins; `closeLabel` removes the node (unless the scene closed first), releases the holds, and releases the material's uniform range with it (a create that fails after reserving it does the same; the test holds `liveRanges` equal to its count before create), and closes the target and the `Scene2D`. Ids stay values; the label is an interface owner (CODE-STYLE §5).

**Acceptance (what ran; GPU not run).**
- `msc test src/test/worldLabelCheck.ms`: 5 tests pass: the facing rotation turns the quad's x, y, z to right, up and back for four yaw/pitch cameras; a camera node's own rotation is the facing rotation (`fromWorld` round trip); the quad's corners for the centre, bottom-centre and top-right anchors; the v flip. `msc test src/test/math3dCheck.ms`: 326 pass with the new `quatOfRotation` test. `msc check` clean. `tests/integration/worldLabel.ms` builds (`msc build`, 60 modules) and was not run.
- Written, not run: `tests/integration/worldLabel.ms` and the gate stage `world-label`. Per preset it reads back "T" at 40 texels, white, over an opaque backdrop: the margin and four outside points are exactly the backdrop; no pixel in the quad has a channel below the backdrop's (a dark fringe); at least 30 text pixels and 30 per cent backdrop between the glyphs; the T's top half has more text than its bottom (orientation); a yawed, pitched camera draws the same text pixel count within 3 (facing); "TT" redraws and grows with the texture id intact, and nothing redraws when nothing changed; a half-alpha tint puts the brightest green at `(255 + 160) / 2` within 2; teardown leaves no texture. Controls the stage requires to fail: the label read as a straight texture with straight blending (`straight`: dark fringe at stage 0) and the label kept at the first camera's orientation (`facing`: fails at stage 1). The expected counts and the 1.3 orientation ratio are derived, not measured.
- Not done: **grow-only target capacity.** A label whose text changes every frame reallocates its image on each size change. Drawing into a sub-rect of a larger target needs the quad's uv rewritten per change (a mesh upload, or the UV-transform key bit) and a scissored void2d draw; neither is small, so it is a follow-up (built without a scissor in "Carried follow-ups, as built").
- Not done and not verified: a GPU run of either preset; the pixel-art and GL paths; lost-context recovery of a label (the redraw rule is written, the M27 loss simulation was not repeated); text at a scale other than 1:1; a label shared between two cameras (M40's second camera needs its own basis per call); picking a label; MSDF or SDF text; a pool of labels sharing one `Scene2D`; outline.

**Native acceptance, 2026-10-08, landed with the stack.** M40, M43, M39 and M41 were stacked in
that order on void2d's `96bb763` and gated as one tree, `db6c3ac`, Windows D3D11, BUILD `99a851d7`
unchanged before, between and after, `MSC_NO_GLOBAL_CACHE=1`, serially: `gate3d.sh` GREEN, 329
PASS / 3 known skips (the two held captures, no GLES3 device), 1395 tests, 75 oracle cases
agreeing with real Heaps and 11 declared divergences; `gate.sh` GREEN, golden 83/83, 8 known
skips. A first run of the same stack, voided by an msc resync mid-run, found three defects fixed
before this one: `collectLights` and `pickNearest` stopping under their inner names (`5ac265e`),
and the world-label straight control rewriting the label's material in place (`db6c3ac`). Its
stage: `world-label` GREEN in both presets; the straight-read control shows the dark fringe and
the fixed-facing control moves the text.

### M42 as built

**References.** Heaps `h3d/mat/Texture.hx:166-168` (`realloc` runs when a lost texture is next
used) and `:232-235` (one without it is disposed for good), as `src/gpu/texture.ms` takes them
for void2d (VOID2D.md, P6 device loss). void3d's own rebuild is unchanged in shape: M25's
`rebuildTextures` from the CPU `TextureData`.

**What changed.** A sampled texture's slot in `DrawContext.textures` holds a `src/gpu` `Texture`
instead of raw image and view ids: `GpuTexture` is `{ texture, sampler, samplerGeneration }`,
`texture` null for a render target's slot (M27), which still samples the target's own view.
`TextureId`, `addTexture`, `retainTexture`/`releaseTexture`, the roles, `addTargetTexture` and
every refusal keep their meaning; `ImageRefused` and `ViewRefused` come from the owner's
`TextureError`.
- The owner is made with `realloc = null`: void3d never calls `asView`, and `rebuildTextures`
  re-uploads from the CPU `TextureData` it already keeps, so a hook would be a second refusal
  policy and a context-to-closure cycle for nothing. A stale owner that reached `asView` would
  stop by name; `viewAt` and `textureReady` read `owner.view` for that reason.
- `rebuildTextures` re-uploads a stale owner through the owner's `upload`, not `asView`, and
  remakes a stale shared sampler. This is a decision: `asView` stops by name when `realloc`
  cannot upload, and M25 retries a refused re-upload on the next rebuild with the material
  drawing nothing meanwhile, which stays. `textureReady` (now exported, for its test) also needs
  a sampler and an owner of the current generation, so a texture whose sampler was refused, or
  that a loss left stale before the rebuild, draws nothing. The sampler-refused branch of
  `rebuildTextures` is not pinned headless: a stale sampler goes through `makeSampler`, which
  asserts without a device.
- A freed texture still hands its image and view to `doomedTextures` for `buryDoomed`: the
  owner's `close` destroys a live image at once, and a frame in flight may still name it.
  `doomOwner` (`draw/doomed.ms`) takes them with `Texture.detach()`, which `src/gpu` gained for this
  (the inverse of `adopt`: nothing destroyed, the owner closed, stale handles returned with
  their generation, an adopted texture's given handles returned as `close` never destroys them). `DoomedTexture` replaces `GpuTexture` in that list.
- Frame path: `viewAt` and `textureReady` read the owner's `view`; an emit probe of
  `texturedFrame.ms` shows no `ArrayCopy` or string building in either, nor in `drawItem` or
  `bindItem`. No `gate3d.sh` list changed.

**What `src/gpu` lacked.** A way to give up a texture's handles without destroying them. It was
added with void-manager's approval (`feat(gpu): detach a texture's handles without destroying
them`), first as `surrender()` writing the owner's public fields, which did not land. Nothing
else was missing: dynamic images and target views were not needed, and the premultiplied tag
stays in `textureAlphas`, which is void3d's.

**Tests.** **767**, 22 of them new, all headless. They cover:
  - the ray, and the slab test in five cases;
  - the triangle test under all three cullings, and all five box faces plus the plane;
  - ownership, a hidden subtree, and a hidden part of a visible model;
  - a turned, scaled and moved node in world units, a mirrored node, a mirroring parent over
    a `Face.Front` child, and scale 0;
  - external meshes, out-of-table indices, and an origin inside the bounds;
  - the order across the eye, and a baked frame swapped by its animation;
  - a tap through a snapping `OrthoCamera` and a remainder-shifted blit.
- **Mutation controls**, each turned red and then restored:
  - inverting the `Face.Back` rule reddens 4 tests;
  - reading mesh 0 instead of the node's current mesh reddens 3;
  - returning every mesh as its own owner reddens 3;
  - dropping `checkInside` reddens the inside-start test;
  - dropping the mirror swap reddens the mirror test.
- **Oracle.** `tests/oracle/ray3d.cases` has 24 cases against real Heaps at `2b84cc2`: 20 agree and 4 diverge as declared. Over four files the oracle is 61 agreeing and 10 declared divergences.
- **The `pick` stage** runs the real renderer at 1280×720 with the snap on, a 0.3 texel pan, `margin: 1` and the logs turning, and taps at frame 12. The log group is hit through its first log (owner 1, a log mesh, distance 49.69). The baked stone is hit on its current frame (48.75). A stone that is not pickable hits nothing. Control: with the logs not pickable, the stage fails. What it does not prove: each tap is aimed with `project` through the same pair `rayFromScreen` inverts, so a mapping error the two share would pass, and nothing reads the tapped pixel back. It runs only the `originTopLeft` branch; GL's row flip is untested.
- **Allocation.** The `allocation` stage now also emits the pick entry's C and holds `pickNearest`, `pickableOwner`, `meshHit`, both `rayIntersection`s, `cornerOf` and `Ray.transformed` to no `ArrayCopy`.
- **Frame path.** The seven capture configurations, 28 frames, are byte-identical with no baseline moved, and there is zero frame-state growth over 300 frames.
- **Size.** arm64 `libVoidAndroid.so` is 2,508,392 bytes, 12,096 more than M9.
- **PENDING3D** has 19 rows.

**Still missing after M10.**
- **A hit proxy came later**, for pointer events: `InteractiveSettings.shape` ([Interactive](#interactive-pointer-events-over-picking-2026-11-04)). `pickNearest` still picks by exact triangles alone.
- **Nothing picks billboards:** the grass, the flame, and M11's particles have no CPU geometry.
- **Cost.** A pick walks the whole tree and re-walks each mesh's parent chain for its owner, O(nodes × depth), with one matrix inverse per pickable mesh. Untimed; at tens of nodes it is nothing.
- **No `DrawContext` overload.** Nothing yet stops a caller passing one context's `meshData` with another's `materials`.
- **Two thresholds are stricter than Heaps'.** `inverseAffine` treats a determinant below 1e-10 as singular, so a uniform scale under about 4.6e-4 is unpickable. `normalized` zeroes a direction below 1e-10 where Heaps' `EPSILON2` is 1e-20.
- **Device.** On the device, as for everything else, nothing has run.

**Native acceptance, 2026-10-08.** On `504ba9e` over void2d's `e513563`, Windows D3D11, BUILD
`99a851d7` unchanged before, between and after, serially: `gate3d.sh` GREEN, 331 PASS / 3 known
skips, 1399 tests, oracle 75 / 11 over 6 files; `gate.sh` GREEN, golden 87/87. The first pair
was red on `gltf-cpu`: M42 had put the GPU half of a texture slot in `texture.ms`, which the glTF
decoder imports, so the decoder linked sokol; the structs moved to `draw.ms` (`504ba9e`). The
same pair carried void2d's `.rows` rename (`f2ad6b2`), which the oracle stage, now failing by
name on a missing snapshot (`756a1ce`), needed.

### Gaps from the M44 sample, as built

**Eight of the twelve gaps M44's sample listed are closed or decided here; each was checked in the code first.** The sample's own list is `### M44 as built` on `wt/void3d-m44`, and the numbers below are its. Not taken: 10 (render order across lists, M43's stated limit), 12 (a label outline is void2d's; built on it in the follow-up stack, row 5), and 5 and 6, which are not defects: a caster binding a view its shadow program does not declare is accepted because sokol validates only the slots a pipeline declares (`sokol_gfx.h` ~25199), and the perspective shadow case is a test the sample owns.

1. **Gap 1: a frame the caller composites is ended, not drawn.** (`prepareFrame`'s stop names both `drawToScreen` and `endPrepared`; `endPrepared` has a pixel-art test and abort cases for a closed forward and a closed pixel-art preset.) Real: only `drawToScreen` cleared `prepared`, so a second preset composited elsewhere stopped its own next `prepareFrame`. Heaps' `Scene.setOutputTarget` (`h3d/scene/Scene.hx:586`) pushes a target and pops it, and the scene has no screen half: its product is the target. Built: `endPrepared(preset)` on both presets, one `releasePrepared(core)` in `renderer.ms`. It stops by name when no frame is prepared (`tests/aborts3d/forwardEndUnprepared.ms`) and touches no GPU object, so it checks neither the frame index nor the open pass. Ran: `layersCheck.ms` (a prepared flag, `endPrepared`, then `openPrepare` passes), and the abort program built and run (it prints its line). Not run: a second preset composited in a window.
2. **Gap 4: the shadow pass's culling can be its own.** Real: `dirShadowMap.ms` drew every caster with `material.pass.culling`. Heaps copies the main pass's culling into the "shadow" pass in `refreshProps` (`h3d/mat/Material.hx:283`) and leaves `getPass("shadow").culling` to the caller; three.js defaults `shadowSide` to the opposite of `side` and lets `material.shadowSide` override it (`WebGLShadowMap.js:51,486-490`). The port's default stays Heaps' (a scene that never says otherwise draws what it drew) and takes the override both references give: `Material.shadowCulling` is `Main` (default), `None`, `CullBack` or `CullFront`, set by `withShadowCulling`, and the pass reads `shadowFace()`. The variants name what they cull, so against three.js `shadowSide` `CullBack` is `FrontSide`, `CullFront` is `BackSide` and `None` is `DoubleSide`. Ran: `dirShadowCheck.ms` (the default follows the main pass, each override, the main pass untouched). Written and built, not run: `dir-shadow` cases 8 and 9 (a caster facing away from the sun casts nothing by default and casts with `ShadowCulling.None`; case 8 is the control of 9).
3. **Gap 3: a premultiplied card can cut its shadow where it cuts its colour.** Real: `castIn` drops `premultiplied`, and no premultiplied material had a cutout row, so such a card cast its whole quad. Decided by the references, none of which cuts a blended caster by its blend alpha: Heaps' `killAlpha` belongs to the `AlphaKill` kind and runs in both passes (`Material.hx:276`); three.js cuts a shadow by `alphaTest`, the same value as the colour pass (`WebGLShadowMap.js:447-449,495`). So a caster cuts when its material asks to cut, at the colour pass's threshold: `PREMULTIPLIED:CUTOUT` rows for `UnlitTextured` and `LitTextured`, core only. No shader changed: the shadow stage already tests `baseColor.a * texel.a` against `material.w`, a premultiplied texel's alpha is its alpha, and `castIn` keeps `cutout`, drops `premultiplied` and lands on the declared `shadowUnlitTexturedCutout`. The price is the colour pass's: a cut card has a hard edge at its threshold, not an antialiased one. A shadow-only threshold would be a second float in the block and was not built. Ran: `programKeyCheck.ms` (declared, same blocks as the straight key, the caster is the declared cut with the same texture slots). Written and built, not run: `dir-shadow` case 10 (a premultiplied card with a transparent left texel shades only under its right half) and its control 11 (the same card with no cutout shades both halves).
4. **Gap 2: dissolve has premultiplied and emissive rows.** Real: neither was declared. Added, core only: `DISSOLVE:PREMULTIPLIED` for `UnlitTextured` and `LitTextured`, and `DISSOLVE:EMISSIVE` with and without `SHADOWED` for `LitTextured`. The premultiplied dissolve needed no shader change: the fragment stage unpremultiplies before shading and premultiplies last, with the dissolve edge between. The emissive one re-adds `movingEmissiveMaterialUniforms` (`shader3dBlocks.glsl`) and its branch in `litTexturedFs`, which M37's review removed as unused; the sample is the consumer. A caster of it drops `emissive` (`castIn`), so its dissolve program declares the moving block without the emissive floats. `emissiveBase` already puts those last, so `drawItemWith` now applies only the first `declared` floats of a material's block (`applyBlockHead`, the one change on the draw path; an equal length applies the whole block as before). Without it sokol refuses a 32-float block against a 28-float one. The rule stops loudly: `applyBlockHead` stops by name when a block is shorter than the program declares, and in a colour pass when it is not exactly as long; only a `Preset.Shadow` program takes a head. `castsAll` checks that a caster's block covers its shadow program's, which `beginFrame` reports as `CasterBlock` in both presets. The field-order invariant (the dissolve caster's block is the head of `movingEmissiveMaterialParams`) is a `_Static_assert` that `regen-shaders.sh` writes into `programTable.h`, so a reordered block fails the C build. Aborts: `blockHeadShort.ms`, `blockHeadColour.ms`; test: `dirShadowCheck.ms`. `regen-shaders.sh` ran and `--check` reports every header fresh; `shader2d.glsl.h` and `gpuCopy.glsl.h` were put back. Ran: `programKeyCheck.ms` (declared count 76 to 82, block lengths, the caster is the declared dissolve with the emissive view dropped, a dissolve with a UV transform stays undeclared). Written and built, not run: `dir-shadow` cases 12 (emissive dissolve) and 13 (premultiplied dissolve), which dissolve the left half and read the shadow as case 6 does.
5. **Gap 7: a preset counts the remakings of its targets.** `RenderTarget.generation` is the GPU context's (M27), so it moves on a lost context and not on a resize, and it lives in `src/gpu`, which this lane may not edit. Built in the owner that remakes the targets: `ForwardRenderer.targetEpoch` and `PixelArtRenderer.targetEpoch`, one per making in `resizeTargets` (the first prepare, a new size, a new context). A caller holding the target's view (a void2d tile) renews it when the epoch differs from the one it saw, in place of comparing image ids every frame. Written and built, not run: `targetPresetEpoch.ms` now checks the epoch is 1 after the first prepare and 2 after the same-size re-adoption its generation write forces; it cannot run headless.
6. **Gap 8: a camera node can be made from the camera's own pose.** (The position is parent-local under a moved parent, and a later `setLocal` leaves the binding's yaw, pitch and position stale; `addCameraAt` says so.) Real: `addCameraNode` takes a `Transform3D` and a `Camera3D`, so the pose is said twice. Bevy keeps a camera component beside a `Transform`; here the constructor says it once: `addCameraAt(scene, parent, camera)` writes the position and `rotationOfBasis(camera.basisOf())` into the node, and `cameraViewOf` reads the pose from there. `rotationOfBasis` is `facingRotation`'s body moved to `camera.ms`, because a scene cannot import `worldLabel.ms`, which imports it; `facingRotation` stays, now one call. The binding still stores the camera it was made from (projection, near and far are read from it), so a later `setLocal` on the node moves the camera and the stored yaw and pitch stay what they were at the call. Ran: `scene3dCheck.ms` (the pose read back from a yaw of 0.7 and a pitch of 0.4, then moved by `setLocal`) and `worldLabelCheck.ms`, unchanged and green. The label path's allocation list gained `camera:rotationOfBasis`, and its emitted C was read.
7. **Gap 9: a particle or billboard material is unculled by default.** Heaps' `getDefaultProps("particles3D")` is `kind: Alpha, shadows: false, culling: false, light: true` (`Material.hx:240-246`). `ofKind` already left shadows off for both programs; it now gives them `Face.None` as well (`culledByDefault`). The kind stays the caller's. A flat lit quad keeps the default culling, because `particles3D` is the only unculled default Heaps names; the answer for a flat caster is item 2's override. Ran: `dirShadowCheck.ms`.
8. **Gap 11: the uniform pool's size is a sum.** The pieces existed: each preset's length constant, the shadow map's, and `uniformBlockLength` of a key's declared block; the pool hands out exact ranges with no alignment (`uniformPool.ms`). Built: `uniformBudget.ms`, with `uniformFloatsFor(forwardPresets, pixelArtPresets, shadowMaps, keys)` and `materialUniformFloats(key)` (the material slot's block, or a billboard's). The pool does not grow. Ran: `dirShadowCheck.ms` makes two forward presets, a shadow map and five materials on a pool of exactly that size, ends with nothing unreserved, and refuses one float more by name. Blocks other than a material's (a label's, a particle block the caller reserves itself) are the caller's to add as keys.

**Acceptance, limited to what ran.** `msc` v0.3.2 from the worktree, `MSC_NO_GLOBAL_CACHE=1`, one test file at a time. The vitest totals, which also load shared modules: `layersCheck.ms` 317, `programKeyCheck.ms` 323, `dirShadowCheck.ms` 309, `drawCheck.ms` 312, `rendererCheck.ms` 324, `gltfMaterialCheck.ms` 325, `scene3dCheck.ms` 343, `worldLabelCheck.ms` 320, all passing. `msc check src/test/index.ms` is clean over 188 modules; the abort program ran and printed its line; `tests/integration/dirShadow.ms` and `targetPresetEpoch.ms` built; `sh scripts/regen-shaders.sh --check` reports all four headers fresh. The gate, `gate.sh`, captures, goldens, GPU windows, Android and the web build did not run, so no pixel of items 2 to 4 is evidenced, and cases 8 to 13 of `dir-shadow` have never executed (cases 10, 12 and 13 and the control 11 are core-only and run after the two-preset loop). `gate3d.sh` passes `bash -n` and every line-continuation backslash is followed by CR LF; its allocation lists gained `material:shadowFace`, `draw:applyBlockHead` and `camera:rotationOfBasis`, each read in the emitted C for no `ArrayCopy` or string builder.

**Native acceptance, 2026-10-08.** On `08e453f` over void2d's `cb4541e`, Windows D3D11, BUILD
`99a851d7` unchanged before, between and after, serially: `gate.sh` GREEN, golden 88/88;
`gate3d.sh` 335 PASS / 3 known skips, 1410 tests, and one FAIL in `compose`, which grepped the
prepare-twice stop by the text this lane reworded; `7f263d4` greps the new text and the compose
stage rerun alone is GREEN, every other stage carrying over. `dir-shadow` cases 8 to 13 ran for
the first time and pass: a flat caster with its own shadow culling, a cut premultiplied card and
the dissolve casters, each beside its control; the `endPrepared` and block-head aborts stop by
name.

### M44 as built

**A card table over M33 to M43, built only from Void's public API.** `src/examples/cardTableScene.ms` (setup and one frame), `src/examples/mainCardTable.ms` (the window entry, 960x720), `tests/integration/cardTable.ms` (readback) and the gate stage `card-table`. Every asset is procedural: a 32x32 felt tile and its normal map, a 16x16 noise ramp, a few 1x1 colours, a void2d card face per card. Nothing under `src/void3d`, `src/void2d` or `src/gpu` changed, no ProgramKey bit, no shader. `setupCardTable(false)` makes the scene; `frameCardTable(frame, width, height)` draws one frame; `setupCardTable(true)` makes the same objects with every feature off, which is the test's control.

**What the sample exercises, row by row.**

| Row | In the sample |
|---|---|
| M33 kinds | `MaterialKind.Opaque` (poles) and `Alpha` (the highlight); the cards are premultiplied keys in an `AlphaAdd` pass. `AlphaKill`, `Add` and `SoftAdd` are not used |
| M34 sort layer | not used: the hand is ordered by M43 |
| M35 shadow map | a 1024 map on the sun (opacity 0.8, from behind the cards, so their shadows fall toward the camera); cards and poles cast (cards with `CullFront` shadow culling and a cut at half alpha), the board receives only |
| M35a keys | `LitTextured` with `normalMap` and `shadowed` (board), `emissive` and `shadowed` (bowls), `UnlitTextured` with `premultiplied` and `cutout` (cards) and with `dissolve` and `premultiplied` (the discard) |
| M36 | the discard card dissolves: a noise ramp texture, a threshold that rises over 20 frames, holds, and falls (`dissolveAt`), and an orange edge band in the material block, rewritten each frame through `writeUniforms`. UV transform, scroll and back texture are not used |
| M37 | the board's normal map (the stitch lines catch the sun) and an emissive map and strength on each torch bowl. The dissolve's edge is M36's edge colour, not an emissive map (gap 2) |
| M38 | two `ParticleEmitter`s: a cone shape, `initialSpeed` drawn per particle, linear damping and Godot's turbulence (strength, scale, drift, per-life influence), colour keys, a negative gravity. Box, ring, point and the sorted write are not used |
| M39 | not used: no file is loaded |
| M40 | a second camera node on layer 1 draws the highlight (a translucent slab 1.5 times a card, over the board around it) with a second forward preset whose clear is alpha 0; a void2d sprite composites the target premultiplied over the first view. The first camera's mask is layer 0, so the first view never draws it; `collectLightsFor` gives the overlay its own light block |
| M41 | a `WorldLabel` "TURN 2" behind the board, turned by `faceCamera` from the first view's basis each frame |
| M43 | the hand's five cards overlap in a row; every frame `writeOrders` writes five orders and, every 12 frames, swaps those of two neighbours, so the top card of the strip they share alternates with no new material. The cards are coplanar, so the order alone decides |

Besides these, a point light on each torch (with a stepped flicker through `setLightPower`), the sun as the one directional light, a perspective camera whose pose is a camera node, and a card as a void2d `Scene2D` (rounded rectangle and a letter) drawn into a target once and registered with `addTargetTexture`. The frame loop calls `refresh`, `refreshFor`, `collectLights`, `collectLightsFor`, the two `prepareFrame`s and the screen pass; its emitted C (`msc build tests/integration/cardTable.ms --emit=c`) has no `ArrayCopy`, string builder or allocation call in `frameCardTable`, `writeOrders`, `writeDissolve`, `flicker`, `stepTorches`, `advance`, `draw`, `tableView`, `overlayView`, `cardPoint` or `shadowOf`. `showOverlay` holds four `msDestroy` of reference-counted tile fields and runs its body only when the overlay target is made again. The stage `allocation` holds those functions and `showOverlay` (re-read after the gaps lane's APIs: still no copy or string builder); `check_array_copies` now also reads `src/examples`.

**The test.** `tests/integration/cardTable.ms` renders 22 frames at 640x480, grabs frames 8, 16 and 21, and checks relations between places in one image, not goldens:
- frame 8 (before the swap): at the strip two cards share, blue (the higher order) is on top; frame 16 (inside the swap): red is on top;
- frame 21: three board points are green over red and blue; the shadow of the first card's centre is darker than the board the same distance to its left (mean of a 5x5 patch, under 75 per cent); the discard's left part shows the board (green over red), its band at the threshold is orange (red at least 200, blue 100 under it) and its right part is the card's magenta; a patch above the highlighted card gains at least 60 in red over the patch above a plain card; at least 30 near-white pixels lie in the label's projected box; and at least 6 flame-coloured pixels lie in a box above each bowl;
- the control (`VOID_CARD_TABLE_CONTROL=1`) must fail on the swap, the shadow, the dissolved region, the edge, the overlay, the label and the flames; the stage requires each message.

Where each probe lies comes from `cardPoint` (a card's own unit coordinates through its world matrix), `shadowOf` (the sun's ray to the table) and the camera's `project`, so the numbers move with the scene. The thresholds are derived from the colours and lights, not measured.

**Gaps found.** The sample first worked around each in the example; the gaps lane closed eight (struck below, with the API the sample now uses) and the sample dropped the workarounds.

1. ~~A second preset's frame is consumed only by `drawToScreen`.~~ Closed: the sample calls `endPrepared(overlay)` after its `prepareFrame`, and composites with a void2d sprite.
2. ~~A dissolve key cannot be premultiplied or carry an emissive map.~~ Closed: the discard is an unlit `DISSOLVE:PREMULTIPLIED` material over a premultiplied card target. The edge is still M36's edge colour in the block; a lit `DISSOLVE:EMISSIVE` key would make it glow through M37 and the sample does not use it.
3. ~~A premultiplied card casts its whole quad.~~ Closed: the hand cards use the `PREMULTIPLIED:CUTOUT` key with a 0.5 threshold in the block (`cardBlock`), so a rounded card casts a rounded shadow and has a hard edge at half alpha.
4. ~~The shadow pass takes the main pass's culling.~~ Closed: cards keep the real back-face culling and say `withShadowCulling(ShadowCulling.CullFront)`, because the sun lights their back.
5. **A caster binds every texture role its material names.** Decided not a defect by the gaps lane (sokol validates only the slots a pipeline declares); the sample's bowls still do not cast, and no run has shown it.
6. **The shadow map's only integration test is orthographic.** Open, and the sample owns it: the sample is the first perspective use of `shadowBounds`, so the cut to a perspective frustum and the bias over a 30-unit far plane are reasoned, not seen.
7. ~~The composite tile holds the target's view.~~ Closed: `showOverlay` renews the tile when `overlay.targetEpoch` differs from the one it saw.
8. ~~A camera's pose lives twice.~~ Closed: the camera nodes are `addCameraAt(scene, root, camera)`.
9. ~~Particles need two-sided passes by hand.~~ Closed: the particle material is `Material.ofKind(Program.Particle, MaterialKind.Opaque)`, unculled by default. The cards and the discard keep the default culling.
10. ~~**Render order cannot interleave lists.**~~ Decided in "Follow-up stack (2026-10-08), as built": as in Heaps, three.js and Godot, the list is the material's phase; the discarded card is `Phase.Alpha` since `c43cb01`.
11. ~~The uniform pool is sized by the caller.~~ Closed: `uniformFloatsFor(2, 0, 1, poolKeys())`, one key per material the sample reserves (thirteen), so the pool is exactly the presets, the map and those blocks; a headless probe checked each key's floats against the blocks `block()` writes (4, 32, 8, 8, 8, 4, 8).
12. **No outline on the label.** Open, void2d's.

**Not exercised, on purpose or for want of a consumer.** M34's material layer, `AlphaKill`, `Add` and `SoftAdd`; M36's UV transform, scroll and back texture; M38's other shapes and the sorted write; M39's glTF; the pixel-art preset; M42, which is not in this tree.

**Acceptance, limited to what ran. The GPU did not run.** On `wt/void3d-gaps` `8ea587e`, `msc` v0.3.2 from the worktree, `MSC_NO_GLOBAL_CACHE=1`: `msc check` of the scene, the entry and the test is clean; `msc build` of `src/examples/mainCardTable.ms` and of `tests/integration/cardTable.ms` built and neither was run, since running opens a GPU window. The emitted C of the test was read for the functions in `CARD_TABLE_PATH_FUNCTIONS` (the same awk the stage runs): no `ArrayCopy` and no string builder in any. `gate3d.sh` was not touched by the move to the new APIs and passes `bash -n`; the gate, `gate.sh`, captures, goldens, Android and the web build did not run. So no pixel of the sample is evidenced: the order swap, the shadow (now through `CullFront` and a cut caster), the dissolve (now premultiplied), the overlay (now `endPrepared`), the label and the flames, and the sun, bias and colour numbers behind the thresholds, all wait for the native slot. The roadmap row is not flipped.

**Native acceptance, 2026-10-08.** On `507f17a` over void2d's `853365b`, Windows D3D11, BUILD
`99a851d7` unchanged throughout: `gate.sh` GREEN, golden 93/93; `gate3d.sh` 336 PASS / 3 known
skips, 1411 tests, and one FAIL, `card-table`, its first GPU run, on two bugs in the sample: the
discarded card drew a premultiplied dissolve without a premultiplied-over pass (M27 refuses it,
`StraightBlend`), and the second torch's flames left their box (turbulence re-bent every step, as
Godot does, at influence 0.08; a headless probe measured the drift; 0.02 now). `c43cb01` fixes
both in the sample alone; `card-table` with its featureless control, allocation and style rerun
alone GREEN, every other stage carrying over.

**The torches now take URG's own values** (`assets/torch/fire_light.tscn:27-41`): a sphere of
0.08, gravity 2.4 up, no initial velocity, turbulence strength 0.5 at scale 1.0, influence 0.1
(Godot's default) times a curve that is 0 until life 0.24 and 1 at life 1, life 1 s. A headless
probe of M38's emitter with exactly those values, 180 steps at 1/60 s, settles the question the
sample's first values raised (that the flames drifted because the port differs from Godot): at
x = -3.2 the mean rise is 0.40 without turbulence and 0.27 with it, sideways 0.03 and 0.07; at
x = 3.2, 0.40 and 0.32, sideways 0.03 and 0.09. With Godot's own settings the flames rise at
both torches, so the first values were the sample's, not a port defect. The sample no longer
exercises `initialSpeed` or damping; `particlesCheck.ms` holds both.

### Carried follow-ups, as built

Four items the M33-M44 reviews carried, settled by their references. Heaps is the checkout at
`2b84cc23`, three.js `d4ea9b9`; Bevy's source is not on this machine, so what is said of it is its
documented behaviour and is marked unread.

**1. The allocation stage counts every generated copy.**
- Reference: none needed; the stage reads the emitted C (`scripts/gate3d.sh` `check_array_copies`).
- Decision: M38's `TurbulenceCopy` held a Vec and passed a stage that grepped `ArrayCopy(` only. The
  stage now takes every `*Copy(` call in a frame-path function body, with the mangled suffix cut
  (`Vec3__M...Copy` is `Vec3`), and fails with the function and the call. `VEC_FREE_COPIES` is the
  allow-list: a struct that holds no Vec goes there with its reason. It is empty, because nothing
  needed it.
- Built: the widened check, the list, and a failure message that names both. Run alone on all nine
  entries (the driver is the gate with the stage list between `run_entries` and `run_android`
  replaced by `run_allocation`, run from `out/tmp`): **no offender in the current tree.** The check
  can fail: the world-label entry with `draw:claimTexture` and `mesh68ata:withUvs` added to its list
  fails on the `GpuTexture` and `TextureData` copies, which copy structs holding a Vec.
- Keyed by module (the review's follow-up): an entry is `module:Struct`, read from the mangled
  copy name (`Vec3__M…ZmathZmath3dOmsCopy` is `math3d:Vec3`, the module spelled as in the path
  lists), so a Vec-free struct allowed in one module does not admit a same-named one elsewhere.
  Controls on the world-label entry with `draw:claimTexture` added, BUILD `99a851d7`: no list
  fails naming `draw:GpuTexture` and `texture:TextureData`; those two keys listed pass; the bare
  names fail; the right structs under another module fail. The stage alone stays GREEN.
- Acceptance limited to what ran: the allocation stage alone, GREEN, before and after item 3;
  nothing else of the gate.

**2. A billboard that blends.**
- References: three.js `SpriteMaterial.js:107` (`transparent = true`), `sprite.glsl.js:68` (the only
  discard is `alphatest_fragment`, off at the default alphaTest 0), `WebGLState.js:674-675` (straight
  `NormalBlending` is `SRC_ALPHA, ONE_MINUS_SRC_ALPHA`); Heaps `h3d/mat/Material.hx:240-246`
  (`particles3D` props: `kind: Alpha`, no discard) via `h3d/parts/Particles.hx:38`. Both references
  blend a particle or sprite and cut nothing.
- Decision: the declared-key route, no new key bit. `withPremultiplied` is now allowed on
  `Billboard`; the billboard fragment stages of both presets drop the half-alpha `discard` under
  `PREMULTIPLIED`, unpremultiply the texel (`straightTexel`, M27), shade, and write `rgb * a, a`.
  The pass must be `BlendMode.AlphaAdd` (`StraightBlend` otherwise, M27), so the order is three's
  (convert, then re-premultiply at the output). The base `billboard` rows still cut at 0.5
  (`particle-alpha-tested` stays; its row names the exception).
- **Not built, and why:** a *straight-alpha* blended billboard, which is what Heaps' `Alpha` and
  three's `Sprite` literally draw. The base key cuts and there is no second bit to say "do not cut";
  turning the base into the blending one would change every existing billboard. A caller that wants
  fades premultiplies its texture and uses the new key; a render target (M27) is premultiplied
  already. A new bit, or flipping the base to blend with `CUTOUT` for the cut, is the m5 session's call.
- Built: rows `billboardPremultiplied` and `pixelArtBillboardPremultiplied` (declared keys 76 to 78),
  `programTable.h` and both shader headers regenerated, `programKeyCheck.ms` (the count, the new key
  keeps the billboard's blocks, texture and sampler masks and layout, and refuses any blend but
  premultiplied over), the `particle-alpha-tested` row. GPU readback
  `tests/integration/billboardBlend.ms` and the gate stage `billboard-blend`: a straight billboard
  cuts the quarter-alpha texel and draws the three-quarter one white; a premultiplied billboard of the
  same texels blends both over the backdrop within 2 per channel, in both presets; the control draws
  the second billboard straight and must fail. **Built (`msc build`) and not run.**
- Acceptance limited to what ran: `msc test src/test/programKeyCheck.ms`, and the billboard,
  renderer, draw, pipeline, dirShadow, lifetime and worldLabel check files, each green. No pixel was
  read; no capture or golden ran. The pixel-art billboard writes `fragNormal` under the colour's
  blend state as the textured premultiplied programs do (M32); unmeasured here.

**3. A world label's target grows only (M41 F4).**
- References: Heaps has no such target (`h2d.Object.drawTo` takes the texture the caller gives); the
  mechanism that exists for a quad that shows a rectangle of its texture is Bevy's `uv_transform`
  (M36).
- Decision: the label's material is `UnlitTextured` premultiplied with a UV transform, which M36 had
  left nameable and undeclared. Two rows are new (`unlitTexturedUvTransformPremultiplied` and its
  pixel-art twin, 78 to 80 declared keys, no bit). The mesh rewrite was not taken: there is no
  in-place mesh write, so it would be a release and a new upload per change. The block's scroll is
  zero, so `scrolls` is false and the label never asks for frames.
- Built: `redraw` takes the capacity as `grown(target size, needed)`, resizes only to that (a
  same-size `resize` of a live target is a no-op, so the context-loss rebuild is unchanged), prepares
  the 2D scene at the capacity size and draws the text at the target's top left with everything else
  cleared; **no scissor and no void2d change.** `uvOfSubRect` gives the scale (used over capacity)
  and, where the origin is not top left, the `1 - scaleV` offset that keeps the text's rows at the
  top of a flipped target; `writeBlock` writes them into the moving block, which also holds the tint.
  The node's scale is the used size over `pixelsPerUnit`, so the world size and the anchor are the
  text's, not the capacity's. `LABEL_PAD` still keeps the filter's bleed at the sub-rect's edge in
  transparent texels. The block is `MOVING_UNLIT_MATERIAL_UNIFORM_LENGTH` (32 floats) per label.
- What it costs: the image never shrinks, so one long text keeps its capacity until the label closes.
- Tests: `worldLabelCheck.ms` (grow-only, the sub-rect's uv for both origins, the moved quad's
  corners land on the target's top rows and left columns). `tests/integration/worldLabel.ms` gained a
  stage: "T", turned camera, "TT" (grows), "T" again (target width unchanged, used width and text
  pixels as in stage 0, nothing of "TT" outside the quad), tint. **Built and not run.** `writeBlock`,
  `uvOfSubRect` and `grown` joined the allocation stage's world label list; the stage ran GREEN.

**4. Wrapped frame time.**
- References: Bevy's `GlobalsUniform.time` wraps to 0 after an hour (`bevy_render/src/globals.rs`:
  **unread**, the documented behaviour only); Heaps' `RenderContext.time` accumulates and never wraps
  (M36). Derived, not measured: float32 spacing at 3600 s is 2^-12 s and at one day 2^-7 s, so a
  scroll of 1 UV per second over a 256-texel texture steps by 2 texels after a day; the CPU time is
  float64 and is narrowed only in the block.
- Decision: Heaps stays the default and Bevy's wrap is opt-in per renderer, because a scroll that is
  not a whole number of repeats per wrap jumps once when the shader time returns to 0, and a caller
  who runs for hours chooses that against the precision.
- Built: `Renderer.timeWrap`, `setTimeWrap(renderer, seconds)` (0 turns it off; a negative or NaN
  value stops by name), `frameTime(time, wrap)`, which wraps in float64 before the narrowing and is
  what `beginFrame` writes. `time` itself is not wrapped. A preset's core is where the setter is
  called. Tested headless for `frameTime` and the setter; a frame through `beginFrame` needs the GPU
  and did not run.
- Acceptance limited to what ran: `msc test src/test/programKeyCheck.ms`, with the one test above.

**Not done:** the straight-alpha blended billboard (item 2); Bevy's `globals.rs` read.

**Gate acceptance, D3D11 only.** The pair on `beb641cb` over main `7d61971a`, BUILD `99a851d7`
throughout: `gate.sh` GREEN (golden 100/100, GL core 98/98, 7 known skips); `gate3d.sh` 332 PASS
and three FAILs, each on a path no GPU had run: `billboardBlend` expected white from a
premultiplied texel under the straight key (the straight billboard now reads a straight-alpha
texture, `dd8bb82d`); the gate counted four world-label stages where the tint stage made five
(`96903379`); the card table budgeted its label under the label's old key, so the UV-transform
block did not fit (`Uniforms`; the sample now asks `worldLabel.ms` for `labelKey()`, `d75a235a`).
The three touch tests, the sample and gate3d.sh, nothing gate.sh reads. Rerun on `d75a235a`, same
BUILD, the stages they reach: shaders, pending, tests 1423/1423, billboard-blend (both presets
and the straight control), world-label (both presets and both controls), card-table (and its
featureless control), allocation and style, all GREEN. GLES3, web and Android NOT RUN.

### MikkTSpace tangents, as built

**What changes for the author.** `addTangents` now derives the tangents glTF asks a loader to
generate when a file carries none (glTF 2.0 section 3.7.2.1): MikkTSpace, the algorithm Blender
bakes normal maps against, so a baked map lights the same here across seams and mirrored islands.
The call, its errors and a file's own `TANGENT` path (`addGivenTangents`) are unchanged. What can
change is the count: a vertex whose triangles disagree on its tangent is split, so the result and
`vertexCount()` may exceed the vertices built, and the index list is re-pointed.

**References.** The algorithm is the reference implementation itself, vendored like stb and
nanosvg: `mmikk/MikkTSpace` (zlib), since 2026-10-27 transliterated to `src/void3d/mikkTangents.ms`
(see "Mikk zero-shift UB"), which only reads the flat interleaved vertices and writes one tangent
per triangle corner. Its header (`mikktspace.h`, `m_setTSpaceBasic`) says the results are per
corner and that overwriting them through an existing index list gives incorrect results. Godot
(`SurfaceTool::generate_tangents`, `scene/resources/surface_tool.cpp`) and Bevy
(`bevy_mesh/src/mikktspace.rs` `set_tangent`) write per index anyway; three.js
(`BufferGeometryUtils.computeMikkTSpaceTangents`) de-indexes the geometry and keeps it so. This
follows the header and three.js, then welds back: `meshData.ms` keeps one vertex while its corners'
tangents agree bit for bit and appends a copy for each distinct tangent, which is the de-indexed
result with its duplicates shared, so a mesh with no seam keeps its vertex count. w is the negated
MikkTSpace sign, as three.js' `negateSign` (default true, "including glTF") and Bevy's flip after
generation; the flat-quad test pins it at 1 as before.

**Built and run.** BUILD `99a851d7`, msc v0.3.2, Windows: `src/test/meshDataCheck.ms` 330/330 and
the headless entry `src/test/index.ms` 1417/1417. New test: two quads sharing a mirror seam split
6 vertices into 8, each side keeping its own tangent; the same test on the old Lengyel sum fails
(the shared vertices average to zero). The old "mirrored" fixture reversed the winding instead of
mirroring the UVs, which MikkTSpace reads as a back face; it is now counter-clockwise with u
reversed.

**Gate acceptance, D3D11.** On `c6cc579a` over main `1708be22`, BUILD `1090f789` before, between
and after: `gate3d.sh` GREEN, 339 PASS with the 3 known skips (tests 1429/1429; the normal-map
`map-material` and `card-table` stages hold their captures, so the flat board did not move);
`gate.sh` GREEN (golden 107/107, 7 known skips). A first pair is not counted: msc synced from
`99a851d7` during its `gate.sh` (its `gate3d.sh`, wholly on `99a851d7`, was also GREEN).
**Web.** `build-web.sh`'s default entry (`main2d.ms`) imports no `meshData`, and on
`1090f789` it stops in void2d's `textLayout.ms` (routed to void2d). A void3d-only probe that
calls `addTangents` (`VOID_WEB_ENTRY=out/tmp/mikkWeb/mikkWeb.ms`) built, compiled and linked
`mikktspace.c` (the C, before the port) for both the WebGPU and the WebGL2 build, and each wasm run under node printed
`ok, tangent x 1 w 1`, as native. Not run: a browser page, GLES3 and Android.

### Follow-up stack (2026-10-08), as built

**1. Render order across the opaque and alpha lists: decided, no new mechanism.** What changes for
the author: nothing in the API. To draw an opaque-looking surface among translucent ones in an
order the caller picks, give its material `Phase.Alpha` with an opaque render state (depth write,
no blend); `renderOrder` then interleaves it with the alpha items. An order never moves an item
between phases. References, all read: Heaps draws its passes in a fixed sequence, `default`, then
`alpha` back to front, then `additive` (`h3d/scene/fwd/Renderer.hx:80-82`), and its `Pass.layer`
sorts inside a pass; three.js renders the opaque, transmissive and transparent lists one after
another (`src/renderers/WebGLRenderer.js:2001-2003`), its `renderOrder` sorts inside each, and an
object enters the transparent list by `material.transparent`, not by its opacity; Godot's
`render_priority` (`scene/resources/material.cpp:64`) orders transparent materials only. All three
put the cross-list choice on the material, which is void3d's phase; the sample already does it,
since `c43cb01` its discarded card is `Phase.Alpha`. Pinned by `src/test/renderOrderCheck.ms`
("an order interleaves only inside a phase; …"): an opaque-phase item with the highest order stays
alone in the opaque list, and an opaque-state item in the alpha phase swaps places with a blended
one as their orders swap. Ran: that file, 306/306, BUILD `1090f789`.

**2. KHR_texture_transform in the glTF loader.** What changes for the author: a glTF material
whose textures carry `KHR_texture_transform` (offset, rotation, scale) now loads and draws through
the UV transform key, where before it was refused; a file may also list the extension in
`extensionsRequired`. References: the extension's README (KhronosGroup/glTF `8e691206`,
`extensions/2.0/Khronos/KHR_texture_transform`: translation × rotation × scale, defaults 0, 0,
1); Bevy `fd980635` keeps one `uv_transform` per material, taken from the base colour texture, and
warns when another texture's differs (`bevy_gltf/src/loader/mod.rs:1301-1350`,
`gltf_ext/material.rs:131-150`), building it as `Affine2::from_scale_angle_translation(scale,
-rotation, offset)` (`gltf_ext/texture.rs:59-65`); three.js reads the same negated rotation through
`Texture.rotation`. void3d has one UV transform per material too (M36's `movedUv`, the matrix and
offset of the moving block), so the loader follows Bevy, with two differences on purpose: a texture
whose transform differs from the material's other textures is refused (`UnsupportedMaterial`)
rather than drawn with the wrong one, and the extension's `texCoord` override is held to 0 as the
textureInfo's is. Tangents (MikkTSpace) are derived from the untransformed UVs, as Bevy and
three.js do. Declared keys: the plain lit textured key with a UV transform is declared in both
presets, with and without shadows; a transformed material that is also emissive, normal-mapped or
cut is refused by `addGltfAssets` as `UndeclaredProgram` before anything is made, and each such
pairing is one row of `programKeys.txt` when a file needs it. Pinned by `gltfMaterialCheck.ms`
(the base colour's transform reaches the key and the block, the rotation's sign, a shared
transform loads and a differing one is refused, `extensionsRequired`); 329/329, BUILD `1090f789`.

**4. A perspective shadow test outside the sample.** What changes for the author: nothing; the
shadow map's perspective path, until now evidenced only by the card table sample, has tests of its
own. `shadowBounds` (Heaps' `calcShadowBounds`, Dynamic with autoShrink) cuts the casters to the
light-space box of the camera's eight frustum corners at NDC z 0 and 1, which are the near and far
planes because the perspective projection maps depth to [0, 1] (`cameraCheck.ms`). CPU, in
`dirShadowCheck.ms`: a caster off to the side at depth is kept by the perspective frustum's spread
and cut by the integration test's orthographic view, one at the near plane is kept, one past the
far plane is cut (311/311, BUILD `1090f789`). GPU: `tests/integration/dirShadow.ms` takes
`VOID_DIR_SHADOW_PERSPECTIVE=1` (a 0.6 rad perspective camera on the same pose), and the gate's
`dir-shadow` stage runs it in the core preset with its detached control. The pixel-art preset is
left out: its post pass under a perspective camera is PENDING3D `pixel-art-depth-orthographic`, a
known gap a shadow test should not measure. Not run yet: the GPU stage.

**3. A straight-alpha blended billboard: the cutout bit, re-meant on billboards.** What changes
for the author: a billboard material cuts at alpha 0.5 only when its key has `cutout`
(`ProgramKey.of(Program.Billboard).withCutout()`, or `Material.ofKind(Program.Billboard,
MaterialKind.AlphaKill)`); without it the billboard writes its colour and alpha as they are and
blends as its render state says, so `ofKind(Program.Billboard, MaterialKind.Alpha)` is Heaps'
`Alpha` and three.js' `Sprite` (straight colour, `SRC_ALPHA, ONE_MINUS_SRC_ALPHA`). This is the
meaning the cutout bit already has on the lit and unlit programs and Heaps' `refreshProps` gives
`AlphaKill` against `Alpha` (`h3d/mat/Material.hx:265-283`, M33). Every caller that relied on the
old always-cut billboard now names the cutout key: the campfire's grass and flames and the tests;
`billboardCutout` and `pixelArtBillboardCutout` are declared (88 keys). The cut stays at the fixed
0.5 the billboard always used, so `addMaterial` asks no alpha kill of a billboard block, and
particles still always cut (`kindOnParticle` replaces the `kindOnBillboard` abort). In the pixel-art
preset an uncut, unpremultiplied billboard writes its alpha (the cut one still writes 0, the
outline mask the post pass reads). Captures: the sokol-shdc output of the new cutout programs is
byte-identical to the old base billboard's on every backend, and only the base billboard's six
fragment shaders changed (an array-by-array diff of both headers), so the campfire and particle
captures are expected unchanged; the gate pair proves it. `tests/integration/billboardBlend.ms` adds
a straight-alpha billboard checked against the same over-backdrop arithmetic as the premultiplied
one. PENDING3D `particle-alpha-tested` now covers particles only. Ran: headless entry 1435/1435,
the abort program; not run: the GPU stages.

**Gate acceptance, rows 1-4, D3D11.** On `1c477b15` over main `317aea8c`, BUILD `1090f789` before,
between and after: `gate3d.sh` GREEN, 339 PASS with the 3 known skips (tests 1435/1435); every
campfire and particle capture byte-identical to its baseline, as row 3's shader diff predicted,
`billboard-blend` with the straight billboard in both presets, `dir-shadow` with the perspective
case and its control; `gate.sh` GREEN (golden 107/107, 7 known skips). Not run: GLES3, web and
Android. Row 5 lands separately, after void2d's outline lane.

**5. A label outline.** What changes for the author: `setLabelOutline(label, width, color)` puts
void2d's label outline (`NodeRef.setOutline`, void2d's outline lane) around a world label's text;
a width of 0 clears it. It needs the build flag void2d's outline needs, `-d:voidTextOutline`;
without it a width above 0 stops by name in void2d, so void3d carries no `when` of its own. The
label's target is padded by the width (`LABEL_PAD` plus its ceiling, each side), so the outline
is not cut at the target's edge and the quad grows with it. Reference: Godot `e7b12e7492`
`scene/3d/label_3d.cpp`, `outline_size` in pixels and `outline_modulate`, drawn only when the
colour's alpha and the size are both above 0 (`:612`), which void2d's `outlineWidthOf` matches;
Godot draws glyph quads in the world, so the padding is this layer's own consequence of drawing
through a target. Test: `tests/integration/worldLabel.ms` with `VOID_WORLD_LABEL_OUTLINE=1`, built
with the flag, draws a blue outline of width 3 around the white T and checks the padding, the
untouched margin, the text and the outline pixels in both presets; the bare build stops by name.
Ran: `msc check` of the test with and without the flag; not run: the GPU stage.

Acceptance, D3D11: the pair on `dc27350d` (outline and HDR stacked on main `d5d09498`), BUILD
`1090f789` before, between and after: `gate3d.sh` 343 PASS with the 3 known skips, the
`world-label` outline stage GREEN in both presets with the bare build stopping by name, every capture
byte-identical; `gate.sh` GREEN (golden d3d11 120/120).

### void3d on GL core (glsl430), as built

**What changes for the author.** void3d builds for `VOID_GLCORE`, the desktop GL 4.3 backend Void's
platform table gives Linux, where every such build used to stop at `src/void3d/shaderBackends.h`.
Build with void2d's flags, `-d:voidGlCore --passC=-DVOID_GLCORE` (`scripts/golden.sh --backend gl`).

**Mechanism: the existing one.** `scripts/regen-shaders.sh` adds `glsl430` to void3d's language
list (`LANGS`, read from `SHDC_LANGUAGES` in `src/shader/program.ms`), so `shader3d.glsl.h`, `pixelArt3d.glsl.h` and `gpuCopy.glsl.h` carry a GL core
program for every declared key; sokol-shdc's `--ifdef` output keeps each backend's text behind its
own define, so other backends compile nothing more. Every array the headers held before is
byte-identical (an array-by-array diff); only glsl430 arrays were added. The backend differences the
renderer must respect were already queried rather than assumed: depth range and row order, each one on every backend
since 2026-12-24 ([SHADER-IR.md](SHADER-IR.md)). No `src/gpu` change.

**Evidence.** The D3D11 capture bytes are not GL's, so GL is judged as void2d's GL core row is,
by checks that read their own thresholds: the gate's `gl-core` stage builds `alphaKill`,
`billboardBlend`, `cardTable`, `dirShadow`, `mapMaterial`, `movingMaterial`, `mrtBlend`,
`renderOrder`, `sortLayer`, `targetTexture` and `worldLabel` for GL core and runs each in the core
preset and, where it has one, the pixel-art preset, every run printing its `PASS` line; the object
cache is evicted around the GL builds (the cache ignores the backend define's headers). Ran: the GL
core builds of `billboardBlend`, `dirShadow` and `cardTable` link. Not run: any GL frame.

**Acceptance, GL core.** The first run of the `gl-core` stage stopped in `src/gpu/door.c`: its slot
reflection always read the D3D11 desc, which a GL core build does not carry ("program 21 carries no
D3D11 shader desc"). `dba64872` reflects the compiled backend's desc instead (only stages and block
sizes are read, the same on every backend; no `SOKOL_*` define is a compile error), a D3D11 build
reading the same desc as before. Rerun on `dba64872`, BUILD `1090f789`: `gl-core` GREEN, 22 readback
runs of 12 checks on `VOID_GLCORE`, headless 1452/1452.

### M45 as built: exposure and a linear tone map

**What changes for the author.** `setExposure(renderer.core, stops)` exposes the scene: every scene
program (lit, lit textured, unlit textured, billboard and particle, both presets) multiplies its
decoded colour by `exp(stops)`, saturates it and encodes it again. Stop 0, the default, leaves every
pixel as it was. URG's Godot exposure of 1.5, a linear multiplier, is `Math.log(1.5)` here.

**References, read.** Heaps `b9aa6dcb`: `h3d/scene/pbr/Renderer.hx:105-190` keeps `exposure` and
`toneMode` on the renderer; `h3d/shader/pbr/ToneMapping.hx` sets `exposureExp = Math.exp(exposure)`
(stops of e, default 0) and its mode 0, linear, is `saturate(rgb * exposureExp)`, run as a
`ScreenFx` over the PBR renderer's HDR target. three.js `d4ea9b9`
`src/renderers/shaders/ShaderChunk/tonemapping_pars_fragment.glsl.js`: `LinearToneMapping` is
`saturate(toneMappingExposure * color)`, renderer-wide, applied per fragment in every material that
includes `tonemapping_fragment` (unlit `meshbasic` and `sprite` included) unless the material sets
`toneMapped = false`. Godot's Environment tonemap applies to all of 3D. Heaps owns the API: its unit
and its name, and Linear as the one `toneMode`.

**Where it diverges from Heaps, and why.** Heaps exposes the HDR frame in one post pass; void3d's fwd
port has no HDR target (its targets hold gamma-encoded bytes), so the exposure runs per fragment as
three.js runs it: a `toneMap` block (`shader3dBlocks.glsl`) after each program's shading and before
any premultiply, reading the multiplier from the renderer's frame block (`FRAME_EXPOSURE`, beside
`FRAME_TIME`), which every scene program now declares; the draw path already binds pass-wide blocks
by declaration (`blockFits`), so nothing else moved. Consequence: blended layers are exposed and
saturated one by one before they blend, so an overlap of translucent or additive layers clips per
layer, where Heaps' post pass clips the sum. `tests/integration/exposure.ms` pins it: a 0.9 grey at
half alpha over a 0.2 grey, at a multiplier of 1.5, reads the per-layer value, which differs from the
exposed sum by more than five levels. The upgrade trigger is an HDR target: with one, the exposure
moves into a post pass the Heaps way.

**Byte identity at the default.** The block returns the colour untouched when the multiplier is
exactly 1 (`exp(0)`), so at stop 0 every capture is expected byte-identical; the gate proves it.

**Not built, recorded.** Heaps' Reinhard, Filmic and PBR Neutral curves; three.js' per-material
`toneMapped = false`. The HDR target came after, opt-in: see "HDR scene target, as built".

**Ran.** Headless `programKeyCheck.ms` 327/327 (the frame block's slot in every scene program, the
multiplier exactly 1 at stop 0); `msc check` of the integration test. Not run: the GPU stage, the
captures.

**Acceptance, D3D11.** The stack pair on `533c3286` over main `d8305a21`, BUILD `1090f789`
throughout: `gate3d.sh` 340 PASS with the 3 known skips (tests 1452/1452), every capture byte-identical
at stop 0, the `exposure` stage GREEN in both presets (the frame block bound on slot 6 by every scene
program drew no validation stop); `gate.sh` GREEN (golden 117/117, 8 known skips).

### HDR scene target, as built

**What changes for the author.** `ForwardRenderer.createHdr(context, background)` makes a forward
preset whose scene draws into an Rgba16f target: blending happens in linear light, a sum of additive
layers above 1 survives, and `setExposure` exposes that sum in one tone map pass before the colour
target, the Heaps way. `colorTarget` stays the Rgba8 image `drawToScreen` copies and an
`endPrepared` caller composites, so nothing downstream changes. The context needs
`FORWARD_HDR_UNIFORM_LENGTH` floats. `ForwardRenderer.create` is untouched and remains the default:
every LDR capture is expected byte-identical. A device that cannot render Rgba16f (GLES3 or WebGL2
without a color-buffer-float extension) gets `ForwardError.HdrUnsupported` at creation, with no
LDR fallback; createHdr asks the device, so it runs after `gfxSetup`.

**References, read.** Heaps `b9aa6dcb` `h3d/scene/pbr/Renderer.hx`: `hdr` is RGBA16F (`:650`, RGB10A2
under MRT_low), `ldr` the default format (`:651`); lighting, forward and forwardAlpha draw into hdr
(`:841-850`), then `setTarget(ldr); tonemap.render()` (`:864-870`), a ScreenFx whose
`hdrTexture` is hdr (`:788`); AfterTonemapping and overlays draw on ldr.
`h3d/shader/pbr/ToneMapping.hx`: `color.rgb *= exposureExp`, mode 0 `saturate`, then the gamma
encode, the alpha passed through. sokol renders RGBA16F on Metal, D3D11, GL core and WebGPU, on
GLES3/WebGL2 only with EXT_color_buffer_(half_)float (`sokol_gfx.h` `_sg_gl_init_pixelformats_*`).

**As built.** The door gained `PixelFormat.Rgba16f` and `formatRenderable(format)` (approved
NEW MECHANISM, its own commit). The scene programs stay one set: the frame block's `FRAME_LINEAR`
(`frame.z`) tells `toneMap` (`shader3dBlocks.glsl`) to return the colour decoded and unclamped,
skipping M45's per-fragment exposure, so no key bit was added; `Renderer.linearOutput` writes it,
set by the preset. The tone map is the core's `(Post, Core)` key (`programKeys.txt` row `toneMap`,
`toneMapFs` in `shader3d.glsl`), drawn by `drawScreen` like the pixel-art Post stage, with its own
4-float block (`TONE_MAP_UNIFORM_SLOT`, the exposure multiplier in `ToneMapParams.toneMap.x`) and the hdr
target bound as its texture. The HDR target clears to the background decoded
(`linearBackground`). The encode is ColorSpaces' exact sRGB pair, as everywhere in void3d, not
Heaps' `pow(1/gamma)`, so at exposure 0 an opaque scene reads as the LDR preset does, within the
half-float step.

**Where it diverges from Heaps, and why.** Heaps' pbr renderer is always HDR; here it is opt-in per
preset, because Rgba16f doubles the scene's colour bandwidth (8 B/px plus one full-screen pass)
and WebGL2 may not have it. Built with Linear (mode 0) only; the other curves followed (see "Tone
curves, as built").

**Cost.** One Rgba16f target the scene's size, one more full-screen pass per frame, a 4-float
block, one material.

**Not built, recorded.** Bloom followed (see "Bloom, as built"); the web stages (web3d is red on the compiler card, and WebGL2
needs the extension query to pass).

**Ran.** Headless `programKeyCheck.ms` 330/330 (the `(Post, Core)` key declared, 89 keys, its block
length read off the shader desc, the refusal by name before any reservation, the tone map block and
material, `linearBackground`); `msc check` and `msc build` of `tests/integration/hdr.ms`; the
regenerated headers change only the scene programs' fragment sources (287 arrays: the toneMap
branch) and add `toneMap`'s. Not run: the GPU stages `hdr` and `gl-core`'s `hdr` (three exposures:
1, 1.5, 0.4; the overlap pinned against a blend of encoded colours, the additive sum at 0.4 against
a target clipped at 1), the captures.

**Acceptance, D3D11 and GL core.** The pair on `dc27350d` over main `d5d09498`, BUILD `1090f789`
before, between and after: `gate3d.sh` 343 PASS with the 3 known skips (tests 1459/1459), every
capture byte-identical with HDR off, the `hdr` stage GREEN at all three exposures, `gl-core` 23
readback runs of 13 checks with `hdr` among them; `gate.sh` GREEN (golden d3d11 120/120). The same
slot ran the web probe of the compiler card in headless Chrome on WebGL2: module state read
`length 3` at top level and `length 0` in both sokol callbacks, confirming
`.inbox/compiler/2026-10-09-emcc-main-destroys-globals-before-frame-loop.md`; the web stages stay
red until it is fixed.

### Tone curves, as built

**What changes for the author.** `setToneMode(renderer.core, ToneMode.Reinhard)` (or `Filmic`,
`Neutral`) picks the curve the exposed colour goes through, after `setExposure`. In an HDR forward
preset the curve runs once in the tone map pass, over the blended sum; in the LDR presets (forward
and pixel-art) it runs per fragment, per layer, as M45's exposure does. `ToneMode.Linear` stays the
default, so nothing changes until a caller asks.

**References, read.** Heaps `b9aa6dcb` `h3d/shader/pbr/ToneMapping.hx`: `mode` 0 linear `saturate`,
1 Reinhard `c / (c + 1)`, 2 Filmic `saturate((c(ac + b)) / (c(cc + d) + e))` with
a..e = 2.51, 0.03, 2.43, 0.59, 0.14 (its constructor), 3 Khronos PBR Neutral (start compression
0.76, desaturation 0.15); all after `color.rgb *= exposureExp`. `h3d/scene/pbr/Renderer.hx:105`
(`toneMode : TonemapMap = Reinhard`), `:774-787` (the mode numbers, the Filmic props).

**As built.** One `toneCurve` block (`shader3dBlocks.glsl`) holds the switch, shared by the
per-fragment `toneMap` block and `toneMapFs`. The core's `toneMode` reaches the scene programs at
`FRAME_TONE_MODE` (`frame.w`, the frame block's free lane, no length change) and the tone map pass at
`ToneMapParams.toneMap.y` in its own block. `ToneMode`'s members are ToneMapping's mode numbers, pinned by
`programKeyCheck.ms`. The per-fragment fast path returns the colour untouched only at exposure 0 and
the linear curve, so every capture is expected byte-identical.

**The background, in both kinds of preset.** Heaps clears `hdr` and tone maps it with the scene
(`h3d/scene/pbr/Renderer.hx:841-870`). The LDR presets clear to `toneMappedBackground`, the same
exposure and curve on the CPU (`toneMap.ms` `toneCurved`, the GLSL block's twin, which the GPU
stages compare against), each frame; at exposure 0 and Linear the background is used as given. A
background is premultiplied by its alpha (M40). In an HDR preset the target therefore holds
premultiplied linear colour, and `toneMapFs` unpremultiplies (alpha clamped to 1, as an Rgba8
target saturates it), curves, encodes and premultiplies again, so a transparent target composited
by an `endPrepared` caller has the edges an LDR preset gives it.

**Where it diverges from Heaps, and why.** Heaps defaults `toneMode` to Reinhard; void3d keeps
Linear, so existing scenes and captures do not move and a curve is an explicit choice. Filmic's a..e
are Heaps' defaults, fixed: the props that edit them are not built. In the LDR presets the curve
runs per layer before blending (M45's divergence, unchanged); the HDR preset runs it over the sum,
the Heaps way.

**Ran.** Headless `programKeyCheck.ms` 331/331 (mode numbers, the linear default, setToneMode);
`msc check` and `msc build` of `tests/integration/hdr.ms` and `exposure.ms`; regen changes only the
scene programs' and `toneMap`'s fragment sources (294 arrays). The GPU stages are written, not run:
`hdr` adds Reinhard, Filmic and Neutral at a multiplier of 0.6, each region against the Heaps
formula (`tests/integration/toneCurves.ms`, on greys), the overlap (0.25 linear) and the additive
sum (1.22 linear, above 1) against the linear curve, at least 10 levels apart; `exposure` adds
Reinhard per layer at 1.5 in both presets.

### Pixel-art HDR, as built

**What changes for the author.** `PixelArtRenderer.createHdr(context, settings, look)` is the
forward preset's opt-in for the pixel-art preset: the scene and translucent passes draw into an
Rgba16f target, and the tone map (exposure and curve) writes the Rgba8 `colorTarget` before the post
pass, so outline, fog, palette and blit read encoded colour as they always did. The context needs
`PIXEL_ART_HDR_UNIFORM_LENGTH` floats; `PixelArtError.HdrUnsupported` is the same refusal by name.
`create` is untouched.

**References, read.** Heaps' pbr Renderer as in "HDR scene target, as built": tone mapping writes
`ldr`, and the AfterTonemapping and overlay passes draw on it; the pixel-art post pass is one of
those, so it moves after the tone map.

**As built.** The HDR target, the tone map block and material, and their prepare, draw and close
moved out of the forward preset into `ToneMapPass` (`src/void3d/toneMap.ms`), which both presets
hold (null for an LDR one), with `linearBackground` beside it. The pixel-art preset adds
`Stage.ToneMap` after `Stage.Scene` in its stage plan (`planStages(settings, hdr)`), and its scene
attachment becomes the HDR target, cleared to the background decoded; the normal target, depth,
post and blit are unchanged. The scene programs write linear through the same `FRAME_LINEAR`.

**Cost.** As the forward preset's, at the low-res size.

**Ran.** Headless `src/test/index.ms` 1461/1461 (the refusal before any reservation, the pool
length, the stage plan with and without post, close releasing all three materials); `msc build` of
`tests/integration/hdr.ms`, which now runs in both presets (`VOID_HDR_PIXEL_ART`, gate3d and gl-core
both). Not run: the GPU stages.

**Acceptance, D3D11 and GL core, for the tone curves, pixel-art HDR and the review fixes.** The pair
on `e3941c8f` over main `6ef480fd`, BUILD `1090f789` before, between and after: `gate3d.sh` 345
PASS with the 3 known skips (tests 1472/1472), every capture byte-identical; `hdr` GREEN in both
presets (Linear at three exposures, Reinhard, Filmic and Neutral against `toneCurved`, the
transparent edge against the LDR value); `exposure` GREEN in both presets with Reinhard per layer
and the tone mapped background; `gl-core` 24 readback runs of 13 checks; aborts3d
`linear.intoEncoded` and `encoded.intoLinear` stop by name; `gate.sh` GREEN (golden d3d11
120/120). Not shown: the new GPU pins red on the old shaders, which only the computed gaps in the
tests (5 levels or more) stand for.

### Bloom, as built

**What changes for the author.** `setBloom(preset, BloomSettings.natural())` on an HDR preset
(forward or pixel-art) blooms the HDR target before the tone map; `setBloom(preset, null)` turns
it off and frees its mips. Off is the default and leaves every frame as it was. The settings are
Bevy's: `intensity`, `lowFrequencyBoost`, `lowFrequencyBoostCurvature`, `highPassFrequency`, a
soft `threshold` with `thresholdSoftness` (0, the default, blooms everything), `compositeMode`
(`EnergyConserving`, the default, or `Additive`) and `maxMipDimension`. An LDR preset, or settings
out of range, stop by name. **NEW MECHANISM** against Heaps, approved by void-manager 2026-10-09:
`h3d` has no bloom (only `h2d.filter.Bloom`; the one Heaps' projects use is `hrt/prefab/rfx/Bloom.hx`
of HeapsIO/hide, a blurred copy added in the tone map), so Bevy owns the shape.

**References, read.** Bevy `157e1ce6bc66fadca9f57260c18a16d743c11ed5`
`crates/bevy_post_process/src/bloom/`: `bloom.wesl` (`soft_threshold` :23, `karis_average` :40,
`sample_input_13_tap` :48-125 with Karis' groups at :113, `sample_input_3x3_tent` :142,
`downsample_first` :170, `upsample` :191); `mod.rs` (the texture format :41, the passes :184-270,
one texture per mip on WebGL :286-312, the mip count and size :326-340, `compute_blend_factor`
:486-500); `upsampling_pipeline.rs` (the composite blends :74-121, the TODO to carry the factor in
alpha :86); `settings.rs` (`NATURAL` :132-145, the threshold precomputations :243-251).

**As built.** `src/void3d/bloom.ms` holds `BloomSettings`, the CPU halves (`bloomMipCount`,
`bloomMipWidth`, `bloomBlendFactor`, `thresholdOf`, `upsampleState`) and `BloomPass`, which
`ToneMapPass` owns, so both presets have it from one place and it runs in `ToneMapPass.draw`
before the tone map. Three screen programs (`BloomDownsampleFirst`, `BloomDownsample`,
`BloomUpsample`, core preset, fullscreen layout; `shader3d.glsl`) each read one 12-float block:
source and target texels, the blend factor, the threshold. Per frame, at mip_count = 8 for the
default 512: the first downsample from the HDR target into mip 0 (13 taps, Karis, the 0.0001 floor,
the threshold when it is above 0), seven downsamples, seven upsamples onto the mip above, and the
final upsample onto the HDR target: 16 fullscreen passes. Mip 0 is the frame scaled to a height of
`maxMipDimension`, each next mip half. The three materials and blocks are reserved with the HDR
preset (`TONE_MAP_PASS_BLOCKS`); the mips are allocated by the first frame with bloom on and
follow the HDR target's size and GPU context.

**Where it diverges from Bevy, and why.**
- Rgba16f mips, not Rg11b10Ufloat: the door has Rgba16f and no Rg11b10 format, and adding one is a
  `src/gpu` change; the cost is twice the memory.
- One render target per mip, as Bevy's own WebGL path: the door makes no mip-level views.
- The blend factor rides in the upsample's alpha, colour blended One / OneMinusSrcAlpha (energy
  conserving) or One / One (additive), alpha Zero / One: sokol has no per-draw blend constant, and
  Bevy's TODO names this path. The HDR target's alpha is untouched, so a transparent target
  composited by an `endPrepared` caller keeps its edges (bloom light over alpha 0 is dropped by
  the tone map's unpremultiply).
- The threshold is a uniform test, not a pipeline variant (`USE_THRESHOLD`); no anamorphic `scale`
  and no viewport sub-rectangle.

**Cost at 1280×720.** Mips from 910×512 down to 7×4, about 621k pixels, ≈ 5.0 MB at 8 B/px
(Bevy's format: 2.5 MB); 16 passes, the first reading the full HDR target at 13 taps, the rest
under a quarter of the frame each. With bloom off: no mips, no passes, 36 pool floats and three
materials held.

**Ran.** Headless `src/test/index.ms` 1477/1477 (`bloomCheck.ms`: the mip count and size, the
blend factors and threshold precomputations against Bevy's formulas evaluated apart, the upsample's
blend state, setBloom on and off; the 92 declared keys and the bloom blocks' lengths in
programKeyCheck); aborts3d `bloom.ldr` in both presets and `bloom.settings` stop by name;
`msc build` of `tests/integration/bloom.ms`; the regenerated headers add the three programs and
change no existing array. Acceptance criteria, now measured below: the GPU stage `bloom`
(gate3d, both presets, and gl-core) checks that a bright square's light falls off with distance
and evenly on four sides, energy
conserving keeps the frame's light within -15%..+5% where additive adds 10% or more, bloom set off
again draws the off frame byte for byte, and a half-transparent layer over a transparent clear
keeps its alpha (no light outside it, its edge within 12 levels).

**Probe correction, 2026-10-10, BUILD `5039c014`.** The first GPU attempt read the off
baseline from an unfilled capture slot. After fixing that, all four D3D11/GL core ×
forward/pixel-art runs stopped at radius 8: right 27, left 35, up 36, down 28. The test
sampled around integer `(160, 120)`, but an even 320×240 frame is centred between pixels:
index `i` reflects to `dimension - 1 - i`, not `dimension / 2 - radius`.
The independent float64 CPU chain reproduced 27/35/37/28, with reflected probes 27/27/28/28.
For 1280×720, mips 910×512 → 455×256 → 227×128 → 113×64 → 56×32 → 28×16 →
14×8 → 7×4, old probes read 35/43/43/35 and reflected probes 35/35/35/35;
whole-frame reflection error was below 2.3e-15. Odd mip sizes did not shift the kernel.

Reference checked: Bevy `157e1ce6` `bloom.wesl` `sample_input_13_tap` and
`sample_input_3x3_tent`, `mod.rs` `prepare_bloom_textures`, and
`bevy_core_pipeline/src/fullscreen_vertex_shader.wesl` `fullscreen_vertex_shader`.
Bevy's interpolated UV is pixel-centred and top-left; Void's `fullscreenVs` has no UV
varying, and bloom uses `gl_FragCoord / targetSize`. Framebuffer and texture rows share
one origin, so no pass flips. Offsets, weights and odd mip rounding agree.
No shader or symmetry tolerance changed: the integration probes now reflect indices.

CPU pin `src/test/bloomKernelCheck.ms` runs both odd chains; substituting the old reflected
index failed separately for 320×240 and 1280×720, restoring it passed. Headless
`msc test src/test/index.ms` 1478/1478 and `msc check tests/integration/bloom.ms` pass
on commit `043e33d0`, tree `f473f1a8711e63c67ddc06f68c95899ac562d80c`.
CPU agreement alone was not GPU acceptance; the corrected probes' native acceptance follows.

**Native acceptance, 2026-10-10, BUILD `5039c014` binary and support.** Full joint run
`out/tmp/pairBloomFade` checked `958904e9`, tree
`1b76c9c0487066bc8dd22661b803ac2ca226a9fd`. Bloom passed forward and pixel-art on
D3D11 and GL core with matching measurements: radius 8 reads 27/27/28/28,
radius 16 all 6, radius 32 all 1, radius 64 all 0. Patch energy 804.618 off,
794.182 conserving (-1.30%), 1347.351 additive (+67.45%). Transparent edge 115 off,
114 on, outside 0; switching off again is byte-identical. No tolerance was changed.
The complete joint gate receipt is after "Particle alpha fade, as built".
Web and a physical GLES3 device were not accepted by this run.

### Particle alpha fade, as built

**What changes for the author.** `Material.ofKind(Program.Particle, MaterialKind.Alpha)`
keeps intermediate alpha instead of disappearing below half. It tests depth without
writing it; other programs retain generic Alpha's existing depth-write default.
Explicit AlphaKill particles retain the half-alpha silhouette. This is lifetime alpha
fade, not soft intersections against opaque geometry. **Native acceptance passed on
D3D11 and GL core**, using the joint full run and the isolated-control retry below.

**References, read.** Heaps `b9aa6dcbb2307b03c1f435e87bdb036060100984`:
`h3d/parts/Emitter.hx` `setState` (:40–46) selects Add/SoftAdd/Alpha;
`h3d/parts/Particles.hx` `draw` (:161–169) selects the particle order;
`h3d/mat/Material.hx` `set_blendMode` (:132–146) chooses phases and depth write.
Heaps Alpha writes depth, Add/SoftAdd do not. Bevy
`157e1ce6bc66fadca9f57260c18a16d743c11ed5`
`crates/bevy_pbr/src/render/mesh.rs` `MeshPipeline::specialize` (:3527–3540) uses
alpha/premultiplied blending without depth writes. That transparent mesh path, not a
claim of built-in soft particles, owns this particle-depth default divergence.

three.js `d4ea9b981603bc41e34983f998c52347e75b50bd`
`src/materials/SpriteMaterial.js` defaults to transparency; `Material.js` defaults
alphaTest to zero. Its `examples/jsm/tsl/utils/SoftParticles.js` `softParticles` reads
opaque depth, reconstructs view-Z and multiplies opacity by a contrast curve of the gap.
URG `godot/packs/BinbunVFX/shared/shader/transparent.gdshader` (:62, :123) writes ordinary
alpha independently of its optional sampled-depth `proximity_fade` branch; the survey
found that branch disabled. No soft-intersection implementation was found by the
`soft.?particle`/`SoftParticle` search of Heaps' Haxe sources; that search is not proof
that an equivalent cannot be composed. Soft intersection is a separate future row.

**Mechanism.** The billboard row's cutout-versus-blended idiom, ProgramKey's existing
cutout bit, material phases and `writeSortedInstances`. The particle cases extend
`gpu3d.ms` `withCutout`, `draw/materials.ms` `addMaterial`'s fixed-cut check and `material.ms`
`cutoutOf`; undeclared keys and the non-fixed uniform-threshold check remain guarded.
No `src/gpu` or pass-order change. PixelArtRenderer's `drawScene` already draws
translucent items into color only after opaque MRT, preserving opaque normal/depth
metadata. Per-emitter sorting does not promise global particle interleaving across
separate emitter draws. Palette quantization can still make output colors step even
when alpha is continuous. The door already supports sampled Depth for PixelArtRenderer;
a future proximity fade must separately establish attachment/sample hazards, opaque-depth
availability and projection reconstruction. None of those additions is built here.

**Ran, source-only.** BUILD `5039c014`, commit `84482cbc`, tree
`40d1497dfba5eff448699e0f3ed6324f0d9501f0`: `msc test src/test/index.ms` 1480/1480,
fixture `msc check` and native `msc build`, and `msc check src/examples/campfireScene.ms`
pass. The two new headless tests were red on the old key gate
(`Core Particle has no cutout variant`), then green (300 including std).
That is an API pin, not an old-shader GPU red control. Regenerated source comparison:
all 14 vertex/fragment arrays in each preset (seven backends) of old Particle exactly
equal new ParticleCutout. Only plain particle fragment arrays change. Campfire,
card-table and churn consumers now explicitly name cutout; source identity supports
but does not prove capture identity.

**Ran on the real consumer.** `tests/integration/particleFade.ms` uses streams, below-half
alpha, zero/off, explicit cutout, opaque occlusion and two differently colored particles
through `writeSortedInstances`. Native/GL core × LDR/HDR × both presets, plus pixel-art
post on and palette on: 16 positive runs pass. Their 16 former-cutoff controls fail at
stage 1's continuous-alpha assertion. LDR reads alpha 0.25 → green 102, 0.49 → 151,
0.51 → 155 over background 51; HDR reads 143/189/192. Palette-on reads 102/153/153:
alpha is continuous while quantized colors can step. Opaque cutout is checked positively
in LDR; HDR checks the cut-away quarter-alpha sample, continuous alpha, ordering and
opaque occlusion, not a new kept-HDR-cutout behavior.

**Control isolation.** The original joint run passed all 16 positive fade cases but
reported 12 pixel-art controls as failures: the control also cut the sorted emitter,
whose colors failed at stage 0 before the intended fade assertion. `f4b1642c` changes
only that emitter back to ordinary Alpha; the former-cutoff key remains on the fade
probes. No product shader, alpha value, depth state, or tolerance changed. Exact stage
retry `out/tmp/particleFadeRetry` checked `f4b1642c`, tree
`7f98e1f8d96d0a6d5b7514e548aafbe83c4a5412`: 16 PASS, zero FAIL or skips, every
cutoff control red at the intended assertion. Binary/support BUILD remained `5039c014`.

**Joint acceptance receipt.** Full run `958904e9` on base `7061e605`:
gate3d 352 PASS / 12 control-routing FAIL / 3 known skips; gate.sh GREEN with 8 loud skips.
Replacing its fade stage results with the fresh isolated-control retry yields effective
364 PASS / zero FAIL / the same 3 skips. Headless 1480/1480; accepted capture bytes
unchanged, 72 manifest hashes; GL core 26 runs of 14 checks pass. D3D11 golden 120/120;
GL430 94 pass / 26 bounded pending / zero fail of 120. Two exact legacy capture sets
remain held rather than accepted (`capture-m14forward`, `capture-m16anchor`); physical
GLES3 is the third skip. Android arm64 library built, not device-tested. The full run
and retry record the same binary/support BUILD before, between and after each stage.
Only the test control changed, so unaffected full-run evidence carries to the retry.
Web was not rerun: its earlier 0/17 and the independent emcc/Yoga blockers remain open.

### Retained mesh LOD, bounded native acceptance

**Author scope.** Caller-owned LOD selection can feed retained items into the existing renderer.
See `src/void3d/meshLod.ms` `MeshLod`, `MeshLodRanges` and
`MeshLodProjectedSize.referenceScreenRatioHeuristic`; the real consumer is
`tests/integration/meshLod.ms` `selectItems` after retained scene refresh. This is not automatic
`Scene3D` LOD, an importer or an instancing/deformation mechanism. Acceptance covers ordinary,
positive-scale, nondeformed lit meshes only; mirrored/deformed selection remains held.

**Reference, read.** Heaps `b9aa6dcbb2307b03c1f435e87bdb036060100984`:
`h3d/scene/Mesh.hx` `screenRatio` (154-166), `h3d/col/Bounds.hx`
`getBoundingRadius` (385-405), and `h3d/prim/HMDModel.hx` material/LOD lookup, index production
and submission (58-67, 88-94, 272-280), plus threshold selection (347-374).
The reference divides by camera distance even for orthographic projection. Keep that heuristic;
it is not an exact orthographic projected diameter. LOD-major material ranges preserve the
reference's ordering without changing the existing uint16 index storage or shader ABI.

**Measured 2026-10-12.** Tree `971c04215d155bb57887a99bbbd7693111142191`, HEAD `88434a77`,
base `d9213809`; binary/support BUILD `e8c024c8`. Named D3D11 run used
`msc build --release --output=out/tmp/meshLod.exe tests/integration/meshLod.ms` followed by
`VOID_MESH_LOD_CONTROL=<control> out/tmp/meshLod.exe`, separately for controls 0 through 5.
Release executable
SHA256 `31d0873129d5c71d455d640bb27af60c8ea143c2327f15bb551e24417ae57a5f`.
Positive exit 0; five controls exit 1 at intended pixel assertions: always LOD0, material-major
lookup, full-mesh draw, truncated element offset and omitted culling. No unmarked crash counted
as a negative. First of four ranges starts at element 65538; uint16 storage remains unchanged.

Positive stages near/far/reupload/remove/cull selected and rendered 2/2/2/1/0 items. Pixel checks
cover silhouettes and distinct material responses. Retained identities/pins survive replacement;
one removal preserves the other consumer. Reupload explicitly retires owned buffers and asserts
new handles/current generation. Terminal close checks all six GPU resource counters zero.
This is same-context reupload, **not actual device loss**. Item counts are not GPU primitive counts.

**Full gate pair.** `sh scripts/gate3d.sh`: exit 0, 365 PASS / 0 FAIL / 3 loud skips, including
its separately built LOD positive and five controls. `sh scripts/gate.sh`: exit 0,
158 PASS / 0 FAIL / 8 loud skips; module all-off 1498/1498, all-on 1877/1877. No new red;
skips remain the recorded native baseline: held Forward/Anchor captures and unset GLES3 device
for 3D; Yoga wasm budget, Metal macOS/iOS, Android, WebGPU, mobile sample counts and two optional
web stages for 2D (`tests/PENDING3D.md`, `tests/PENDING.md`). A worker timeout interrupted the first
2D attempt: no verdict credited. Full 2D retry reused completed 3D evidence only after identical
source, HEAD/tree/ref, BUILD and compiler hashes before/between/after. Named release and gate-built
LOD executables are separate evidence epochs. Local receipts: `out/tmp/lodGpu/receipt.json`,
`out/tmp/lodGatePair/receipt.json`, `out/tmp/lodGateAfterTimeout/receipt.json` and archived logs.

No LOD browser, physical-device, actual-loss, shadow-pixel or picking acceptance claimed.
Elapsed gate time is not a benchmark; other workspace CPU activity overlapped part of the run.

### Scene3D picks the LOD level itself (2026-10-26)

`addLodMeshNode` takes a `MeshLod`, its `MeshLodRanges` and the material slot, and the node's
item carries a `MeshLodPick` (`DrawItem.lod`). Each preset's `prepareFrame` picks every such
item (`pickMeshLods`) before `beginFrame`, from the camera block it is given: the eye and, in the
block's otherwise unused w slots, projection `_11`, `_22` and the near plane
(`CAMERA_PROJECTION_X/Y`, `CAMERA_NEAR`). The pick writes the level's range into the item's
`range` and a culled pick sets `lodCulled`, so `prepareFrame` and `renderFrame` take the items as a
`ref Vec<DrawItem>` (a list held in a `const` is refused), while the pick itself stays
the scene's and is only read: `Readonly` is deep, so a frame that wrote the result into the shared
`MeshLodPick` through its read-only items did not compile (2026-10-28).
A culled pick leaves the pass lists through `filterFrustum`, and the shadow casters run the same
filter on the same items, so a shadow follows the main camera's level as Heaps' `emit` does
(`Mesh.hx` 86-166 calls `getLodIndex` once, with the main camera). `setForcedLod` is Heaps'
`forcedLod`; a level at or past the count hides the mesh. The size is the sphere around the mesh
data's bounds, measured from that sphere's centre in the world and scaled by the largest axis, so a
mesh whose pivot lies outside it and a mirrored one pick as any other (Heaps `Mesh.hx` `screenRatio`
since `0ea3b019` and `1b59812c`; the pivot and a refused mirror until 2026-12-23).

Not offered: a pick per instance row of an `InstanceRun`, and LOD
on morphed nodes. Proved on CPU by `src/test/meshLodSceneCheck.ms`, and on D3D11 by
`tests/integration/meshLod.ms` with `VOID_MESH_LOD_SCENE=1`: the same five stages the hand pick
draws (near, far, reupload, one consumer, culled) come out of the Scene3D pick, with and without
the outline pass and on 32-bit indices; control 8 forces level 0 and fails at the far stage.

### A LOD mesh hands its screen ratio down (2026-10-26)

`setInheritLod(scene, node, true)` is Heaps' `Mesh.inheritLod`: the LOD meshes below that node
pick their level from its screen ratio instead of their own, so a model's parts change level
together (`Mesh.hx:85-106` sets `ctx.forcedScreenRatio`, `Object.hx:884-898` restores it after
the children). As in Heaps the topmost inheriting mesh wins, the inheriting mesh keeps its own
ratio, a forced level on it still hands its ratio down, and a mesh with one level and no
culling ratio hands nothing down. A parent hidden by the walk's layers hands nothing down, as a
culled parent emits nothing in Heaps. The draw-list walk links each pick to its source; the
renderer picks in draw-list order, which is tree order, and refuses a pick whose source was not
picked in the same pass (`MeshLodError.InheritedBeforeSource`, `RendererError.MeshLod`), so a
reordered or partial list cannot read last frame's ratio.

Pinned by `src/test/meshLodSceneCheck.ms`: a near child draws level 0 alone and level 1 under a
far inheriting parent, forced or not; a middle inheriting mesh and its child take the top one's
ratio; a pick before its source and a frame whose source is missing are refused; a plain node
refuses `setInheritLod`.

### A skinned mesh picks its LOD level (2026-10-26)

`addLodSkinMeshNode` gives a skinned node the same pick as `addLodMeshNode`: Heaps' `Skin`
draws each material at `getLodIndex()` (`h3d/scene/Skin.hx:606`), as a plain mesh does. The
node takes the skin's arguments and a LOD table instead of a draw range, draws level 0 until
the renderer picks, and checks the skin of every level's elements when it is made and when
its mesh or material changes, since a level the first range leaves out can still name a joint
the palette lacks. The radius is the bind-pose mesh data's, as Heaps reads the primitive's
bounds. Picking with a ray still reads level 0's elements, as on a plain LOD node.

Pinned by `src/test/skinSceneCheck.ms`: a skinned LOD node draws level 0, then level 1 once
forced, with a valid skin; a skin whose weights disagree only in level 1's triangle is
accepted by a plain node drawing level 0 alone and refused by the LOD node.

### glTF output/topology/mode stack land acceptance

On 2026-10-21, shared `wt.sh land void3d-m5` exited 0 and fast-forwarded Main from
`7e77f01b` to `f11cef69`, source tree `95f226c8c047acd3c296a157b0db523b5eef1a7f`.
Installed binary/support BUILD was `3c5ca8377`. This receipt covers the sparse-output,
non-indexed-triangle and explicit-mode stack, not the later triangle-strip preparation.

The chained `sh scripts/gate.sh`, `sh scripts/gate3d.sh` and `sh scripts/web3d.sh` all passed:
module all-off **1881/1881**, all-on **2268/2268**, full native gate GREEN, gate3D GREEN,
and **37/37** real WebGL2 `RESULT ... PASS` records. No new reds; seven native skips and
three gate3D skips retain their prior scope (`tests/PENDING.md`, `tests/PENDING3D.md`).
Those three are held Forward/Anchor capture fingerprints and no physical GLES3 device run.
The separately run web37 does not accept the native gate's skipped WebGL2 conformance suite.

The four-hour compiler HOLD expired during this long run and was renewed through the official
tool. Deployment owner confirmed no SDK sync during that interval; installed BUILD remained
unchanged at closure. The receipt does not assume a continuously active lock. Raw evidence:
`out/m5StackLand20261020.{log,exit}` in the M5 worktree, with renewal under
`.wt/void3d-m5.stack-hold-renew20261020.{log,exit}` in the workspace.

No WebGPU, physical-device, actual device-loss or performance acceptance is added here.
Gate elapsed time under shared machine load is not a benchmark.

### glTF triangle-strip reference boundary

Bevy `157e1ce6bc66fadca9f57260c18a16d743c11ed5`
`crates/bevy_gltf/src/loader/gltf_ext/mesh.rs` `primitive_topology` accepts triangle strips,
not triangle fans. Its `crates/bevy_mesh/src/mesh.rs` `Mesh::triangles` visits overlapping
three-index windows and swaps the first two indices on odd windows, for both index widths.
The glTF `b43260ee1291134a94b3098d415f54f479a59508` "Topology and Connectivity" strip
rule gives the same winding by cyclic permutation; it requires at least three corners.
These are source traces, not executed Bevy or imported-asset acceptance.

Heaps `b9aa6dcbb2307b03c1f435e87bdb036060100984` `h3d/prim/Primitive.hx` `triCount` and
`render` consume triangle lists, with `h3d/prim/Polygon.hx` carrying their index buffer.
The adapter therefore belongs before Void's existing triangle-list consumers:
`meshData.ms` `addTangentsWithSources` and `rayIntersection`, and `skinPartition.ms`
`fromTriangles`. Reusing `MeshData.addTriangle` avoids a second topology representation
whose colour, shadow, picking and skin consumers could disagree.

Canonical storage costs `3 * (n - 2)` indices for an `n`-corner strip, bounded by the existing
signed draw-count limit. This is an allocation formula, not a performance measurement.
That strip checkpoint did not accept fans, lines or points. Fan CPU acceptance below adds
mode6 separately; neither change adds a GPU topology or ABI extension.

### glTF triangle-strip CPU acceptance

On 2026-10-21, Windows native `msc test src/test/<name>.ms`, through default buildslot,
with installed binary/support BUILD `b1f63337f`: visibility reds were index **316 pass/5 fail**
and material **335 pass/2 fail**, both exit 1 at the intended strip assertions. The pre-reboot
attempt was cancelled before admission (137); neither suite ran in that attempt.

After `gltf/meshes.ms` `loadMesh` integration, index **321/321**, material **337/337**, glTF **316/316**
and skin **309/309** passed, four exits 0 plus aggregate 0. The capacity-edge pins use short
buffers, so they test pre-decode refusal/boundary routing, not enormous allocations.

The diagnostic consumer then exposed an owned wording regression: **307 pass/1 fail**, exit 1,
because the new count message omitted `index count`. Its correction preserves that phrase
without claiming every topology needs a count divisible by three. `gltfDiagnosticCheck.ms`
covered mode4/5 at that checkpoint and passed **308/308**, exit0. Only that suite reran: the prior
four consume `loadGltf` enum errors, not diagnostic causes; their topology/data paths did not
change. Final CPU source tree: `1e44f9acf6c6bb1cca860335485efc1d9cec0d32`.

M6 receipts: `out/m6Strip{name}RedB1f63337f20261021Retry1.{log,exit}` for index/material,
`out/m6Strip{name}GreenB1f63337f20261021.{log,exit}` for the four checks, and
`out/m6StripDiagnostic{Before,Green}B1f63337f20261021.{log,exit}`. The empty name is the
serial producer's aggregate where present. Original failures/cancellation remain intact.

These are synthetic importer/consumer fixtures, not executed Bevy comparisons, external-asset
renders or performance evidence. Full native/gate3D/web acceptance for this stack is pending.

### glTF triangle-fan reference boundary and CPU acceptance

Heaps `b9aa6dcb` `h3d/prim/Disc.hx::new` emits each ring edge and a fixed center into
Polygon's existing triangle list. Bevy `157e1ce6`
`bevy_gltf/src/loader/gltf_ext/mesh.rs::primitive_topology` rejects fans; no Bevy loader parity
is claimed. glTF `b43260ee`, "Topology and Connectivity", requires at least three corners
and defines each fan triangle as `(i+1,i+2,0)`. `gltf/meshes.ms::loadMesh` reuses the existing strip
canonicalizer before `MeshData.addTangentsWithSources` and `SkinPartition.fromTriangles`.
Only mode6's gate is loosened: point/line modes, malformed mode values, short counts,
pre-decode expansion limits, source index ranges/restart sentinels and storage guards remain.
Fan winding and corner order follow the spec exactly, including degenerate faces. The
`3*(n-2)` storage formula is unchanged; it is not a performance measurement.

On Windows/binary+support `b1f63337f`, serial default buildslot: actual reds were index321/5,
material348/2, skin309/1 and diagnostic307/1, all exit1 at new fan expectations. After
`52eec9d4`, **index326/326, material350/350, skin310/310, glTF316/316, diagnostic308/308**,
all exits0 plus aggregate0:9 new expected failures resolved,0 additional native failures.
`src/test/gltfIndexCheck.ms`, `gltfMaterialCheck.ms`, `gltfSkinCheck.ms` and
`gltfDiagnosticCheck.ms` own the buffer/layout/winding/picking/tangent/skin/diagnostic pins.
The implicit65535/65536-vertex fixtures execute the existing u16/u32 promotion boundary;
large accessor-count refusal still uses short buffers, not huge allocations.

Existing oracle runner regenerated/checked **2/2 AGREES**, tolerance0, against actual Heaps
`2b84cc23`, Haxe4.3.7/Nodev24.18.0. `tests/oracle/gltfFan3d.cases` passes synthetic fan data
through real `loadGltf` and compares18 connectivity fields with Disc's triangle output after
explicit center-last ->center-first source-ID relabeling. It compares counts/anchor frequency/
first+last triangles, not positions, whole buffers or a Heaps glTF loader. Three relevant
reference sources byte-match across pins. Source tree `99431b214bbc1871b7c17af99f19e07d56e7c8ac`.

CLI JS acceptance is **not** green: actual oracle run exits1 with10 type diagnostics before
codegen. `src/assets/image.jms` exposes async browser loading, not the native synchronous
`decodeImage/imageFormatOf/ImageError/ImageFormat/Pixels` exports imported by gltf.ms; DOM,
Readonly<ImageView> and unknown-value diagnostics accompany the export mismatch. Minimal
`out/m6GltfJsImportControl20261021.ms` removes all fan/oracle inputs: C exits0/prints false,
JS exits1 with the exact same10 diagnostics and locations. This scopes an existing platform
API gap, not Ray's normalizer TDZ or a newly established compiler bug. No importer/platform
bypass was applied. Browser emcc is a separate target, unrun here; CLI JS failure is not its
verdict. Small passing Mikk fan fixtures do not close the held sphere-sort UB.

Receipts: `out/m6Fan{Index,Material,Skin,Diagnostic,}RedB1f63337f20261021.{log,exit}`;
`out/m6Fan{Index,Material,Skin,Gltf,Diagnostic,Heaps,Oracle,Js}GreenB1f63337f20261021.{log,exit}`.
Native aggregate `out/m6FanGreenB1f63337f20261021` is0; reference aggregate
`out/m6FanReferenceB1f63337f20261021` is1 because JS failed. Import controls are
`out/m6FanJsImportControl{C,Js,}B1f63337f20261021.{log,exit}`; exact diagnostic comparison is
`out/m6FanJsImportScopeAuditB1f63337f20261021.log`. No full-index, external-asset render,
GPU, browser, device-loss, performance or whole-stack acceptance is added.

### glTF required emission declaration, reference boundary

Heaps `b9aa6dcbb2307b03c1f435e87bdb036060100984`
`h3d/shader/pbr/PropsValues.hx` carries `emissiveValue` through `__init__` and `fragment`.
This establishes its existing scalar-emission mechanism, not glTF extension declarations.
Bevy `157e1ce6bc66fadca9f57260c18a16d743c11ed5`
`crates/bevy_gltf/src/loader/mod.rs` `load_material` multiplies linear `emissive_factor` by
`emissive_strength().unwrap_or(1.0)`; its crate manifest enables that glTF extension feature.
No exact gltf-rs lock resolution or executed Bevy comparison is claimed.

Khronos glTF `b43260ee1291134a94b3098d415f54f479a59508`, "Specifying Extensions", requires
required names to appear in `extensionsUsed`. At the same revision,
`extensions/2.0/Khronos/KHR_materials_emissive_strength/README.md` supplies a unitless multiplier,
default 1; it does not forbid declaring this extension required. Its exclusion of use with
`KHR_materials_unlit` is not permission to introduce unlit rendering here.

The bounded next row is declaration parity for emission already interpreted by `gltf/materialMaps.ms`
`emissiveStrengthOf` / `loadEmission`: a required declaration must not discard those semantics.
Reuse `decodeGltf`'s existing required-name gate, not a registry, new material model or shader.
Keep unknown required names and existing material refusals; do not reopen production PBR.
The existing fixture and `gltfProgramOf` / `gltfBlockOf` consumers in `gltfMaterialCheck.ms`
carry the pins. Initial preparation changed no production.

Visibility run, 2026-10-21: Windows native `msc test src/test/gltfMaterialCheck.ms`, serial
through default buildslot, binary/support BUILD `b1f63337f` unchanged at admission and audit,
tree `bd48c3baec5a008364e6ae010bc37fdbfded8cf8`: **337 pass / 3 fail**, actual exit 1.
Failures were the two required-declaration successes and the negative-strength `OutOfRange`
expectation, all intercepted by the required-name gate. Optional controls and unknown-name
refusals before those assertions passed; success assertions after a failed guard did not run.
No compiler error occurred. Receipt: `out/m6RequiredEmissionRedB1f63337f20261021.{log,exit}`.
This establishes reds, not rendered acceptance or clearance of the T0 blocker.

The subsequent gate change passed `msc test src/test/<name>.ms` serially on the same BUILD:
`gltfMaterialCheck` **340/340**, `gltfCheck` **316/316**, `gltfDiagnosticCheck` **308/308**,
all three exits 0 plus aggregate 0. CPU source tree:
`eeef701f7811e19e00d91e4b1dd3c7b7a1323fbe`. The positive matrix now executed; no payload,
material block, renderer or shader changed. Receipts:
`out/m6RequiredEmission{name}GreenB1f63337f20261021.{log,exit}` (empty name is aggregate).
The whole-index compiler blocker and full native/gate3D/web acceptance remain separate.

### Oriented-box pair overlap: CPU checkpoint

`orientedBounds.ms` ports `h3d.col.OrientedBounds::collideOrientedBounds`'s 15-axis SAT:
three face normals per box and nine edge cross axes. Explicit center, unit orthogonal axes
and nonnegative half sizes reuse Vec3; reflected frames and closed zero-size points/flat
boxes are valid. Nonfinite values, negative half sizes and invalid frames return errors.
No Collider hierarchy, matrix decomposition, quaternion, empty-Bounds policy or GPU path.

The primary's `abs(R) + 1e-10` guard is preserved: near-contact results are conservative,
not exact mathematical overlap. Intermediates widen before subtraction/dot products; finite
float32 centers may differ by more than float32 can hold. Inputs are not changed.

Missing-module red1 → `msc check`0, native **307/307**, CLIJS **69/69**; real Heaps
**31 distinct cases**, **31 boolean fields Haxe/C/JS exact**, including all 15 separating
axes, contacts, reflection, degenerate closed boxes, epsilon and widened differences.
C/JS counterfactuals separately omit every SAT axis: **15/15 red each**, with all baseline
controls passing. The counterfactual wrapper's log-parser error is retained; independent
receipt review0 verifies the actual expected child failures, not a fabricated green exit.

Final oracle receipts are `out/m6OrientedBounds*Afcd22f1920261021Retry2.*`; unchanged
source/unit evidence is Retry1. Earlier Retry1 oracle had only25 distinct cases because
uppercase IDs replayed `face`; it is not31-row acceptance. Corrected IDs reran actual
Heaps/C/JS; kept packet `out/tmp/orientedBounds/oracleRetry2/`. SDKafcd unchanged;
no whole-index, WebAssembly, GPU, performance, gate or land claim. Prefix2 stays unchanged.

### Frustum against an oriented box: CPU checkpoint

`Frustum3D.intersectsOrientedBounds` ports `h3d.col.Frustum::hasOrientedBounds` over
`OrientedBounds::testPlane`: per plane, the support radius `Σ half·|n·axis|` added to the
centre's signed distance, culled when the sum is below zero, all six planes (Heaps'
`checkNearFar` default). Heaps' plane is `n·p − d` and Void's `n·p + w`, so the oracle hands
Heaps `d = −w`; plane normals are not normalized on either side. The box is validated by the
same `validateOrientedBounds` rules as the pair overlap; malformed boxes return its errors.
Frustum planes are taken as given, as Heaps does. No renderer culling path changes.

Actual missing-export red (BUILD `afcd22f19`, `out/m6FrustumOrientedBoundsRedAfcd22f1920261021.*`),
then on BUILD `81084f1bb` the single-file check **305/305** and real Heaps **19/19** cases agree:
each plane culling, plane contact, a rotated box whose aligned twin is culled at the same
centre, zero-size points, distant, skewed and unnormalized planes. Receipts
`out/m5FrustumObb{Green,Regen,Oracle}20261022.*`. No index, gate, JS, GPU or perf claim.

### World-line miter math: independent CPU checkpoint

`worldGraphicsMiter` evaluates only `h3d.scene.Graphics::flushLine`'s joined offset from
three points and a nonnegative world width. Heaps' explicit XY restriction maps to XZ;
height does not change the offset. Open/closed path handling, colors, indices, MeshData
publication, bounds and a renderer are **not** implemented by this math helper. It neither
chooses the pending world-bounds policy nor substitutes world width for default pixel lines.

The join is deliberately uncapped: the actual sharp-corner offset is
`(-20.049875259399414, 0, 1)` at width2. Existing void2d `strokePoly` caps at four and depends
on node/draw machinery, so it is not the same primitive. Degenerate projected segments,
exact reversals, nonfinite inputs and unrepresentable offsets return explicit errors.

Actual missing-module red1, then `msc check`0, native **306/306**, CLIJS **68/68**, actual
Heaps **8/8**, **24 fields Haxe/C/JS exactly equal**. Real Graphics world-path CPU buffers
are captured through BigPrimitive GPU-flush interception; only host mode selection bypasses
GPU texture setup, not the tessellation algorithm. Cases pin both axes, both turn signs,
uncapped sharp/shallow joins, ignored height and zero width. Reference files byte-equal;
SDK `afcd22f19` unchanged. Receipts `out/m6WorldGraphicsMiter*Afcd22f1920261021Retry1.*`,
kept generated packet `out/tmp/worldGraphicsMiter/oracleRetry1/`.

Secondary Bevy `157e1ce6`, `bevy_gizmos/src/config.rs:26,254-260`, describes Miter versus
Bevel/Round and pixel width/perspective. It was read, not executed or ported; no Bevy
runtime, performance, GPU, whole-index or integration claim. Full World Graphics/bounds
and default LineShader remain separate held work; prefix2 is unchanged by this helper.

### Plane point projection: CPU query checkpoint

`plane.ms` reuses existing `Vec4` plane convention **normal dot point + w = 0**, so Heaps'
`d` becomes `-w`. Primary `h3d/col/Plane.hx::distance/project/projectTo` explicitly requires a
normalized normal. That precondition is checked, not silently repaired; raw unnormalized
frustum planes cannot be passed as though already normalized. Signed distance returns
float64; projection keeps float64 intermediates and refuses an unrepresentable Vec3.
No new plane object, collider hierarchy, empty-volume or overlap policy.

Actual missing-module red1 precedes the helpers. Installed binary/support `afcd22f19`:
native **306/306**, CLIJS **68/68**, actual Heaps **8/8**, **32 fields** C/JS exactly equal;
max Heaps delta **2.1769374747293568e-7** within declared `1e-5` (axis cases use zero).
Axes, reversed normal, oblique planes, point on plane, negative offset and primary projectTo
are measured; local tests additionally pin nonfinite/unit-normal/range refusal and widened
distance above float32 range. Reference Plane file byte-equal inspected/executed. Receipts
`out/m6PlaneProjection*Afcd22f1920261021.*`, generated oracle packet
`out/tmp/planeProjection/oracle/`; SDK unchanged. No GPU/gate/whole-index/land run.

**Why this missing query, not another triangle raycaster.** Current MeshData already has
Moller-Trumbore nearest hits, UVs, culling, u16/u32/nonindexed and element ranges; pick and
SkinGeometry consume it, including broad/narrow and transforms. That covers the relevant
Polygon/PolygonBuffer/Object/Transform/Optimized/Skin ray use cases, not every Collider API.
Point/FPoint arithmetic is Vec3. Capsule/Cylinder/Seg and triangle closest-point source
raise zero-axis/empty/degenerate-shape questions; these were deferred rather than reopen
that parked policy family. HeightMap's stale bisection variable and OBB pair SAT remain
separate source frontiers, not new implementations or measured acceptance. No new
shape-policy divergence was approved. The bounded independent addition here is
normalized-plane point projection only.

### Graphics3D: default screen-line CPU encoding only

`graphics3d.ms` ports default `h3d.scene.Graphics` (`is3D=false`) **CPU input encoding**, not
rendering: four coincident roots, endpoint delta in NORMAL, UV corners, per-segment RGBA,
primary index connectivity and centerline endpoint bounds. `width` is global for the whole
mesh: later positive `lineStyle` changes it for all segments; nonpositive sizes retain it.
Clear retains cursor/style. The safe constructor explicitly initializes the black style,
equivalent to reference construction followed by `lineStyle()`, not uninitialized channels.

**Not ordinary LitTextured geometry.** The existing 12-float storage is reused, but normals
contain directions and positions do not yet contain expanded corners/endpoints. Do not draw
it with Lit, recompute its normals, or claim triangle picking from those coincident roots.
Heaps `LineShader.hx` supplies endpoint extension and pixel/depth-dependent expansion.
That program is not implemented here yet. `is3D=true` world-width miter is `flushGraphics` (ground plane, below); no world-width substitute, h2d rectangle or filled polygon was added.

Actual missing-module exit1 precedes implementation. Native **308/308**, CLIJS **70/70**,
actual Heaps **13/13**, **117 fields Haxe/C/JS exactly equal**. Coverage includes all four
UV corners, directions, color/alpha, indices, bounds, chain/move breaks, global width,
nonpositive style sizes, clear, signed float colors and finite zero-length encoding.
The separate wide-index test uses MeshData promotion beyond 65K; it does not claim Heaps'
BigPrimitive batch behavior there. Zero-length CPU encoding is not GPU normalization proof.

The actual Heaps Graphics writes through captured BigPrimitive, with only GPU `flush`
intercepted. Three reference files byte-equal between inspected/executed checkouts. SDK
`afcd22f19` unchanged. `out/m6Graphics3d*Afcd22f1920261021Retry{1,2}*` and kept
`out/tmp/graphics3d/oracleRetry1/` contain receipts; initial void-Result constructor type
errors are retained, corrected to existing `Result.ok(null)` idiom. Retry2 adds only shape
unit coverage; production/oracle inputs and prior 13-case evidence are unchanged.
No shader/program/ABI, whole-index, gate3d, GPU, web or land acceptance for this CPU stage.

### Trail: CPU history and ribbon checkpoint

Apps sample a world pose/time into standalone `Trail` state and obtain `MeshData` through
`buildTrailMesh`; the host owns visibility, pause/elapsed-time policy and upload/materials.
Geometry is **world-space**: submit with an identity model, not the sampled object's transform
again. No Scene node kind, texture resolver, serializer, renderer or shader was added.

Primary `h3d/scene/Trail.hx::sync` supplies strict movement thresholds, retained pending
endpoint, capped 20-way Bezier subdivision, normalized quaternion slerp, strict expiration,
zero-width tail replacement, age/width/UVs and connectivity. Y/Z mapping follows the existing
Heaps-to-Void particle frame; normals and rotation follow it too. Existing `MeshData`'s
12-float LitTextured format, white RGBA, index promotion and bounds own the output contract.
No instance float, ProgramKey bit or preset shader change is required for that CPU format.
Positive duration/movementMax and finite representable poses/corners are explicit Result
gates; nonfinite or overflowing geometry is not published.

Actual missing-module red1 preceded implementation. Installed binary/support `afcd22f19`:
native **311/311**, CLIJS **73/73**, actual Haxe Heaps oracle **14/14**, **120 fields**;
C/JS values exactly equal, max Heaps delta **1.6671231717335644e-7** within the predeclared
`1e-5` numeric tolerance (strict history rows use zero). Cases include noncollinear curvature,
changing orientation, all three half-turn extraction branches, angle, thresholds, TTL,
pending/clear, normals, UV and indices. The reference runs actual `Trail.sync`; only
DynamicPrimitive's GPU `flush` is intercepted, and an empty host context supplies time and
visibility. No reference algorithm is copied into that capture adapter. Inactive pending
coordinates are not compared. Three inspected/executed reference files were byte-equal.

Receipts `out/m6Trail*Afcd22f1920261021*`, kept generated oracle packets under
`out/tmp/trail/oracleRetry{1,2}/`; SDK unchanged. Final changes after Retry2 are two formatting
wraps using existing syntax, checked at <=100 columns; numerical evidence scope is unchanged.
The writer currently allocates fresh CPU mesh arrays; no frame-cost/performance claim.
No whole-index, gate3d, upload, GPU pixels, web/device or land acceptance for this row.

### Retained light color: native/reference checkpoint

`setLightColor` follows the existing light-kind/liveness gate and stored RGB packet.
Primary Heaps `scene/fwd/{PointLight,DirLight}.hx::set_color` assigns the shader color;
Bevy's public PointLight color is secondary source-only. Actual Haxe/Node Heaps and native
Void `collectLights` agree on all **3 rows / 9 RGB fields exactly**: point color, black,
directional signed/HDR color. This is numeric shader-color correspondence, not reference
identity, gamma conversion or rendered-pixel/performance acceptance. The five relevant
inspected/executed Heaps light/shader files were byte-equal.

Actual missing-export red1 precedes the setter. On installed binary/support `afcd22f19`,
native **303/303**, old Scene **344/344**, and all **four expected misuse aborts** pass.
CLIJS unit/oracle and unchanged old Scene stop before logic at `DOOR_UNIFORM_SLOTS`.
A minimal import of Door from actual main **`72c8aacf`** gives C **300/300**, JS the same
startup failure: the existing `ca53522d` provider gap, not a new light regression. Decision10
(provider versus explicit deferral) remains person-owned/open: **no JS acceptance or waiver**.
Retry1's abort build succeeded but its Python relative executable path failed to launch;
Retry2 uses the same executable's absolute path and verifies all four named messages.
Receipts `out/m6LightColor*Afcd22f1920261021Retry{1,2}*` preserve both attempts; SDK unchanged.
No whole-index, gate3d, GPU or land run for this row; single-entry checks only under buildslot.

### Independent M6 prefix accepted

Original CPU/import prefix `42c0be54` landed as `abf2b47a` on main `3a70f335` via the shared
worktree tool and the full `gate.sh → gate3d.sh → web3d.sh` chain. Installed binary/support
`afcd22f19`, clean private upstream sokol `2e75443d`, tools `11d0cf67`. Actual Retry3 exits
**0/0/0**: T0 OFF **1903/1903**, ON **2290/2290**, no new reds, seven native and three gate3d
known skips. WebGL2 **37/37**; actual WebGPU campfire presents three frames, 91% non-clear.
This accepts only the independent prefix, not later M6 work or held Mikk/other decisions.

Initial full attempt failed the camera allocation guard. Existing upstream `72c82945`
restores explicit value unions for camera/particle packets; the original unmodified
allocation stage then passes all ten paths. No local allowlist or parallel packet fix was
landed. Retry2 was aborted for a GPU collision and is **not a verdict**. Retry3 is the sole
land verdict; SDK unchanged, own HOLD release0 and END complete. Preserved receipts, source
packets and images are under `out/retiredPrefix20261021/`, with SHA256 manifest; original
`m6PrefixLand*Afcd22f1920261021Retry3` logs retain the complete command/skip output. No push.

### Installed compiler unpark: M6 JS consumers verified

Deployment owner installed user-approved binary/support `afcd22f19`; this lane did not sync
or alter the SDK. Actual unchanged consumers ran in M6, not an archived copy:
`meshTranslationCheck` **66/66**, `meshUvScaleCheck` **66/66**, `meshNormalsCheck` **67/67**,
`rayPlaneCheck` **68/68**, `sphereRayCheck` **67/67**, `boundsSphereBuildCheck` **66/66** JS,
all exit0. Original receiver calls, same-name locals and direct rich assertions remain.

Original comma declarations in `meshNormals3d.cases::normalData` now execute on C and JS:
**5 rows / 27 fields**, C-JS exactly equal, maximum Heaps difference
**1.07096936874e-8**, within unchanged declared tolerances. No statement splitting, clone
wrapper, alternate normalizer, import removal or weaker assertion. Installed BUILD remained
unchanged through the batch. Receipts `out/m6PostSync*Afcd22f1920261021*`; the batch's exit1
comes only from separately attempted C-coupled Scene/material startup, not these consumers.
Nim Audit closed the comma/rich-assert cards after these real receipts. Historical b1
failures below remain historical evidence, not current M6 holds for those roots.

The two unchanged morph consumers were also answered: original **66pass/1fail(67)** at the
pending-buffer assertion; M5 PositiveParent exits1 over/underflow, without a local summary.
Neither throws TDZ. Original emission suggests in-place move-swap `msValAssign`; the parent
limit expression suggests overflow, but neither new cause is reduced/stack-confirmed here.
Morph remains integration-HOLD, not feature-green; no source/stash change or resumed work.
Its card and capture card retain that distinction; the owner keeps the unpark note open.

CLIJS C-host metadata/provider startup, Mikk, empty-overlap, weighted blending, GPU/browser,
full-index and full-stack acceptance remain independent; SDK sync does not close them.

### Strict node ancestry: native/reference checkpoint

Primary Heaps `b9aa6dcb`, `h3d/scene/Object.hx::contains`, follows parent links before
comparing, so self is excluded. Executed Heaps `2b84cc23` Object source is byte-identical.
Secondary Bevy `157e1ce6`,
`bevy_ecs/src/relationship/relationship_query.rs::AncestorIter::next`, likewise follows
`R::get` before yielding a parent; source-only comparison. Both assume a tree, not a cyclic
graph. Void's existing `placeNode` cycle gate continues to protect the parent chain.

`src/void3d/scene/find.ms::containsNode` reuses that chain and the existing liveness gate for both
identifiers. It adds no alternate hierarchy, world/render sync, reparenting rule or query
framework. Live detached ancestors remain meaningful; stale or foreign identifiers are not
silently treated as a valid negative relation.

On binary/support `b1f63337f`, source tree `71ce7c1a96d11c91a168eefa4ad75408a58bb03c`, actual
red **6 missing-method diagnostics**, exit1; native **304/304**, existing Scene **344/344**,
both0. Tests cover direct/deep/self/reverse/sibling relations, reparenting/order, detached
subtrees, a 256-parent chain and stale/foreign/closed identifiers. Actual Heaps **6/6**, C
oracle0; independent comparison finds all **6 rows / 18 classifications exactly equal**.

CLIJS new unit and generated oracle stop at the traced missing Void provider before the
query. Aggregate1 retained; no JS acceptance, provider workaround, SDK sync or scope choice.
Commands: `msc test [--target=js] src/test/sceneContainsCheck.ms`, existing `scene3dCheck.ms`,
existing oracle regen/check plus generated-source JS attempt. Receipts
`out/m6SceneContains*B1f63337f20261021*`; `ReferenceFields` is C/Heaps only. No GPU/browser,
full gate or performance verdict.

### Subtree material collection: native/reference checkpoint

Primary Heaps `b9aa6dcb`, `h3d/scene/Object.hx::getMaterials` and
`h3d/scene/Mesh.hx::getMaterials`, appends each mesh's material once by object identity,
self before children; recursive=false includes only the starting mesh. Visibility is not
a filter. Executed Heaps `2b84cc23` Object/Mesh sources are byte-identical. Secondary Bevy
`157e1ce6`, `bevy_asset/src/handle.rs::PartialEq for Handle<A>`, compares asset IDs rather
than contents; source-only identity comparison, not an equivalent subtree collector claim.

`src/void3d/scene/find.ms::getMaterials` extends the existing fresh-result/liveness/handle model
and reuses `getMeshes`; it adds no traversal framework or GPU metadata provider. Distinct
material handles remain distinct even when values match. This is the fresh-list branch of
Heaps' query; the optional caller-array append overload is not exposed. Results borrow no
resource hold from the scene, and queries do not acquire pins.

On installed binary/support `b1f63337f`, source tree
`2402f7ce922637b9c5c2969689f1247b1557ed12`, actual corrected red **12 missing-method
diagnostics**, exit1; native **304/304**, existing Scene **344/344**, prior mesh enumeration
**305/305**, all0. Actual Heaps **6/6**, C oracle0; independent comparison finds all
**6 rows / 18 count/identity/order fields exactly equal**. Tests additionally pin unchanged
material pin counts, owned results, detached/hidden/layered nodes and stale/foreign/closed
handles. Final native fixture formatting rerun `TestsGreen...Retry1` remains304/304.

CLIJS unit and generated oracle each abort at the already traced missing Void provider
`DOOR_UNIFORM_SLOTS` before query execution. No JS acceptance, stub, dependency removal,
SDK/compiler fix or provider-scope approval is claimed; aggregate1 is retained.

Commands: `msc test [--target=js] src/test/sceneMaterialsCheck.ms`, existing Scene/mesh tests,
existing oracle regen/check and generated-source JS attempt. Receipts
`out/m6SceneMaterials*B1f63337f20261021*`; `ReferenceFields` is C/Heaps only. The first red
also had two fixture errors from an omitted `bits` extension import; Retry1 adds that
ordinary dependency (LANG extension visibility), leaving method calls/assertions unchanged
and isolating only missing getMaterials. No GPU/browser/full gate or performance verdict.

### CLIJS GPU-door startup: missing Void provider, not a compiler regression

This startup failure has no entry in `tests/PENDING.md` or `tests/PENDING3D.md`; no known-red
waiver was added during this trace. The default gate does not run MetaScript's JS backend:
`gate.sh` T0 all-off/all-on and `gate3d.sh` tests/oracles use native msc; browser coverage is
C/emcc/WASM. Node in the web runner is automation, and Node in oracle regeneration runs
Haxe's reference output. Those paths do not prove `msc --target=js` consumers.

On binary/support `b1f63337f`, production tree `33a7b4446429cc30a4aaef17f1a900f5aee5f61b`,
minimal `out/tmp/doorConstant/constant.h` defines a literal C static const, a macro-initialized
one and a const alias. Importing them: native **302/302**, JS **61pass/3fail(64)**, each name
undefined. Importing equivalent real `.ms` constants: native **302/302**, JS **64/64**, all0.
The changes between controls are the provider language/file and its C macro/alias syntax;
no GPU, Scene, Texture or helper module participates. This rules out a door-specific slot
value, shader registration order or one macro expansion as the sole trigger.

The mechanism is explicit, not conjectured: recompiler main `afcd22f19`,
`src/module/cimport/emit.ms::emitVariable`, creates `extern const` declarations without
initializers; `src/codegen/js/declarations.ms::emitImportDecl` skips `.h` imports because
there is no JS counterpart. Nim `3525b4d`, `compiler/jsgen.nim::genVarStmt` skips variable
initialization for `sfImportc` in the same way. NIM-REF CK-109 says C header parsing is
MetaScript-only and the real C compiler supplies the header. An extern name needs its host
binding; it is not a portable constant-value import. Nim Audit independently confirmed this
ownership. No compiler inbox card, compiler patch or changed refusal policy was created.

Void has no `door.jms` or `gpu3d.jms` provider. The resolver's existing JS-extension order
falls through to `.ms`, whose C imports cannot supply those bindings in Node. Merely
replacing slot constants would move the failure: `gpu3d.ms` eagerly calls
`gpu3dProgramBase`/`gpu3dLayoutBase`, and `indexPrograms` reads C program count/keys at load.
Their C provider `gpu3d.c::registerOnce` registers the actual generated layouts/programs.
`pipeline.ms` and descriptor users also consume C header constants. These are real CPU
metadata dependencies, not GPU calls that can honestly be replaced with zero/no-op stubs.

A root JS path therefore needs real CPU metadata/bindings, preserving the authoritative
program/ABI tables and native parity. Existing `.jms`/extern binding and shader-generation
idioms are the candidates to extend; a Node GPU renderer is not implied. This expands the
M6 geometry/importer lane into shared GPU-metadata ownership, so implementation waits for
the person's scope decision. Deferring CLIJS for these C-coupled families is a different
acceptance scope, not a green result. No provider, gate change, duplicate ABI literals,
helper dependency removal, stub or new metadata format was implemented by this trace.

Commands/receipts: `msc test [--target=js] out/tmp/doorConstant/{headerCheck,controlCheck}.ms`,
`out/m6DoorConstant*B1f63337f20261021.{log,exit}`; emitted header/control modules retained
at `out/tmp/doorConstant/emission/`. Aggregate1 is expected from the failing header cells.
At that b1 trace, no SDK sync or browser/GPU rerun occurred; previous native and emcc
evidence is not recast as CLIJS acceptance.

### Subtree mesh enumeration: native/reference checkpoint, CLIJS startup held

Primary Heaps `h3d/scene/Object.hx::getMeshes` at `b9aa6dcb` includes self when it is a Mesh,
then children depth-first in insertion order, without visibility filtering. Executed
Heaps `2b84cc23` Object/Mesh files are byte-identical. Real headless Mesh construction and
`getMeshes` ran without a Window or renderer; no substitute reference scene walk was used.
Secondary Bevy `157e1ce6`,
`bevy_ecs/src/relationship/relationship_query.rs::DescendantDepthFirstIter`, uses a stack
with reversed child pushes for the same descendant order but excludes the starting root.
Root inclusion here follows primary Heaps, not Bevy's descendants-only iterator.

`src/void3d/scene/find.ms::getMeshes` reuses `findByName`'s stack and generation/liveness gates.
The fresh-list query returns existing node identifiers; it does not add another scene,
ECS query, renderer walk, world sync or resource-pin ownership model. Live detached
subtrees remain queryable because traversal needs no world transform. The optional
append-to-an-existing-array overload of Heaps is not exposed by this fresh-value entry.

On binary/support `b1f63337f`, source tree `995d7a8b6cc0f93ea4664a6522740abb07623e5f`,
actual red **18 missing-method diagnostics**, exit1; native **305/305** and existing Scene
**344/344**, both0. New tests cover self/order, hidden/layered nodes, reparent/reorder,
unchanged prior results, detached/empty/group/light roots and stale/foreign/reused/closed
identifiers. Actual Heaps **6/6** and C oracle0; independent comparison finds all
**6 rows / 18 count/order fields exactly equal**. No geometry-buffer or render equality claim.

CLIJS new unit, old Scene control and generated oracle each abort with the same
`ReferenceError: DOOR_UNIFORM_SLOTS is not defined` before query execution. This is the
existing GPU-door/platform dependency of Scene, not a passed JS query or a new compiler
diagnosis. No import substitution or platform stub was added to obtain acceptance.

Commands: `msc test [--target=js] src/test/sceneMeshesCheck.ms`, existing `scene3dCheck.ms`,
existing oracle regen/check and generated-source JS attempt. Receipts
`out/m6SceneMeshes*B1f63337f20261021*`; `ReferenceFields` is native/reference only.
Aggregate1 retained. First read-only red classification missed ANSI-prefixed diagnostics;
`AuditFirstAttempt` retains that failed bookkeeping step, `RedClassification...Retry1`
strips ANSI and confirms only missing getMeshes. No API/test rewrite or new build was needed.
No GPU/browser/full-gate, performance, SDK sync or empty-overlap decision change.

### Sphere bounds accumulation: historical b1 checkpoint, JS since cleared on afcd

Primary `h3d/col/Bounds.hx::addSpherePos` at inspected Heaps `b9aa6dcb` grows each endpoint
with center±radius. Actual Heaps `2b84cc23` Bounds source is byte-identical. Secondary Bevy
`157e1ce6`, `bevy_shape/src/bounding/bounded3d/mod.rs::BoundingSphere::aabb_3d` followed by
`Aabb3d::merge`, gives the same positive-radius envelope/union; source-only comparison.
Signed and zero parameters follow primary scalar updates, not radius normalization or a
new empty-overlap policy. No `addSphere` wrapper was needed alongside MeshData's generator.

`src/void3d/bounds.ms::addSpherePos` reuses the existing ref builder and f64/Result preflight
model. On binary/support `b1f63337f`, source tree `8f5d98cd8c2e1064b67e8dd474592969fc837d0a`,
actual red **2 missing-export diagnostics**, exit1; native **304/304**, prior bounds **327/327**.
The new native tests reach the existing ray/slab consumer through accumulated actor bounds.
Actual Heaps **10/10**; C/JS oracle0, independently **10 rows / 30 coordinates exactly equal**,
serialized delta0. These scalar fixtures do not clear direct rich-assert ref calls.

Historical b1 JS unit was **63pass/3fail(66)**; unchanged afcd rerun is66/66 above. Direct `assert addSpherePos(box,...).ok` copies Bounds3D
into `__pa_0` and mutates that ref instead of the original. Saved ESM15–17 proves the same
rich-assert root already parked for mesh transforms/normals; original calls stay registered.
Nim Audit reports its copied-tree control on builder `afcd22f19` passes JS66/66, covered by
landed rich-assert fix `033aa30d6`; that owner result is not installed SDK acceptance here.

Old `boundsCheck.ms` CLIJS additionally aborts before its geometry tests with
`ReferenceError: DOOR_UNIFORM_SLOTS is not defined`. A minimal control importing only
`src/test/helpers.ms::approx`, with no bounds/sphere import, reproduces the same startup1.
Dependency read: helpers→gpu/texture→gpu/door. No helper split, import removal, runtime
workaround or new compiler diagnosis was used to obtain a green. Native/oracle evidence
must not be presented as full old-unit CLIJS acceptance.

Commands: `msc test [--target=js] src/test/boundsSphereBuildCheck.ms`, prior `boundsCheck.ms`,
existing oracle regen/check and retained generated-source JS run. Receipts
`out/m6BoundsSphereBuild*B1f63337f20261021*`, exact `CrossBackend`; emitted unit/door packets
`out/tmp/boundsSphereBuild/jsCapture/`; standalone `out/m6BoundsJsHelperImportControl*`.
Aggregate1 retained. No GPU/browser/full gate/performance or empty-overlap approval.

### Sphere ray picking: historical b1 checkpoint, JS since cleared on afcd

Primary `h3d/col/Sphere.hx::rayIntersection` at Heaps `b9aa6dcb` uses the unit-direction
Ray contract, nearest nonnegative entry, −1 miss, zero for an inside/surface origin, and
includes exact tangency. Its `bestMatch` argument is unused. Executed Heaps `2b84cc23` has
byte-identical Sphere/Ray files. Secondary Bevy `157e1ce6`,
`bevy_shape/src/bounding/raycast3d.rs::RayCast3d::sphere_intersection_at`, also clamps inside
hits to zero and includes contact, but additionally caps a finite cast's length. That cap
is not part of this unbounded-ray port; no Bevy numerical execution is claimed.

`src/void3d/sphere.ms::rayIntersection` reuses the existing Ray and f64/Result boundary,
not a new collider hierarchy, arbitrary-direction solver or implicit ray normalizer.
Unit direction remains the precondition already stated by `ray.ms`; caller-supplied
nonunit directions are outside this acceptance, not silently repaired.

On binary/support `b1f63337f`, source tree `1faac0893569cc06919dcc75392bd0283ecb64de`,
actual corrected red **8 missing-export/API diagnostics**, exit1, then native **305/305**.
Prior query C303/JS65 and projection C302/JS64 all0. Full new JS unit is **66pass/1fail(67)**:
the unchanged camera-style `Ray.fromPoints` consumer throws `Cannot access 'lengthSquared'
before initialization`. Saved math3d ESM43–44 contains the same-name local/function call;
existing compiler capture card names this registered site. No local rename, direct-ray
substitution, skip or approved SDK sync. Aggregate remains1, not complete JS acceptance.

Actual Heaps **6/6**; literal-unit-ray oracle C0/JS0. Independent comparison finds all
**6 rows / 18 float32 distances exactly equal**, serialized delta0, including all-axis
forward/reverse, misses, tangency, inside/surface and translated/signed/zero-radius controls.
This oracle does not exercise or clear the failing camera constructor.

Commands: `msc test [--target=js] src/test/sphereRayCheck.ms`,
`sh scripts/oracle.sh regen|check tests/oracle/sphereRay3d.cases`, followed by JS execution
of the retained generated oracle source. Receipts `out/m6SphereRay*B1f63337f20261021*`;
`CrossBackend` owns the exact comparison, `out/tmp/sphereRay/jsCapture/` owns emitted
unit/math3d/ray packets. Original red included an out-of-test assert and missing explicit
Infinity/NaN narrowing in the fixture; that attempt is retained, Retry1 isolates API red.
No GPU/browser, full-stack, performance or empty-bounds divergence acceptance.

### Empty bounds query frontier: evidence only

Before adding sphere/AABB overlap, the existing empty-box contract was audited. On installed
binary/support `b1f63337f`, source tree `f5d1391a2238f8e71bc595f9f3ec5c7dfdc9205f`, read-only
probe C **301/301**, JS **63/63**, all0: point/positive-radius sphere containment is false;
`closestPoint` returns zero; frustum bounds testing returns true, conservatively not culling.
Existing raw `Bounds3D.collide(empty, Bounds3D.all())` returns true in either order. A second
variant, negative extent on one axis inside a surrounding box, also returns true despite
`isEmpty()`. Thus the recorded special cases do not define one universal overlap policy.

Actual Heaps `2b84cc23`, Haxe4.3.7/Nodev24.18.0, reproduces those raw box-overlap results.
`h3d/col/Bounds.hx::inSphere` returns false for an origin sphere against the empty marker,
but true when a positive-radius sphere is centered on the marker's min corner. A one-axis
inverted box can also return true. The nonempty formula is squared distance from raw
endpoint clamp **< r²**; secondary Bevy `157e1ce6` Aabb3d/BoundingSphere uses **<= r²**.
These were source-read, not claimed to share contact semantics.

A geometric overlap API must not silently bless empty occupancy. The proposed raw tests
were reverted before implementation and retained at `out/tmp/boundsSphere/rawProposal/`.
No overlap API, empty guard, existing-query change or approved divergence was added. Any
choice must distinguish exact overlap from the frustum's conservative unknown-bounds rule.

Commands/receipts: `msc test [--target=js] out/m6EmptyBoundsContractProbe20261021.ms`,
`out/m6EmptyBounds*B1f63337f20261021{,Retry1}.{log,exit}`. Heaps-only reference probe uses
existing `scripts/oracle.sh regen` on `out/tmp/boundsSphere/emptyReferenceOnly.cases`;
its deliberately failing MS stub is unexecuted, not a port/oracle acceptance claim.

### Sphere closest point: primary projection, C/JS acceptance

`sphere.ms::closestPoint` follows primary Heaps `b9aa6dcb`
`h3d/col/Sphere.hx::closestPoint` and `h3d/Vector.hx::normalized`: radial surface projection,
including interior points; exact/near center returns the center under EPSILON2=1e-20.
Signed-radius behavior is retained. This is not volume clamping: secondary Bevy `157e1ce6`,
`bevy_shape/src/bounding/bounded3d/mod.rs::BoundingSphere::closest_point`, explicitly returns
an interior input unchanged. That branch was read, not executed; no general Bevy equality
is claimed. Existing Result/output-range handling is reused for the declared float32 Vec3
surface, not an alternate general normalizer or a change to old capture sites.

On binary/support `b1f63337f`, red **9 missing-API/type diagnostics**, exit1 before codegen.
Native **302/302**, JS **64/64**; prior sphere query native **303/303**, JS **65/65**, all0.
Actual Heaps `2b84cc23`, Haxe4.3.7/Nodev24.18.0: sphere oracle **15/15 AGREES**, with the
original8 rows unchanged. Independent C/JS/Heaps audit: **15rows/45 float32 fields equal**;
new7 projection rows add21 fields. Relevant Sphere/Vector/Math sources byte-match the
inspected pin. Checked source/index tree `1ac6c46032157b8a8dc24802ce7dbcfb0d0ab8c9`.

The first exact comparison exposed a representation mismatch, not a branch mismatch:
Heaps' raw double above-cutoff output0.9999999999999999 versus float32 output1. The
reference adapter now narrows only projection outputs through Haxe FPHelper float32,
matching the declared API; axis cases keep zero tolerance. Original raw packets remain at
`out/tmp/spherePoint/unroundedReference/`. No production method/assertion was changed for
that calibration. Off-axis comparison retains its declared1e-6 tolerance.

Receipts `out/m6SpherePoint*B1f63337f20261021*`: unit/query0, original oracle1 retained,
reference Retry1 aggregate0; independent audit `CrossBackend`. No rendered/GPU/browser,
performance, full-index or whole-stack acceptance. That b1 run did not clear older holds;
afcd consumers above since clear parser/rich-assert roots, not Mikk.

### Area-weighted normal rebuilding: historical b1 checkpoint, oracle since cleared

`meshData.ms::recomputeNormals` ports primary Heaps `b9aa6dcb`
`h3d/prim/Polygon.hx::addNormals`, `h3d/Vector.hx::normalize`, `hxd/Math.hx::EPSILON2`
through the existing
interleaved writer/area-sum idioms. Stored vertex IDs determine smoothing, not positional
welding. Primary accumulation is Float64 with squared-length cutoff1e-20 before narrowing
normal words. The general float32 Vec3 normalizer has different intermediate range and
cutoff semantics, so it is not substituted; its old JS capture site remains unchanged.
Secondary Bevy `157e1ce6`, `Mesh::try_compute_area_weighted_normals` and its shared custom
normal path, accumulates face-area normals and changes only NORMAL. Default smooth normals
are angle-weighted, not this operation. Existing tangent attributes are retained by both
reference paths; no automatic tangent-frame, morph/skin rebuild or GPU update is claimed.

On binary/support `b1f63337f`, missing-export red1 before codegen. Native **305/305**,
MeshData **361/361**, Pick **329/329**, all0. New unit executes18 layout/skin/index variants,
attribute/topology/bounds preservation, winding cancellation, degenerate/unused vertices,
wide intermediates, primary cutoff and atomic invalid-input guards. JS **66pass/1fail(67)**:
only the retained direct rich-assert call loses its ref mutation. Its actual emission copies
MeshData into `__pa_0` and calls `recomputeNormals([__pa_0,0])`; no Vec aliasing or source
workaround. Existing `2026-10-21-js-rich-assert-ref-argument-mutates-temporary.md` records
this additional real consumer; a candidate guard is not installed-consumer acceptance.

Actual Heaps `2b84cc23` reference side executes **5rows**, exit0, Haxe4.3.7/Nodev24.18.0;
five relevant primary files byte-match the inspected pin. **C/JS comparison was held on b1**:
unchanged `meshNormals3d.cases::normalData` comma declaration lists stop shared parsing.
Reduced const/let lists fail C/JS; split-statement controls pass both, and Node runs the exact
original source. No intentional refusal was found in LANG/STYLE/TSG-REF/NIM-REF; compiler
card `2026-10-21-comma-variable-declaration-list-parse.md` owns the parked port. No splitting
or alternate oracle was used. Native aggregate and overall batch remain1, not green.

Checked source/index tree `419185862182da60b1db12f3b9be641283b27102`. Receipts
`out/m6MeshNormals*B1f63337f20261021*`, `out/m6CommaDecl*B1f63337f20261021*`; original packets
`out/tmp/meshNormalsOracleParseCapture/`, `out/tmp/meshNormalsJsCapture/`. No full JS-oracle,
browser/emcc, GPU, performance, full-index or whole-stack acceptance.

### Embedded image data: native checkpoint

`gltf/images.ms::loadInlineImage/loadImageView/loadTexture` extends the existing byte-image path,
not an external resolver. Primary Heaps `b9aa6dcb`, `hxd/res/Image.hx::getInfo/getPixels`,
detects byte formats and decodes pixels; glTF `b43260ee` Images/spec2283-2295 requires
both the URI media type and any explicit JSON MIME to match content. Secondary Bevy
`157e1ce6`, `bevy_gltf/src/loader/mod.rs::load_image`, decodes embedded image bytes, but its
JSON MIME override accepts some contradictory declarations; those are invalid glTF here,
not an author-visible divergence on valid inputs. The supported transport profile is raw,
canonical PNG/JPEG Base64: no percent-escaped/non-base64 payloads or external URI access.
An exporter requiring another RFC2397 transport form needs a separate profile extension,
not a filesystem/network resolver. The supplied-buffer contract is unchanged; buffer URI
precedence is not decided.

The private byte-source ownership follows the existing packed `GltfAccessorBuffer` idiom.
The installed Buffer codec is reused, with lexical/canonical checks because its malformed-
input behavior is permissive. Standalone RFC/binary/canonical-roundtrip prerequisite:
C **301/301**, JS **63/63**, all0. URI-only images no longer require a binary buffer;
mesh buffer requirements and buffer-view range checks still protect supplied-byte reads.

On binary/support `b1f63337f`, actual red **299 pass/6 fail**, exit1. Native image tests
**305/305**, material **350/350**, glTF **316/316**, diagnostics **308/308**, minimal import
control0; native aggregate0. Actual Heaps `2b84cc23` oracle **4/4 AGREES**, Haxe4.3.7/
Nodev24.18.0; four relevant Image/Any/Resource/Pixels sources byte-match the inspected pin.
Independent field audit: C/Heaps **4rows/30 fields exactly equal**. PNG rows cover all four
RGBA pixels; JPEG dimensions/count and three RGB samples agree (declared RGB tolerance2,
observed maximum delta0), not a whole-JPEG-buffer claim. PNG fixture was independently
encoded with Python struct/zlib/Base64; JPEG encodes the existing ImageMagick fixture.
Checked source/index tree `f4a48ce920273177aaee4439349ce2a5025026fe`.

CLI JS is **not accepted**: new unit and minimal import control have the same9 type
errors before codegen, 0new versus the prior10. Direct read-only source access no longer
copies `Readonly<ImageView>` into a mutable local; the remaining image.jms exports/DOM/
unknown failures remain. No compiler fix or SDK sync is inferred from that local change.
No browser/emcc, GPU/upload, performance, full-index or whole-stack acceptance.

Receipts `out/m6EmbeddedImage*B1f63337f20261021*`: native GreenRetry2/aggregate0,
`Heaps`0, `OracleRetry1`0, field audit `ReferenceFields`, CLI scope audit `JsImportScopeAudit`.
First Green's missing match parentheses, Retry1's scene-less fixtures, and the first
oracle's30 fixture-width diagnostics remain; no production gate was loosened for those.
The retained original oracle packet is `out/tmp/embeddedImage/oracleFirstTypeRed/`.

### Buffer URI source boundary: unchanged

`gltf/load.ms::loadGltf/decodeGltf` still consumes the caller's supplied buffer, as its module
contract states. Read-only probe on binary/support `b1f63337f`, source tree
`b9fbe970e44604ba4321832dd79256cbe38b4d94`: C **301/301**, exit0. A data-buffer URI encoding
a triangle of x extent1, supplied with extent2 bytes, produces extent2; supplying extent1
produces extent1. Empty supplied bytes return `OutOfRange`, not an implicit URI decode.
A filename or HTTPS buffer URI with supplied bytes also succeeds without resolving it.
These buffer metadata cases differ from external **image** URIs, which remain refused.

Probe `out/m6BufferUriPrecedenceProbe20261021.ms`, command
`msc test out/m6BufferUriPrecedenceProbe20261021.ms`, receipts
`out/m6BufferUriPrecedenceProbeB1f63337f20261021.{log,exit}`. The embedded payload was
independently checked against72 little-endian bytes. Automatic buffer-URI decoding needs
an explicit supplied-byte/URI contract; the reference loaders have no analogous second
argument. No precedence, conflict-error rule or new entry point has been implemented.

### Uniform mesh position scale: CPU/reference acceptance

`meshData.ms::scaleUniform` follows primary Heaps `b9aa6dcb`
`h3d/prim/Polygon.hx::scale/getCPUBuffer/getBounds`: uniform position multiplication,
other packed attributes retained, bounds updated through the existing writer helper.
Secondary Bevy `157e1ce6`, `bevy_mesh/src/mesh.rs::try_scale_by`, returns before normal/
tangent edits when scale is uniform, including negative factors. Zero follows Heaps;
Bevy's debug assertion rejects all-zero scale, so that case is not claimed equal to Bevy.
This is base Polygon/value-data behavior, not Heaps' derived Sphere point/normal aliasing,
collider metadata, nonuniform transforms, skeleton retargeting or GPU resource updates.

On binary/support `b1f63337f`, actual red **2 missing-API/type diagnostics**, exit1 before
codegen. After `08e9b034`, native **304/304**, JS **66/66**, MeshData **361/361**, Pick
**329/329**, all0 plus aggregate0. `src/test/meshScaleCheck.ms` executes72 factor/layout/
skin/index variants, bounds/attribute/topology preservation, positive/negative/zero Lit
position picking and atomic failure guards. The zero-scale face is degenerate and misses
CPU ray picking; its point bounds are not empty. Existing translation/UV bodies, common
helpers and error ordinals did not change; their scoped prior proof is carried, not rerun.

Existing oracle runner regenerated/checked actual Heaps `2b84cc23` **3/3 AGREES**, tolerance0,
Haxe4.3.7/Nodev24.18.0. C/JS/Heaps **3rows/27 named fields exactly equal**, independently
compared: positive, negative and zero bounds plus retained CPU attribute samples. It uses
independent attribute arrays in base Polygon, not shared derived-object identity or whole-
buffer/rendered equivalence. Five relevant Heaps sources byte-match across pins. Source
tree `883f9c69847e23d6c96bef1ea7c215a66fccae0d`.

Receipts `out/m6MeshScale{Red,Heaps,RedReference}B1f63337f20261021.{log,exit}`,
`out/m6MeshScale{Tests,JsTests,MeshData,Pick,Oracle,Js,}GreenB1f63337f20261021.{log,exit}`;
exact field audit `out/m6MeshScaleCrossBackendB1f63337f20261021.log`. No timing, GPU/browser,
full-index or whole-stack acceptance. This independent operation does not clear the earlier
Ray/UV interpolation or rich-assert holds in that b1 run; unchanged afcd consumers now pass.

### CPU UV0 scaling: historical b1 checkpoint, JS picker since cleared

`meshData.ms::scaleUvs` extends the same interleaved CPU writer used for position baking.
Primary Heaps `b9aa6dcb`, `h3d/prim/Polygon.hx::uvScale`, rejects missing UVs and scales
shared UV objects once through an identity map. Void stores a separate value slot per
vertex, so each UV0 slot is updated once; equal values are not deduplicated. Like that
reference operation, normals/tangents/other attributes stay unchanged; this is not tangent
regeneration or a new material transform policy. Secondary Bevy `157e1ce6`,
`bevy_mesh/src/mesh.rs::ATTRIBUTE_UV_0/try_attribute_mut`, supplies Float32x2 attribute editing;
no dedicated UV-scale helper was found or executed there. No extra UV sets or GPU upload.

Actual red: **3 missing-API/type diagnostics**, exit1 before codegen. With `0455905f`, native
new suite **304/304**, shared translation **304/304**, MeshData **361/361**, Pick **329/329**,
all0. JS new suite **65pass/1fail (66)**: its separate36-case signed/zero-factor, layout,
skin and index-storage slot matrix passes, as do failure guards; only real CPU picked-UV
consumer fails on the already parked `interpolateUv` stride TDZ. The top-level mutating
assertion also retains rich-assert's copied-ref emission, currently masked by that stride
error before UV comparison. Both compiler cards name the site; neither call moved outside
assert nor the original stride local was renamed. Test remains in the existing index.

Existing oracle runner: actual Heaps `2b84cc23`, Haxe4.3.7/Nodev24.18.0,
**3/3 AGREES**, tolerance0. C/JS/Heaps **3rows/27 named fields exactly equal**, separately
compared. `tests/oracle/meshUvScale3d.cases` uses shared UV objects in the real reference,
then compares getCPUBuffer UV values and retained normal/tangent/index samples with the
actual packed writer. It is not whole-buffer, rendered-normal-map or GPU equivalence.
Three relevant source files byte-match across pins. Binary/support `b1f63337f`, source tree
`e81c096e78bc94ac8a3364920418183c98ccc3d1`.

`src/test/meshUvScaleCheck.ms` owns preservation, picking and atomic/error pins. Its UV-only
writes leave position bounds unchanged; preflight rejects missing UVs, malformed storage,
nonfinite factors and unrepresentable targets before publishing any mutation. The existing
coordinate-range helper now serves XYZ and UV consumers, hence the translation regression
check. This is behavior coverage, not a float-precision or performance campaign.

Receipts `out/m6MeshUvScale{Red,Heaps,RedReference}B1f63337f20261021.{log,exit}` and
`out/m6MeshUvScale{Tests,JsTests,Translation,MeshData,Pick,Oracle,Js}GreenB1f63337f20261021`.
Aggregate Green is1 because JS picker fails; arithmetic/reference checks are0. Exact field
audit `out/m6MeshUvScaleCrossBackendB1f63337f20261021.log`; actual test ESM preserved at
`out/tmp/meshUvScaleJsCapture/unit.emitted.js`. No SDK/compiler/vendor edits, source-level
workaround, full JS-consumer, GPU/browser/full-index/performance or full-stack acceptance.

### Mesh position baking: historical b1 checkpoint, JS consumers since cleared

`meshData.ms::translate` extends the existing CPU geometry-writer idiom, not node placement
or automatic GPU resource updates. Primary Heaps `b9aa6dcb`,
`h3d/prim/Polygon.hx::translate/getCPUBuffer/getBounds`, shifts positions while retaining the
other attribute arrays and computes bounds from the shifted points. Secondary Bevy
`157e1ce6`, `bevy_mesh/src/mesh.rs::try_translate_by`, also edits positions only; it warns that
entity AABBs are not updated automatically. Void's owned MeshData bounds already belong to
its writers, so this operation uses existing `recomputeBounds` rather than leaving that cache
stale. `draw/meshHolders.ms::newMesh/addMeshData` owns GPU upload/CPU-copy lifetime separately.
Ordinary placement still uses existing node transforms; this helper is explicit pre-upload baking.
No skeleton/IBM retargeting, posed-skin integration or normal/tangent transform policy is added.

Prerequisite public vertex/tangent/skin/index writers ran on C/JS, both0, producing
`3 3 24 1` (vertices,indices,stride,tangentW). The first red mixed missing API with owned
fixture mistakes (`assert` in a non-test helper and a missing bounds-extension import);
those outputs remain. Corrected Retry1 isolates **4 missing-API/type diagnostics**, exit1
before codegen, not an executed test verdict. After `56800619`, native **304/304**,
existing MeshData **361/361** and Pick **329/329**, all0. New native coverage uses18 layout/
skin/index combinations, CPU picking, owned-copy/empty cases and atomic failure guards.
`src/test/meshTranslationCheck.ms` owns those conditions. Input/target coordinates are
preflighted before any write, then existing bounds recomputation runs; no speed claim.

Existing oracle runner executes actual Heaps `2b84cc23`, Haxe4.3.7/Nodev24.18.0:
**3/3 AGREES**, tolerance0. C/JS/Heaps **3rows/27 named fields exactly equal**, independently
compared, including translated getCPUBuffer positions, getBounds and retained attributes.
`tests/oracle/meshTranslation3d.cases` adapts Heaps' CPU attribute order to Void's interleave;
this is not whole-buffer identity or GPU acceptance. Five relevant Heaps files byte-match
across pins. Binary/support `b1f63337f`, source tree `70dc7c57cd66cb5fb7a314721944667a77eafc6a`.

Historical b1 full JS unit was **64pass/2fail (66)**, exit1; unchanged afcd rerun is66/66:
- Existing `meshData.ms::interpolateUv` has `const stride=data.stride()`, emitted as
  `const stride=stride(data)`, so textured CPU picking reaches the known extension/local TDZ.
  Existing compiler card `2026-10-16-js-extension-local-name-capture.md` owns this sighting.
- `assert translate(copy,...).ok` is rich-decomposed into a copied ref-argument temporary;
  translation succeeds on that temporary but the caller's copy is unchanged. This is NOT
  struct/Vec aliasing; that initial attribution was retracted after reading emitted code.
  New compiler card `2026-10-21-js-rich-assert-ref-argument-mutates-temporary.md` retains the
  reduction: C305/305, JS64pass/3fail(67), with scalar Result/bool/owned-Vec triggers and
  ordinary-call, loop/plain-assert and deep-copy controls passing. No ref-call movement,
  clone wrapper, stride rename, weaker assertion or skip was applied.

Receipts `out/m6MeshTranslation{PrerequisiteC,PrerequisiteJs,Red,Heaps}B1f63337f20261021`,
isolated red `out/m6MeshTranslationRedB1f63337f20261021Retry1`, and
`out/m6MeshTranslation{Tests,JsTests,MeshData,Pick,Oracle,Js}GreenB1f63337f20261021.{log,exit}`.
Aggregate Green is1 because the JS unit fails; exact field comparison is
`out/m6MeshTranslationCrossBackendB1f63337f20261021.log`. Rich-assert receipts
`out/m6RichAssertRefProbe{C,Js,}B1f63337f20261021.{log,exit}`; emitted test/reduction saved in
`out/tmp/meshTranslationJsCapture/` (meshData.afterOracle is explicitly a later emission).
No SDK/compiler edits, GPU/browser/performance/full-index or full JS-consumer acceptance.

### Frustum bounds frontier: reference probe only

Heaps `b9aa6dcb` `h3d/col/Frustum.hx::intersectPlanes/getBounds` intersects eight named
plane triples, transforms those points, then encloses them. Actual registered Heaps
`2b84cc23` execution agrees on three finite controls: identity bounds `[-1,-1,0;1,1,1]`,
90-degree/aspect-two perspective with near1/far9 `[-18,-9,1;18,9,9]`, then scale(2,3,-1)
and translation(7,-2,4) `[-29,-29,-5;43,25,3]`. All18 coordinates agree within1e-9.
This alone does not settle a public finite-volume contract for arbitrary raw Frustum planes:
replacing identity's far plane with constant-positive `(0,0,0,d=-1)` gives flat z=0 bounds,
while `hasPoint(0,0,100)` is true and the returned box excludes it. Default degenerate planes
return Heaps' empty sentinel box. Copying nominal corner enclosure is not evidence of a
boundedness validator or conservative enclosure of an unbounded half-space intersection.

Secondary Bevy `157e1ce6`, `bevy_shape/src/view_frustum.rs::ViewFrustum::corners` and
`half_space.rs::HalfSpace::intersection_point`, has fallible corner triples; it explicitly
permits NaN far corners for inactive far half-spaces. Source read only, not Rust execution.
No Void API, error/precondition policy, validator, renderer change or forced divergence was
implemented. A later bounds API must settle canonical finite-camera input versus arbitrary
raw half-spaces first; this candidate does not hold up other reference-settled CPU work.

Five relevant Heaps files byte-match across pins. Haxe4.3.7/Nodev24.18.0, installed b1f63337f,
source tree `8e55a66f01e48bacd29599145b875163eaa23ea0`. Probe:
`out/tmp/frustumBoundsReference/FrustumBoundsProbeRetry1.hx`, build/run via its runRetry1.sh.
Actual build/run/aggregate0 receipts `out/m6FrustumBoundsReference{Build,Run,}20261021Retry1`.
Original probe printed all rows but left the Node event loop alive: owned Node was terminated,
Run/aggregate143; original source/logs/exits preserved without Retry1 suffix. Retry1 uses the
existing Haxe-oracle harness's explicit process exit. No port/native/JS/GPU/perf verdict.

### Sphere point/pair predicates

`src/void3d/sphere.ms` `Sphere3D` adds point membership and pair overlap in the same value-
geometry idiom as Bounds3D, not a collider hierarchy, physics system or scene integration.
Primary Heaps `b9aa6dcb`, `h3d/col/Sphere.hx::contains` / `inSphere`, uses strict squared-
distance thresholds. Surface points and pair tangency therefore do not count. Radius zero
keeps Heaps' exact predicates: point membership and zero/zero overlap are false, while a
zero-radius center inside a positive-radius sphere satisfies the pair threshold.
Secondary Bevy `157e1ce6`, `bevy_shape/src/bounding/bounded3d/mod.rs`,
`BoundingSphere::intersects`, uses `<=` and includes tangency; this port follows Heaps, not
that contact policy. Internal distances/combined radius use float64; no normalization or
new renderer/ABI/model-transform policy is involved.

Actual API red: unresolved sphere module, exit 1 before codegen. After `339e06de`, native
**303/303** and JS **65/65** tests passed, both exit 0. Four groups cover translated centers,
all axis surfaces/interior/diagonal separation, pair symmetry/nesting/tangency and radius zero.
Actual Heaps `2b84cc23`, Haxe 4.3.7 / Node v24.18.0, regenerated/checked **8/8 AGREES**.
C/JS/Heaps match **24/24 classifications exactly**, tolerance 0. Sphere reference source
byte-matches `b9aa6dcb`; source tree `5664e77aa8563f35a63472c798da4bb7dd921604`, binary/support
`b1f63337f`. These independent predicates do not replace the original Vec3 normalizer or
claim to unpark the Ray/Plane JS compiler failure.

Receipts: `out/m6SphereQueryRedB1f63337f20261021.{log,exit}` and
`out/m6SphereQuery{Tests,JsTests,Heaps,Oracle,Js,CrossBackend}GreenB1f63337f20261021.{log,exit}`;
aggregate `out/m6SphereQueryGreenB1f63337f20261021.{log,exit}`, actual 0. Tests are registered
in the existing index and the oracle glob. No GPU, performance or whole-index claim.

### Full sphere containment in Bounds

Zone/region code can ask whether the **whole** sphere fits:
`bounds.containsSphere(center, radius)`, with all inputs in the same coordinate space.
A center inside the box is insufficient when its radius crosses a face. Primary Heaps
`b9aa6dcb`, `h3d/col/Bounds.hx:201`, checks center-minus/plus-radius against all six limits.
Both limits are closed, like `containsBounds`: a radius-zero sphere on a max face is contained,
although the existing half-open point `contains` predicate rejects that face. No automatic
coordinate transform, Sphere object, scene trigger or physics policy was added.

Secondary Bevy `157e1ce6`, `bevy_shape/src/bounding/bounded3d/mod.rs`, has closed AABB
containment but its cross-type Sphere method is intersection via closest point, not full
sphere containment; no direct `contains_sphere` appears there. This port follows Heaps'
full-volume predicate using existing Bounds/Vec3/scalar data and float64 comparison arithmetic.

Actual missing-API red: **10 property diagnostics**, exit 1 before codegen. After `33874910`,
**327/327 native tests passed**, exit 0. Three new groups cover center-vs-volume, all min/max
face contacts/crossings, empty/degenerate boxes and radius zero. Actual Heaps regenerated
and checked **28 rows: 25 AGREES + 3 existing declared differences**, exits 0/0. Executed pin
`2b84cc23`, Haxe 4.3.7 / Node v24.18.0, unchanged binary/support `b1f63337f`.
The C and JS programs match on all 28 rows; all **7 new rows / 21 volume classifications**
also match Heaps exactly, tolerance 0. Prior 21 reference rows are unchanged. CPU source tree
`bb8d1510d2f12faf64d14f8e03c0ecea4782a63b`.

Receipts: `out/m6BoundsContainsSphereRedB1f63337f20261021.{log,exit}` and
`out/m6BoundsContainsSphere{Tests,Heaps,Oracle,Js,CrossBackend}GreenB1f63337f20261021.{log,exit}`;
aggregate `out/m6BoundsContainsSphereGreenB1f63337f20261021.{log,exit}`, actual 0. Pure JS
oracle clients avoid native-only GPU fixture imports; no existing test/normalization producer
was renamed or bypassed. No renderer/ABI change, GPU capture, speed or whole-index claim.

### Line/plane world hit: native checkpoint, JS producer blocked

`ray.linePlaneIntersection(plane)` returns `Result<Vec3 | null, RayPlaneError>` using existing
Vec4 coefficients `normal dot point + w = 0`. The name deliberately says **line**: primary
Heaps `b9aa6dcb`, `h3d/col/Ray.hx:83` `intersect`, accepts signed hits behind the origin and
returns the origin for a coplanar line. Parallel separation returns null. Its absolute
parallel/coplanar tolerance remains 1e-10. Computation stays float64 until publishing float32
coordinates; nonfinite inputs and unrepresentable output coordinates are explicit errors.
No separate Plane/collider type or scene picking integration was added.

Secondary Bevy `157e1ce6`, `bevy_shape/src/ray.rs::Ray3d::intersect_plane` and
`plane_intersection_point`, instead require denominator and forward distance above
`f32::EPSILON`. This API preserves Heaps' line meaning, not Bevy's half-ray semantics.
Before implementation, a direct nullable-Vec3 Result protocol probe passed C **302/302** and
JS **64/64**, covering two point payloads, null miss and error. That does not close the older
compound-result compiler card for every union/carrier.

Actual API red: **13 missing enum/method diagnostics**, exit 1 before codegen. Native
`rayPlaneCheck.ms` then passed **306/306**, exit 0. Actual registered Heaps `2b84cc23`, Haxe
4.3.7 / Node v24.18.0, regenerated the new oracle and native check: **12/12 AGREES**, exits 0/0.
Ray/Plane sources byte-match `b9aa6dcb`. Cases include forward/behind/zero-distance, coplanar,
parallel, stationary, oblique, coefficient scaling and real Frustum near/far plane consumers.
CPU source tree `c4ffe2d0c32524a4112d2bf66c9bf267efba6ce3`, checkpoint `ef4326e8`, BUILD `b1f63337f`.

**Historical b1 JS was blocked**: **62 passed / 6 failed (68)**; unchanged afcd rerun is68/68. The existing
`Ray.fromPoints -> Vec3.normalized` producer emits
`const lengthSquared = lengthSquared(a)` in `math3d.js`, causing TDZ before the six queries.
The original local at `src/math/math3d.ms:82` is unchanged. Reduced same-source controls:
direct Vec3 squared length and Quat normalization pass; Vec3 normalization alone fails;
C **302/302**, JS **63/1**. This is a new same-module sighting on existing compiler card
`../.inbox/compiler/2026-10-16-js-extension-local-name-capture.md`, now owned by Nim Audit.
No local rename, alternate normalizer, producer bypass or JS skip. Both tests and native
oracle remain registered. Installed afcd remeasurement above clears this site's capture hold.

Receipts: `out/m6RayPlaneRedB1f63337f20261021.{log,exit}`,
`out/m6RayPlane{Tests,JsTests}GreenB1f63337f20261021Retry1.{log,exit}` (0/1),
`out/m6RayPlaneRetry1B1f63337f20261021.{log,exit}` (aggregate 1),
`out/m6RayPlane{HeapsNative,OracleNative,NativeReference}B1f63337f20261021.{log,exit}` (all 0),
`out/m6RayNormalizationCapture{C,Js,}B1f63337f20261021.{log,exit}` (0/1/1).
Repro source `out/m6RayNormalizationJsCapture20261021.ms`, emitted JS
`out/tmp/rayPlaneJsCapture/math3d.emitted.js`. The first JS attempt stopped on an unnecessary
C-only GPU test-helper import, a distinct setup failure retained in its original receipt.
Deleting that unneeded dependency also strengthened the integer-axis checks to exact equality;
it did not alter the real normalization producer or weaken the failing JS cases. No GPU,
performance, complete JS or whole-index acceptance is claimed for this checkpoint.

### World-sphere frustum culling

Apps can test a world-space volume, not just its center:
`frustum.intersectsSphere(worldCenter, worldRadius)`. A sphere touching/crossing a camera
plane can remain a candidate even when `containsPoint(worldCenter)` is false. This follows
Heaps `b9aa6dcb`, `h3d/col/Frustum.hx::hasSphere`, and the center/radius data consumed from
`h3d/col/Sphere.hx`. It is the same conservative six-plane culling test, not a narrow-phase
sphere/frustum collision solver; corner false positives can remain. No collider or physics.

Heaps normalizes its planes on load. `Frustum3D` retains its existing unnormalized Vec4
representation, so the rejection test compares signed plane distance against
`-radius * length(normal.xyz)`, in float64. Only spatial normal components participate.
The shared distance helper keeps the previous point predicate unchanged. Contact and radius
zero follow Heaps; Bevy's related sphere predicate rejects contact instead. Near/far both
participate. Callers supply world-space spheres: no new model-transform/radius-scaling policy,
renderer filtering switch, layout/ABI change or automatic culling integration was added.

Actual missing-API red: **18 property diagnostics**, exit 1 before codegen, not an executed
test verdict. After `d44cef04`, **317/317 native tests passed**, exit 0. Four new groups cover
six-plane contact/separation, radius-zero point agreement, perspective slopes/depth/camera
movement, and stored nonunit planes. Actual Heaps regeneration/check both exited 0;
Frustum/Sphere source matches `b9aa6dcb`, executed pin remains registered `2b84cc23` with
Haxe 4.3.7 / Node v24.18.0. **17/17 oracle rows agree**. C, JS and the real-Heaps snapshot
match exactly for **51/51 classifications**, including the prior eight point rows unchanged.
Calibration covers finite world-space centers/nonnegative radii; no GPU or speed proof.
CPU source tree `369a5676de22053c1037b5686514452d19aeea55`, binary/support BUILD `b1f63337f`.

Receipts: `out/m6FrustumSphereRedB1f63337f20261021.{log,exit}` and
`out/m6FrustumSphere{Tests,Heaps,Oracle,Js,CrossBackend}GreenB1f63337f20261021.{log,exit}`;
aggregate `out/m6FrustumSphereGreenB1f63337f20261021.{log,exit}`, actual 0. Existing oracle
retention option kept the generated source for the JS run. Existing Bounds/list filtering
still uses its unchanged predicate; the native suite retains its old consumer checks too.

### World-point frustum containment

World-space anchors/markers can ask whether their point lies in the camera volume without
constructing geometry: `frustum.containsPoint(worldAnchor)`. This is frustum containment,
not occlusion, material visibility or an automatic change to renderer filtering.

Primary Heaps `b9aa6dcb`, `h3d/col/Frustum.hx:91` `hasPoint`, checks its six signed half-spaces
and includes contact. The new method uses existing `Frustum3D` Vec4 planes and the same
`normal dot point + w` sign, evaluating it in float64. Positive plane normalization cannot
change this sign, so stored planes need not be normalized. Near and far both participate,
matching Heaps' default `checkNearFar=true`; no skip-depth option or new plane type was added.
Secondary Bevy `157e1ce6`, `bevy_camera/src/primitives.rs::Frustum::intersects_sphere`, uses
`<= 0` rejection for its zero-radius sphere, excluding contact. This port follows Heaps and
its existing closed-contact Bounds culling policy, not a claim of Bevy contact parity.

Actual missing-API red: 20 property diagnostics, exit 1 before codegen, not an executed test
verdict. After `fe08b437`, **313/313 native tests passed**, exit 0. Three new groups cover all
six outside planes/contact, perspective width/near/far/behind-eye, camera translation and
unnormalized stored planes. Actual registered Heaps `2b84cc23` / Haxe 4.3.7 / Node v24.18.0
regenerated the new oracle; its Frustum source byte-matches `b9aa6dcb`. **8/8 oracle rows agree**.
The same generated query program ran on JS; a separate check compared C, JS and the generated
Heaps snapshot exactly: **24/24 point classifications equal**, tolerance 0.
CPU source tree `210d2125e91c92ec3ddfbf5f4a517207520b2624`, binary/support BUILD `b1f63337f`.

Receipts: `out/m6FrustumPointRedB1f63337f20261021.{log,exit}`,
`out/m6FrustumPoint{Tests,Heaps,Oracle}GreenB1f63337f20261021.{log,exit}`,
`out/m6FrustumPoint{Oracle,Js}GreenB1f63337f20261021Retry1.{log,exit}`,
`out/m6FrustumPointRetry1B1f63337f20261021.{log,exit}` and
`out/m6FrustumPointCrossBackendGreenB1f63337f20261021.{log,exit}`. Retry aggregate exited 0.
Original aggregate remains 1: the JS invocation followed oracle cleanup of its generated
source and reported file-not-found, not a compiler/geometry failure. The retry uses the
harness's existing `ORACLE_KEEP=1` retention option; no new runner or bypass.

Existing Frustum layout, extraction, Bounds filtering and renderer/ABI are unchanged. Tests
exercise existing list consumers too; no GPU/web capture, performance or whole-index acceptance
is implied. The new case file is discovered by the existing gate3D oracle glob.

### Bounding-sphere precision: back on the Heaps calculation

On 2026-10-21, three new native tests demonstrated valid finite boxes producing nonfinite
`boundingSphereRadius` results: **321 passed / 3 failed**, exit 1. Both C and JS print probes
confirmed `NaN, NaN, NaN, Infinity` for subnormal line/flat extents, a wide line whose float32
edge difference overflows, and a wide cube whose diagonal overflows before the final half.
The final four radii themselves fit float32. This is not a request for a wider public API.

The fix follows Heaps `b9aa6dcb`, `h3d/col/Bounds.hx:393`: widen endpoints before subtraction,
compute squared diagonal/square root/half in float64, narrow once at return. Emitted C before
and after is retained under `out/tmp/boundsSpherePrecision/{before,after}.c`; the export stays
`float`, while the repaired edge intermediates are `double`. Bevy `157e1ce6`,
`bevy_shape/src/bounding/bounded3d/mod.rs::Aabb3d::bounding_sphere`, also defines radius as half
the diagonal; no Bevy numeric or performance comparison was executed. No new mechanism.

**324/324 native tests passed**, exit 0. Repaired C and JS probes both exited 0 and printed
identical four finite radii; a separate check matched each to the expected float32-rounded
float64 calculation. Actual Heaps regeneration/check then exited 0/0: **21 cases, 18 AGREES
and 3 existing declared differences**, including all four new radius cases. Their normalized
outputs use tolerance 1e-5 and map a nonfinite result to a failing negative sentinel, not NaN.
The obsolete `bounds-sphere-rescale` row and source marker were removed together; a targeted
row/tag audit exited 0 with no unlisted source markers. CPU source tree
`68ff77537f9e7ae8bb6a3a8e9bcd043dddd3d5c7`, implementation `56b24fa2`, binary/support `b1f63337f`.

Receipts use prefix `out/m6BoundsSphere`: `BoundsRedB1f63337f20261021`,
`{Repro,Js}RedB1f63337f20261021Retry1`, `{Repro,Js,Bounds}GreenB1f63337f20261021`,
`{Heaps,Oracle}GreenB1f63337f20261021Retry1`, `OracleRetry1B1f63337f20261021`, and
`{CrossBackend,Pending}GreenB1f63337f20261021`, each with `.log`/`.exit`. Original setup failures
remain: the first print source omitted its top-level call (no numeric execution); the first
oracle attempt referenced nonexistent `emit2` and stopped before codegen. Corrected fixture
uses existing `emit1`; the original green-attempt aggregate remains exit 1, not overwritten.

Only tests/oracle call this public radius method in the current source. Frustum/picking
algorithms, Bounds layout and other accessors are unchanged, so their suites and capture
controls had no new contract to observe and were not rerun. Full gate/GPU/web remain held.
The result type remains float32: final radii outside its range still need a separately chosen
wider API if a consumer requires them. No all-input finite-result or speed claim is made.

### Weighted-quaternion frontier: reference safety boundary

A read-only frontier probe on 2026-10-21 found that directly porting Heaps
`h3d/Quat.hx:366` `weightedBlend` can lose a valid half-turn when equivalent input rotations
use opposite quaternion signs. Actual registered Heaps `2b84cc23`, Haxe 4.3.7 / Node v24.18.0:

| Inputs, weights 0.5/0.5, identity reference | X-axis result | Y-axis result |
| --- | --- | --- |
| Same half-turn quaternion twice | Correct half-turn | Correct half-turn |
| Half-turn quaternion and its negation | Identity, wrong | Identity, wrong |

These are finite unit quaternions. Only the second input's representation sign changes.
The branch `if (mulRes.w < 0)` does not align opposite vector components when relative `w`
is exactly zero; accumulation cancels, and `normalize` falls back to identity. Both axes
reproduce the same invariant failure with passing same-sign controls. Haxe build exited 0;
Node invariant probe exited 1, **2 failures / 4 cases**.

A second probe crossed the real consumer boundary: public `LinearAnimation` constant curves
-> `BlendSpace2D.createInstance` / `sync` -> animated Object's output matrix, with three
blend-space points and an edge query yielding weights 0.5/0.5/0. The same two controls passed
and two sign variants produced identity matrices, build 0 / invariant run 1. This was CPU
Object animation, not a rendered or Skin/GPU test. `LinearAnimation.hx:201-219` preserves the
sample's sign in decomposed output; `BlendSpace2D.hx:143-146` passes it to `weightedBlend`.
Quat, LinearAnimation, BlendSpace2D and Animation source files byte-match the source-reading
checkout `b9aa6dcb`; executed provenance remains `2b84cc23`.

Probe sources are `out/tmp/weightedQuatReference/{WeightedQuatProbe,BlendSpaceProbe}.hx`;
receipts are `out/m6{WeightedQuat,BlendSpace}Reference{Build,Run,}20261021.{log,exit}`.
Secondary Bevy source `157e1ce6`, `crates/bevy_animation/src/animatable.rs`,
`impl Animatable for Quat::blend`, uses iterative SLERP, not this relative normalized sum.
No Rust execution or animation-graph weight-consumer comparison was performed; it is not a
verified drop-in replacement. No new Void API, reference/vendor patch, intentional-divergence
permission or failing oracle snapshot was added. Candidate multi-clip extension needs an
approved safety contract before implementation. Existing two-clip composition is unchanged;
primitive oracle acceptance below does not accept this candidate.

### Executed primitive samples against Heaps

On 2026-10-21, the existing `scripts/oracle.sh` harness ran `regen` then `check` for
`tests/oracle/primitives3d.cases`, serial default buildslot. Both and aggregate exited 0:
**11/11 AGREES**, no declared divergence. Windows native MetaScript binary/support BUILD
`b1f63337f`; actual Haxe 4.3.7 / Node v24.18.0 and registered Heaps `2b84cc23` are recorded in
the generated snapshot. CPU source tree `6185562952832e4dce27ea1d285390f7c5b70e26`.

Registered haxelib is not the source-reading checkout at `b9aa6dcb`. Grid, GeoSphere, Sphere,
Cylinder, Disc, Capsule, Polygon, Bounds, Point and UV files were byte-compared between those
two checkouts and matched; no global haxelib configuration was changed. Executed provenance
remains `2b84cc23`, not a claim that the whole newer checkout ran.

Rows cover selected positions, unit-normal components, counts/UVs for Grid, GeoSphere, Sphere,
Disc, vertical Capsule (including zero length), plus Bounds intersection. Reference normal
components are normalized without mutating `Sphere.normals`, which aliases its positions:
this compares the unit-normal output contract, not the unnormalized source buffer's length.
The nonradial GeoSphere ID-6 anchor was confirmed by actual Heaps execution. Per-row tolerance
is 1e-5; these finite selected samples are not full-buffer, rendered, Mikk or speed comparisons.
Cylinder is not in this executed matrix. `gate3d.sh`'s existing oracle glob discovers the new
case file; no new runner or bypass was added. Receipts:
`out/m6PrimitiveOracleRegen20261021.{log,exit}`,
`out/m6PrimitiveOracleCheckB1f63337f20261021.{log,exit}` and aggregate
`out/m6PrimitiveOracleB1f63337f20261021.{log,exit}`.

A separate actual Haxe Cylinder constructor probe then built and ran, exits 0/0. An apparent
source-order concern was not a bug: generated JS passes `super(pts,null,normals)` because
Haxe resolves the skipped optional UV parameter by type. No reference patch or dynamic type
bypass was needed. Quads was also byte-compared equal between the two Heaps pins. After
adding centered/bottom-origin Cylinder samples (private Quads fields read only in the oracle),
`regen`, `check` and aggregate **all exited 0**, **13/13 AGREES** on the same toolchains.
CPU source tree `a344b43ad3627954a83bf5a6e447122485101adf`. Original 11-row receipts remain;
new oracle receipts append `Retry1` before their extensions. Constructor receipts:
`out/m6CylinderReference{Build,Run,}20261021.{log,exit}`. This extends sampled CPU reference
coverage to Cylinder; it does not extend Mikk, full-buffer, rendered or performance coverage.

### Octahedral GeoSphere, reference boundary

Heaps `b9aa6dcbb2307b03c1f435e87bdb036060100984` `h3d/prim/GeoSphere.hx` starts with
six octahedron vertices/eight faces, creates three normalized midpoint vertices per face
without welding neighboring faces, and replaces each face with four. At subdivision level n,
counts are `8*4^n - 2` vertices and `8*4^n` triangles. This is not Bevy's icosphere:
`157e1ce6` `SphereMeshBuilder::ico` uses `hexasphere::IcoSphere`, a different base/subdivision
contract and radial normals. Equal subdivision parameters are not equivalent geometry or
valid performance controls.

Heaps GeoSphere does not override `Polygon.addNormals`; when supplying Lit normals, follow
that source's area-weighted per-index accumulation and normalize last. Welding midpoint IDs
or substituting radial Sphere normals would change its shading. The source-arithmetic pin at
level 1, ID 6 has mapped unit position `(0.5,0.707106781,-0.5)` and normal
`(0.774596669,0.623347261,-0.106949482)`, not the radial vector. This anchor was calculated
from the read source; no executed Heaps comparison is claimed.

`meshData.ms` `addGeoSphere` reuses existing geometry writers, Y/Z mapping and reversed winding.
It generates Lit-only data rather than inventing a spherical UV profile over Heaps' inherited
planar UV fallback. Iterative int64 count preflight checks each level before multiplying the
next one, so even signed-maximum requested subdivisions refuse without a huge loop/allocation.
`meshDataCheck.ms` pins counts, source IDs/normals, winding, picking and wide append.

Windows native CPU, 2026-10-21, binary/support BUILD `b1f63337f`, default buildslot:
`msc test src/test/meshDataCheck.ms` first exited 1 at missing `addGeoSphere`, no codegen.
After implementation, serial mesh **361/361**, picking **329/329**, material **349/349**,
all three exits and aggregate 0. CPU source tree `e1333e9b47b1662f371f93618d6dd0430c789503`.
Levels 0 through 3 and the nonradial normal anchor actually ran. Receipts:
`out/m6GeoSphereRedB1f63337f20261021.{log,exit}` and
`out/m6GeoSphere{name}GreenB1f63337f20261021.{log,exit}`. No UV, Mikk, GPU or speed claim.
This remains above the sphere-dependent split point.

### Shared grid primitive, reference boundary

Heaps `b9aa6dcbb2307b03c1f435e87bdb036060100984` `h3d/prim/Grid.hx` creates a shared
`(width+1)*(height+1)` lattice, six indices per cell and UVs `(column/width,row/height)`.
It starts at the origin with positions scaled by the requested cell dimensions. Bevy `157e1ce6`
`crates/bevy_mesh/src/primitives/dim3/plane.rs` `PlaneMeshBuilder::build` uses the same shared
lattice in XZ, but centers its geometry and expresses resolution as subdivisions plus two
vertices. Use Heaps' origin/cell-count semantics, mapping its Y to Void Z and reversing
winding so triangles agree with +Y normals. GeoSphere's octahedral subdivision is a separate
unimplemented feature, not necessary machinery for this Grid row.

`meshData.ms` `addGrid` extends the existing primitive writers and append guard. A positive
cell count/size and finite total X/Z extents precede writes; int64 vertex preflight precedes
the six-corners-per-cell expansion. `meshDataCheck.ms` pins both layouts, shared IDs, UV ray
picking, winding and a generated 255x255-cell grid crossing the reserved u16 index boundary.
This is flat mesh geometry, not terrain deformation, a scene node, collider or GPU feature.

Windows native CPU, 2026-10-21, binary/support BUILD `b1f63337f`, default buildslot:
`msc test src/test/meshDataCheck.ms` first exited 1 at missing `addGrid`, no codegen.
After implementation, serial mesh **358/358**, picking **329/329**, material **349/349**,
all three exits and aggregate 0. CPU source tree `ddb1a97f530512961de1f453a4a45dd310661d46`.
The native check generated the full 65,536 vertices/390,150 indices before promoting/validating
and appending another cell; it was not a fabricated vertex-array length. Receipts:
`out/m6GridRedB1f63337f20261021.{log,exit}` and
`out/m6Grid{name}GreenB1f63337f20261021.{log,exit}`. No Mikk, rendering or benchmark claim.

### Vertical capsule primitive, reference boundary

Heaps `b9aa6dcbb2307b03c1f435e87bdb036060100984` `h3d/prim/Capsule.hx` constructor
builds two half-sphere grids and an axial cylinder, with radial normals. Axis.Z followed by
Void's Y/Z mapping gives the vertical form; straight length is the distance between cap
centers, not the total tip-to-tip height. For `s` segments its source construction has
`2*(s+1)^2 + 4*s + 2` vertices and `4*s*s` triangles, including degenerate cylinder triangles
when straight length is zero (sphere geometry). Both source axes and winding must be mapped.

Bevy `157e1ce6` `crates/bevy_mesh/src/primitives/dim3/capsule.rs` `Capsule3dMeshBuilder`
uses the same two-hemisphere/cylinder construction and straight-length meaning, with separate
Aspect/Uniform/Fixed UV policies. Heaps' `defaultUnitCapsule` requests no UVs; its inherited
`Polygon.addUVs` is planar, not one of Bevy's profiles. `addCapsuleY` therefore extends existing
Lit geometry builders only, refusing textured receivers with existing `UvMismatch` instead of
inventing a UV policy. No additional axes, UV profile, collider or physics API is claimed.

`meshDataCheck.ms` pins radial distance from the center segment, normals, winding, zero-length
shape, curved-versus-box picking, appended wide IDs and preflight. Squaring signed maximum
segment counts fits int64, but multiplying that square by two or twelve need not: reject the
square against existing capacity before either expansion. Finite parameters also need a
finite combined cap extent; finite radius and straight length alone are insufficient.

Windows native CPU, 2026-10-21, binary/support BUILD `b1f63337f`, default buildslot:
`msc test src/test/meshDataCheck.ms` first exited 1 at missing `addCapsuleY`, no codegen.
After implementation, serial mesh **354/354**, picking **329/329**, material **349/349**,
all three exits and aggregate 0. CPU source tree `27d237f529b051aaec64ab898b48d715499ca70f`.
Receipts: `out/m6CapsuleRedB1f63337f20261021.{log,exit}` and
`out/m6Capsule{name}GreenB1f63337f20261021.{log,exit}`. No textured capsule, collider, GPU,
Mikk or performance acceptance. This remains above the sphere-dependent split point.

### Full disc primitive, reference boundary

Heaps `b9aa6dcbb2307b03c1f435e87bdb036060100984` `h3d/prim/Disc.hx` constructs an outer
ring plus a center vertex, one triangle per segment and radial UVs `(x/r+1,y/r+1)/2`.
Bevy `157e1ce6` `crates/bevy_mesh/src/primitives/dim2.rs` `CircleMeshBuilder::build`
delegates to `EllipseMeshBuilder`, which instead triangulates from one perimeter vertex.
Use Heaps' fan and UV convention, not Bevy's distinct vertex count/orientation.

`meshData.ms` `addDisc` is a full XZ-plane/up-normal mesh through existing primitive writers;
Y/Z conversion requires reversing the source triangle winding. No arc, annulus, ellipse,
collider or glTF TRIANGLE_FAN support is implied. Positive radius and at least three segments
are required rather than silently clamping the caller's requested resolution as Heaps does;
this preserves the existing fallible geometry-builder contract. The named pins in
`meshDataCheck.ms` exercise both layouts, surface-versus-square picking, normals/UV, wide
index append and preflight, without relying on Mikk's currently blocked path.

Windows native CPU, 2026-10-21, binary/support BUILD `b1f63337f`, default buildslot:
`msc test src/test/meshDataCheck.ms` first exited 1 at missing `addDisc`, no codegen.
After implementation, serial mesh **351/351**, picking **329/329**, material **349/349**,
all three exits and aggregate 0. CPU source tree `1f4c64f5a8576b7befe02e78343c56c451b498ce`.
Receipts: `out/m6DiscRedB1f63337f20261021.{log,exit}` and
`out/m6Disc{name}GreenB1f63337f20261021.{log,exit}`. No Mikk, GPU, arc or performance acceptance.
The shared sphere append guard/error keeps this row above the held split point.

### Open cylinder sides, reference boundary

Heaps `b9aa6dcbb2307b03c1f435e87bdb036060100984` `h3d/prim/Cylinder.hx` builds four
vertices per side segment, smooth radial normals and UVs `(1-u,1)` / `(1-u,0)`; it has no caps.
Its centered flag moves the axial interval from `[0,height]` to `[-height/2,height/2]`.
Bevy `157e1ce6` `crates/bevy_mesh/src/primitives/dim3/cylinder.rs` `CylinderMeshBuilder`
explicitly separates barrel and caps and offers `without_caps`; its Y-up barrel uses outward
CCW triangles. Void's `addCylinderSides` names that open-surface boundary, not a closed solid.

Reuse the existing MeshData vertex/triangle and new primitive append guards, preserving old
indices and automatic width promotion. Swap Heaps' Y/Z axis convention and corresponding
winding, as with sphere; no cap policy, collider, new storage or GPU program is introduced.
`meshDataCheck.ms` pins both layouts, centered/bottom placement, radial normals, open-axis
ray miss, side hit, winding, appended IDs and preflight. Mikk acceptance is independently
blocked by the recorded vendor issue, not claimed by ordinary geometry checks.

Windows native CPU, 2026-10-21, binary/support BUILD `b1f63337f`, default buildslot:
`msc test src/test/meshDataCheck.ms` first exited 1 at missing `addCylinderSides`, no codegen.
After implementation, serial mesh **348/348**, picking **329/329**, material **349/349**,
all three exits and aggregate 0. CPU source tree `6dc64cbc80b15bd6ab80a5f4534947b2ccf96b36`.
Receipts: `out/m6CylinderRedB1f63337f20261021.{log,exit}` and
`out/m6Cylinder{name}GreenB1f63337f20261021.{log,exit}`. No Mikk, GPU or performance acceptance
is added. This row depends on sphere's append guard/error, so remains above the M6 split point.

### UV sphere primitive, reference boundary

Heaps `b9aa6dcbb2307b03c1f435e87bdb036060100984` `h3d/prim/Sphere.hx` constructor,
`addNormals` and `addUVs` define a latitude/longitude grid with a duplicate seam, radial
normals, `u = 1 - x / sectors`, `v = y / stacks`, omitting one degenerate triangle per polar
cell. Full-sphere counts are `(sectors + 1) * (stacks + 1)` vertices and
`2 * sectors * (stacks - 1)` triangles. Bevy `157e1ce6`
`crates/bevy_mesh/src/primitives/dim3/sphere.rs` `SphereMeshBuilder::uv` uses the same grid
and polar-triangle omission, with a different UV orientation. These are source references,
not an executed performance comparison.

Reuse `meshData.ms`'s indexed primitive-builder idiom (`addTexturedCube`, `addPlane`) for a
full sphere through existing vertex/triangle writers. Void's Y-up mapping swaps Heaps' Y/Z,
so winding must swap too to remain outward CCW; normals come from the unit grid independent
of radius. Exact seam/pole endpoints avoid float32 `sin(pi)` leaving a tiny inverted polar ring.
Positive finite radius, at least 3 sectors/2 stacks, layout/storage and signed capacity checks
precede writes; no icosphere, partial sphere, collider type or GPU representation is added.
`meshDataCheck.ms` owns winding/grid, appended IDs/index promotion and actual ray/Mikk pins.
Appending indexed triangles to nonempty unindexed data would silently hide the old geometry;
the new builder refuses that ambiguous receiver instead of synthesizing or discarding topology.
This is an additive API guard, not a change to the older primitive builders.

CPU, Windows native, unchanged binary/support BUILD `b1f63337f`, 2026-10-21:
initial `msc test src/test/meshDataCheck.ms` stopped at missing `addSphere`, exit 1.
The first implemented run caught an owned float64 radius test-loop cast, exit 1, not a
production failure; after correction, the real 8x6 Mikk consumer aborted (exit 3) at vendor
`QuickSortEdges`. Picking **329/329** and importer/material **349/349** passed with sphere
production unchanged. The same sphere core/grid/ray/wide-append checks were then isolated
from Mikk in `meshDataCheck.ms`: **345/345**, exit 0. The exact Mikk geometry/checks remain
in `sphereTangentsCheck.ms`, registered in `src/test/index.ms`, not skipped or removed.
CPU source tree for core proof: `0558ca4deb777adebfe2391de9937cc26b65ac7e`.

Retained receipts under `out/`, suffix `B1f63337f20261021.{log,exit}`:
`m6SphereRed`, `m6Sphere{meshDataCheck,pickCheck,gltfMaterialCheck}Green`;
`m6SpheremeshDataCheckGreenB1f63337f20261021Retry1` records the original Mikk abort.
`m6SphereCoreGreen` is the independent core result. Isolating the Mikk tests first exposed
owned `assert` placement errors in helper/probe code (exit 1, no Mikk executed); corrected
`m6SphereTangentsRedB1f63337f20261021Retry1` and
`m6SphereMikk16RedB1f63337f20261021Retry1` both abort 3 at vendor line 1667. The latter is
`msc run out/m6SphereMikk16Repro.ms`, an independent 16x6 geometry. Original errors remain.
Sphere geometry is CPU-proven; full Mikk, rendered and whole-stack acceptance remain blocked.

### Mikk zero-shift UB, root and ownership boundary

Before the port, Void pinned mmikk/MikkTSpace `3e895b49d05ea07e4c2133156cfa94369e19e409` in `setup.sh`;
`mikkTangents.c` included its C source. Both `QuickSort` (line 1460) and `QuickSortEdges`
(line 1667) contain `(uSeed << t) | (uSeed >> (32 - t))` after `t = uSeed & 31`.
When t is zero, the right shift is 32: undefined in C. Both sphere sizes actually reached
the latter site; the former is the same expression by source, not a separately executed crash.
Upstream issue [#7](https://github.com/mmikk/MikkTSpace/issues/7) reports this exact fault.

Blender [c8103efbe3](https://github.com/blender/blender/commit/c8103efbe3bfa2487a2866a7cf22e3b7681338ef)
fixes its vendored `QuickSortEdges` with masked rotation. Bevy's manifest at `157e1ce6`
names `bevy_mikktspace` version 1; the separately inspected port at
`9de78a281bca0505142da521eb5152146da28656` `src/mikktspace/quick_sort_legacy.rs`
`quick_sort_by_key_with_seed` uses `wrapping_shl` / `wrapping_shr`, keeping counts in range.
This is not proof of the manifest's resolved lock revision. Godot's local `876b2903`
`thirdparty/misc/mikktspace.c` still has both UB expressions. Its closed issue #51767 was
resolved by [PR #120974](https://github.com/godotengine/godot/pull/120974), commit `90616d50`,
removing the unused C dependency, not by a demonstrated local rotate patch.

Technical recommendation: a provenance-marked, licensed tracked copy of the pinned C/header,
with defined rotation at both sites, retaining all callbacks/semantics and dropping the old
fetch only after checking consumers. No generic dependency patch framework or sanitizer
suppression. The port/license allows an altered copy if its origin and change are marked.
`heaps3dParity.md` explicitly forbids vendor edits in this session; ownership/permission for
that fix is a user decision, recorded on the M6 card. No vendor/cache/setup edit was made.

**Fixed 2026-10-23 (the person chose the tracked copy).** `src/void3d/mikktspace/` holds the pinned
`mikktspace.c/.h`, marked as altered, with both rotations masked (`(32-t)&31`); `mikkTangents.c`
includes it and `setup.sh` no longer fetches MikkTSpace. Red: on BUILD 4b5816aea the M5 stack's T0
aborted at vendor line 1667 (`shift exponent 32`). Green: `sphereTangentsCheck` 2/2, after the
check read the tangent at its real offset 12 (it read the colour at 8, never reached before the
abort); `meshDataCheck`, `skinTangentCheck`, `gltfMaterialCheck`, `skinMeshCheck` unchanged green.

**Ported 2026-10-27 (arc void-js).** The tracked copy and `mikkTangents.c` are replaced by
`src/void3d/mikkTangents.ms`, the triangle path of the same algorithm with the masked rotation and
the seeded sorts kept, so it runs on C and `--target=js`. `src/test/mikkTangentsPortCheck.ms` pins
the digest of 177 meshes that were bit-equal to the C before it was deleted.

### Bounds intersection, Heaps capability acceptance

Heaps `b9aa6dcbb2307b03c1f435e87bdb036060100984` `h3d/col/Bounds.hx` `intersection`
uses componentwise max of the two minimums and min of their maximums. It leaves separated
intervals inverted rather than clamping them into touching geometry. Bevy `157e1ce6`
`crates/bevy_shape/src/bounding/bounded3d/mod.rs` `Aabb3d` `IntersectsVolume::intersects`
confirms that contact counts as intersection; no speculative Bevy intersection-result API
is claimed. This is Euclidean interval intersection, not a glTF feature.

`bounds.ms` `intersection` reuses Bounds3D's value-return idiom, not a collider hierarchy.
`boundsCheck.ms` pins operand immutability, symmetry, containment, clipped ray queries,
face/edge/point contact, separated/empty sets and the existing all-bounds sentinel.
`contains` remains half-open; contact's zero-size result is nonempty under existing `isEmpty`.

Windows native CPU, 2026-10-21, binary/support BUILD `b1f63337f`, default buildslot:
`msc test src/test/boundsCheck.ms` first exited 1 with seven missing-`intersection` diagnostics
and no codegen/tests. This is the missing API red, not the particles union compiler blocker.
After implementation, serial bounds **321/321**, frustum **310/310**, picking **329/329**,
all three exits and aggregate 0; the latter two import Bounds3D through actual culling/picking
consumers. CPU source tree `c0d350d4720e076cee5f13ea56dfa424a1ddc3c7`.
Receipts: `out/m6BoundsIntersectionRedB1f63337f20261021.{log,exit}` and
`out/m6BoundsIntersection{name}GreenB1f63337f20261021.{log,exit}`. No new GPU or performance claim.

### glTF material descriptor shapes, sweep boundary

Heaps `b9aa6dcb` `h3d/shader/Texture.hx` and `PropsValues.hx` consume the selected texture
and scalar values; Bevy `157e1ce6` `load_material` uses parsed optional maps, factors and normal
scale. Khronos `b43260ee` `material.schema.json`, `material.pbrMetallicRoughness.schema.json`,
`textureInfo.schema.json` and `material.normalTextureInfo.schema.json` distinguish omitted
properties from explicit null: map descriptors/PBR are objects, factors are fixed numeric
arrays and normal scale is numeric. None of these defaults admits null.

`loadMaterial` (`gltf/materials.ms`), `loadEmission` and `loadNormalTexture` (`gltf/materialMaps.ms`) already reject nonnull malformed
values; use their existing `hasField` gates for explicit null too. Unsupported occlusion stays
refused, not silently dropped. No numeric metallic/roughness semantics, PBR model or map role
is introduced. `gltfMaterialCheck.ms` pins the descriptors and absence controls. This closes
the bounded material-shape sweep; more refusal-only rows are not the next capability work.

Windows native CPU, 2026-10-21, unchanged binary/support BUILD `b1f63337f`, default buildslot:
material **347 pass / 2 fail**, actual 1, then material **349/349**, importer **316/316** and
diagnostic **308/308**, all three exits and aggregate 0. CPU source tree
`f2e4c99f441bb3a46a1e1bd23947a93fea19fced`. Before the fix, the null PBR descriptor and null
occlusion assertions failed; after it, the full factor/map/scale and absence matrix executed.
Receipts: `out/m6MaterialShapesRedB1f63337f20261021.{log,exit}` and
`out/m6MaterialShapes{name}GreenB1f63337f20261021.{log,exit}`. No rendered/full-index acceptance.

### glTF alpha defaults, reference boundary

Heaps `b9aa6dcb` `h3d/mat/Material.hx` `refreshProps` derives blend, culling and alpha kill
from explicit material properties. Bevy `157e1ce6` `loader/gltf_ext/material.rs` `alpha_mode`
matches decoded Opaque/Mask/Blend and defaults only the optional cutoff. Khronos `b43260ee`
`specification/2.0/schema/material.schema.json` makes `alphaMode` a string (default OPAQUE),
`doubleSided` a boolean (default false), and `alphaCutoff` a nonnegative number (default 0.5).
Null is not absence. Its detailed cutoff rule also says to ignore cutoff outside MASK;
the bounded fix must retain that behavior rather than introduce a global schema validator.

Reuse `gltfJson.ms` `hasField` at the defaults in `loadMaterial` / `alphaCutoffOf`, retaining
existing typed/range checks and enum/error surfaces. `gltfMaterialCheck.ms` carries absent,
explicit-null/malformed and ignored-cutoff controls. No new material kind or rendering path.

Windows native CPU, 2026-10-21, binary/support BUILD `b1f63337f`, default buildslot:
material **345 pass / 2 fail**, actual 1, at explicit-null mode and MASK cutoff; after the three
presence-gate corrections, material **347/347**, importer **316/316**, diagnostic **308/308**,
all exits and aggregate 0. CPU source tree `90d77a347435a914caa44296caba8d06ce73b164`.
Receipts: `out/m6AlphaDefaultsRedB1f63337f20261021.{log,exit}` and
`out/m6AlphaDefaults{name}GreenB1f63337f20261021.{log,exit}`. No new rendered acceptance.

### glTF emission extension shape, reference boundary

Heaps `b9aa6dcb` `h3d/shader/pbr/PropsValues.hx` consumes a scalar and Bevy `157e1ce6`
`load_material` multiplies by the decoded strength. Neither shader/readback source makes
malformed JSON equivalent to a missing property. Khronos `b43260ee`
`specification/2.0/schema/extensions.schema.json` requires an object with object-valued entries;
`extensions/2.0/Khronos/KHR_materials_emissive_strength/schema/`
`material.KHR_materials_emissive_strength.schema.json` requires an object and, when present,
a numeric nonnegative strength. Default 1 applies to absence, not explicit null or another type.

Reuse `gltfJson.ms` `hasField`, `JsonKind.Object`, `numberOf` and the existing nonnegative check
in `emissiveStrengthOf`; validate before the no-emission fast path. No generic extension
registry, shader/default change or global schema validator is needed. `gltfMaterialCheck.ms`
carries absent/default controls, malformed containers and explicit invalid scalars with both
zero and nonzero factors. This is a boundary-validation row, not new PBR support.

Windows native CPU, 2026-10-21, binary/support BUILD `b1f63337f`: `msc test`
`src/test/gltfMaterialCheck.ms` observed **343 pass / 2 fail**, actual 1, on the malformed
container/default and explicit-null assertions. Following validation, serial material
**345/345**, importer **316/316**, diagnostic **308/308**, all three exits and aggregate 0.
CPU source tree `936dd1b2187d2b29bd3e601b9aed1d92f3307bac`.
Receipts: `out/m6EmissionShapeRedB1f63337f20261021.{log,exit}` and
`out/m6EmissionShape{name}GreenB1f63337f20261021.{log,exit}`. These tests ran through default
buildslot; no new renderer/GPU, full-index or external-asset acceptance is implied.

### glTF texture-coordinate override, reference boundary

Heaps `b9aa6dcbb2307b03c1f435e87bdb036060100984` `h3d/shader/Texture.hx` `vertex` passes
`input.uv` to `calculatedUV`; this is the existing single-UV consumer, not a glTF selector.
Bevy `157e1ce6bc66fadca9f57260c18a16d743c11ed5`
`crates/bevy_gltf/src/loader/gltf_ext/material.rs` `uv_channel` maps the supplied set to UV0/UV1
and warns/falls back for larger indices. Its `load_material` callers pass `info.tex_coord()`;
these source reads do not establish extension-override precedence in the resolved dependency.
Void must not copy the fallback: its existing unsupported-active-set refusal stays.

Khronos `b43260ee1291134a94b3098d415f54f479a59508`
`extensions/2.0/Khronos/KHR_texture_transform/README.md` explicitly makes extension `texCoord`
override textureInfo `texCoord`. It recommends a post-transform fallback set in textureInfo and
a pre-transform set in the extension; when omitting the fallback, declare the extension required.
Both `textureInfo.schema.json` and the extension schema require nonnegative integers; omission
of the base selects 0, omission of the override inherits the base.

The bounded next row resolves that precedence before the existing UV0-only gate in `gltf/materialMaps.ms`
`textureInfoIndex` / `textureTransformOf`. A base set 1 or 2 overridden to 0 must not be refused
as an active nonzero set. This does not add UV1 storage, multiple active sets, a renderer field,
or a new transform. Malformed selectors and unsupported effective sets still fail; the existing
signed-int parser ceiling remains, pinned by the unrepresentable selector case.

CPU acceptance, 2026-10-21, Windows native, binary/support BUILD `b1f63337f`: the initial queued
red was deliberately cancelled before admission for void2d's priority bench (actual 137, no test
ran). Retry1 of `msc test src/test/gltfMaterialCheck.ms` observed **340 pass / 3 fail**, exit 1:
required override success, explicit-null refusal and the missing-selected-UV0 diagnostic.
After resolving the override with existing `hasField` / `intValue`, serial material **343/343**,
importer **316/316** and diagnostic **308/308** passed, all three exits plus aggregate 0.
CPU source tree: `c3b5f8bc413131cbe0a127fafc3e5523134ebe18`. The matrix reaches base/emissive/normal
roles, supplied/Mikk tangents and identical mesh/material blocks, without adding a UV channel.
Receipts: `out/m6UvOverrideRedB1f63337f20261021{,Retry1}.{log,exit}` and
`out/m6UvOverride{name}GreenB1f63337f20261021.{log,exit}`; original 137 is not a red.
No rendered acceptance, full-index clearance or performance claim follows from these checks.

### glTF explicit primitive-mode CPU acceptance

Heaps `b9aa6dcb` `Primitive.render` dispatches triangle draws, not glTF JSON defaults.
The glTF `b43260ee` `mesh.primitive.schema.json` mode enum permits integers, with default 4
for absence; null is not an enum value. Bevy `157e1ce6` reads `primitive.mode()`;
the inspected gltf-json 1.4.1 `mesh.rs` declares nonoptional `Primitive.mode: Checked<Mode>`
with a serde default and `deserialize_u64` for supplied values. Exact Bevy lock resolution
remains unverified. Void reuses `gltf.ms` `colourIntField` in `loadMesh`, preserving its
existing integer/range validation rather than introducing another schema reader.

CPU source tree `b58e6a7a93620da7c4162b029b5846911bb5a82b`, BUILD `3c5ca8377`:
`msc test src/test/gltfIndexCheck.ms` **315 pass / 1 fail** before, **316/316** after, exits
1 then 0. The red is the explicit-null assertion, not the absent/4 controls.
`gltfIndexCheck.ms` owns both indexed and non-indexed mode cases. Only this check reran:
mode-field validation is the changed contract, with no geometry, material, skin, animation
or GPU mechanism change. Receipts: `out/m5PrimitiveMode{Red,Green}20261020.{log,exit}`.
No full-gate or new rendered acceptance from this targeted CPU check.

### glTF non-indexed triangle CPU acceptance

Heaps `b9aa6dcb` `h3d/prim/Primitive.hx` `triCount` and `render` use sequential vertex
triangles when `indexes` is null. Bevy `157e1ce6` `crates/bevy_gltf/src/loader/mod.rs`
only inserts indices when `Reader.read_indices` returns them. glTF `b43260ee` "Topology and
Connectivity" requires accessor order when `indices` is absent, not when it is malformed.
Void's adapter is `gltf/meshes.ms` `loadMesh` / `loadSkinMesh`: plain meshes need no synthetic index
buffer; skin palette partitioning requires explicit corners, supplied through existing
`meshData.ms` `addTriangle`. No new topology, GPU ABI or partition representation.

CPU source tree `518f6daedd767b6543e8f81b3b8f14a94d6dd5a7`, BUILD `3c5ca8377`:
`msc test src/test/gltfIndexCheck.ms` **314/314**, `gltfSkinCheck.ms` **309/309**,
`gltfMaterialCheck.ms` **336/336**, `gltfCheck.ms` **316/316**,
`gltfAnimationCheck.ms` **311/311**; each has a successful exit 0.
Visibility reds were **313 pass / 1 fail** in index and **308 pass / 1 fail** in skin.
The first combined green attempt retained one obsolete non-indexed refusal in `gltfCheck.ms`
(**315 pass / 1 fail**). Correcting that fixture changed no production code or inputs consumed
by the other four checks, so only `gltfCheck.ms` reran. Its old failure log remains intact.
Pins live in `gltfIndexCheck.ms`, `gltfSkinCheck.ms` and `gltfMaterialCheck.ms`; the last compares
Mikk-generated and supplied tangent corners with indexed controls and checks material identity.
Receipts: `out/m5Nonindexed<test-name>{Red,Green}20261020.{log,exit}` and
`out/m5NonindexedgltfCheckFinal20261020.{log,exit}`.
No new rendered, browser, physical-device or performance acceptance from these CPU checks.

### glTF sparse animation-output CPU acceptance

Heaps `b9aa6dcb` `hxd/fmt/hmd/Library.hx` `makeLinearAnimation` reads packed HMD frames
using frame count and sampling rate, including reconstructed quaternion W. It has no sparse
accessor stream; that is a format difference, not evidence that Heaps rejects glTF sparse data.
Do not replace glTF timestamp/quaternion semantics with that HMD representation.
Bevy `157e1ce6` glTF loader explicitly skips sparse sampler inputs, while its output reader
uses accessor iterators. glTF-rs 1.4.1 `animation/util/mod.rs` `Reader.read_outputs` routes TRS
outputs through `accessor::Iter.new`. This slice keeps Void's explicit sparse-input refusal
and existing float-only TRS format, decoding output storage before `GltfCurve.forValues`.
Morph tracks and normalized integer rotations remain separate work; no interpolation change.

CPU source tree `147e8c2ef3cef60bea757a1e6917c01b89d1fcad`, BUILD `3c5ca8377` (v0.3.4):
`msc test src/test/gltfAnimationCheck.ms` **311/311**, `gltfCheck.ms` **316/316**,
`gltfSkinCheck.ms` **308/308**, `gltfComposeSceneCheck.ms` **305/305**; all exits 0.
The initial two positive pins failed on both BUILD `8a9fc02dd` and `3c5ca8377`, each with
**307 pass / 2 fail**. The newer BUILD's red was rerun before its green; old green results
were not carried across the compiler sync. `gltfAnimationCheck.ms` owns dense-equivalent curves,
independent bound poses, input refusal and malformed output controls.
Receipts: `out/m5SparseAnimationRed3c5ca837720261020.log` and
`out/m5SparseAnimation<test-name>Green3c5ca837720261020.{log,exit}`.
No new sparse-animation rendered, browser or physical-device acceptance from these CPU checks.

### PENDING: normalized integer rotation outputs

These formats are core glTF animation encodings, not dependent on `KHR_mesh_quantization`:
glTF `b43260ee` animation sampler table permits snorm8, unorm8, snorm16 and unorm16 rotations.
The current boundary is `gltf/accessors.ms` `animationValues` (FLOAT only), followed by
`gltfCurve.ms` `forValues` (unit-quaternion validation). Merely admitting integer formats
would not handle their quantization error. Weights outputs have no unit check, so
`gltf/animations.ms` `addWeightTrack` takes the four normalized encodings (`gltfMorphImportCheck.ms`).

Arithmetic probe at source tree `a8f2354587ce1c304c9a07114d00f8790f4db0ac`, using Python
`v = struct.unpack('<f', struct.pack('<f', n/d))[0]` and `abs(2*v*v-1)` for `(0,0,v,v)`:

| Encoding | Components n/d | Squared-length error | Against current 1e-4 gate |
|---|---|---|---|
| snorm8 | 90/127 | 0.00440206468 | refused |
| unorm8 | 180/255 | 0.00346015811 | refused |
| snorm16 | 23170/32767 | 0.00002002777 | within tolerance |
| unorm16 | 46340/65535 | 0.00001048662 | within tolerance |

Receipt: `out/m5RotationQuantization20261020.log`. These are IEEE-f32 arithmetic measurements,
not real-asset runs. The importer currently refuses all four integer encodings before this
unit check. Passing the arithmetic threshold is not importer acceptance.

Heaps `b9aa6dcb` HMD `Library.makeLinearAnimation` stores float XYZ and reconstructs W;
it does not settle this quantized glTF boundary. Bevy `157e1ce6` glTF loader's rotation arm
uses `into_f32().map(Quat::from_array)`. Its `animation_curves.rs`
`AnimatableCurveEvaluator.commit` writes the sampled value unchanged; a sole STEP curve has
no final normalization there. `bevy_animation::gltf_curves::CubicRotationCurve` normalizes
after Hermite.
This is a source trace, not a Bevy runtime verdict.

Options for a future decision, none implemented here:

- **(a) Source-width tolerance.** Loosens the unit gate; must bound quantization error while
  still rejecting zero, nonfinite and materially non-unit keys. Tolerance alone is insufficient:
  STEP and non-cubic endpoints would publish non-unit values under the current curve contract.
- **(b) Renormalize at decode.** Produces unit keys, but changes cubic interpolation against
  raw, unscaled tangents. Requires an explicit curve-semantics decision, not a silent repair.
- **(c) Keep refusal.** Retains the current contract but excludes these core glTF encodings.

Recommendation for now: **(c)**, pending a real asset carrying quantized rotation outputs.
That asset is the upgrade trigger; use its decoded keys, tangents and interpolation modes to
settle normalization and validation together. No global quaternion-gate change or portability
acceptance is implied by this finding.

### glTF sparse triangle-index CPU acceptance

Heaps `b9aa6dcb` `hxd/fmt/hmd/Library.hx` `getBuffers` preserves indexed material ranges;
its HMD format is not glTF sparse storage. Bevy `157e1ce6` glTF loader `read_indices` consumes
an accessor iterator. The glTF-rs sources inspected were `mesh/mod.rs` `Reader.read_indices`
at 1.4.1 and `accessor/util.rs` `Iter.new` / `SparseIter.next` at 1.4.0: sparse values replace
selected elements of a dense or zero base. Bevy declares `gltf = "1.4.0"`; its exact lock
resolution was not checked. glTF `b43260ee` sparse accessor rules define the file contract.
Void reuses `gltfAccessor.ms` `GltfAccessorIndices.fromAccessor`, keeping validation after
replacement so discarded base values cannot invalidate the final draw sequence.

CPU source tree `459379118c5cb50c9b68fa06ef2c967daf354810`, BUILD `8a9fc02dd`:
`msc test src/test/gltfIndexCheck.ms` **312/312**, `gltfCheck.ms` **316/316**,
`gltfMaterialCheck.ms` **335/335**, `gltfSkinCheck.ms` **308/308**; all exits 0.
The initial three sparse-positive pins failed on the old importer: **308 pass / 3 fail**.
A subsequent pin also covers addressable restart sentinels and short triangle lists.
See `gltfIndexCheck.ms` for width, replacement, malformed-layout and picking assertions.
Receipts: `out/m5SparseIndexRed20261020.log` and
`out/m5SparseIndex{gltfIndexCheck,gltfCheck,gltfMaterialCheck,gltfSkinCheck}Green20261020.log`.
No new sparse-render, browser, device or performance acceptance from these CPU checks.

### glTF normalized texture-coordinate CPU acceptance

Heaps `b9aa6dcb` `hxd/fmt/hmd/Library.hx` `getBuffers` converts packed attributes through
`hxd/BufferFormat.hx` `floatU8to32` (divide by 255). For glTF's exact formats, Bevy `157e1ce6`
`vertex_attributes.rs` `into_tex_coord_values` converts normalized U8/U16 VEC2 to Float32x2;
glTF `b43260ee` mesh primitive attributes permits both. Void uses its existing
`gltfAccessor.ms` decoder through `gltf/accessors.ms` `geometryAttribute`, not another unpacker.
The geometry-format gate remains stricter than the generic decoder: accepting signed UVs or
normalized integer positions would require a separate format/extension contract.

CPU source tree `ef8e69ff9ed9a41b5371cfd2eedd25ab1fcf92d7`, BUILD `8a9fc02dd`:
`msc test src/test/gltfMaterialCheck.ms` **335/335**, `msc test src/test/gltfCheck.ms` **316/316**.
Before the importer change, the same two new positive tests failed with **333 pass / 2 fail**.
Pins in `gltfMaterialCheck.ms` exercise decoded meshes and retained skin source identity,
not only decoder output. Logs: `out/m5NormalizedUvRed20261020.log`,
`out/m5NormalizedUv{gltfMaterialCheck,gltfCheck}Green20261020.log`.
No new rendered, browser or physical-device acceptance from these CPU checks.

### glTF matrix node CPU acceptance

`gltf/nodes.ms` `matrixTransform` follows Heaps `b9aa6dcb` `Matrix.getScale/decomposeMatrix`
and Bevy `157e1ce6` `gltf_ext/scene.rs` `node_transform` through
`Transform.from_matrix` / glam 0.33.9 `to_scale_rotation_translation`.
It reuses `math3d.ms` `quatOfRotation`, not a second scene transform representation.
The existing mirrored/singular import refusal remains. glTF's affine/no-shear and matrix/TRS
exclusion rules apply; TRS animation cannot target a matrix-defined node (glTF `b43260ee`,
node transformations and animation channel targets).
Normalized-axis reconstruction permits float32 rounding within 1e-5, not translation-scaled
shear tolerance. Non-axis rotations pass; shear 1e-4 with translation 1e20 is refused.

CPU source tree `709a2de63db665723ae770ded7210523bd072e51`, BUILD `8a9fc02dd`:
`msc test src/test/gltfCheck.ms` **316/316**, `gltfAnimationCheck.ms` **307/307**,
`gltfSkinCheck.ms` **308/308**. The baseline matrix visibility probe had two intended
assertion reds after equivalent TRS controls passed. Retained parent/child and independent
skin pose/bounds/pick consumers cover matrix roots/joints, both index and joint widths.
Logs: `out/m5Matrix{Check,SkinCheck}Final20261020.log`,
`out/m5MatrixAnimationCheckGreenA20261020.log`. No new matrix GPU/device acceptance yet.

### Pixel-art Fog range refusal

A disabled fog still reaches the post shader's `smoothstep`; strength zero does not define
invalid edges. Heaps `b9aa6dcb` has no tracked fog implementation under `h3d`/`hxd`.
Bevy `157e1ce6` `bevy_pbr/src/render/fog.wesl` `linear_fog` uses world-distance linear falloff,
not this preset's clip-depth curve. The look stays unchanged; CPU preflight requires finite
`start < end`, without clamping, auto-repair or an arbitrary minimum width.
`pixelArtRenderer.ms` returns `FogRange` from creation/frame preparation; its void setter and
parameter writer stop by name before writes. Fog-off callers use a valid range and strength zero.

CPU source tree `fe826d082151b894ba89ce175fa286e196b42c07`, BUILD `8a9fc02dd`:
`msc test src/test/rendererCheck.ms` reports **329 passed (329)**, against the missing guard's
327 pass/2 intended failures. Creation (LDR/HDR), direct mutation, disabled post, finite/order
failures and valid strength-zero retry are pinned. Building `tests/aborts3d/cases/pixelArtCases.ms`
and running its eight `fog.*` cases gives exit1 with the expected setter/writer diagnostic.
Logs: `out/m5FogRange{Red,Green,CheckGreen,BuildGreen}20261020.log`.
The combined gate/land below subsequently verified the corrected fog-off integration fixtures.

### glTF interleaved and sparse geometry, CPU acceptance

Heaps `b9aa6dcb` `hxd/fmt/hmd/Library.hx` `getBuffers` reads input offsets within a vertex
stride. Bevy `157e1ce6` `bevy_gltf/src/loader/mod.rs` calls `convert_attribute`, whose
`vertex_attributes.rs` `BufferAccessor.iter` delegates accessor layout to the glTF iterator.
Void reuses `gltfAccessor.ms` `GltfAccessorValues.decode` in `gltf/meshes.ms` `loadMesh`; float
attribute format checks, material groups, Mikk splits and canonical skin source IDs remain.
This loosens the dense-only geometry gate, not the supported semantic/format contract.

On CPU source tree `9a0dfa866990a81bd1fad81b6985fa030f96ec57`, BUILD `8a9fc02dd`,
`msc test src/test/gltfCheck.ms` reports **313 passed (313)** and
`msc test src/test/gltfMaterialCheck.ms` reports **333 passed (333)**. The same tests on old
`3f9d01d8` report 309/4 and 330/3 pass/fail: seven intended assertions, no compile failures.
Dense/interleaved/sparse geometry, sparse base overrides, malformed inputs, supplied/generated
UV tangents and dense/strided skin source IDs at both index widths are pinned. Logs:
`out/m5Accessor{Check,Material}Reboot1Green20261020.log`.

Combined acceptance with FogRange, after the shader port: tree
`69c238654b5f6edb6e45c18f848732a1d1befb8f` (`bb0513d0`), BUILD `8a9fc02dd`.
Full `scripts/gate.sh` reports **1860/1860 OFF, 2247/2247 ON**; full `scripts/gate3d.sh`
is green; `scripts/web3d.sh` reports **37/37 real WebGL2 runs**. Land exit 0;
`out/m5AccessorFogLand20261020.{log,exit}`. Seven native and three gate3D skips remain,
with no new reds. This is integrated regression acceptance, not a new rendered sparse-asset
fixture, WebGPU/physical-device run, real device-loss proof or performance-parity claim.

### glTF skinning, integration and historical CPU foundation

**Current integration:** tree `f955fd7c2fe6311614b38bba4c61bbd95388943c`
(commit `3f9d01d8`), binary/support BUILD `8a9fc02dd`. Actual imported skinning and u32 indices
are landed. `scripts/gate.sh` passed OFF1839/ON2226, D3D11 120/120, GL430 94 pass/26 pending;
its seven known skips remain. Full `scripts/gate3d.sh` passed with three known skips;
`scripts/web3d.sh` passed 37/37 real WebGL2 runs. `tests/integration/dirShadow.ms` covers
independent u16/u32 actors across colour, shadow, bounds and buffer reupload, with eight
intended negative controls. Reupload is not device loss; no physical GLES/Metal, heap/fence
or current performance acceptance follows. Gate log: `out/m5SkinShadowLand20261019.log`.

**Skinned bounds, as checked since 2026-12-04.** A skinned mesh's bounds are `geometry.bounds`,
a sphere around each joint posed by the palette (Heaps `h3d/scene/Skin.hx:352-376`
`addBoundsRec`); `geometry.mesh.bounds` stays the bind mesh's until a pick deforms it on the CPU
(`012b0d11`). So `dirShadow` cases 14 and 15 assert that `geometry.bounds` is current and holds
the posed quad, not that it equals it. They were red on native Metal and WebGL2 alike before
(`35304566`). `screenColour` reads a 64x64 framebuffer, and on the web the page sizes the canvas,
so `tests/integration/web/runner3d.html` sizes it 64x64 (`00adc806`). `scripts/web3d.sh`: 43 of
43 WebGL2 runs pass on the local Mac (m1m had no free core); the WebGPU campfire look in the same
script stopped on "Detected unsettled top-level await" there, not traced.

**Historical foundation follows.** Refusals, incomplete verdicts and NOTRUN statements below
belong to their recorded trees, not the current importer. The original foundation follows
Heaps' LBS and material-preserving palette splitting, with a per-draw palette rather than
a 64-joint rig cutoff.

**Read and measured.** Heaps `b9aa6dcbb2307b03c1f435e87bdb036060100984`,
`scene/Skin.hx:56-78` builds `inverseBind * jointWorld` in row-vector order;
`hxd/FloatBufferLoader.hx:39-51` packs three columns;
`anim/Skin.hx:226-393` partitions triangles by material/joints, assigns shared split
indices and remaps the GPU palette; `HMDOut.hx:1349-1363` calls that splitter. Real
Haxe macro probes: 65 joints → 2 palettes (max 33), 129 → 3 (max 64), and 97 with
four influences/two materials → 4 (max 47), every positive weight's joint and triangle
material retained. Thus 64 is the proposed portable **per-palette**, not per-rig, limit.
No texture palette or new GPU door mechanism is required by that reference path.

Pinned glTF `b43260ee1291134a94b3098d415f54f479a59508`, skins section and Appendix C,
and Bevy `157e1ce6bc66fadca9f57260c18a16d743c11ed5`, `skin.rs:410`,
`bevy_gltf/loader/mod.rs:303-450`, `bevy_animation/gltf_curves.rs:64-75,125-136`,
own joint-table/IBM meaning and independent timestamped TRS sampling. Real URG
`Undead.glb` has 25 joints, 1133 skinned vertices, four active influences at most,
six 75-channel clips and key counts 2/7/46/58/82/191/343. M9 fixed-frame/nlerp is not
a substitute: a quarter of a 120° rotation yields SLERP z=0.258819 versus nlerp 0.240192.
Existing M9's deliberate semantics stay unchanged.

**CPU foundation acceptance, BUILD `5039c014`.** Eight palette tests pass on DRC and
ORC (306 including std); seven partition tests pass on both (305 including std).
Full index **1495/1495**, +15 from the landed 1480 baseline, no new red. The partition
reproduces the real Haxe 65/129/97-joint fixtures, including four palettes/max 47 in the
mixed-material case, checks every positive-weight remap and preserves source joints and
weights. Shared vertices keep one coherent remap across palettes. Deliberately replacing
all remaps with zero fails five tests; replacing returned material ids with zero fails
two. As in Heaps, the bounded shared-slot retry can explicitly refuse PaletteAssignment;
this is not a promise to pack every arbitrary rig graph, nor a vertex-duplication algorithm. Rotation/translation case maps bind point
to (5,0,0), wrong order to (3,2,0); nonuniform-scale variant maps to (1,2,1), matching
real Heaps math. Palette rows include translation, unused slots reset to identity,
and bad joint indices, shape/output lengths, non-affine matrices and float overflow
are refused before output mutation. Size pin: 64 × 3 vec4 = **768 floats / 3072 bytes**.
Sokol GL uses `glUniformXXX`, not Bevy's UBO; current generated GLES vertex programs in
both presets use at most 14 vec4, so 192+14=206 is below the portable 256-vector budget.
New skin shaders still need their own generated-budget and GPU pins. Slot 7 and ranged
`gpu3dDraw(base,count,instances)` already exist; no `src/gpu` edit has been made.

Minimal importer boundary probes: unbound mesh with joint attributes loads; adding only
`skin:0` refuses Unsupported, with translated and two-joint variants too. Emitted C
returns that error at the importer's field-presence guard, so this is missing Void
coverage, not a compiler bug. Matrix nodes remain a separately documented refusal.
The real skin draw consumer, animation/skin asset metadata import, posed bounds/picking
and shadow/rebuild integration are **not implemented** by this foundation;
no skinning GPU, browser or device verdict is claimed.

**Timestamp/ownership follow-up, BUILD `5039c014`.** `gltfCurve.ms` implements independent
sampler timestamps, endpoint clamping, exact-key STEP, vector LINEAR, shortest-path
quaternion SLERP and cubic Hermite with duration-scaled tangents. Cubic quaternions normalize
without sign repair; an all-zero interpolant returns InvalidQuaternion, not identity.
Reference: glTF Appendix C:3795-3899; Bevy `gltf_curves.rs:54-75,118-136`. M9 unchanged.
Seven curve pins pass DRC/ORC305 incl std; nlerp and omitted-duration controls each fail one.
`skinInfluences.ms` decodes u8/u16 joints and float/unorm8/unorm16 weights, keeps canonical
joint slots, checks accessor normalization flags/ranges, rejects duplicate positive joints
and extra sets, checks exact quantized sums and renormalizes. Spec:2074-2103. Six pins pass
DRC/ORC304. Real private URG Undead CPU consumer: 1133 vertices/3990 indices partition to
one palette; all 450 TRS channels construct and sample endpoints/mid-domain (352 incl std).
This does not claim a rendered asset or bind the actual exported node hierarchy yet.

`addGltfBoundNodes` retains source-index→generation-checked scene-node ids; legacy
`addGltfNodes` still returns its count. Unselected nodes remain NO_NODE_ID. `gltfPose.ms`
shares the clip's curve arrays across bound poses (`float32[]`, so binding copies the track,
not the keyframes, as Heaps shares `frames` in `LinearAnimation.hx:37-48`),
samples them in place, owns each instance's target map/scratch and validates every target
and sample before committing TRS. Six pins pass DRC/ORC304: duplicate names, clone independence,
independent channels, combined TRS, recycled-node refusal and atomic late-quaternion failure.
`skinPose.ms` gathers joint worlds from that scene, owns copied IBM/palette maps and separate
published/staging blocks, swaps only after every palette succeeds, and invalidates readiness
on failure. Four pins pass DRC/ORC302: parent transforms/IBM order, independent actors,
atomic multi-palette publication and recycled joint ids. Full index **1518/1518**, +38/no new
red from landed1480. GPU/bounds/pick/shadow acceptance remains NOTRUN.

Skin program/layout preparation on BUILD `5039c014`: 77 variants added to the 94 existing
keys, covering colour and shadow presets with four float joint slots/four float weights.
Generated slot7 is 3072 bytes; strides18/20/24 and attribute ordering have native C assertions
and headless pins. Both presets emit world-space LBS and signed-cofactor normals; tangent
handedness follows the blended transform's determinant. GLES300 vertex sources declare at
most198 vec4 uniform slots, under the WebGL2 minimum256. All1316 pre-existing shader byte
arrays remain byte-identical after regeneration. Full index **1520/1520**, +40/no new red
from landed1480. Local receipts: `out/tmp/skinning/{shaderRegenStable.log,shaderEvidence.json,
skinnedProgramIndex.log}`. This proves generated programs and ABI, not a submitted skin draw;
actual asset consumer, GPU execution and browser/device acceptance remain NOTRUN.

Mesh/draw seams now consume those layouts: `MeshData.addSkinAttributes` packs four palette
slots followed by four weights, preserving base attributes and rejecting invalid late input
before mutation. Packed geometry refuses further vertex/tangent construction; tangent
preparation precedes packing. Its retained CPU data selects the same layout on GPU rebuild.
`DrawItem` references the instance's published `SkinPose` plus palette and optional element
range; core and shadow submission apply slot7 directly and submit that range. `beginFrame`
refuses unready/stale poses and invalid ranges before preparation. Readonly items stay
readonly through pass lists and shadows. Five pins pass DRC/ORC303, full index **1525/1525**,
+45/no new red from landed1480. Receipts: `out/tmp/skinning/{skinMeshUnit.log,skinMeshOrc.log,
skinMeshIndex.log}`. This is consumer plumbing, not rendered-asset acceptance: glTF metadata,
posed bounds/picking and actual GPU fixtures remain unfinished; loader skin refusal remains.

`GltfData.animations` now decodes named clips into source-index TRS tracks consumed directly
by `GltfPose.bind`. LINEAR defaults, STEP and CUBICSPLINE retain accessor timestamps; rotation
uses VEC4, translation/scale VEC3, cubic outputs retain tangent triplets. Duplicate targets,
unknown modes, morph tracks, invalid references/times/quaternions and output shapes refuse.
Track definitions live with curves, keeping the decoder independent of scene-instance state;
`gltfPose.ms` re-exports its existing track name. Seven pins pass DRC/ORC305, including actual
loader→node binding→instance sampling with duplicate node names and positive scale, rotation
and cubic variants. Ignoring animations gives298PASS/7FAIL; restored full index **1532/1532**,
+52/no new red from landed1480. Receipts: `out/tmp/skinning/{animationDecodeUnit.log,
animationDecodeOrc.log,animationDecodeIndex.log,controlIgnoredAnimations.log}`. No M9 fixed-FPS
semantics changed. Actual skinned URG import/render and Geass viewer acceptance remain NOTRUN.

`skinGeometry.ms` now owns canonical influences and separate published/staging positional
geometry. Its world-space weighted positions follow Heaps `SkinCollider.hx:72-95`; bounds
and triangle/UV picking read that same deformation, not GPU palette slot numbers. Publication
uses explicit moves, avoiding per-frame MeshData array copies. Pose publication revisions
play the role of Heaps `lastFrame`/`jointsUpdated` (`SkinCollider.hx:62-75`); stale revisions,
recycled joints and late nonfinite vertices refuse spatial use. A pose may publish once and
several geometries consume it through `deformPublished`, without sharing scratch buffers.
Items can carry that geometry instead of a bare pose; colour/shadow use its pose, frustum
filtering and alpha depth use its world bounds without another mesh model transform, and
shadow fitting uses those bounds in light space. Six pins pass DRC/ORC304; full index
**1538/1538**, +58/no new red from landed1480. GPU-slots-as-canonical and double-model-frustum
controls each give303PASS/1FAIL. Receipts: `out/tmp/skinning/{geometryUnit.log,geometryOrc.log,
geometryIndex.log,controlGeometryRemap.log,controlGeometryModel.log}`. Existing Scene3D picking
still needs the glTF instance integration; this does not claim a rendered skinned asset.

A frame no longer deforms skinned vertices on the CPU. `syncSceneSkinGeometry` publishes
`SkinGeometry.bounds` from two spheres per joint, as `h3d/scene/Skin.hx:273-300` does with the
per-joint offsets `hxd/fmt/hmd/Library.hx:813-889` fits at bind: the spheres sit at the ends of the
joint's box of weighted vertices along its long axis, each transformed by the joint matrix with
the radius scaled by the matrix's stretch bound. A joint that weighs no vertex adds nothing.
Culling, alpha depth and shadow fitting read those bounds; a pick runs `deformIfStale` and tests
the deformed triangles, so the CPU deform is paid once per pose and only when something picks.
The radius differs from the reference on purpose (approved 2026-11-01): the reference takes half
the larger side of the box's cross-section and insets the spheres, which leaves the box's edges
outside once the joint turns about its long axis, so a posed mesh is culled while in view. Ours is
half the cross-section's diagonal with the spheres on the box faces; `skinGeometryCheck.ms` pins
it with a square bar turned about its long side.

Tangent split provenance is now available through `meshData.ms` `addTangentsWithSources`,
reusing the existing MikkTSpace split rather than inferring a source from position/UV. The
reference requires per-corner results, not averaging through old indices
(`deps/mikktspace/mikktspace.h:86-88`; glTF pin `b43260ee`, section 3.7.2.1).
At source tree `b943ee3dace7799343c811461f7645e1566189b7`, BUILD binary/support `89005562`,
`MSC_NO_GLOBAL_CACHE=1 msc test src/test/skinTangentCheck.ms` passes three pins, **301/301**
including std, on DRC and ORC. Mirror-seam and continuous-island variants exercise influence
copying and empty-map replacement. Corrupting only the published source map gives
**299 PASS / 2 FAIL** at the intended source assertions; restored full index is **1541/1541**,
+3/no new red against1538. Existing mesh/skin-mesh checks pass330/303. Receipts:
`out/tmp/skinning/tangentSources/`. No shader, importer gate or GPU/browser/device acceptance
changed; retained instance and actual imported skin consumers remain unfinished.

Element-range spatial queries now restrict the existing triangle/UV routine to the same
int32 element base/count carried by `DrawRange`; uint16 vertex index values are not widened.
`SkinGeometry.rayIntersectionElements` checks live publication before range validation and
keeps posed world space. At source tree `e71d14320f0c65caf0e67dfad707c7d25a3fdfa3`, stable
BUILD binary/support `89005562`, `msc test src/test/skinRangeCheck.ms` passes four pins,
**302/302** including std. Indexed reorder, unindexed selection, distinctive offset65538,
UVs, empty/malformed ranges and stale publication are covered. Full-mesh substitution gives
**299 PASS / 3 FAIL**; narrowing only base to uint16 and skipping revision validation each
produce **301 PASS / 1 FAIL**. Mutations removed; native full index is **100files1545/1545**,
+4/no new red against1541; existing mesh/geometry checks remain330/304. Receipts:
`out/tmp/skinning/ranges/`. Metadata beyond signed-int32 storage refuses before narrowing;
no near-limit allocation measured. Scene attachment/picking, loader skin-gate removal and
GPU/browser/device acceptance remain unfinished; this proves only the CPU query seam.

### void3d on the web (WebGPU and WebGL2), prepared

**What changes for the author.** Nothing in the API: void3d's own samples already build for both
web backends. `VOID_WEB_ENTRY=src/examples/mainCampfire.ms sh scripts/build-web.sh` links both the
WebGPU and the WebGL2 wasm (2026-10-08, BUILD `1090f789`; 0.99 MB and 1.34 MB), with no Yoga and no
void2d text in the link. The card table sample does not yet: it draws void2d text, and emcc stops at
`src/void2d/textLayout.ms` (`Vec<boolean>` into `Span<boolean>`, compiler card
`2026-09-26-interface-array-to-span-void-pointer.md`, where this site is parked). Native clang only
warns on the same C.

**Evidence method.** As on GL core, a check is judged by its own thresholds, not by D3D11 bytes.
The capture library already reads back on WebGL2 (`glReadPixels` under `__EMSCRIPTEN__`, backend 3)
and hands its verdict to the page as `window.voidDone`; `scripts/web3d.sh` builds each readback
check for WebGL2, serves `out/web3d` with `tests/integration/web/runner3d.html` (the query's `VOID_*`
settings become `ENV`), and `scripts/web3d.mjs` drives headless Chrome over DevTools, one page per
run, collecting each `PASS` or `FAIL` line, as void2d's `scripts/golden-web.sh` does. Nine checks build
for WebGL2 today (alpha kill, billboard blend, dir shadow, map and moving materials, MRT blend, render
order, sort layer, exposure); `cardTable`, `worldLabel` and `targetTexture` wait on the card above.
WebGPU has no readback in the capture library (void2d's PENDING `backend:webgpu`), and headless
Chrome hands it no adapter (`scripts/web-liveness.sh`), so WebGPU stays a liveness question for a
headed browser. Not run: any browser page.

**First browser run: RED, recorded as a symptom, not as evidence.** `sh scripts/web3d.sh` on
`dba64872`: 0 of 17 WebGL2 runs pass; each page logs `Error: index 0 out of bounds (length 0)` and
exits before its check (`EXCEPTION Uncaught ExitStatus`). Bisected in `alphaKill`: the crash is the
first `reserveUniforms` inside the frame loop's `init`, on the `DrawContext` the test builds at module
level, while the same calls at module level succeed. Cause, read in the emitted C: msc's `main` runs
`MsDestroyGlobals` (every module's `__Deinit000`) right after `MsMain`, and under emscripten
`sapp_run` returns at once, so the frame loop runs on torn-down module state (sokol_app.h, "there
shouldn't be any code *after* sapp_run()"). Compiler card
`2026-10-09-emcc-main-destroys-globals-before-frame-loop.md`; the checks keep their module-level
state, red until it is fixed, rather than moving it into callbacks to hide it.

### M5 end-game stack, as built (2026-10-23)

Fifteen commits on `wt/void3d-m5` (`602ba624..3d0a3c66`). Every deformation, material and clip
path below is CPU-checked and headless; none has a GPU, web or device receipt, so a rendered claim
waits for a native GPU run under its named GO. The counts are from running each file alone
(`MSC_NO_GLOBAL_CACHE=1 msc test <file>` for the checks, `sh scripts/oracle.sh check <cases>` for
the oracles), with the other lane's uncommitted `shader3d.ms` and `scene.ms` edits in the tree.

**Morph targets and scene deformation.** `gltf/morphs.ms` `loadMorphTargets` reads POSITION, NORMAL and
TANGENT deltas, mesh default weights and node weights; `gltfCurve.ms` `GltfWeightTrack` decodes
weight tracks. `scene/tables.ms` `SceneMorph` holds one instance's weights. Where the vertex stage has the
storage the nodes share their mesh and the GPU moves it; elsewhere each node's deformed primitive goes
into a private dynamic mesh ("One store for every morph" below), and bounds, culling and picking read
the same weights either way.
Refused by name: a primitive whose target count differs from its siblings', a target carrying an
attribute other than the three or one the primitive lacks, generated tangents under morph (supply
TANGENT), and a weights channel on a node whose mesh has no targets. Skin and morph on one node
(`addSkinMorphMeshNode`) morph first, then skin, the order glTF 2.0 section 3.7.3.3 gives. The
family anchor in `heaps3dParity.md` is `h3d/prim/Blendshape.hx`, which moves positions alone. Acceptance:
`gltfMorphImportCheck` 7, `morphSceneCheck` 6, `morphSkinSceneCheck` 8.

**Dynamic mesh upload.** `draw/meshes.ms` `addDynamicMeshData`, `setMeshVertices`, `uploadDirtyMeshes`;
`renderer/frame.ms` `beginFrame` calls the last after the scene refresh and before the first pass. A sokol
dynamic buffer takes no initial data and one update per frame, so a new dynamic mesh is `Pending`
and refuses to draw rather than show stale vertices; a second write in one frame is
`WrittenThisFrame`; indices and vertex format cannot change; a lost context remakes the buffer from
the current CPU data. It is exercised through `morphSceneCheck`; no GPU readback receipt exists.

**Direct PBR, maps, skinned, emissive.** `shader3d/pbrDirect.ms` `pbrDirect` is Heaps' `Direct` for one light
(`Lighting.hx:125-145`): Cook-Torrance GGX with Schlick-GGX visibility and the exp2 Fresnel
(`BRDF.hx:40-63`), F0 = mix(0.04, albedo, metalness) (`PropsImport.hx:74`), the flat ambient as
Heaps' `Indirect` under an environment of one colour (`Lighting.hx:78-99`, `pbrIndirectLight`), so a
metal reflects it, as Bevy's (`pbr_ambient.wesl:8-28`) and three.js's do
(`lights_pars_begin.glsl.js:193-216` @61de141), occlusion on the ambient only because Heaps'
`pbrOcclusionFactor` defaults to 0 (`Light.hx:10`). `pbrResponse.ms` is its CPU oracle. glTF maps
are read as glTF stores them (roughness G, metalness B, occlusion R, linear), not as Heaps'
`PropsTexture.hx:28-34` packs them. A texel's roughness is floored at 0.089 as Bevy's
`clampedPerceptualRoughness` (`pbr_lighting.wesl:550`) because a texture cannot be refused per
pixel; a material factor of 0 is refused (`material.ms` `pbrBlock`, `gltf/materialMaps.ms` `loadPbr`) because
Heaps' BRDF has no guard (`BRDF.hx:48-53`) and the port invents no floor. Opt-in: the importer's
`Pbr` mode reads `pbrMetallicRoughness`; the legacy lambert look is unchanged. Block layout: the pbr
block is `MATERIAL_UNIFORM_LENGTH` plus one vec4 (`PBR_METALNESS`, `PBR_ROUGHNESS`, `PBR_OCCLUSION`,
`PBR_OCCLUSION_STRENGTH`) and the UV transform (`PBR_UV_*`, laid out as `MOVING_UV_*`), and an emissive pbr key holds the emissive vec4 after the pbr one, at
`emissiveBase` (`gltfScene/blocks.ms` `gltfBlockOf`). Skinned pbr is declared with every combination of
CUTOUT, SHADOWED, NORMAL_MAP and PBR_MAPS (`programKeys.txt`), but not with EMISSIVE. A skinned pbr
material that emits is refused by name, `GltfSceneError.PbrFeatureRefused`, before anything is made.
Every pbr key reads its UV transform from its own block, identity by default, as Bevy's
`StandardMaterial.uv_transform` (`pbr_material.rs:790`, applied unconditionally at
`pbr_fragment.wesl:131`): one program serves a moving and a still pbr material, where a UV_TRANSFORM
key bit would have doubled every pbr row. A pbr key never takes the moving block (`withUvTransform`
and `withPbr` refuse the mix), and its scroll keeps the frame time as the moving block's does. Look: the pbr diffuse
is `albedo / pi` (Heaps' convention), so a pbr material reads about pi dimmer than the same albedo
under the legacy lambert, which is why the path is opt-in; no compensation was added. Acceptance:
`pbrLitCheck` 15, `pbrMapsCheck` 7, `gltfPbrMaterialCheck` 6, `gltfPbrSceneCheck` 12.

**Texture mip chains and samplers.** `textureMip.ms` carries an explicit chain and a full sampler
identity; `draw/textures.ms` `addTextureMip` uploads it through `doorMakeImageMips` (`src/gpu/doorGpu.ms`; level
count as `Texture.hx:80-90`: one level or the full chain to 1x1) with one shared sampler per
distinct sampling (`doorMakeSamplerEx`: min, mag and mip filter, wrap, lod range, anisotropy).
Refused by name: `TextureSamplerError` (lod range, lod outside the chain, no-mip lod, anisotropy
range, a non-linear filter with anisotropy). `maxAnisotropy` is clamped to what the device has, as
WebGPU's createSampler says; a GL driver without EXT_texture_filter_anisotropic samples once.
Acceptance: `textureMipUploadCheck` 6, `tests/integration/anisotropy.ms`.

**Clip composition.** `animationTransition.ms` (cross-fade with masks and weight tracks),
`animationSmoothTarget.ms` (freeze the current pose, ease into a target clip, clip and blend
speeds), `animationBlendSpace.ms` (Delaunay triangulation of the points, barycentric weights, the
closest-edge fallback outside every triangle). References: `SmoothTransition.hx`, `SmoothTarget.hx:98`
(a blend speed at or under EPSILON pauses the target too), `Animation.hx:30,279`, `Math.hx:188`
`easeFactor`, `BlendSpace2D.hx`. Each module has its own refusal enum
(`AnimationTransitionError`, `AnimationSmoothTargetError`, `AnimationBlendSpaceError`). Acceptance:
oracle `animTransition3d` 9, `animSmoothTarget3d` 10, `animBlendSpace3d` 5, all as declared; checks
`animationTransitionCheck` 8, `animationSmoothTargetCheck` 11, `animationBlendSpaceCheck` 8.

**Recorded divergences in clip composition.** (1) A node that only one of the two clips animates:
Heaps' `SmoothTransition` blends it toward `MZERO`, an identity matrix; the port blends toward the
captured rest pose (a smooth target toward the frozen pose). The oracle does not cover this, since
both clips animate the whole TRS in every oracle row; `animationTransitionCheck` holds it. (2)
`anim-frozen-rotation-unscaled`: Heaps reads the frozen rotation from the scaled local matrix with
`Quat.initRotateMatrix`, which assumes unit scale; the port freezes the exact rotation (a
`diverges=` case in `animSmoothTarget3d.cases`, row in `tests/PENDING3D.md`).

**Colliders.** `segment.ms`, `capsule.ms`, `cylinder.ms`, `polygonCollider.ms`, `heightMap.ms`,
`transformCollider.ms`, `objectCollider.ms` and `optimizedCollider.ms` (with `GroupCollider`) port
`h3d.col` (`Seg.hx:16-24`, `Capsule.hx:16-71`, `Cylinder.hx:16-72`, `Polygon.hx:116-305`,
`PolygonBuffer.hx:56-168`, `HeightMap.hx:29-89`, `TransformCollider.hx:18-46`, `Object.hx:432-441`,
`Collider.hx:33-101`). Divergences measured against real Heaps and listed in `tests/PENDING3D.md`: a
ray parallel to a capsule or cylinder axis (Heaps divides by zero), the bounding sphere centred at
`b` where the port centres the midpoint, the height-map bisection reading the interval end, a
mirrored transform's negated scale. Refused by name where Heaps divides by zero or dereferences
null: a singular matrix (`Singular`) and an empty mesh (`EmptyMesh`); a zero-area triangle, a
zero-length edge or a zero-length axis contains nothing. Oracle: `segment3d` 8, `capsule3d` 27,
`cylinder3d` 25, `polygonCollider3d` 31, `heightMap3d` 13, `transformCollider3d` 23,
`objectCollider3d` 21, `optimizedCollider3d` 17, all as declared. Checks: `segmentCheck` 3,
`capsuleCheck` 7, `cylinderCheck` 6, `polygonColliderCheck` 9, `heightMapCheck` 4,
`transformColliderCheck` 7, `objectColliderCheck` 3, `optimizedColliderCheck` 6. `SkinCollider` has no
collider file here: the posed-mesh ray query is `skinGeometry.ms` `rayIntersectionElements`.

**Not built, recorded.**
- Morph on a primitive with generated tangents.
- Roughness 0; any compensation for the pi factor. Image-based lighting came after this stack
  (next section).
- Texture mips: automatic mip generation, so a caller supplies every level (Heaps calls the driver's
  `generateMipMaps`; sokol has no equivalent, so it is a new mechanism for the person); `lodBias`
  (`sg_sampler_desc` has `min_lod`/`max_lod` and no bias). The GL
  and WebGL2 paths have no mip receipt.
- Dynamic mesh upload: a second write in one frame, an index or format change, a GPU readback.
- Anything rendered: no skinned, morphed or pbr frame, no web or device run.

### Image-based light, as built (2026-10-24)

An app attaches an `Environment` to a renderer (`renderer/settings.ms` `attachEnvironment`), and every pbr
key is lit by it in place of the flat ambient. The API and the shading are Heaps'; the filtering
is Bevy's, because Heaps brute-forces 4096 samples per texel where Bevy reaches the same result with
a few dozen.

- **API, Heaps.** `Environment.fromPanorama(texture, diffSize = 64, specSize = 512)` with `power`,
  `rotation`, `hdrMax` 10, `threshold`/`scale` (`Environment.hx:216-245`, `equiToCube` :273-292);
  `Environment.fromCube(cubeTarget)` takes a cube in linear light instead, as `new` does (:235-251),
  for a reflection probe (2026-12-23); a cube of `makeCubeImage` is not taken, its 8 bits are encoded.
  `specLevels()` is `Environment.specLevels` with `ignoredSpecLevels` 1 (:390-399). The renderer
  loads `power * power`, `specLevels` and the rotation's cosine and sine into the frame block
  (`FRAME_ENV_*`), as `Renderer.hx:715-723` loads `pbrIndirect`. A frame bakes an environment that
  is not baked, or whose cubes died with a GPU context, before its first pass (Heaps' `get_env`
  remakes a disposed one).
- **Shading, Heaps.** `shader3d/pbrIndirect.ms` `pbrEnvironmentLight` is `Lighting.hx:85-99` without the sky and
  emissive terms: the exp2 Fresnel with `max(1 - roughness, F0)`, `irrDiffuse * albedo`,
  `irrSpecular` at lod `roughness * irrSpecularLevels` times `F * A + B`, and `indirect * irrPower *
  occlusion`. Heaps' `irrLut` is replaced by Bevy's analytic split sum (`pbr_lighting.wesl:527-538`,
  `splitSum`), so no LUT texture is baked or bound. Heaps rotates about its up axis z; void3d's is y,
  and the panorama's longitude and latitude are read with the same swap. A pbr key with power 0
  is lit by the flat ambient through the same sum. That reflection costs a pbr pixel without maps or
  shadow 7.8% on a Mali-G615 (Vulkan, 2026-12-23): eight full-screen half-transparent plates took
  38.74 ms a frame without it and 41.76 with it, the same in three rounds by turns, one GPU clock.
- **Bake, Bevy.** `generate.rs` and `environment_filter.wesl`: the source cube gets a full mip chain
  (each mip from the one above through a scratch cube, because sokol refuses to sample an image
  that is a pass attachment), every sample reads the mip whose texel covers the sample's solid
  angle (`calculate_environment_map_lod`), a radiance mip takes `32 * 2^floor(4r)` samples and the
  irradiance 1024, and specular mip 0 is the source itself, as Bevy skips sampling below roughness
  0.01. The GGX and cosine samplers and the face matrices stay Heaps' (`IrradBase`, `IrradShader`,
  `getCubeMatrix`); Hammersley is the unit radical inverse, not Heaps' signed one. Cubes are
  Rgba16f, Bevy's format and Heaps' `DEFAULT_FORMAT`; a device that cannot draw into Rgba16f gets
  `EnvironmentError.NotRenderable`. The bake programs register with the GPU door apart from the
  scene's (`shaderProgram` in `environment.ms`), since `ProgramKey` has 4 bits for a program and 15 are taken.
- **Bindings.** The cubes sit at views 7 and 8 and sampler 4, past the shadow maps; with no
  environment attached the scene binds a 1x1 black cube.

Acceptance, CPU: `environmentShaderCheck` 9 (a baked texel reads back through the cube sampler,
face directions equal `pbrEnvironment.ms` `cubeFaceDirection`, Hammersley and both samplers equal
`pbrEnvironment.ms`, constant sources stay constant, the hdrMax clamp, panorama orientation and fake
HDR), `pbrLitCheck` 19 (`splitSum` equals `splitSumAnalytic`, `pbrEnvironmentLight` equals
`pbrIndirect`, the quarter turn reads the +Z face), `programKeyCheck` (every pbr key and no other
reads the env slots). GPU: `tests/integration/environmentLight.ms` in `msc build readback`, built, not yet run; it compares a pbr quad under a baked grey panorama
with the CPU shader.

Not built: a float (HDR) panorama upload, so `threshold`/`scale` stand in for HDR as in Heaps'
LDR path; a cube source (`Environment.new` with a cube texture); drawing the environment as a sky;
Heaps' specular edge fix-up (`cubeScaleFactor`), which seamless cube sampling makes unneeded on
every sokol backend; Bevy's blue-noise sample rotation.

### Material colour, as built (2026-10-24)

A lit or pbr material carries a colour of its own, as Heaps' `BaseMesh` `@param var color`
(`h3d/shader/BaseMesh.hx:64`, `pixelColor = color` at `:81`, then times the vertex colour and the
texture) and Bevy's `StandardMaterial::base_color` (`pbr_material.rs:35`, multiplied in at
`pbr_fragment.wesl:101`). It reuses the unlit block's idiom: the lit block grows from 4 to 8
floats, the colour gamma-encoded at `MATERIAL_COLOR` (4), so a lit and an unlit block now share
one layout, and the pbr, moving and emissive layouts that start after it moved up by 4.

- **Where it multiplies.** `tintedSurface` (`shader3d.ms`) multiplies the vertex colour, times the
  texel when textured, by the material colour before the surface is shaded, in every lit, pbr and
  pixel-art fragment, and the shadow pass's alpha cut reads the product's alpha. The product is
  taken on the gamma-encoded values, as the lit path already multiplies the vertex colour by the
  texel and as Heaps multiplies its colours; Bevy multiplies in linear light, the same for a
  white or black channel and different between. White leaves every pixel as it was, so the
  goldens are expected to stay byte-identical (unmeasured, waits for a GPU slot).
- **Defaults.** `pbrBlock` and `movingDefaults` write white. A block written by hand writes its
  colour: a block of zeros draws black, as an unlit block already did. A block of the old length
  is refused at `writeUniforms` (`UniformError.WrongLength`) and at `beginFrame`
  (`RendererError.MaterialBlock`), so no caller keeps reading the colour out of a short block.
- **glTF** still bakes `baseColorFactor` into the vertex colours; the setup's colour multiplies
  on top of it.

Pinned by `litShaderCheck.ms` (lit and textured: the colour and alpha multiply) and
`pbrLitCheck.ms` (a tinted pbr surface lights as its vertex colour times the tint would; `pbrBlock`
writes white).

### glTF flat normals, as built (2026-10-24)

A primitive without `NORMAL` loads with flat normals, as glTF 2.0 §3.7.2.1 requires of a client
("When normals are not specified, client implementations MUST calculate flat normals and the
provided tangents (if present) MUST be ignored"). The mechanism is Bevy's: the loader calls
`Mesh::duplicate_vertices` then `compute_flat_normals` (`bevy_gltf/src/loader/mod.rs:887-903`),
the face normal being `(b - a) x (c - a)` normalized or zero (`bevy_mesh/src/vertex.rs:242`).

- **The mesh.** `duplicateVertices` (`meshData.ms`) gives every triangle corner its own vertex
  and drops the indices; `recomputeNormals` on that mesh sums one face per vertex, so it writes
  the face normal, and a degenerate triangle gets a zero normal as `normalize_or_zero` gives.
  Strips and fans are flattened too: they are triangles by then, where Bevy computes flat normals
  only for a triangle list.
- **What follows a vertex.** `loadMesh` records, for every vertex it builds, the glTF vertex it
  came from (`vertexSources`), which the skin reads its joints and weights through and morph
  targets their displacements through. This widens the tangent split's source list, which
  already carried the vertices MikkTSpace appends. A `TANGENT` on such a primitive is ignored and
  MikkTSpace runs, as the spec says. Bevy's duplicate leaves its morph targets indexed by the old
  vertices; here they follow the sources.

Pinned by `gltfCheck.ms` (an indexed list and an unindexed strip: a vertex per corner, each
triangle's normal, zero for a degenerate one) and `gltfSkinCheck.ms` (a fan without `NORMAL`, 8-
and 16-bit joints: each duplicated corner keeps its source's joints and weights).

### glTF buffer data: URIs, as built (2026-10-24)

A `.gltf` whose one buffer is embedded as a base64 `data:` URI loads with no bytes from the
caller. As in Bevy's `load_buffers` (`bevy_gltf/src/loader/mod.rs:2094-2134`, `DataUri` at
`:2151`), the media type is `application/octet-stream` or `application/gltf-buffer`. Another type
is refused, where Bevy reports `BufferFormatUnsupported`. The decoding is the one an embedded image
already used (`base64Bytes`, factored out of `loadInlineImage`): strict base64, padding checked,
re-encoded to reject a payload that does not round-trip. Every refusal is `Unsupported` at
`$.buffers[0].uri`. That covers a URI that is not base64 (the image path refuses it too) and a
data URI that also gets bytes from the caller, since the two sources would disagree. A
`byteLength` past the decoded bytes is `OutOfRange`, as with supplied bytes. Any other URI is
still the caller's to read and pass in.

Pinned by `gltfCheck.ms`: both media types load the same vertices as the bytes supplied; a
wrong type, missing `;base64`, a malformed payload or bytes alongside are refused; a short
payload is out of range.

### glTF files with several buffers, as built (2026-10-26)

A `.gltf` or `.glb` may declare more than one buffer, and each buffer view reads the buffer it
names, as Bevy's `load_buffers` builds one byte vector per buffer
(`bevy_gltf/src/loader/mod.rs:2094-2134`) and every accessor reads through its view's buffer.
The first buffer is the GLB `BIN` chunk or the caller's bytes, or a `data:` URI; every buffer
after it must be a `data:` URI, or a file URI the caller hands in as a `GltfFile` (next
section); without one, a file URI past the first is refused as `BufferByUri` at
`$.buffers[i].uri`. Every view
is checked when the file loads, not on first use: a view naming a missing buffer is
`BadReference` and one past its buffer's end is `OutOfRange`, both at `$.bufferViews`. Embedded
images read their view's buffer the same way.

Pinned by `gltfCheck.ms`: positions in buffer 0 and normals in buffer 1 load the same vertices
whether buffer 0 is supplied or embedded; a second buffer given by file name, a view naming a
buffer that does not exist, and a second buffer shorter than its view are refused.

### glTF files that name other files, as built (2026-10-26)

A `.gltf` exported beside its `.bin` and `.png` files loads when the caller passes them as
`GltfFile`s (the last argument of `loadGltf`, `loadGltfDetailed`, `loadGlb` and
`loadGlbDetailed`), as `hxd.res.Loader` is handed its file system (`hxd/res/Loader.hx:14,31-36`),
so Void reads no disk or network itself. They are bytes by name and not calls, so a pool thread
can decode the document. A name is the URI percent-decoded, relative to the `.gltf`.

- A buffer with a file URI is read from them: any buffer past the first, and the
  first when no bytes are supplied. Supplied bytes still win for the first buffer.
- An image with a file URI is read from it, its type sniffed from the bytes and checked against
  `mimeType` when declared (`BadImage` on a mismatch or bytes that are no PNG or JPEG).
- A name none of them has is `FileNotFound`, at `$.buffers[i].uri` or
  `$.images[i]`, naming the URI.
- Without files nothing changes: `BufferByUri` and `ImageByUri` as before.

Pinned by `gltfCheck.ms` (a second buffer read from the file system loads the same vertices as
the supplied one; the first buffer read from it when none is supplied; missing, encoded and
short files refused) and `gltfEmbeddedImageCheck.ms` (an image read from it decodes to the
expected pixels with and without `mimeType`; a declared type that disagrees, a missing file, an
encoded name and bytes that are no image refused).

### A second uv set for the occlusion map, as built (2026-10-24)

A glTF occlusion map at `texCoord` 1 is read at the primitive's `TEXCOORD_1`, as Bevy reads it:
its loader gives each texture role a channel (`bevy_gltf/src/loader/mod.rs:1369-1471`,
`uv_channel` in `loader/gltf_ext/material.rs:57`), the mesh carries `ATTRIBUTE_UV_1`, and
`pbr_fragment.wesl` samples occlusion at `uv_b` under `STANDARD_MATERIAL_OCCLUSION_UV_B`, moved by
the same `uv_transform` as the first set (`:135`). Here:

- `MeshData.addUvB` appends two floats per vertex after the tangent and before the skin. A mesh
  with a second set takes one of four layouts (`VertexLayout.*UvB`, `gpu3d.c` `LAYOUT_*_UV_B`).
- The program key's bit 18, `occlusionUvB` (`withOcclusionUvB`, which needs `pbrMaps`), is the
  shader feature `OCCLUSION_UV_B`; `programKeys.txt` declares it on every pbr-maps row, so it is
  declared wherever its pbr-maps key is. A shadow caster drops it with the other pbr bits.
- The loader keeps the other roles at `TEXCOORD_0`. Bevy falls back to channel 0 with a warning
  for a set past 1; here a set a role cannot read is `UnsupportedMaterial`, and a missing
  `TEXCOORD_1` is `MissingTexCoord`. The second set follows the vertex sources, so flat-normal
  duplication and MikkTSpace's appended vertices keep their corner's value.

Pinned by `pbrMapsCheck.ms` (the CPU shader reads occlusion at the second set and the packed
texel at the first), `programKeyCheck.ms` (bit 18, declared on the uv-b layout in every pbr-maps
variant, the same slots and block, the caster unchanged), `skinMeshCheck.ms` (the attribute's
place before the skin, the layouts, the refusals) and `gltfMaterialCheck.ms` (`TEXCOORD_1` into
the mesh and the key; a missing attribute or `texCoord` 2 refused).

### Parallax, as built so far (2026-10-25)

Heaps' `h3d/shader/Parallax.hx` as `PbrMaterial` adds it (`mat/PbrMaterial.hx:354-366`): when
`parallax > 0` the material's UV steps along the view, in the tangent basis, through layers of
depth until it passes under the height map, and the last two steps are blended. `PbrMaterial`
hands the shader its props texture as the height map, read in alpha. Here:

- The program key's bit 19, `parallax` (`withParallax`, which needs `pbrMaps` and `normalMap`), is
  the shader feature `PARALLAX`; `programKeys.txt` declares it on every pbr-maps row with a normal
  map (24 rows). `shader3d/normalMap.ms` `parallaxUv` moves the UV after the UV transform, and every map of
  the colour pass reads at the moved UV; the occlusion map at the second uv set keeps its own.
- The height is the pbr-maps texture's alpha, as Heaps reads its props texture's; glTF's packing
  leaves that alpha free. The amount is `MATERIAL_PARALLAX` (x of the block's first vec4, which
  the core read nowhere), so no view, sampler or block member is added.
- The layers run from the material's step count at a grazing view down to `MIN_LAYERS` 6
  face-on (`Parallax.hx:40`, `shader3d/normalMap.ms` `parallaxLayers`). The count is
  `PBR_PARALLAX_STEPS`, a float in the pbr block after the UV transform, `PbrMaterial`'s
  `parallaxSteps` (`PbrMaterial.hx:84,361`): 0 means `MAX_LAYERS` 24, so a zero-filled block
  keeps the default (added 2026-10-26). Heaps sets it as `maxLayers`, a shader constant, so it
  compiles one program per count; a block float gives the same layers with one program per
  key. A constant bound may let the compiler unroll the loop where a uniform one does not; that
  cost is measured with the perf work, not assumed. `addMaterial` refuses a count that is not a
  whole number from 0 to 255, the range Heaps' editor offers (`PbrMaterial.hx:570`), as
  `BadParallaxSteps`, because a fraction is no count Heaps can hold and a large one stalls the
  GPU in the step loop. The single-offset path of `maxLayers == 0` is not offered: `PbrMaterial`
  never reaches it, as it turns 0 into 24.
- Heaps' Parallax takes the bitangent as n x t where its NormalMap takes n x t * -w, so on an
  unmirrored island the steps run along the mapped normal's bitangent negated, and `invertBasis`
  flips it by hand. Here it is `mappedNormal`'s bitangent negated, so the tangent's w turns it on
  a mirrored island and no flag is needed. Sharing `mappedNormal`'s sign moved the UV toward the
  eye instead of away from it; the GPU golden caught it.
- A caster drops the bit, as Heaps' shadow pass has no parallax. A cutout parallax key is not
  cast (`castIn`): its colour pass cuts at the moved UV, and the caster rule refuses a cut at
  another texel.
- glTF has no height map, so the loader never sets the bit; an app sets it on its material.
- Cost: the key index (`indexPrograms`) doubles to 2^20 entries, 4 MB, built once at start.

Pinned by `pbrMapsCheck.ms` (over a flat depth the UV lands where one ray meets it, the tangent's
w turns the bitangent, the colour pass samples at the moved UV, the layers per step count and
view, the count read from either pbr block), `programKeyCheck.ms` (bit 19, declared in every
normal-mapped pbr-maps variant with the same layout, slots and block, the cutout caster refused,
a count off the whole numbers 0 to 255 refused), and on the GPU by `tests/integration/parallaxFrame.ms` (gate3d
`parallax`: a base texture's edge moves away from the eye by the height's depth, and the amount-0
control leaves it).

### Decals: what ports, traced (2026-10-26)

Heaps has two decals, both a box mesh (`h3d/scene/pbr/Decal.hx`, a `Mesh` that hands its axes to
the shader) whose material projects a texture onto whatever the scene drew inside the box. Each
pixel of the box reads the scene depth, rebuilds the world position, moves it into the box's own
space, and discards it outside the unit cube (`h3d/shader/pbr/VolumeDecal.hx` `BaseDecal`).

| Heaps part | What it does | Here |
|---|---|---|
| `DecalOverlay` (`VolumeDecal.hx:68-128`) | colour times the texture, alpha from the texel or from the brightest channel (`AUTO_ALPHA`), faded along the box's depth, blended onto the lit colour | **Port.** Forward-compatible: Heaps draws it in the `beforeTonemappingDecal` and `afterTonemappingDecal` passes, onto the HDR and the LDR target after the forward lighting (`scene/pbr/Renderer.hx:864,873`). |
| Scene depth as a texture (`@global depthMap`) | the depth of what was drawn, read per decal pixel | **Port, needs a step.** The forward renderer's depth target is store-don't-care and unsampled today (`forwardRenderer.ms`); the door already allocates a sampled depth target (`RenderTarget.unallocated(Depth, true)`) and the shadow maps sample theirs. Its rows follow the backend's render-target orientation, as the shadow `mapMatrix` does. |
| Normal fade (`USE_NORMAL_FADE`, `BaseDecal.normalFade`, `getWorldNormal`) | fades where the surface turns from the box's z, the normal rebuilt from three depth reads | **Port**, after the overlay. |
| `DecalPBR` (`VolumeDecal.hx:130-219`) | writes albedo, normal and pbr into the G-buffer with per-channel strengths (`decalsOutput`, `Renderer.hx:131-148,791-804`) | **Not a port.** It needs a deferred G-buffer; the forward path has none, and building one is a renderer of its own, not a decal. |

Bevy confirms the shape: its `ForwardDecal` (`bevy_pbr/src/decal/forward.rs`, `forward.wesl`)
is a mesh that reads the depth prepass, which every camera drawing one must have. Its clustered
decals (`decal/clustered.rs`) need bindless textures and run on neither WebGL2 nor WebGPU, so they
are not a target here.

The overlay ports in steps, each with its own check:

1. The decal's fragment math on the CPU (`shader3d/decal.ms` `decalLocalAt`, `outsideDecal`,
   `decalFade`, `decalOverlayColor`), held to Heaps' formulas. **Built (2026-10-26)**, pinned by
   `decalCheck.ms`.
2. A sampled, stored scene depth in the forward renderer, bound at a scene slot. **Built
   (2026-10-27).** `Phase.Decal` is a fourth pass list, culled and
   sorted by layer as Heaps' `draw` does; the forward preset stores its depth when the frame has
   a decal and draws the list after the translucents, before the tone map, into the lit colour
   with no depth attachment (`drawDecals`), the depth bound at view 14 and sampler 7
   (`SCENE_DEPTH_VIEW_SLOT`). Because that pass has no depth, a Decal-phase material that writes
   or tests depth is refused when it is added (`MaterialError.DecalDepth`), and the pixel-art
   preset, which has no decal pass, refuses a decal item (`RendererError.DecalPreset`). The
   forward readback checks (hdr, exposure, spot cookie, card table, bloom), the mixed goldens and
   web3d (WebGPU and WebGL2) stay green with the depth target sampled.
3. A decal program and its pass after the translucents, before the tone map, with the box drawn
   from inside as from outside; a GPU golden. **Built (2026-10-27).** `tests/integration/decal.ms`
   reads it back on D3D11, GL core and WebGL2 (gate3d `decal`, gl-core, web3d): the box tints the
   backdrop with the camera outside it and inside it, and a backdrop off the box's centre fades by
   the depth it reads (217 against Heaps' 216.75).
   `Program.Decal` draws a Lit-layout box in the core preset only. Its vertex stage makes Heaps'
   `matrix` (the box's inverse world after the inverse viewProj) per vertex, so the camera block
   is unchanged. Its fragment stage reads the stored depth at the pixel and takes it to NDC by
   the backend's range (`FRAME_DEPTH_ZERO_TO_ONE`, the w of the camera position). It then runs
   step 1's math and tone maps the result like the lit colour. `decal.ms` writes
   `DecalOverlay`'s params and constants into the material block, refuses an empty fade range,
   and gives the pass: alpha blend, no depth, back faces drawn. The program outside the Decal
   phase is refused (`MaterialError.DecalPhase`).
4. The after-tone-map pass, then the normal fade. **Built (2026-10-27), read back
   2026-10-29** in the land gate of `7e3a196a`: `tests/integration/decal.ms` passed every stage
   on D3D11 (gate3d) and on WebGL2 (web3d), HDR stages included. `Phase.DecalAfterToneMap` is a fifth pass list, Heaps' `afterTonemappingDecal`
   (`Renderer.hx:873`), drawn by `drawDecals` onto the tone-mapped colour: in the forward preset
   after the Decal list for LDR, and after the tone map for HDR and the outline path. A decal
   names its pass with `DecalPass`, as PbrMaterial's BeforeTonemappingDecal and
   AfterTonemappingDecal modes do (`PbrMaterial.hx:245-256`). The pass sets both the material's
   phase (`Material.decal(pass)`) and the block's tone-map flag (`decalBlock(overlay, pass)`), so
   only the decal drawn before the tone map goes through it. The normal fade is `BaseDecal`'s
   `normalFade` and `getWorldNormal` (`VolumeDecal.hx:39-58`): the surface normal from the depth
   at the pixel and one pixel along each screen axis, and a fade by its angle to the box's z.
   The neighbours' NDC come from `dpdx`/`dpdy` of the fragment's NDC, which follow the
   backend's row order, so no pixel size is bound. The normal is turned to face the camera, as
   Heaps' screen axes turn it, and an empty normal-fade range is refused
   (`DecalError.NormalFadeRange`). `decalCheck.ms` pins the normal and the fade on the CPU.
   `tests/integration/decal.ms` adds stages for the tone map (an exposure of two: about 175
   before, 127.5 after, LDR and HDR) and for the normal fade (full along the box's z, half
   across it).

### Tone-map phases, as built (2026-12-02)

Heaps' `beforeTonemapping`, `afterTonemapping` and `overlay` passes (`h3d/scene/pbr/Renderer.hx:702-717`
at `25f9a88f`) are `Phase.BeforeToneMap`, `AfterToneMap` and `Overlay`: three more pass lists, filled
by the same visibility walk and sorted as Heaps' `draw` sorts (SortByMaterial, `Output.hx:91-94`).
The forward preset draws its tail in this order: Decal, BeforeToneMap, the app's effects of that step, the tone map (HDR
only), DecalAfterToneMap, AfterToneMap, the app's effects of that step, Overlay, FXAA (`forwardRenderer/tail.ms`). Heaps' hdr and ldr targets share the engine's
default depth buffer (`impl/TextureCache.hx:100`), so these passes test and write the scene depth;
void attaches the stored scene depth with Load, and the scene pass stores depth whenever a decal or
tone-map list has items. BeforeToneMap draws with the scene frame block. AfterToneMap and Overlay
draw with `Renderer.lateFrameBlock` (exposure 1, `FRAME_LINEAR` 0, the linear curve), under which
`toneMapped` returns the colour unchanged, so a scene program writes encoded, unexposed colour onto
the tone-mapped target, as a Heaps material in those passes does by lacking the tone map shader.
The block costs `FRAME_UNIFORM_LENGTH` floats of pool (`RENDERER_UNIFORM_LENGTH`). The pixel-art
preset refuses these phases (`RendererError.TonePhasePreset`, `PixelArtError.TonePhase`). On the
outline path they draw before the mask, where the depth-write refusal for non-opaque items already
holds. `volumetricOverlay` is not ported: void has no volumetric feature to feed it.

Pinned by `src/test/tonePhaseCheck.ms` (lists through both walks, tail order for HDR and LDR, counts
and culling, the late block's values, the pixel-art refusal; 3 of 5 red with Overlay placed in the
AfterToneMap list and the last two stages swapped), rtx, msc `1ba31510767`, `-d:voidDummy`. GPU
readback: seven stages in `tests/integration/decal.ms` (an unlit half-red quad in each phase, LDR
and HDR at exposure 2, and a quad behind the backdrop that must stay hidden), passing on Metal
(m1m, 2026-12-22) and in the runs of 2026-12-05 on D3D12 and WebGL2. `tests/integration/appEffects.ms`
draws Overlay with the outline.

### Ambient occlusion: what ports, traced (2026-10-27)

Heaps' `ScalableAO` (`h3d/pass/ScalableAO.hx`, shader `h3d/shader/SAO.hx`, McGuire's Scalable
Ambient Obscurance) is a screen pass the caller runs; the pbr `Renderer` never calls it. Its
sample (`samples/Sao.hx:24-52`) writes colour, depth and a packed normal as MRT, runs the pass
into a target of its own, blurs it (`h3d.pass.Blur`) and copies it onto the frame with
`Multiply`. Each pixel rebuilds its world position from the depth, takes `numSamples` taps on a
spiral turned by a noise texel, and sums how far each tapped point rises above the pixel's
normal within `sampleRadius`.

Both inputs exist here: the stored, sampled scene depth of the decal pass (step 2 above) and the
world normal the outline MRT writes as `n * 0.5 + 0.5` (`shader3d/lit.ms` `litFs`). Bevy's
`ScreenSpaceAmbientOcclusion` is no reference for the pass: it runs as compute and "is not
supported on WebGL2, and is not currently supported on WebGPU" (`bevy_pbr/src/ssao/mod.rs:110`
at `84e2d2c`). SAO is one fragment shader and runs on every backend here.

The port, in steps:

1. The fragment math on the CPU (`post3d.ms` `saoTap`, `saoTapOffset`, `saoScreenRadius`,
   `saoScalableRadius`, `saoOcclusion`, `saoFaded`), held to SAO's formulas, its `6.28` turn
   included, by `post3dCheck.ms`. **Built (2026-10-27).** One difference: SAO raises
   `1 - mean` to `1 + intensity` and saturates after, which leaves a mean above 1 undefined;
   `saoOcclusion` clamps the base first, which gives the same result wherever SAO's is defined.
2. The pass: a fullscreen program reading the stored depth and the normal target, with a noise
   texture, into an occlusion target. It is the seventeenth program, and the program key holds
   sixteen in four bits (`gpu3d.ms` `ProgramKey`), so the key's program field widens first, as
   `ProgramMap` widened to 5-bit entries. SAO's noise is `Texture.genNoise(128)`, random per
   run; a fixed texture here keeps the golden stable. **Built (2026-10-28).** `Program.Sao`
   (index 16) and `sao.ms` `ScalableAoPass`, whose block `saoCheck.ms` holds to
   `ScalableAO.apply`'s; the noise is a fixed 128² grey texture from a hash.
3. The blur and the `Multiply` copy onto the frame, then a GPU golden of the composed frame.
   **Built and GPU-green on D3D11 (2026-10-28).** `blur.ms` ports `h3d.pass.Blur`: its kernel
   is `calcValues` in float64, held to real Heaps by `tests/oracle/blur3d.cases` (41 cases,
   radius 0 to 31). As in Heaps, a trimmed kernel keeps the offsets of the weights it dropped,
   and the shader reads only the weights. `Program.Blur` (index 17) draws one direction per
   draw, at most 16 taps a side, so `BlurPass.draw` blurs across into a temporary and down back
   into the target. As in `samples/Sao.hx`, the composition is the caller's, not a renderer's:
   `tests/integration/sao.ms` drew a box on a floor, ran the pass, the blur and the
   `Multiply` copy, and read back the open floor, the box top and the foot of the box. On
   D3D11 their green bytes were 153, 153 and 99. Since 2026-12-24 that program draws the forward
   frame below instead.

#### In a forward frame, on the light around a surface alone (2026-12-24)

`setScalableAo(renderer, settings | null)` turns it on for a `ForwardRenderer`, off as made. It darkens
the ambient and the environment and never the sun or a light, which a `Multiply` over the finished
frame (step 3) cannot tell apart.

The lit programs therefore need the occlusion while they shade, so it is drawn first, in Filament's
order (`filament/src/PostProcessManager.cpp` `structure`, `screenSpaceAmbientOcclusion` @0c00399):

1. The opaque list's depth from the camera, with the shadow pass's own programs (`depthDraw.ms`), so
   no program is added. A material with no caster program refuses the frame.
2. SAO over that depth. The normal is rebuilt from the depth (`saoNormalAt`, Filament's
   `computeViewSpaceNormalHighQ`): each axis steps toward the neighbour whose depth foretells the
   pixel's best, so an edge is not taken for a slope.
3. The blur, then the scene. `occlusionAt` reads the pixel's texel, and the lower of it and the
   material's own occlusion holds, as in Filament (`surface_light_indirect.fs` `diffuseAO`) and Bevy
   (`pbr_fragment.wesl:544`). Each program then uses it as it used the material's.

The texture binds at view 11 in every lit program. A frame without occlusion skips the read by a
uniform (`FRAME_OCCLUDED`), and the lists after the opaque one read a white texel, since what they draw
is not in the depth. A frame with it on needs the camera view (`setCameraView`).

The pixel-art preset does not have it.

Cost: the opaque list is drawn once more, plus one full-screen pass of `numSamples` depth reads and
two of the blur. Not measured yet.

Pinned by `saoCheck.ms` (the normal on every pixel of a tilted plane and beside a depth step),
`litShaderCheck.ms` (the ambient takes it, the sun does not, the lower one holds) and on the GPU by
`tests/integration/sao.ms`.

### Reversed depth, as built (2026-12-25)

`setReverseDepth(renderer, on)` stores a `ForwardRenderer`'s scene depth from 1 at the near plane to 0 at
the far one, off as made: Heaps' `useReverseDepth` (`h3d/scene/RenderContext.hx:36`, `h3d/Camera.hx:417`,
`h3d/mat/Pass.hx:375` at `61ac399b`). Godot and Bevy always store it so. A float32 holds a value near 0
finely and one near 1 coarsely, and a perspective puts nearly all of its range near the far plane's value.

Measured with planes at 0.05 and 4000, a scene Godot's defaults are made for:

| at 100 units | as made | reversed |
|---|---|---|
| two walls 1 cm apart, pixels of 76800 that show the one behind (`tests/integration/reverseDepth.ms`): Metal, WebGPU and WebGL2 in Chrome | 16071 | 0 |
| the same on desktop GL (Mesa) | 9248 | 1 |
| the least gap that never ties, clip depth from 0 (float32 model) | 6 cm | 0.03 mm |
| the same, clip depth from -1, as GL has it | 7 cm | 1.2 cm |
| a point rebuilt from its depth, as SAO, SSR, decals and colliding particles do (float32 model) | 11 mm off | 0.013 mm off |

**Who turns what.** The app's camera, its materials' states and the CPU's frustum, picking and levels of
detail keep a depth that grows. The renderer turns the projection it uploads (`renderer/frame.ms`
`writeCamera`), and a target that says it is `reversed` clears its far plane to 0 and marks the layouts of
the passes into it, from which `pipelineFor` turns each test and bias. Shadow maps, the soft particles'
own arithmetic and the decals' inverse need nothing. The sky, SAO, SSR's pyramid, the outline's mask,
`drawDepthToScreen` and a particle system's depth collisions each take the direction as a value, and the
line and mesh outline programs read it from the camera block (`VertexParams.cameraPosition.w`).

**What an app must know.** An effect of its own that reads the scene depth, or a vertex hook that moves the
clip depth, then takes 0 for the far plane. On GL and WebGL2 the clip space starts at -1, and adding 1 to it
drops most of the bits a small depth keeps, so they gain least.

`reverseDepthCheck.ms` pins the parts; the programs that read the depth (`sao`, `ssr`, `decal`,
`softParticle`, `screenDepth`, `particleScene`, `skyScreen`, `graphicsLine` and the outlines') run again with
`VOID_REVERSE_DEPTH=1`.

### Occlusion culling, as built (2026-12-28)

`setOcclusionCulling(renderer, on)` lets a `ForwardRenderer` leave out what stands wholly behind something
opaque, off as made. It is Bevy's two-phase culling (`crates/bevy_render/src/occlusion_culling/mod.rs:51-61`
at `451aa55b1`); Heaps has none. The GPU draws the depth of what last frame's depth does not hide, reduces
that depth to a pyramid, tests the rest against it and draws the depth of what comes into view, and the scene
then draws both lists. So the first test only sorts the work, and a mesh is never missing in the frame it
appears.

**Where it leaves Bevy**, each for a limit met here:

- Each pass has rows and an indirect record of its own. Bevy draws both by one record whose first instance the
  GPU writes, which a vertex stage that reads `vertex_index` may not take here (`doorDrawCounted`), and every
  lit one does, for morphs. The price is two draws a batch.
- The pyramid is a storage buffer, not a texture's mips, so no limit on storage textures a stage applies and
  the check on the CPU reads it.
- No clamp to the near plane: a box that reaches past it counts as nearer than any depth, so nothing hides it.
- The depth ahead of the scene is pushed away from the camera by 4 steps and a pixel of slope: another program
  may round the same vertex to a nearer depth, which would turn down the surface itself.

**Measured** with `tests/bench/benchCubes.ms` on Metal (m1m, load 4 to 7, 1920x1080, two rounds turned about,
40 000 cubes of 768 triangles, `BENCH_CUBES_SPLIT=8`), ms a frame, off and on:

| | off | on |
|---|---|---|
| dense, where the outer cubes hide the rest | 19.7 to 21.6 | 9.9 to 10.2 |
| its passes on the GPU (`BENCH_CUBES_GPU=1`) | 35.7 | 10.5 |
| sphere, where little hides anything | 5.2 to 5.9 | 6.4 to 7.4 |
| sphere, without msc 61a12c89de8's copy of the draw list ahead of each call that reads it | 3.7 to 3.8 | 3.9 to 4.1 |

Cubes of 12 triangles leave the GPU nothing to save, and the frame only gets longer. So turn it on where much is
hidden and the GPU is what the frame waits for.

**Not tested, so drawn as before:** skinned and morphed meshes (Bevy tests skins), a frame with the outline, and
every mesh on a device without compute or vertex storage.

`occlusionKernelsCheck.ms` holds the kernels against brute force; `tests/integration/occlusion.ms` holds the
picture to the one drawn without, a wall and a camera that jumps past it included, and on Metal, D3D12 and
desktop GL reads from the GPU how many instances each pass drew. In a browser it holds the picture alone: on WebGPU by the
GPU's choice, on WebGL2 drawn as before.

### Screen-space reflections, as built (2026-12-24)

`setSsr(renderer, settings)` (`src/void3d/ssr.ms`) is Heaps' `h3d.pass.SSR` (`h3d/pass/SSR.hx` and
`h3d/shader/pbr/SSR.hx`, `h3d/shader/HZB.hx` at `61ac399b`, after Skyth's in Godot), drawn where its
`end` runs, as the Forward step closes: over the lit colour and the decals, before the
`BeforeToneMap` items. The field names, defaults and result are its own. A smooth surface shows
the reflection in place of its colour, with no Fresnel term.

What differs in the making, and why the picture does not:

- **Fragment stages for its compute shader.** Every store of `SSR.main` but its debug drawing is to
  the invocation's own pixel, so a pass with two colour outputs writes the same texels, and WebGL2
  has no compute.
- **The surfaces are drawn once more** (`mirrorSurfaces.ms`, `surfaceNormals.ms`), where Heaps reads its G-buffer: the
  pbr items smoother than 0.7, over the scene's depth, into an Rgba16f target of normals with the
  roughness in `w`. Hide's own SSR draws its mask so (`hrt/prefab/rfx/SSR.hx` `drawMask` at
  `691af124`), and Heaps' forward renderer its normals (`h3d/scene/fwd/Renderer.hx` `NormalPass`).
  The other way was a second colour target in the lit pass, as the outline has: no pbr key has one,
  so each of the pbr rows of `programKeys.txt` would have been printed twice, for every app.
  In 8 bits a floor's normal is 0.32 degrees off, 10 pixels of a 1080 high frame in a mirror.
- **Only an app that imports `ssr.ms` carries it**: the programs are linked on the stock rows as an
  `appMaterial` family is, and the renderer asks through `reflectionHook.ms`.

Bevy's SSR (`bevy_pbr/src/ssr` at `451aa55b1`) was read and not taken: it needs the deferred
G-buffer's base colour and metalness and a TAA to hide its noise, and is off on WebGL2.

### Cascaded sun shadows, as built so far (2026-10-24)

The sun's single fitted map becomes up to four cascades, each its own orthographic map in one
layer of a depth array. The split and the boxes are Bevy's; Heaps' `CascadeShadowMap` has the same
shape (a `Sampler2DArray`, `MAX_CASCADE_COUNT` 4, a blend across `transitionFraction`), so neither
is a new mechanism.

- `cascades.ms` `cascadeBounds` is `calculate_cascade_bounds` (`bevy_light/src/cascade.rs`): far
  bounds growing by one ratio from the first to the maximum. `CascadeConfig` holds the bounds, the
  overlap and the minimum distance, as Bevy's `CascadeShadowConfig` does after its builder; a
  config with no cascade or more than four, bounds that do not rise past the minimum distance, an
  overlap outside 0..1 or a negative minimum distance is refused, where the builder asserts.
- `cascadeOf` is `calculate_cascade`. The slice's eight corners go to light space; the diameter is
  the larger of the body and far-face diagonals, rounded up, so it holds whatever the view turns;
  the centre is snapped to whole texels so the shadow does not shimmer as the view moves. One
  difference was that Bevy keeps the box's near side at the slice and draws casters in front of it
  with depth clamping. Since 2026-12-05 void does the same on a device with `depth-clip-control`:
  sun casters draw with `RenderState.depthClamp` (WebGPU `primitive.unclippedDepth`: Metal
  `setDepthClipMode`, D3D12 `DepthClipEnable = FALSE`, Vulkan `depthClampEnable`, wgpu and JS where
  the adapter has it), and they are culled without the layer's near plane, as Bevy's
  `intersects_obb(.., false, true)` (`bevy_light/src/lib.rs:401-402`); a pipeline asking for the
  clamp on a device without the feature is refused by name. Without the feature (GLES3, WebGL2,
  or desktop GL older than 3.2) the box still reaches back to the nearest caster's light
  depth (`casterNear`). Desktop GL core carries the clamp as `GL_DEPTH_CLAMP`, toggled per pipeline
  when it changes (wgpu-hal `gles/queue.rs:1499-1506`); void advertises it on its core context,
  which needs GL 4.3, rather than querying `GL_ARB_depth_clamp` (`adapter.rs:504-507`), as the
  enum is core since 3.2. `depthClampGlCheck` (gate `depth-clamp-gl`, d87 GL core) goes red with
  the clamp forced off; GLES3 and WebGL2 leave it unadvertised. `tests/integration/cascadeClamp.ms` (gate3d stage `cascade-clamp`) reads
  back a caster above the first cascade's near side shadowing the ground on Metal and D3D12, with
  the clamp and on the reach-back path; its control, unclamped with the box at the slice, loses
  the shadow. Before the culling change the clamped run lost it too. `depthClampCheck` reads back
  a quad before the near plane and one past the far plane, drawn with the clamp and clipped
  without it. Vulkan's clamp is compiled and its key checks pass on d87; no Vulkan readback ran
  (`tests/capture/capture.c` does not link with `-d:voidVulkan`).
- `cascadesOf` starts cascade i at the previous far bound times (1 - overlap), the first at the
  minimum distance, as `build_directional_light_cascades` does; the receiver blends the two across
  that overlap (Bevy `shadows.wesl:134-262`).
- The door's `ArrayTarget` (`src/gpu/arrayTarget.ms`, `doorMakeArrayTargetImage`) is a depth
  array drawn one layer at a time, the CubeTarget idiom with layers for faces.

- The shadow block (`gpu3d.ms` `SHADOW_CASCADE_*`, `shader3d/sceneBlocks.ms` `ShadowParams`) carries four
  map matrices, the far bounds, the count, overlap, bias and opacity, and the view's forward axis
  with the map size; the spot's part follows. The receiver (`dirShadowAt`) takes the view depth
  along that axis, picks the first cascade whose far bound lies past it, fetches that layer and
  mixes in the next across the overlap; past the last bound it is lit, as Bevy's
  `fetch_directional_shadow` is. A block nobody wrote has count 0 and shades nothing.
- `DirShadowMap.setCascades` takes a config (null keeps one map fitted to the casters in view,
  Heaps' default); `drawShadows` draws each cascade into its layer with the casters re-culled to
  its box. The casters are collected and sorted once per map, and each layer keeps the entries
  inside its box in that order (`passList/collect.ms` `filterFrustumInto`), as Heaps culls once, saves
  the list and reloads it before each cascade (`CascadeShadowMap.hx:353-387`); the sort key
  reads only the item, so every layer draws in the order a per-layer sort gave. The spot's map is a one-layer array, so both maps bind as arrays and a frame that has
  only one of them substitutes it into the other's slot unchanged.
- One cascade with an unbounded far bound is today's sun map, so no program key bit is added.
- A sun with one cascade reads its matrix by a constant index, on a branch of its own (`dirShadowAt`), as
  Godot compiles a sun without splits apart (`scene.glsl:3041-3044` @e7cfa294): a matrix picked by a value
  costs Mali more than the products. UnderRealm's duel on a Seeker (Mali-G615), three rounds by turns,
  2026-12-23: the 3D pass 10.21 ms before, 9.55 after. The pictures of `dirShadow.ms` and `cascadeClamp.ms`
  are the same to the byte on Metal. A sun with more cascades keeps its cost.

Pinned by `cascadesCheck.ms` (the bounds, the refusals, the slice corners, each cascade holding
its slice, the texel size kept as the view turns and the centre on whole texels, the caster
depth), `cascadeShadowCheck.ms` (the cascade pick, the blend, the layer fetch in the GLSL) and
`spotShadowCheck.ms` (a packed two-cascade block read back by `dirShadowAt`). Not run yet: the
regenerated shaders and the goldens on the GPU.

### Cube shadows: point, rectangle and capsule lights, as built so far (2026-10-25)

Up to four point, rectangle or capsule lights of a frame cast the cube map, beside up to four
spots ("Several casters a map" below). The shape follows Heaps' `h3d.pass.CubeShadowMap`, which `PointShadowMap`, `RectangleShadowMap` and
`CapsuleShadowMap` all extend: six faces, each drawn by a square 90-degree camera from the
light's position (`Camera.setCubeMap`'s forward and up per face, +Y looking with up -Z and -Y
with up +Z), far the light's range, near the kind's: `PointLight.zNear` and `CapsuleLight.zNear`
0.02, `RectangleShadowMap`'s 0.01 (`cubeShadow.ms` `cubeShadowViews`). The receiver picks the
face by the largest axis of the light-to-receiver vector, which is the face a cube lookup selects
(Heaps samples its cube map, Bevy's `fetch_point_shadow` its cube array), finds its place on that
face as the cube lookup does (`cubeFaceUv`) and reads the stored depth (`shader3d/recordShadow.ms`
`cubeShadowAt`).

- The comparison is Heaps' for a cube, not the spot's: `CubeShadowMap.isUsingWorldDist` stores
  the distance to the light over the range and `ShadowSampling.compareDepth` tests
  `zMax - bias > depth * range`, the bias in world units. The map here holds the face's depth,
  so the lookup turns it back into the distance along the face's axis from the near and far
  planes the block carries (`SHADOW_CUBE_BASE`, `SHADOW_CUBE_RANGES`), takes it on to the receiver's ray, and
  compares both over the range. The bias is packed as is (`packCubes`). Comparing in stored depth
  with the bias scaled into it, as the spot does, swallowed every shadow on the GPU: with a near
  of 0.02 the depths of a caster 2 away and of a receiver 3 away differ by 0.003, under the 0.01
  bias.

- The faces are six layers of the door's `ArrayTarget`, the idiom cascades and the spot already
  use, not a depth cube. The lookup follows the six cameras' own right and up, so the cube-face
  orientation rules of each backend never enter; a cube would add a second target kind and a
  per-backend face table for the same result.
- The block (`gpu3d.ms` `SHADOW_CUBE_*`) carries each caster's position, near and far planes and
  normal bias, then the map's bias, opacity, size and filter; it follows the spot's part, and
  `carryShadows` copies it into the block of the first attached map. The map binds at view 12 and reads with the spot's sampler.
- The light block names the casters: `spotCasters` and `cubeCasters` hold each caster's record + 1
  (`LIGHT_SPOT_CASTERS`, `LIGHT_CUBE_CASTERS`, 0 for none), and a record's shadow is read only when
  its index is named (`recordShadowAt`). A per-record flag
  cannot carry it, because a rectangle record's shape slots are all taken. `collectLights`
  refuses a fifth caster of one map (`TooManyShadowedSpots`, `TooManyCubeCasters`), and the
  frame refuses a header naming no record of the right kind or a caster with no range past its
  near (`BadShadowSpot`, `BadCubeShadow`) and a caster with no attached map
  (`SpotShadowUnattached`, `CubeShadowUnattached`).
- A capsule's cube sits at its centre with far its range, as `CapsuleShadowMap` sets its camera;
  Heaps' wider `range + length` applies to its radial-distance shader, which this lookup does not
  use.

Pinned by `cubeShadowCheck.ms` (the six faces, the rectangle's and capsule's near planes, the
header and the refusals, a packed block read back by `cubeShadowAt` per face, the world-unit bias
around the receiver's distance, the named record of each kind, the carried block) and on the GPU
by `tests/integration/lightShadows.ms` (gate3d `light-shadows`).

#### Several casters a map (2026-12-24)

A map holds a layer a spot, or six layers a cube caster, and grows to the most casters a frame has
shown (`dirShadowMap/layers.ms` `fitted`). The k-th name of the light block is the caster of layer k, or of
the layers from 6k, as Bevy indexes its spot layers and its cube array by the light's own place
among the shadowed ones (`bevy_pbr/src/render/light.rs`, `shadows.wesl`).

`SHADOW_CASTERS_MAX` is four of each kind: every caster costs a pass, or six, over the casters it
sees, and a slot in the shadow block. Heaps' forward buffer shadows two spots, and two points, a
capsule and a rectangle, which is four cube casters (`LightBuffer.hx:14-18`). A scene past the limit
is refused by name; Bevy drops the shadow of the lights past its own limit instead, which leaves the
author with a light that silently stops casting.

A cube caster carries no matrices: six a caster would be 1536 bytes of the block for four, where its
position and planes give the same texel (`cubeShadowCheck.ms` compares the two at 200 directions).

### Spot cookies, as built (2026-10-26)

A spot light can carry a cookie: a texture its light passes through, as a slide in a projector.
`setLightCookie(scene, id, cookie)` puts it on the light, where Heaps keeps `SpotLight.cookie`
(`h3d/scene/pbr/SpotLight.hx:10,119-126`) and Bevy its `SpotLightTexture`; the scene holds the
texture's id, not the texture.

- The cookie is projected through the spot's own camera, the one its shadow draws with
  (`spotShadowView`): square, the full cone angle as its field of view, far at the range, as
  Heaps builds `lightProj` (`SpotLight.hx:19,41,48,89-94`). The map into the texture is Heaps'
  `screenToUv` (`renderer/lightChecks.ms` `cookieMapOf`) and is the same on every backend, because an
  uploaded image's first row is its top everywhere; the shadow's `mapMatrix` flips per backend,
  the cookie's does not.
- Inside the texture's window the cookie's `rgb * a` replaces the cone's angular falloff, and the
  distance window stays, as in `h3d/shader/pbr/Light.hx:147-162`. Outside it the light lights
  nothing: Heaps discards that light-pass fragment, the clustered loop adds no light for it
  (`shader3d/lightRecords.ms` `cookieAt`, `recordCookieAt`, in both the lit and the pbr loop).
- Billboards and particles do not read the cookie: Heaps applies it in its deferred light pass
  only, and its forward lighting, which lights what is drawn with alpha, evaluates a spot
  without it (`h3d/shader/pbr/DefaultForward.hx:194-211,303-311`).
- The window is a square pyramid, as Heaps' `spotLightPrim` (`SpotLight.hx:52-86`), so its
  corners lie outside the cone. The clusters take the cone around the pyramid, half angle
  `atan(sqrt(2) * tan(angle / 2))` (`clusterFrame.ms` `clusterLightsOf`), or a cluster in a corner
  would miss the light.
- The texture is read at level 0 (`textureSampleLevel`): the clustered loop runs in non-uniform
  control flow, where WGSL refuses a sample that takes its level from derivatives. A mipmapped
  cookie therefore reads its top level only, where Heaps' deferred pass would filter by distance.
- One spot per frame carries a cookie; `collectLights` refuses
  a second (`TooManyCookieSpots`) and a cookie on any other kind (`UncookableLight`). The light
  block's header names it as the casters are named: `LIGHT_COOKIE` holds its record + 1 and the
  texture id's store, index and generation as floats, exact below 2^24, so a larger id is refused
  (`CookieIdPastFloat`). The renderer writes the map (`LIGHT_COOKIE_MATRIX`) and refuses a header
  that names no spot (`BadCookieSpot`) or a released texture (`StaleCookie`).
- The texture binds at view 13 with sampler 6, in the clustered lights' group
  (`CLUSTER_SCENE_VIEWS`), so it never counts against a material's slots. With no cookie, or a
  cookie whose texture is not drawable yet, a 1x1 clear texel binds and the spot lights nothing
  there, as a material whose texture is not ready draws nothing. The worst program reads 14
  texture-sampler pairs, under WebGL2's floor of 16. The pixel-art preset refuses spots, cookie
  or not (`PixelArtError.ShapedLight`).

Pinned on the CPU by `spotCookieCheck.ms` (the header and its refusals, the cluster cone, the map
sending the axis to the centre and the edges to the border, the texture read per quadrant and
nothing outside it or behind the light, the named record only, the lit and pbr loops tinted by
the cookie and lighting a corner the plain cone does not, the renderer's refusals) and
`programKeyCheck.ms` (every core mesh program reading the light records reads the cookie, no
billboard or particle does), and on the GPU by `tests/integration/spotCookie.ms` (gate3d
`spot-cookie`: each quadrant of a 2x2 cookie lands on the ground where the CPU map places it,
the pyramid's corner past the cone is lit and the ground past the window is not; the cookieless
control is white and leaves the corner dark). Measured on D3D11 only; the web backends are not
run.

### Shadow filtering: PCF, as built so far (2026-10-25)

Every shadow map (sun, spot, cube) takes Heaps' `Shadows.samplingKind` and `pcfScale`
(`dirShadowMap.ms` `ShadowSamplingKind`, default `None` as in Heaps). `Pcf` follows
`h3d/shader/ShadowSampling.hx`: for the sun's cascades and the spot, 16 Poisson-disk taps turned
by the hash of the world position (`shadowPcf`, `shadowArrayPcf`); for the cube, the 20
`cubeShadowPcf` directions added to the light-to-receiver direction scaled by pcfScale / size,
each tap kept at the receiver's distance and read from the face it points into
(`shader3d/recordShadow.ms` `cubeShadowAt`, helpers in `shadowLookup.ms`). Each tap is compared as before
and the lit share averaged, so the opacity mix is unchanged.

- Heaps chooses the mode per shader (`@const SAMPLING_MODE`); here it is a number in each light's
  part of the shadow block (`SHADOW_CASCADE_FILTER`, `SHADOW_SPOT_FILTER`, `SHADOW_CUBE_FILTER`,
  0 for one texel), so the program keys and the generated headers do not double. The cost is
  one uniform branch per lookup.
- `pcfScale` is in texels; Heaps passes `pcfScale / texture.width` in uv, the same footprint.
- ESM is not offered: Heaps' ESM reads a blurred R16F map, and these maps are depth.
- Every light takes Bevy's `shadow_normal_bias` (`bevy_pbr` `shadows.wesl`
  `fetch_directional_shadow`, `fetch_point_shadow`, `fetch_spot_shadow`; the scale is
  `render/light.rs`'s):
  `DirShadowMap.normalBias`, in texels, moves the receiver along its geometric normal before the
  lookup, so a surface steep to the light stops reading its own texel. Heaps has no such bias,
  so the default is 0 and an unset map draws as before. As in Bevy the bias is times the root of
  two, the worst-case diagonal. The sun's texel is its cascade's, its world size read off the
  cascade matrix's scale (`cascadeShadow.ms` `cascadeReceiverOf`); the cube's is a 90-degree
  face's, 2 / size, times the receiver's distance to the light (`cubeShadowAt`); the spot's is
  2 / (size · its projection's y scale), Bevy's 2·tan(half angle) / size, times the distance to
  the spot, whose position rides beside the bias (`SHADOW_SPOT_NORMAL_BIAS`, `spotShadowAt`).
  The sun and the cube took one free slot each; the spot's part grew from 20 to 24 floats.
  Bevy's `shadow_depth_bias` is not taken; the depth bias stays Heaps'. Pinned on the CPU by
  `spotShadowCheck.ms` and `cubeShadowCheck.ms`, except the spot's packing, which runs inside
  its draw. On D3D11, `tests/integration/lightShadows.ms` with `VOID_LIGHT_SHADOW_NORMAL_BIAS=1`
  sets 50 texels on the spot and the cube map: the receiver rises about 0.85 toward the light,
  so the footprint's rim comes in from 0.75 to about 0.54. Ground at 0.6 and 0.65 turns lit
  (green 76 to about 175) while the ground under the light stays shadowed, for the spot, point,
  rectangle and capsule, with and without PCF; the unbiased run is the control. The sun's bias
  has no pixel check: a sun straight above a flat receiver moves it along its own ray.
- A cube's taps are compared at the receiver's distance against the face's perspective depth,
  where Heaps compares radial distances in a cube; how far the two differ on screen is not
  measured.

Pinned by `spotShadowCheck.ms` (an 8x8 split map: one texel without PCF, a soft edge with it,
whole far sides; the sun's packed scale) and `cubeShadowCheck.ms` (taps turned into other
faces average, the packed scale). Not run yet: the GPU and the goldens.

### Shadow filtering: Pcf5, hardware comparisons on the sun (2026-12-09)

`ShadowSamplingKind.Pcf5` on a sun map follows Godot 4.5's gl_compatibility `SHADOW_MODE_PCF_5`
(`drivers/gles3/shaders/scene.glsl:1192-1199`, chosen at SOFT_LOW quality,
`rasterizer_scene_gles3.cpp:3408-3411`): the receiver's point and four axial points `pcfScale`
texels away (Godot: one texel, `shadow_atlas_pixel_size`), each a bilinear hardware comparison
of 2x2 texels through a less-equal comparison sampler (`shader3d/sunShadow.ms` `cascadePcf5At`). Pcf
stays Heaps' 16 Poisson taps, compared in the shader.

- Why it costs: on m1m (Apple M1, Chrome WebGL2 on ANGLE/Metal, 4 samples, UnderRealm's table at
  rest), the Pcf lookup's cost follows its number of texel reads, not their footprint (16 taps
  on one texel cost the same as 16 spread ones); 5 comparisons are 5 reads of 2x2 texels.
- Why it is a program key (`ProgramKey.shadowPcf5`, feature `SHADOW_PCF5`) and not a number in
  the block as Pcf is: the binding changes type (a depth texture and a comparison sampler at
  view slot 4 and sampler slot 2), so every SHADOWED row in `programKeys.txt` has a Pcf5 twin
  (195 rows on 2026-12-20) and `drawnIn` picks it when the frame's sun samples with Pcf5.
  An `appMaterial` family that names a receiving row is built with that row's unshadowed and Pcf5
  siblings too (`appMaterialFamily.ms` `rowsDrawnFor`), since the frame picks among the three.
- Backends: every one binds comparison samplers, WebGPU and D3D12 since 2026-12-25.
  A spot or cube map with Pcf5 stops by name (`dirShadowMap/block.ms` `filterScaleOf`).
- Measured, game web build on m1m, `~/metascript/.scratch/lit-fill/rig/lfJob3.sh`, two
  interleaved rounds, frame = the probe's main-thread ms at rest, pass = median of the largest
  encoder per command buffer in an 8 s Metal System Trace, msc e3c1f01c8c6e, 2026-12-09: void
  main (tree 69b88d6383) 7.60 ms frame / 6.31 ms pass at 2x and 2.62 / 1.89 at 1x; the Pcf5 tree
  (825f84320b) with the game on Pcf 7.60 / 6.30 and 2.62 / 1.90; with the sun on Pcf5 5.80 / 4.50
  and 2.23 / 1.37. The picture against Godot's is not compared here.

- Phones: `DEFAULT_SUN_SHADOW_FILTER` is Pcf5 and `DEFAULT_LAMP_SHADOW_FILTER` is None on iOS and
  Android, Pcf elsewhere (`shadowSamplingKind.ms`), for a UI layer to apply where the author names
  no filter. Every Android build takes Pcf5 for the sun, Vulkan included, and the two-backend
  build's GLES fallback draws the same filter.
  Measured on a Seeker (Mali-G615 MC2), UnderRealm's duel, GLES release, 2670x1200, mean frame:
  Pcf 41.7 ms, None 34.7, Pcf5 32.0 (2026-12-17).

Pinned by `webgpuGlCheck.ms`, `webgpuMetalCheck.ms` and `webgpuVulkanCheck.ms` ("a comparison sampler reads a depth
texture lit, shadowed and half of each across a depth step"), `spotShadowCheck.ms` (the five
taps on an 8x8 split map: 0 and 1 off the edge, 0.5 on it, 0.8 and 0.2 half a texel to each
side, the step scaling with pcfScale, the opacity mix) and `shadowFlagsCheck.ms` (every
SHADOWED row has its twin; `drawnIn` and `receivedBy`); on the GPU by `tests/integration/dirShadow.ms`
with `VOID_DIR_SHADOW_PCF5=1` (gate3d `dir-shadow`), green on Metal and on GL core (llvmpipe, EGL).

### Clustered lights: how the clusters reach the shader (decided 2026-10-24, wired on the CPU)

The light assignment is Bevy's CPU clustering (`bevy_light/src/cluster/assign.rs`, the
Iterative Sphere Refinement of Persson's "Practical Clustered Shading"). How the shader reads the
result does not follow Bevy, because neither of Bevy's two paths fits sokol:

- Where storage buffers exist, Bevy binds three read-only storage buffers: the lights, each
  cluster's offset and count, and the index list (`bevy_pbr/src/cluster/mod.rs:39`). sokol has
  storage buffers only with `features.compute`, which means GL 4.3 or ES 3.1
  (`sokol_gfx.h:10505,10632`), so WebGL2 has none. Using that path natively would also need
  storage bindings in shady and a second shader variant per lit program.
- On WebGL2, Bevy falls back to 16 KB uniform buffers holding 204 lights and packed `uvec4`
  lists (`mod.rs:31-46`). sokol's GL backend applies a uniform block as plain `glUniform4fv`
  arrays, not UBOs (`sokol_gfx.h:12687-12716`), and WebGL2 guarantees only 224 fragment uniform
  vectors, so 16 KB does not fit.

Decided with void-manager: data textures on every backend. The light records go in an RGBA32F
texture. The per-cluster offset and count and, from the next row on, the index list go in one
RGBA32UI texture, shady's `Texture2dU32`: a texture each would take a physical material with every
map past the 16 a stage may read. Each is rewritten once a frame and read with `textureLoad`, the idiom the shadow
lookups already use. This gives one shader for D3D11, Metal, GL, WebGPU and WebGL2. Filament
keeps its froxel records in a texture on GL; that is prior art cited from memory, since no
Filament checkout is read here. A texel fetch costs more than a buffer load. The `many_lights`
bench against Bevy measures that cost, and a real gap there reopens the storage path.

Built so far on the CPU (2026-10-24): `clusters.ms` assigns the lights, `clusterTextures.ms` lays
the assignment out as that RGBA32UI texture and packs the uniforms, and `clusterLookup.ms` is
the fragment's side, Bevy's `fragment_cluster_index` and `view_z_to_z_slice`
(`bevy_pbr/src/render/clustered_forward.wgsl`). The fragment coordinate counts from the top-left,
as the tile rows do; whether GL's `gl_FragCoord`, which counts bottom-up, needs a flip there is
measured when the lit program reads it. Texel arithmetic is unsigned, because shady refuses int32 `/` and `%`.
`clusterLookupCheck.ms` holds the lookup to the clusters' own tiling and finds each light through
both textures at its centre.

Wired on the CPU (2026-10-24), shaders not regenerated, nothing run on a GPU yet:

- `collectLights` writes a 28-float header (ambient, the sun, then the cluster fields: grid,
  slice factors, the view's depth plane `(forward, -dot(forward, eye))` and the screen
  `(rows from bottom, height, record count, 0)`) followed by one 24-float record per positioned
  light, six texels: position and power, colour and range, then the four shape vectors. Every
  visible light is collected in scene order; the four point slots, the priority sort and
  `LightError.TooManyPointLights` of the `collectLights` note above are gone.
- `clusterFrame.ms` is the renderer's per-frame side: it counts the records, turns each into a
  `ClusterLight` (a spot by its cone, any other shape by the sphere that holds what it lights: its
  range for a point, plus the half length for a capsule and the centre-to-corner distance for a
  rectangle, because both light out to range from the nearest point of the shape; Heaps'
  `CapsuleLight.hx:89` bounds a capsule by `range + length`, and Bevy clusters only point and spot
  lights by `range`), assigns them to the
  view's clusters, writes the header's cluster fields and rewrites the three data images. A frame
  with no record lists one empty cluster and needs no view.
- The renderer takes the view with `setCameraView` and refuses a frame with records and no view
  (`ClusterViewUnset`), a view other than the camera block drawn (`ClusterViewStale`), and, in the
  presets, a view of another size than the target (`ClusterViewSize`).
- `litFs`, the textured, billboard and pixel-art programs loop over the fragment's cluster
  (`litClusterOf`, `litLightOf`, `litTexelOf` and their billboard twins); a shader helper takes no
  texture, so the reads sit in helpers that take the bindings.
- One place the assignment does not do what Bevy does: `cluster_space_clusterable_object_aabb`
  holds a light box's depth in front of the eye for every projection (`assign.rs:972-973`), for a
  reason its comment gives for perspective only, where the projection flips behind the eye. An
  orthographic projection is affine and its near plane may lie behind the eye: the campfire views
  sit at the scene's centre with `nearPlane: -50`. There the clamp drops each light from the
  slices behind the eye, which the shader still slices linearly from the near plane, and the
  first gate3d run lost the fire's light on the pillars facing the camera. `coveredRange` keeps
  the clamp for perspective and the box's own depth for orthographic; `clusterAssignCheck` holds a
  light around, behind and in front of the eye against the oracle with the near plane at -50.

Still to measure at the GPU slot: GL's bottom-up fragment rows (the `rows from bottom` flag), a
second write of the data images within one frame (they are remade rather than updated twice),
and the `many_lights` bench.

### Every mesh draw reads an instance row, as built (2026-10-24)

A mesh draw no longer takes its world matrix from a uniform. Every mesh layout carries a
per-instance stream in vertex slot 1: 16 floats, the world matrix's three rows (row-major 3x4) and
a straight RGBA colour that multiplies the vertex colour. A lone draw is a run of one row. This is
Bevy's `MeshUniform` (`bevy_pbr/src/render/mesh.rs:526`, `world_from_local: [Vec4; 3]`, read by
instance index in `mesh_functions.wesl:15`) and Bevy's sorted-phase batching, where each item
gets the range `index..index + 1` in the instance buffer and neighbours with equal batch data
merge their ranges (`bevy_render/src/batching/no_gpu_preprocessing.rs:97-98`,
`batching/mod.rs:200-240`). The row is a vertex stream rather than a storage buffer, because
WebGL2 has none (see the clustered lights above).

- `draw/rows.ms` stages the rows a draw needs and appends them to one per-frame row buffer
  (`appendRows`, `sg_append_buffer`), so a frame writes 64 B per drawn item and no uniform. A
  frame that outgrows the buffer moves to one twice as large.
- `drawPassList` and the shadow caster pass draw neighbours that differ only in their world
  matrices (`sameBatch`: same mesh, material and range, no skin, no instance run) as one
  instanced draw, in list order, so a blended list keeps its look. Only neighbours batch, so the
  opaque sort ends its keys with material, mesh and range, and the caster list is sorted by the
  same three before it draws (Bevy bins opaque and shadow items by mesh,
  `bevy_core_pipeline/src/core_3d/mod.rs:197-238`, `bevy_pbr/src/render/light.rs:2819-2851`).
  Blended lists keep their order.
- An `InstanceRun` binds a `VertexLayout.MeshInstances` stream in place of the staged rows; this
  is the particle mesh path (`PARTICLES-RENDER.md` A.2.1), now on every non-skinned mesh program
  rather than a separate program.
- The normal is the cofactor of the row's 3x3 (`skinNormal`), and a tangent's handedness flips
  with a mirroring row (`handednessOf`), the treatment skinned vertices already had.
- A skinned program declares the row and never reads it; its pose comes from the skin block.
  shady gates an input only by its own feature, so the row is not left out of the skinned layouts,
  and a skinned draw binds a row of one.

Removed with it: the program key's `instanced` bit (`occlusionUvB` moves to bit 18 and
`KEY_LIMIT` to 524288), `withInstanced`, the `InstancedLitTextured` layout and its 16
`programKeys.txt` rows, and the model block at uniform slot 4 (`ModelParams`,
`ModelTransformParams`, `MODEL_SLOT`). The M6, M8 and M28 notes above on that block describe what
was built then. Pinned by `drawCheck.ms` (every mesh layout reads a 16-float slot 1, a run's
stream is refused on a skinned or non-mesh program, `sameBatch`), `programKeyCheck.ms` (mesh
programs and their casters carry the row, bit 18) and `litShaderCheck.ms` (a translated, mirrored
row with a colour, and skinned vertices that ignore the row).

### Bevy comparison bench, scope (prepared 2026-10-24, void3d side first run 2026-10-26)

"Performance of Bevy" is measured, not argued: the same workload as a Bevy stress test, both
engines in release on this machine (Windows 11, Ryzen 9950X, RTX 5090; void3d on D3D11, Bevy on its
default wgpu backend), 1920x1080, no vsync, the frame time compared. The workloads are Bevy's
`examples/stress_tests` at `84e2d2cc5adaeff7547e44f434a0d0d7a20345b8`, built with
`--profile stress-test` (`Cargo.toml:5393-5396`: release, fat LTO, abort on panic).

| Order | Bevy test, default workload | void3d today | What a fair comparison needs first |
|---|---|---|---|
| 1 | `many_cubes --benchmark`: 1.6M cubes of one mesh and one white `StandardMaterial` on a sphere of radius 500, one directional light without shadows, the camera turning 0.15/60 rad a frame (`many_cubes.rs:61`, `:189-212`, `:355-361`, `:588-601`); also `--layout dense` (every cube in view, static camera) and `--no-indirect-drawing` | one draw per `DrawItem`, CPU frustum culling (M21, world-sphere culling) | the bench program, which opts into `setPresentMode(PresentMode.AutoNoVsync)` (`window.ms`) as `many_cubes` sets `PresentMode::AutoNoVsync` (`many_cubes.rs:135`); on D3D11 that presents at interval 0, with tearing where DXGI allows it. sokol has instancing, `base_instance` and storage buffers but no indirect draw, so `--no-indirect-drawing` is the like-for-like arm and the default arm is reported beside it |
| 2 | `transform_hierarchy <preset>`: windowless propagation; presets `large_tree` (non-uniform, depth 18, branch 8), `wide_tree`, `deep_tree`, `chain` (depth 2500), `update_leaves`, `update_shallow`, `humanoids_active` / `_inactive` / `_mixed` (4000 rigs of 68 nodes) (`transform_hierarchy.rs:29-156`) | `Scene3D` sync, CPU only | built: `tests/bench/benchHierarchy.ms` with `BENCH_HIERARCHY=<preset>`, group nodes moved with `setLocal` and synced with `syncWorld` each frame. Bevy's rng is unseeded and its step time-driven (`:293`, `:258-263`), so the trees match in shape and update probability, not node for node |
| 3 | `many_materials`: 10x10 cubes, one material each, every base colour rewritten each frame, a shadowed directional light with Bevy's default 4 cascades (`many_materials.rs:15`, `:71-74`, `:91-106`; `bevy_light/src/cascade.rs:142-156`) | material uniform writes, one shadow map; a material colour in every lit and pbr block (`gpu3d.ms` `MATERIAL_COLOR`, "Material colour, as built") | cascades, or Bevy run against one |
| 4 | `many_foxes`: 1000 skinned `Fox.glb`, cascaded shadows (`many_foxes.rs:27`, `:245-257`) | skinning, one shadow map; flat normals for `Fox.glb`'s primitive, which has no `NORMAL` ("glTF flat normals, as built"; the asset itself not loaded since) | cascades (absent: "Not built" of the shadow row) or Bevy run against one cascade |
| 5 | `many_morph_targets`: 1024 `MorphStressTest.gltf` with animated weights (`many_morph_targets.rs:116`) | morph deform in the vertex stage, as Bevy's `morph.wesl` ("One store for every morph"); the loader decodes the asset's `data:` URI buffer ("glTF buffer data: URIs, as built") and reads its occlusion map at `TEXCOORD_1` ("A second uv set for the occlusion map, as built"; the asset itself not loaded since) | whatever the load meets next |
| 6 | `many_lights`: 100k point lights of range 0.3 on a sphere of radius 50 (`many_lights.rs:50-82`) | clustered forward lighting over data textures, wired on the CPU ("Clustered lights") | the regenerated shaders and a GPU run |

Measured per arm: the median and p99 of the frame time over a fixed number of frames after a
warm-up, with the CPU-load bracket of `scripts/bench-ab.sh` and its NOISY and five-clean-pairs
rules. Both sides print bevy_diagnostic's line once a second, `frame_time: <ema>ms (avg <mean
of the last 120 frames>ms)`: Bevy through `LogDiagnosticsPlugin`, void3d's `tests/bench/benchCubes.ms`
by the same arithmetic, timing from frame start to frame start as Bevy's `Time` delta does. One
reader, `scripts/frameTime.sh <log> [warm]`, gives the median and maximum of the per-second
averages for either log. `benchCubes.ms` takes the layout, count and seconds from
`BENCH_CUBES_LAYOUT`, `BENCH_CUBES_COUNT` and `BENCH_CUBES_SECONDS`, builds the cubes as scene
nodes as Bevy spawns entities, and runs at Bevy's window: 1920x1080, scale 1, no vsync.
The picture is not the same one. A void3d scene is drawn with one sample, whatever `BENCH_*_SAMPLES` says: that is the
swapchain's count, and the swapchain takes a full-screen copy (`forwardRenderer/state.ms` `FORWARD_LAYOUT`). Bevy's
defaults are 4 samples, the TonyMcMapface tone map with dither and nine shadow comparisons a lookup against one here, so
a row below that beats Bevy says that void's frame is shorter and not that it does the same work sooner. "Beside Bevy
on Metal" below takes the three from Bevy's camera; `transform_hierarchy` draws nothing and is not touched by them.
One value differs: Bevy draws the cube's half size from a seeded rng in [0.25, 0.75]
(`many_cubes.rs:447-450`), and void3d uses 0.5 until a Bevy run gives the real one. Only `many_cubes` and `bevymark_3d` step by a fixed
1/60 (`--benchmark`); the others are time-driven, so their camera or animation phase differs
between arms and only a static view (`many_materials`, `many_foxes` with `--sync`) is compared frame
for frame.

Before the first run: the Bevy checkout is sparse (no `bevy_diagnostic`, no `assets`), so it needs
the full tree at the same commit and the three assets (`models/animated/Fox.glb`,
`models/animated/MorphStressTest.gltf`, `branding/icon.png`); a fat-LTO Bevy build and every bench
run are heavy jobs and take a void-manager slot. Step 1 is measuring void3d's `many_cubes` as it is,
since the batching milestone is sized by that gap.

**First run, void3d alone (2026-10-26).** `many_cubes` sphere layout at the default 1.6M cubes,
D3D11, interleaved 20 s runs on `5b903719` (before the instance row and the clusters) and
`f455eb30`: medians of the per-second averages 292.7, 317.5, 303.5, 314.1, 302.4 and 295.7 ms
before against 291.4, 272.6, 267.3, 267.3, 254.0 and 259.6 ms after, a median ratio of 0.87 over
six clean pairs (a seventh was NOISY). Batching cut the draws, yet the frame stays near 270 ms,
so per-item CPU work dominates at this count; per-flow timers on one frame are the next
measurement. Bevy has not been run here yet.

**Second run, the per-item worklist (2026-10-27).** The same layout and count, `24eee3f4`
against `b002410e`, which carries the per-item fixes (a mesh and material pair checked once per
run of items, no copy of each instance while the draw list is written, no world sync when no
setter moved a node, the LOD pick loop skipped when no item has a LOD, only the phases the
frame's materials draw in collected). Both arms were built by msc `c85d84fb8`, each with the
same type-only patch that `114a60cf` makes (the frame's items a writable `Span`), which that
msc needs to build either tree. Medians of the per-second averages, six interleaved pairs:
448.9, 463.6, 447.3, 462.1, 646.8 and 471.7 ms before against 121.8, 118.0, 119.4, 175.1, 120.4
and 124.4 ms after, a median ratio of 0.265. The box idled at 15-46% CPU, so no pair is clean
by the 25% rule; leaving out pairs 4 and 5, whose load reached 49% and 99%, keeps the ratio at
0.265. `24eee3f4` took 455 ms here against about 270 ms on 2026-10-26, and the machine, not the
compiler, moved: built by the msc of that run (`f2debffda`) and by `c85d84fb8`, interleaved
from the same tree, it took 484.2, 500.8 and 498.7 ms against 477.1, 468.3 and 458.8 ms.

**Third run, against Bevy (2026-11-03).** d87 (i7-8700K, Radeon RX Vega, Windows 11), each
window in the console session through `~/metascript/.gate-host/desk/desk.sh` under one quiet
window, three rounds of void3d, `many_cubes --benchmark` and `many_cubes --benchmark
--no-indirect-drawing`. void3d `65729234` (msc `a0f6f1be1e3`, D3D11); Bevy `84e2d2c` built with
`cargo build --release --example many_cubes` on `stable-x86_64-pc-windows-gnu` (cargo 1.99.1),
which logs 1600001 meshes, 116950 visible. Medians of the per-second averages: void3d 108.6,
111.1 and 110.5 ms; Bevy 23.8, 24.1 and 23.9 ms; Bevy without indirect drawing 23.8, 23.7 and
23.9 ms. void3d takes 4.6 times Bevy's frame, and Bevy's two arms tie, so indirect drawing is not
where the gap lies at this count. Bevy `2bddbdfd7` is not the comparable arm: its `many_cubes`
has no `instance_count` and spawns 160000 cubes (4.3-5.2 ms on the same box).

Where void3d's frame goes (`BENCH_CUBES_PHASES=1`, `de8d1825`, d87, msc `d4ff78eae73`): refresh
and collectLights under 0.001 ms, `prepareFrame` 110.7 ms, `drawToScreen` 0.018 ms, `commit`
0.001 ms; the door counts 3 draws, 2 pipeline changes and 6.97 MB of buffer writes a frame. The
frame is CPU work before the first draw. A `sample` of the same bench on m1m (10 s, 1 sample MSAA)
splits `prepareFrame`'s 3727 main-thread samples into `collectVisible` 1951 (`intersectsBounds`
about 1700), `pickMeshLods` 1001 (741 of them in a destroy routine called at `renderer.ms:639`,
`const pick = items[i].lod`, for every item although no bench item has a LOD), `sortByMaterial`
865 (`ProgramKey.bits` 383) and `drawSceneLists` 973 (`stageListRows` 520). Skipping LOD-less
items before that line and keying each material once per sort measured no change on d87
(prepareFrame 106.3/107.4/107.9 ms before, 107.1/106.5/105.8 after). The emitted C of
`pickMeshLods` explains it: an item with no LOD costs a nil compare and empty destroys, so the
sample's "destroy" share at that line was a folded symbol, not work.

**Why the frame was slow: bytes, not arithmetic.** Sub-step timers (`src/void3d/frameSteps.ms`,
`BENCH_CUBES_PHASES=1`) on rtx, dummy backend, 1.6M cubes: of `prepareFrame`'s 53.5 ms, three
walks over every item (LOD pick 5.7, per-item checks 8.7, `collectVisible` 23.7) took 38 ms, and
sort, staging and draw over the ~117k visible items about 15 ms. A `DrawItem` is 184 B, so the
three walks read about 700 MB a frame. The door's buffer write (`appendRows`) is at most 4.6 ms
there, so the GPU layer under the door was never the gap. Bevy's sphere-first test computed per
frame from the item measured slower (`collectVisible` 24.8/23.0/23.9 → 27.7/25.6/24.8 ms) and was
dropped; it pays only over a compact column.

What followed Bevy instead (84e2d2c, read at the anchors named): the scene writes a 28 B cull row
per item when the slot is dirty (`src/void3d/itemCull.ms` `ItemCulls`; Bevy extracts only changed
entities, `bevy_pbr/src/render/mesh.rs:1952`), the renderer culls the row's world sphere first and
the box only on survivors (`bevy_camera/src/visibility/mod.rs:823-841`, `primitives.rs:252,269`),
checks each (mesh, material) pair once instead of each item, walks only the rows' LOD list, orders
the opaque list by retained bins whose members stay in item order (so the order equals
`sortByMaterial`'s; Bevy's bins, `bevy_render/src/render_phase/mod.rs:1063,1430`), and stages
instance rows kept per slot, cutting batches once. With `culls` null the renderer takes the old
per-item path, which the pins compare against (`itemCullCheck.ms`, `passListSortCheck.ms`).
Bevy's 24 ms arm is not a CPU-building path: `use_gpu_instance_buffer_builder` defaults on
(`bevy_pbr/src/lib.rs:148`) and `--no-indirect-drawing` selects `PreprocessingOnly`
(`bevy_core_pipeline/src/core_3d/mod.rs:521`), so a compute pass expands an 8 B work item per
visible entity into its mesh uniform; its cull runs on about 24 threads. void3d still does all
of it on one thread. Ceilings: bins and pairs only grow by distinct key, and the kept instance
rows cost 64 B per slot (about 100 MB at 1.6M items).

**Fourth run, against Bevy (2026-11-04).** d87 as the third run, one desk quiet window, three
rounds, void3d tree `5b02584371d0d053758d1478e5befddfdbbf1c2e` (msc `10a28a971`, D3D11),
`BENCH_CUBES_SECONDS=20`. Medians of the per-second averages (`scripts/frameTime.sh`): void3d
53.1, 53.0 and 52.7 ms; Bevy 23.9, 24.3 and 23.6 ms; Bevy without indirect drawing 24.1, 24.7 and
23.9 ms. void3d went from 4.6 to 2.2 times Bevy's frame. Open: void3d's per-second average climbs
in every round from about 47 ms after the warm-up to about 56-57 ms at 20 s (round 1: 47.3, 48.1,
... 56.5, 57.3), while Bevy's stays flat.

**The climb is the camera's turn, not growth.** Per-second sub-steps (`cubes.window` lines of
`BENCH_CUBES_PHASES=1`) on rtx, dummy backend, msc `1caa3622619`: the visible count stays
117091-117225 and bins (2), pairs (2) and the row buffer stay put, while the visible items'
index runs go from 26764 (36065 in a second run) to one run per item by about frame 330. The
camera starts looking down the Fibonacci spiral's pole, where visible items sit in contiguous
indices; turned, each visible item is alone among 1.6M, so every per-visible read (the box test,
`sortByBins`' bin, the staged world row) misses cache: collectVisible 13.9 → 23.0 ms, sort 1.6 →
3.4, stageCut 0.4 → 1.2, stageRows 2.1 → 3.7 over the first 10 s. `BENCH_CUBES_TURN=400`
starts the camera already turned and is slow from its first second (collectVisible 21.1-22.5,
stageRows 9.1-10.1 ms against 13.9 and 2.1 unturned). The box test now reads the row's kept
world (`keptWorld`) and its order instead of the 184 B item: collectVisible unturned 14.0, 14.2,
14.3 → 10.0, 10.2, 10.4 ms; turned 27.4, 28.2, 25.8 → 25.6, 23.0, 25.5 ms, within the host's
noise. What remains turned is one cache miss per sphere survivor and per staged row.

**Turned, per-visible work, and the resident path (2026-11-04).** A 16 B sphere column and each
visible item's bin carried next to its index (so `sortByBins` reads no row at random), plus no
per-item `sameBatch` recheck inside a batch already cut by bins: rtx, dummy, `BENCH_CUBES_TURN=400`,
six interleaved pairs, prepareFrame 39.5/41.0/29.7/30.0 → 28.3/28.6/23.5/23.5 ms (two loaded pairs
left out), sortByBins 3.5-5.5 → 0.47, drawLoop 2.8-4.3 → 0.01; the sphere column alone barely moved
collectVisible. The remaining staging (stageRows + appendRows, ~19 ms turned on a loaded rtx) is
what Bevy does not pay on its GPU path: its mesh input is retained and the vertex stage reads it by
index (`bevy_pbr/src/render/mesh_functions.wesl:15`). `src/void3d/residentRows.ms` keeps every
world row in a storage buffer uploaded only for changed slots, and `passList/draw.ms`
`cutBinnedIndices` cuts each visible list into a 4 B index stream; their CPU work on the turned
visible set measured 1.36/1.56/1.42 ms (a bench probe, not committed). The draw waits on two door
calls (a vertex-storage capability, a uint32 instance attribute):
`~/metascript/.inbox/void/2026-11-04-door-vertex-storage-and-uint-instance.md`. WebGL2 and GLES 3.0
keep the 64 B row path, which is also the pins' oracle.

**Fifth run, against Bevy on D3D12 (2026-11-12).** d87, one desk quiet window, three rounds of
the third run's driver (`C:\Users\Phong\desk\cubesab.ps1`, `BENCH_CUBES_SECONDS=20`, Bevy 35 s a
round). void3d tree `c046ab0a` (main `b5a0a693` merged: D3D12 default with its submit thread, the
Win32 client-size fix), msc `e21c6e7c3666`, `--release`; Bevy `84e2d2c`, the same `many_cubes.exe`
(SHA-256 `f0d51bf7…c7f2`). Medians of the per-second averages (`scripts/frameTime.sh`): void3d
33.2, 27.6 and 27.4 ms; Bevy 25.5, 25.7 and 26.8 ms; Bevy without indirect drawing 27.7, 25.8 and
24.0 ms. void3d went from 2.2 times Bevy's frame to about 1.07 times. Its framebuffer is now
1920x1080 as requested (`cubes.framebuffer`, the client was 1724x1080 before the size fix); Bevy's
window asks for 1920x1080 at scale factor 1 (`many_cubes.rs:136`), not measured. void3d's
per-second average still climbs with the camera's turn, 20 to 32 ms in the clean round 2, and
rounds 1 and 3 carry a 3-4 s stretch at 61-95 ms that round 2 does not. Three more void3d-only
rounds in a second quiet window, `BENCH_CUBES_PHASES=1`, did not show it: each second's frame
follows prepareFrame (18.2-18.9 ms at 3-4 s, 26.5-26.7 at 20 s), so the stretch was most likely
the box, not proved. The climb is the turn's cost on one thread: collectVisible 12.3-12.5 →
16.6-16.8 ms and stageRows 2.6 → 6.8-6.9 ms over the 20 s, sortByMaterial flat at 1.0, appendRows
flat at 0.55-0.6. What is left against Bevy is the CPU cull and staging, which Bevy runs on about
24 threads and its GPU preprocessing pass.

**Rows kept on the GPU (2026-11-21).** Bevy (`84e2d2cc5`) keeps each mesh's input in a GPU buffer
written only for changed entities, and per visible entity the CPU pushes one 8 B
`PreprocessWorkItem` (`bevy_render/src/batching/gpu_preprocessing.rs:786`, `:2244`); the vertex
stage reads by index (`bevy_pbr/src/render/mesh_functions.wesl`). void3d now does the same with
what the door already offered (storage bindings `969919c3`, a uint32 instance attribute
`2649e194`): `prepareFrame` uploads the changed cull rows to `ResidentRows`, and `drawPassList`
hands each batch a 4 B slot per instance to `Program.LitResident` (`shader3d/lit.ms` `litResidentVs`,
storage binding 14), whose rows in `programKeys.txt` are marked `VERTEX_STORAGE`: GLSL ES 3.0 has
no storage, so there they are absent and never drawn, and a key without such a row keeps the 64 B
rows. The slot index is not clamped in the shader: MSL has no buffer length without a sizes buffer
the host fills (`printMsl` refuses `ArrayLength`), so the CPU stops on a stream whose rows exceed
the kept buffer (`passList/draw.ms` `drawKeptList`). `tests/integration/keptRows.ms` reads back the
kept frames pixel for pixel against the staged frame on m1m (Metal), 36 against 576 buffer bytes
for nine cubes; its control, a moved cube, fails.

Measured on m1m, Metal, 1 sample, 1.6M sphere layout, `BENCH_CUBES_MATERIAL=lit`, three
interleaved pairs of 12 s, both arms built in one call by recompiler main `74ae464d8f4`'s msc
(`--release`; the installed `26f8f1c3374` crashes on every shader macro, compiler inbox
2026-11-20): the last per-second average 17.18 / 17.25 / 17.22 ms with staged rows against
11.39 / 11.30 / 11.55 ms kept; stageRows 4.34 → 0.21 ms, appendRows 0.16 → 0.01 ms, buffer bytes
a frame 7.18 MB → 0.45 MB. The PBR material draws kept on Metal since the backend sizes bind
groups by the device's 16 entries (`d3773a31`); `VOID_KEPT_ROWS_PBR=1` runs `keptRows.ms` on the
PBR key, PASS on m1m with its control failing. Same host and layout, default PBR material, the
installed msc `45ec4b08095`, three interleaved pairs of 12 s, the staged arm built with
`residentOf` returning null: medians 18.67 / 19.28 / 19.12 ms staged against 16.67 / 16.67 /
16.09 ms kept, prepareFrame ~19.5 → ~11.6 ms, 7.63 MB → 0.45 MB a frame; collectVisible stays
~9 ms of it in both arms. Not measured: D3D12 against Bevy.

**The cull in one batch per pool thread (2026-11-22).** Bevy's `check_visibility_cpu_culling`
walks the entities with `par_iter_mut` (`bevy_camera/src/visibility/mod.rs:786`, `84e2d2cc5`),
one batch of `ceil(n / threads)` per compute thread (`bevy_ecs/src/batching.rs`
`calc_batch_size`), each into its own queue, drained after. `collectVisibleCulled` does the same
over the cull rows with `spawn`: `cullFanOut.cms` lends the rows, the trusted-mesh flags and a
per-material shadow-only flag to one task per batch, 16 batches per `availableParallelism()`
thread (`visibleRange.ms` `cullRange`), and places the batches' rows in batch order, so the lists equal
one walk's. A task reads only what the rows own (a `Span` of items cannot be lent: it does not
own its storage), so a row that needs its item is handed back as `-i - 1` and culled by the
caller. Emscripten and JS run the one range inline (`cullFanOut.wms`, `.ms`). Pinned by
`itemCullCheck`'s per-item oracle, red (3 of 528) when the batches are placed in reverse.
Measured on m1m (Metal, 8 cores), PBR, 1.6M sphere layout, three interleaved pairs of 12 s on
`45ec4b08095`: collectVisible 8.75 / 8.79 / 8.78 → 4.04 / 4.03 / 4.25 ms, frame medians 16.18 /
16.59 / 16.56 → 13.19 / 13.17 / 13.83 ms. Four of m1m's cores are efficiency cores, and equal
batches wait on the slowest. flowCubes times `collectVisible`, the walk without cull rows, so it
does not see the change.

**Kept rows on D3D12 (2026-12-05).** `keptRows.ms` read back on d87: the D3D12 backend viewed
every storage buffer as a raw `R32_TYPELESS` buffer while `printHlsl` declares it
`StructuredBuffer<T>`, so each structured load had stride 0 and every instance read row 0. The
view is now `DXGI_FORMAT_UNKNOWN` with `StructureByteStride` set to the element's std430 size and
`FirstElement = offset / stride` (an offset off the element size stops by name). keptRows and its
PBR variant pass on d87 with their controls failing.

**Sixth run, against Bevy on d87 (2026-11-22).** Kept rows and the batched cull, tree `3a773ba5`
less the camera fix (`bd97bb14` plus the Interactive lane), msc `746ddd7bf0c` built on d87,
`--release`, D3D12, the fifth run's driver and Bevy binary, one quiet window, three rounds:
medians of the per-second averages void3d 9.69, 7.95 and 7.87 ms; Bevy 22.73 and 21.87 ms (its
third round stopped on `DeviceLost`); Bevy without indirect drawing 21.88, 22.10 and 21.79 ms.
A void3d-only round with `BENCH_CUBES_PHASES=1` read `cubes.framebuffer 1920x1080 requested
1920x1080`, about 117,200 visible cubes a frame, prepareFrame 8.6-10.5 ms of which
collectVisible 6.0-7.5 ms on 12 threads (12.3-16.8 on one in the fifth run), sortByMaterial
1.1 ms, stageRows 0.29 ms. The frame follows prepareFrame, so it is still the CPU's. Not checked
in this run: the picture (the screenshot was taken before the job started), Bevy's backend.

**Bins kept across frames: not built (2026-12-04).** rtx, quiet, 16 cores, dummy backend,
`--release`, msc `0edda49e39f`, 1.6M cubes, three rounds each turned (`BENCH_CUBES_TURN=400`) and
unturned: the opaque sort (`sortByBins`, timed as `sortByMaterial`) read 0.449-0.453 ms in every
round, collectVisible 1.86-1.90 unturned and 2.72-2.87 turned. Bevy's retained bins
(`bevy_render/src/render_phase/mod.rs:179-197`, `:875-960` at `2bddbdfd7`) still visit every
visible entity each frame to validate its cached bin key, and its bins are unordered; void's cull
already writes each row's bin id once, and `sortByBins` (`passList.ms`) orders the bins and makes
one counting scatter over the visible rows. A retained set would trade that scatter for a
validate pass of the same length, so the kept bins were not built; the two attempts recorded
below are the shapes that remove the scatter, and both measured worse. The dummy backend runs one
frame unless `VOID_DUMMY_FRAMES` is set (`src/host/bridgeDummy.c`), and in these runs
prepareFrame read about 59 ms of which 56.7 ms belongs to no named step (`cubes.step other`).
That part is not renderer work: the bench keeps `items` in a module-level `Vec`, and because
msc cannot prove `prepareFrame` leaves that `Vec` alone (the card's repro reaches the copy through
one closure call), the emitted C deep-copies the whole `Vec`
into a temporary before each call and hands the callee a view of the copy (`DrawItem…ArrayCopy`
before `prepareFrame` in the emitted bench; 24-28 ms of a 33-40 ms prepareFrame on Metal). Writes
the callee makes to the items land in the copy on C and not on JS. Compiler card
`~/metascript/.inbox/compiler/2026-11-25-a-span-whose-source-the-callee-grows-loses-the-write-on-c.md`
(second sighting); `src/examples/campfireScene/frame.ms` passes its module-level `sceneItems` the same
way. That copy went when `prepareFrame` took `items` by `ref`; the ones it made itself, before each call that read
the list, went on 2026-12-28 ("Beside Bevy on Metal" below).

**many_lights and many_foxes, void3d side alone (2026-11-30).** Both are ported as benches:
`tests/bench/benchLights.ms` (rows 6, `many_lights.rs:50-140`: 100k point lights of range 0.3 on
a Fibonacci sphere of radius 50 inside an inverted sphere, the camera turning 0.15 rad per
second of real frame time, so its view differs between arms) and `tests/bench/benchFoxes.ms`
(row 4, `many_foxes.rs:19-257`: 1000 `Fox.glb` in rings, clip Run, seek by index unless
`BENCH_FOXES_SYNC`, a sun with 4 cascades at 2048; `Fox.glb` is not committed and is read from
`BENCH_FOXES_GLB`). Bevy has photometric units and void3d does not: light power and ambient
carry the default exposure `2^-9.7 / 1.2` (`bevy_camera` `camera.rs:227`), which changes the
picture, not the cost. m1m, Metal, release, 1 sample, framebuffer 1800x1080 (the host gives
1800 for a 1920 request), msc `8c8e59c52f5`/`2146a812ad9`, three 12-s runs each with phases:
- benchLights: frame about 41 ms (EMA settled 41.2-45.7); collectLights 7.66-7.96 ms,
  prepareFrame 7.53-7.73 ms of which frameBlocks (cluster assignment and upload of 100k
  records) 7.03-7.26 ms; about 7,150 lights reach a cluster of the view; 2 draws. CPU about
  15.5 of 41 ms, so the frame is likely GPU bound; GPU time not measured.
- benchFoxes: CPU frame 9.79-9.97 ms = samplePose 1.72-1.79 + syncWorld 0.96-0.97 + skinSync
  3.16-3.23 + prepareFrame 3.55-3.58 (shadow cascades about 2.0 of it) + 0.32; 4,016 draws and
  12.3 MB of per-draw palette uniforms a frame; 1000 of 1000 foxes in view, 24 joints each. The
  frame read 16.6 ms because the Metal host did not honour AutoNoVsync then (fixed 2026-12-04, below).
Gaps the ports show: no `receiveShadows` on `GltfMaterialSetup` (benchFoxes rewrites each
fox material's program key to its shadowed form), no frame step for the skin sync or the
palette upload, the cluster assignment not kept for a light count, and the Metal host's present
mode. Not measured: 4x MSAA, D3D12, the Bevy arms (`cargo run --profile stress-test --example
many_lights` / `many_foxes -- --count 1000 [--sync]` at `2bddbdfd7`, both logging
`frame_time` once a second through `LogDiagnosticsPlugin`).

**transform_hierarchy against Bevy (2026-12-02).** rtx (Ryzen 9950X, 32 threads), one quiet window,
load 0-2%, three interleaved rounds of 20 s a preset, `scripts/frameTime.sh` with 3 warm-up lines;
void `tests/bench/benchHierarchy.ms` `--release`, msc `ef8b28e0fdf`; Bevy `2bddbdfd7`
`transform_hierarchy`, `--profile stress-test`, with two local edits: the default features without
`bevy_gilrs` (rtx lacks the libudev dev package; gamepads do not touch propagation) and
`WinitSettings` set to `UpdateMode::reactive(Duration::ZERO)` for both modes. Stock, the example has
no window, so `WinitSettings::game()` treats it as unfocused and paces it at 60 Hz
(`bevy_winit/src/winit_config.rs:18-21`): every preset, `chain` included, read 16.7 ms; and
`Continuous` never updates on Linux x11 without a window (`state.rs:691-700`). Medians, ms a frame:

| preset | void | Bevy |
|---|---|---|
| large_tree | 17.6-18.9 | 6.2-6.4 |
| wide_tree | 7.3-7.5 | 5.6-6.0 |
| deep_tree | 23.5-25.0 | 9.3 |
| chain | 0.062 | 0.54 |
| update_leaves | 4.4 | 5.5-5.7 |
| update_shallow | 5.2-5.5 | 3.8-3.9 |
| humanoids_active | 16.1-18.2 | 6.6-6.7 |
| humanoids_inactive | 0.022 | 0.56-0.75 |
| humanoids_mixed | 5.9-6.1 | 3.6-3.7 |

Bevy's frame carries its whole schedule (about 0.55 ms with nothing moving, `chain` and
`humanoids_inactive`); void's is `setLocal` on the moving nodes and `syncWorld`. void is behind on
the six presets with many moving nodes, by 1.3-2.9 times: Bevy propagates on every thread
(`bevy_transform/src/systems.rs:269-334`, roots in parallel, then a shared `WorkQueue` of
`CHUNK_SIZE` batches, skipping trees `mark_dirty_trees` (`:46`) left clean), and `syncWorld` walks on
one.

Propagating on the pool the way void lends work, measured worse and not kept (2026-12-03). The
reference's workers write each entity's `GlobalTransform` in place, disjoint entities on different
threads (`systems.rs:422-500`, `unsafe`). void's pool idiom is `cullFanOut`'s: a task reads lent,
read-only rows and returns its result, and the caller places it. Built that way (`syncWorld` placing
the changed roots and their first levels, `spawn`ing the subtrees below as row ranges that return
rows and world matrices, the caller writing them back in batch order), it agreed with a plain
recursive computation (`sceneSyncReferenceCheck`, red when a batch is dropped) and was slower on
every preset: rtx, quiet, 16 cores, three interleaved rounds, ms a frame one thread -> fanned out:
large_tree 15.4-15.7 -> 24.6-29.7, deep_tree 21.5-21.9 -> 29.7-32.0, humanoids_active 14.7-15.1 ->
25.1-26.5, humanoids_mixed 5.1 -> 16.7-16.8, wide_tree 6.9-7.1 -> 20.6-21.7, update_shallow 4.9-5.0
-> 15.3-15.6, update_leaves 3.9 -> 4.9, chain 0.062 -> 0.096. The write-back on one thread, the
per-frame vectors and the result copies cost more than the propagation they share out. The patch is
kept at `~/metascript/.scratch/void3d-m5-f4/fanOutPropagation.patch`. Matching the reference here
needs tasks that write disjoint rows of a shared table in place, which void's pool does not lend
today; until then the lever is the one-thread cost per node (`perf` cannot open the cycles event on
rtx; not measured yet).

One thread, the cost of a node (2026-12-03). A phase split on rtx put `syncWorld` at 81 / 97 / 80 /
34 ns a synced node on large / deep / humanoids_active / wide, of which `toMatrix`, `multiplyAffine`
and reading the children measured about 15 ns in isolation; `markItemDirty` cost nothing measurable.
The emitted C of the descent has no rc op, no copy of a node row and no allocation: the cost was
`composeTransform`, `Quat.toMatrix` and `multiplyAffine` called out of line across modules in a
`--release` build, each returning a 64-byte `Mat4` through memory. They are `@inline` now (LANG.md
"@inline": each calling module gets its own `static inline` copy). rtx, quiet, 16 cores, three
interleaved rounds, ms a frame before -> after: large_tree 15.4 -> 12.6, wide_tree 7.0 -> 5.5 (Bevy
5.6-6.0), deep_tree 21.3 -> 17.2, humanoids_active 14.7 -> 12.4, humanoids_mixed 5.0 -> 3.6,
update_shallow 5.2 -> 2.5, update_leaves 3.9 -> 3.2, chain 0.061 -> 0.037, humanoids_inactive 0.022
-> 0.015. `sceneSyncReferenceCheck` stays green. large_tree, deep_tree and humanoids_active are
still about twice Bevy's frame: about 56 ns a node against Bevy's about 24 in large_tree, which the
split puts in memory (a 170-byte node row with a heap `children` vector per node, against the
reference's per-component tables and its 48-byte `Affine3A` world).

Node layout (2026-12-03). A copy of the descent measured the layouts first (rtx, quiet, large_tree,
ratio to the row layout): a hot/cold split 0.59, parent/flags/local/world as parallel arrays 0.38,
children kept as a vector per node 0.39 (so children stay where they are), an affine 3x4 world 0.79,
breadth-first order 0.79. `Scene3D` now keeps `parents`, `flags`, `locals` and `worlds` beside
`nodes`, one slot per row, as the reference keeps each component in a column of its own; `Object3D`
keeps kind, layers, renderOrder, payload, name and children. rtx, quiet, 16 cores, three interleaved
rounds, ms a frame old -> new (Bevy): large_tree 12.2-12.5 -> 6.0-6.2 (6.2-6.4), wide_tree 5.5 ->
3.6 (5.6-6.0), deep_tree 17.2-17.5 -> 14.5 (9.3), humanoids_active 12.5-12.6 -> 11.0-11.1
(6.6-6.7), humanoids_mixed 3.6-3.7 -> 3.5-3.6 (3.6-3.7), update_leaves 3.2 -> 2.2 (5.5-5.7),
update_shallow 2.5 -> 2.3-2.5 (3.8-3.9), chain and humanoids_inactive unchanged. void is at or under
Bevy's frame on seven presets; deep_tree and humanoids_active stay about 1.6-1.7 times behind (closed by the descent order below). Full
index green against the known reds; the scene checks green on `--target=js -d:webgl2` too.
flowCubes' collectVisible did not move.

Descent order (2026-12-04). A phase split on rtx put `syncWorld` at 41 ns a synced node in
deep_tree against 17 in large_tree and about 15 for a chain that stays in cache, so deep_tree's
cost was memory. `descend` pushed a node's children first to last and so popped the last child
first: it walked the node columns backward through rows made parent first. It now pushes them last
to first, so the first child's subtree comes next and the columns are read forward, as `collect`
already did. `benchHierarchy` matches `transform_hierarchy.rs` in tree shape, moved set and update
filter, and neither side skips a descendant of a moved node on these presets. rtx, quiet window,
16 cores, msc `55a80831e16`, three interleaved rounds of three arms, medians ms a frame, old ->
new (Bevy): deep_tree 15.0-15.1 -> 4.7-4.8 (9.3), humanoids_active 11.2-11.3 -> 6.2-6.3 (6.6-6.7),
large_tree 6.2 -> 3.9 (6.2-6.4), humanoids_mixed 3.5-3.6 -> 3.1 (3.6-3.7), wide_tree 3.6 -> 3.5
(5.6-6.0), update_leaves 2.2 -> 2.1-2.2 (5.5-5.7), update_shallow 2.3-2.4 -> 2.3 (3.8-3.9), chain
and humanoids_inactive unchanged. void's frame is at or under Bevy's on all nine presets, on one
thread against Bevy's propagation on every thread. The third arm, placing all of a parent's
children before pushing only those with children, read deep_tree 6.7-6.8, humanoids_active
7.6-7.9 and large_tree 6.0, so the order is the change.

**many_lights and many_foxes against Bevy on d87 (2026-12-04).** d87 (i7-8700K, Radeon RX Vega), one desk quiet window, three interleaved rounds of 20 s, `scripts/frameTime.sh` with 3 warm-up lines; void `benchLights.ms` / `benchFoxes.ms` `--release` at `4ea04bd3`, msc `fda8720ede2`, D3D12, framebuffer 1920x1080 requested 1920x1080; Bevy `2bddbdfd7` `many_lights` and `many_foxes --count 1000`, `--profile stress-test` built with `--offline` on `stable-x86_64-pc-windows-gnu` (adapter log: Vulkan; its framebuffer not logged). Medians of the per-second averages: many_lights void 5.02, 5.00, 5.22 ms against Bevy 24.29, 24.75, 24.22; many_foxes void 16.38, 15.92, 16.00 ms against Bevy 5.24, 5.22, 5.27. void3d is about 4.8 times faster on 100k lights and about 3.1 times slower on 1000 foxes. A void-only phase run: lights is GPU bound (GPU 5.89 ms, 5.67 in the target pass; prepareFrame 1.63 ms of which frameBlocks 1.42); foxes is CPU bound (cpuFrame 14.0 of about 15.8 ms: samplePose 2.21, syncWorld 0.91, skinSync 3.86, refreshRest 0.65, prepareFrame 6.21 of which drawLoop 1.29 and 3.78 ms in no named step; 4,039 draws and 12.4 MB of palette uniforms a frame). The bench's module-level `items` (1001) is deep-copied before `prepareFrame` too (`DrawItem…ArrayCopy` in the emitted C, compiler card 2026-11-25), but at the 18-35 ns an item benchCubes paid that is about 0.04 ms, so the unnamed 3.78 ms is something else, not traced yet. Not measured: Bevy's framebuffer and GPU/CPU split, the picture, `--sync`, foxes GPU time. Lights differ in unit (Bevy photometric exposure) and the camera's turn follows real time.

**many_foxes, where the CPU frame goes (2026-12-04).** rtx, dummy backend, `--release`, 1000
foxes, new frame steps (`BENCH_FOXES_PHASES=1`): cpuFrame 13.5 ms = samplePose 1.4 + syncWorld
0.4 + skinSync 2.8 + refreshRest 0.4 + prepareFrame 8.5, the same order as d87's. Of prepareFrame
the shadow pass is 5.7-6.0 ms, nearly all of it its caster draws (about 3,000 cascade draws at
about 2 us each; cascade setup 0.03, caster sort and cull 0.16), so d87's unnamed 3.78 ms is the
shadow casters. About half of a skinned draw is applying its 3,072 B palette block
(`draw/drawItem.ms` `applyUniforms` through `doorApplyUniformsOf`). The skin sync posed each joint
three times and rewrote 40 identity slots of every 64-slot palette; the reference poses each joint
once and writes only the skin's joints (`bevy_pbr/src/render/skin.rs` `extract_joints_for_skin`,
`add_skin`, at `2bddbdfd7`). It now does the same, the padding written once as identity when a
block is made (`skinPaletteCheck` red when a write touches a padding slot): skinSync 2.82 ->
2.08 ms, cpuFrame 13.53 -> 12.89 ms, three interleaved rounds on rtx outside a quiet window (they
agree within 0.1 ms). What is left of the gap to Bevy's 5.2 ms is the per-draw palette upload,
which the reference replaces by one joint buffer per frame bound at an offset ("One joint buffer
for every skin" below), and animation sampling and propagation on
one thread, which the reference runs with `par_iter_mut` (`bevy_animation/src/lib.rs:1029`;
compiler design card 2026-12-03). `syncBounds` (0.7 ms) has no counterpart at `2bddbdfd7` and stays for
its result ("A posed joint is stored once and bounded by its box" below).

**One joint buffer for every skin (2026-12-22).** `skinJoints.ms` keeps every bound skin's joints in
one storage buffer uploaded once a frame, each skin at a stable run, and an instance row names its
run's first joint, as `bevy_pbr/src/render/skin.rs` does (`SkinUniforms`, `SkinByteOffset`). So skins
of one mesh and material batch like rigid items (`alone`, `sameBatch`), in the shadow pass too. Every
skinned row of `programKeys.txt` has a `JOINT_STORAGE` twin (`skinJointsCheck` fails on a row without
one); `withStoredJoints` picks it when a frame resolves its programs. A palette block a draw stays
where the vertex stage has no storage (GLES 3.0, WebGL2; Bevy's `skins_use_uniform_buffers`) and for a
material of an `appMaterial` family, whose rows cannot need `VERTEX_STORAGE` (`rowStages`).
`tests/integration/skinJoints.ms` compares nine skinned cubes with nine rigid ones, pixels and draws, and
nine whose vertices a morph restores before the skin; it passes and both controls fail on Metal and
WebGL2 (2026-12-22).
benchFoxes, 1000 foxes, four cascades, dummy backend, `--release`, rtx under load (average 28-40, so
the times compare the arms and are not frame costs), three interleaved rounds, palettes -> joint
buffer: draws 4041 -> 11, uniform bytes 12.4 MB -> 6.7 KB, buffer bytes 0.33 -> 1.38 MB, shadowCasters
7.7-11.9 -> 1.3-1.4 ms, prepareFrame 12.0-18.4 -> 3.8-4.0, cpuFrame 19.2-27.5 -> 12.8-14.3. The palette
arm is the same tree with `storesJoints` answering false and no joint staging. The dummy backend hid a
cost: `alone` asks `hasFeature` for each item of each pass, and `GPUDevice.features()` asked the driver
every time, so on D3D12 the joint buffer drew the same scene in 171-207 ms against 14.2-16.2 for
palettes (d87, quiet window, medians of three interleaved rounds of 10 s). `features()` now answers from
the set cached at `requestDevice`, as `limits()` does (Dawn `Device.cpp:1928`, wgpu-core
`device/resource.rs:456`; `featureCheck`). d87, a later quiet window, three interleaved rounds of 8 s,
palettes -> joint buffer: 19.2, 19.5, 17.9 -> 11.4, 10.5, 11.2 ms a frame. One phase run of the joint
buffer: cpuFrame 11.8, of which prepareFrame 2.6, skinSync 4.2, samplePose 2.4, refreshRest 1.2,
syncWorld 1.1. Not measured since: Bevy (5.2 ms on 2026-12-04), Metal and Vulkan frame times.

**One store for every morph (2026-12-24).** A morph moves its vertices in the vertex stage, before the
skin, as `bevy_pbr/src/render/morph.wesl` and `mesh.wesl` do at `451aa55b1`: the weights, the offsets and
a descriptor a node are in storage (`morphStore.ms`), and the instance row names the descriptor, so nodes
of one mesh batch whatever their weights. The offsets are stored once, with the mesh
(`draw/meshTargets.ms`), in slabs no larger than a storage binding may be, as the reference's
`mesh/allocator.rs` keeps its own; a frame uploads the weights that changed. Every mesh row of
`programKeys.txt` has a `MORPHED` twin (`morphStoreCheck` fails on a row without one).
- *Where the CPU still deforms* (`scene/morphPath.ms` `storedTargets`): a device whose vertex stage reads
  fewer than four storage buffers (WebGL2, GLES 3.0), an app family, whose rows cannot need storage, a
  node whose instance rows the app writes, since the descriptor sits where their colour goes, and a range
  of a mesh without indices, whose first vertex HLSL leaves out of the vertex index. A node changes path
  when what decides it changes. The reference's own fallback, a 3D texture of offsets, is not ported.
- *Bounds are a cover*: the base box grown by each target's box of offsets times its weight. It holds
  every deformed vertex and costs targets, not vertices, but is wider than the deformed box. The
  reference culls by the base box, and on its bench's own asset that box misses the mesh in 975 of 1058
  frames.
- A pick deforms the one mesh it tests, as it does for a skin.
- An outline node of a morphed node follows its shape; the reference has none.

**A skin's pose is checked once and written once (2026-12-22).** `syncSkinPose` kept its worlds, joint
matrices and palette blocks twice, current and pending, tested both factors and the product of every
joint for finite numbers, and walked each joint's parents to the root every frame. The reference
multiplies and stores once (`bevy_pbr` `render/skin.rs` `extract_joints_for_skin` at `2bddbdfd7`). A
pose is now computed in one scratch array of the scene (`posedJoints`), checked whole, then written, so
a refused pose still publishes nothing; the product alone is tested, since a non-finite factor makes it
non-finite (`skinPaletteCheck`); the walk to the root runs again only when `structureRevision` moved,
as the light list's does; and the bounds test one sum a skin instead of each sphere. benchFoxes, 1000
foxes, dummy backend, rtx, instructions a frame from runs of 100 and 500 frames: 90.7M -> 79.6M, the
same within 0.1M in every round. Dropping the second copies did not move cache misses (0.20M a frame
in both arms), so the gain is the work removed. d87 (D3D12, quiet window, medians of three interleaved
rounds of 8 s), before -> after: 9.57, 9.47, 9.40 -> 8.20, 8.34, 9.15 ms a frame; the last round held one
second at 18.6. Bevy's 5.2 ms there is of 2026-12-04. `detach` did not raise
`structureRevision`, so a detached light stayed in the kept light list and lit; it raises it now
(`scene3dCheck`).

**A posed joint is stored once and bounded by its box (2026-12-22).** `poseLayers`, a probe that adds
one part of the pose at a time over 1000 skins of 24 joints, put the flat work at 0.55-0.63 ms and today's
at 1.9-2.5 (M3 Max, under load): the two spheres a joint with their stretch and float64 bounds took
0.5-0.7 ms, the palette block copied into the joint run 0.35-0.6, the finite test of each element 0.3-0.4.
Threads were the smaller lever: posing and bounding the same skins from flat arrays on eight threads took
0.27-0.31 ms against 0.41-0.45 on one (rtx). So a pose writes its joints straight into the joint run, as
the reference's `extract_joints_for_skin` does, and the palette block is built when a draw needs one
(WebGL2, app materials) into one block of the context. A joint's vertices are bounded by one box moved by
the absolute matrix (`bevy_mesh` `skinning.rs:190-300` at `451aa55b1`), which the old capsule held, so the
bounds are never wider: 4% narrower in the probe, and equal to a turned bar's own box
(`skinGeometryCheck`, red on the capsules). A matrix is tested by one float64 sum, and each skin is
bounded in the walk that poses it. The real `syncSceneSkinGeometry` on 1000 skins, before -> after, joint
rows identical: rtx 0.87-1.00 -> 0.37-0.52 ms, instructions of the run 7634M -> 4643M. benchFoxes, 1000
foxes, dummy backend, rtx, three interleaved rounds, with the slerp and the small cull below: cpuFrame
5.49, 5.12, 5.83 -> 3.83, 3.99, 4.46 ms (skinSync 1.56-1.85 -> 0.95-1.22, samplePose 1.38-1.46 ->
1.08-1.17, collectVisible 0.19-0.25 -> 0.03-0.04). `skinJoints` passes with its control failing on Metal
and on WebGL2, the palette path.

**The skins of one file share its bind mesh (2026-12-23).** `SkinGeometry.bind` copied the bind mesh three
times and its influences once for every character. A `SkinShape` now holds the bind mesh, the influences and the
joint boxes once: `addGltfAssets` makes it with the file's other assets (`GltfMeshBinding.skinShape`), and
`SkinGeometry.bindShape` binds a character to it. A pose holds the file's own `inverseBindMatrices`, as Bevy's
`SkinnedMesh` holds a handle (`bevy_mesh/src/skinning.rs:16-17` at `451aa55b1`). The posed vertices are made
at the first deform, which a pick or a morph asks for and a draw does not. A morphed character takes a shape of its
own at its first morph, since the morph writes the bind vertices. benchFoxes, 1000 foxes, dummy backend, rtx, two
runs each, before -> after: peak memory 701 -> 54 MB, the first frame 0.37-0.38 -> 0.10 s; instructions a frame
63.5M -> 62.8M. Its frame time was not separated from the host's noise there and is not measured on d87. A clip's
tracks are still copied by each `GltfPose`, 672 bytes a fox.

**A slerp uses the reference's polynomials (2026-12-22).** Void sampled a clip with Bevy's algorithm but
called `Math.acos` once and `Math.sin` three times a rotation, where glam's `slerp` uses DirectXMath's 7-
and 11-degree minimax polynomials (glam 0.30.10 `sse2/quat.rs:737-779`, `math.rs:3-33`). 24,000 slerps on
an M3 Max: 0.70 -> 0.17 ms, no component moved by more than 3.6e-7; `math3dCheck` holds it to the sines
at every degree of a half turn.

**A skin asks whether its joints were written, not whether they differ (2026-12-23).** A pose kept a copy of every
joint's world, 64 bytes each, to compare with. `syncWorld` now marks the pass that wrote a joint
(`Scene3D.worldChanges`, `NodeFlag.Joint`), as Bevy marks a `GlobalTransform` changed
(`bevy_transform/src/systems.rs:417` at `451aa55b1`), and the copy is gone. The mark is one line in `descend` on
purpose: comparing or calling a helper there made trees with no joints up to 30% slower. A clip that writes a node
the value it has is stopped in `setAnimatedLocal`, so a held pose costs no walk, skin or upload. The scratch of
`samplePose` is the scene's, no longer one a pose. d87, `transform_hierarchy`, the best of eight runs, main -> this:
large_tree 9.07 -> 8.94 ms, humanoids_active 11.67 -> 11.69.

**A clip's tracks share one place among their keys (2026-12-23).** `spanAt` finds where a time falls among a
track's keys, the search and the division, and `sampleIn` samples a curve there; `GltfPose` asks once for the
tracks whose times are equal (`trackTimes`, compared at `bind`). Fox.glb's Run has 21 tracks on one input
accessor of 25 keys. Bevy searches per curve (`bevy_math` `curve/cores.rs:675-694` at `2bddbdfd7`); the result is the
same. 1000 foxes at their own seeks, `--release`, rtx, three runs, sums equal: 0.88, 0.80, 0.80 ms with the search
alone shared -> 0.34, 0.34, 0.33 with the division shared too. A search a track had cost 1.4 times the first.

**A draw of its own material asks once (2026-12-22).** `benchMaterials` at 60 x 60 draws 3600 materials of one
program, and each was looked up in the program table about eight times a frame, asked which shader language the
build has through a freshly built table of strings, and had its unchanged storage bindings set again. Bevy keeps
the specialized pipeline per entity until its mesh or material changes (`bevy_pbr/src/material.rs:895-939` at
`451aa55b1`). `programRow` now keeps its last answer, `buildTarget` is worked out once,
`doorApplyStorageBindings` returns when the bound buffers, offsets and sizes are the same
(`doorVertexStorageCheck` counts the calls and reads the rows back on Metal), and a frame program is looked up
before its feature list is built. Dummy backend, `--release`, rtx, two runs alike: 126.2M -> 81.7M user
instructions a frame; many_foxes, whose 11 draws share one material, 65.2M -> 64.7M. `programRow`'s kept answer
is the main thread's. What is left there is mostly the draw call's own checks and copies of `DrawItem`.

**A small scene is culled in one walk (2026-12-22).** The batched cull split any number of rows into 16
batches a thread, so 1000 rows became 200 tasks of five rows. `cullFanOut.cms` now has the reference's
`min_batch_size` (`bevy_ecs/src/batching.rs:55` at `2bddbdfd7`), 4096 rows, and calls no task for fewer.
`cullBatch`, medians of 60 on an M3 Max under heavy load (14 threads, two runs), one walk / split as before
/ 4096 a batch: 1000 rows 0.03 / 1.8-2.0 / 0.03 ms, 16,000 rows 0.57 / 2.2-3.0 / 0.43-1.37, 64,000 rows
2.0-2.3 / 3.7 / 1.2-1.3, 256,000 rows 8.1-9.2 / 4.7-5.6 / 3.1-3.3. rtx, 8 threads: 1000 rows 0.016 /
0.13-0.30 / 0.018 ms, 16,000 rows 0.28 / 0.15-0.30 / 0.09, 256,000 rows 5.0 / 0.95-1.04 / 1.11. `itemCullCheck` holds 1000 rows to one
walk; its per-item oracle still crosses three batches at 9801 rows.

**A shadow layer stages the casters it draws (2026-12-22).** `drawCasters` staged the rows of every
caster and then drew the layer's culled list, so a layer that saw part of a batch stopped the program
("the list staged another number"), rigid casters included. Pinned by `shadowFlagsCheck` with a point
light between two equal boxes.

**many_lights: records only for listed lights (2026-12-02).** The reference assigns lights to
clusters with the same per-light sphere refinement and the same grid as `clusters.ms` (`bevy_light`
`cluster/assign.rs:546-700` at `2bddbdfd7`; `clusters.ms:606-675`), and writes GPU records only for
the lights its visibility found (`bevy_pbr` `render/light.rs:297-330`, `:830-919`, `cluster.rs:290-330`).
void built and uploaded all 100k records (9.6 MB a frame) for about 7,150 listed ones, so `assignFrame`
now keeps the records some cluster lists (`keepListedRecords`), renumbers the index lists and the
light block's caster and cookie ids, and the record texture holds the kept records only; pinned by
`clusterFrameCheck` against the full assignment. Measured on m1m (Metal, 1 sample, 1800x1080, msc
`ef8b28e0fdf`, three interleaved pairs of 12 s, load average 10-13): `frameBlocks` 2.35-2.46 ms in both
arms, `prepareFrame` 2.78-2.89 ms in both, `collectLights` 8.7-13.8 ms in both, about 260-280 frames per
run in either arm. So the frame on this host does not move: the cost was in `collectLights`,
which wrote all 100k lights each frame. `collectLights` and `collectLightsFor` now take the view
(optional; without it every light is collected as before) and write records only for the lights
whose range sphere meets its frustum, as the reference tests every light's sphere against the
frustum and extracts only the visible ones (`bevy_light` `cluster/assign.rs:541-556`, `bevy_pbr`
`render/light.rs:324,388`); a shadow caster outside the frustum gets no record and no map, as there.
A grown record writes every slot, so the JS build holds numbers where the C build holds zeros
(compiler card `2026-12-02-js-growing-a-scalar-vec-by-length-leaves-undefined-where-c-leaves-zero`).
m1m, three interleaved pairs, old arm from `23ecff15`: `collectLights` 12.3-12.5 ms (one pair 4.8)
-> 2.4-2.8 ms, `prepareFrame` 2.6 -> 1.3-1.5 ms, `frameBlocks` 2.2 -> 1.2 ms; frames 298-300 in both
(vsync). Pinned by `collectVisibleLightsCheck` against the full collection (red with the rejection
removed or a visible light rejected; on JS, red without the zeroing: `value undefined not in range`).
Not
measured: the GPU. `BENCH_LIGHTS_GPU=1` reads the door's timer, and on Metal it reports a median of
130-155 ms a frame with both passes equal, longer than the 46 ms between frames, so the timer is not
read as GPU time here; the frame interval is vsync-quantized on this host (the Metal host ignores
AutoNoVsync). The upload saving belongs on d87.

**The Metal host honours AutoNoVsync (2026-12-04).** Nothing on macOS read `voidPresentMode()`:
the window's `CAMetalLayer` kept `displaySyncEnabled` on and the frames came from the display link.
The layer is now made with `displaySyncEnabled = voidPresentMode() != 1` (`bridgeEmbed.m`, and
`metalSurface.m` for the other views) and mode 1 drives frames from a zero-interval timer, as
wgpu-hal's Immediate mode turns display sync off (`metal/surface.rs:268-271`); sokol only turns
display sync off and keeps the display link. m1m, `benchCubes` 2000 cubes, 1 sample, mode 1:
13.61 / 13.69 -> 6.77 / 6.78 ms a frame. With it, the GPU timer reads below the frame interval:
`BENCH_LIGHTS_GPU=1` at 2000 lights 6.02 ms GPU in a 6.68 ms frame, and at 100k lights 24.4 ms GPU
in a 126.8 ms frame (on the local Mac, no remote Mac free). `sampleTimestamps` on m1m gives equal CPU
and GPU deltas, so its ticks are nanoseconds and the timer needs no calibration there; an M3-class
device was not checked. The 130-155 ms above was read under the display-synced host and did not
reproduce.

**Where the batched cull's time goes (2026-11-23).** The walk's 10 ms that `b69c3358` could not
place was the bench's view, not the merge. flowCubes' mesh was external with empty bounds, so no
cull row had a sphere, every kept entry came back as `-i - 1` and the caller culled it through
its item (`visibleIn`): `collectVisible`'s walk again. Given the bounds of benchCubes' cube, its
grid view kept no cube at all (walk 0.78 ms), so flowCubes now builds benchCubes' sphere layout
and camera from `tests/bench/cubesLayout.ms`. It keeps 117,097 rows, as benchCubes' frame does,
and its walk took 4.9 ms against benchCubes' collectVisible step at 4.3 ms on m1m. In that view
placing the rows takes 0.46 ms and the batches 4.4 ms: the spiral puts the rows a camera sees
next to each other, so one of eight batches held them while the other threads waited. Bevy
splits finer through `BatchingStrategy::batches_per_thread` (`bevy_ecs/src/batching.rs:78-106` at
`84e2d2c`, default 1). Swept with `-d:voidDummy --release`, three runs each, medians of 15
frames, msc `f73aad09e81` on m1m:

| batches per thread | 1 | 2 | 4 | 8 | 16 |
|---|---|---|---|---|---|
| m1m (8 threads) walk, ms | 4.79-4.83 | 3.44-3.46 | 2.56-2.57 | 2.18-2.25 | 2.10-2.16 |
| d87 (12 threads) walk, ms | 6.69-7.03 | 4.64-4.89 | 3.68-4.02 | 3.28-3.35 | 3.09-3.19 |

`cullFanOut.cms` takes 16. benchCubes on m1m (PBR, 1 sample, two 8-s runs): collectVisible
3.48-3.51 ms against 4.31 ms in one run with one batch a thread, prepareFrame 5.87-5.88 against
6.13 ms. Every flowCubes number before this change, `flow.collectVisible` included, timed the
empty-bounds view, where no box culls anything. Two changes measured worse in that view and were
reverted: writing each kept row's phase, layer, order and bin into per-phase arrays inside the
batch, and keeping each batch's `kept` storage across frames, as Bevy's `Local<Parallel<…>>`
queues persist. Not measured: benchCubes on d87 with 16 batches a thread.

## AUDIT: corpus, oracle, QC and architecture at `07bff24` + M8 delta `d5d6c3b`

The M1–M7 audit freezes tree `4db2a22e451bd783cdad6f58c0548cd9464cd335`.
M8 landed while the audit was running and is reviewed separately below at tree
`a85508e477a974d35b78e65cff2dfbb0cf104dfb`.

**Verdict: the architecture follows this document without growing a general engine.**
`scene/` keeps the retained `Object3D` tree small, puts meshes and lights in side tables,
and refreshes a flat `DrawItem` list only after structural change. `renderer.ms` consumes that
list rather than the scene and owns pass ordering, while generation-tagged GPU resources keep
context rebuild explicit. The explicit traversal stack, generation IDs and zero-growth steady
path are coherent with the tens-of-objects target; columnar storage would add machinery with
no measured benefit here.

**Evidence actually held.** After supplying the ignored gate prerequisites,
`sh scripts/gate3d.sh` was green with **620 tests**, **10 PENDING3D rows**, **30 oracle cases
agreeing with real Heaps and 3 declared divergences**, **28 byte-identical frame comparisons
across 7 configurations against 24 unique baselines**, zero frame-state growth over 300
frames, and a 2,371,960-byte arm64 library. The only final skip was the physical-device run.
The scene oracle also survives fault injection: reversing `local * parent` made 4 of its 16
cases fail.

### many_foxes and many_materials beside Bevy on D3D12 (2026-12-22)

d87 (Radeon RX Vega, driver 22.20.27, D3D12) in a quiet window, Bevy `2bddbdfd7` release and void `d695c0e18`
`--release`, 1920x1080, no vsync, 6 s of void and 12 s of Bevy a run, three interleaved rounds. Each number
is the median of a run's one-second averages after two warm-up seconds.

| Workload | void | Bevy |
|---|---|---|
| `many_materials`, 10 x 10 | 0.81, 0.64, 0.63 ms | 4.29, 3.26, 3.42 ms |
| `many_materials --grid-size 60` | 16.4, 10.3, 11.0 ms | 55.2, 44.4, 42.6 ms |
| `many_foxes`, 1000 | 6.20, 7.57, 8.16 ms | 5.21, 6.89, 7.02 ms |

many_foxes trails by 10 to 19% and the CPU holds it: its passes take 3.5 ms of the GPU, while the phase run gives
cpuFrame 7.68 ms, samplePose 2.16, skinSync 1.93, prepareFrame 1.47 and syncWorld 1.05. Bevy samples its clips on
every thread (`bevy_animation/src/lib.rs:1029-1041`), void on one. At 60 x 60 void is CPU bound too, 1.6 ms of GPU
under 11.0 ms of CPU for 7473 draws. A new executable's first run on Windows took up to 1200 ms a frame and is not
a measurement.

Later on 2026-12-23, the first window d87 held with no other job on it (until then `desk.sh --quiet` started beside
them, the rows above included): 8a04e719c, whose foxes share one bind mesh, 5.05, 5.07 and 5.11 ms; the same tree
before the shared mesh 5.36, 5.34 and 5.34; Bevy 4.61, 4.76 and 4.80. So many_foxes trails by 6 to 10%, and the shared
mesh is worth 5 to 6%. A run's seconds stay within 0.3 ms. The CPU still holds it: cpuFrame 5.23 ms, samplePose 1.78,
prepareFrame 1.23, skinSync 1.01 and syncWorld 0.87. The rows of `many_materials` were not taken again; their margin of
four to five times is past that noise.

On 28 December both are ahead, in a quiet window, three rounds turned about, void `20110285a` on D3D12, Bevy `2bddbdfd7`
(`many_foxes` with the scope's `stress-test` profile and an even camera, `many_materials` as it is, `--release`):
`many_foxes` 4.07, 4.02 and 4.09 ms against 4.65 and 4.60, Bevy's second round lost to a file the script read twice;
`many_materials --grid-size 60` 7.52, 7.57 and 7.52 ms against 38.29, 38.34 and 37.82. The foxes' 23 to 26 ms of the
27th were the card's, minutes before the machine stopped.

The same day in a second window, Bevy `451aa55b1` on Vulkan with the `stress-test` profile and an even camera:
`many_lights`, 100 000, 4.81, 4.80 and 4.75 ms against 7.26, 7.22 and 7.18; `many_morph_targets`, 1024, 1.24, 1.20 and
1.20 ms against 2.08, one round. The GPU's watchdog reset the card three times in that window, and Bevy's other two
rounds of the morphs stood at a second a frame. The last round of both came after the last reset.

The cubes on 2 January 2027, the same way, void `ed9947d82` (msc 7f6d99d6ae9), 160 000 of them, and no reset of the card:

| `many_cubes` of | void | Bevy |
|---|---|---|
| one mesh | 0.70, 0.66, 0.69 ms | 3.27, 3.27, 3.23 ms |
| 1000 meshes | 1.61, 1.68, 1.70 ms | 3.29, 3.23, 3.24 ms |
| 10 000 meshes | 6.93, 6.87, 6.95 ms | 3.22, 3.23, 3.26 ms |

Bevy draws many meshes in one multi-draw, so its frame does not grow with them; a mesh more costs void a draw, under
a microsecond here. Read off the two ends, the frames meet at about 3000 different meshes in view.

### Beside Bevy on Metal (2026-12-27)

m1m (Apple M1 Pro, 1800x1080 of the 1920x1080 both ask for, no vsync) in a quiet window, three rounds turned about,
each number the median of a round's one-second averages after two warm-up seconds. void tree `d75c986878d6` `--release`,
msc `3bcf65dc6b6`; Bevy with the scope's `stress-test` profile, its camera without what void does not draw (4x MSAA,
the tone map, the dither, the nine-tap shadow filter). Bevy's own picture, one round, cost it 0.0 to 0.5 ms more.

| Workload | void | Bevy | Bevy's commit |
|---|---|---|---|
| one cube, what the display takes | 3.40, 3.42, 3.41 ms | 5.66, 3.51, 3.57 ms | `2bddbdfd7` |
| `many_cubes`, 160 000, on 28 December | 3.56, 3.81, 3.69 ms | 3.72, 3.64, 3.68 ms | `451aa55b1` |
| the same of 1000 meshes | 3.64, 3.65, 3.66 ms | 3.65, 3.69, 3.75 ms | `451aa55b1` |
| the same of 10 000 meshes | 6.12, 6.35, 6.34 ms | 3.99, 4.01, 4.04 ms | `451aa55b1` |
| `many_lights`, 100 000 | 10.55, 10.55, 10.56 ms | 17.82, 17.84, 17.73 ms | `451aa55b1` |
| `many_materials --grid-size 60` | 5.46, 5.45, 5.46 ms | 77.79, 79.25, 78.10 ms | `2bddbdfd7` |
| `many_foxes`, 1000, on 28 December | 3.60, 3.69, 3.57 ms | 4.05, 4.38, 4.39 ms | `2bddbdfd7` |
| `many_morph_targets`, 1024 | 3.70, 3.67, 3.69 ms | 3.59, 3.61, 3.61 ms | `451aa55b1` |

**The cubes are level since the frame reads its list in place.** On 27 December they took 17.35 to 17.42 ms at one mesh.
Each pass took the items as a `Readonly<Span<DrawItem>>` under a call that also runs a function value (a shader source, a
hook), which might write the list, so msc lent it a copy of the whole list, about 19 ns an item. The passes take
`Borrow<Vec<DrawItem>>` now, which reads the live list and refuses a write; `ref Readonly<Vec<…>>` cannot be handed on a
second time. The same tree with and without the change, turned about on m1m at load 17 to 34: 18.2 and 33.0 ms before, 3.9
and 4.1 after, and at 1.6 million cubes 311.8 and 11.8. The rows above are tree `a7d53d35b216`, msc `9b74032e7bb`, in a window
of its own whose load read 17 to 24; Bevy reads there what it read on the 27th. `tools/allocation3d.ms` fails when a
copy of the list comes back. An element held in a `Borrow` local across a function value is not safe
(`~/metascript/.inbox/compiler/2026-12-24-a-view-local-held-across-a-callback-the-body-did-not-write-reads-freed-memory.md`):
index the list again after the call.

**In a browser a draw costs more, and Bevy has no fewer of them (2026-12-30).** `benchCubes` for the web on m1m, headless
Chrome without a frame limit, 160 000 cubes at 960x540, void `00fdc4d6a`, two rounds: 1.28 ms at one mesh, 2.8 to 2.9 at
1000 and 14.0 at 10 000 on WebGPU; 1.6, 3.2 and 27.6 on WebGL2. Bevy puts many meshes in one multi-draw only where the
device has immediates (`gpu_preprocessing.rs:1563`), which no browser gives wgpu, so there it draws mesh by mesh as void
does; its web build was not timed. Setting an attribute's divisor only when it changes, as Heaps does, takes 7 GL calls off
each draw and no measured time off the frame, because the browser's GPU process sets the pace.

**A draw for each mesh** costs nothing the display shows at 1000 meshes and 2.1 to 2.3 ms against Bevy at 10 000 (7862 draws),
where Bevy sends one multi-draw over shared slabs (`bevy_render/src/slab_allocator.rs`). Not built: no app has asked
for thousands of different meshes in one view, and D3D12 and WebGPU, whose draws cost more, are not measured.

**many_foxes leads since its uploads keep their staging memory.** On 27 December it took 4.59, 4.56 and 4.57 ms against
Bevy's 4.08, 4.02 and 4.03, and one busy thread held it: void took 3.8 ms of CPU a frame over all its threads and
Bevy 12.3, which it spreads. Two changes took it under Bevy:

- The shadow and depth passes draw the batches `stageListRows` cut (`drawDepths`), where each list was compared three
  times over: 4.47 to 4.62 ms before, 4.31 to 4.38 after.
- The joint rows, 1.5 MB a frame, go through a staging page kept from frame to frame (GPU.md "Metal"), where each write
  made a buffer: 4.48 to 4.62 ms before, 3.56 to 3.92 after, turned about on m1m at load 19 to 26. Our own steps account
  for 0.28 ms of it; where the rest stood was not measured. The device asked once a batch, in the same measurement, is 0.04.

The row above is void `d5f1a9332` on `35669642c`, msc `61a12c89de8`, in a window of its own at load 11 to 20 against 5 to 9 on the 27th, which is
why Bevy reads higher: void at that load is still under Bevy's quieter rounds. In the same window lights, materials and
morphs kept their places. The floor of the display is 3.4 ms, so how far void leads is not shown. The foxes' share still on one
thread waits for tasks that write disjoint rows in place ("Propagating on the pool" above). Tried and no help: frames
that overlap (no `mtlTakeTurn`), and the drawable taken at the screen pass and not at the tick. The GPU time of an almost empty
frame says nothing: the clock falls, and one shadow pass reads 1.1 ms with one cube and 0.2 with 1000 foxes.

### M8 delta

The implementation keeps the intended subset narrow: one caller-owned buffer, float32
position/normal/color, uint16 indices, one primitive per mesh and node TRS. The post-delta
gate was green with **624 tests**, the same 28 frame comparisons and oracle result, and a
2,381,440-byte arm64 library.

That is not yet an end-to-end glTF corpus. The repository contains no `.gltf` or `.glb`
fixture, and `loadGltf` has no consumer outside its four hand-built unit tests. Nothing proves
the accepted subset against a real Hibernal Blender export, instantiates the decoded hierarchy
into `Scene`, uploads it, or renders it. Three fault probes also show the parser currently
accepts shapes the subset must refuse: primitive `mode: 1` (LINES) is decoded as triangles; an
accessor may read 36 bytes through a buffer view declaring `byteLength: 4`; and asset version
`"2bad"` is accepted as version 2. These are validation bugs, not future-format support.

The loader also imports `float32At` from `gpu3d.ms`; that pulls the whole sokol GPU bridge into
an otherwise CPU-only decoder. A standalone `msc test` of the loader failed to link on the
bridge's `sg_*` symbols, while the integrated suite hid the coupling by already linking sokol.
Keep the exact little-endian float conversion, but place it at the binary-loader boundary so
the glTF corpus remains headless.

**Findings, in closure order:**

1. **The visual corpus is not portable from a clean checkout.** The 24 baseline PPMs,
   `test2d.ms`, the D3D11 readback C/H files and the Android entry live under ignored
   `out/tmp`; the gate generates capture entries but not those prerequisites. A clean
   worktree therefore SKIPs every baseline rather than reproducing the pixel claim, and the
   gate is allowed to finish green with skipped stages. `docs/baselines3d.sha256` authenticates
   copies somebody already has; it does not make them available. Put the baselines and harness
   in a reproducible artifact or tracked corpus, and make their absence fail the default gate.
   **Closed after M11 (`293f115`), with no image in the repository.** The committed
   `docs/baselines3d.sha256` is now the baseline set: the capture stage hashes each frame it
   renders and compares with the manifest, a frame with no hash fails, and `GATE_ADOPT=1`
   records a missing hash. The readback harness is tracked in `tests/capture3d/`, and the
   test and arm64 entries are generated by `prepare`. A fresh worktree, after `setup.sh` only,
   ran all ten configurations green, 40 frames against 32 hashes. Controls: one altered
   hash reddens the two configurations that use it, and one removed hash reddens its
   configuration and the `manifest` stage. The PPMs in `out/tmp/capture` are now only a
   local cache for measuring a difference. A hash is as machine-bound as the image was: it is
   a claim about D3D11 on this box.
2. **M8 currently accepts non-uniform glTF scale that the lit shader shades incorrectly.**
   `loadNode` preserves any three-component scale while `litVs` uses
   `mat3(model) * normal`; `math3d.normalMatrix` already exists, and `scene3d.cases` already
   carries a non-uniform-scale-under-rotated-parent case, but no GPU test or capture connects
   them. Upload the inverse-transpose normal matrix before scene integration, or reject
   non-uniform scale loudly at import. Silent acceptance is wrong.
3. **The void3d → void2d composition boundary bypasses the shared frame lifecycle.**
   `renderer.endFrame` calls `gpu3dCommit`, and `gpu3dCommit` calls `sg_commit` instead of
   `voidCommit`; the latter owns void2d's commit hook. Use one host-owned/shared commit and
   prove two consecutive mixed frames. This is the same existing mechanism the 2D audit names,
   not a second integration layer.
4. **The captures vary configuration, not scene content.** Seven runs of the campfire exercise
   palette, post-pass, depth source, rebuild and a moving parent, but they do not independently
   cover sort modes, material multiplicity, frustum/culling, mesh topology, or light-slot
   boundaries. The light block has a wiring control but no independent Heaps/numerical oracle.
   Also, only 3 of the 10 PENDING3D rows have behavioural oracle sentinels; the rest mostly
   prove that a comment or sentence still exists.
5. **Device confidence remains explicitly absent.** The gate built arm64 and the recorded
   GLES3 image came from an emulator without a baseline. Context loss, depth-texture sampling
   and the pixel/FMA claims still need the Seeker run.

The next QC order is therefore: fix M8 validation and close or reject non-uniform-scale
normals; add one real Blender-exported asset that decodes headless, enters `Scene`, and renders
through the existing capture; make the baseline corpus clean-checkout reproducible; unify
commit and add the mixed-surface capture; then add small discriminating scenes/oracles instead
of multiplying campfire configurations.

## Open questions

- **What a web page pays for the shader programs, linked at first pipeline since `322ef511`
  (measured 2026-12-07).** The web arms now ship each stage's IR and link, print and reflect a program at
  its first pipeline (`programIr.ms`). Campfire's JS bundle (same command, msc `7fd2d75948d`, void
  `90f5cc62`, m1m) is 7,603,515 B; the largest module is `src/void3d/programStages` at 1,999,097 B, the
  IR text of every stage, which every program can reach by name, as Bevy embeds every plugin's shader
  files; `programModules` is no longer among the eight largest. Not measured: the wasm bundle, the time
  of the first pipeline on JS. Before (2026-11-30): Campfire's JS bundle
  (`msc build src/examples/mainCampfireWeb.jms --target=js -d:webgpu`, msc `8c8e59c52f5`, m1m)
  was 17,788,817 B, of which `src/void3d/programModules` was 13,636,800 B: 4,420,820 B of WGSL
  (273 `TEXT_*` constants) and 9,184,966 B of descriptor functions, about 23 KB each, because the
  JS emit writes every `GPUShaderBinding` literal with all its fields; 158 of the 393 binding
  lists are distinct. Every program is reachable: `gpu3d.ms` `registerPrograms` runs at module
  init and `doorGpu/programs.ms` `doorRegisterPrograms` calls `source(i)` for each program to derive its
  masks, and `programModules.ms` `gpu3dShaderModule` reads every program from one data table (`src/shader/moduleTable.ms`).
  Campfire draws about five programs (pixelArtLit, pixelArtBillboardCutout,
  pixelArtParticleCutout, pixelArtPost, pixelArtBlit; read from the source, not instrumented),
  about 0.15 MB of the 13.6 MB. The references ship one source per shader and specialize at use:
  Heaps keeps a serialized hxsl AST per shader class (`hxsl/Macros.hx:400-420`), instantiates by
  constant bits (`hxsl/SharedShader.hx:73`) and prints GLSL at first use, on JS too
  (`h3d/impl/GlDriver.hx:308`, `:462-474`), with a precompiled cache only under `sys || nodejs`
  (`hxsl/CacheFile.hx:4`); Bevy embeds each plugin's shader files (`bevy_render/src/lib.rs:127-140`,
  `load_shader_library!`) and composes variants from `shader_defs` when a pipeline is
  specialized (`render_resource/pipeline_specializer.rs:21-45`, `pipeline_cache.rs:335-415`), both
  at 25f9a88f / 2bddbdfd7. Direction: on the web arms, ship the stage IR and link, print and
  reflect a program at its first pipeline (`src/shader/link.ms` `linkedProgram`,
  `descriptor.ms` `programSource`), with registration made lazy. Measured on a debug native
  build, linking and printing Campfire's five programs took about 0.1 s (pixelArtLit 49.5 +
  7.5 ms); the JS cost and the wasm bundle are not measured. Rejected: an app-declared list of
  program keys, which neither reference has; fetching WGSL as page assets, which needs that list
  or asynchronous pipelines.
- **The first-use cost on the web, measured and taken off the mounting frame (2026-12-20).**
  UnderRealm's duel mount on Chrome (release, 1440x900@2) spent 431 ms of a ~950 ms frame in
  `programModuleFor` (ur-online's CPU profile, ledger `~/metascript/.wt/traces/void-worker/web-program-first-draw.md`).
  Three steps followed. A material's binding masks come from a generated reflection table per web arm
  (`programModules/{wgsl,glsl300es}Reflection.ms`, `doorGpu/programs.ms` `doorRegisterReflectedPrograms`),
  as Godot's web export takes the layout from translation at load and compiles at first bind
  (`drivers/gles3/storage/material_storage.cpp:2259-2336`, `shader_gles3.h:182-213` @e7cfa29): frame
  ~950 -> ~650 ms, ~90 KB of table data per web build. A stage's IR text is parsed once per process
  (`descriptor.ms` `parsedStage`, Heaps `hxsl/SharedShader.hx:50-61` @25f9a88f): it saved little on a
  cold mount, which parses mostly distinct stages. A host prepares a hidden scene's programs before
  showing it with `forwardRenderer.ms` `precompileFrame`, within a per-frame budget, holding back a
  draw whose program is unbuilt (PlayCanvas `AppBase.precompile`, `src/framework/app-base.js:1260-1398`
  @e8346e7; Babylon's ready skip, `Meshes/mesh.pure.ts:4021-4035` @dafb8b0), and every holder shares
  one shader and pipeline cache per device (`pipeline.ms` `devicePipelines`; PlayCanvas
  `get-program-library.js:19-35`, Babylon `abstractEngine.pure.ts:722`), so the warm-up outlives the
  scene that ran it. Same-tree A/B, five pairs, WebGPU: longest frame after Play median 467 ms with the
  warm-up vs 1017 ms without, shader work in it 0-3 ms vs 74-178 ms; what is left is image decode.
  Bevy on wasm creates pipelines synchronously in the frame (`pipeline_cache.rs:1077-1090` @451aa55b1),
  so it backed none of these steps.
- **Per-attachment blend for MRT passes, answered at M32.** The pixel-art preset draws
  translucent lists in a pass of their own over colour and depth (Heaps' fwd.Renderer), so no
  blend reaches its normal/depth attachment; a door mask was rejected because WebGL2 has none.
  Still open from it: `fragNormal` written with no attachment, and the depth store, neither
  run on Metal or WebGPU (M32 as built, "Open").
- **Depth for edge detection, answered for the code, open for the device.** In the vendored sokol (read at 6c3fa5ac, unchanged at 2e75443d) `SG_PIXELFORMAT_DEPTH` is `GL_DEPTH_COMPONENT32F` on GLES3, created as a real texture when single-sampled and marked sampleable but not filterable (`_sg_pixelformat_srmd`); a shader reads it with `texelFetch` through `@image_sample_type … unfilterable_float` and a `nonfiltering` sampler, which GLES 3.0 allows for sized depth formats with compare mode off. D3D11 uses `R32_TYPELESS` with an `R32_FLOAT` view. So the renderer takes it as a setting, `DepthSource.NormalAlpha` (default, the spike's 8-bit copy) or `DepthTexture`; GL stores (z + 1) / 2, which the post pass unpacks (`depthUnpack`). On D3D11 `DepthTexture` changes about 15% of the campfire's pixels: fog loses its 8-bit banding, and the normal-edge test (`|Δdepth| < depthThreshold`) flips on sloped stone faces, peak difference 85/255. The outline thresholds were tuned against 8-bit depth, so switching means retuning them. Which source ships is decided on the Seeker with RENDERER-BRIEF §10 Q4 (`RGB10_A2` vs `RGBA8` normals); M3 depends on neither.
- **One post pass or two, answered: one.** The palette quantizes the pixel the outline and fog just produced and reads no neighbor, so it runs at the end of the same fragment (`postFs`).
- **The pipeline key is complete value identity, answered by D1 (2026-09-30).** `src/gpu/pipeline.ms` `PipelineKey` holds the program and layout ids whole, the index type, `RenderState.bits` and `TargetLayout.formatBits` (a sample count now has twelve bits), compared by equality; the door registries grow and refuse only int32 id exhaustion. The limits left are sokol's pools, and a refused shader or pipeline stops by name. VOID2D.md "D1 as built" has the record; it claims no uint32 index or new MSAA support.
- **Instance data has no CPU-side owner, answered at M11 for the per-frame case.** A buffer rewritten every frame is a stream mesh: a `GpuMesh` in the same table, with a capacity and no CPU copy, remade empty by the same rebuild loop and refilled by its owner's next write (M11 as built). Static instance data (the campfire's grass) is still the caller's, kept and re-made by the example (M7 as built); an owner in void3d for it arrives with the first library feature that needs one.
- **How baked animation arrives from the exporter, open until T1 exists.** M9's `MeshFrameAnimation` takes any list of `MeshData` with one topology, and M8 decodes one mesh per node with morph targets refused. A Blender generator can bake as glTF morph targets with a weights channel, as one mesh per frame, or as node TRS channels. The first needs M8 to accept `targets` and a decoder for `animations`; the second needs only a naming convention, which belongs to Hibernal, not here. Decide with the first real export.
- **Device.** Nothing here has run on the Seeker or any other phone. The GLES3 path has run only on the Android emulator (`gles3-emulator-only`, `tests/device/README.md`): the campfire with its palette, the particles and the greyed ground. Not yet run on any GLES3 driver: a real context loss (`voidEmbedLoseContext`, simulated on D3D11 only), the depth-texture path, and the snap's remainder under GL's row order, which is tested for both row orders and seen on D3D11 only.

## Compiler notes

Hit while writing M1 to M12 and worked around in void. Entries marked **re-checked** were probed again on msc 0.2.55 (`~/.metascript/BUILD` `8cdd91c6`) on 2026-09-24; the rest were not.

- **A struct literal may leave fields out; they are zero, with no diagnostic.** `struct Point { x, y, z: int32 }` with `const p: Point = { x: 1, z: 3 }` builds and prints `1 0 3` (repro in `out/tmp/fieldRepro`). Removing `distance` from `OrthoCamera` therefore left every caller compiling while the field stayed in the struct, unread and zero; only a grep found it. The workaround is review, which is why the M4 camera's fields are all written at every literal.
- **An interface literal may leave a reference field out; it is null, with no diagnostic.** An `Owner` literal without its `store: Store` builds, and the first read through the field dies on a null member access (card `2026-10-03-interface-literal-omitted-reference-field.md`); a left-out `string` reads as `""`. Every void3d owner holds its context this way, so every owner literal writes `context` and `closed`.
- **`near` and `far` cannot be struct field names on Windows.** `windows.h` still defines them as empty macros, so `camera.near = 0.0` reaches clang as `camera. = 0.0`: `error: expected identifier`, reported at the `.ms` line with no hint of a macro, plus `warning: declaration does not declare anything` on the struct itself. Workaround: `nearPlane` / `farPlane`.
- **A struct literal in an operator's operand position is not typed by the operator**, and the checker lets it through. `const clip: Vec4 = { x: …, y: …, z: …, w: 1.0 } * inverseViewProj` passes type checking and fails in clang with `invalid operands to binary expression ('__anon4__xf__yf__zf__wn' and 'const Mat4…')`. The same literal in a typed local, then multiplied, is fine. The receiver position at least fails in the checker: `({ ...camera, farPlane: x }).resolve(…)` is `Property 'resolve' does not exist on type '__anon2__…'`. Workaround either way: a typed local.

- A second `` `*` `` overload on the same receiver type is invisible to importing modules: the C backend emits a raw `*` on two structs. In the defining module both overloads resolve. Workaround: one `` `*` `` per receiver (`Vec3 * Mat4`); scaling is `scaled()`.
- **A float literal in arithmetic with a `float32` widens the expression to `float64`**, and whether that is an error depends only on the position. Measured 2026-09-20 (`out/tmp/floatRepro`, card `~/metascript/.inbox/compiler/2026-09-20-float32-literal-widens.md`): `return a * 0.5;` from a `float32` function is `Return type mismatch … expected float32, got float64`; `{ a: a * 0.5 }` for a `float32` field is `Type 'float64' is not assignable to type 'float32' for field 'a'`; and `const doubled: float32 = a * 0.5;` builds and prints the right value, because the annotation coerces. Fixed in msc c85d84fb8 (`return a * 0.5` builds). Workaround, kept where it stands: a `float32` local for the constant, which `camera.ms`, `bounds.ms` (`boundingSphereRadius`) and `meshData.ms` (`addBox`) each carry.

- **A nested object-literal key inside `Result.ok({…})` makes the std function of that name reachable.** Hit while writing M11 (card `~/metascript/.inbox/compiler/2026-09-23-literal-key-reaches-std-function.md`, repro `out/tmp/mathTime/repro.ms`): `Result.ok({ random: { state: 3 } })` for `struct E { random: S; }` emits the body of std's `Math.random`, which calls `time()` through an `extern … from "time"` with no prototype, and clang refuses it (`call to undeclared function 'time'`). The same field named `round` emits `Math.round`'s body, which happens to compile; named `other`, the math module is not compiled at all. Fixed in msc c85d84fb8. `particles.ms` names the emitter's random state `sequence`.

- **Method-call syntax on a free function whose receiver is a `Ref` passes the checker and breaks in codegen.** Hit while writing M8 (card `~/metascript/.inbox/compiler/2026-09-22-method-call-free-function-ref-receiver.md`, repros `out/tmp/toplevelConcat/mini/repro9*`): `v.pick("k")` where `pick(v, key)` is a free function and `v: JsonValue` (a `Ref`) emits a call to an undefined `dollartmp_` helper that clang rejects; in the glTF-shaped file the same syntax produced five `internal: unresolved type (kind=48) reached codegen … proc <toplevel>` with no location. An `int32` receiver gets the correct "no member" diagnostic, so only the `Ref` path is broken. Workaround, carried through `gltf.ms`: call free functions in free-call form and bind call results to locals before any extension method — `.length` on a `JsonValue` also resolves into the struct rather than the std extension, so `gltfJson.ms` has its own `countOf`. The `Ref` path is a checker error now (fixed in msc c85d84fb8).

- **A `ref`-receiver free function is not an extension and does not arrive with the module import.** `function addPoint(ref b: Bounds, p: Vec3)` is `Undefined variable` in a file that imported only `Bounds`, while `isEmpty(this b: Bounds)` in the same module resolves with no import of its own (`autoPropagateModuleExtensions` registers exported *extensions*). So the mutating half of a value-struct API has to be imported by name — and it then competes in the ordinary overload set: Heaps' `Bounds.add` could not keep its name here, because std's `Set.add` / `HashSet.add` are already in it and the call reports `No matching overload for 'add'` listing only those. It is `addBounds` (measured 2026-09-20; fixed in msc c85d84fb8, where a `this ref` receiver is an extension and arrives with the import).
- **`span[0]` into a header-imported pointer parameter passes a copy (wrong code, no diagnostic).** `import { f } from "x.h"` maps `const float *` to `Borrow<float32>`; called as `f(s[0], s.length as int64)` with `s: Span<float32>`, the C is `float tmp = …; f(&tmp, len)`, so C reads one real element and then garbage (a sum over `[1, 2, 3, 4]` returns `-1.8e38`). The same call on a `Vec` (`v[0]`) is correct. On the GPU it crashed inside the driver. Fixed in msc c85d84fb8. Workaround: declare array-taking functions as `extern function f(data: Span<float32>)`, which lowers to the header's `(const float *, int64_t)` pair (`gpu3d.ms`).
- **The same header imported from two directories compiles its `.c` twice.** `lib/m.ms` imports `./x.h`, `app/main.ms` imports `../lib/m` and `../lib/x.h`: link fails with `duplicate symbol` because the second path is not normalized (`src/test/../void3d/gpu3d.c`). Workaround: only `src/void3d` imports `gpu3d.h`; tests reach its values through the `.ms` modules.
- **`==` on a struct over 24 bytes compiles on 0.2.55 (re-checked):** a seven-`int32` struct compares and prints `true`. On 0.2.53 it failed C compile, because the generated `TEq` took values and the call site passed pointers. `pipelineCheck.ms` compares `RenderState` with `==` again.
- Header import sees functions and `static const` values only: `#define` and `enum` constants are `Undefined variable`, and `export { X } from "./x.h"` is rejected. That is why `gpu3d.h` spells its layouts as `static const int32_t`.
- **Extension methods come with any import from their module; do not import them by name.** `collectImport` registers every exported extension of the source module (`autoPropagateModuleExtensions`), so `import { RenderState } from "./pass"` is enough for `state.bits()`, `RenderState.defaults()` and `state.toString()`. Importing one by name adds a module-scope symbol of that name, and if the module also defines an extension with the same name (`import { A, toString } from "./a"` plus its own `toString(this c: C)`), the two merge into one broken overload set with no diagnostic: importers of that module got the default JSON for `c.toString()`, or an undefined-symbol link error (card `2026-09-25-extension-imported-by-name-shadows-local`, fixed in msc c85d84fb8). The void3d modules import types, constants and free functions only. The same holds for a value reached through another module: `screenKey(stage).toString()` in a file that imports `renderer` but nothing from `pipelineCache` prints `{"bits":…}`; `rendererCheck.ms` imports `PipelineKey` for that.

- **A writable `Span` refuses a `const` container (CK-137), since BUILD `5c4246fb` (v0.3.2,
  synced 2026-10-05).** The reference's `openArray` rule: a formal that only reads is
  `Readonly<Span<T>>`, a `const` buffer handed to a writer (`collectLights`, `writeInstances`,
  `writeCameraBlock`, `writePostParams`, `Mat4.writeTo`, `writeBlitParams`) must be `let`, and a
  view does not outlive a change to its source. On the rebased stack it refused ~220 void3d
  sites, about 40 times the "+6" estimate of `.inbox/void/2026-10-04-fix-asbytes-span-landed.md`.
  Migrated in one commit on top of M31: 80 read-only formals (renderer, presets, pass lists,
  draw, uniform pool, animation, palette, glTF, the gpu3d externs, test helpers), the out-buffers
  made `let`, `MeshData`'s counting receivers `Readonly`, element copies through `{ ...x }` where
  a read-only element is stored (`addBakedFrames`, `drawHelpers.writeTables`), and `loadGlb`
  keeping the BIN chunk's bounds instead of a view across the JSON copy. **The commits between
  void2d's `ec4da0d` and this migration do not build on v0.3.2**; each was gated on BUILD
  `4573591e`, so do not bisect through them on a newer compiler.

What the tools say about the entries above (measured 2026-09-20): the Borrow copy, the struct `==`, the double `.c` compile and a same-name extension clash all give **no** checker or LSP diagnostic. The `==` fails in clang on the generated C (mangled names, no `.ms` line), the double compile in `lld-link` (`duplicate symbol`), the clash as either a wrong result or an undefined-symbol link error; the only hint for the clash is an `'toString' is imported but never used` warning at the importer, and LSP hover/definition returning `null` on the call. Importing an extension by name when nothing clashes gives no message at all.

- **`msc lsp` on Windows answers one message late.** `msStdinHasData` (`runtime/io/streams.h`) uses `WaitForSingleObject` on the stdin handle, which is always signalled for a pipe, so the drain loop blocks in `fgets` on the next message before handling the current one; `initialize` alone gets no reply. Sending a batch and closing stdin makes it process everything (`out/tmp/diag/lspBatch.py` does that).
- **Fixed by 2026-10-05 (BUILD `5c4246fb`): `msc check src/test/index.ms` resolves its relative imports and type-checks the suite.** Before: `msc check` did not resolve relative imports (`Cannot resolve module './s'`, from any working directory, with a relative or absolute entry path), so it reports errors on files that build and test clean. Use `msc build` / `msc test` to type-check.
- **`msc build` does not rebuild when only a header that a compiled `.c` includes changed.** `main.ms` with `@compile("./value.c")`, `value.c` including `value.h` (`#define VALUE 1`), `extern function readValue(): int32`: build and run print `1`; change `value.h` to `2`, and `msc build` answers `Up to date` and the binary still prints `1` (repro in `out/tmp/cacheRepro`). Here that is every shader edit: `scripts/regen-shaders.sh` rewrites `shader3d.glsl.h`, `gpu3d.c` does not change, and the old shader stays in the binary. Workaround: after regenerating shaders, `rm out/debug/<entry>.exe out/debug/.cache/*gpu3d*` before building; after a sokol pin bump also the objects in `~/.metascript/cache/objects` built from this checkout (`setup.sh` explains).
- msc 0.2.55 rejects two things 0.2.53 accepted, both rightly: `.value` on an unnarrowed `Result`, and a float literal in a `float32` match arm (the float-literal card has the sighting). It also broke every `--os=android --app=lib` build until recompiler `3a1a2e6e`, which splits `--cc` into the executable and its arguments.
- `Math.min` / `Math.max` on two `int32` return `int32` on 0.2.55 (re-checked); on 0.2.53 they returned `float64`. The `as int32` casts in void3d are harmless and stay until their lines are touched.
- A function cannot return a `Span`, still on 0.2.55 (re-checked: `cannot return Span<int32>: a Span borrows memory owned by its source`), though CODE-STYLE lists it as measured. `passList.ms` draws its own entries (`drawPassList`) instead of handing out a `Span<int32>` of them.
- An `extern function` gets no C prototype from msc: the call compiles only if an imported header (or `@include`) declares it. On the Android clang an extern inside `when (android)` with no header was `call to undeclared function` (`-Wimplicit-function-declaration` is an error there). The sokol-era `gpu3d.c` wrapped its Android-only generation getter behind `#if defined(__ANDROID__)` instead.
- **A write through a `const` binding is refused since msc `c54a8671`** (synced 2026-09-27; recompiler `21bafd7e`, pinned by its `bug210_const_binding_write`). That is the language rule, not a bug. `const col: Vec<int32> = [10, 20]; const hoisted = col; hoisted[0] = 99;` is `cannot write 'hoisted[…]' — 'hoisted' is const (use 'let')`, and `fill(col)` into a `ref` parameter is `cannot pass 'col' to a 'ref' parameter` (measured on a scratch file). Every binding void writes is `let` since *refactor: written bindings are let under the deep-const rule*. CODE-STYLE §5's copy-trap example (`const hoisted = col; hoisted[0] = 99;`) no longer compiles.
- **`assert` on a `Result` passes the checker and fails in clang** (card `~/metascript/.inbox/compiler/2026-09-29-assert-accepts-a-result.md`, repro `out/tmp/assertResult`): `assert check()` for a `Result<int32, E>` is `OK` from `msc check` and `invalid argument type 'Result_…' to unary expression` from clang. Hit in M17 when `UniformPool.fits` began answering a `Result`; the tests read `.ok`.
- **`try … catch` on a call that answers no `Result` passes the checker** (card `2026-09-29-try-on-a-non-result-passes-the-checker.md`, repro `out/tmp/tryNonResult`): C fails in clang (`no member named 'ok'`), and JS takes the fallback silently. Hit in M19, when `addGroup` stopped answering a `Result`; the callers drop the `try`.
- **A struct literal as the value of `try … catch` fails in clang** (card `2026-09-23-catch-struct-literal-clang.md`, second sighting in M17): the tests name a typed default (`NO_MATERIAL`, as `NO_ID` and `NO_VIEW`).
- **`string.asBytes()` into a `Span<uint8>` builds since msc `5791eadd`** (synced 2026-10-01; recompiler `04a363c9` and `b559ed83`, pinned by its corpus `byteViewSpanSlots`). Before it, passed straight to a `Span` parameter, bound to a typed `Span` local or used for a `Span` struct field, the byte view was emitted where the span belongs (`assigning to 'msUint8Array' from incompatible type 'msUint8Array *'`), and only an untyped local built. Traced in M23: `spanLower`'s wrap steps skipped an operand whose node was already a hidden conversion, where Nim wraps by type relation (`implicitConv`, `openArrayLoc`). M23's disk read in `tests/integration/gltfFrame.ms` kept the direct form, parked until the sync; nothing works around it. On msc 0.3.0 (`4573591e`) the direct form is refused again, this time by the type rule and rightly: `asBytes()` answers a `Readonly<Span<uint8>>`, which never converts back to the mutable span. The two fixture loaders copy into an annotated `const bytes: Vec<uint8> = [...file.value.asBytes()]`; the same spread inline as the argument crashes the compiler (card `2026-10-03-spread-of-readonly-span-arg-unresolved-type.md`).

### Waiting on msc

Re-checked on 0.2.55 on 2026-09-24 (`out/tmp/auditProbes`). Two have arrived and one of them is adopted.

- `BitSet<E>`: **arrived and adopted.** `Object3D.flags` is `BitSet<NodeFlag>` and `RenderState.colorMask` is `BitSet<ColorChannel>`, whose ordinals are Heaps' and sokol's mask bits 1, 2, 4, 8.
- A nominal number: **arrived, adopted as a brand.** Buffers, images, views, samplers, shaders and the two kinds of pipeline have a type each (`src/gpu/handles.ms`), so a view passed where a buffer is expected does not compile (`tests/refusals/viewAsBuffer.ms`). A brand and not `distinct uint32`, because a distinct's `==` is seen only where its module is imported, which every module comparing a struct with a handle in it would have to do. Three fixed arrays are still `uint32`, because msc 16134bdc8b9f defines the C struct of a fixed array of a brand twice (`GpuOrder.keys`, the attached views of `doorGpu/openPass.ms`).
- A generic `ref` parameter: **works for the probed shape, not adopted.** `run<T>(ref p: T)` calling an extension on `p` builds and runs on 0.2.55. The two-parameter shape a core-driven renderer needs, `runFrame<P>(ref core: Core, ref preset: P)`, has not been re-run; on 0.2.53 it failed with `cannot instantiate: 'P'`.
- A `ref` receiver, a parse error on 0.2.55 and fixed in msc c85d84fb8 (`this ref c: T` parses; the old `ref this` is a clear parse error naming `this ref`): `pipelineFor`, `addMesh`, `addMaterial`, `reserveUniforms` and `writeUniforms` would become methods on the cache and the context, and `renderFrame`, `setSettings`, `setLook`, `setPalette`, `markChanged`, `beginFrame`, `drawPassLists`, `drawScreen`, `endFrame`, `collect`, `sortBackToFront`, `fill` and `upload` methods on the renderers, pass list and LUT.
- A bare `import "path"` now keeps its module and the module's `@compile` (recompiler `9815a716`, BUILD `cf69e040`, card `2026-09-20-unused-module-drops-compile.md` closed). A named import still keeps nothing by itself, and a read exported `const` is folded into its use, so reading one keeps nothing either. `gpu3d.c` calls `sg_*`, so `src/void3d/gpu3d.ms` imports `../host/gpu` bare, and anything that reaches void3d links sokol. The oracle's four case files lost their `KEY_W` keepalive with it.

## Deferred from void2d: 3D text + SDF

Text shares **one** glyph layer with void2d — see [VOID2D.md → Text design](VOID2D.md#text-design-2026-06-21-one-shared-glyph-layer-two-consumers--bitmap-now-sdf-later). Carry-overs for void3d:

- **Same glyph quads, different transform.** The font layer (fontstash) emits backend-neutral `quad + UV + atlas`. void2d feeds them through the screen-space ortho path; void3d feeds the **same** quads through the camera MVP (world space, depth-tested). No second text system.
- **3D-text consumer = billboard or text-mesh.** Start with billboard; mesh only if a use case demands it.
- **Atlas upgrade bitmap → SDF** when void3d needs crisp world-space text. The glyph-quad interface stays the same, so void2d is unaffected. void2d's SDF page kind and shader ramp exist behind `-d:voidSdfText`; the void3d program, the glyph-layer import and flat world text are deferred by name, each with its reopening condition, in [VOID2D.md](VOID2D.md) P6 "Deferred out of P6".

### Plane point projection: CPU query checkpoint

`plane.ms` reuses existing `Vec4` plane convention **normal dot point + w = 0**, so Heaps'
`d` becomes `-w`. Primary `h3d/col/Plane.hx::distance/project/projectTo` explicitly requires a
normalized normal. That precondition is checked, not silently repaired; raw unnormalized
frustum planes cannot be passed as though already normalized. Signed distance returns
float64; projection keeps float64 intermediates and refuses an unrepresentable Vec3.
No new plane object, collider hierarchy, empty-volume or overlap policy.

Actual missing-module red1 precedes the helpers. Installed binary/support `afcd22f19`:
native **306/306**, CLIJS **68/68**, actual Heaps **8/8**, **32 fields** C/JS exactly equal;
max Heaps delta **2.1769374747293568e-7** within declared `1e-5` (axis cases use zero).
Axes, reversed normal, oblique planes, point on plane, negative offset and primary projectTo
are measured; local tests additionally pin nonfinite/unit-normal/range refusal and widened
distance above float32 range. Reference Plane file byte-equal inspected/executed. Receipts
`out/m6PlaneProjection*Afcd22f1920261021.*`, generated oracle packet
`out/tmp/planeProjection/oracle/`; SDK unchanged. No GPU/gate/whole-index/land run.

**Why this missing query, not another triangle raycaster.** Current MeshData already has
Moller-Trumbore nearest hits, UVs, culling, u16/u32/nonindexed and element ranges; pick and
SkinGeometry consume it, including broad/narrow and transforms. That covers the relevant
Polygon/PolygonBuffer/Object/Transform/Optimized/Skin ray use cases, not every Collider API.
Point/FPoint arithmetic is Vec3. Capsule/Cylinder/Seg and triangle closest-point source
raise zero-axis/empty/degenerate-shape questions; these were deferred rather than reopen
that parked policy family. HeightMap's stale bisection variable and OBB pair SAT remain
separate source frontiers, not new implementations or measured acceptance. No new
shape-policy divergence was approved. The bounded independent addition here is
normalized-plane point projection only.

### Graphics3D: default screen-line CPU encoding only

`graphics3d.ms` ports default `h3d.scene.Graphics` (`is3D=false`) **CPU input encoding**, not
rendering: four coincident roots, endpoint delta in NORMAL, UV corners, per-segment RGBA,
primary index connectivity and centerline endpoint bounds. `width` is global for the whole
mesh: later positive `lineStyle` changes it for all segments; nonpositive sizes retain it.
Clear retains cursor/style. The safe constructor explicitly initializes the black style,
equivalent to reference construction followed by `lineStyle()`, not uninitialized channels.

**Not ordinary LitTextured geometry.** The existing 12-float storage is reused, but normals
contain directions and positions do not yet contain expanded corners/endpoints. Do not draw
it with Lit, recompute its normals, or claim triangle picking from those coincident roots.
Heaps `LineShader.hx` supplies endpoint extension and pixel/depth-dependent expansion.
That program is not implemented here yet. `is3D=true` world-width miter is `flushGraphics` (ground plane, below); no world-width substitute, h2d rectangle or filled polygon was added.

Actual missing-module exit1 precedes implementation. Native **308/308**, CLIJS **70/70**,
actual Heaps **13/13**, **117 fields Haxe/C/JS exactly equal**. Coverage includes all four
UV corners, directions, color/alpha, indices, bounds, chain/move breaks, global width,
nonpositive style sizes, clear, signed float colors and finite zero-length encoding.
The separate wide-index test uses MeshData promotion beyond 65K; it does not claim Heaps'
BigPrimitive batch behavior there. Zero-length CPU encoding is not GPU normalization proof.

The actual Heaps Graphics writes through captured BigPrimitive, with only GPU `flush`
intercepted. Three reference files byte-equal between inspected/executed checkouts. SDK
`afcd22f19` unchanged. `out/m6Graphics3d*Afcd22f1920261021Retry{1,2}*` and kept
`out/tmp/graphics3d/oracleRetry1/` contain receipts; initial void-Result constructor type
errors are retained, corrected to existing `Result.ok(null)` idiom. Retry2 adds only shape
unit coverage; production/oracle inputs and prior 13-case evidence are unchanged.
No shader/program/ABI, whole-index, gate3d, GPU, web or land acceptance for this CPU stage.

### Graphics3D screen lines: what ports, traced (2026-10-28)

Heaps draws default `h3d.scene.Graphics` (`is3D=false`) with `h3d.shader.LineShader` beside
`VertexColorAlpha`, lights and shadows off and culling `None` (`h3d/scene/Graphics.hx:42-56`,
Heaps at `b9aa6dcb`). The vertex stage takes the four roots `graphics3d.ms` writes:

- it moves the end corners (uv.x 1) along the world delta, times `lengthScale` (1 by default);
- it projects the delta's view-space direction as if it were a point and keeps its unit xy;
- it adds the perpendicular of that to clip xy, times `uv.y - 0.5`, `width`, the target's
  `pixelSize` (2 / width, 2 / height) and `linearize(z / w)`, the view depth from `zNear` and
  `zFar`. The clip divide takes the depth off again, so the line is `width` pixels wide at any
  distance.

Bevy was not read for this: the local checkout (`84e2d2c`) holds no `bevy_gizmos`. The port
follows Heaps.

What carries over as it is:

- void3d's projections put nothing into clip x or y from depth or translation, so the
  projected direction is `projectionX` and `projectionY` (the camera block's right and up w)
  times the direction along right and up;
- `linearize` takes a depth in [0, 1], which every void3d projection writes on every backend.

Three of Heaps' results follow from the reference and are kept; `graphicsLineCheck.ms` pins them:

1. The corners are `width` pixels apart on any target. They sit square to the line only when
   the target is square; on a 400 by 200 target a diagonal leans by about 0.3 in cosine.
2. The direction is projected at the screen's centre, so a line far off-centre that runs in
   depth is offset slightly off its own perpendicular.
3. An orthographic camera's depth is linear, so `linearize` maps it to `near * far /
   (far + near - depth)`. The width then runs from `near` times at the near plane to `far` times
   at the far one, rather than staying constant.

The port, in steps:

1. The math on the CPU, as shared shader functions (`shader3d/line.ms` `lineScreenDirection`,
   `lineViewDepth`, `lineClipOffset`). **Built (2026-10-28).** `graphicsLineCheck.ms`: the view
   depth comes back from near to far; 3 pixels apart at depths 1.5, 4 and 10, square to the
   line; the wide-target lean; the orthographic factor. Dropping the depth factor turns two of
   the four tests red.
2. The program: `Program.Line` (index 18), an unlit vertex-colour program over the
   lit-textured layout. Its block holds `width`, `lengthScale`, `pixelSize`, `near` and `far`,
   written from the camera and its view (`graphics3d.ms` `writeLineBlock`), then the colour
   the vertex colours multiply. **Built (2026-10-28).** `programKeyCheck.ms` pins its row and
   block; `graphicsLineCheck.ms` the block's packing. Draw it with
   `Material.ofKind(Program.Line, …)`, which turns culling off as Heaps' Graphics does:
   `Material.plain` keeps back-face culling and drops one triangle of each line's quad.
3. A GPU readback (`tests/integration/graphicsLine.ms`, in gate3d, gl-core and web3d).
   **Built (2026-10-28).** A line 2.5 and one 10 units ahead each cover 6 rows at width 6 and
   2 at width 2, in lineStyle's red, and stop at their ends. D3D11 passes. With the depth
   factor dropped it fails: 3 rows near and 1 far. gl-core and WebGL2 have not run yet.

### Graphics3D world lines: Graphics' is3D, as built (2026-10-28)

With `is3D` set, Heaps' `Graphics` drops `LineShader` and draws a white texture
(`h3d/scene/Graphics.hx:63-76`). `lineTo` gathers points, and `flushLine` (`:78-187`) turns them
into a strip `lineSize` wide. The strip lies in Heaps' ground, the XY plane with a Z-up normal;
void3d is Y-up, so `graphics3d.ms` lays it in XZ with a +Y normal. It is mitred at every joint. It is closed when the last point equals the first, and its v alternates 0 and 1.
`graphics3d.ms` ports this:

- `setIs3D` and the `points` field;
- `flushGraphics`, which Heaps runs from `sync` and `draw`; void3d has neither, so the app calls
  it before it uploads `data`;
- the flushes on `moveTo`, `lineStyle` and `clear`.

Draw the strip with `Material.ofKind(Program.UnlitTextured, …)` and a white texture,
its pass `withCulling(Face.None)`, no shadows.

Kept from the reference and pinned in `graphics3dCheck.ms`:

- `lineSize` starts at 0, apart from the screen width's 1.5, and `lineStyle` sets the screen
  width only while not in 3D and only when `lineSize` changes. So `lineStyle(4)`, then
  `lineStyle(2)` in 3D, then `lineStyle(2)` back on screen leaves the screen width at 4.
- A 3D `lineTo` adds the cursor to the bounds, and a 3D `moveTo` never moves the cursor. The
  bounds therefore hold the origin, or the last screen-mode point, and leave out the half
  width.

One divergence, approved by the person 2026-10-29: a joint with no miter direction (a lone point, a repeated point, a turn back
on itself) makes `flushLine` write NaN vertices, which draw nothing. `flushGraphics` refuses it
with `GraphicsError.Degenerate` from the call that flushed it and drops those points, because
geometry that silently vanishes is lost data.

Dropping the miter's `1 / (n · n1)` turns the open-polyline and closed-loop tests red.

Next: a GPU readback of a strip's width and colour, queued with the line golden's kind.

### Flipbooks: Heaps' AnimatedTexture, as built (2026-10-28)

Heaps' `AnimatedTexture` (`h3d/shader/AnimatedTexture.hx`) reads a mesh's texture as a grid
of frames, played `speed` frames a second from `startTime`. It loops over `totalFrames` or
holds the last frame, and by default mixes the next frame in by the fraction elapsed. void3d
carries it in the moving block of a UV-transform key (`gpu3d.ms` `MOVING_FLIPBOOK_*`), so it
needs no new program key:

- `shader3d/surfaceUv.ms` `flipbookUvs` and `flipbookBlend` hold the vertex function's frame math. The
  base texture is read at that frame, and a second time at the next frame when the blend is
  above 0, in the lit, unlit and pixel-art programs.
- The lit flipbook splits the stages as the reference does: the vertex segment `flipbookFrames`
  computes both frames' cell offsets and the blend once per vertex into the carrier
  `FlipbookFrames`, and `uvFlipbook` adds the cell UV and samples (`src/shader/CLAUDE.md`
  carriers). fxc on `litTexturedUvTransform`: vertex 35 to 69 slots, fragment 481 to 451. The
  unlit and pixel-art flipbooks stay inline in their fragment.
- The frame count 0 is the off state, so a zero-filled moving block (glTF, world labels) reads
  its texture as before.
- `renderer/itemChecks.ms` `readsFrameTime` wakes the core while a flipbook has frames and a speed.
- Heaps' `loop` and `blendBetweenFrames` are compile-time constants; here they are floats in the
  block, which gives the same result.
- `useSourceUVs` has no slot. The flipbook reads the moved UV, which is the source UV while the
  transform is the identity.
- Normal and emissive maps keep the moved UV, as Heaps' other shaders keep `calculatedUV`.

A pbr key has no flipbook of its own: its block carries its own UV transform, and a pbr material
with a UV transform is refused. "Surface effects over pbr" below links one.

Pinned on the CPU in `litShaderCheck.ms` (frame walk, wrap, hold, start frame and time, blend,
and the split lit flipbook equal to the inline one within 1e-4)
and `rendererCheck.ms` (wake). Making a non-looping flipbook loop turns the hold test red.

`tests/integration/movingMaterial.ms` reads back a two-frame flipbook with and without the
blend in both presets, GPU-green on D3D11; the featureless control fails on each.

### Distance fade: Heaps' DistanceFade, as built (2026-10-28)

Heaps' `DistanceFade` (`h3d/shader/DistanceFade.hx`) scales a pixel's alpha by its distance
to the camera. The alpha rises from 0 to 1 between `nearMinFade` and `nearMaxFade`, falls back
to 0 between `farMinFade` and `farMaxFade`, and the smaller of the two sides wins. void3d
carries it beside the flipbook, in the moving block of a UV-transform key (`gpu3d.ms`
`MOVING_FADE_*`):

- `shader3d/effects.ms` `distanceFade` runs after the cutout test in the lit, unlit and pixel-art
  programs, so a cut material discards on its unfaded alpha. Unlit textured UV-transform
  programs carry a world-position varying for it.
- Heaps' `nearFadeEnabled` and `farFadeEnabled` are a side whose end lies past its start.
  Heaps divides by zero on an enabled side with equal ends; void3d reads that side as off.
- The distance is measured from `setCameraPosition`, and `beginFrame` refuses a fading
  material with `RendererError.CameraPosition` until it is set, as it refuses a pbr key.
- The fade shows only through blending, as in Heaps: draw the material in the alpha phase.

Pinned in `litShaderCheck.ms` (both sides, empty pairs) and `programKeyCheck.ms` (the refusal,
and no refusal for an empty pair). `movingMaterial.ms` reads back a quad inside a near fade at
about half alpha in both presets, GPU-green on D3D11; the featureless control draws it opaque.

### Colour key: Heaps' ColorKey, as built (2026-10-29)

Heaps' `ColorKey` (`h3d/shader/ColorKey.hx`) discards a pixel whose texture colour lies within
1e-5 (squared rgba distance) of the key. void3d carries the key as one more vec4 in the moving
block of a UV-transform key (`gpu3d.ms` `MOVING_COLOR_KEY`), read by `shader3d/effects.ms` `colorKeyed`
in the lit, unlit and pixel-art programs:

- The test reads the texel the surface shows: after the flipbook and the back texture, before
  the premultiplied texel is straightened, as Heaps reads `textureColor`.
- A key whose alpha is 0 keys nothing, so the zeroed block stays off. Heaps keys transparent
  black by default, but its one consumer, `h2d.Drawable.colorKey`, keys only opaque colours.

Pinned in `litShaderCheck.ms` (the threshold, alpha, the zero key). `movingMaterial.ms` keys the
red half of a red and green texture away in both presets, GPU-green on D3D11; the featureless
control draws the red half.

### Surface effects over pbr (2026-12-24)

Heaps adds `AnimatedTexture`, `ColorKey`, `DistanceFade` or `AlphaMap` with `KillAlpha` to any pass
(`h3d/mat/Pass.hx:173`), a pbr one too. The stock pbr keys have none of them, since each feature is
printed for every app. `surfaceEffects.ms` holds them as segments an app links onto the rows it
draws, so only an app that names them carries them:

```ts
appMaterial(dissolvingPbr, [
	"litTexturedPbrMaps", "litTexturedPbrMapsShadowed", "shadowLitTextured",
], [dissolveSurface, colorDissolveEdge]);
const block = reserveBlock<SurfaceEffects>(context, dissolvingPbr.blockSlot());
material.withSegments(dissolvingPbr, block.value.block).withSegmentTextures([noise]);
```

- One block, `SurfaceEffects`, serves them all, laid out as `MOVING_*`; `noSurfaceEffects()` is all
  off. The math is the stock effects' own (`shader3d/effects.ms`, `shader3d/surfaceUv.ms`).
- A family that names its caster row casts what a dissolve or a colour key leaves. A caster reads the
  base texture only where its key is cut, so a keyed surface that casts takes a cutout key.
- The renderer does not see an app's block: a program that draws on demand calls `markChanged` while
  a flipbook plays.
- `surfaceEffectsCheck.ms` pins the frame, the fade and the slots. `tests/integration/pbrEffects.ms`
  holds a flipbook, a keyed card and a dissolved card, colour and shadow, to stock pbr cards that show
  the same, pixel for pixel, and reads the dissolve's edge and the fade's half way.

### Sine wave: Heaps' SinusDeform, as built (2026-10-29)

Heaps' `SinusDeform` (`h3d/shader/SinusDeform.hx`) moves u by `amplitude * sin(v * frequency +
time * speed)`. void3d carries speed, frequency and amplitude as one more vec4 in the moving block
of a UV-transform key (`gpu3d.ms` `MOVING_SINUS_*`), applied by `shader3d/surfaceUv.ms` `sinusUv` to the
moved UV in the lit, unlit and pixel-art programs, so the flipbook, normal and emissive maps read
the waved UV as Heaps' textures read `calculatedUV`. An amplitude of 0 leaves u alone, and a
material with an amplitude and a speed wakes the core while time passes (`renderer/itemChecks.ms`
`readsFrameTime`).

Pinned in `litShaderCheck.ms` (along v, along the time, no amplitude) and `rendererCheck.ms` (the
wake). `movingMaterial.ms` reads the wave's crest at 1 s and its rest at 2 s in both presets,
GPU-green on D3D11; the featureless control never moves u.

### FXAA and the colour matrix pass: Heaps' screen passes, as built (2026-10-29)

Both are screen programs written in `post3d.ms` and drawn from a texture into a target of its
size (`fxaa.ms` `FxaaPass`, `colorMatrixPass.ms` `ColorMatrixPass`); a size mismatch stops.

- `fxaaFs` is `h3d/pass/FXAA.hx` line by line: the luma of four diagonal neighbours, two blends
  along the edge direction, and `rgbB` unless its luma leaves the neighbourhood's range. Alpha is
  the centre texel's.
- `colorMatrixFs` is `h3d/pass/ColorMatrix.hx`: the matrix runs on the stored texel, as Heaps'
  shader reads it, with `useAlpha` choosing the whole colour or its RGB with alpha 1. A mask
  texture read at a UV mapped by two rows (`ColorMatrixMask.matA/matB`) gives a channel weight
  raised to `power`, which mixes the result toward the second matrix's, or toward the source
  when there is none; `invert` mixes the other way. A power of 0 or below is refused.
- The material colour matrix (`h3d/shader/ColorMatrix.hx`, alpha kept, RGB through the matrix)
  is the `colorTransform` key feature (see the 2026-11-04 section below); `materialColorMatrixRaw`
  is its CPU oracle.

Pinned on the CPU in `post3dCheck.ms` (a flat colour stays, a staircase blends) and
`colorMatrixPassCheck.ms` (the useAlpha pair, the mask mix and its invert, the mask UV, the
refusals), with both programs' slots in `programKeyCheck.ms`, and read back by
`tests/integration/screenColour.ms` on Metal, D3D12 and WebGL2 (2026-12-05).

### One walk fills the pass lists; a steady frame keeps its items (2026-10-30)

`renderer/frame.ms` `beginFrame` fills and culls every pass list in one walk of the draw items
(`passList/collect.ms` `collectVisible`), after every refusal of the frame, so a refused frame keeps the
last lists. This is Heaps' `emitRec` (`b9aa6dcb` `h3d/scene/Object.hx:868-899`), which emits each
visible object once into the pass it belongs to (`RenderContext.hx:200-214`), where the port had
walked the items once per phase (`collect`, then `filterFrustum`).

- The per-phase `collect` stays as the tests' oracle (`src/test/drawHelpers.ms`); the pins check
  the one walk against it per phase. `filterFrustum` stays as the oracle too; the shadow
  casters filter with `filterFrustumInto`.
- `scene/drawList.ms` `refreshItemsSynced` rewrites only the slots in `Scene3D.dirtySlots`, plus every LOD
  item (`lodSlots`), whose level is picked per frame. `syncWorld` queues a mesh's slot when it
  recomputes its world matrix, and so do `setRenderOrder`, `setMeshOf`, `setMaterialOf`,
  `setCastShadows` and `setReceiveShadows`, the setters of the fields an item copies
  (`markItemDirty`). This is Bevy's change-detected
  extraction (`84e2d2c` `bevy_pbr/src/render/mesh.rs:1952-1975`,
  `extract_meshes_for_gpu_building`: only entities with a `Changed<GlobalTransform>`,
  `Changed<Mesh3d>`, ... are re-extracted). A new field an item copies needs its setter to call
  `markItemDirty`, or the item keeps the old value; `renderOrderCheck.ms` pins that for
  `setRenderOrder` and `setLocal`.
- Since 2026-12-22 a slot `syncWorld` alone queued rewrites the item's world, its cull sphere and
  its instance row, and keeps its pair and its bin (`ItemWrite.World`, `moveItemCull`). Bevy too
  queues a mesh again for a new mesh or material and not for a new transform (`451aa55b1`
  `bevy_pbr/src/material.rs:912-939`). 20 000 meshes of 1000 moving groups, `--release` on an M3
  Max at load 51, the two arms interleaved three times: 1.80-2.13 -> 0.83-0.84 ms, with every
  kept row, sphere, bin and pair the same.
- `syncWorld` skips a subtree no moved node is under. Heaps' `syncRec` (`Object.hx:783-830`)
  visits every visible node each frame; the skip is Bevy's (`84e2d2c`
  `bevy_transform/src/systems.rs:111-150` `mark_dirty_trees` marks the ancestors of a changed
  node up to the first one already marked, `:520-524` `propagate_parent_transforms` returns from
  an unmarked subtree). `markMoved` lists the moved row in `Scene3D.moved`, and `syncWorld`
  descends only from a listed row whose ancestors did not move too (one that did is reached
  from them), skipping a row removed or detached since; so no child list is scanned, and a
  flat scene with every node under the root pays for its moved nodes only.

Release `tests/bench/flowCubes.ms`, 1.6M cubes, before the one walk: `refresh` 33.8 ms,
`collect` 12.1 ms per phase. Tree `999491b3` (one walk, before the steady-frame skip),
box not quiet: `refresh` 74% of the two, `collectVisible` 26%.
Tree `a4502578`, three builds running beside it, ten cubes moved per frame (`flow.refreshMoving`):
flat under the root 12.4 ms (8.7 ms one tree earlier, before the skip), almost all of it
`syncWorld`'s scan of the root's 1.6M children, unsettled until a quiet A/B;
`FLOW_CUBES_GROUP=1000` 0.0031 ms. The full rewrite before the dirty slots: 38.9 ms.
Tree `3f128f59` (with the skip), a gate running beside it: a steady frame's `refresh` 0.0017 ms
(38.9 ms on the same box before the skip), `collectVisible` 11.6 ms.
Tree `a8abc2aa` (from the moved rows) against `bff1d6a4`, `--danger`, A B A B, box at 46-50%
CPU: ten moved cubes flat under the root, 1.6M cubes, 7.8 and 11.7 ms before, 0.0003 ms after;
10k cubes, 0.0067 and 0.0099 ms before, 0.0003 and 0.0004 ms after. Unchanged phases varied by
about 30% between pairs.

### Per-node shadow cast and receive (2026-11-04)

A mesh node can stay out of the shadow pass, or out of the shadow lookup, while its material stays
shared with nodes that keep both: `scene/meshSettings.ms` `setCastShadows(scene, node, false)` and
`setReceiveShadows(scene, node, false)`. Heaps has these only on the material
(`h3d/mat/Material.hx:27-28,83-105`), and a material owns its uniform range, so a second
material on the same block is refused (`uniformPool.ms` `ownRange`); `true` hands the choice
back to the material, so a node never makes a non-casting material cast.

- The mechanism is Bevy's `NotShadowCaster` and `NotShadowReceiver` (`84e2d2c`
  `bevy_pbr/src/render/mesh.rs:1179`, `:770-777`): the item carries `notShadowCaster` and
  `notShadowReceiver`, copied by the walk and by `rewriteItem` (both setters call
  `markItemDirty`).
- Casting: `passList/collect.ms` `collectCasters` and `dirShadowMap/layers.ms` `castsAll` skip a
  `notShadowCaster` item, as Bevy's `queue_shadows` skips an instance without `SHADOW_CASTER`
  (`bevy_pbr/src/render/light.rs:2744`, after the material's `shadows_enabled`, `:2552`). One
  filter serves the sun, spot and cube maps, and the sun's caster bounds shrink with it.
- Receiving: Bevy branches on `MESH_FLAGS_SHADOW_RECEIVER_BIT` in the PBR fragment
  (`pbr_functions.wesl:478,532,601`). A void3d instance row has no free lane (twelve affine
  floats and a colour, `MESH_INSTANCE_STRIDE`) and a caller's `MeshInstances` stream fixes its
  layout, so the item draws its material's key without `shadowed` instead (`draw/item.ms`
  `programOf`), the program a frame with no shadow map already uses. Every program keeps the
  same result; the cost is a pipeline group and a batch boundary (`sameBatch`) between
  receivers and non-receivers of one material. `shadowFlagsCheck.ms` pins that every declared
  shadowed key has its unshadowed twin, which a frame with no shadow map needs already.
- Checked on the CPU (`src/test/shadowFlagsCheck.ms`) and read back on Metal (m1m, msc `6db51a10`, 2026-11-11) by
  `tests/integration/shadowFlags.ms` (gate3d stage `shadow-flags`), whose control fails on both
  named messages. D3D11, GL and the web builds have not run it.

### Per-node colour (2026-12-24)

`scene/meshSettings.ms` `setMeshColor(scene, node, color)` multiplies one mesh node's vertex colours, so
nodes that differ in colour alone share a material and draw at once. Before it, each colour was a
material: nine cubes in nine colours took ten draws with their floor, and take two with the nodes coloured,
rigid or skinned, pixel for pixel the same picture (`tests/integration/skinJoints.ms` frames 5 to 9, Metal
on m1m).

- The surface is Heaps' `h3d.shader.ColorMult`, whose `@perInstance color` goes to a `MeshBatch`'s
  instance buffer (`61ac399b` `h3d/shader/ColorMult.hx:8`, `hxsl/Cache.hx:643`). In Heaps a mesh outside
  a batch still draws by itself; here every mesh node has a row.
- The row already carried a colour that was always white, so nothing grew: `writeItemRow` writes it, and
  a skinned vertex, which had ignored it, multiplies by it as the others do.
- A mesh the GPU morphs keeps its descriptor in that colour's x. A coloured morph node is morphed on the
  CPU instead, and draws by itself.
- An instanced node's rows hold their own colours, so `setMeshColor` and `setMeshInstances` on one node stop
  by name, in either order.
- Not built: a flipbook's start per node (`h3d/shader/AnimatedTexture.hx:25,29`), and a value an app's
  own shader reads, as Bevy's `MeshTag` (`451aa55b1` `bevy_mesh/src/components.rs:216`). The row has no
  free float for either.

### Pulse against syncPose, per joint (2026-12-02)

Asked by the Pulse arc (Pulse `docs/ANIMATION.md` milestone I: a skinned glTF driven by the core
matches today's crossfade, cost per joint measured against `syncPose`).

**Rotation as a quaternion.** Pulse has only Number and Color values (`pulse/src/document.ms:3-6`), so
`src/motion/bindings.ms` binds `quatX`, `quatY`, `quatZ`, `quatW` as four Number tracks on one
object slot. The adapter keeps the raw components and writes the normalised quaternion on every
component write, so the pose is the component lerp normalised, as `AnimationClock`'s `blendTo`
interpolates (`animation.ms:403`, `Quat.nlerp`). The adapter sees one component at a time, so a
document carries its quaternion keys in one hemisphere (a key whose dot with the previous one is
negative is negated, the loop's closing key included); binding `quat*` and `rotation*` on one slot,
and writing a zero quaternion, fail by name.

**Result.** `tests/bench/benchPulseJoints.ms` on Fox.glb's Run clip baked to 35 frames at 30 fps,
20 animated joints, 500 instances, 300 ticks of 1/50 s (C release, `-d:voidDummy`): the worst
joint-local deviation between the two paths is 3.8e-6 against Pulse's 0.01 tolerance
(`ANIMATION.md:358`), and 2.695 with Pulse started one frame ahead. `src/test/pulseJointsCheck.ms`
pins it on a 12-frame synthetic clip: red at 0.0110 when the write does not normalise. Cost, rtx
(Ryzen 9950X), msc `ef8b28e0fdf`, in a quiet window, six interleaved pairs, load 0-3%: `syncPose`
11.8-12.3 ns per joint per frame, Pulse 883-958 ns, about 78 times. Pulse runs 10 Number tracks a
joint (translation and scale through the adapter's x/y/z and scaleX/Y/Z, rotation through the four
quaternion tracks), and each quaternion component write is a `setLocal`, four a joint a frame. An
earlier run under load (34-67%) read 1,500-2,800 ns; it is superseded.

### Animation instances share a clip; retargeted joints (2026-11-04)

One clip plays on many hierarchies, each instance with its own clock and binding, and a joint can
keep its own proportions under a clip made for another skeleton.

- `animation.ms` `clip.createInstance(scene, base)` is Heaps' `Animation.createInstance`
  (`h3d/anim/Animation.hx:152-159`): the clip's clock and track names, bound by name under
  `base`, reading the clip's key table in place (`ObjectAnimation.keys` is a shared
  `Transform3D[]`). An instance refuses `addTrack` (`AnimationError.Instance`), so the shared
  table only grows through its clip. Bevy splits the same way: an `AnimationClip` asset behind a
  handle, a player per entity (`84e2d2c` `bevy_animation/src/lib.rs:105,187`).
- glTF clips already shared their keys: `GltfCurve.times` and `values` are `float32[]`, so
  `GltfPose.bind` copies two handles per track, not the keys (`animationInstanceCheck.ms` pins it
  by writing the curve after two binds). `GltfPose.bindByName(scene, base, names, tracks)` binds
  a clip of one file onto another file's hierarchy: track `sourceNode` i drives the first node
  under `base` named `names[i]`, Heaps' `bind` by `objectName` (`Animation.hx:165-190`). Bevy keys
  targets by the name path from the root (`AnimationTargetId::from_names`, `lib.rs:1350-1355`);
  the name is Heaps' and keeps `bindTracks`' lookup, so two joints of one name under `base` bind
  the first. A name no track reads is not looked up and its slot holds `base`, which a compose
  target naming that slot would then write.
- `dynamicJoints.ms` is `h3d.anim.DynamicJoint` with `h3d.scene.Skin.DynamicJointData`: `DynamicJoints.create`
  takes the bones of a tail or of hair while the skeleton stands at rest, and `advance(dt)` moves them after the
  frame's animation. As there, they step 60 times a second and at most once a call, so below 60 frames a second they
  swing slower; a parent with one joint under it turns to face it, one with more does not; and the parent's scale
  is taken as uniform. A call costs a few matrix products a joint, and joints at rest write nothing.
- `scene/placement.ms` `setRetargetAnim(scene, node, true)` is `h3d.anim.Skin.Joint.retargetAnim`
  (`h3d/anim/Skin.hx:22`, applied in `h3d/scene/Skin.hx:90-96`): the node's translation at that
  call is its default, and every animation write keeps it and takes the clip's rotation and
  scale. Heaps reads the joint's bind pose (`defMat`) instead, so here the call belongs before a
  clip moves the joint: called after, it records the animated translation. With no node
  retargeted, `setAnimatedLocal` is `setLocal` with no lookup. Every animation writer goes through `setAnimatedLocal` (`syncPose`, `samplePose`, the
  glTF compose commit, `animationTransition.ms`), which is where Heaps' joint sync applies it, so
  blends and transitions honour it too. Heaps also gates it on `Skin.enableRetargeting`; the
  per-node flag is the only switch here.
- Checked on the CPU only (`src/test/animationInstanceCheck.ms`).

### Material stencil: a renderer opts into a DepthStencil scene depth (2026-11-04)

A material keeps Heaps' author API, `Pass.stencil` (`h3d/mat/Pass.hx:53`), as
`RenderState.withStencil` on its pass; the door already keys pipelines on it
(`src/gpu/pipeline.ms`). The scene depth stays `Depth` unless the renderer is made with
`stencil: true` (`ForwardRenderer.create`/`createHdr`/`createHdrWhere`,
`PixelArtRenderer.create`/`createHdr`/`createHdrWhere`), which allocates it as `DepthStencil` and
keys the scene passes on it (`sceneLayout`). Bevy's core 3D depth is `Depth32Float` with no
stencil, so a default renderer keeps its depth format, and the goldens of apps that use no
stencil do not move; Heaps' `Depth24Stencil8` default is a driver detail.

- A stencilled material in a renderer without the option is refused by name when the frame
  checks it, before anything is written: `RendererError.StencilTarget` (`renderer/itemChecks.ms`
  `pairProgram`), surfaced as `ForwardError` / `PixelArtError.StencilTarget`.
- Shadow maps stay `Depth`; a caster draws with `casterState` (`dirShadowMap.ms`), its culling
  and no stencil.
- A frame samples a `DepthStencil` scene depth as it does a `Depth` one: a decal phase, the
  forward outline's mask and the pixel-art post pass with `DepthSource.DepthTexture` (refused as
  `StencilDepthSampled` until 2026-12-06). Each backend binds the depth aspect: WebGPU and Vulkan
  through a depth-only view the backend makes beside the attachment view (wgpu
  `texture_use_parameters` refuses a two-aspect binding), D3D12 through the
  `R32_FLOAT_X8X24_TYPELESS` SRV, Metal and GL by sampling the combined texture, which reads depth.
  `tests/integration/decal.ms` with `VOID_DECAL_STENCIL=1` (gate3d stage `decal`, web3d) and
  `forwardOutline.ms` with `VOID_OUTLINE_STENCIL=1` (web3d) pass on Metal (m1m), D3D12 and Vulkan
  (d87), WebGL2 (headless Chrome) and, decal only, Linux GL core (llvmpipe); 2026-12-06. The
  outline program skips by name on Linux GL: the window asks EGL and GLX for no alpha, as sokol_app
  does for an opaque window, so the screen it reads stores none. Not read
  back: the pixel-art post pass with `DepthTexture` on a stencilled renderer. The outline's own
  targets stay `Depth`.
- The screen: `SWAPCHAIN_LAYOUT` has `depth: Default`, which `stencilTargetRefusal` already
  refuses for a stencil, and void3d draws only its own screen materials there. WebGL2 creates
  its default framebuffer with neither depth nor stencil (`bridgeWeb.c:465-466`), WebGPU's
  swapchain depth is `Depth32Float` (`src/platform/web/window.c:134`).
- Checked on the CPU (`src/test/materialStencilCheck.ms`) and read back on Metal (m1m, msc `6db51a10`, 2026-11-11) by
  `tests/integration/materialStencil.ms` (gate3d stage `material-stencil`), whose unstencilled
  control fails.
- Read back on Metal, D3D12 (d87) and WebGL2 (m1m headless Chrome, in the web3d matrix) on
  2026-12-05, each with `VOID_STENCIL_CONTROL=1` failing. Before that the reference was never
  applied and the scene pass never cleared the stencil, so Metal passed on an undefined initial
  stencil while D3D12 and WebGL2 failed. The reference is pass state outside the pipeline key, as
  WebGPU's `setStencilReference` and Heaps' `selectMaterial` (`DX12Driver.hx:2516-2518`) keep it:
  `draw/drawItem.ms` applies the state's reference after its pipeline (the door skips an unchanged
  value and resets it to 0 at each pass begin), and the forward and pixel-art scene passes clear the
  stencil to 0 when their depth is DepthStencil. Pinned on the dummy device by
  `materialStencilApplyCheck`. The pixel-art renderer's stencil is not read back.

### PBR specular and the material colour transform (2026-11-04)

**Specular.** A pbr block carries Bevy's `specular_tint` (linear rgb) and `reflectance` in one
vec4 after the parallax steps (`gpu3d.ms` `PBR_SPECULAR`, `PBR_REFLECTANCE`; the block grows from
24 to 28 floats). The dielectric F0 is Bevy's `0.16 * reflectance^2` over the tint times the
reflectance (`pbr_functions.wesl:278-285`, `pbr_material.rs:1221`), and the three
`mix(F0, albedo, metalness)` sites (direct, flat ambient, environment) take it. `pbrBlock` writes
white and 0.5, so every existing material and glTF material reads 0.04 to the bit, Heaps' constant
(`PropsImport.hx:74`). glTF `KHR_materials_specular` is not parsed, so the importer keeps the
default. Not built: Heaps' `SpecularTexture`, a sampled map, because the door's 15 view slots
(`doorGpu/slots.ms` `DOOR_VIEW_SLOTS`, under WebGPU's 16 sampled textures per stage) are all named by
`gpu3d.ms`; it needs a slot freed or shared first.

**Colour transform.** `ProgramKey.withColorTransform()` (bit 21) runs Heaps' `ColorMatrix`
(`h3d/shader/ColorMatrix.hx:8-14`: the matrix on `vec4(rgb, 1)`, alpha from the whole colour)
then `ColorAdd` (`h3d/shader/ColorAdd.hx:8-12`, rgb) on the surface colour. Its 20 floats are
appended after the key's own block (`COLOR_TRANSFORM_*` at `colorTransformBase(key)`, written by
`material.ms` `appendColorTransform`), Bevy's `ExtendedMaterial` shape: no existing offset moves
and a material without the bit pays nothing. Where it runs follows hxsl's order: a pass's own
shaders modify `pixelColor` in the order they were added, and the light shaders the forward
`LightSystem.computeLight` prepends run after them (`hxsl/Linker.hx` `buildDependency`,
`h3d/scene/fwd/LightSystem.hx:81-105`); the pbr renderer reads `pixelColor` as its albedo
(`PropsImport.hx:41`). So the lit, pbr and pixel-art programs transform the tinted surface colour
before lighting and saturation, and the unlit programs their shaded colour before the dissolve
edge and the cutout.

- Declared for Lit, LitTextured and UnlitTextured in the core (plain, shadowed, normal target),
  the pbr plain and shadowed rows, and the pixel art's; a key that moves its UV or emits stops by
  name (`withColorTransform`), and a caster drops the bit (`castIn`).
- Checked on the CPU (`src/test/colorTransformCheck.ms`: identity and no add leave every program
  to the bit, a saturation matrix and an add match `materialColorMatrixRaw`; specular pins in
  `pbrLitCheck.ms`). Both read back on Metal (m1m, msc `6db51a10`, 2026-11-11) by `tests/integration/pbrSpecular.ms`
  (gate3d stage `pbr-specular`), whose control fails on each; D3D11, GL and the web builds have
  not run it.

### Mesh outline: Heaps' Outline as a second pass (2026-11-04)

An outline is the mesh drawn again, pushed out along its normals, in one flat colour, with its
front faces culled, so only the rim around the silhouette shows. Heaps writes it as a second pass
of the material with `h3d/shader/Outline.hx:13-23` added (`transformedPosition +=
transformedNormal * size`, `projectedPosition.z -= distance * projectedPosition.w`,
`output.color = color`) and its culling set to Front. Bevy core has no counterpart, so this is a
port of Heaps.

```ms
const block = outlineBlock({ size: 0.03, distance: 0.0005, color: black });
const material = addMaterial(context, { ...Material.outline(false), uniforms: reserved });
// write `block` into `reserved`, then:
const rim = addOutlineNode(scene, meshNode, material.value);
```

- `Program.Outline` over the Lit layout (`shader3d/outline.ms` `outlineVs`, `outlineFs`; block
  `gpu3d.ms` `OUTLINE_*`, 8 floats at slot 3, read by the vertex stage as the line program's is).
  `Material.outline(skinned)` is the opaque pass culling Front, depth written, no shadow cast.
  `outlineKey(true)` is the skinned row on `SkinLit`: the vertex reads the palette as `litVs`
  does, so a skinned node's outline follows its pose.
- `scene/meshNodes.ms` `addOutlineNode(scene, node, material)` is Heaps' `addPass`: a child of the mesh node
  that draws the same mesh, range, and for a skinned node the same skin geometry and palette.
  Heaps keeps several passes on one material; a void3d material has one pass and one block, so
  the second pass is a second node. A level-of-detail node is refused (`SceneError.MeshLod`), and
  an instanced node stops by name, because the child would draw other geometry.
- `distance` moves clip depth by a fraction of clip w, as Heaps does, rather than the render
  state's depth bias, whose units depend on the depth format and backend.
- The fragment writes the colour through the frame's tone map, as the line program does, so an
  HDR target receives it linear.
- Not built: an outline over the textured layouts (`LitTextured`, tangent, second uv set), where
  `pairProgram` refuses the pair with `VertexLayout`; the pixel-art preset and the forward normal
  target (`drawnIn` refuses both, `ProgramNotDrawn`). Each needs its rows in `programKeys.txt`.
- Checked on the CPU (`src/test/meshOutlineCheck.ms`, 9 tests: the instanced and skinned vertex,
  size and distance 0 against `litVs`, the tone-mapped colour, keys and layouts, the block, the
  material, the child node). Read back on Metal (m1m, msc `6db51a10`, 2026-11-11) by `tests/integration/meshOutline.ms`
  (gate3d stage `mesh-outline`), whose no-outline control fails; other backends have not run it.

### Per-material cube reflection, as built (2026-12-05)

Heaps' `h3d/shader/CubeMap.hx:10-20` multiplies the surface colour by a cube texel along the
normal, or along the reflected view. It needed a material view slot and a sampler slot, and the
door stopped at 15 views and 8 samplers. Only the door's own constants did (`doorGpu.ms`,
`doorWords.ms`, `shader/layout.ms`); sokol at `2e75443d` has 32 view and 12 sampler slots
(`sokol_gfx.h:2184-2185`), and WebGPU's default per-stage limits are 16 sampled textures and 16
samplers. The door now has 16 and 16; Metal's stage samplers went from sokol's 12 to Metal's 16.
`ProgramKey.withCubeMap(reflection)` on Lit and LitTextured multiplies the tinted surface colour,
before the colour transform and lighting, by the material's cube (`Material.texture15` view,
`sampler8`) along `n` or `reflect(-normalize(camera - position), n)`, with plain and shadowed rows;
it stops by name on the colour transform. Pinned by `cubeReflectionCheck` and
`doorLastSlotCheck` (red with the limit back at 15), and read back by
`tests/integration/cubeReflection.ms` on Metal (m1m), D3D12 (d87) and WebGL2 (headless Chrome, in
the web3d matrix): normal and reflected colours equal their references, and the control fails on
each. Heaps' `SpecularTexture` takes the same slots (below).

**Distance fog (2026-12-24).** `fog.ms` `DistanceFog`, set by `renderer/settings.ms` `setFog`, is Bevy's
(`bevy_pbr/src/fog.rs`, `render/fog.wesl` and `apply_fog` of `pbr_functions.wesl:868` at `451aa55b1`),
since Heaps has froxel fog alone (`h3d/scene/pbr/Froxels.hx`): four falloffs by the
distance from the eye, and a glow around each directional light that the sun's shadow cuts. The mesh
programs, the physical one and the decals mix it before the tone map.
- *A branch on a uniform, not a program.* Bevy compiles `DISTANCE_FOG` in; here it would double the lit
  rows of `programKeys.txt`. A frame without fog pays one test a fragment, and an unlit surface now always
  carries its world position between the stages. Not measured on a phone.
- *The fog's colour is what shows.* Bevy mixes after the exposure. The mix here is before it, so
  `writeFog` divides the colour by the exposure and an HDR frame, exposed after blending, gets the same.
- *A light's glow uses the power it lights a surface with*, which is not Bevy's illuminance ("pi factor").
- *Left out of it*: particles, billboards, lines, outlines, the sky, everything drawn over the tone map, and
  a surface whose flags hold `MATERIAL_UNFOGGED` (Bevy's `fog_enabled: false`). An additive surface adds the
  fog's colour, as Bevy's does.
- The pixel-art preset keeps its own depth fog, and `setFog` refuses it.
- `fogCheck` runs the shader on the CPU; `tests/integration/fog.ms`, a row of `msc build readback`, holds a floor at three
  distances under three falloffs, and an unfogged wall, to the shares worked out from the formulas. It has not run yet.

**Cube maps on every surface program (2026-12-23).** `withCubeMap` also takes UnlitTextured and the pbr Lit and
LitTextured keys, and the pixel-art preset and a frame with a normal target draw all of them but pbr: 54 rows more in
`programKeys.txt`, plain, shadowed and Pcf5. An unlit program multiplies its texel before the colour is decoded, where the lit
ones multiply the tinted surface, so a textured surface equals the same program over a texture multiplied beforehand; pbr
multiplies its base colour, as Heaps' shader multiplies `pixelColor`. `UnlitBindings` reads the cube at the slots `LitBindings` does.
A reflection starts at the eye, so a frame drawing one before `setCameraPosition` is refused, as a pbr one is
(`programKeyCheck`). `cubeReflectionCheck` runs both presets' fragment stages on the CPU; `cubeReflection.ms` draws a lit, a pbr (a plain textured
one in pixel-art) and an unlit surface beside their references in both presets, and is a row of `msc build readback`: Metal (m1m), D3D12
(d87), Vulkan (d87, Radeon, over a9a5d2917) and WebGL2 (headless Chrome) pass and their controls fail on every surface. Not built: skinned, cutout, moving, emissive and
normal-mapped keys with a cube.

**Specular texture (2026-12-05).** `ProgramKey.withSpecularTexture()` (bit 25) scales a textured pbr
key's specular tint by a texel of the material's 2d texture at view slot 15 and sampler 8, the
cube-map slots (`material.texture15`, `sampler8`): Heaps' `SpecularTexture` is
`specColor *= texture.get(calculatedUV).rgb` (`SpecularTexture.hx:11`), and void has no legacy
specular, so the texel scales the tint that feeds the dielectric F0, as Bevy's
`reflectance *= specular_tint` (`pbr_fragment.wgsl:300-325`). `pbrShade` carries that one tint and
reflectance; the plain pbr programs pass the material's. No key reads both uses of the slot: each
option refuses the other by name. Declared on LitTextured pbr,
plain, shadowed, cutout and cutout-shadowed; Heaps' PbrMaterial reuses `specularTexture` as the
metal/rough map, which is `withPbrMaps`. Pinned by `specularTextureCheck` and
`tests/aborts3d/cases/specularTextureCases.ms`; `tests/integration/specularTexture.ms` reads back a
black/white texture on Metal, D3D12 and WebGL2 (the black half has no highlight; the control without
the texture draws both). Not built: skinned, normal-map, pbr-maps and emissive specular rows.

**Forward specular (2026-12-07).** `ProgramKey.withForwardSpecular()` (bit 26) and
`appendForwardSpecular(values, key, color, amount, power)` give a lit material Heaps' forward
specular: each light adds `color * specColor * pow(max(dot(reflect(-l, n), v), 0), specPower)` to its
diffuse (`DirLight.hx` and `PointLight.hx` `calcLighting` with `enableSpecular`), `specColor` being
`specularColor * specularAmount` (`BaseMesh.hx:78-79`, defaults white, 1 and 50), and the sum is
multiplied by the surface colour as `AmbientLight.hx` multiplies `lightPixelColor`. One vec4 after the
plain block holds it (`FORWARD_SPECULAR_*`); the pbr, moving, emissive, colour-transform and mip-bias
keys refuse it by name. It runs in the core's `litShade` and in the pixel-art `toonShade` alike, the
highlight added after the toon step, so a pixel-art character under the toon ramp shows it. Declared
on Lit and LitTextured, core and pixel-art, plain, shadowed, skinned and skinned-shadowed (16 rows).
Not built: the per-light switch, so every light lights a specular material, and the positioned light's
highlight takes its window (`forward-specular-every-light` in `tests/PENDING3D.md`); cutout,
normal-map and normal-MRT rows. A glTF material's roughness is not mapped to a power: the app chooses
the power, as an app porting a URP or glTF material already chooses its look. Pinned by
`forwardSpecularCheck` (the CPU-run fragment against the formula, both presets, directional and point).

**A shader's resources counted per kind (2026-12-05).** The device refused a shader module with
more than 16 resources in all, views, samplers and storage together, so eight keyed programs
(`litTexturedPbrEmissiveMapsNormalMap{,Cutout}Shadowed{,UvB}{,Parallax}`, 17 resources) were
refused when a material selected one. WebGPU counts per kind and per stage (Dawn
`src/dawn/native/BindingInfo.cpp:174-235` `ValidateBindingCounts`; `Limits.cpp:76-79`: 16 sampled
textures, 16 samplers, 8 storage buffers, 4 storage textures; `:133`: 1000 bindings a group).
`shaderStageRefusal` (`webgpu/types.ms`) now counts each kind per visible stage against the
device's reported limits and names the one passed; a bind group holds up to 64 entries
(`GPU_MAX_BIND_GROUP_ENTRIES`, void's own bound under 1000), each backend reports 16 per kind
(`GPU_MAX_STAGE_BINDINGS`), and the wgpu and Vulkan natives hold 64 entries and refuse more by
name. Backend caps read: Metal 128 textures, 16 samplers, 31 buffers; D3D12 128 SRV, 16 samplers,
8 UAV; GL 16 units and 16 pairs. `programResourceCountCheck` (no keyed program refused) and
`webgpuValidateCheck` (16 textures plus 16 samplers accepted, a 17th texture refused naming its
limit) go red on the old rule; `tests/integration/pbrCrowdedKey.ms` draws a 17-resource key on
Metal. The wgpu and js backends' per-shader resource arrays were also written past their 8 slots
unchecked; they are sized by the bound and stop naming the shader.

### Float, array and 3D images in the door (2026-12-05)

`PixelFormat` gains R16f, R32f, Rg16f, Rg32f, Rgb10a2 and Rg11b10 as render targets; a target in
a format the device cannot render stops by name (`requireRenderable`; GLES3 needs
`EXT_color_buffer_float`, folded into the GL backend's renderability, D3D12 asks
`CheckFeatureSupport`). `makeArrayImage` and `makeVolumeImage` upload a 2d-array or 3d image and
give its view; a 3d render target is not offered, as Vulkan refuses a 3d slice attachment
(`vulkan/pass.ms`). Like `makeDataImage`, a size or format the call cannot make returns 0. A
filtering (`float`) binding over an r32/rg32/rgba32 float view is refused on a device without
`float32-filterable`, as wgpu-core does (`device/resource.rs:4136-4180`); declare it
`unfilterable_float` with a non-filtering sampler or check `Feature.Float32Filterable`. Pinned by
`doorFloatTargetCheck` (Metal readback of R32f, Rg16f, Rg32f and R16f values),
`doorArrayImageCheck`, `doorVolumeImageCheck` and `tests/integration/doorImages.ms` (Metal, control
fails); web3d stays 44 of 44 with the rule. Not run: D3D12, GL native and Vulkan readbacks of the new
formats; uploaded 2D R32f/Rg32f data images (`makeDataImage` still takes Rgba32f and Rgba32ui).

### Mip bias per material: Heaps' lodBias (2026-12-05)

Heaps sets `Texture.lodBias` per texture and forwards it into sampler state (`Texture.hx:46,101-109`,
`GlDriver.hx:748`); WebGPU's sampler has only `lodMinClamp` and `lodMaxClamp`, and sokol has no bias.
Bevy carries a mip bias as a uniform and samples with `textureSampleBias` (`view.wgsl:64`,
`pbr_fragment.wgsl:212`). void does the same per material: `ProgramKey.withLodBias()` (key bit 24)
appends one vec4 after the material block (`appendLodBias` in `material.ms`), and the lit programs
sample the base texture and normal map, the unlit ones the base texture, with the bias. A key
without the bit keeps its block and program text byte for byte. It is refused by name on pbr,
moving, emissive, colour-transform, cutout (its shadow caster would cut at another level),
cube-map, premultiplied, skinned and untextured keys. Pinned by `materialLodBiasCheck`; read back
by `tests/integration/materialLodBias.ms`, unlit and lit (`VOID_LOD_LIT=1`), on Metal, D3D12 (d87)
and WebGL2: bias 0 draws mip 0, bias 2 draws mip 2, and the control fails on each. A biased program
samples once plainly and then with the bias; the shader macros cannot pick the call by key without
changing every textured program's text, and the plain sample is dead code a shader compiler drops
(judgment, not measured).

### GPU acceptance of the built features (2026-12-05)

Every void3d program under `tests/integration` was built `--release` and run once on Metal (a2be085d;
the capture entries on m1m) and on D3D12 (d87, windowed), in its pixel-art and preset variants with
each control failing; the six frame programs through generated capture entries; web is the web3d
matrix (57 WebGL2 runs and the WebGPU campfire since 2026-12-05) plus a WebGL2 run of 26 more. The
reds it found are fixed and landed the same day: keptRows on D3D12 (structured buffer views),
materialStencil on D3D12 and WebGL2 (reference and clear), drawFrameStats (its expectation predated
the skip of a still-bound material block, `d56d2ec5`), bothLayers on Windows (it imports the host),
screenColour on Windows (a 64x64 request gives 120x64, as sokol_app, so it asks 128x64), and five web
programs that timed out or exited unseen (canvas sizes, `voidCaptureExit`). lightShadows on WebGL2 failed twice
over: the GL backend made any square six-layer texture a cube map although it was declared a
2d-array (GLES3 has no texture views, so a texture keeps one target), and the cube lookup read GL's
stored `(z + 1) / 2` as 0..1; void draws six 2d-array layers and picks the face itself
(`cubeFaceOf`), so Bevy's `texture_depth_cube` fallback for a missing cube array does not apply.
The GL texture keeps its declared target; since 2026-12-24 GL stores clip depth 0..1 as the others do,
so no lookup undoes a mapping; WebGL2, Metal and D3D12 read back
spot, point, rectangle and capsule shadows and PCF. Still red or never run,
by name: viewSamples, deviceLoss3d (native only); gltfColour, gltfFrame, viewTeardown, the
six frame programs and bothLayers on the web (need a file or a native entry); the gate3d
capture baselines; mixedFrame's `VOID_GPU_REGISTRATION` variant; GL core readbacks on Windows: on d87
every `-d:voidGlCore` program builds and stops at start because the driver lacks
`WGL_ARB_create_context_robustness` (`windowGl.c` refuses it), and no other Windows host has GL.
GL core reads back on Linux (rtx, llvmpipe through EGL under Xvfb, 2026-12-06; recipe in
docs/TESTING.md): cascadeClamp, materialStencil and dirShadow pass, their controls go red.
Vulkan reads back on d87 (RX Vega, 2026-12-06): cascadeClamp, materialStencil, dirShadow and keptRows
pass, and the cascadeClamp and materialStencil controls go red. A Windows build takes the backend's
C macro from `-d:voidVulkan` or `-d:voidGlCore` alone (`src/host/gpu.ms` `@passC`).

### Wireframe (2026-12-05)

`Material.withWireframe(true)` sets the main pass's `RenderState.wireframe`, as Heaps sets
`mainPass.wireframe` (`h3d/mat/Pass.hx:49`); the shadow pass stays filled. WebGPU has no polygon
mode; it rides `primitive.polygonMode = "line"` behind the native-only feature
`polygon-mode-line`, as wgpu's `POLYGON_MODE_LINE` that Bevy's wireframe plugin uses
(`bevy_pbr/src/wireframe.rs:355`): Metal `setTriangleFillMode`, D3D12 `FillMode = WIREFRAME`
(Heaps' DX12 driver stays solid; void draws lines), Vulkan `VK_POLYGON_MODE_LINE` with
`fillModeNonSolid`, desktop GL core `glPolygonMode(GL_FRONT_AND_BACK, GL_LINE)` set per pipeline
when it changes (wgpu-hal `gles/queue.rs:1510`, advertised only when not ES, `adapter.rs:638-640`;
`wireframeGlCheck`, gate `wireframe-gl`, red with the mode forced to fill on d87 GL core). Browser
WebGPU, GLES3 and WebGL2 do not advertise it, and a pipeline made with
it there stops naming the feature; there is no filled fallback. The prewarm key text is
`pipelines-4` with a `wireframe` field. `wireframeCheck` reads back a triangle on Metal and D3D12
(WARP): the centre keeps the clear colour and the edges are coloured, and a filled control colours
both. Not run: a Vulkan readback, and a void3d frame drawing a wireframe material.

### Static and mixed shadows (2026-11-04, spots and cubes 2026-12-24)

A shadow map can cache the shadows of what never moves and draw only what does, Heaps'
`h3d/pass/Shadows.hx:3-8` `RenderMode` on `DirShadowMap` (`:255-360`), `ProjectedShadowMap` and
`PointShadowMap`. Bevy has no counterpart,
so this is a port of Heaps.

```ms
const ground = Material.plain(Program.Lit, state, Phase.Opaque)
	.withShadows(ShadowCasting.On, true).withStaticShadows(true);
sun.setShadowMode(ShadowMode.Mixed);
// after a static caster moved, or the sun turned:
sun.invalidateStatic();
```

- `Material.withStaticShadows(true)` is Heaps' `Material.staticShadows`, which marks the shadow
  pass `isStatic` (`h3d/mat/Material.hx:29,88,108`). `passList/collect.ms` `collectCasters` takes a
  `CasterSet` (`All`, `StaticOnly`, `DynamicOnly`), Heaps' `filterPasses` (`Shadows.hx:98-140`).
- `ShadowMode.Static` draws the static casters into a cached depth target (`staticTarget`) when
  `redrawsStatic` (never drawn, `invalidateStatic`, a new mode, a new size, or a lost context),
  and every frame samples it. `ShadowMode.Mixed` starts each frame's map from the cached one and
  draws the other casters over it, from the cached light view. Heaps merges two maps with
  `MinMaxShader` into a third; here the cached depth is drawn into the frame's map by a
  fullscreen pass that writes depth from it (`shadowCopy.ms`, compare Always), and the dynamic
  casters depth-test against it, the same minimum with one target fewer. The door has no
  texture-to-texture copy (`src/gpu`, gpu-ms's); once it has one that WebGL2 also serves, the
  pass can become a copy.
- The cached light box fits every static caster whatever the camera sees
  (`staticShadowBounds`), as Heaps' `calcShadowBounds` does outside Dynamic.
- Heaps computes the cached part only when asked (`computeStatic`, `needStaticUpdate`); here the
  first frame of a cached mode draws it, and `invalidateStatic` is `needStaticUpdate`. Heaps'
  `None` is a map not attached. Cascades stop by name in a cached mode.
- A spot or cube map holds several lights' layers and keeps, for each, the view it was drawn from
  (`staleLayers`), so a light that moves, starts casting or takes another's layer draws its own
  layers again and nothing else. Heaps keeps a map a light and waits for `needStaticUpdate`, which
  leaves a moved light its old shadow. A light that moves every frame gains nothing from it in Mixed.
- Checked on the CPU (`src/test/staticShadowCheck.ms`, 5 tests: the material flag, each caster
  set with a non-casting control, the modes' frame casters, the redraw state, the cached box
  against the view-fitted one; and since 2026-12-24 the passes a spot and a cube map take as lights
  move, come and go). The depth-writing copy is the first program here with a
  `fragDepth` output. Both modes read back on Metal (m1m, msc `6db51a10`, 2026-11-11) by `tests/integration/staticShadow.ms`
  (gate3d stage `static-shadow`), whose Dynamic control fails on each; other backends have not
  run it.

### Trail: CPU history and ribbon checkpoint

Apps sample a world pose/time into standalone `Trail` state and obtain `MeshData` through
`buildTrailMesh`; the host owns visibility, pause/elapsed-time policy and upload/materials.
Geometry is **world-space**: submit with an identity model, not the sampled object's transform
again. No Scene node kind, texture resolver, serializer, renderer or shader was added.

Primary `h3d/scene/Trail.hx::sync` supplies strict movement thresholds, retained pending
endpoint, capped 20-way Bezier subdivision, normalized quaternion slerp, strict expiration,
zero-width tail replacement, age/width/UVs and connectivity. Y/Z mapping follows the existing
Heaps-to-Void particle frame; normals and rotation follow it too. Existing `MeshData`'s
12-float LitTextured format, white RGBA, index promotion and bounds own the output contract.
No instance float, ProgramKey bit or preset shader change is required for that CPU format.
Positive duration/movementMax and finite representable poses/corners are explicit Result
gates; nonfinite or overflowing geometry is not published.

Actual missing-module red1 preceded implementation. Installed binary/support `afcd22f19`:
native **311/311**, CLIJS **73/73**, actual Haxe Heaps oracle **14/14**, **120 fields**;
C/JS values exactly equal, max Heaps delta **1.6671231717335644e-7** within the predeclared
`1e-5` numeric tolerance (strict history rows use zero). Cases include noncollinear curvature,
changing orientation, all three half-turn extraction branches, angle, thresholds, TTL,
pending/clear, normals, UV and indices. The reference runs actual `Trail.sync`; only
DynamicPrimitive's GPU `flush` is intercepted, and an empty host context supplies time and
visibility. No reference algorithm is copied into that capture adapter. Inactive pending
coordinates are not compared. Three inspected/executed reference files were byte-equal.

Receipts `out/m6Trail*Afcd22f1920261021*`, kept generated oracle packets under
`out/tmp/trail/oracleRetry{1,2}/`; SDK unchanged. Final changes after Retry2 are two formatting
wraps using existing syntax, checked at <=100 columns; numerical evidence scope is unchanged.
The writer currently allocates fresh CPU mesh arrays; no frame-cost/performance claim.
No whole-index, gate3d, upload, GPU pixels, web/device or land acceptance for this row.

### Trail drawn through a dynamic mesh (2026-11-04)

A trail is now a scene node. Before, an app got a `MeshData` from `buildTrailMesh` and had to
upload and draw it itself; now it samples as before and writes the ribbon into the node once a
frame, and `beginFrame`'s existing `uploadDirtyMeshes` sends it to the GPU:

```ms
const reserve = try trailVertexReserve(trail.settings);
const mesh = try addDynamicMeshData(context, try trailMeshData(reserve));
const material = try addMaterial(context, Material.trail(texture));
let drawn = try addTrailNode(scene, mesh, material);
// each frame:
const _points = try sampleTrail(trail, emitterWorld, time);
const _elements = try writeTrailNode(scene, drawn, trail, time);
```

- The mesh is Heaps' `DynamicPrimitive`: `trailVertexReserve` is `Trail.sync`'s
  `nextPOT(ceil(duration * 60) * 2)` vertices, and `trailMeshData` fills that many vertices with
  `Trail.sync`'s index pattern over all of them. A ribbon of `n` points is then the first
  `2(n - 1)` vertices and the first `6(n - 2)` indices, so a frame rewrites the vertex head
  (`setMeshVertices`) and the node's draw range (`setMeshRange`), and the index buffer never
  changes. Two points or fewer draw a range of 0, as Heaps disposes its buffer. A ribbon past the
  mesh moves the node to a new dynamic mesh of `max(reserve, needed)` vertices, as
  `DynamicPrimitive.flush` reallocates; this growth path makes a GPU buffer and is not run
  headless.
- The node sits under the root with an identity transform, because the ribbon is in world space
  (`Trail.draw` sets `absPos.identity()`). It takes the caller's hold on the mesh, so removing
  the node frees the mesh. Bounds, culling and picking read the ribbon, whose bounds the write
  copies; the stale tail beyond the range is never drawn or picked.
- `Material.trail(texture)` is `getDefaults("trail3D")`: alpha blended, both faces, lit, no
  shadow cast or received, on the existing `litTextured` program (no new program, no regen). The
  texture is sampled at (age, side), the ribbon's UVs. Heaps draws an untextured trail with the
  colour alone; here a trail always names a texture, so pass `textureGen` `fromColor` white for
  that look.
- Checked on the CPU (`src/test/trailDrawCheck.ms`, 5 tests): reserve sizes, the template's
  index pattern against `buildTrailMesh`, the mesh head and bounds equal to the ribbon after two
  writes and stale after ageing, the draw range, a two-point trail leaving the mesh untouched
  (negative control), the hold taken and released, a non-trail mesh refused, and the material
  through `addMaterial`. A mutation that skips the vertex write turns the check red. Two writes, the
  second through a grown mesh, read back on Metal (m1m, msc `6db51a10`, 2026-11-11) by `tests/integration/trailDraw.ms`
  (gate3d stage `trail-draw`), whose unwritten control fails; other backends have not run it.

### Interactive: pointer events over picking (2026-11-04)

Before, an app had `pickNearest` and turned a hit into behaviour itself. Now it registers
interactive nodes and hands each frame's pointer input to `dispatchPointers`, which answers the
events Heaps' `Interactive` callbacks receive, in Heaps' order:

```ms
const interactives = Interactives.create();
setInteractive(interactives, scene, door, { ...InteractiveSettings.defaults(), priority: 1 });
// each frame, with the host's pointer input:
const events = try dispatchPointers(interactives, scene, pointerCamera, inputs);
for (const event of events) {
	if (event.kind == InteractiveEventKind.Click && event.target.index == door.index) { open(); }
}
host.setCursor(interactives.cursorOf(0));
```

- The order is `hxd.SceneEvents.emitEvent` over `Scene.handleEvent`: the hits of the highest
  `priority` only, nearest first (`pickEachOn`, the nearest hit per pickable owner); each is
  delivered as `Interactive.handleEvent` does, and the walk stops at the first node that does not
  set `propagateEvents`. A node with `cancelEvents` gets the event and is skipped as if not hit.
  A move sends `Move`, then `Out` to nodes no longer under the pointer (last hovered first), then
  `Over` to new ones. `Push` and `Release` honour `enableRightButton`; a release on the pressed
  node adds `Click`, and every node pressed and released elsewhere gets `Release` with `outside`
  set and then `ReleaseOutside`. A pointer that did not move this frame is checked again at its
  place (`Check`), so a node moving under a still pointer gets `Over` and `Out`; `Leave` (the
  window's out) sends `Out` to all.
- `shape` is Heaps' `Interactive.shape`: how far along a ray, in the node's own space, the node is met,
  in place of its triangles. A thin log takes a fat capsule, a skinned body a few capsules with no
  skinning on the CPU, a trigger with no mesh a box:
  `{ ...InteractiveSettings.defaults(), shape: (ray) => box.rayIntersection(ray) }`. `preciseShape`
  orders several shapes met at once, and one whose precise shape is missed comes last
  (`Scene.rayCastEventTargets`).
- State is per pointer, as bevy_picking keeps its hover map and button state per `PointerId`;
  Heaps has one mouse. `propagateEvents` is Bevy's `!Pickable.should_block_lower`. The cursor is
  the first hovered node's (`selectCursor`), from Void's own `MouseCursor`.
- `InteractiveEvent.point` is the world hit point (Bevy's `HitData.position`); Heaps' `relX/Y/Z`
  are that point in the interactive's space (`scene.globalToLocal`).
- Focus (`focus`, `blur`, `hasFocus`; `SceneEvents.hx:105-139`, `Interactive.hx:210-226`): `focus`
  answers `Focus`, and when another node holds focus first `FocusLost` to it, then `Focus` to the
  new one; a node with `cancelEvents` refuses both (Heaps reads `e.cancel`, which
  `Interactive.hx:154-155` sets from `cancelEvents`), so it neither takes focus nor gives it up.
  A node that is not a live interactive takes no focus, as an `Interactive` without a scene
  does (`Interactive.hx:211`). A push that reaches no focused node blurs (`SceneEvents.hx:151,
  228, 247`), so a push on the focused node keeps focus. Focus is one per `Interactives`, not per
  pointer, because a key belongs to no pointer. A removed or freed focused node loses focus with
  no `FocusLost` (`SceneEvents.hx:74-76`); a node hidden, or under a hidden parent below the root,
  is blurred with `FocusLost` at the start of the next dispatch that carries a key or wheel, or at
  its end (`SceneEvents.hx:131-139, 331-335`, `Scene.hx:122-129`).
- Keys: `dispatchKeys` takes `KeyInput` (`KeyDown`, `KeyUp`, `Text` with a pointer's last
  position) and answers `KeyDown`, `KeyUp` and `TextInput` events with `keyCode` and `charCode`.
  Key, text and wheel go to the focused node first (`SceneEvents.hx:153-161`); it consumes them
  unless its settings have `propagateEvents` or `cancelEvents`, which let the event on. With no
  focus a key takes the picking path at the input's position, as Heaps' events carry the mouse
  position (`Window.hl.hx:476`) and `Scene.handleEvent` does not look at the kind.
- Capture (`startCapture(interactives, scene, node, pointer)`, `stopCapture`, `isCapturing`;
  `SceneEvents.hx:357-366, 385-395`): Heaps takes a callback; here the capturing interactive is
  the callback and receives the raw `Move`, `Push`, `Release`, `Wheel`, key and text events with
  `screenX`/`screenY`, with no click, release-outside or hover work. The capture runs before focus
  and picking, and it consumes an event unless the node's `propagateEvents` is set (Heaps: the
  callback leaves `e.propagate` set). `pointer` is Heaps' `touchId`, `ANY_POINTER` its null; the
  window-out `Leave` is not offered to a capture. While a capture is set no `Check` runs.
  `startCapture` over another capture and `stopCapture` answer `CaptureCancel` for the old one
  (Heaps' `onCancel`); a release does not end a capture. A removed or freed capturing node ends the
  capture without `CaptureCancel` where Heaps keeps its callback; starting a capture on a node
  that is not a live interactive stops with an error naming the call.
- Not built: `allowMultiClick` and the one-click-per-frame guard, scene-wide listeners for
  unhandled events, `interactiveOffset`, a collider shape other than the meshes under the node
  (`preciseShape`, `bestMatch`). Reading window input stays the host's.
- Checked on the CPU through a real camera ray (`src/test/interactiveCheck.ms`, 23 tests): over
  and out on move, the still-pointer check and leave, click on one node against release elsewhere
  (no click) and on nothing, the right button, a front node blocking the one behind against
  propagate, cancel and priority, the wheel on a node and on nothing, two pointers' own hover and
  press, a removed and a freed node leaving the lists without `Out`, then focus and blur (order,
  refusal by `cancelEvents`, a push on and off the focused node under two pointers, hidden and
  removed focus), key and wheel routing with and without focus, and capture (raw events, no
  `Check`, replaced and stopped, one pointer, propagate, removed node). Mutations that keep
  walking past a blocking node, that forget which node was pressed, or that break any of those
  orders turn it red.

### Retained light color: native/reference checkpoint

`setLightColor` follows the existing light-kind/liveness gate and stored RGB packet.
Primary Heaps `scene/fwd/{PointLight,DirLight}.hx::set_color` assigns the shader color;
Bevy's public PointLight color is secondary source-only. Actual Haxe/Node Heaps and native
Void `collectLights` agree on all **3 rows / 9 RGB fields exactly**: point color, black,
directional signed/HDR color. This is numeric shader-color correspondence, not reference
identity, gamma conversion or rendered-pixel/performance acceptance. The five relevant
inspected/executed Heaps light/shader files were byte-equal.

Historical M6 missing-export red1 preceded its setter. Installed binary/support `afcd22f19`:
native **303/303**, old Scene **344/344**, and all **four expected misuse aborts** pass.
CLIJS unit/oracle and unchanged old Scene stop before logic at `DOOR_UNIFORM_SLOTS`.
A minimal import of Door from then-main **`72c8aacf`** gives C **300/300**, JS the same
startup failure: the existing `ca53522d` provider gap, not a new light regression. Decision10
(provider versus explicit deferral) remains person-owned/open: **no JS acceptance or waiver**.
Retry1's abort build succeeded but its Python relative executable path failed to launch;
Retry2 uses the same executable's absolute path and verifies all four named messages.
Receipts `out/m6LightColor*Afcd22f1920261021Retry{1,2}*` preserve both attempts; SDK unchanged.

Prefix2 keeps upstream `69459fee`'s identical setter and `628c1d03`'s point/directional
coverage, not a second implementation. Its additional unit file retains only value-copy
and hidden/visible cases, plus the Heaps oracle and four misuse fixtures. Historical counts
above belong to the original M6 checkpoint; prefix2 integration verification is separate.

## Reference

- [HEAPS.md](HEAPS.md) — `h3d.scene` / `h3d.mat` object and material model.
- [SCENE-SCALE.md](SCENE-SCALE.md) — how node data is typed and grouped (used here for types only, not storage).
- `~/projects/oryol` — module discipline + the `Gfx` tier that sokol_gfx descends from.
- Same scope discipline as void2d: a thin render layer, **not** a scene graph engine / ECS / physics. Higher-level game systems are layers above, pulled in per use case.


## Instance runs bounded, picked and partly written (2026-12-07)

Answers neon's `.inbox/void/2026-10-22-instanced-ordinary-meshes.md`. A MeshInstances stream keeps the rows it
was last written on the CPU (`DrawContext.streamRows`, `streamRevisions`), as a mesh keeps its MeshData, and
three things read them:

- **Bounds and culling.** A node drawing an `InstanceRun` is bounded by its mesh bounds placed at each row
  of the run, recounted when the stream's revision moves (`scene/instances.ms` `syncInstanceBounds`), as Heaps'
  `Instanced.addInstanceBounds` grows the batch bounds per emitted instance (`h3d/prim/Instanced.hx:33-37`).
  The draw item is culled by that box, unless the node has a culling collider, which wins as in Heaps. A
  stream with no kept rows leaves the node unculled, as before. `subtreeBounds` reads the same box.
- **Pick.** `pickedInstance(scene, ray, hit)` names the row of the hit node's run the ray meets nearest,
  counted from the run's first row, as three.js `InstancedMesh.raycast` reports `instanceId`; `PickHit` is
  unchanged, so a caller that builds one keeps compiling.
- **Partial writes and rebuild.** `writeStreamRows(context, stream, first, rows, count)` uploads only those
  rows (`updateBufferRange`, WebGPU `writeBuffer` at an offset). One write a frame, whole or partial, because
  the device refuses bytes rewritten in the frame that wrote them (`webgpu/validate.ms`
  `bufferRewriteRefusal`); a second is `StreamError.WrittenThisFrame`. A context change (`rebuildMeshes`)
  and a growth (`reserveStream`) refill the buffer from the kept rows, so a stream written once survives
  both.

Pinned by `sceneInstancesCheck` (culling by row bounds and its recount, `subtreeBounds`, pick per row) and
`meshInstancesStreamCheck` (dummy device: a partial write changes only its rows, once a frame; a context
change and a growth keep the rows). `tests/integration/meshInstances.ms` draws three rows in one draw, moves
row 1 by a partial write in the next frame, and picks row 2: read back on Metal, D3D12 and WebGL2, and the
control without the partial write fails. Cost: the kept rows are 64 bytes an instance; a whole write copies
them once more on the CPU.

## glTF texture mips (2026-12-22)

A glTF sampler's mipmap filter is kept (`TextureData.mipFilter`), and a sampler that names no `minFilter`
reads trilinear mips, as three.js does (`GLTFLoader.js:3380` @ 61de141); Godot's importer turns mips on for
every glTF image too (`gltf_document.cpp:2291` @ e7cfa29). A file holds only the first level, and on the web a
decoded image never reaches the CPU, so the GPU draws the others: the upload allocates the full chain and
fills level 0, and the next `beginFrame` draws each level from the one before (`mipGeneration.ms`), after a
context rebuild too.

- **Colour averages decoded, data as stored.** One-texel black and white checks average to 188, not 128.
  A texture only normal, metal-rough or occlusion roles read is data (`TextureData.dataTexels`).
- **A program reads its maps through the base texture's sampler**, so a white stand-in the loader makes takes
  the mip filter of the maps beside it.
- **Outside glTF nothing changes**: `mipFilter` is None unless the caller sets it. The cost where it applies is a
  third more GPU memory for the texture and one small pass per level, once.

Pinned by `mipGenerationCheck` (each level read back), `gltfMaterialCheck` (sampler codes, roles) and
`tests/integration/mipFrame.ms` (a minified quad; `VOID_MIP_OFF=1` is the control).

## glTF physical materials, lights and variants (2026-12-22)

```ts
usePhysicalMaterials();                    // src/void3d/physicalMaterial.ms, once, before the first load
const car = loadGltfFile("car.glb", GltfMaterialImport.Pbr);
showGltfVariant(scene, data, assets.bindings, nodes, gltfVariants(data)[1]);
```

- **A material pays only for what it has.** The import asks whether a stock key draws the material whole
  (`gltfPhysicalRead.ms` `fitsStock`); only one that needs more gets a `GltfPhysical` and the physical family, an
  `AppMaterialFamily` over the stock rows of a pbr surface with a normal map and a second uv set. No stock block or
  program grew for it, and a program that never calls `usePhysicalMaterials` links no part of it.
- **The shading is three.js's MeshPhysicalMaterial** @61de141, chunk by chunk (`physicalShader.ms`). One block of 120
  floats (WebGL2 promises 224 vectors to a fragment stage), and seven maps in the slots the stock roles have, so a
  frame still holds 16 views. Two roles of one map with one transform share a slot.
- **Glass reads a copy of the scene.** The preset splits its pass after the opaque items and the sky when an alpha
  item reads the copy, and draws its mips (`sceneCopy.ms`, WebGLRenderer.js `renderTransmissionPass`). A frame without
  glass has the passes it had. As in three.js, glass does not see glass.
- **A glTF light falls with the square of the distance** (`LightInstance.inverseSquare`, written as a negative range in
  the light's record), with three.js's window at its range and its soft cone, in both presets: the pixel-art ramp
  steps the energy that window leaves. Other lights keep Heaps' falloff.
- **LINES and POINTS are quads one pixel wide** through `Program.Line`, whose block says a pixel size of 0 for "the view's own".

Ceilings: under LDR, transmission sees the scene after its tone curve; the back faces of double-sided glass are not
drawn first; the pixel-art preset and the outlined frame refuse a physical material, as they do a stock pbr one; a node mirrored later by an animation or by the app keeps its winding; POINTS
and LINES take no texture, mask, morph or skin.

Pinned by `gltfPhysicalCheck`, `gltfDocumentCheck`, `physicalShaderCheck` (each lobe against numbers worked out apart)
and `physicalMaterialCheck` (dummy device). `tests/integration/physicalMaterials.ms` draws nine materials and holds
them against three.js 61de141, whose colours `web/physicalThree.html` printed from the same document: on Metal, WebGL2 and
WebGPU alike the seven that a KHR extension shapes are within 2 of 255, a plain dielectric within 3. A plain metal, drawn by
the stock pbr program, is up to 21 of 255 darker (Metal, 2026-12-23): its visibility term differs, and it has no multiple
scattering.
