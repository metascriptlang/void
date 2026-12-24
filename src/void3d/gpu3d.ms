import { stop } from "./stop";
import { Program } from "./program";
export {
	MATERIAL_UNIFORM_SLOT,
	MATERIAL_UNIFORM_LENGTH,
	MATERIAL_PARALLAX,
	MATERIAL_SATURATION,
	MATERIAL_DOUBLE_SIDED,
	MATERIAL_ALPHA_KILL,
	MATERIAL_SOLID,
	MATERIAL_UNFOGGED,
	MATERIAL_COLOR,
	UNLIT_MATERIAL_UNIFORM_LENGTH,
	UNLIT_MATERIAL_COLOR,
	BILLBOARD_UNIFORM_SLOT,
	BILLBOARD_UNIFORM_LENGTH,
	BILLBOARD_COLOR,
	BILLBOARD_LIGHT,
	SOFT_PARTICLE_NEAR,
	SOFT_PARTICLE_INVERSE_LENGTH,
} from "./materialBlock";
export { Program } from "./program";
export {
	GPU_STREAM_HAS_RECORD,
	makeVertexBuffer,
	makeIndexBuffer,
	makeIndexBuffer32,
	makeDrawRecord,
	makeGpuStreamBuffer,
	makeStreamBuffer,
	drawCounted,
	drawIndirect,
	makeTransientBuffer,
	updateBuffer,
	updateBufferRange,
	appendBuffer,
	destroyBuffer,
	applyPipeline,
	applyBindings,
	applyUniforms,
	uniformStamp,
	draw,
} from "../gpu/draw";
export {
	ProgramRows,
	ProgramTableFault,
	programRowsOf,
	rowOf,
	declares,
	programRow,
	doorProgramOfRow,
	doorProgram,
	linksWhileRunning,
	builtDoorProgram,
	doorLayout,
	vertexLayoutOf,
	uniformBlockLength,
	textureSlotMask,
	samplerSlotMask,
	layoutFloats,
	layoutPerInstance,
	pipelineFor,
} from "./gpu3d/programs";
export {
	jointsStoredOf,
	forFrameLights,
	ProgramError,
	residentOf,
	isScreenProgram,
	storesJoints,
	storesMorphs,
	withStoredJoints,
	drawnIn,
	castIn,
} from "./gpu3d/drawnKeys";
export * from "./gpu3d/sceneBlocks";
export * from "./gpu3d/materialBlocks";
export * from "./gpu3d/programBlocks";
export { makeImage, makeDynamicImage, updateImage, destroyImage } from "./gpu3d/images";

export enum Preset {
	Core,
	PixelArt,
	Shadow,
}

