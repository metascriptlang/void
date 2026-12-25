import { approx } from "./helpers";
import { Mat4, Vec4, identity, vec3 } from "../math/math3d";
import {
	Program,
	ProgramKey,
	withSkin,
	SKIN_UNIFORM_SLOT,
	SKIN_UNIFORM_LENGTH,
	layoutFloats,
	layoutPerInstance,
	Preset,
	ProgramError,
	VertexLayout,
	drawnIn,
	castIn,
	declares,
	textureSlotMask,
	samplerSlotMask,
	movingBase,
	FRAME_UNIFORM_SLOT,
	FRAME_UNIFORM_LENGTH,
	MOVING_UV_MATRIX,
	MOVING_UV_OFFSET,
	MOVING_UV_SCROLL,
	PBR_UV_MATRIX,
	PBR_UV_OFFSET,
	PBR_UV_SCROLL,
	PBR_PARALLAX_STEPS,
	MOVING_BACK_UV_MATRIX,
	MOVING_MATERIAL_UNIFORM_LENGTH,
	MOVING_UNLIT_MATERIAL_UNIFORM_LENGTH,
	UNLIT_MATERIAL_UNIFORM_LENGTH,
	UNLIT_MATERIAL_COLOR,
	MATERIAL_COLOR,
	BACK_VIEW_SLOT,
	DISSOLVE_VIEW_SLOT,
	DISSOLVE_SAMPLER_SLOT,
	EMISSIVE_VIEW_SLOT,
	NORMAL_VIEW_SLOT,
	EMISSIVE_LENGTH,
	emissiveBase,
	MOVING_LENGTH,
	MOVING_FADE_FAR_START,
	MOVING_FADE_FAR_END,
	VERTEX_UNIFORM_SLOT,
	VERTEX_UNIFORM_LENGTH,
	LIGHT_UNIFORM_SLOT,
	LIGHT_UNIFORM_LENGTH,
	MATERIAL_UNIFORM_SLOT,
	DECAL_UNIFORM_LENGTH,
	LINE_UNIFORM_LENGTH,
	SCENE_DEPTH_VIEW_SLOT,
	MATERIAL_UNIFORM_LENGTH,
	PBR_MATERIAL_UNIFORM_LENGTH,
	BILLBOARD_UNIFORM_SLOT,
	BILLBOARD_UNIFORM_LENGTH,
	uniformBlockLength,
	vertexLayoutOf,
	readsInstanceRows,
	MATERIAL_ALPHA_KILL,
	METAL_ROUGH_VIEW_SLOT,
	OCCLUSION_VIEW_SLOT,
	SHADOW_UNIFORM_SLOT,
	SHADOW_UNIFORM_LENGTH,
	SHADOW_VIEW_SLOT,
	SHADOW_SAMPLER_SLOT,
	SPOT_SHADOW_VIEW_SLOT,
	SPOT_SHADOW_SAMPLER_SLOT,
	CUBE_SHADOW_VIEW_SLOT,
	SHADOW_SCENE_VIEWS,
	SHADOW_SCENE_SAMPLERS,
	ENV_SCENE_VIEWS,
	ENV_SCENE_SAMPLERS,
	CLUSTER_SCENE_VIEWS,
	LIGHT_RECORDS_VIEW_SLOT,
	CLUSTER_SCENE_SAMPLERS,
	COOKIE_VIEW_SLOT,
	AMBIENT_OCCLUSION_VIEW_SLOT,
	COOKIE_SAMPLER_SLOT,
	ENV_DIFFUSE_VIEW_SLOT,
	ENV_SPECULAR_VIEW_SLOT,
	ENV_SAMPLER_SLOT,
	withPbr,
	withPbrMaps,
	withShadowed,
	withNormalMap,
	describe,
	bits,
	isScreenProgram,
	SAO_UNIFORM_SLOT,
	SAO_UNIFORM_LENGTH,
	SAO_DEPTH_VIEW_SLOT,
	SAO_NOISE_VIEW_SLOT,
	SAO_NOISE_SAMPLER_SLOT,
	ProgramRows,
	ProgramTableFault,
	programRowsOf,
	rowOf,
} from "../void3d/gpu3d";
import { GPU3D_PROGRAM_TABLE_LENGTH, PROGRAM_KEYS } from "../void3d/programTableData.ms";
import { BLUR_UNIFORM_SLOT, BLUR_UNIFORM_LENGTH } from "../void3d/blur";
import { COLOR_MATRIX_UNIFORM_SLOT, COLOR_MATRIX_UNIFORM_LENGTH } from "../void3d/colorMatrixPass";
import { UNIFORM_SLOTS, contextGeneration, storageSlotMask } from "../gpu/door";
import { KEPT_ROWS_SLOT } from "../void3d/draw";
import { doorProgram, residentOf, withCutout } from "../void3d/gpu3d";
import { BINDING_VIEW, BINDING_SAMPLER, BINDING_VERTEX_OFFSET } from "../gpu/draw";
import { RenderState, Blend, BlendMode, Face } from "../gpu/state";
import { MeshData } from "../void3d/meshData";
import {
	Material, MaterialKind, Phase, UniformBlock, NO_UNIFORMS, movingDefaults,
	MATERIAL_TEXTURE_ROLES, viewSlotOf, colorRole,
} from "../void3d/material";
import {
	DrawContext,
	DrawItem,
	GpuMesh,
	MeshId,
	MaterialId,
	MaterialError,
	addMesh,
	addMaterial,
	releaseMaterial,
	releaseMesh,
	releaseUniforms,
	reserveUniforms,
	writeUniforms,
} from "../void3d/draw";
import { UniformError } from "../void3d/uniformPool";
import { added, litShape } from "./drawHelpers";
import {
	Renderer, RendererError, RENDERER_UNIFORM_LENGTH, beginFrame, setElapsedTime, setTimeWrap,
	setExposure,
	setCameraPosition,
	setToneMode,
	ToneMode,
	exposureMultiplier,
	frameTime,
} from "../void3d/renderer";
import {
	POST_UNIFORM_SLOT,
	POST_UNIFORM_LENGTH,
	BLIT_UNIFORM_SLOT,
	BLIT_UNIFORM_LENGTH,
} from "../void3d/pixelArtRenderer";
import {
	ForwardRenderer,
	ForwardError,
	FORWARD_UNIFORM_LENGTH,
	FORWARD_HDR_UNIFORM_LENGTH,
	renderFrame,
	closeForward,
} from "../void3d/forwardRenderer";
import {
	ToneMapPass,
	TONE_MAP_UNIFORM_SLOT,
	TONE_MAP_UNIFORM_LENGTH,
	linearBackground,
	toneMappedBackground,
	toneCurved,
} from "../void3d/toneMap";
import { BLOOM_UNIFORM_SLOT, BLOOM_UNIFORM_LENGTH } from "../void3d/bloom";
import { BufferId, ImageViewId, NO_BUFFER, NO_IMAGE, SamplerId } from "../gpu/handles";

function pixelArt(program: Program): ProgramKey {
	return ProgramKey.of(program).withPreset(Preset.PixelArt);
}

function drawnAs(key: ProgramKey, preset: Preset): ProgramKey {
	const drawn: Result<ProgramKey, ProgramError> = drawnIn(key, preset, false);
	if (drawn.ok) { return drawn.value; }
	console.log(`${key.describe()} is not drawn in ${preset.toString()}`);
	unreachable;
}

function contextNaming(program: ProgramKey, capacity: int32): DrawContext {
	let context: DrawContext = DrawContext.withUniformCapacity(capacity);
	const plain: Material = Material.keyed(program, RenderState.defaults(), Phase.Opaque);
	const _named: Result<MaterialId, MaterialError> = addMaterial(context, plain);
	return context;
}

function firstMaterial(context: DrawContext): MaterialId {
	return { store: context.serial, index: 0, generation: 1 };
}

// Drawn with the first mesh of its context, which a renderer adds when it is made (its screen
// triangle).
function itemOf(context: DrawContext, material: MaterialId): DrawItem {
	const world: Mat4 = identity();
	return {
		mesh: { store: context.serial, index: 0, generation: 1 },
		material: material,
		world: world,
	};
}

// A billboard material over a block of its own, from what `context` has left.
function billboardMaterial(context: DrawContext, texture: uint32, sampler: uint32): MaterialId {
	const block: UniformBlock =
		try reserveUniforms(
			context,
			BILLBOARD_UNIFORM_SLOT,
			BILLBOARD_UNIFORM_LENGTH,
		) catch NO_UNIFORMS;
	const added: Result<MaterialId, MaterialError> = addMaterial(context, {
		...Material.keyed(cutBillboard(), RenderState.defaults(), Phase.Opaque),
		texture0: texture as ImageViewId,
		sampler0: sampler as SamplerId,
		uniforms: block,
	});
	if (!added.ok) { unreachable; }
	return added.value;
}

const EVERY_PROGRAM: Vec<Program> = [
	Program.Lit, Program.Particle, Program.Billboard, Program.Copy, Program.Post, Program.Blit,
	Program.LitTextured, Program.UnlitTextured, Program.BloomDownsampleFirst,
	Program.BloomDownsample, Program.BloomUpsample, Program.OutlineMask, Program.OutlineMix,
	Program.OutlineWidth, Program.ParticleVisual, Program.Decal, Program.Sao, Program.Blur,
	Program.Line, Program.Fxaa, Program.ColorMatrix, Program.Outline, Program.LitResident,
	Program.SoftParticle,
];

const SCENE_PROGRAMS: Vec<Program> = [
	Program.Lit, Program.Particle, Program.Billboard, Program.LitTextured, Program.UnlitTextured,
	Program.ParticleVisual,
];

function layoutFor(key: ProgramKey): VertexLayout {
	if (key.skinned) {
		if (key.normalMap) { return VertexLayout.SkinLitTexturedTangent; }
		const lit: boolean = key.program == Program.Lit || key.program == Program.Outline;
		return lit ? VertexLayout.SkinLit : VertexLayout.SkinLitTextured;
	}
	if (key.normalMap) { return VertexLayout.LitTexturedTangent; }
	return match (key.program) {
		Program.Lit => VertexLayout.Lit,
		Program.LitResident => VertexLayout.LitResident,
		Program.Particle => VertexLayout.Particle,
		Program.Billboard => VertexLayout.Billboard,
		Program.ParticleVisual => VertexLayout.ParticleVisual,
		Program.SoftParticle => VertexLayout.ParticleVisual,
		Program.Decal => VertexLayout.Lit,
		Program.Copy => VertexLayout.Fullscreen,
		Program.Post => VertexLayout.Fullscreen,
		Program.Blit => VertexLayout.Fullscreen,
		Program.BloomDownsampleFirst => VertexLayout.Fullscreen,
		Program.BloomDownsample => VertexLayout.Fullscreen,
		Program.BloomUpsample => VertexLayout.Fullscreen,
		Program.OutlineMask => VertexLayout.Fullscreen,
		Program.OutlineMix => VertexLayout.Fullscreen,
		Program.OutlineWidth => VertexLayout.Fullscreen,
		Program.Sao => VertexLayout.Fullscreen,
		Program.Blur => VertexLayout.Fullscreen,
		Program.LitTextured => VertexLayout.LitTextured,
		Program.UnlitTextured => VertexLayout.LitTextured,
		Program.Line => VertexLayout.LitTextured,
		Program.Fxaa => VertexLayout.Fullscreen,
		Program.ColorMatrix => VertexLayout.Fullscreen,
		Program.Outline => VertexLayout.Lit,
	};
}

