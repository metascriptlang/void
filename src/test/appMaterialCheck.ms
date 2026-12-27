import { shaderBuild, shaderModuleOf } from "../shader/program";
import { glslSegmentIr } from "../shader/emit";
import {
	Sampler, Texture2d, Vec2f, Vec4f, clamp, cos, dot, length, max, mix, sin, step, textureSample, vec2f, vec4f,
} from "../shader/std";
import { samplerSlotMask, textureSlotMask, uniformSlotMask } from "../gpu/door";
import {
	AmbientIncoming, LightIncoming, LitShaded, PbrLightIncoming, SurfaceIncoming, SurfaceTexel, VertexWorld,
} from "../void3d/shader3d";
import { Program } from "../void3d/program";
import {
	ProgramKey, ProgramError, Preset, doorProgram, drawnIn, programRow, withNormalMap, withPbr, withPbrMaps,
	withShadowed, MATERIAL_UNIFORM_SLOT, MATERIAL_UNIFORM_LENGTH,
} from "../void3d/gpu3d";
import { RenderState } from "../gpu/state";
import { identity } from "../math/math3d";
import {
	DrawContext, DrawItem, MeshId, MaterialId, MaterialError, addMaterial, reserveBlock,
	reserveUniforms,
} from "../void3d/draw";
import { Material, Phase, ShadowCasting, TypedBlock, UniformBlock, withSegments, withShadows } from "../void3d/material";
import { UniformError } from "../void3d/uniformPool";
import { DirShadowMap, ShadowError, castsAll, create } from "../void3d/dirShadowMap";
import {
	AppMaterialFamily, appMaterial, appMaterialFamily, blockSlot, programFor, rowIndexOf, samplersIn, slotIn,
	viewsIn,
} from "../void3d/appMaterial";
import { linkAppMaterial, linkedSegmentModule } from "../void3d/appMaterialLink";
import { SegmentModule, buildArm } from "../shader/program";
import { targetArms } from "../shader/descriptor";

struct TintBlock {
	tint: Vec4f;
}

struct TintBindings {
	tintParams: TintBlock;
}

function tinted(lit: LitShaded, b: TintBindings): LitShaded {
	return { color: lit.color * b.tintParams.tint, uv: lit.uv, noise: lit.noise };
}

appMaterial(tintedFamily, ["litTextured", "litTexturedCutout"], [tinted]);

struct LiftBlock {
	lift: Vec4f;
}

struct LiftBindings {
	liftParams: LiftBlock;
}

// Godot's vertex(): moved in world space before projection, by more the higher it sits in its model.
function lifted(v: VertexWorld, b: LiftBindings): VertexWorld {
	return { local: v.local, position: v.position + b.liftParams.lift.xyz * v.local.y, normal: v.normal };
}

appMaterial(liftedFamily, ["lit", "pixelArtLit", "litTextured", "pixelArtLitTextured"], [lifted]);
// Its own family: linked beside lit, the segment's block takes a different free slot in each row,
// and blockSlot stops a family whose block moves between rows.
appMaterial(liftedCasterFamily, ["shadowLit"], [lifted]);

struct ToonBlock {
	ramp: Vec4f;
	ground: Vec4f;
	sky: Vec4f;
}

struct ToonBindings {
	toonParams: ToonBlock;
}

// Godot light(): N.L from [-1, 1] stepped at ramp.x, as a toon ramp texture does; a record (range
// above 0) fades by its own distance, the sun does not.
function stepped(light: LightIncoming, b: ToonBindings): LightIncoming {
	const facing = dot(light.normal, light.direction) * 0.5 + 0.5;
	const toLight = length(light.lightPosition - light.position) / max(light.range, 0.0001);
	const reach = mix(1.0, clamp(1.0 - toLight, 0.0, 1.0), step(0.0001, light.range));
	const level = step(b.toonParams.ramp.x, facing) * light.attenuation * reach;
	return {
		normal: light.normal, position: light.position, albedo: light.albedo,
		direction: light.direction, color: light.color, attenuation: light.attenuation,
		lightPosition: light.lightPosition, range: light.range, diffuse: light.color * level,
	};
}