// hxsl's constant bits (Shader.hx updateConstantsFinal) and Bevy's MeshPipelineKey: one program
// per value. programKeys.txt declares the values the build ships; regen-shaders.sh compiles them.
export struct ProgramKey {
	program: Program;
	preset: Preset;
	// Texels are premultiplied: unpremultiplied before the decode, the output premultiplied (M27).
	premultiplied: boolean;
	// Discards a pixel whose alpha is below MATERIAL_ALPHA_KILL (M33).
	cutout: boolean;
	shadowed: boolean;
	// The sun's map binds as a depth texture with a comparison sampler and is read by
	// cascadePcf5At (shader3d.ms), the key of a frame whose sun samples with Pcf5.
	shadowPcf5: boolean;
	// The program without the spot map, cube map and cookie reads of a light record, which a frame
	// whose lights name none draws with: Heaps' PointShadow `enable` constant and Godot's
	// DISABLE_LIGHT_* (rasterizer_scene_gles3.cpp:3625). No row declares it; frameProgram links it.
	noRecordMaps: boolean;
	// The program of a frame whose positioned lights are all points, without the spot, capsule and
	// rectangle light code. Linked as noRecordMaps is.
	pointLightsOnly: boolean;
	// Bevy's StandardMaterial.uv_transform, scrolled by Heaps' UVScroll on the frame's time (M36).
	uvTransform: boolean;
	// Back faces sample the texture at view slot BACK_VIEW_SLOT through their own UV transform.
	backTexture: boolean;
	// Discards a pixel whose noise texel (DISSOLVE_VIEW_SLOT) is below the material's threshold,
	// and paints the band just above it in an edge colour.
	dissolve: boolean;
	emissive: boolean;
	normalMap: boolean;
	skinned: boolean;
	// The skin's joints are read from one storage buffer at the instance's joint offset, in place
	// of the per-draw palette block.
	jointStorage: boolean;
	// The vertex stage adds the morph targets of the instance's descriptor (morphStore.ms) before
	// the skin, in place of a mesh the CPU deformed.
	morphed: boolean;
	normalMrt: boolean;
	// Lights the surface with Heaps' direct BRDF (pbrDirect in shader3d.ms) from the material's
	// metalness, roughness and occlusion (materialBlocks.ms PBR_*) instead of the legacy lambert.
	pbr: boolean;
	pbrMaps: boolean;
	// Samples the occlusion map at the mesh's second uv set (MeshData.hasUvB), as Bevy's
	// occlusion_channel Uv1.
	occlusionUvB: boolean;
	// Heaps' Parallax as PbrMaterial adds it: the UV steps along the view, in the normal map's
	// tangent basis, until it passes the height in the pbr-maps texture's alpha.
	parallax: boolean;
	// Heaps' ColorMatrix then ColorAdd on the surface colour before lighting, from floats appended
	// after the key's own block (COLOR_TRANSFORM_*), as Bevy's ExtendedMaterial appends its own.
	colorTransform: boolean;
	// Heaps' CubeMap: the surface colour times a cube texel read along the normal, or with
	// `cubeReflection` along the view reflected in it, from the material's cube at
	// REFLECTION_VIEW_SLOT and sampler REFLECTION_SAMPLER_SLOT.
	cubeMap: boolean;
	cubeReflection: boolean;
	// A mip bias on the base and normal textures, from one float appended after the key's own block
	// (LOD_BIAS_*): Bevy's `mip_bias` read by `textureSampleBias`, Heaps' Texture.lodBias held per
	// material.
	lodBias: boolean;
	// Heaps' SpecularTexture on a textured pbr key: the specular tint times a texel of the
	// material's 2d texture at SPECULAR_VIEW_SLOT and sampler SPECULAR_SAMPLER_SLOT, the slots a
	// cube map reads; a cube map is never pbr, so no key reads both.
	specularTexture: boolean;
	// Heaps' forward specular (h3d/shader/DirLight.hx, PointLight.hx enableSpecular, BaseMesh.hx
	// specularColor * specularAmount and specularPower): each light adds its colour times the
	// material's specular colour times pow(max(dot(reflect(-l, n), v), 0), power), from one vec4
	// appended after the plain block (FORWARD_SPECULAR_*).
	forwardSpecular: boolean;
}

export function of(this typeof ProgramKey, program: Program): ProgramKey {
	return {
		program: program, preset: Preset.Core, premultiplied: false, cutout: false, shadowed: false,
		shadowPcf5: false, noRecordMaps: false, pointLightsOnly: false,
		uvTransform: false, backTexture: false,
		dissolve: false, emissive: false,
		normalMap: false, skinned: false, jointStorage: false, morphed: false, normalMrt: false,
		pbr: false, pbrMaps: false,
		occlusionUvB: false, parallax: false, colorTransform: false, cubeMap: false,
		cubeReflection: false, lodBias: false, specularTexture: false, forwardSpecular: false,
	};
}

function stopOnFeature(this key: ProgramKey, feature: string): ProgramKey {
	stop(`${key.describe()} has no ${feature} variant`);
}

export function withPremultiplied(this key: ProgramKey): ProgramKey {
	if (key.program != Program.Billboard && key.program != Program.ParticleVisual &&
		key.program != Program.SoftParticle) {
		key.stopOnUntextured("premultiplied");
	}
	return { ...key, premultiplied: true };
}