function everyKey(): Vec<ProgramKey> {
	let keys: Vec<ProgramKey> = [];
	for (const program of EVERY_PROGRAM) {
		for (const preset of [Preset.Core, Preset.PixelArt, Preset.Shadow]) {
			for (const premultiplied of [false, true]) {
				for (const cutout of [false, true]) {
					for (const shadowed of [false, true]) {
						for (let features = 0; features < 64; features++) {
							keys.push({
								program: program, preset: preset,
								premultiplied: premultiplied, cutout: cutout, shadowed: shadowed,
								uvTransform: (features & 1) != 0, backTexture: (features & 2) != 0,
								dissolve: (features & 4) != 0, emissive: (features & 8) != 0,
								normalMap: (features & 16) != 0, skinned: (features & 32) != 0,
								normalMrt: false,
							});
						}
					}
				}
			}
		}
	}
	return keys;
}

test "every key packs to bits of its own, and each declared one reads its program's layout" {
	let seen: Vec<boolean> = [];
	for (let bits = 0; bits < 65536; bits++) { seen.push(false); }
	let declared: int32 = 0;
	for (const key of everyKey()) {
		const bits: int32 = key.bits();
		assert bits >= 0 && bits < 65536 && !seen[bits];
		seen[bits] = true;
		if (declares(key)) {
			declared = declared + 1;
			assert vertexLayoutOf(key) == layoutFor(key);
		}
	}
	// A lit cut under a UV transform: core and pixel-art, each alone and shadowed, and its caster.
	const movedCuts: int32 = (2 * 2 + 1) * 2;
	// The caster of a cut with a normal map; both also skinned.
	const mappedCuts: int32 = 2;
	assert declared == 174 + 6 + 1 + 1 + 1 + 1 + 1 + 1 + 2 + 4 + 3 + 26 + 2 + movedCuts + mappedCuts;
}

test "every declared key finds its own row in the sorted table, and an undeclared key none" {
	const table: Result<ProgramRows, ProgramTableFault> = programRowsOf(PROGRAM_KEYS);
	assert table.ok;
	for (let i = 0; i < GPU3D_PROGRAM_TABLE_LENGTH; i++) {
		assert rowOf(table.value, PROGRAM_KEYS[i]) == i;
	}
	assert rowOf(table.value, 1 << 30) == -1;
	assert !declares(ProgramKey.of(Program.Fxaa).withPreset(Preset.Shadow));
}

test "a table that declares a key twice, or one past the key's width, is refused by that key" {
	const twice: Result<ProgramRows, ProgramTableFault> = programRowsOf([3, 1 << 25, 3]);
	assert !twice.ok && twice.error.key == 3 && twice.error.twice;
	const negative: Result<ProgramRows, ProgramTableFault> = programRowsOf([3, -8]);
	assert !negative.ok && negative.error.key == -8 && !negative.error.twice;
	const wide: Result<ProgramRows, ProgramTableFault> = programRowsOf([1 << 30, 0, 1 << 22]);
	assert wide.ok && rowOf(wide.value, 1 << 22) == 2 && rowOf(wide.value, 1 << 30) == 0;
}

test "the FXAA program is a screen program of the core, with a view and a sampler and no block" {
	const key: ProgramKey = ProgramKey.of(Program.Fxaa);
	assert (Program.Fxaa as int32) == 19 && declares(key) && isScreenProgram(Program.Fxaa);
	assert !declares(key.withPreset(Preset.PixelArt)) && !declares(key.withPreset(Preset.Shadow));
	assert vertexLayoutOf(key) == VertexLayout.Fullscreen;
	assert declaredSlots(key) == 0;
	assert textureSlotMask(key) == 1 && samplerSlotMask(key) == 1;
}

test "the colour matrix program is a core screen program with its block, two views, two samplers" {
	const key: ProgramKey = ProgramKey.of(Program.ColorMatrix);
	assert (Program.ColorMatrix as int32) == 20 && declares(key);
	assert isScreenProgram(Program.ColorMatrix);
	assert !declares(key.withPreset(Preset.PixelArt)) && !declares(key.withPreset(Preset.Shadow));
	assert vertexLayoutOf(key) == VertexLayout.Fullscreen;
	assert uniformBlockLength(key, COLOR_MATRIX_UNIFORM_SLOT) == COLOR_MATRIX_UNIFORM_LENGTH;
	assert textureSlotMask(key) == 3 && samplerSlotMask(key) == 3;
}

test "the blur program is a screen program of the core, with its block, a view and a sampler" {
	const key: ProgramKey = ProgramKey.of(Program.Blur);
	assert (Program.Blur as int32) == 17 && declares(key) && isScreenProgram(Program.Blur);
	assert !declares(key.withPreset(Preset.PixelArt)) && !declares(key.withPreset(Preset.Shadow));
	assert vertexLayoutOf(key) == VertexLayout.Fullscreen;
	assert uniformBlockLength(key, BLUR_UNIFORM_SLOT) == BLUR_UNIFORM_LENGTH;
	assert textureSlotMask(key) == 1 && samplerSlotMask(key) == 1;
}

test "the SAO program is a core screen program with its block, three views and the noise sampler" {
	const key: ProgramKey = ProgramKey.of(Program.Sao);
	assert (Program.Sao as int32) == 16 && declares(key) && isScreenProgram(Program.Sao);
	assert !declares(key.withPreset(Preset.PixelArt)) && !declares(key.withPreset(Preset.Shadow));
	assert vertexLayoutOf(key) == VertexLayout.Fullscreen;
	assert uniformBlockLength(key, SAO_UNIFORM_SLOT) == SAO_UNIFORM_LENGTH;
	assert textureSlotMask(key) == (1 << (SAO_DEPTH_VIEW_SLOT as uint32)) + (1 << (SAO_NOISE_VIEW_SLOT as uint32));
	assert samplerSlotMask(key) == 1 << (SAO_NOISE_SAMPLER_SLOT as uint32);
}

test "the decal program is the core's alone, on the Lit layout, and reads the scene depth" {
	const key: ProgramKey = ProgramKey.of(Program.Decal);
	assert (Program.Decal as int32) == 15 && declares(key);
	assert !declares(key.withPreset(Preset.PixelArt)) && !declares(key.withPreset(Preset.Shadow));
	assert vertexLayoutOf(key) == VertexLayout.Lit;
	assert uniformBlockLength(key, MATERIAL_UNIFORM_SLOT) == DECAL_UNIFORM_LENGTH;
	assert uniformBlockLength(key, FRAME_UNIFORM_SLOT) == FRAME_UNIFORM_LENGTH;
	assert textureSlotMask(key) == 1 + (1 << (SCENE_DEPTH_VIEW_SLOT as uint32));
	assert samplerSlotMask(key) == 1;
}

test "the line program is the core's alone, on the lit-textured layout, with its own block" {
	const key: ProgramKey = ProgramKey.of(Program.Line);
	assert (Program.Line as int32) == 18 && declares(key) && !isScreenProgram(Program.Line);
	assert !declares(key.withPreset(Preset.PixelArt)) && !declares(key.withPreset(Preset.Shadow));
	assert vertexLayoutOf(key) == VertexLayout.LitTextured;
	assert uniformBlockLength(key, VERTEX_UNIFORM_SLOT) == VERTEX_UNIFORM_LENGTH;
	assert uniformBlockLength(key, MATERIAL_UNIFORM_SLOT) == LINE_UNIFORM_LENGTH;
	assert uniformBlockLength(key, FRAME_UNIFORM_SLOT) == FRAME_UNIFORM_LENGTH;
	assert textureSlotMask(key) == 0 && samplerSlotMask(key) == 0;
}

test "skin programs own slot7 and keep matching colour/shadow layouts" {
	for (const program of [Program.Lit, Program.LitTextured, Program.UnlitTextured]) {
		const key = ProgramKey.of(program).withSkin();
		assert key.bits() == (ProgramKey.of(program).bits() | (1 << 15));
		for (const preset of [Preset.Core, Preset.PixelArt]) {
			const drawn = drawnIn(key, preset, false);
			assert drawn.ok;
			if (!drawn.ok) { continue; }
			assert uniformBlockLength(drawn.value, SKIN_UNIFORM_SLOT) == SKIN_UNIFORM_LENGTH;
			const expected: int32 = program == Program.Lit ? 18 : 20;
			assert layoutFloats(vertexLayoutOf(drawn.value), 0) == expected;
		}
		const caster = castIn(key);
		assert caster.ok;
		if (caster.ok) {
			assert caster.value.skinned;
			assert uniformBlockLength(caster.value, SKIN_UNIFORM_SLOT) == SKIN_UNIFORM_LENGTH;
			assert vertexLayoutOf(caster.value) == vertexLayoutOf(key);
		}
	}
}

test "skin tangent layouts retain24 floats and uniform7 for both presets and shadows" {
	const key = ProgramKey.of(Program.LitTextured).withNormalMap().withSkin();
	for (const preset of [Preset.Core, Preset.PixelArt, Preset.Shadow]) {
		const variant = key.withPreset(preset);
		assert declares(variant);
		assert vertexLayoutOf(variant) == VertexLayout.SkinLitTexturedTangent;
		assert layoutFloats(vertexLayoutOf(variant), 0) == 24;
		assert uniformBlockLength(variant, SKIN_UNIFORM_SLOT) == SKIN_UNIFORM_LENGTH;
	}
}

test "every core normal MRT mesh key retains its skinned palette and separate feature bits" {
	let checked: int32 = 0;
	for (const program of [Program.Lit, Program.LitTextured, Program.UnlitTextured]) {
		for (let features = 0; features < 256; features++) {
			const key: ProgramKey = {
				...ProgramKey.of(program), normalMrt: true,
				premultiplied: (features & 1) != 0, cutout: (features & 2) != 0,
				shadowed: (features & 4) != 0, uvTransform: (features & 8) != 0,
				backTexture: (features & 16) != 0, dissolve: (features & 32) != 0,
				emissive: (features & 64) != 0, normalMap: (features & 128) != 0,
			};
			if (!declares(key)) { continue; }
			const skin = key.withSkin();
			assert declares(skin) && skin.normalMrt && skin.skinned;
			assert skin.bits() == (key.bits() | (1 << 15));
			assert skin.bits() >= (1 << 16) && skin.bits() < 131072;
			assert uniformBlockLength(skin, SKIN_UNIFORM_SLOT) == SKIN_UNIFORM_LENGTH;
			checked++;
		}
	}
	// The last two are a lit cut under a UV transform, alone and shadowed.
	assert checked == 37 + 6 + 2;
}

test "both presets draw every scene program's key in their own, and no screen program" {
	for (const program of SCENE_PROGRAMS) {
		const key: ProgramKey = ProgramKey.of(program);
		assert drawnAs(key, Preset.Core) == key;
		assert drawnAs(key, Preset.PixelArt) == pixelArt(program);
	}
	const screens: Vec<ProgramKey> = [
		ProgramKey.of(Program.Copy), ProgramKey.of(Program.Post), pixelArt(Program.Post),
		pixelArt(Program.Blit), ProgramKey.of(Program.BloomDownsampleFirst),
		ProgramKey.of(Program.BloomDownsample), ProgramKey.of(Program.BloomUpsample),
	];
	for (const screen of screens) {
		assert declares(screen);
		for (const preset of [Preset.Core, Preset.PixelArt]) {
			const drawn: Result<ProgramKey, ProgramError> = drawnIn(screen, preset, false);
			assert !drawn.ok && drawn.error == ProgramError.NotDrawn;
		}
	}
	const named: Result<ProgramKey, ProgramError> =
		drawnIn(pixelArt(Program.Lit), Preset.PixelArt, false);
	assert !named.ok && named.error == ProgramError.NotDrawn;
}

test "a material whose key the build does not declare is refused when it is added" {
	let context: DrawContext = DrawContext.withUniformCapacity(0);
	const copy: Material = Material.keyed(pixelArt(Program.Copy), RenderState.defaults(),
		Phase.Opaque);
	const refused: Result<MaterialId, MaterialError> = addMaterial(context, copy);
	assert !refused.ok && refused.error == MaterialError.UndeclaredProgram;
	assert context.liveMaterials() == 0;
}

