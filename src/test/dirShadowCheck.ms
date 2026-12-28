import { Vec3, vec3, identity, Mat4 } from "../math/math3d";
import {
	Program,
	ProgramKey,
	Preset,
	ProgramError,
	drawnIn,
	castIn,
	declares,
	vertexLayoutOf,
	uniformBlockLength,
	textureSlotMask,
	samplerSlotMask,
	VERTEX_UNIFORM_SLOT,
	VERTEX_UNIFORM_LENGTH,
	LIGHT_UNIFORM_LENGTH,
	MATERIAL_UNIFORM_SLOT,
	MATERIAL_UNIFORM_LENGTH,
	SHADOW_UNIFORM_SLOT,
	SHADOW_UNIFORM_LENGTH,
	SHADOW_VIEW_SLOT,
	SPOT_SHADOW_VIEW_SLOT,
	CUBE_SHADOW_VIEW_SLOT,
	BILLBOARD_UNIFORM_SLOT,
	BILLBOARD_UNIFORM_LENGTH,
	MOVING_MATERIAL_UNIFORM_LENGTH,
	MOVING_COLOR_KEY,
	movingBase,
	CLUSTER_SCENE_VIEWS,
} from "../void3d/gpu3d";
import { RenderState, Face } from "../gpu/state";
import {
	Material,
	MaterialKind,
	Phase,
	ShadowCasting,
	ShadowCulling,
	UniformBlock,
	withShadowCulling,
	shadowFace,
	movingDefaults,
} from "../void3d/material";
import {
	DrawContext,
	DrawItem,
	GpuMesh,
	MeshId,
	MaterialId,
	MaterialError,
	addMaterial,
	reserveUniforms,
	releaseUniforms,
	writeUniforms,
} from "../void3d/draw";
import { UniformError } from "../void3d/uniformPool";
import { materialUniformFloats, uniformFloatsFor } from "../void3d/uniformBudget";
import { ForwardRenderer, ForwardError } from "../void3d/forwardRenderer";
import { Vec4 } from "../math/math3d";
import { added } from "./drawHelpers";
import {
	Renderer,
	RendererError,
	RENDERER_UNIFORM_LENGTH,
	attachShadow,
	beginFrame,
} from "../void3d/renderer";
import {
	DirShadowMap,
	ShadowError,
	DIR_SHADOW_UNIFORM_LENGTH,
	lightBasis,
	shadowBounds,
	castsAll,
} from "../void3d/dirShadowMap";
import { Bounds3D } from "../void3d/bounds";
import { keyFor } from "../void3d/depthDraw";
import { CameraBasis, Camera3D, CameraProjection, ProjectionKind } from "../void3d/camera";
import { resolvedView } from "./cameraHelpers";
import { near } from "./near";
import { BufferId, ImageViewId, SamplerId } from "../gpu/handles";

const LIT_PROGRAMS: Vec<Program> = [Program.Lit, Program.LitTextured];

function drawnAs(key: ProgramKey, preset: Preset, shadowMap: boolean): ProgramKey {
	const drawn: Result<ProgramKey, ProgramError> = drawnIn(key, preset, shadowMap);
	if (drawn.ok) { return drawn.value; }
	console.log(`${key.describe()} is not drawn in ${preset.toString()}`);
	unreachable;
}

function castAs(key: ProgramKey): ProgramKey {
	const cast: Result<ProgramKey, ProgramError> = castIn(key);
	if (cast.ok) { return cast.value; }
	console.log(`${key.describe()} casts no shadow`);
	unreachable;
}

function bit(slot: int32): uint32 {
	return (1 as uint32) << (slot as uint32);
}

test "a receiver draws shadowed only in a frame with a shadow map, in both presets" {
	for (const program of LIT_PROGRAMS) {
		for (const cut of [false, true]) {
			const whole: ProgramKey = ProgramKey.of(program);
			const plain: ProgramKey = cut ? whole.withCutout() : whole;
			const receiver: ProgramKey = plain.withShadowed();
			for (const preset of [Preset.Core, Preset.PixelArt]) {
				assert drawnAs(receiver, preset, false) == plain.withPreset(preset);
				assert drawnAs(receiver, preset, true) == receiver.withPreset(preset);
				assert drawnAs(plain, preset, true) == plain.withPreset(preset);
			}
		}
	}
	for (const program of [Program.Lit, Program.LitTextured, Program.UnlitTextured]) {
		const refused: Result<ProgramKey, ProgramError> =
			drawnIn(ProgramKey.of(program), Preset.Shadow, true);
		assert !refused.ok && refused.error == ProgramError.NotDrawn;
	}
}