export function withCutout(this key: ProgramKey): ProgramKey {
	const cuts: boolean = key.program == Program.Lit || key.program == Program.LitTextured ||
		key.program == Program.UnlitTextured || key.program == Program.Billboard ||
		key.program == Program.Particle || key.program == Program.ParticleVisual;
	if (!cuts) { return key.stopOnFeature("cutout"); }
	return { ...key, cutout: true };
}

// Heaps' receiveShadows adds its shadow shader to the main pass, lit or not (Material.hx:95-105).
export function withShadowed(this key: ProgramKey): ProgramKey {
	const receives: boolean = key.program == Program.Lit || key.program == Program.LitTextured ||
		key.program == Program.UnlitTextured;
	if (!receives) { return key.stopOnFeature("shadowed"); }
	return { ...key, shadowed: true };
}

function stopOnUntextured(this key: ProgramKey, feature: string): ProgramKey {
	const textured: boolean =
		key.program == Program.LitTextured || key.program == Program.UnlitTextured;
	if (!textured) { return key.stopOnFeature(feature); }
	return key;
}

// A pbr key reads the UV transform in its own block, so it never takes the moving one.
export function withUvTransform(this key: ProgramKey): ProgramKey {
	if (key.pbr) { return key.stopOnFeature("uv transform"); }
	return { ...key.stopOnUntextured("uv transform"), uvTransform: true };
}

export function withBackTexture(this key: ProgramKey): ProgramKey {
	if (key.pbrMaps) { return key.stopOnFeature("back texture"); }
	return { ...key.stopOnUntextured("back texture"), backTexture: true };
}

export function withDissolve(this key: ProgramKey): ProgramKey {
	if (key.pbrMaps) { return key.stopOnFeature("dissolve"); }
	return { ...key.stopOnUntextured("dissolve"), dissolve: true };
}

function stopOnNotLitTextured(this key: ProgramKey, feature: string): ProgramKey {
	if (key.program != Program.LitTextured) { return key.stopOnFeature(feature); }
	return key;
}

export function withEmissive(this key: ProgramKey): ProgramKey {
	return { ...key.stopOnNotLitTextured("emissive"), emissive: true };
}

export function withSkin(this key: ProgramKey): ProgramKey {
	if (key.program != Program.Lit && key.program != Program.LitTextured &&
		key.program != Program.UnlitTextured && key.program != Program.Outline) {
		return key.stopOnFeature("skinning");
	}
	return { ...key, skinned: true };
}

export function withNormalMap(this key: ProgramKey): ProgramKey {
	return { ...key.stopOnNotLitTextured("normal map"), normalMap: true };
}

export function withPbr(this key: ProgramKey): ProgramKey {
	if ((key.program != Program.Lit && key.program != Program.LitTextured) || key.moves()) {
		return key.stopOnFeature("pbr");
	}
	return { ...key, pbr: true };
}

export function withPbrMaps(this key: ProgramKey): ProgramKey {
	if (!key.pbr || key.program != Program.LitTextured || key.backTexture || key.dissolve) {
		return key.stopOnFeature("pbr maps");
	}
	return { ...key, pbrMaps: true };
}

export function withOcclusionUvB(this key: ProgramKey): ProgramKey {
	if (!key.pbrMaps) { return key.stopOnFeature("second uv set"); }
	return { ...key, occlusionUvB: true };
}

export function withParallax(this key: ProgramKey): ProgramKey {
	if (!key.pbrMaps || !key.normalMap) { return key.stopOnFeature("parallax"); }
	return { ...key, parallax: true };
}

export function withColorTransform(this key: ProgramKey): ProgramKey {
	const surface: boolean = key.program == Program.Lit || key.program == Program.LitTextured ||
		key.program == Program.UnlitTextured;
	if (!surface || key.moves() || key.emissive) { return key.stopOnFeature("colour transform"); }
	return { ...key, colorTransform: true };
}