test "the core refuses a material it does not draw before it writes the camera" {
	let context: DrawContext = contextNaming(pixelArt(Program.Billboard), RENDERER_UNIFORM_LENGTH);
	const created: Result<Renderer, RendererError> = Renderer.create(context);
	assert created.ok;
	if (created.ok) {
		let core: Renderer = created.value;
		let items: Vec<DrawItem> = [itemOf(context, firstMaterial(context))];
		let camera: Vec<float32> = new Array(VERTEX_UNIFORM_LENGTH);
		camera[0] = 7.0;
		const lights: Vec<float32> = new Array(LIGHT_UNIFORM_LENGTH);
		const began: Result<boolean, RendererError> =
			beginFrame(core, items, camera, lights);
		assert !began.ok && began.error == RendererError.ProgramNotDrawn;
		assert context.uniforms.values[core.cameraBlock.offset] == 0.0 && core.generation == 0;
	}
}

test "the forward preset takes the core's blocks and a copy material and draws core programs" {
	let small: DrawContext = DrawContext.withUniformCapacity(FORWARD_UNIFORM_LENGTH - 1);
	const background: Vec4 = { x: 0.0, y: 0.0, z: 0.0, w: 1.0 };
	const refused: Result<ForwardRenderer, ForwardError> =
		ForwardRenderer.create(small, background);
	assert !refused.ok && refused.error == ForwardError.UniformPoolFull;
	let context: DrawContext = contextNaming(pixelArt(Program.Billboard), FORWARD_UNIFORM_LENGTH);
	const created: Result<ForwardRenderer, ForwardError> =
		ForwardRenderer.create(context, background);
	assert created.ok;
	if (created.ok) {
		let forward: ForwardRenderer = created.value;
		assert context.uniforms.used == FORWARD_UNIFORM_LENGTH;
		assert context.materials[forward.copyMaterial.index].program ==
			ProgramKey.of(Program.Copy);
		const copyPass: RenderState = context.materials[forward.copyMaterial.index].pass;
		assert copyPass.blendSource == Blend.One && copyPass.blendDestination == Blend.Zero;
		assert context.materials[forward.overMaterial.index].program ==
			ProgramKey.of(Program.Copy);
		const overPass: RenderState = context.materials[forward.overMaterial.index].pass;
		assert overPass.blendSource == Blend.One;
		assert overPass.blendDestination == Blend.OneMinusSourceAlpha;
		assert overPass.blendAlphaSource == Blend.One;
		assert overPass.blendAlphaDestination == Blend.OneMinusSourceAlpha;
		assert !overPass.depthWrite && overPass.culling == Face.None;
		assert forward.core.preset == Preset.Core;
		let items: Vec<DrawItem> = [itemOf(context, firstMaterial(context))];
		const camera: Vec<float32> = new Array(VERTEX_UNIFORM_LENGTH);
		const lights: Vec<float32> = new Array(LIGHT_UNIFORM_LENGTH);
		const unsized: Result<int32, ForwardError> =
			renderFrame(forward, items, camera, lights, 0, 480);
		assert !unsized.ok && unsized.error == ForwardError.TargetSize;
		const preset: Result<int32, ForwardError> =
			renderFrame(forward, items, camera, lights, 640, 480);
		assert !preset.ok && preset.error == ForwardError.ProgramNotDrawn;
		assert forward.core.generation == 0 && forward.colorTarget.image == NO_IMAGE;
	}
}

test "an HDR forward preset is refused by name where Rgba16f does not render, before it reserves" {
	let context: DrawContext = DrawContext.withUniformCapacity(FORWARD_HDR_UNIFORM_LENGTH);
	const background: Vec4 = { x: 0.0, y: 0.0, z: 0.0, w: 1.0 };
	const refused: Result<ForwardRenderer, ForwardError> =
		ForwardRenderer.createHdrWhere(context, background, false);
	assert !refused.ok && refused.error == ForwardError.HdrUnsupported;
	assert context.uniforms.used == 0 && context.liveMaterials() == 0;
}

test "an HDR forward preset takes a tone map block and material, and its core writes linear" {
	const background: Vec4 = { x: 0.0, y: 0.0, z: 0.0, w: 1.0 };
	let small: DrawContext = DrawContext.withUniformCapacity(FORWARD_HDR_UNIFORM_LENGTH - 1);
	const tight: Result<ForwardRenderer, ForwardError> =
		ForwardRenderer.createHdrWhere(small, background, true);
	assert !tight.ok && tight.error == ForwardError.UniformPoolFull;
	assert small.uniforms.used == 0 && small.liveMaterials() == 0;
	let context: DrawContext = DrawContext.withUniformCapacity(FORWARD_HDR_UNIFORM_LENGTH);
	const created: Result<ForwardRenderer, ForwardError> =
		ForwardRenderer.createHdrWhere(context, background, true);
	assert created.ok;
	if (created.ok) {
		let forward: ForwardRenderer = created.value;
		assert forward.core.linearOutput;
		assert context.uniforms.used == FORWARD_HDR_UNIFORM_LENGTH;
		assert context.liveMaterials() == 6;
		const pass: ToneMapPass | null = forward.toneMap;
		assert pass !== null;
		if (pass !== null) {
			const toneMap: ProgramKey = context.materials[pass.material.index].program;
			assert toneMap == ProgramKey.of(Program.Post);
			assert pass.block.block.slot == TONE_MAP_UNIFORM_SLOT;
		}
		closeForward(forward);
		assert context.liveMaterials() == 0;
	}
	let ldrContext: DrawContext = DrawContext.withUniformCapacity(FORWARD_UNIFORM_LENGTH);
	const ldr: Result<ForwardRenderer, ForwardError> =
		ForwardRenderer.create(ldrContext, background);
	assert ldr.ok && ldr.value.toneMap === null && !ldr.value.core.linearOutput;
}

test "the tone modes are ToneMapping's mode numbers, and a core starts on the linear one" {
	assert (ToneMode.Linear as int32) == 0 && (ToneMode.Reinhard as int32) == 1;
	assert (ToneMode.Filmic as int32) == 2 && (ToneMode.Neutral as int32) == 3;
	let context: DrawContext = DrawContext.withUniformCapacity(RENDERER_UNIFORM_LENGTH);
	const created: Result<Renderer, RendererError> = Renderer.create(context);
	assert created.ok;
	if (created.ok) {
		let core: Renderer = created.value;
		assert core.toneMode == ToneMode.Linear;
		core.changed = false;
		setToneMode(core, ToneMode.Filmic);
		assert core.toneMode == ToneMode.Filmic && core.changed;
		core.changed = false;
		setExposure(core, 0.5);
		assert core.changed;
	}
}

test "an HDR forward preset fits a pool whose blocks a closed one freed" {
	let context: DrawContext = DrawContext.withUniformCapacity(FORWARD_HDR_UNIFORM_LENGTH);
	const background: Vec4 = { x: 0.0, y: 0.0, z: 0.0, w: 1.0 };
	for (let round = 0; round < 2; round++) {
		const created: Result<ForwardRenderer, ForwardError> =
			ForwardRenderer.createHdrWhere(context, background, true);
		assert created.ok;
		if (created.ok) {
			let forward: ForwardRenderer = created.value;
			closeForward(forward);
		}
	}
}

test "the HDR target clears to the background decoded, premultiplied as it was given" {
	const opaque: Vec4 = linearBackground({ x: 0.0, y: 0.5, z: 1.0, w: 1.0 });
	assert opaque.x == 0.0 && opaque.z == 1.0 && opaque.w == 1.0 && approx(opaque.y, 0.21404);
	const half: Vec4 = linearBackground({ x: 0.0, y: 0.125, z: 0.25, w: 0.25 });
	assert half.x == 0.0 && approx(half.y, 0.21404 * 0.25) && approx(half.z, 0.25);
	assert half.w == 0.25;
	const clear: Vec4 = linearBackground({ x: 0.0, y: 0.0, z: 0.0, w: 0.0 });
	assert clear.x == 0.0 && clear.y == 0.0 && clear.z == 0.0 && clear.w == 0.0;
}

// Heaps b9aa6dcb h3d/shader/pbr/ToneMapping.hx, evaluated apart from void3d (docs/REVIEWS-3D.md).
test "the CPU tone curves read Heaps' formulas, values above 1 included" {
	const two: Vec4 = { x: 2.0, y: 0.25, z: 0.5, w: 0.5 };
	const reinhard: Vec4 = toneCurved(two, ToneMode.Reinhard);
	assert approx(reinhard.x, 0.666667) && approx(reinhard.y, 0.2) && reinhard.w == 0.5;
	const filmic: Vec4 = toneCurved({ x: 0.5, y: 3.0, z: 0.0, w: 1.0 }, ToneMode.Filmic);
	assert approx(filmic.x, 0.616307) && approx(filmic.y, 0.953743) && filmic.z == 0.0;
	const greyNeutral: Vec4 = toneCurved({ x: 2.0, y: 2.0, z: 2.0, w: 1.0 }, ToneMode.Neutral);
	assert approx(greyNeutral.x, 0.96) && approx(greyNeutral.z, 0.96);
	const low: Vec4 = toneCurved({ x: 0.5, y: 0.5, z: 0.5, w: 1.0 }, ToneMode.Neutral);
	assert approx(low.x, 0.46);
	const tinted: Vec4 = toneCurved({ x: 2.0, y: 0.5, z: 0.05, w: 1.0 }, ToneMode.Neutral);
	assert approx(tinted.x, 0.960156) && approx(tinted.y, 0.323471) && approx(tinted.z, 0.132465);
	const linear: Vec4 = toneCurved(two, ToneMode.Linear);
	assert linear.x == 1.0 && linear.y == 0.25 && linear.z == 0.5;
}

test "an LDR clear is the HDR clear after the tone map, and left alone at the default" {
	const grey: Vec4 = { x: 0.5, y: 0.5, z: 0.5, w: 1.0 };
	const untouched: Vec4 = toneMappedBackground(grey, 1.0, ToneMode.Linear);
	assert untouched.x == 0.5 && untouched.y == 0.5 && untouched.z == 0.5 && untouched.w == 1.0;
	const exposed: Vec4 = toneMappedBackground(grey, 1.5, ToneMode.Linear);
	assert approx(exposed.x, 0.602155);
	const curved: Vec4 = toneMappedBackground(grey, 1.0, ToneMode.Reinhard);
	assert approx(curved.x, 0.456918);
	const half: Vec4 = toneMappedBackground({ x: 0.25, y: 0.25, z: 0.25, w: 0.5 }, 1.0,
		ToneMode.Reinhard);
	assert approx(half.x, 0.456918 * 0.5) && half.w == 0.5;
	const none: Vec4 = toneMappedBackground({ x: 0.0, y: 0.0, z: 0.0, w: 0.0 }, 1.5,
		ToneMode.Filmic);
	assert none.x == 0.0 && none.w == 0.0;
}

function declaredSlots(program: ProgramKey): int32 {
	let count: int32 = 0;
	for (let slot = 0; slot < UNIFORM_SLOTS; slot++) {
		if (uniformBlockLength(program, slot) > 0) { count = count + 1; }
	}
	return count;
}