test "a shadowed program reads the shadow block and map past a material's" {
	for (const program of LIT_PROGRAMS) {
		for (const preset of [Preset.Core, Preset.PixelArt]) {
			const plain: ProgramKey = ProgramKey.of(program).withPreset(preset);
			const shadowed: ProgramKey = plain.withShadowed();
			assert declares(shadowed) && vertexLayoutOf(shadowed) == vertexLayoutOf(plain);
			assert uniformBlockLength(shadowed, SHADOW_UNIFORM_SLOT) == SHADOW_UNIFORM_LENGTH;
			assert uniformBlockLength(plain, SHADOW_UNIFORM_SLOT) == 0;
			assert uniformBlockLength(shadowed, MATERIAL_UNIFORM_SLOT) == MATERIAL_UNIFORM_LENGTH;
			const spot: boolean = preset == Preset.Core;
			assert textureSlotMask(shadowed) == (textureSlotMask(plain) | bit(SHADOW_VIEW_SLOT) |
				(spot ? bit(SPOT_SHADOW_VIEW_SLOT) | bit(CUBE_SHADOW_VIEW_SLOT) : 0));
			assert samplerSlotMask(shadowed) == samplerSlotMask(plain);
		}
	}
}

test "the shadow pass casts a caster's depth on its layout, cut only where its material cuts" {
	for (const program of [Program.Lit, Program.LitTextured, Program.UnlitTextured]) {
		const whole: ProgramKey = castAs(ProgramKey.of(program));
		assert whole.preset == Preset.Shadow && !whole.cutout && !whole.shadowed;
		assert vertexLayoutOf(whole) == vertexLayoutOf(ProgramKey.of(program));
		assert uniformBlockLength(whole, VERTEX_UNIFORM_SLOT) == VERTEX_UNIFORM_LENGTH;
		assert uniformBlockLength(whole, MATERIAL_UNIFORM_SLOT) == 0;
		assert textureSlotMask(whole) == 0 && samplerSlotMask(whole) == 0;
		const cut: ProgramKey = castAs(ProgramKey.of(program).withCutout());
		assert cut.cutout;
		assert uniformBlockLength(cut, MATERIAL_UNIFORM_SLOT) ==
			uniformBlockLength(ProgramKey.of(program), MATERIAL_UNIFORM_SLOT);
		const drawn: uint32 = textureSlotMask(ProgramKey.of(program));
		assert textureSlotMask(cut) == (drawn & ~CLUSTER_SCENE_VIEWS);
	}
	const premultiplied: ProgramKey =
		castAs(ProgramKey.of(Program.LitTextured).withPremultiplied());
	assert !premultiplied.premultiplied;
	const received: ProgramKey = castAs(ProgramKey.of(Program.Lit).withShadowed());
	assert !received.shadowed;
	for (const program of [Program.Billboard, Program.Particle]) {
		const refused: Result<ProgramKey, ProgramError> = castIn(ProgramKey.of(program));
		assert !refused.ok && refused.error == ProgramError.NotDrawn;
	}
}

test "a material kind casts and receives as Heaps' default props do, and the setters override" {
	const lit: Material = Material.ofKind(Program.LitTextured, MaterialKind.Alpha);
	assert lit.castShadows == ShadowCasting.On && lit.program.shadowed;
	const unlit: Material = Material.ofKind(Program.UnlitTextured, MaterialKind.Opaque);
	assert unlit.castShadows == ShadowCasting.On && !unlit.program.shadowed;
	const particle: Material = Material.ofKind(Program.Particle, MaterialKind.Add);
	assert particle.castShadows == ShadowCasting.Off && !particle.program.shadowed;
	const plain: Material = Material.plain(Program.Lit, RenderState.defaults(), Phase.Opaque);
	assert plain.castShadows == ShadowCasting.Off && !plain.program.shadowed;
	const only: Material = lit.withShadows(ShadowCasting.Only, false);
	assert only.castShadows == ShadowCasting.Only && !only.program.shadowed;
	assert plain.withShadows(ShadowCasting.Off, true).program == plain.program.withShadowed();
}