// A hemisphere for the ambient term, ground to sky by the normal's height.
function hemisphere(ambient: AmbientIncoming, b: ToonBindings): AmbientIncoming {
	return {
		normal: ambient.normal, position: ambient.position, albedo: ambient.albedo,
		light: mix(b.toonParams.ground.xyz, b.toonParams.sky.xyz, ambient.normal.y * 0.5 + 0.5),
	};
}

// A vertex segment reading the same block, as a wind sway beside the toon light does.
function raised(v: VertexWorld, b: ToonBindings): VertexWorld {
	return { local: v.local, position: v.position + b.toonParams.sky.xyz * v.local.y, normal: v.normal };
}

appMaterial(toonFamily, ["lit", "pixelArtLit", "litTextured", "pixelArtLitTextured"], [raised, stepped, hemisphere]);

struct GlowBlock {
	glow: Vec4f;
}

struct GlowBindings {
	glowParams: GlowBlock;
}

// Godot's fragment(): ALBEDO dimmed and EMISSION set per fragment, before any light.
function glowing(surface: SurfaceIncoming, b: GlowBindings): SurfaceIncoming {
	return {
		normal: surface.normal, position: surface.position,
		albedo: surface.albedo * b.glowParams.glow.w, alpha: surface.alpha,
		emission: b.glowParams.glow.xyz,
	};
}

appMaterial(glowFamily, ["lit", "pixelArtLit", "litTextured", "pixelArtLitTextured", "litPbr", "litTexturedPbr"], [glowing]);

// The skinned traveler's family: a skinned row reads five of the eight uniform slots, and the
// block takes the lowest one free, the same slot as on the unskinned row.
appMaterial(skinnedToonFamily, ["lit", "skinLit", "skinPixelArtLit", "skinLitTextured"], [raised, stepped, hemisphere]);

appMaterial(castingToonFamily, ["lit", "litShadowed", "shadowLit", "skinLit", "skinLitShadowed", "skinShadowLit"], [raised, stepped, hemisphere]);

// The toon light on a pbr surface, where a segment replaces the diffuse and the specular together.
function steppedPbr(light: PbrLightIncoming, b: ToonBindings): PbrLightIncoming {
	const level = step(b.toonParams.ramp.x, dot(light.normal, light.direction)) * light.attenuation;
	return {
		normal: light.normal, position: light.position, albedo: light.albedo,
		metalness: light.metalness, roughness: light.roughness, view: light.view,
		direction: light.direction, radiance: light.radiance, attenuation: light.attenuation,
		light: light.albedo * light.radiance * level,
	};
}

appMaterial(pbrToonFamily, ["litPbr", "litTexturedPbrMapsNormalMapShadowed", "skinLitPbr", "shadowLit"], [raised, steppedPbr, hemisphere]);

struct RaysBlock {
	glow: Vec4f;
}

struct RaysBindings {
	raysParams: RaysBlock;
	rays: Texture2d;
	border: Texture2d;
	raysSampler: Sampler;
}

// Godot's RotateUVAnimated about the centre, by `turn` radians.
export function turnedUv(uv: Vec2f, turn: float32): Vec2f {
	const centred = uv - vec2f(0.5, 0.5);
	const c = cos(turn);
	const s = sin(turn);
	return vec2f(centred.x * c - centred.y * s, centred.x * s + centred.y * c) + vec2f(0.5, 0.5);
}

// The card glow's core: rays turned by time (glow.x), masked by the border's alpha, faded by glow.y.
export function raysTexel(surface: SurfaceTexel, b: RaysBindings): SurfaceTexel {
	const rays = textureSample(b.rays, b.raysSampler, turnedUv(surface.surfaceUv, b.raysParams.glow.x));
	const border = textureSample(b.border, b.raysSampler, surface.surfaceUv);
	return {
		texel: vec4f(rays.rgb * border.a, border.a * b.raysParams.glow.y),
		surfaceUv: surface.surfaceUv, noise: surface.noise,
	};
}