test "every block the CPU writes is the length its shader declares, read off the shader desc" {
	for (const lit of [
		ProgramKey.of(Program.Lit),
		pixelArt(Program.Lit),
		ProgramKey.of(Program.LitTextured),
		pixelArt(Program.LitTextured),
	]) {
		assert uniformBlockLength(lit, VERTEX_UNIFORM_SLOT) == VERTEX_UNIFORM_LENGTH;
		assert uniformBlockLength(lit, LIGHT_UNIFORM_SLOT) == LIGHT_UNIFORM_LENGTH;
		assert uniformBlockLength(lit, MATERIAL_UNIFORM_SLOT) == MATERIAL_UNIFORM_LENGTH;
		assert uniformBlockLength(lit, FRAME_UNIFORM_SLOT) == FRAME_UNIFORM_LENGTH;
		assert declaredSlots(lit) == 4;
	}
	for (const billboard of [ProgramKey.of(Program.Billboard), pixelArt(Program.Billboard)]) {
		assert uniformBlockLength(billboard, VERTEX_UNIFORM_SLOT) == VERTEX_UNIFORM_LENGTH;
		assert uniformBlockLength(billboard, LIGHT_UNIFORM_SLOT) == LIGHT_UNIFORM_LENGTH;
		assert uniformBlockLength(billboard, BILLBOARD_UNIFORM_SLOT) == BILLBOARD_UNIFORM_LENGTH;
		assert uniformBlockLength(billboard, FRAME_UNIFORM_SLOT) == FRAME_UNIFORM_LENGTH;
		assert declaredSlots(billboard) == 4;
	}
	for (const particle of [ProgramKey.of(Program.Particle), pixelArt(Program.Particle)]) {
		assert uniformBlockLength(particle, FRAME_UNIFORM_SLOT) == FRAME_UNIFORM_LENGTH;
		assert declaredSlots(particle) == 2;
	}
	assert uniformBlockLength(pixelArt(Program.Post), POST_UNIFORM_SLOT) == POST_UNIFORM_LENGTH;
	assert uniformBlockLength(pixelArt(Program.Blit), BLIT_UNIFORM_SLOT) == BLIT_UNIFORM_LENGTH;
	assert declaredSlots(ProgramKey.of(Program.Copy)) == 0;
	const toneMap: ProgramKey = ProgramKey.of(Program.Post);
	assert uniformBlockLength(toneMap, TONE_MAP_UNIFORM_SLOT) == TONE_MAP_UNIFORM_LENGTH;
	assert declaredSlots(toneMap) == 1;
	const blooms: Vec<Program> =
		[Program.BloomDownsampleFirst, Program.BloomDownsample, Program.BloomUpsample];
	for (const bloom of blooms) {
		assert uniformBlockLength(ProgramKey.of(bloom), BLOOM_UNIFORM_SLOT) == BLOOM_UNIFORM_LENGTH;
		assert declaredSlots(ProgramKey.of(bloom)) == 1;
	}
	assert uniformBlockLength(ProgramKey.of(Program.Lit), UNIFORM_SLOTS) == 0;
}

test "the core refuses a lit material without its block, or on a mesh of another layout" {
	let bare: DrawContext = contextNaming(ProgramKey.of(Program.Lit), RENDERER_UNIFORM_LENGTH);
	const bareCore: Result<Renderer, RendererError> = Renderer.create(bare);
	assert bareCore.ok;
	const camera: Vec<float32> = new Array(VERTEX_UNIFORM_LENGTH);
	const shortCamera: Vec<float32> = new Array(VERTEX_UNIFORM_LENGTH - 1);
	const lights: Vec<float32> = new Array(LIGHT_UNIFORM_LENGTH);
	let items: Vec<DrawItem> = [itemOf(bare, firstMaterial(bare))];
	if (bareCore.ok) {
		let core: Renderer = bareCore.value;
		const began: Result<boolean, RendererError> = beginFrame(core, items, camera, lights);
		assert !began.ok && began.error == RendererError.MaterialBlock;
	}
	let held: DrawContext =
		DrawContext.withUniformCapacity(RENDERER_UNIFORM_LENGTH + MATERIAL_UNIFORM_LENGTH);
	const block: Result<UniformBlock, UniformError> =
		reserveUniforms(held, MATERIAL_UNIFORM_SLOT, MATERIAL_UNIFORM_LENGTH);
	assert block.ok;
	if (block.ok) {
		const _lit: Result<MaterialId, MaterialError> = addMaterial(held, {
			...Material.plain(Program.Lit, RenderState.defaults(), Phase.Opaque),
			uniforms: block.value,
		});
	}
	const heldCore: Result<Renderer, RendererError> = Renderer.create(held);
	assert heldCore.ok;
	const litMesh: MeshId = added(held, litShape());
	let heldItems: Vec<DrawItem> = [itemOf(held, firstMaterial(held))];
	let litItems: Vec<DrawItem> = [{ ...heldItems[0], mesh: litMesh }];
	if (heldCore.ok) {
		let core: Renderer = heldCore.value;
		const onScreen: Result<boolean, RendererError> =
			beginFrame(core, heldItems, shortCamera, lights);
		assert !onScreen.ok && onScreen.error == RendererError.VertexLayout;
		const began: Result<boolean, RendererError> =
			beginFrame(core, litItems, shortCamera, lights);
		assert !began.ok && began.error == RendererError.CameraBlockLength;
		let mixed: Vec<DrawItem> = [litItems[0], litItems[0], heldItems[0]];
		const late: Result<boolean, RendererError> = beginFrame(core, mixed, shortCamera, lights);
		assert !late.ok && late.error == RendererError.VertexLayout;
		assert core.drawn.length == 0 && held.uniforms.values[core.cameraBlock.offset] == 0.0;
	}
}

test "the core refuses a pbr material until the camera position is set" {
	let context: DrawContext =
		DrawContext.withUniformCapacity(RENDERER_UNIFORM_LENGTH + PBR_MATERIAL_UNIFORM_LENGTH);
	const key: ProgramKey = ProgramKey.of(Program.Lit).withPbr();
	const block: Result<UniformBlock, UniformError> =
		reserveUniforms(context, MATERIAL_UNIFORM_SLOT, PBR_MATERIAL_UNIFORM_LENGTH);
	assert block.ok;
	if (block.ok) {
		const _pbr: Result<MaterialId, MaterialError> = addMaterial(context, {
			...Material.plain(Program.Lit, RenderState.defaults(), Phase.Opaque),
			program: key, uniforms: block.value,
		});
	}
	const created: Result<Renderer, RendererError> = Renderer.create(context);
	assert created.ok;
	const mesh: MeshId = added(context, litShape());
	let items: Vec<DrawItem> = [{ ...itemOf(context, firstMaterial(context)), mesh: mesh }];
	const camera: Vec<float32> = new Array(VERTEX_UNIFORM_LENGTH);
	const lights: Vec<float32> = new Array(LIGHT_UNIFORM_LENGTH);
	if (created.ok) {
		let core: Renderer = created.value;
		const unset: Result<boolean, RendererError> = beginFrame(core, items, camera, lights);
		assert !unset.ok && unset.error == RendererError.CameraPosition;
		setCameraPosition(core, vec3(1, 2, 3));
		const shortCamera: Vec<float32> = new Array(VERTEX_UNIFORM_LENGTH - 1);
		const placed: Result<boolean, RendererError> = beginFrame(core, items, shortCamera, lights);
		assert !placed.ok && placed.error == RendererError.CameraBlockLength;
	}
}

// The error beginFrame gives a lit material with a cube, with the camera position set when `placed`;
// its camera block is one float short.
function cubeRefusal(reflection: boolean, placed: boolean): RendererError {
	let context: DrawContext =
		DrawContext.withUniformCapacity(RENDERER_UNIFORM_LENGTH + MATERIAL_UNIFORM_LENGTH);
	const block: Result<UniformBlock, UniformError> =
		reserveUniforms(context, MATERIAL_UNIFORM_SLOT, MATERIAL_UNIFORM_LENGTH);
	if (!block.ok) { unreachable; }
	let material: Material = {
		...Material.keyed(ProgramKey.of(Program.Lit).withCubeMap(reflection),
			RenderState.defaults(), Phase.Opaque),
		uniforms: block.value,
	};
	material.texture15 = 21 as ImageViewId;
	material.sampler8 = 22 as SamplerId;
	if (!addMaterial(context, material).ok) { unreachable; }
	const created: Result<Renderer, RendererError> = Renderer.create(context);
	if (!created.ok) { unreachable; }
	let core: Renderer = created.value;
	if (placed) { setCameraPosition(core, vec3(1, 2, 3)); }
	const mesh: MeshId = added(context, litShape());
	let items: Vec<DrawItem> = [{ ...itemOf(context, firstMaterial(context)), mesh: mesh }];
	const shortCamera: Vec<float32> = new Array(VERTEX_UNIFORM_LENGTH - 1);
	const lights: Vec<float32> = new Array(LIGHT_UNIFORM_LENGTH);
	const began: Result<boolean, RendererError> = beginFrame(core, items, shortCamera, lights);
	if (began.ok) { unreachable; }
	return began.error;
}

test "the core refuses a cube reflection until the camera position is set, and a cube along the normal never" {
	assert cubeRefusal(true, false) == RendererError.CameraPosition;
	assert cubeRefusal(true, true) == RendererError.CameraBlockLength;
	assert cubeRefusal(false, false) == RendererError.CameraBlockLength;
}

// The error beginFrame gives a moving unlit material whose far fade runs from `start` to `end`,
// with the camera position set when `placed`; its plain lit mesh is the wrong layout.
function fadeRefusal(start: float32, end: float32, placed: boolean): RendererError {
	let context: DrawContext = DrawContext.withUniformCapacity(
		RENDERER_UNIFORM_LENGTH + MOVING_UNLIT_MATERIAL_UNIFORM_LENGTH,
	);
	const key: ProgramKey = ProgramKey.of(Program.UnlitTextured).withUvTransform();
	const block: Result<UniformBlock, UniformError> =
		reserveUniforms(context, MATERIAL_UNIFORM_SLOT, MOVING_UNLIT_MATERIAL_UNIFORM_LENGTH);
	if (!block.ok) { unreachable; }
	let values: Vec<float32> = new Array(MOVING_UNLIT_MATERIAL_UNIFORM_LENGTH);
	values[movingBase(key) + MOVING_FADE_FAR_START] = start;
	values[movingBase(key) + MOVING_FADE_FAR_END] = end;
	if (!writeUniforms(context, block.value, values).ok) { unreachable; }
	const _faded: Result<MaterialId, MaterialError> = addMaterial(context, {
		...Material.plain(Program.UnlitTextured, RenderState.defaults(), Phase.Alpha),
		program: key, uniforms: block.value,
	});
	const created: Result<Renderer, RendererError> = Renderer.create(context);
	if (!created.ok) { unreachable; }
	let core: Renderer = created.value;
	if (placed) { setCameraPosition(core, vec3(1, 2, 3)); }
	const mesh: MeshId = added(context, litShape());
	let items: Vec<DrawItem> = [{ ...itemOf(context, firstMaterial(context)), mesh: mesh }];
	const camera: Vec<float32> = new Array(VERTEX_UNIFORM_LENGTH);
	const lights: Vec<float32> = new Array(LIGHT_UNIFORM_LENGTH);
	const began: Result<boolean, RendererError> = beginFrame(core, items, camera, lights);
	if (began.ok) { unreachable; }
	return began.error;
}

test "the core refuses a distance fade until the camera position is set" {
	assert fadeRefusal(10.0, 20.0, false) == RendererError.CameraPosition;
	assert fadeRefusal(10.0, 20.0, true) == RendererError.VertexLayout;
	assert fadeRefusal(10.0, 10.0, false) == RendererError.VertexLayout;
}

