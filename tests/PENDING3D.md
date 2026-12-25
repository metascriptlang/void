# PENDING3D — void3d's known divergences and gaps, read by the gate

One entry per known divergence from Heaps, deliberate deferral, or measurement this port does
not have yet. The rule is rexa's, unchanged, and is the same one
[tests/PENDING.md](PENDING.md) states for void2d:

> **A listed case that stops holding fails the run**, and its entry is deleted in the same
> commit as the fix.

That is what keeps the list from going stale, and it is why the list can be seeded
aggressively. void2d keeps its own list; this file is void3d's, so the two never collide the
way `docs/REVIEWS.md` and `docs/REVIEWS-3D.md` are kept apart.

**How a row is enforced.** Each row carries a **sentinel**: a `// PENDING3D: <id>` comment at
the site of the divergence, or a sentence in a doc that states the gap. The `rules3d` step of
`build.ms` (`tools/sourceRules.ms`) checks both directions and fails on either:

- a row here whose sentinel is **gone** — the divergence was fixed and the row was not deleted;
- a sentinel in the tree with **no row** here — a divergence was marked and never written down.

So deleting the code comment without deleting the row turns the gate red, and so does the
reverse. A prose list has no forcing function; this one does. There is no escape hatch: the
step requires a tag for every id `PROSE_SENTINELS` does not name, so a row
naming a sentinel nobody wrote fails rather than being skipped.

**How far that reaches, measured rather than implied.** The step observes that a
**sentinel is present**, not that the **divergence still holds**. Those are different claims,
and fifteen oracle rows below have the second one enforced: `bounds-transformed-or` and
`bounds-empty-size-zero` each carry a `diverges=` case in
`tests/oracle/bounds3d.cases`, `anim-never-extrapolates` and `anim-pose-replaces-local` one in
`tests/oracle/anim3d.cases`, `ray-bounds-parallel-on-face` two, and `pick-origin-inside-bounds`
and `pick-culling-follows-material` one each in `tests/oracle/ray3d.cases`, and `particle-random-per-life` one in `tests/oracle/particles3d.cases`, and the six
`capsule-*`, `cylinder-*`, `heightmap-*` and `transform-collider-*` rows theirs in the collider
cases, `anim-frozen-rotation-unscaled` one in `tests/oracle/animSmoothTarget3d.cases`, which the `oracles3d`
step checks in both directions against real Heaps. The control: making `size()` answer
Heaps' −2e20 while leaving its `// PENDING3D:` line
untouched leaves `rules3d` **green** and turns `oracles3d` **red** with two GRADUATED lines.
The two capture rows additionally enforce exact current fingerprints and old-hash graduation
in the capture stage (below). For every remaining row there is no second stage, so fixing the
divergence and forgetting the comment keeps the gate green — the row survives until noticed.
The original two prose-sentinel rows are weaker still: they track the prose, so rewording
reddens the gate and changing the world behind it does not.

Where a row can be given a behavioural sentinel, it should be. That is what an oracle case is
for, and it is why the two bounds divergence rows are the ones to copy.

## Rows