appMaterial(raysFamily, ["unlitTextured", "litTextured", "shadowUnlitTexturedCutout"], [raysTexel]);

test "a family holds one program per row it names, in that order" {
	assert tintedFamily.rows.length == 2;
	assert tintedFamily.rows[0] == rowIndexOf("litTextured");
	assert tintedFamily.rows[1] == rowIndexOf("litTexturedCutout");
	assert tintedFamily.programFor(rowIndexOf("litTextured")) == tintedFamily.programs[0];
	assert tintedFamily.programFor(rowIndexOf("lit")) == -1;
}

test "each program adds the segment's block beside the stock row's blocks" {
	const stock = doorProgram(ProgramKey.of(Program.LitTextured));
	const app = tintedFamily.programs[0];
	assert app != stock;
	const added: uint32 = uniformSlotMask(app) & ~uniformSlotMask(stock);
	assert added != 0, "the tint block takes a slot the stock program leaves free";
	assert (uniformSlotMask(stock) & ~uniformSlotMask(app)) == 0, "every stock block stays";
}

test "the segments' block takes one slot the stock rows leave free" {
	const slot: int32 = tintedFamily.blockSlot();
	const stock: uint32 = uniformSlotMask(doorProgram(ProgramKey.of(Program.LitTextured)));
	assert slot >= 0 && (stock & ((1 as uint32) << (slot as uint32))) == 0;
	assert (uniformSlotMask(tintedFamily.programs[1]) & ((1 as uint32) << (slot as uint32))) != 0;
}

// Casters are checked before the frame draws, as pairProgram checks drawn rows: a family that
// does not name the row a material is cast with is refused by name, not reached in the draw.
function casterOf(family: AppMaterialFamily): Result<int32, ProgramError> {
	const context: DrawContext = DrawContext.withGrowingUniforms(4096);
	const map: Result<DirShadowMap, ShadowError> = DirShadowMap.create(context, 64);
	const levels: Result<UniformBlock, UniformError> =
		reserveUniforms(context, MATERIAL_UNIFORM_SLOT, MATERIAL_UNIFORM_LENGTH);
	const lift: Result<TypedBlock<LiftBlock>, UniformError> =
		reserveBlock<LiftBlock>(context, family.blockSlot());
	if (!map.ok || !levels.ok || !lift.ok) { unreachable; }
	const lit: Material = {
		...Material.plain(Program.Lit, RenderState.defaults(), Phase.Opaque).withShadows(ShadowCasting.On, false),
		uniforms: levels.value,
	};
	const made: Result<MaterialId, MaterialError> =
		addMaterial(context, lit.withSegments(family, lift.value.block));
	if (!made.ok) { unreachable; }
	const items: Vec<DrawItem> = [{
		mesh: { store: context.serial, index: 0, generation: 1 }, material: made.value, world: identity(),
	}];
	return map.value.castsAll(items);
}

test "a family caster is refused by name unless the family names its shadow row" {
	const refused = casterOf(liftedFamily);
	assert !refused.ok && refused.error == ProgramError.AppMaterialRow;
	const cast = casterOf(liftedCasterFamily);
	assert cast.ok && cast.value == 1;
}

test "a family that names one receiving row draws it whatever shadow map the frame's sun has" {
	const receiving: ProgramKey = ProgramKey.of(Program.LitTextured)
		.withPbr().withPbrMaps().withNormalMap().withShadowed();
	for (const sun of [[false, false], [true, false], [true, true]]) {
		const drawn = drawnIn(receiving, Preset.Core, sun[0], false, sun[1]);
		assert drawn.ok && pbrToonFamily.programFor(programRow(drawn.value)) >= 0;
	}
	assert pbrToonFamily.programs.length == 6, "a row that receives no shadow brings no other";
}