test "the core refuses a billboard with half its texture binding, or off the quad's shape" {
	const capacity: int32 = RENDERER_UNIFORM_LENGTH + BILLBOARD_UNIFORM_LENGTH;
	let context: DrawContext = DrawContext.withUniformCapacity(capacity);
	const created: Result<Renderer, RendererError> = Renderer.create(context);
	assert created.ok;
	if (created.ok) {
		let core: Renderer = created.value;
		const quads: MeshId = added(context, GpuMesh.billboards(9 as BufferId, 1));
		const camera: Vec<float32> = new Array(VERTEX_UNIFORM_LENGTH);
		const shortCamera: Vec<float32> = new Array(VERTEX_UNIFORM_LENGTH - 1);
		const lights: Vec<float32> = new Array(LIGHT_UNIFORM_LENGTH);
		const halves: Vec<Vec<uint32>> = [[5, 0], [0, 6]];
		for (const half of halves) {
			const unsampled: MaterialId = billboardMaterial(context, half[0], half[1]);
			let items: Vec<DrawItem> = [{ ...itemOf(context, unsampled), mesh: quads }];
			const began: Result<boolean, RendererError> =
				beginFrame(core, items, camera, lights);
			assert !began.ok && began.error == RendererError.MaterialTexture;
			assert releaseMaterial(context, unsampled).ok;
		}
		const cornered: GpuMesh = {
			...GpuMesh.billboards(9 as BufferId, 1), vertexBuffer: 7 as BufferId,
		};
		const unbuffered: GpuMesh = GpuMesh.billboards(NO_BUFFER, 1);
		const strip: GpuMesh = { ...GpuMesh.billboards(9 as BufferId, 1), vertexCount: 4 };
		const material: MaterialId = billboardMaterial(context, 5, 6);
		for (const offShape of [cornered, unbuffered, strip]) {
			const mesh: MeshId = added(context, offShape);
			let offItems: Vec<DrawItem> = [{ ...itemOf(context, material), mesh: mesh }];
			const refused: Result<boolean, RendererError> =
				beginFrame(core, offItems, camera, lights);
			assert !refused.ok && refused.error == RendererError.QuadMesh;
		}
		const unwritten: MeshId = added(context, GpuMesh.billboards(NO_BUFFER, 0));
		let emptyItems: Vec<DrawItem> = [{ ...itemOf(context, material), mesh: unwritten }];
		const empty: Result<boolean, RendererError> =
			beginFrame(core, emptyItems, shortCamera, lights);
		assert !empty.ok && empty.error == RendererError.CameraBlockLength;
		let items: Vec<DrawItem> = [{ ...itemOf(context, material), mesh: quads }];
		const began: Result<boolean, RendererError> =
			beginFrame(core, items, shortCamera, lights);
		assert !began.ok && began.error == RendererError.CameraBlockLength;
	}
}

test "the forward preset refuses a lit material without its block" {
	let context: DrawContext = contextNaming(ProgramKey.of(Program.Lit), FORWARD_UNIFORM_LENGTH);
	const background: Vec4 = { x: 0.0, y: 0.0, z: 0.0, w: 1.0 };
	const created: Result<ForwardRenderer, ForwardError> =
		ForwardRenderer.create(context, background);
	assert created.ok;
	if (created.ok) {
		let forward: ForwardRenderer = created.value;
		let items: Vec<DrawItem> = [itemOf(context, firstMaterial(context))];
		const camera: Vec<float32> = new Array(VERTEX_UNIFORM_LENGTH);
		const lights: Vec<float32> = new Array(LIGHT_UNIFORM_LENGTH);
		const refused: Result<int32, ForwardError> =
			renderFrame(forward, items, camera, lights, 640, 480);
		assert !refused.ok && refused.error == ForwardError.MaterialBlock;
	}
}

test "the forward preset refuses a frame once its own copy material or screen mesh is gone" {
	let context: DrawContext = contextNaming(ProgramKey.of(Program.Lit), FORWARD_UNIFORM_LENGTH);
	const created: Result<ForwardRenderer, ForwardError> =
		ForwardRenderer.create(context, { x: 0.0, y: 0.0, z: 0.0, w: 1.0 });
	assert created.ok;
	if (!created.ok) { return; }
	let forward: ForwardRenderer = created.value;
	const camera: Vec<float32> = new Array(VERTEX_UNIFORM_LENGTH);
	const lights: Vec<float32> = new Array(LIGHT_UNIFORM_LENGTH);
	let none: Vec<DrawItem> = [];
	assert releaseMesh(context, forward.core.screenMesh).ok;
	const noScreen: Result<int32, ForwardError> =
		renderFrame(forward, none, camera, lights, 64, 64);
	assert !noScreen.ok && noScreen.error == ForwardError.StaleMesh;
	assert releaseMaterial(context, forward.copyMaterial).ok;
	const noCopy: Result<int32, ForwardError> =
		renderFrame(forward, none, camera, lights, 64, 64);
	assert !noCopy.ok && noCopy.error == ForwardError.StaleMaterial;
	assert forward.core.generation == 0;
}

test "the core owns its camera and light blocks, so only it could give them back" {
	let context: DrawContext = DrawContext.withUniformCapacity(RENDERER_UNIFORM_LENGTH);
	const created: Result<Renderer, RendererError> = Renderer.create(context);
	assert created.ok;
	if (!created.ok) { return; }
	const camera: Result<int32, UniformError> = releaseUniforms(context, created.value.cameraBlock);
	assert !camera.ok && camera.error == UniformError.Owned;
	const lights: Result<int32, UniformError> = releaseUniforms(context, created.value.lightBlock);
	assert !lights.ok && lights.error == UniformError.Owned;
}

const UNIFORM_SLOTS_OF_LIT: Vec<int32> =
	[VERTEX_UNIFORM_SLOT, LIGHT_UNIFORM_SLOT, MATERIAL_UNIFORM_SLOT];

test "each cutout key keeps the uncut key's layout and blocks, in both presets" {
	for (const program of [Program.Lit, Program.LitTextured, Program.UnlitTextured]) {
		for (const preset of [Preset.Core, Preset.PixelArt]) {
			const whole: ProgramKey = drawnAs(ProgramKey.of(program), preset);
			const cut: ProgramKey = drawnAs(ProgramKey.of(program).withCutout(), preset);
			assert cut.cutout && !cut.premultiplied && !whole.cutout;
			assert vertexLayoutOf(cut) == vertexLayoutOf(whole);
			for (const slot of UNIFORM_SLOTS_OF_LIT) {
				assert uniformBlockLength(cut, slot) == uniformBlockLength(whole, slot);
			}
		}
	}
}

test "a cutout program refuses a block without a positive alpha-kill threshold" {
	let context: DrawContext = DrawContext.withUniformCapacity(3 * MATERIAL_UNIFORM_LENGTH);
	const cut: ProgramKey = ProgramKey.of(Program.Lit).withCutout();
	const bare: Result<MaterialId, MaterialError> = addMaterial(context, Material.keyed(
		cut, RenderState.defaults(), Phase.Opaque,
	));
	assert !bare.ok && bare.error == MaterialError.NoAlphaKill;
	const thresholds: Vec<float32> = [0.0, -0.5, 0.5];
	for (const threshold of thresholds) {
		const reserved: Result<UniformBlock, UniformError> =
			reserveUniforms(context, MATERIAL_UNIFORM_SLOT, MATERIAL_UNIFORM_LENGTH);
		if (!reserved.ok) { unreachable; }
		let values: Vec<float32> = [0.0, 0.0, 0.0, 0.0, 1.0, 1.0, 1.0, 1.0];
		values[MATERIAL_ALPHA_KILL] = threshold;
		if (!writeUniforms(context, reserved.value, values).ok) { unreachable; }
		const made: Result<MaterialId, MaterialError> = addMaterial(context, {
			...Material.keyed(cut, RenderState.defaults(), Phase.Opaque),
			uniforms: reserved.value,
		});
		assert made.ok == (threshold > 0.0);
		if (!made.ok) { assert made.error == MaterialError.NoAlphaKill; }
	}
}

test "each premultiplied key keeps the straight key's blocks, in both presets" {
	for (const program of [Program.LitTextured, Program.UnlitTextured]) {
		for (const preset of [Preset.Core, Preset.PixelArt]) {
			const straight: ProgramKey = drawnAs(ProgramKey.of(program), preset);
			const premultiplied: ProgramKey =
				drawnAs(ProgramKey.of(program).withPremultiplied(), preset);
			assert premultiplied.premultiplied && !premultiplied.cutout && !straight.premultiplied;
			for (const slot of UNIFORM_SLOTS_OF_LIT) {
				assert uniformBlockLength(premultiplied, slot) ==
					uniformBlockLength(straight, slot);
			}
		}
	}
}

test "a premultiplied program refuses any blend but ONE, ONE_MINUS_SRC_ALPHA" {
	let context: DrawContext = DrawContext.withUniformCapacity(0);
	for (const mode of [BlendMode.None, BlendMode.Alpha, BlendMode.Add, BlendMode.Max]) {
		const refused: Result<MaterialId, MaterialError> = addMaterial(context, Material.keyed(
			ProgramKey.of(Program.UnlitTextured).withPremultiplied(),
			RenderState.defaults().withBlendMode(mode),
			Phase.Alpha,
		));
		assert !refused.ok && refused.error == MaterialError.StraightBlend;
	}
	assert context.liveMaterials() == 0;
	const kept: Result<MaterialId, MaterialError> = addMaterial(context, Material.keyed(
		ProgramKey.of(Program.LitTextured).withPremultiplied(),
		RenderState.defaults().withBlendMode(BlendMode.AlphaAdd),
		Phase.Alpha,
	));
	assert kept.ok;
}

test "a premultiplied billboard keeps the billboard's blocks and samplers, in both presets" {
	for (const preset of [Preset.Core, Preset.PixelArt]) {
		const straight: ProgramKey = drawnAs(ProgramKey.of(Program.Billboard), preset);
		const premultiplied: ProgramKey =
			drawnAs(ProgramKey.of(Program.Billboard).withPremultiplied(), preset);
		assert premultiplied.premultiplied && !premultiplied.cutout && !straight.premultiplied;
		assert premultiplied.bits() != straight.bits();
		assert vertexLayoutOf(premultiplied) == VertexLayout.Billboard;
		assert textureSlotMask(premultiplied) == textureSlotMask(straight);
		assert samplerSlotMask(premultiplied) == samplerSlotMask(straight);
		for (let slot = 0; slot < UNIFORM_SLOTS; slot++) {
			assert uniformBlockLength(premultiplied, slot) == uniformBlockLength(straight, slot);
		}
		assert uniformBlockLength(premultiplied, BILLBOARD_UNIFORM_SLOT) ==
			BILLBOARD_UNIFORM_LENGTH;
	}
}

test "a premultiplied billboard blends ONE, ONE_MINUS_SRC_ALPHA and only that" {
	let context: DrawContext = DrawContext.withUniformCapacity(0);
	const key: ProgramKey = ProgramKey.of(Program.Billboard).withPremultiplied();
	for (const mode of [BlendMode.None, BlendMode.Alpha, BlendMode.Add]) {
		const refused: Result<MaterialId, MaterialError> = addMaterial(
			context,
			Material.keyed(key, RenderState.defaults().withBlendMode(mode), Phase.Alpha),
		);
		assert !refused.ok && refused.error == MaterialError.StraightBlend;
	}
	const kept: Result<MaterialId, MaterialError> = addMaterial(context, Material.keyed(
		key, RenderState.defaults().withBlendMode(BlendMode.AlphaAdd), Phase.Alpha,
	));
	assert kept.ok;
}

test "unlit textured programs require colour data, and the light block only for the fog's glow" {
	for (const program of [ProgramKey.of(Program.UnlitTextured), pixelArt(Program.UnlitTextured)]) {
		assert uniformBlockLength(program, LIGHT_UNIFORM_SLOT) ==
			(program.preset == Preset.Core ? LIGHT_UNIFORM_LENGTH : 0);
		assert uniformBlockLength(program, VERTEX_UNIFORM_SLOT) == VERTEX_UNIFORM_LENGTH;
		assert uniformBlockLength(program, MATERIAL_UNIFORM_SLOT) == 8;
	}
}