| id | what holds today, and why | sentinel | removed by |
|---|---|---|---|
| `bounds-transformed-or` | `transformed` treats a box empty on **any** axis as empty, where Heaps (`Bounds.hx:159`) tests all three with AND and transforms it anyway. **Measured against real Heaps** (`tests/oracle/bounds3d.cases`, `negative-axis-transformed`): a box with a negative size on one axis, translated by +10x, gives Heaps `10 -1 0` and this port `0 0 0`. Narrower than first written — a *flat* axis (min == max) is empty under neither rule, so the divergence needs a genuinely negative extent. | `src/void3d/bounds.ms` | deliberate — deleted only if Heaps parity is chosen over it |
| `bounds-empty-size-zero` | `size()` and `dimension()` answer zero on an empty box; Heaps answers −2e20 per axis. **Measured, not cited**: real Heaps at `2b84cc2` returns `-200000000000000000000` for both (`tests/oracle/bounds3d.snapshot`). | `src/void3d/bounds.ms` | deliberate |
| `mesh-node-name-collision` | The scene's mesh writer is `addMeshNode` rather than Heaps' name, because `draw.ms` exports a free `addMesh(context: DrawContext, ...)` and seven files import both, which TS refuses as a duplicate identifier (measured 2026-10-30 on msc 5abf8191d; the ref-receiver card it used to wait on is fixed). | `src/void3d/scene.ms` | when one of the two becomes an extension on its receiver, so both dispatch by receiver |
| `light-params-divergence` | A light node carries `radius` and `power` where Heaps' fwd PointLight carries `params` (constant, linear, quadratic attenuation) and its DirLight folds intensity into color. The directional light's `power` is only a field Heaps does not have: `color × max(n·l, 0) × power` is Heaps' product with the power folded in. The point light is a different curve, not only a different field: `color × (1 − d/radius)² × facing × power`, the spike's window that reaches zero at `radius`, where Heaps' `PointLight.calcLighting` divides by `params · (d, d², d³)` and never reaches zero. The pixel-art preset also quantizes a point light's energy before it multiplies the colour (pixelArt3d/toon.ms `toonPointLightAt`), and folding the power in would quantize at a different place. The block holds one directional and four point slots, and a scene past that is an error rather than the silent top-N drop fwd.LightSystem does. | `src/void3d/scene.ms` | deliberate |
| `forward-specular-every-light` | Heaps turns forward specular on per light (`fwd.Light.enableSpecular`, a `@const` of `DirLight.hx` and `PointLight.hx`, off by default) and every material carries `specularPower`/`specularAmount`/`specularColor`. Here the material opts in (`withForwardSpecular`, `appendForwardSpecular`) and then every light lights it: no light carries the flag yet, because the light block and the records have no free slot every kind shares. A positioned light's highlight also takes the light's `(1 − d/radius)²` window, where Heaps' `PointLight.calcLighting` leaves the specular unattenuated; with the window the highlight ends where the light's cluster reach does instead of at a hard edge. | `src/void3d/shader3d/lightRecords.ms` | deliberate |
| `light-shape-range-window` | A spot, rectangle or capsule light fades by the block's `(1 − d/range)²` window, the point light's curve under `light-params-divergence`. Heaps' pbr lights use `saturate(1 − d⁴/r⁴)² / (d² + 1)` (`h3d/shader/pbr/Light.hx`) and square `power`. Kept so every positioned light shares one falloff and one `power` meaning. | `src/void3d/shader3d/lightShapes.ms` | deliberate |
| `light-shape-degenerate-black` | Inside the shader a shaped light with no defined direction (a reflected ray in a rectangle's plane, a receiver on the light, a capsule ray along its segment) contributes 0, or keeps the diffuse direction for specular. Heaps produces NaN there. A shader has no error path; the CPU `lightShape.ms` refuses the same shapes by name. | `src/void3d/shader3d/lightShapes.ms` | deliberate |
| `obb-in-sphere-overlap` | `OrientedBounds3D.inSphere` answers overlap, as Sphere, Bounds and the collider contract do. Heaps' `OrientedBounds.inSphere` (`OrientedBounds.hx:351`) is true only when all eight corners lie inside the sphere. | `src/void3d/orientedBounds.ms` | deliberate |
| `obb-mirrored-half-size` | `fromMatrix` keeps positive half sizes for a mirroring matrix. Heaps (`OrientedBounds.hx:27`) keeps the negative scale as a negative half size, and a ray parallel to a face then always misses. Corners and the other answers are the same. | `src/void3d/orientedBounds.ms` | deliberate |
| `ray-frustum-clip-before-divide` | `collideFrustum` clips the ray in clip space before the divide by w. Heaps (`Ray.hx:95`) divides first, so a ray behind the eye moving away is reported as a hit and a ray along a face gives 0/0. | `src/void3d/ray.ms` | deliberate |
| `plane-degenerate-refused` | Collinear points, coincident points and a zero normal are refused (`PlaneError.Degenerate`). Heaps (`Plane.hx:99-106`) returns a zero plane or NaN. | `src/void3d/plane.ms` | deliberate |
| `anim-events-reverse-silent` | `advance` with a negative speed reports no event and moves the clock as `update` does. Heaps (`Animation.hx:219-268`) fires an event only when a reverse step stays inside one frame and then sets the clock past the elapsed time. | `src/void3d/animation.ms` | deliberate |
| `anim-event-outside-clip-refused` | `addEvent` refuses a frame outside the clip. Heaps (`Animation.hx:88`) accepts it and the event never fires. | `src/void3d/animation.ms` | deliberate |
| `anim-file-clip-loops-on-its-last-key` | `AnimationClock.forClip` loops a glTF or FBX clip at its last key, as Bevy (`bevy_animation/src/lib.rs:304-307`) and Neon do. Heaps counts one frame more (`BaseLibrary.hx:1236`) and turns from the last frame to the first in it: **measured against real Heaps**, a clip whose keys end at 0.4 s and 60 a second loops every 0.4167 s. A pose here is sampled by seconds from the file's keys, which hold nothing between the last and the first, so the extra frame would freeze the last pose. Played once, both end at 0.4 s. | `src/void3d/animation/fileClip.ms` | deliberate |
| `follow-ends-on-target-removal` | Removing a follow target ends the follow; the follower falls back to its parent's transform. Heaps (`Object.hx:724`) keeps following the detached object. | `src/void3d/scene.ms` | deliberate |
| `bloom-mixes-where-it-stands` | An effect after the bloom in `setEffects`' list reads and covers its light. Heaps' projects' bloom (HeapsIO/hide 691af124 `hrt/prefab/rfx/Bloom.hx:36-60`) reads the frame at its place in the list and adds its light in the tone map, over what the later effects drew. The bloom here is Bevy's, whose last pass blends into the frame itself (`bevy_post_process/src/bloom/mod.rs:239-271`): its default, `EnergyConserving`, takes from the frame what it adds, which an addition in the tone map cannot do. | `src/void3d/forwardRenderer/tail.ms` | deliberate |
| `follower-hides-removed` | A follower of a removed object is not shown. Heaps (`ObjectFollower.hx:79-89`) leaves it at its last place unless `autoRemove` is set, and then removes it. `followedPlace` keeps nothing between frames, so it has no last place to give; an app that wants the label to stay does not move its node. | `src/void3d/follower.ms` | deliberate |
| `reversed-depth-lines-and-outlines` | A frame with `setReverseDepth` on stops by name on an outline (`setOutlineBlend`) and on a `Line` or `Outline` material, which Heaps draws (`h3d/shader/LineShader.hx:53` turns its depth): the text of their stock programs reads a depth that grows away from the eye. It is written with the next Windows shader print. | `src/void3d/forwardRenderer/frame.ms` | open |
| `fxaa-off-as-made` | A forward renderer is made without FXAA (`setFxaa`), as Heaps' default renderer is (`h3d/scene/fwd/Renderer.hx`, `mat/MaterialSetup.hx:17`) and as Bevy leaves it to the camera (`bevy_anti_alias/src/fxaa/mod.rs`). Heaps' pbr renderer (`h3d/scene/pbr/Renderer.hx:83`) is made with it. | `src/void3d/forwardRenderer/settings.ms` | deliberate |
| `sao-normal-from-depth` | `ScalableAoPass` rebuilds the normal from the depth, as Filament does, so it follows the triangles. Heaps' `ScalableAO.apply` takes a normal target, which a normal map can bend. | `src/void3d/post3d/sao.ms` | deliberate: the pass runs before the scene, with no normal target drawn |
| `rectangle-shadow-six-faces` | A rectangle light casts through the cube map, six faces a light. Heaps' `RectangleShadowMap` draws one map from the light's middle over its spread, near plane at a twentieth of its range, so what is beside or close to the light casts nothing there. | `src/void3d/cubeShadow.ms` | when a rectangle light's six passes show in a measured frame; an app then attaches a spot map for it, neon included |
| `sao-blur-crosses-edges` | The occlusion is smoothed by `h3d.pass.Blur`, as `samples/Sao.hx` does, which reads across a depth edge. Filament (`bilateralBlur.mat`) and Bevy (`spatial_denoise.wesl`) weigh each tap by its depth. | `src/void3d/ambientOcclusion.ms` | when a halo shows at an object's edge |
| `disc-sector-ends-at-angle` | A partial disc sector writes segments+1 rim points and ends at `thetaStart + thetaLength`. Heaps (`Disc.hx:10`) wraps the last triangle back to the first rim vertex and never reaches the end angle. | `src/void3d/meshData.ms` | deliberate |
| `transform-normal-matrix` | `transform(data, m)` carries normals through the normal matrix, flips the tangent sign and reverses winding under a mirror. Heaps' `Quads.transform` (`Quads.hx:34`) uses the plain 3x3, wrong under non-uniform scale. | `src/void3d/meshData.ms` | deliberate |
| `look-at-parallel-up-orthonormal` | `lookAtX` and `directionQuat` with `up` parallel to the direction stay orthonormal, and a zero direction gives the identity. Heaps (`Matrix.hx:926`) falls back to `(y,z,x)`, non-orthogonal for a non-axis direction. | `src/math/math3d.ms` | deliberate |
| `normal-quat-maps-up-to-normal` | `normalQuat` maps the up axis onto the normal for every normal. Heaps (`Quat.hx:65`) returns the non-unit `(0,0,0.5,0)` for a horizontal normal and the wrong axis for straight down. | `src/math/math3d.ms` | deliberate |
| `texture-noise-seeded` | `genNoise` draws from a caller seed through `pcgHash`. Heaps (`Texture.hx:521`) uses the unseeded platform `Std.random`, which no port can match bit for bit. | `src/void3d/textureGen.ms` | deliberate |
| `camera-zoom-ortho-refused` | A zoom on an orthographic camera is refused (`CameraError.BadZoom`); an orthographic camera scales by `worldPerTexel`. Heaps (`Camera.hx:414`) ignores zoom there silently. | `src/void3d/camera.ms` | deliberate |
| `camera-ortho-depth-linear` | `distanceToDepth`/`depthToDistance` use a linear map for an orthographic camera. Heaps (`Camera.hx:473-487`) applies the perspective curve to every camera. | `src/void3d/camera.ms` | deliberate |
| `shadow-range-inverted-empty` | When the caster-top drop pushes the sun box's near side past its far side, the box is empty and nothing is shadowed. Heaps (`DirShadowMap.hx:146-160`) keeps an inverted box. | `src/void3d/dirShadowMap/sunBox.ms` | deliberate |
| `spot-shadow-behind-lit` | A receiver behind a shadowing spot (w <= 0) reads as lit. Heaps divides by w and samples a mirrored uv there (`ShadowSampling.hx:49-53`); the spot's cone weight is already 0, so only the shadow factor differs. | `src/void3d/shader3d/recordShadow.ms` | deliberate |
| `baselines-adopted-circular` | `m3preview_*`, `m3direct_*` and `m3depth_*` were adopted at `16c6546` because the M4 worktree's copies were never carried over. Comparing against an adopted image is circular; the non-circular evidence is gone. | `docs/VOID3D.md` phrase `plausible* M4 images` | never — it is a permanent hole in the record, kept visible |
| `gles3-emulator-only` | The GLES3 path now runs — `tests/device/gles3Campfire.png` is the frame — but on the **Android emulator** (`ro.hardware.egl=emulation`, arm64 under binary translation), not on a device, and against no baseline. Every byte-identity claim in this port remains D3D11-only, including the FMA result. | `docs/VOID3D.md` phrase `not a device` | a run on the Seeker, compared against something |
| `anim-never-extrapolates` | A clock never samples outside its keys: a one-shot inside its last interval holds its last key, and a frame below 0 (a negative speed) holds the first. Heaps' weight leaves [0, 1] in both places and extrapolates. **Measured against real Heaps** (`tests/oracle/anim3d.cases`): keys 0, 10, 20 at frame 2.5 of a one-shot give Heaps 25 and this port 20 (`one-shot-last-interval`); keys 0, 10 run backward to frame −0.5 give Heaps −5 and this port 0 (`negative-speed-below-first-key`). | `src/void3d/animation.ms` | deliberate |
| `anim-pose-replaces-local` | A synced pose replaces the node's local transform, as a glTF channel does; Heaps writes it to `defaultTransform`, which `calcAbsPos` prepends to the object's own x/y/z (`Object.hx:774`). **Measured against real Heaps** (`pose-over-a-rest-transform`): an object at x = 5 posed to x = 1 lands at 6 in Heaps and at 1 here. | `src/void3d/animation.ms` | deliberate |
| `anim-missing-target-refused` | `bindTracks` refuses an animation with a track whose name is not under the base node; Heaps' `bind` drops that track and plays the rest. | `src/void3d/animation.ms` | deliberate |
| `gltf-real-export-not-exercised` | M8 decodes a hand-built JSON document and byte buffer, then materializes its hierarchy into `Scene3D`; no real Blender-generator export exists in the repository, so the on-disk export path and exporter compatibility are unproved. | `src/void3d/gltf.ms` | the first real generated `.gltf` fixture decodes headlessly, enters `Scene3D`, and renders through a capture |
| `ray-bounds-parallel-on-face` | `Bounds.rayIntersection` counts a ray that runs along a face plane of the box, with a zero direction component on that axis, as inside that slab on both faces. Heaps divides by the zero: 0/0 on the face, and `hxd.Math.min`/`max` return their first argument against a NaN. **Measured against real Heaps** (`tests/oracle/ray3d.cases`): on the max face Heaps misses a ray that crosses the box (`bounds-ray-on-max-face-crossing`, Heaps 0, port 1); on the min face it hits one that passes outside it (`bounds-ray-on-min-face-outside`, Heaps 1, port 0). | `src/void3d/bounds.ms` | deliberate |
| `capsule-ray-parallel-to-axis` | A ray parallel to the capsule's axis (within sin² 1e-12) is tested against the two end spheres. Heaps divides by the zero quadratic term and then tests only the cap at `b`. **Measured against real Heaps** (`tests/oracle/capsule3d.cases`): a ray up the axis from below `a` gives Heaps 6 and the port 4; a diagonal axis gives Heaps -1 and the port 4.196. | `src/void3d/capsule.ms` | deliberate |
| `capsule-bounding-sphere-centre-at-b` | `inFrustum` and `inSphere` test the sphere at the capsule's midpoint with radius `|b - a| / 2 + r`. Heaps loads that radius at `a + (b - a)`, which is `b`, so the sphere misses the half around `a`. **Measured against real Heaps** (`tests/oracle/capsule3d.cases`): a trailing end outside the frustum gives Heaps true and the port false; a query sphere that overlaps the `a` end gives Heaps false and the port true. | `src/void3d/capsule.ms` | deliberate |
| `cylinder-ray-parallel-to-axis` | A ray parallel to the cylinder's axis is tested against the two cap planes. Heaps' cap test compares `|b|` with itself, so a parallel ray never hits. **Measured against real Heaps** (`tests/oracle/cylinder3d.cases`): Heaps -1, the port 5 or 3. | `src/void3d/cylinder.ms` | deliberate |
| `cylinder-bounding-sphere-centre-at-b` | As `capsule-bounding-sphere-centre-at-b`, for the cylinder: the port's sphere is at the midpoint, Heaps' at `b`. **Measured against real Heaps** (`tests/oracle/cylinder3d.cases`). | `src/void3d/cylinder.ms` | deliberate |
| `heightmap-bisect-at-interval-end` | The ray march bisects its last interval at the midpoint. Heaps' second loop reads the height at the interval's end (`dist`) instead of the midpoint, so a coarse step lands short. **Measured against real Heaps** (`tests/oracle/heightMap3d.cases`): a flat map at step 1 gives Heaps 2.0039 and the port 2.5039, the surface being at 2.5; a fine step hides the difference. The port also takes a `maxDistance`, because Heaps' march never ends on a NaN height or a falling surface. | `src/void3d/heightMap.ms` | deliberate |
| `transform-collider-mirrored-scale-negative` | A transformed collider's scale is the length of each matrix axis. Heaps takes `Matrix.getScale`, which negates all three axes when the determinant is negative. **Measured against real Heaps** (`tests/oracle/transformCollider3d.cases`): under `scaling(-2, 2, 2)` Heaps gives dimension -2 (the port 2), a negative radius in `inSphere` (overlap Heaps false, the port true), and the smallest-axis scale in `inFrustum` (Heaps false, the port true). `ObjectCollider` takes the same path (`tests/oracle/objectCollider3d.cases`: `in-sphere-mirrored`, `in-frustum-mirrored-non-uniform`, `dimension-mirrored`). | `src/void3d/transformCollider.ms` | deliberate |
| `anim-frozen-rotation-unscaled` | A smooth target freezes each node's exact composed rotation. Heaps reads the frozen quaternion from the scaled local matrix with `Quat.initRotateMatrix`, which assumes unit scale. **Measured against real Heaps** (`tests/oracle/animSmoothTarget3d.cases`, `frozen-scaled-rotation`): freezing a rotated node with scale (1, 1.375, 1) gives Heaps m11 0.96366, m13 -0.98081 and the port 1.02909, -0.91192. | `src/void3d/animationSmoothTarget.ms` | deliberate |
| `pick-culling-follows-material` | The triangle test keeps the faces the node's material draws: front faces under `Face.Back`, back faces under `Face.Front`, both under `Face.None`, and the two swapped under a mirroring world matrix (negative determinant), which turns the winding over on screen. Heaps' `PolygonBuffer.rayIntersection` always drops local back faces, so in Heaps a two-sided material cannot be picked from behind and a mirrored mesh is picked on the faces the GPU culls. **Measured against real Heaps** (`triangle-back-two-sided`): a ray at a triangle's back gives Heaps -1 and the port, under `Face.None`, 5. | `src/void3d/meshData.ms`, `src/void3d/pick.ms` | deliberate |
| `pick-origin-inside-bounds` | A ray that starts inside a mesh's bounds still reaches its triangles. In Heaps the Interactive shape comes from `getCollider()`, an `ObjectCollider`, so `rayCastEventTargets`' downcast to `OptimizedCollider` fails and `checkInside` is never set (`Scene.hx:331`). **Measured against real Heaps** (`tests/oracle/ray3d.cases`): `inside-bounds-through-object-collider` gives Heaps -1 and the port 1; `inside-bounds-with-check-inside` shows the same collider with the flag set by hand agreeing with the port. | `src/void3d/pick.ms` | deliberate |
| `pick-owner-is-a-flag` | `h3d.scene.Interactive` is a flag here, and three things follow from that. A hidden mesh under a visible pickable node is not hit: Heaps' `getCollider()` gathers children whatever their `visible`, and visibility is tested only up the Interactive's own chain (`Scene.hx:315`). With nested pickable nodes the hit belongs to the nearest one; in Heaps the outer shape contains the inner meshes too, so both report the same distance. And the geometry is the live tree at the tap, where a Heaps shape is a snapshot taken when the collider was built. Heaps' own `new Interactive(obj.getCollider(), obj)` is not the shape to copy: with `isAbsoluteShape` false the ray goes through `invPos` in `rayCastEventTargets` and again in `ObjectCollider` (`Scene.hx:320`, `ObjectCollider.hx:19`). Source-derived: `h3d.scene.Scene` needs a window on node. Pinned by `src/test/pickCheck.ms` ("a hidden mesh under a visible pickable node is not picked", "a hit on a mesh belongs to its nearest pickable ancestor", "a baked frame swapped in by its animation is the geometry picked"). | `src/void3d/pick.ms` | deliberate |
| `pick-distance-from-ray-origin` | `PickHit.distance` is measured from the ray's origin on the near plane, and `point` is in world space. Heaps sorts by distance from `camera.pos` and keeps `hitPoint` in the Interactive's space. The orders are not the same here: the M4 camera's eye is its target, in the middle of the depth range, so an occluder just in front of the eye and the mesh just behind it swap in Heaps' order. Pinned by `src/test/pickCheck.ms` ("the nearest hit is measured from the ray's origin, not from the camera's eye"). | `src/void3d/pick.ms` | deliberate |
| `interactive-state-per-pointer` | Hover (`overList`), the pressed list (`pushList`) and the pressed button (`mouseDownButton`) are kept per pointer, as bevy_picking keeps its hover map and button state per `PointerId`. Heaps keeps one of each for its one mouse, so a touch released by a second finger would release the first finger's press there. Pinned by `src/test/interactiveCheck.ms` ("two pointers keep their own hover and press"). | `src/void3d/interactive.ms` | deliberate |
| `trail-texture-required` | `Material.trail` always names a texture, on the `litTextured` program. Heaps draws a trail with `texture == null` from the material colour alone; the textured layout the ribbon is built in has no untextured lit program, so a caller passes `textureGen` `fromColor` white for that look. Pinned by `src/test/trailDrawCheck.ms` ("a trail's material is alpha blended over both faces, lit, without shadows"). | `src/void3d/trail.ms` | deliberate |
| `particle-random-per-life` | A particle draws its random values afresh every life. Heaps keeps them on the `Particle` object (`randValues`), and a killed particle goes back to the pool and is handed out again with the values of its previous life, so its next life repeats its sizes and speeds. Emulating it would tie a particle's look to which slot the pool happened to return, which is an accident of kill order rather than anything `VRandom` asks for; a random value is per particle, and a new life is a new particle. **Measured against real Heaps** (`tests/oracle/particles3d.cases`, `random-values-per-life`): one slot, size `VRandom(0.1, 0.2)`; the reborn particle's size is 0.18018 in Heaps, the same as its first life, and 0.2689 then 0.2499 here, through `fromHeaps` and the particle system. | `src/particles/system.ms` | deliberate |
| `particle-size-world-units` | A particle is a camera-facing square of side `size × globalSize` in world units, and a billboard (`Program.Billboard`) a camera-facing quad of its instance's width and height in world units. Heaps' default (`is3D` false) offsets it in clip space by `size × globalSize × 0.1 × 4` (times height over width on x), and `is3D` true lies it in a fixed world plane. The pixel-art camera has a fixed world size per texel, so world units are the ones a caller can reason about. `ratio` and `rotation` are not ported, and neither is the tile's aspect that `Particles.draw` scales a height by: a billboard's caller sets its width and height. Source-derived (`Particles.hx` `draw`, `ParticleShader.hx`); nothing draws Heaps headlessly. | `src/void3d/particleWriter.ms`, `src/void3d/shader3d/billboard.ms` | deliberate |
| `billboard-normal-toward-camera` | A lit billboard takes `cross(cameraRight, cameraUp)` as its normal, constant across the frame. This is the orthographic limit of Heaps' `GpuParticle` per-vertex `normalize(camera.position − p)`; with M21's perspective camera it remains the normal of the camera-facing plane, not a vector from each vertex to the eye. M21 does not change the shader or camera block. The CPU `ParticleShader` takes the opposite, `normalize(p − camera.position)`, so the two Heaps shaders also disagree on point-light direction. Source-derived; nothing draws Heaps headlessly. `src/test/billboardCheck.ms` pins `right × up = −forward`. | `src/void3d/shader3d/billboard.ms` | deliberate |
| `material-saturation-only` | A material changes colour only by a saturation amount, and only on the lit programs: the material block's `MATERIAL_SATURATION`, applied to the material's colour before the lights, where `h3d.shader.ColorMatrix` acts on `pixelColor` before `AmbientLight` multiplies the light in. Heaps attaches a whole colour matrix to any pass. The saturation is the one Heaps computes (`tests/oracle/color3d.cases` agrees with `Matrix.colorSaturate`); what is missing is the rest of the matrix and every other program. | `src/void3d/shader3d/lit.ms`, `src/void3d/shader3d/litTextured.ms` | when a caller needs another colour change on one object, or on a billboard or particle |
| `pixel-art-depth-orthographic` | The pixel-art programs write `gl_Position.z` as the depth their post pass outlines and fogs by, which is `[0, 1]` only when `w` is 1, under an orthographic camera. With a perspective camera the post pass draws no outline: the outlined textured capture run with the perspective camera fails its silhouette check (measured, M22). Found by M22, from M21, which claimed perspective without the pixel-art post pass. | `src/void3d/pixelArt3d/lit.ms` | when the pixel-art preset is asked to outline a perspective scene |
| `capture-m14forward` | Unexplained 0.3.0 bytes in the Forward capture; recorded below, **not accepted as correct**. Card `2026-10-03-msc-030-renders-void3d-campfire-captures-differently.md`. | `docs/VOID3D.md` `capture-m14forward` and the per-frame hash records below | when the card's controlled old-toolchain comparison explains it |
| `capture-m16anchor` | Unexplained 0.3.0 bytes in the Anchor capture; recorded below, **not accepted as correct**. Same compiler inbox card as `capture-m14forward`. | `docs/VOID3D.md` `capture-m16anchor` and the per-frame hash records below | when the card's controlled old-toolchain comparison explains it |

## Capture fingerprints — recorded, not accepted

`msc build captures3d` judges a scene on D3D12 byte for byte against its committed frames in
`tests/golden3d/d3d12/`. These two configurations have none while their card is open, so the
step is red on them by name; commit their frames only with the commit that explains the bytes.
The hashes are the last two states on record and no step reads them: M26's, which
`docs/baselines3d.sha256` also keeps, and msc 0.3.0's. The frames drawn on 2026-12-23 match
neither.

| frame | M26 SHA-256 | held 0.3.0 SHA-256 |
|---|---|---|
| `m14forward_1.ppm` | `e3293970d43495345f164c6bc0539259f1320243c600858594409f5cceaf0337` | `3bdffa1e304675e98ae9bec1ca2a97ae8c097399f70ff154c5672f4ea7aec0ee` |
| `m14forward_6.ppm` | `0abce0b1b23ffd6543a794002c2654c9af2f687ef2717e44c19fe449fcc88c41` | `a69282a3d665ffb17470000f7a8d398b8f577c80155ed14fe8dcca1362e635e6` |
| `m14forward_11.ppm` | `9310e64f3dfc6f0122afe906a5fe5a9f46bf9c269ef09248c3be1d2cb6fd43bf` | `dab531e315472daa51f5046f66994ba704bc5adab0d26f83e37680484d3fbd59` |
| `m14forward_16.ppm` | `a1b163077433c9c02d0adbbc1b9f49d805357bfe397ef3012bb900f85df0c08d` | `34f11a3f5baa9e20d75920cb1679bc905ec414cf58c0274bd6310504e4459bff` |
| `m16anchor_1.ppm` | `aa462187cc65013b0eea512ead1549aaca998abf47b8c7d27170bf5ccb15ceda` | `f7d96c80a81820ed694cc999c493de8a7cc7a96cbd1601f26f3cb8baa8a04076` |
| `m16anchor_6.ppm` | `e28f212c0fea374bc15c2ddb83434c90bef930164d740b8a3a67522b0c9e4010` | `3024f73f0e4690b57688d066e19444f36622ed144b7065f4439bb4bb8a3fa82d` |
| `m16anchor_11.ppm` | `c8afb551f907543a3640792f4a855dbb318ea0c8a9ad2063b68ce190576bd820` | `743a2608485f205ff1ac0e62de7731859dd49cf39de1b4b2dc6407a2b14085bb` |
| `m16anchor_16.ppm` | `2413c186a2bd9f05c5d25cda8ffd56f11ac8edf6ecb24ce966393f9a28aa50aa` | `6e88de36a4a0ef5341fc9602dc51b6bc6b41ec345926906cb3c906b37be1041e` |
| `sky-clamps-at-hdr-max` | The drawn sky clamps every mode at the environment's `hdrMax`. Heaps' `pbr/Renderer.hx` sky clamps the irradiance and specular modes at 1.0. Kept so the sky and the light it gives saturate at one level. | `src/void3d/sky.ms` | deliberate |

## Deferred measurement: generic rigid mesh instancing

This is a workload measurement, not a sentinel-enforced divergence row. At source tree
`69c238654b5f6edb6e45c18f848732a1d1befb8f` (2026-10-20), source allocation counting in
`src/examples/campfireScene.ms` (`layoutStones`, `buildScene`, `setupDraws`, `placeBakedStone`)
and `draw.ms` `addMeshData` gives **30 distinct rigid MeshIds, zero same-mesh multi-item runs**:
26 stones, three logs and one ground. One stone swaps baked frames; it still has one node.
Distinct IDs cannot become a batch by sorting or culling. Grass/flame/particle instancing
already exists and is not evidence for generic rigid batching. This count is source-derived,
not a new GPU capture or an instrumented runtime pass-list measurement.

Read-only GLB JSON traversal of Crown's three private alternative character recipes gives
one mesh-bearing node per recipe, each skinned with 18 joints. Their primitive counts are
12, 11 and 12, with 12, 11 and 12 materials respectively: **zero rigid items and zero rigid
batch runs**. These are alternatives, not three simultaneous actors, and Crown has no native
3D composition workload yet. No private asset is included here.

The same tree's completed `gate.sh -> gate3d.sh -> web3d.sh` land on BUILD `8a9fc02dd` reports
**34 drawItems, 0.252020333 ms CPU/frame over 300 frames**, no frame-state growth. Receipt:
`out/m5AccessorFogLand20261020.log`, exit 0. This is whole-frame CPU time including existing
particle/billboard work, not isolated per-draw cost, an instancing A/B, or Bevy parity.
No additional GPU timing was run; zero compatible runs supplies no present saving to measure.

Keep a ProgramKey instancing bit unimplemented. Upgrade trigger: a real scene
(foliage, rigid crowds or debris) produces adjacent compatible runs of the same mesh/material/
range after sorting and culling, and measured savings at run length N exceed collection,
packing/upload and shader-variant costs. **N is unmeasured**, not an invented fixed threshold.
Measure on that consumer before adding the axis; do not deduplicate or clone these scenes to
manufacture payoff. Independent skinned actors are not eligible rigid instances.

Reference shape remains bounded uniform batches indexed by instance ID: Heaps `b9aa6dcb`
`h3d/prim/Instanced.hx`, `h3d/scene/MeshBatch.hx`, and Bevy `157e1ce6`
`GpuArrayBuffer`'s uniform fallback. Bevy's `render/skin.rs` `no_automatic_skin_batching`
explicitly excludes uniform-buffer skins. No ECS, storage-buffer or indirect-draw extension
is required for the rigid shape; shader/emitter changes are not justified by these counts.

## Not covered here, deliberately

`docs/VOID3D.md` "Still missing" carries narrative gaps that are future work rather than
divergences — a hit proxy for picking, a run on a physical device. The missing real glTF export is narrower: M8's
code is present but its external producer is not, so it has the enforced row above. The
distinction keeps this list short enough that every row is read.