test "a family with colour segments receives and casts through its shadow rows, its block at each program's slot" {
	for (const program of castingToonFamily.programs) {
		const slot: int32 = castingToonFamily.slotIn(program);
		assert slot >= 0 && (uniformSlotMask(program) & ((1 as uint32) << (slot as uint32))) != 0;
	}
	const cast = casterOf(castingToonFamily);
	assert cast.ok && cast.value == 1;
}

test "a pbr row reads the block of an app's light and ambient" {
	for (const program of pbrToonFamily.programs) { assert pbrToonFamily.slotIn(program) >= 0; }
}

when (voidDummy) {
	import { doorSetup, doorShutdown } from "../gpu/doorGpu.ms";
	import { livePipelines } from "../gpu/door";
	import { NO_PIPELINE } from "../gpu/handles";
	import { PipelineCache, empty, pipelineFor, closePipelines } from "../gpu/pipeline";
	import { SWAPCHAIN_LAYOUT } from "../gpu/target";
	import { VertexLayout, doorLayout, VERTEX_UNIFORM_LENGTH, LIGHT_UNIFORM_LENGTH } from "../void3d/gpu3d";
	import { vec3 } from "../math/math3d";
	import { MeshUploadError, addMeshData } from "../void3d/draw";
	import { MeshData, Rgba, addQuad } from "../void3d/meshData";
	import { TextureData, TextureId, TextureUploadError } from "../void3d/texture";
	import { addTexture, releaseMaterial, keepsItsTexture } from "../void3d/draw";
	import { FilterMode, Wrap } from "../gpu/state";
	import { withSegmentTextures } from "../void3d/material";
	import {
		ForwardRenderer, ForwardError, FORWARD_UNIFORM_LENGTH, prepareFrame, endPrepared,
	} from "../void3d/forwardRenderer";

	test "a family material's draw builds its pipeline from the family's program" {
		doorSetup(null, null, 2, 0, 1);
		const context: DrawContext = DrawContext.withGrowingUniforms(FORWARD_UNIFORM_LENGTH);
		let data: MeshData = MeshData.empty();
		const white: Rgba = { red: 1.0, green: 1.0, blue: 1.0, alpha: 1.0 };
		assert addQuad(data, vec3(-1.0, -1.0, 0.0), vec3(1.0, -1.0, 0.0), vec3(1.0, 1.0, 0.0),
			vec3(-1.0, 1.0, 0.0), vec3(0.0, 0.0, 1.0), white).ok;
		const mesh: Result<MeshId, MeshUploadError> = addMeshData(context, data);
		const levels: Result<UniformBlock, UniformError> =
			reserveUniforms(context, MATERIAL_UNIFORM_SLOT, MATERIAL_UNIFORM_LENGTH);
		const lift: Result<TypedBlock<LiftBlock>, UniformError> =
			reserveBlock<LiftBlock>(context, liftedFamily.blockSlot());
		assert mesh.ok && levels.ok && lift.ok;
		const lit: Material = {
			...Material.plain(Program.Lit, RenderState.defaults(), Phase.Opaque),
			uniforms: levels.value,
		};
		const material: Result<MaterialId, MaterialError> =
			addMaterial(context, lit.withSegments(liftedFamily, lift.value.block));
		assert material.ok;
		const made: Result<ForwardRenderer, ForwardError> =
			ForwardRenderer.create(context, { x: 0.0, y: 0.0, z: 0.0, w: 1.0 }, false);
		assert made.ok;
		let items: Vec<DrawItem> = [{ mesh: mesh.value, material: material.value, world: identity() }];
		const camera: Vec<float32> = new Array(VERTEX_UNIFORM_LENGTH);
		const lights: Vec<float32> = new Array(LIGHT_UNIFORM_LENGTH);
		const drawn: Result<int32, ForwardError> = prepareFrame(made.value, items, camera, lights, 64, 64);
		assert drawn.ok && drawn.value == 1;
		const app: int32 = liftedFamily.programFor(rowIndexOf("lit"));
		let built: int32 = 0;
		for (const entry of context.pipelines.entries) {
			if (entry.key.program == app) { built++; }
			assert entry.key.program != doorProgram(ProgramKey.of(Program.Lit)),
				"the stock lit program draws no family material";
		}
		assert built == 1;
		endPrepared(made.value);
		doorShutdown();
	}

	test "a family program builds a pipeline on the stock layout, once" {
		doorSetup(null, null, 2, 5, 1);
		const cache: PipelineCache = PipelineCache.empty();
		const layout: int32 = doorLayout(VertexLayout.LitTextured);
		const first = pipelineFor(cache, tintedFamily.programs[0], layout, true,
			RenderState.defaults(), SWAPCHAIN_LAYOUT);
		const built: int32 = livePipelines();
		const again = pipelineFor(cache, tintedFamily.programs[0], layout, true,
			RenderState.defaults(), SWAPCHAIN_LAYOUT);
		assert first != NO_PIPELINE && again == first && livePipelines() == built;
		closePipelines(cache);
		doorShutdown();
	}

	test "a family material names one live texture per texture its segments add, and holds them" {
		doorSetup(null, null, 2, 0, 1);
		const context: DrawContext = DrawContext.withGrowingUniforms(4096);
		const pixels: uint32[] = [0xffffffff];
		const white: TextureData = {
			pixels: pixels, width: 1, height: 1, filter: FilterMode.Linear, wrap: Wrap.Repeat,
		};
		const rays: Result<TextureId, TextureUploadError> = addTexture(context, white);
		const border: Result<TextureId, TextureUploadError> = addTexture(context, white);
		const glow: Result<TypedBlock<RaysBlock>, UniformError> =
			reserveBlock<RaysBlock>(context, raysFamily.blockSlot());
		assert rays.ok && border.ok && glow.ok;
		const based: Material = {
			...Material.plain(Program.UnlitTextured, RenderState.defaults(), Phase.Opaque),
			texture: rays.value,
		};
		const unlit: Material = based.withSegments(raysFamily, glow.value.block);
		const short: Result<MaterialId, MaterialError> =
			addMaterial(context, unlit.withSegmentTextures([rays.value]));
		assert !short.ok && short.error == MaterialError.AppTextureCount;
		const made: Result<MaterialId, MaterialError> =
			addMaterial(context, unlit.withSegmentTextures([rays.value, border.value]));
		assert made.ok;
		assert context.texturePins[border.value.index] == 1, "the material pins the segment texture";
		assert context.keepsItsTexture(made.value);
		assert releaseMaterial(context, made.value).ok;
		assert context.texturePins[border.value.index] == 0, "the release lets it go";
		doorShutdown();
	}
}