test "an unlit material refuses a missing block or one that stops before its colour" {
	for (const length of [0, UNLIT_MATERIAL_COLOR]) {
		const context: DrawContext =
			DrawContext.withUniformCapacity(RENDERER_UNIFORM_LENGTH + length);
		let block: UniformBlock = NO_UNIFORMS;
		if (length > 0) {
			const reserved: Result<UniformBlock, UniformError> =
				reserveUniforms(context, MATERIAL_UNIFORM_SLOT, length);
			assert reserved.ok;
			if (!reserved.ok) { return; }
			block = reserved.value;
		}
		const material: Result<MaterialId, MaterialError> = addMaterial(context, {
			...Material.plain(Program.UnlitTextured, RenderState.defaults(), Phase.Opaque),
			uniforms: block,
		});
		assert material.ok;
		if (!material.ok) { return; }
		const created: Result<Renderer, RendererError> = Renderer.create(context);
		assert created.ok;
		if (!created.ok) { return; }
		let items: Vec<DrawItem> = [itemOf(context, material.value)];
		const camera: Vec<float32> = new Array(VERTEX_UNIFORM_LENGTH);
		const lights: Vec<float32> = new Array(LIGHT_UNIFORM_LENGTH);
		const began: Result<boolean, RendererError> =
			beginFrame(created.value, items, camera, lights);
		assert !began.ok && began.error == RendererError.MaterialBlock;
	}
}

function featureKeys(program: Program): Vec<ProgramKey> {
	const plain: ProgramKey = ProgramKey.of(program);
	return [
		plain.withUvTransform(), plain.withBackTexture(), plain.withDissolve(),
		plain.withUvTransform().withBackTexture().withDissolve(),
	];
}

function bit(mask: uint32, slot: int32): boolean {
	return (mask & ((1 as uint32) << (slot as uint32))) != 0;
}

test "a shadowed key loads the sun map at view 4, a core lit one the spot and point maps, unsampled" {
	let shadowedKeys: int32 = 0;
	for (const key of everyKey()) {
		if (!declares(key)) { continue; }
		const views: uint32 = textureSlotMask(key);
		const samplers: uint32 = samplerSlotMask(key);
		assert (views >> ((BINDING_SAMPLER - BINDING_VIEW) as uint32)) == 0;
		assert (samplers >> ((BINDING_VERTEX_OFFSET - BINDING_SAMPLER) as uint32)) == 0;
		const sun: boolean = bit(views, SHADOW_VIEW_SLOT);
		const spot: boolean = sun && key.preset == Preset.Core && key.program != Program.UnlitTextured;
		assert !bit(samplers, SHADOW_SAMPLER_SLOT);
		assert spot == bit(views, SPOT_SHADOW_VIEW_SLOT);
		assert !bit(samplers, SPOT_SHADOW_SAMPLER_SLOT);
		assert spot == bit(views, CUBE_SHADOW_VIEW_SLOT);
		assert uniformBlockLength(key, SHADOW_UNIFORM_SLOT) == (sun ? SHADOW_UNIFORM_LENGTH : 0);
		if (sun) {
			assert key.shadowed;
			shadowedKeys = shadowedKeys + 1;
		}
	}
	assert shadowedKeys > 0;
	assert SHADOW_VIEW_SLOT == 4 && SPOT_SHADOW_VIEW_SLOT == 6 && CUBE_SHADOW_VIEW_SLOT == 12;
	assert SHADOW_SAMPLER_SLOT == 2 && SPOT_SHADOW_SAMPLER_SLOT == 3;
}

test "a core mesh key that reads the light records reads the cookie; a sprite does not" {
	let cookied: int32 = 0;
	for (const key of everyKey()) {
		if (!declares(key)) { continue; }
		const views: uint32 = textureSlotMask(key);
		const sprite: boolean =
			key.program == Program.Billboard || key.program == Program.ParticleVisual ||
			key.program == Program.SoftParticle;
		const lit: boolean =
			bit(views, LIGHT_RECORDS_VIEW_SLOT) && key.preset == Preset.Core && !sprite;
		assert lit == bit(views, COOKIE_VIEW_SLOT);
		assert lit == bit(samplerSlotMask(key), COOKIE_SAMPLER_SLOT);
		if (lit) { cookied = cookied + 1; }
	}
	assert cookied > 0;
	assert COOKIE_VIEW_SLOT == 13 && COOKIE_SAMPLER_SLOT == 6;
}

test "an untextured shadowed key reads only the scene maps, in either preset" {
	for (const preset of [Preset.Core, Preset.PixelArt]) {
		const key: ProgramKey = ProgramKey.of(Program.Lit).withShadowed().withPreset(preset);
		assert declares(key);
		assert textureSlotMask(key) != 0;
		assert (textureSlotMask(key) & ~(SHADOW_SCENE_VIEWS | CLUSTER_SCENE_VIEWS)) == 0;
		assert (samplerSlotMask(key) & ~(SHADOW_SCENE_SAMPLERS | CLUSTER_SCENE_SAMPLERS)) == 0;
	}
}

test "a moving key reads its program's block and the moving floats, and what its features sample" {
	for (const program of [Program.LitTextured, Program.UnlitTextured]) {
		const unlit: boolean = program == Program.UnlitTextured;
		const length: int32 =
			unlit ? MOVING_UNLIT_MATERIAL_UNIFORM_LENGTH : MOVING_MATERIAL_UNIFORM_LENGTH;
		assert movingBase(ProgramKey.of(program)) ==
			(unlit ? UNLIT_MATERIAL_UNIFORM_LENGTH : MATERIAL_UNIFORM_LENGTH);
		for (const preset of [Preset.Core, Preset.PixelArt]) {
			const plain: ProgramKey = drawnAs(ProgramKey.of(program), preset);
			for (const feature of featureKeys(program)) {
				const key: ProgramKey = drawnAs(feature, preset);
				assert key.moves() && vertexLayoutOf(key) == vertexLayoutOf(plain);
				assert uniformBlockLength(key, MATERIAL_UNIFORM_SLOT) == length;
				assert uniformBlockLength(key, FRAME_UNIFORM_SLOT) == FRAME_UNIFORM_LENGTH;
				assert uniformBlockLength(key, VERTEX_UNIFORM_SLOT) ==
					uniformBlockLength(plain, VERTEX_UNIFORM_SLOT);
				assert uniformBlockLength(key, LIGHT_UNIFORM_SLOT) ==
					uniformBlockLength(plain, LIGHT_UNIFORM_SLOT);
				const views: uint32 = textureSlotMask(key);
				const samplers: uint32 = samplerSlotMask(key);
				assert bit(views, 0) && bit(samplers, 0);
				assert bit(views, BACK_VIEW_SLOT) == key.backTexture;
				assert bit(views, DISSOLVE_VIEW_SLOT) == key.dissolve;
				assert bit(samplers, DISSOLVE_SAMPLER_SLOT) == key.dissolve;
				if (!unlit) {
					const shadowed: Result<ProgramKey, ProgramError> = drawnIn(
						{ ...feature, shadowed: true }, preset, true,
					);
					assert shadowed.ok;
				}
			}
		}
	}
}

test "a caster keeps a dissolve and leaves the UV features to a cut" {
	for (const program of [Program.LitTextured, Program.UnlitTextured]) {
		const dissolve: Result<ProgramKey, ProgramError> =
			castIn(ProgramKey.of(program).withDissolve().withUvTransform());
		assert dissolve.ok;
		if (dissolve.ok) {
			assert dissolve.value.dissolve && !dissolve.value.uvTransform;
			assert uniformBlockLength(dissolve.value, MATERIAL_UNIFORM_SLOT) ==
				uniformBlockLength(ProgramKey.of(program).withDissolve(), MATERIAL_UNIFORM_SLOT);
			assert bit(textureSlotMask(dissolve.value), DISSOLVE_VIEW_SLOT);
		}
		const moved: Result<ProgramKey, ProgramError> =
			castIn(ProgramKey.of(program).withUvTransform().withBackTexture());
		assert moved.ok;
		if (moved.ok) { assert !moved.value.moves(); }
		const cut: Result<ProgramKey, ProgramError> =
			castIn(ProgramKey.of(program).withCutout().withUvTransform());
		assert cut.ok && cut.value.cutout && cut.value.uvTransform;
	}
}

test "movingDefaults makes both UV transforms and an unlit colour the identity, the rest 0" {
	for (const program of [Program.LitTextured, Program.UnlitTextured]) {
		const key: ProgramKey = ProgramKey.of(program).withDissolve();
		const values: Vec<float32> = movingDefaults(key);
		assert (values.length as int32) == uniformBlockLength(key, MATERIAL_UNIFORM_SLOT);
		const base: int32 = movingBase(key);
		let ones: int32 = 0;
		for (let i = 0; i < (values.length as int32); i++) {
			if (values[i] == 1.0) { ones = ones + 1; } else { assert values[i] == 0.0; }
		}
		const colour: int32 =
			program == Program.UnlitTextured ? UNLIT_MATERIAL_COLOR : MATERIAL_COLOR;
		for (let i = 0; i < 4; i++) { assert values[colour + i] == 1.0; }
		assert ones == 8;
		for (const matrix of [base + MOVING_UV_MATRIX, base + MOVING_BACK_UV_MATRIX]) {
			assert values[matrix] == 1.0 && values[matrix + 1] == 0.0;
			assert values[matrix + 2] == 0.0 && values[matrix + 3] == 1.0;
		}
	}
}

test "the core owns a frame block and asks for frames while time passes under a key reading it" {
	let context: DrawContext = DrawContext.withUniformCapacity(RENDERER_UNIFORM_LENGTH);
	const created: Result<Renderer, RendererError> = Renderer.create(context);
	assert created.ok;
	if (!created.ok) { return; }
	let core: Renderer = created.value;
	assert core.frameBlock.slot == FRAME_UNIFORM_SLOT;
	assert core.frameBlock.length == FRAME_UNIFORM_LENGTH;
	assert context.uniforms.used == RENDERER_UNIFORM_LENGTH;
	const released: Result<int32, UniformError> = releaseUniforms(context, core.frameBlock);
	assert !released.ok && released.error == UniformError.Owned;
	assert core.time == 0.0 && core.elapsedTime == 0.0;
	core.changed = false;
	core.generation = contextGeneration();
	assert !core.needsFrame();
	setElapsedTime(core, 0.25);
	assert core.elapsedTime == 0.25 && !core.needsFrame();
	core.readsTime = true;
	assert core.needsFrame();
	setElapsedTime(core, 0.0);
	assert !core.needsFrame();
}

test "the frame's time is Heaps' unless the renderer wraps it, as Bevy's hour, in 64-bit first" {
	assert frameTime(5400.25, 0.0) == 5400.25;
	assert frameTime(5400.25, 3600.0) == 1800.25;
	assert frameTime(3599.5, 3600.0) == 3599.5;
	assert frameTime(7200.0, 3600.0) == 0.0;
	const day: float64 = 86400.0 + 0.125;
	assert frameTime(day, 3600.0) == 0.125;
	assert frameTime(day, 0.0) == day as float32;
	let context: DrawContext = DrawContext.withUniformCapacity(RENDERER_UNIFORM_LENGTH);
	const created: Result<Renderer, RendererError> = Renderer.create(context);
	assert created.ok;
	if (!created.ok) { return; }
	let core: Renderer = created.value;
	assert core.timeWrap == 0.0;
	setTimeWrap(core, 3600.0);
	assert core.timeWrap == 3600.0;
	setTimeWrap(core, 0.0);
	assert core.timeWrap == 0.0;
}

function mapKeys(): Vec<ProgramKey> {
	const plain: ProgramKey = ProgramKey.of(Program.LitTextured);
	return [plain.withEmissive(), plain.withNormalMap(), plain.withEmissive().withNormalMap()];
}