// Only the plain textured lit and unlit programs in the colour pass: the pbr, moving, emissive and
// colour-transform blocks have no variant that carries the bias, and a cutout's caster would cut at
// another level than the colour pass.
export function withLodBias(this key: ProgramKey): ProgramKey {
	const textured: boolean = key.program == Program.LitTextured ||
		key.program == Program.UnlitTextured;
	if (!textured || key.preset != Preset.Core || key.pbr || key.moves() || key.emissive ||
		key.colorTransform || key.cutout || key.cubeMap || key.premultiplied || key.skinned) {
		return key.stopOnFeature("mip bias");
	}
	return { ...key, lodBias: true };
}

export function withCubeMap(this key: ProgramKey, reflection: boolean): ProgramKey {
	const surface: boolean = key.program == Program.Lit || key.program == Program.LitTextured ||
		key.program == Program.UnlitTextured;
	if (!surface || key.colorTransform || key.specularTexture) {
		return key.stopOnFeature("cube map");
	}
	return { ...key, cubeMap: true, cubeReflection: reflection };
}

export function withSpecularTexture(this key: ProgramKey): ProgramKey {
	if (!key.pbr || key.program != Program.LitTextured || key.cubeMap) {
		return key.stopOnFeature("specular texture");
	}
	return { ...key, specularTexture: true };
}

// Only the lit programs on the plain block: the pbr path has its own specular, and the moving,
// emissive, colour-transform and mip-bias blocks have no variant that carries this one.
export function withForwardSpecular(this key: ProgramKey): ProgramKey {
	const lit: boolean = key.program == Program.Lit || key.program == Program.LitTextured;
	if (!lit || key.pbr || key.moves() || key.emissive || key.colorTransform || key.lodBias) {
		return key.stopOnFeature("forward specular");
	}
	return { ...key, forwardSpecular: true };
}

export function withNormalMrt(this key: ProgramKey): ProgramKey {
	const mesh: boolean = key.program == Program.Lit || key.program == Program.LitTextured ||
		key.program == Program.UnlitTextured;
	if (!mesh || key.preset != Preset.Core) { return key.stopOnFeature("normal MRT"); }
	return { ...key, normalMrt: true };
}

// Any of the three reads the moving material block (materialBlocks.ms MOVING_*).
export function moves(this key: ProgramKey): boolean {
	return key.uvTransform || key.backTexture || key.dissolve;
}

export function withPreset(this key: ProgramKey, preset: Preset): ProgramKey {
	return { ...key, preset: preset };
}

// programTableData.ms's PROGRAM_KEYS are packed with the same bits, up to bit 30 of the int32.
export function bits(this key: ProgramKey): int32 {
	return (key.program as int32) | ((key.preset as int32) << 5) |
		((key.premultiplied ? 1 : 0) << 7) | ((key.cutout ? 1 : 0) << 8) |
		((key.shadowed ? 1 : 0) << 9) | ((key.uvTransform ? 1 : 0) << 10) |
		((key.backTexture ? 1 : 0) << 11) | ((key.dissolve ? 1 : 0) << 12) |
		((key.emissive ? 1 : 0) << 13) | ((key.normalMap ? 1 : 0) << 14) |
		((key.skinned ? 1 : 0) << 15) | ((key.normalMrt ? 1 : 0) << 16) |
		((key.pbr ? 1 : 0) << 17) | ((key.pbrMaps ? 1 : 0) << 18) |
		((key.occlusionUvB ? 1 : 0) << 19) | ((key.parallax ? 1 : 0) << 20) |
		((key.colorTransform ? 1 : 0) << 21) | ((key.cubeMap ? 1 : 0) << 22) |
		((key.cubeReflection ? 1 : 0) << 23) | ((key.lodBias ? 1 : 0) << 24) |
		((key.specularTexture ? 1 : 0) << 25) | ((key.forwardSpecular ? 1 : 0) << 26) |
		((key.shadowPcf5 ? 1 : 0) << 27) | ((key.jointStorage ? 1 : 0) << 28) |
		((key.morphed ? 1 : 0) << 29);
}