test "vertex, light and ambient segments link into the lit rows reading one block" {
	assert toonFamily.programs.length == 4;
	const slot: int32 = toonFamily.blockSlot();
	for (let k = 0; k < 4; k++) {
		assert (uniformSlotMask(toonFamily.programs[k]) & ((1 as uint32) << (slot as uint32))) != 0;
		assert toonFamily.programs[k] != liftedFamily.programs[k];
	}
}

test "a VertexWorld segment links into the core and pixel-art lit rows with its block" {
	assert liftedFamily.programs.length == 4;
	const slot: int32 = liftedFamily.blockSlot();
	for (let k = 0; k < 4; k++) {
		assert (uniformSlotMask(liftedFamily.programs[k]) & ((1 as uint32) << (slot as uint32))) != 0;
	}
}

test "a SurfaceIncoming segment links into the lit rows, core, pixel-art and PBR, with its block" {
	assert glowFamily.programs.length == 6;
	const slot: int32 = glowFamily.blockSlot();
	for (let k = 0; k < 6; k++) {
		assert (uniformSlotMask(glowFamily.programs[k]) & ((1 as uint32) << (slot as uint32))) != 0;
	}
}

test "a block segment links into the skinned rows at the unskinned row's slot" {
	assert skinnedToonFamily.programs.length == 4;
	const slot: int32 = skinnedToonFamily.blockSlot();
	for (let k = 0; k < 4; k++) {
		assert (uniformSlotMask(skinnedToonFamily.programs[k]) & ((1 as uint32) << (slot as uint32))) != 0;
	}
}