test "an emissive or normal-mapped key ends its block in the emissive floats and samples its maps" {
	for (const preset of [Preset.Core, Preset.PixelArt]) {
		const plain: ProgramKey = drawnAs(ProgramKey.of(Program.LitTextured), preset);
		for (const mapped of mapKeys()) {
			for (const shadowed of [false, true]) {
				const drawn: Result<ProgramKey, ProgramError> =
					drawnIn({ ...mapped, shadowed: shadowed }, preset, shadowed);
				assert drawn.ok;
				if (!drawn.ok) { return; }
				const key: ProgramKey = drawn.value;
				assert !key.moves() && emissiveBase(key) == MATERIAL_UNIFORM_LENGTH;
				const length: int32 =
					MATERIAL_UNIFORM_LENGTH + (key.emissive ? EMISSIVE_LENGTH : 0);
				assert uniformBlockLength(key, MATERIAL_UNIFORM_SLOT) == length;
				assert vertexLayoutOf(key) == (key.normalMap ?
					VertexLayout.LitTexturedTangent : VertexLayout.LitTextured);
				const views: uint32 = textureSlotMask(key);
				assert bit(views, 0) && bit(samplerSlotMask(key), 0);
				assert bit(views, EMISSIVE_VIEW_SLOT) == key.emissive;
				assert bit(views, NORMAL_VIEW_SLOT) == key.normalMap;
				assert samplerSlotMask(key) == samplerSlotMask({ ...plain, shadowed: shadowed });
			}
		}
	}
}

test "an emissive key after a moving one reads its floats after the moving ones" {
	const moving: ProgramKey = ProgramKey.of(Program.LitTextured).withDissolve().withEmissive();
	assert emissiveBase(moving) == MATERIAL_UNIFORM_LENGTH + MOVING_LENGTH;
	assert declares(moving) && declares(moving.withShadowed());
	const length: int32 = MOVING_MATERIAL_UNIFORM_LENGTH + EMISSIVE_LENGTH;
	assert uniformBlockLength(moving, MATERIAL_UNIFORM_SLOT) == length;
	assert uniformBlockLength(moving.withShadowed(), MATERIAL_UNIFORM_SLOT) == length;
	assert !declares(moving.withUvTransform()) && !declares(moving.withPreset(Preset.PixelArt));
	const cast: Result<ProgramKey, ProgramError> = castIn(moving.withShadowed());
	assert cast.ok;
	if (!cast.ok) { return; }
	assert cast.value.dissolve && !cast.value.emissive;
	assert uniformBlockLength(cast.value, MATERIAL_UNIFORM_SLOT) == MOVING_MATERIAL_UNIFORM_LENGTH;
	assert bit(textureSlotMask(moving), EMISSIVE_VIEW_SLOT);
	assert !bit(textureSlotMask(cast.value), EMISSIVE_VIEW_SLOT);
}

test "a premultiplied card can cut and dissolve, and its caster cuts and dissolves as it does" {
	for (const program of [Program.LitTextured, Program.UnlitTextured]) {
		const premultiplied: ProgramKey = ProgramKey.of(program).withPremultiplied();
		const cut: ProgramKey = premultiplied.withCutout();
		const melting: ProgramKey = premultiplied.withDissolve();
		assert declares(cut) && declares(melting);
		assert !declares(cut.withPreset(Preset.PixelArt));
		assert uniformBlockLength(cut, MATERIAL_UNIFORM_SLOT) ==
			uniformBlockLength(ProgramKey.of(program), MATERIAL_UNIFORM_SLOT);
		assert uniformBlockLength(melting, MATERIAL_UNIFORM_SLOT) ==
			uniformBlockLength(ProgramKey.of(program).withDissolve(), MATERIAL_UNIFORM_SLOT);
		assert vertexLayoutOf(cut) == vertexLayoutOf(ProgramKey.of(program));
		const castCut: Result<ProgramKey, ProgramError> = castIn(cut);
		assert castCut.ok;
		if (castCut.ok) {
			assert castCut.value.cutout && !castCut.value.premultiplied;
			assert uniformBlockLength(castCut.value, MATERIAL_UNIFORM_SLOT) ==
				uniformBlockLength(cut, MATERIAL_UNIFORM_SLOT);
			assert textureSlotMask(castCut.value) == (textureSlotMask(cut) & ~CLUSTER_SCENE_VIEWS);
		}
		const castMelting: Result<ProgramKey, ProgramError> = castIn(melting);
		assert castMelting.ok;
		if (castMelting.ok) {
			assert castMelting.value.dissolve && !castMelting.value.premultiplied;
			assert uniformBlockLength(castMelting.value, MATERIAL_UNIFORM_SLOT) ==
				uniformBlockLength(melting, MATERIAL_UNIFORM_SLOT);
		}
	}
}

test "a caster leaves the emissive map and keeps the normal map's layout" {
	for (const mapped of mapKeys()) {
		const cast: Result<ProgramKey, ProgramError> = castIn(mapped);
		assert cast.ok;
		if (!cast.ok) { return; }
		assert !cast.value.emissive && cast.value.normalMap == mapped.normalMap;
		assert vertexLayoutOf(cast.value) == vertexLayoutOf(mapped.withPreset(Preset.Core));
		assert !bit(textureSlotMask(cast.value), NORMAL_VIEW_SLOT);
		assert !bit(textureSlotMask(cast.value), EMISSIVE_VIEW_SLOT);
	}
}

function cutBillboard(): ProgramKey {
	return ProgramKey.of(Program.Billboard).withCutout();
}

test "the frame block carries Heaps' exposure as its multiplier, exactly 1 at stop 0" {
	assert exposureMultiplier(0.0) == 1.0;
	assert approx(exposureMultiplier(Math.log(1.5) as float32), 1.5);
	assert approx(exposureMultiplier(-1.0), Math.exp(-1.0) as float32);
	let context: DrawContext = DrawContext.withUniformCapacity(RENDERER_UNIFORM_LENGTH);
	const created: Result<Renderer, RendererError> = Renderer.create(context);
	assert created.ok;
	if (!created.ok) { return; }
	let core: Renderer = created.value;
	assert core.exposure == 0.0;
	setExposure(core, 0.5);
	assert core.exposure == 0.5;
	setExposure(core, 0.0);
	assert core.exposure == 0.0;
}

test "particleVisual declares additive program14 layout9 with original billboard FS ABI" {
	assert (Program.ParticleVisual as int32) == 14;
	assert (VertexLayout.ParticleVisual as int32) == 9;
	const presets: Vec<Preset> = [Preset.Core, Preset.PixelArt];
	for (const preset of presets) {
		const key = ProgramKey.of(Program.ParticleVisual).withPreset(preset);
		assert declares(key) && declares(key.withCutout()) && declares(key.withPremultiplied());
		assert vertexLayoutOf(key) == VertexLayout.ParticleVisual;
		assert layoutFloats(VertexLayout.ParticleVisual, 0) == 36;
		assert layoutPerInstance(VertexLayout.ParticleVisual, 0);
		assert uniformBlockLength(key, VERTEX_UNIFORM_SLOT) == VERTEX_UNIFORM_LENGTH;
		assert uniformBlockLength(key, BILLBOARD_UNIFORM_SLOT) == BILLBOARD_UNIFORM_LENGTH;
		assert uniformBlockLength(key, FRAME_UNIFORM_SLOT) == FRAME_UNIFORM_LENGTH;
		assert uniformBlockLength(key, 4) == 0 && uniformBlockLength(key, SKIN_UNIFORM_SLOT) == 0;
		const lightViews: uint32 = preset == Preset.PixelArt
			? 1 << (LIGHT_RECORDS_VIEW_SLOT as uint32)
			: CLUSTER_SCENE_VIEWS & ~(1 << (COOKIE_VIEW_SLOT as uint32)) &
				~(1 << (AMBIENT_OCCLUSION_VIEW_SLOT as uint32));
		assert textureSlotMask(key) == 1 + lightViews;
		assert samplerSlotMask(key) == 1;
		const skin: ProgramKey = { ...key, skinned: true };
		assert !declares(skin);
	}
	const material = Material.ofKind(Program.ParticleVisual, MaterialKind.Alpha);
	assert material.pass.culling == Face.None && !material.pass.depthWrite;
	assert !castIn(material.program).ok;
	const mesh = GpuMesh.streamMesh(5, 17 as BufferId, 3, VertexLayout.ParticleVisual);
	assert mesh.layout == VertexLayout.ParticleVisual && mesh.instanceCapacity == 5;
	assert mesh.vertexCount == 6 && mesh.isStream();
	assert layoutFloats(VertexLayout.Particle, 0) == 8;
	assert layoutFloats(VertexLayout.Billboard, 0) == 15;
}

test "every mesh program and its shadow casters have a layout carrying the instance row" {
	const programs: Vec<Program> = [Program.Lit, Program.LitTextured, Program.UnlitTextured];
	const presets: Vec<Preset> = [Preset.Core, Preset.PixelArt];
	for (const program of programs) {
		for (const preset of presets) {
			const key = ProgramKey.of(program).withPreset(preset);
			assert declares(key) && readsInstanceRows(vertexLayoutOf(key));
			assert readsInstanceRows(vertexLayoutOf(key.withSkin()));
		}
		for (const caster of [ProgramKey.of(program), ProgramKey.of(program).withCutout()]) {
			const cast = castIn(caster);
			assert cast.ok && cast.value.preset == Preset.Shadow;
			if (cast.ok) { assert readsInstanceRows(vertexLayoutOf(cast.value)); }
		}
	}
	assert !readsInstanceRows(vertexLayoutOf(ProgramKey.of(Program.Billboard)));
}

test "a pbr-maps key sets bit 18, is declared in all four variants and binds slots 0, 1 and 2" {
	const base: ProgramKey = ProgramKey.of(Program.LitTextured).withPbr().withPbrMaps();
	assert base.bits() == ProgramKey.of(Program.LitTextured).withPbr().bits() + 262144;
	assert describe(base).includes("pbr-maps") && !describe(base.withPbr()).includes("pbr-maps-");
	const tangent: ProgramKey = base.withNormalMap();
	for (const key of [base, tangent]) {
		for (const shadowed of [false, true]) {
			const shaded: ProgramKey = shadowed ? key.withShadowed() : key;
			assert declares(shaded) && declares(shaded.withCutout());
			const cast = castIn(shaded);
			assert !cast.ok || !cast.value.pbrMaps;
		}
	}
	assert textureSlotMask(base) == 7 + ENV_SCENE_VIEWS + CLUSTER_SCENE_VIEWS;
	assert samplerSlotMask(base) == 1 + ENV_SCENE_SAMPLERS + (1 << (COOKIE_SAMPLER_SLOT as uint32));
	assert textureSlotMask(base.withShadowed()) ==
		23 + 64 + 4096 + ENV_SCENE_VIEWS + CLUSTER_SCENE_VIEWS;
	assert textureSlotMask(tangent) == 39 + ENV_SCENE_VIEWS + CLUSTER_SCENE_VIEWS;
	assert viewSlotOf(5) == METAL_ROUGH_VIEW_SLOT && viewSlotOf(6) == OCCLUSION_VIEW_SLOT;
	assert METAL_ROUGH_VIEW_SLOT == 1 && OCCLUSION_VIEW_SLOT == 2;
	assert MATERIAL_TEXTURE_ROLES == 7 && !colorRole(5) && !colorRole(6) && colorRole(0);
	assert !declares({ ...ProgramKey.of(Program.Lit).withPbr(), pbrMaps: true });
}

function uvBLayoutOf(key: ProgramKey): VertexLayout {
	if (key.skinned) {
		return key.normalMap
			? VertexLayout.SkinLitTexturedTangentUvB : VertexLayout.SkinLitTexturedUvB;
	}
	return key.normalMap ? VertexLayout.LitTexturedTangentUvB : VertexLayout.LitTexturedUvB;
}