export function describe(this key: ProgramKey): string {
	const premultiplied: string = key.premultiplied ? " premultiplied" : "";
	const cutout: string = key.cutout ? " cutout" : "";
	const shadowed: string = (key.shadowed ? " shadowed" : "") + (key.shadowPcf5 ? " pcf5" : "") +
		(key.noRecordMaps ? " no-record-maps" : "") +
		(key.pointLightsOnly ? " point-lights-only" : "");
	const uv: string = key.uvTransform ? " uv-transform" : "";
	const back: string = key.backTexture ? " back-texture" : "";
	const dissolve: string = key.dissolve ? " dissolve" : "";
	const emissive: string = key.emissive ? " emissive" : "";
	const normalMap: string = key.normalMap ? " normal-map" : "";
	const skin: string =
		(key.skinned ? " skinned" : "") + (key.jointStorage ? " joint-storage" : "") +
		(key.morphed ? " morphed" : "");
	const normalMrt: string = key.normalMrt ? " normal-MRT" : "";
	const pbr: string = (key.pbr ? " pbr" : "") + (key.pbrMaps ? " pbr-maps" : "") +
		(key.occlusionUvB ? " occlusion-uv-b" : "") + (key.parallax ? " parallax" : "");
	const transform: string = (key.colorTransform ? " colour-transform" : "") +
		(key.cubeMap ? (key.cubeReflection ? " cube-reflection" : " cube-map") : "") +
		(key.lodBias ? " lod-bias" : "") + (key.specularTexture ? " specular-texture" : "") +
		(key.forwardSpecular ? " forward-specular" : "");
	const features: string =
		`${premultiplied}${cutout}${shadowed}${uv}${back}${dissolve}${emissive}${normalMap}` +
		skin + normalMrt + pbr + transform;
	return `${key.preset.toString()} ${key.program.toString()}${features}`;
}

// Vertex buffer layouts vertexLayouts.ms describes, then MeshInstances: a stream of the
// instance rows a mesh layout reads in slot 1, which no program reads as its mesh.
export enum VertexLayout {
	Lit,
	Particle,
	Billboard,
	Fullscreen,
	LitTextured,
	LitTexturedTangent,
	SkinLit,
	SkinLitTextured,
	SkinLitTexturedTangent,
	ParticleVisual,
	LitTexturedUvB,
	LitTexturedTangentUvB,
	SkinLitTexturedUvB,
	SkinLitTexturedTangentUvB,
	LitResident,
	MeshInstances,
}

export function drawsQuads(layout: VertexLayout): boolean {
	return match (layout) {
		VertexLayout.Lit => false,
		VertexLayout.Particle => true,
		VertexLayout.Billboard => true,
		VertexLayout.ParticleVisual => true,
		VertexLayout.Fullscreen => false,
		VertexLayout.LitTextured => false,
		VertexLayout.LitTexturedTangent => false,
		VertexLayout.MeshInstances | VertexLayout.LitResident => false,
		VertexLayout.SkinLit | VertexLayout.SkinLitTextured |
			VertexLayout.SkinLitTexturedTangent => false,
		VertexLayout.LitTexturedUvB | VertexLayout.LitTexturedTangentUvB |
			VertexLayout.SkinLitTexturedUvB | VertexLayout.SkinLitTexturedTangentUvB => false,
	};
}

// The mesh layouts, whose draws read one instance row each from slot 1 (vertexLayouts.ms
// mesh).
export function readsInstanceRows(layout: VertexLayout): boolean {
	return match (layout) {
		VertexLayout.Lit | VertexLayout.LitTextured | VertexLayout.LitTexturedTangent => true,
		VertexLayout.LitResident => true,
		VertexLayout.SkinLit | VertexLayout.SkinLitTextured |
			VertexLayout.SkinLitTexturedTangent => true,
		VertexLayout.LitTexturedUvB | VertexLayout.LitTexturedTangentUvB |
			VertexLayout.SkinLitTexturedUvB | VertexLayout.SkinLitTexturedTangentUvB => true,
		VertexLayout.Particle | VertexLayout.Billboard | VertexLayout.ParticleVisual => false,
		VertexLayout.Fullscreen | VertexLayout.MeshInstances => false,
	};
}