test "a segment's textures and sampler take slots each program reads, in declaration order" {
	for (let k = 0; k < 2; k++) {
		const program: int32 = raysFamily.programs[k];
		const views = raysFamily.viewsIn(program);
		const samplers = raysFamily.samplersIn(program);
		assert views.length == 2 && samplers.length == 1;
		assert views[0] >= 0 && views[1] >= 0 && views[0] != views[1] && samplers[0] >= 0;
		for (const view of views) {
			assert (textureSlotMask(program) & ((1 as uint32) << (view as uint32))) != 0;
		}
		assert (samplerSlotMask(program) & ((1 as uint32) << (samplers[0] as uint32))) != 0;
	}
}

test "a caster row reads the segment's textures where its cutout reads the texel" {
	const program: int32 = raysFamily.programs[2];
	const views = raysFamily.viewsIn(program);
	assert views.length == 2 && views[0] >= 0 && views[1] >= 0;
}

const RAYS_IR: string[] = [glslSegmentIr(raysTexel)];

test "a family linked while the program runs is the one the build links" {
	const built = raysFamilyRow1;
	const target = targetArms()[Number(buildArm("rays")) as int32].target;
	const made = linkedSegmentModule("raysFamily.litTextured", "litTextured", RAYS_IR, target);
	assert made.ok;
	const fresh = made.value;
	assert fresh.views == built.views && fresh.samplers == built.samplers;
	assert fresh.module.bindings == built.module.bindings;
	assert fresh.module.attributes == built.module.attributes;
	// A build that compiled bytecode leaves its text out, so there the text has nothing to equal.
	if (built.module.vertexCode != "") { assert fresh.module.vertexCode == built.module.vertexCode; }
	if (built.module.fragmentCode != "") { assert fresh.module.fragmentCode == built.module.fragmentCode; }
}

test "the same family content is linked once, and other content apart" {
	const first = linkAppMaterial("rays", ["unlitTextured", "litTextured"], RAYS_IR);
	const again = linkAppMaterial("rays", ["unlitTextured", "litTextured"], RAYS_IR);
	const edited = linkAppMaterial("rays", ["unlitTextured"], RAYS_IR);
	const receiving = linkAppMaterial("rays", ["litTexturedShadowed"], RAYS_IR);
	assert first.ok && again.ok && edited.ok && receiving.ok;
	assert receiving.value.programs.length == 3, "a host links a guest's receiving row with its siblings too";
	assert again.value.id == first.value.id && edited.value.id != first.value.id;
	assert first.value.blockSlot() == raysFamily.blockSlot();
}

test "a family a guest got wrong is an error that names it" {
	const noRow = linkAppMaterial("rays", ["noSuchRow"], RAYS_IR);
	assert !noRow.ok && noRow.error.includes("rays") && noRow.error.includes("noSuchRow");
	const broken = linkAppMaterial("rays", ["litTextured"], ["not IR"]);
	assert !broken.ok && broken.error.includes("litTextured");
	const twoBlocks = linkAppMaterial("two", ["litTextured"], [glslSegmentIr(raysTexel), glslSegmentIr(tinted)]);
	assert !twoBlocks.ok && twoBlocks.error.includes("2 uniform blocks");
	const noBlock = linkAppMaterial("none", ["litTextured"], []);
	assert !noBlock.ok && noBlock.error.includes("0 uniform blocks");
}

test "a family's modules are small enough that a many-row init fits the 1 MiB web stack" {
	assert sizeof SegmentModule <= 4096;
}