test "an occlusion-uv-b key sets bit 19 and is declared on a uv-b layout wherever pbr-maps is" {
	const maps: ProgramKey = ProgramKey.of(Program.LitTextured).withPbr().withPbrMaps();
	assert maps.withOcclusionUvB().bits() == maps.bits() + 524288;
	assert describe(maps.withOcclusionUvB()).includes(" occlusion-uv-b");
	const emitting: ProgramKey = maps.withEmissive();
	const variants: Vec<ProgramKey> = [
		maps, maps.withNormalMap(), maps.withSkin(), maps.withNormalMap().withSkin(),
		emitting, emitting.withNormalMap(),
	];
	for (const key of variants) {
		for (const cut of [false, true]) {
			for (const shadowed of [false, true]) {
				let made: ProgramKey = cut ? key.withCutout() : key;
				made = shadowed ? made.withShadowed() : made;
				const second: ProgramKey = made.withOcclusionUvB();
				assert declares(made) && declares(second);
				assert vertexLayoutOf(second) == uvBLayoutOf(made);
				assert textureSlotMask(second) == textureSlotMask(made);
				assert samplerSlotMask(second) == samplerSlotMask(made);
				assert uniformBlockLength(second, MATERIAL_UNIFORM_SLOT) ==
					uniformBlockLength(made, MATERIAL_UNIFORM_SLOT);
				const cast = castIn(second);
				const plain = castIn(made);
				assert cast.ok == plain.ok;
				// The mesh's uvB lies before its instance rows (shader3d.ms TexturedAttributes), so a
				// caster without the bit would read them one attribute off.
				if (cast.ok && plain.ok) {
					assert cast.value.bits() == plain.value.bits() + 524288;
					assert vertexLayoutOf(cast.value) == vertexLayoutOf(second);
				}
			}
		}
	}
	assert !declares({ ...ProgramKey.of(Program.LitTextured).withPbr(), occlusionUvB: true });
}

test "a parallax key sets bit 20 on a normal-mapped pbr-maps key and binds no view of its own" {
	const maps: ProgramKey = ProgramKey.of(Program.LitTextured).withPbr().withPbrMaps()
		.withNormalMap();
	assert maps.withParallax().bits() == maps.bits() + 1048576;
	assert describe(maps.withParallax()).includes(" parallax");
	const variants: Vec<ProgramKey> = [
		maps, maps.withSkin(), maps.withEmissive(), maps.withOcclusionUvB(),
		maps.withSkin().withOcclusionUvB(), maps.withEmissive().withOcclusionUvB(),
	];
	for (const key of variants) {
		for (const cut of [false, true]) {
			for (const shadowed of [false, true]) {
				let made: ProgramKey = cut ? key.withCutout() : key;
				made = shadowed ? made.withShadowed() : made;
				const stepped: ProgramKey = made.withParallax();
				assert declares(made) && declares(stepped);
				assert vertexLayoutOf(stepped) == vertexLayoutOf(made);
				assert textureSlotMask(stepped) == textureSlotMask(made);
				assert samplerSlotMask(stepped) == samplerSlotMask(made);
				assert uniformBlockLength(stepped, MATERIAL_UNIFORM_SLOT) ==
					uniformBlockLength(made, MATERIAL_UNIFORM_SLOT);
				const cast = castIn(stepped);
				const plain = castIn(made);
				assert cast.ok == (plain.ok && !cut);
				if (cast.ok && plain.ok) { assert cast.value.bits() == plain.value.bits(); }
			}
		}
	}
	const unmapped: ProgramKey = ProgramKey.of(Program.LitTextured).withPbr().withPbrMaps();
	assert !declares({ ...unmapped, parallax: true });
}

test "a parallax material refuses a step count that is not a whole number from 0 to 255" {
	const stepped: ProgramKey = ProgramKey.of(Program.LitTextured).withPbr().withPbrMaps()
		.withNormalMap().withParallax();
	const counts: Vec<float32> = [0.0, 1.0, 24.0, 255.0, -1.0, 2.5, 256.0];
	let context: DrawContext =
		DrawContext.withUniformCapacity((counts.length as int32) * PBR_MATERIAL_UNIFORM_LENGTH);
	for (const count of counts) {
		const reserved: Result<UniformBlock, UniformError> =
			reserveUniforms(context, MATERIAL_UNIFORM_SLOT, PBR_MATERIAL_UNIFORM_LENGTH);
		if (!reserved.ok) { unreachable; }
		let values: Vec<float32> = new Array(PBR_MATERIAL_UNIFORM_LENGTH);
		values[PBR_PARALLAX_STEPS] = count;
		if (!writeUniforms(context, reserved.value, values).ok) { unreachable; }
		const made: Result<MaterialId, MaterialError> = addMaterial(context, {
			...Material.keyed(stepped, RenderState.defaults(), Phase.Opaque),
			uniforms: reserved.value,
		});
		assert made.ok == (count >= 0.0 && count <= 255.0 && count != 2.5);
		if (!made.ok) { assert made.error == MaterialError.BadParallaxSteps; }
	}
}

test "a skinned pbr key is declared on the skinned layout in every variant a glTF material makes" {
	const lit: ProgramKey = ProgramKey.of(Program.Lit).withPbr();
	const textured: ProgramKey = ProgramKey.of(Program.LitTextured).withPbr();
	const maps: ProgramKey = textured.withPbrMaps();
	const variants: Vec<ProgramKey> = [
		lit, textured, maps, textured.withNormalMap(), maps.withNormalMap(),
	];
	for (const key of variants) {
		const layout: VertexLayout = key.program == Program.Lit ? VertexLayout.SkinLit :
			(key.normalMap ? VertexLayout.SkinLitTexturedTangent : VertexLayout.SkinLitTextured);
		for (const cut of [false, true]) {
			for (const shadowed of [false, true]) {
				let made: ProgramKey = cut ? key.withCutout() : key;
				made = shadowed ? made.withShadowed() : made;
				const skinned: ProgramKey = made.withSkin();
				assert declares(skinned) && vertexLayoutOf(skinned) == layout;
				assert uniformBlockLength(skinned, MATERIAL_UNIFORM_SLOT) ==
					PBR_MATERIAL_UNIFORM_LENGTH;
				assert uniformBlockLength(skinned, SKIN_UNIFORM_SLOT) == SKIN_UNIFORM_LENGTH;
				assert textureSlotMask(skinned) == textureSlotMask(made);
				const cast = castIn(skinned);
				assert cast.ok && cast.value.skinned && !cast.value.pbrMaps;
				assert cast.ok && cast.value.pbr == (cut && key.program == Program.LitTextured);
			}
		}
	}
	assert castIn(textured.withSkin()).ok && castIn(lit.withSkin().withCutout()).ok;
}

test "an emitting pbr key keeps its emissive vec4 after the pbr one and binds view slot 3" {
	const base: ProgramKey = ProgramKey.of(Program.LitTextured).withPbr().withEmissive();
	assert base.bits() == ProgramKey.of(Program.LitTextured).bits() + 8192 + 131072;
	assert movingBase(base) == PBR_MATERIAL_UNIFORM_LENGTH &&
		emissiveBase(base) == movingBase(base);
	assert movingBase(ProgramKey.of(Program.LitTextured)) == MATERIAL_UNIFORM_LENGTH;
	const maps: ProgramKey = base.withPbrMaps();
	for (const key of [base, maps, base.withNormalMap(), maps.withNormalMap()]) {
		for (const cut of [false, true]) {
			for (const shadowed of [false, true]) {
				let made: ProgramKey = cut ? key.withCutout() : key;
				made = shadowed ? made.withShadowed() : made;
				assert declares(made);
				assert uniformBlockLength(made, MATERIAL_UNIFORM_SLOT)
					== emissiveBase(made) + EMISSIVE_LENGTH;
				const views: int32 = textureSlotMask(made) as int32;
				assert (views & (1 << EMISSIVE_VIEW_SLOT)) != 0 && (views & 1) != 0;
				assert (views & 6) == (key.pbrMaps ? 6 : 0);
				const cast = castIn(made);
				assert cast.ok && !cast.value.emissive && cast.value.pbr == cut;
			}
		}
	}
	const scene: uint32 = ENV_SCENE_VIEWS + CLUSTER_SCENE_VIEWS;
	assert textureSlotMask(base) == 9 + scene;
	assert textureSlotMask(maps) == 15 + scene;
	assert NORMAL_VIEW_SLOT == 5 && textureSlotMask(base.withNormalMap()) == 41 + scene;
}

test "every pbr key reads the environment's cubes past the shadow maps, and no other key does" {
	assert ENV_DIFFUSE_VIEW_SLOT == 7 && ENV_SPECULAR_VIEW_SLOT == 8 && ENV_SAMPLER_SLOT == 4;
	for (const program of [Program.Lit, Program.LitTextured]) {
		const plain: ProgramKey = ProgramKey.of(program);
		assert (textureSlotMask(plain) & ENV_SCENE_VIEWS) == 0;
		assert (samplerSlotMask(plain) & ENV_SCENE_SAMPLERS) == 0;
		for (const key of [plain.withPbr(), plain.withPbr().withShadowed()]) {
			assert (textureSlotMask(key) & ENV_SCENE_VIEWS) == ENV_SCENE_VIEWS;
			assert (samplerSlotMask(key) & ENV_SCENE_SAMPLERS) == ENV_SCENE_SAMPLERS;
		}
	}
}

test "the pbr combinations with no row are not declared" {
	const textured: ProgramKey = ProgramKey.of(Program.LitTextured).withPbr();
	assert !declares(textured.withEmissive().withSkin());
	assert declares(textured.withSkin()) && declares(textured.withEmissive());
}

test "every pbr block holds the UV transform, as its shader declares it" {
	const lit: ProgramKey = ProgramKey.of(Program.Lit).withPbr();
	const textured: ProgramKey = ProgramKey.of(Program.LitTextured).withPbr();
	for (const key of [lit, textured, textured.withSkin(), textured.withPbrMaps()]) {
		assert uniformBlockLength(key, MATERIAL_UNIFORM_SLOT) == PBR_MATERIAL_UNIFORM_LENGTH;
	}
	assert uniformBlockLength(textured.withEmissive(), MATERIAL_UNIFORM_SLOT) ==
		PBR_MATERIAL_UNIFORM_LENGTH + EMISSIVE_LENGTH;
	assert PBR_UV_OFFSET - PBR_UV_MATRIX == MOVING_UV_OFFSET - MOVING_UV_MATRIX;
	assert PBR_UV_SCROLL - PBR_UV_MATRIX == MOVING_UV_SCROLL - MOVING_UV_MATRIX;
	assert PBR_UV_SCROLL + 2 <= PBR_PARALLAX_STEPS;
	assert PBR_PARALLAX_STEPS < PBR_MATERIAL_UNIFORM_LENGTH;
}

test "a Lit key draws from the kept rows through its LitResident twin, which reads storage slot 14" {
	const plain: ProgramKey = ProgramKey.of(Program.Lit);
	for (const key of [plain, plain.withCutout(), plain.withPbr(), plain.withPbr().withCutout()]) {
		const kept: ProgramKey | null = key.residentOf();
		assert kept !== null;
		if (kept === null) { continue; }
		assert kept.program == Program.LitResident && kept.pbr == key.pbr && kept.cutout == key.cutout;
		assert vertexLayoutOf(kept) == VertexLayout.LitResident;
		assert storageSlotMask(doorProgram(kept)) == ((1 as uint32) << (KEPT_ROWS_SLOT as uint32));
		assert storageSlotMask(doorProgram(key)) == 0;
		assert uniformBlockLength(kept, MATERIAL_UNIFORM_SLOT) ==
			uniformBlockLength(key, MATERIAL_UNIFORM_SLOT);
		assert textureSlotMask(kept) == textureSlotMask(key);
		assert samplerSlotMask(kept) == samplerSlotMask(key);
	}
	assert layoutPerInstance(VertexLayout.LitResident, 1);
	assert layoutFloats(VertexLayout.LitResident, 0) == layoutFloats(VertexLayout.Lit, 0);
	assert plain.withSkin().residentOf() === null;
	assert ProgramKey.of(Program.LitTextured).residentOf() === null;
	const normalMrt: ProgramKey = { ...plain, normalMrt: true };
	assert normalMrt.residentOf() === null;
}