test "a particle or a billboard material is unculled by default, as particles3D is" {
	for (const program of [Program.Particle, Program.Billboard]) {
		const quads: Material = Material.ofKind(program, MaterialKind.Alpha);
		assert quads.pass.culling == Face.None;
		assert quads.castShadows == ShadowCasting.Off;
	}
	for (const program of [Program.Lit, Program.LitTextured, Program.UnlitTextured]) {
		assert Material.ofKind(program, MaterialKind.Opaque).pass.culling == Face.Back;
	}
}

test "the shadow pass culls as the main pass does unless the material says its own side" {
	const base: Material = Material.ofKind(Program.Lit, MaterialKind.Opaque);
	assert base.shadowCulling == ShadowCulling.Main && base.shadowFace() == Face.Back;
	const unculled: Material = { ...base, pass: base.pass.withCulling(Face.None) };
	assert unculled.shadowFace() == Face.None;
	assert base.withShadowCulling(ShadowCulling.None).shadowFace() == Face.None;
	assert unculled.withShadowCulling(ShadowCulling.CullFront).shadowFace() == Face.Front;
	assert unculled.withShadowCulling(ShadowCulling.CullBack).shadowFace() == Face.Back;
	assert base.withShadowCulling(ShadowCulling.None).pass.culling == Face.Back;
}

const BLACK: Vec4 = { x: 0.0, y: 0.0, z: 0.0, w: 1.0 };

function lengthOf(v: Vec3): float32 {
	return v.length();
}

test "the light's axes are orthonormal and right-handed, straight down included" {
	const directions: Vec<Vec3> =
		[vec3(0.3, 1.0, 0.2), vec3(0.0, 1.0, 0.0), vec3(0.0, -1.0, 0.0), vec3(-1.0, 0.5, 0.0)];
	for (const toLight of directions) {
		const basis: CameraBasis = lightBasis(toLight);
		assert near(lengthOf(basis.right), 1.0) && near(lengthOf(basis.up), 1.0);
		assert near(lengthOf(basis.forward), 1.0);
		assert near(basis.right.dot(basis.up), 0.0) && near(basis.up.dot(basis.forward), 0.0);
		assert near(basis.forward.dot(toLight.normalized()), -1.0);
		assert near(basis.right.cross(basis.up).dot(basis.forward), -1.0);
	}
	const zero: CameraBasis = lightBasis(vec3(0.0, 0.0, 0.0));
	assert near(zero.forward.y, -1.0);
}

const DOWN: CameraBasis = {
	right: vec3(1.0, 0.0, 0.0),
	up: vec3(0.0, 0.0, -1.0),
	forward: vec3(0.0, -1.0, 0.0),
};

test "a pool sized by the budget holds two presets, a shadow map and their materials exactly" {
	const keys: Vec<ProgramKey> = [
		ProgramKey.of(Program.Lit), ProgramKey.of(Program.UnlitTextured).withDissolve(),
		ProgramKey.of(Program.LitTextured).withDissolve().withEmissive(),
		ProgramKey.of(Program.Billboard), ProgramKey.of(Program.Copy),
	];
	assert materialUniformFloats(keys[0]) == MATERIAL_UNIFORM_LENGTH;
	assert materialUniformFloats(keys[3]) == BILLBOARD_UNIFORM_LENGTH;
	assert materialUniformFloats(keys[4]) == 0;
	const floats: int32 = uniformFloatsFor(2, 0, 1, keys);
	const context: DrawContext = DrawContext.withUniformCapacity(floats);
	const first: Result<ForwardRenderer, ForwardError> = ForwardRenderer.create(context, BLACK);
	const second: Result<ForwardRenderer, ForwardError> = ForwardRenderer.create(context, BLACK);
	const map: Result<DirShadowMap, ShadowError> = DirShadowMap.create(context, 256);
	assert first.ok && second.ok && map.ok;
	for (const key of keys) {
		const slot: int32 =
			key.program == Program.Billboard ? BILLBOARD_UNIFORM_SLOT : MATERIAL_UNIFORM_SLOT;
		const block: Result<UniformBlock, UniformError> =
			reserveUniforms(context, slot, materialUniformFloats(key));
		assert block.ok;
	}
	assert context.uniforms.unreserved() == 0;
	const over: Result<UniformBlock, UniformError> =
		reserveUniforms(context, MATERIAL_UNIFORM_SLOT, 1);
	assert !over.ok && over.error == UniformError.PoolFull;
}

test "the shadow box is the casters' cut to the view across the light, keeping their near side" {
	const casters: Bounds3D = Bounds3D.fromPoints(vec3(-0.5, -0.5, -5.0), vec3(3.0, -0.2, 0.5));
	const box: Bounds3D = shadowBounds(DOWN, casters, identity());
	assert !box.isEmpty();
	assert near(box.min.x, 0.25 - 0.75 * 1.01) && near(box.max.x, 0.25 + 0.75 * 1.01);
	assert near(box.min.y, -0.35 - 0.15 * 1.01) && near(box.max.y, -0.35 + 0.15 * 1.01);
	assert near(box.min.z, -2.25 - 2.75 * 1.01) && near(box.max.z, -2.25 + 2.75 * 1.01);
	const beyond: Bounds3D = Bounds3D.fromPoints(vec3(-0.5, -0.5, -5.0), vec3(0.5, -0.2, 3.0));
	assert near(shadowBounds(DOWN, beyond, identity()).max.z, -2.0 + 3.0 * 1.01);
	const aside: Bounds3D = Bounds3D.fromPoints(vec3(2.0, -0.5, 0.0), vec3(3.0, -0.2, 0.5));
	assert shadowBounds(DOWN, aside, identity()).isEmpty();
	const behind: Bounds3D = Bounds3D.fromPoints(vec3(-0.5, -0.5, 2.0), vec3(0.5, -0.2, 3.0));
	assert shadowBounds(DOWN, behind, identity()).isEmpty();
	assert shadowBounds(DOWN, Bounds3D.empty(), identity()).isEmpty();
	const flat: Bounds3D = Bounds3D.fromPoints(vec3(-0.5, -0.5, 0.0), vec3(0.5, -0.2, 0.0));
	const thin: Bounds3D = shadowBounds(DOWN, flat, identity());
	assert thin.max.z - thin.min.z > 0.0009;
}

test "a shadow map reserves and owns its two blocks, and refuses no room or no size" {
	const small: DrawContext = DrawContext.withUniformCapacity(DIR_SHADOW_UNIFORM_LENGTH - 1);
	const full: Result<DirShadowMap, ShadowError> = DirShadowMap.create(small, 1024);
	assert !full.ok && full.error == ShadowError.UniformPoolFull;
	const context: DrawContext = DrawContext.withUniformCapacity(DIR_SHADOW_UNIFORM_LENGTH);
	const unsized: Result<DirShadowMap, ShadowError> = DirShadowMap.create(context, 0);
	assert !unsized.ok && unsized.error == ShadowError.Size;
	const made: Result<DirShadowMap, ShadowError> = DirShadowMap.create(context, 1024);
	assert made.ok;
	if (!made.ok) { return; }
	assert context.uniforms.used == DIR_SHADOW_UNIFORM_LENGTH;
	assert made.value.shadowBlock.slot == SHADOW_UNIFORM_SLOT;
	assert made.value.shadowBlock.length == SHADOW_UNIFORM_LENGTH;
	const given: Result<int32, UniformError> = releaseUniforms(context, made.value.shadowBlock);
	assert !given.ok && given.error == UniformError.Owned;
}

function itemOf(context: DrawContext, material: MaterialId): DrawItem {
	return {
		mesh: { store: context.serial, index: 0, generation: 1 },
		material: material,
		world: identity(),
	};
}

test "a caster whose material block is shorter than its shadow program's is refused by name" {
	const context: DrawContext = DrawContext.withUniformCapacity(
		DIR_SHADOW_UNIFORM_LENGTH + MOVING_MATERIAL_UNIFORM_LENGTH,
	);
	const map: Result<DirShadowMap, ShadowError> = DirShadowMap.create(context, 64);
	const block: Result<UniformBlock, UniformError> =
		reserveUniforms(context, MATERIAL_UNIFORM_SLOT, MOVING_MATERIAL_UNIFORM_LENGTH);
	assert map.ok && block.ok;
	if (!map.ok || !block.ok) { return; }
	const key: ProgramKey = ProgramKey.of(Program.LitTextured).withDissolve();
	const made: Result<MaterialId, MaterialError> = addMaterial(context, {
		...Material.keyed(key, RenderState.defaults(), Phase.Opaque)
			.withShadows(ShadowCasting.On, false),
		uniforms: block.value,
	});
	assert made.ok;
	if (!made.ok) { return; }
	const items: Vec<DrawItem> = [itemOf(context, made.value)];
	assert map.value.castsAll(items).ok;
	context.materials[made.value.index].uniforms = { ...block.value, length: 4 };
	const refused: Result<int32, ProgramError> = map.value.castsAll(items);
	assert !refused.ok && refused.error == ProgramError.BlockShort;
}

function castingMaterial(context: DrawContext, key: ProgramKey, block: UniformBlock): MaterialId {
	const made: Result<MaterialId, MaterialError> = addMaterial(context, {
		...Material.keyed(key, RenderState.defaults(), Phase.Opaque)
			.withShadows(ShadowCasting.On, false),
		uniforms: block,
	});
	if (!made.ok) { unreachable; }
	return made.value;
}

test "castsAll returns the error of the first failing item in item order" {
	const context: DrawContext = DrawContext.withUniformCapacity(
		DIR_SHADOW_UNIFORM_LENGTH + 2 * MOVING_MATERIAL_UNIFORM_LENGTH + BILLBOARD_UNIFORM_LENGTH,
	);
	const map: Result<DirShadowMap, ShadowError> = DirShadowMap.create(context, 64);
	const moving: Result<UniformBlock, UniformError> =
		reserveUniforms(context, MATERIAL_UNIFORM_SLOT, MOVING_MATERIAL_UNIFORM_LENGTH);
	const dissolving: Result<UniformBlock, UniformError> =
		reserveUniforms(context, MATERIAL_UNIFORM_SLOT, MOVING_MATERIAL_UNIFORM_LENGTH);
	const flat: Result<UniformBlock, UniformError> =
		reserveUniforms(context, BILLBOARD_UNIFORM_SLOT, BILLBOARD_UNIFORM_LENGTH);
	assert map.ok && moving.ok && dissolving.ok && flat.ok;
	if (!map.ok || !moving.ok || !dissolving.ok || !flat.ok) { return; }
	const fine: MaterialId = castingMaterial(context, ProgramKey.of(Program.Lit), moving.value);
	const short: MaterialId = castingMaterial(
		context, ProgramKey.of(Program.LitTextured).withDissolve(), dissolving.value);
	const refused: MaterialId = castingMaterial(context, cutBillboard(), flat.value);
	context.materials[short.index].uniforms = { ...dissolving.value, length: 4 };
	const notCast: Result<ProgramKey, ProgramError> = castIn(cutBillboard());
	assert !notCast.ok;
	if (notCast.ok) { return; }
	const shortFirst: Vec<DrawItem> = [
		itemOf(context, fine), itemOf(context, short), itemOf(context, refused),
		itemOf(context, short),
	];
	const first: Result<int32, ProgramError> = map.value.castsAll(shortFirst);
	assert !first.ok && first.error == ProgramError.BlockShort;
	const refusedFirst: Vec<DrawItem> = [
		itemOf(context, fine), itemOf(context, refused), itemOf(context, short),
		itemOf(context, refused),
	];
	const second: Result<int32, ProgramError> = map.value.castsAll(refusedFirst);
	assert !second.ok && second.error == notCast.error;
	const again: Result<int32, ProgramError> = map.value.castsAll(shortFirst);
	assert !again.ok && again.error == ProgramError.BlockShort;
}

test "a mesh the GPU morphs casts its morphed shape, not the one it rests in" {
	const context: DrawContext = DrawContext.withUniformCapacity(DIR_SHADOW_UNIFORM_LENGTH);
	const map: Result<DirShadowMap, ShadowError> = DirShadowMap.create(context, 64);
	assert map.ok;
	if (!map.ok) { return; }
	const none: UniformBlock = { store: 0, slot: 0, offset: 0, length: 0, generation: 0 };
	const rigid: DrawItem = itemOf(context, castingMaterial(context, ProgramKey.of(Program.Lit), none));
	const bent: DrawItem = { ...rigid, morph: { descriptor: 1, slab: 0, bounds: Bounds3D.empty() } };
	const items: Vec<DrawItem> = [rigid, bent];
	assert map.value.castsAll(items).ok;
	assert !keyFor(map.value.cast.keys, rigid).morphed && keyFor(map.value.cast.keys, bent).morphed;
}

test "castsAll keys each material once, counts every caster, and rereads a changed material" {
	const context: DrawContext = DrawContext.withUniformCapacity(DIR_SHADOW_UNIFORM_LENGTH);
	const map: Result<DirShadowMap, ShadowError> = DirShadowMap.create(context, 64);
	assert map.ok;
	if (!map.ok) { return; }
	const none: UniformBlock = { store: 0, slot: 0, offset: 0, length: 0, generation: 0 };
	const lit: MaterialId = castingMaterial(context, ProgramKey.of(Program.Lit), none);
	const silent: MaterialId = castingMaterial(context, ProgramKey.of(Program.Lit), none);
	context.materials[silent.index].castShadows = ShadowCasting.Off;
	let items: Vec<DrawItem> = [
		itemOf(context, lit), itemOf(context, silent), itemOf(context, lit), itemOf(context, lit),
		itemOf(context, silent),
	];
	const counted: Result<int32, ProgramError> = map.value.castsAll(items);
	assert counted.ok && counted.value == 3;
	assert map.value.cast.keys[lit.index] == castAs(ProgramKey.of(Program.Lit));
	const textured: ProgramKey = ProgramKey.of(Program.LitTextured);
	context.materials[lit.index].program = textured;
	const later: MaterialId = castingMaterial(context, ProgramKey.of(Program.UnlitTextured), none);
	items.push(itemOf(context, later));
	const recounted: Result<int32, ProgramError> = map.value.castsAll(items);
	assert recounted.ok && recounted.value == 4;
	assert map.value.cast.keys[lit.index] == castAs(textured);
	assert map.value.cast.keys[later.index] == castAs(ProgramKey.of(Program.UnlitTextured));
}

test "a colour key cuts the shadow of a material that cuts no alpha" {
	const context: DrawContext = DrawContext.withUniformCapacity(
		DIR_SHADOW_UNIFORM_LENGTH + MOVING_MATERIAL_UNIFORM_LENGTH,
	);
	const map: Result<DirShadowMap, ShadowError> = DirShadowMap.create(context, 64);
	const block: Result<UniformBlock, UniformError> =
		reserveUniforms(context, MATERIAL_UNIFORM_SLOT, MOVING_MATERIAL_UNIFORM_LENGTH);
	assert map.ok && block.ok;
	if (!map.ok || !block.ok) { return; }
	const moving: ProgramKey = ProgramKey.of(Program.LitTextured).withUvTransform();
	const made: MaterialId = castingMaterial(context, moving, block.value);
	const items: Vec<DrawItem> = [itemOf(context, made)];
	let values: Vec<float32> = movingDefaults(moving);
	assert writeUniforms(context, block.value, values).ok && map.value.castsAll(items).ok;
	assert keyFor(map.value.cast.keys, items[0]) == castAs(moving) && !castAs(moving).cutout;
	values[movingBase(moving) + MOVING_COLOR_KEY + 3] = 1.0;
	assert writeUniforms(context, block.value, values).ok && map.value.castsAll(items).ok;
	assert keyFor(map.value.cast.keys, items[0]) == castAs(moving.withCutout());
}

test "a frame with a shadow map refuses a caster with no shadow output before it writes" {
	const context: DrawContext = DrawContext.withUniformCapacity(
		RENDERER_UNIFORM_LENGTH + DIR_SHADOW_UNIFORM_LENGTH + BILLBOARD_UNIFORM_LENGTH,
	);
	const created: Result<Renderer, RendererError> = Renderer.create(context);
	const map: Result<DirShadowMap, ShadowError> = DirShadowMap.create(context, 256);
	assert created.ok && map.ok;
	if (!created.ok || !map.ok) { return; }
	const core: Renderer = created.value;
	assert core.sceneGlobals.length == 3 && core.sceneGlobals[2] == core.frameBlock;
	attachShadow(core, map.value);
	assert core.sceneGlobals.length == 4 && core.sceneGlobals[3] == map.value.shadowBlock;
	const block: Result<UniformBlock, UniformError> =
		reserveUniforms(context, BILLBOARD_UNIFORM_SLOT, BILLBOARD_UNIFORM_LENGTH);
	if (!block.ok) { unreachable; }
	const caster: Material = {
		...Material.keyed(cutBillboard(), RenderState.defaults(), Phase.Opaque),
		texture0: 5 as ImageViewId,
		sampler0: 6 as SamplerId,
		uniforms: block.value,
		castShadows: ShadowCasting.On,
	};
	const material: Result<MaterialId, MaterialError> = addMaterial(context, caster);
	assert material.ok;
	if (!material.ok) { return; }
	const quads: MeshId = added(context, GpuMesh.billboards(9 as BufferId, 1));
	let items: Vec<DrawItem> = [{ ...itemOf(context, material.value), mesh: quads }];
	let camera: Vec<float32> = new Array(VERTEX_UNIFORM_LENGTH);
	camera[0] = 7.0;
	const lights: Vec<float32> = new Array(LIGHT_UNIFORM_LENGTH);
	const began: Result<boolean, RendererError> = beginFrame(core, items, camera, lights);
	assert !began.ok && began.error == RendererError.ProgramNotCast;
	assert context.uniforms.values[core.cameraBlock.offset] == 0.0 && core.generation == 0;
	attachShadow(core, null);
	assert core.sceneGlobals.length == 3;
}

function inverseFrom(projection: CameraProjection): Mat4 {
	const camera: Camera3D = {
		position: vec3(0.0, 4.0, 4.0), yaw: 0.0, pitch: 0.785398,
		nearPlane: 0.1, farPlane: 20.0, projection: projection,
	};
	return resolvedView(camera, 320, 240).inverseViewProj;
}

// World boxes across DOWN's axes: light x is world x, light y is -z, light z is -y.
function acrossDown(min: Vec3, max: Vec3): Bounds3D {
	return Bounds3D.fromPoints(vec3(min.x, -max.z, -max.y), vec3(max.x, -min.z, -min.y));
}

test "a perspective camera's shadow box spreads with its frustum and keeps its near plane" {
	const perspective: Mat4 = inverseFrom({ kind: ProjectionKind.Perspective, fovY: 0.6 });
	const orthographic: Mat4 = inverseFrom({
		kind: ProjectionKind.Orthographic, worldPerTexel: 0.02, snap: false,
	});
	const wide: Bounds3D = acrossDown(vec3(5.8, 0.0, -6.2), vec3(6.2, 1.0, -5.8));
	assert !shadowBounds(DOWN, wide, perspective).isEmpty();
	assert shadowBounds(DOWN, wide, orthographic).isEmpty();
	const atNear: Bounds3D = acrossDown(vec3(-0.05, 3.74, 3.74), vec3(0.05, 3.84, 3.84));
	const kept: Bounds3D = shadowBounds(DOWN, atNear, perspective);
	assert !kept.isEmpty() && kept.min.x <= -0.05 && kept.max.x >= 0.05;
	const pastFar: Bounds3D = acrossDown(vec3(-0.5, -16.0, -17.0), vec3(0.5, -15.0, -16.0));
	assert shadowBounds(DOWN, pastFar, perspective).isEmpty();
}

function cutBillboard(): ProgramKey {
	return ProgramKey.of(Program.Billboard).withCutout();
}
