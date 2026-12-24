// The pixel-art preset's stages run on the CPU: the toon ramp, the depth every scene stage writes
// into the normal target, and the post and blit passes over small textures.

import { linearToSrgb as channelToSrgb, srgbToLinear as channelToLinear } from "../math/math3d";
import { glslLinked } from "../shader/emit";
import { Mat4x4f, Texture2d, Vec4f, mat4x4f, vec2f, vec3f, vec4f } from "../shader/std";
import {
	BillboardBindings, LitBindings, LitKey, UnlitBindings, VertexBindings,
} from "../void3d/shader3d";
import { MATERIAL_SOLID } from "../void3d/materialBlock";
import {
	BlitBindings,
	PostBindings,
	PixelArtBillboardFragmentInput,
	blitFs,
	pixelArtBillboardFs,
	pixelArtLitFs,
	pixelArtLitTexturedFs,
	pixelArtLitVs,
	pixelArtUnlitTexturedFs,
	pixelArtParticleFs,
	postFs,
	toonPointLightAt,
} from "../void3d/pixelArt3d";
import { oneCascade, oneLayer } from "./shadowHelpers";
import { SceneLights, pointRecord, sceneLights } from "./lightHelpers";

function within(a: float32, b: float32): boolean {
	return Math.abs(a - b) <= 1e-4;
}

function none(): Vec4f {
	return vec4f(0.0, 0.0, 0.0, 0.0);
}

function identity(): Mat4x4f {
	return mat4x4f(vec4f(1, 0, 0, 0), vec4f(0, 1, 0, 0), vec4f(0, 0, 1, 0), vec4f(0, 0, 0, 1));
}

function grid(width: int32, height: int32, fill: Vec4f): Texture2d {
	let texels: float32[] = [];
	for (let i = 0; i < width * height; i++) {
		texels.push(fill.x);
		texels.push(fill.y);
		texels.push(fill.z);
		texels.push(fill.w);
	}
	return { width, height, texels };
}

function put(texture: Texture2d, x: int32, y: int32, value: Vec4f): void {
	const first = (y * texture.width + x) * 4;
	texture.texels[first] = value.x;
	texture.texels[first + 1] = value.y;
	texture.texels[first + 2] = value.z;
	texture.texels[first + 3] = value.w;
}

// White ambient light, no directional or point light, the identity tone.
function plainLit(): LitBindings {
	const white = grid(1, 1, vec4f(1, 1, 1, 1));
	const lights: SceneLights = sceneLights(vec4f(1, 1, 1, 0), none(), none(), []);
	return {
		materialParams: {
			material: vec4f(4.0, 0.0, 0.0, 0.5),
			materialColor: vec4f(1.0, 1.0, 1.0, 1.0),
		},
		lightParams: lights.lightParams,
		lightRecords: lights.lightRecords,
		clusterRecords: lights.clusterRecords,
		clusterIndices: lights.clusterIndices,
		frameParams: { frame: vec4f(0, 1, 0, 0) },
		shadowParams: oneCascade(identity(), none(), identity(), none(), 1.0),
		shadowMap: oneLayer(white),
		spotShadowMap: oneLayer(white),
		cubeShadowMap: oneLayer(white),
		shadowDepthMap: { width: 0, height: 0, layers: 0, texels: [] },
		cookieTexture: { width: 0, height: 0, texels: [] },
		baseTexture: white, baseSampler: { nearest: true },
		backTexture: white, dissolveTexture: white, dissolveSampler: { nearest: true },
		emissiveTexture: white, normalTexture: white,
		metalRoughTexture: white, occlusionTexture: white,
		envDiffuse: { size: 0, texels: [] }, envSpecular: { size: 0, texels: [] },
		reflectionTexture: { size: 0, texels: [] },
		specularTexture: { width: 0, height: 0, texels: [] },
		mapTexture6: { width: 0, height: 0, texels: [] },
	};
}

function noKey(): LitKey {
	return {
		cutout: false, shadowed: false, normalMrt: false, skinned: false, premultiplied: false,
		uvTransform: false, backTexture: false, dissolve: false, emissive: false, normalMap: false,
	};
}

// A grey 3x3 frame on a flat floor at depth 0.5, no feature on, fog at no strength.
function plainPost(): PostBindings {
	return {
		postParams: {
			edge: none(), fog: vec4f(0.5, 0.8, 0.0, 0.0), fogColor: none(), features: none(),
			depthUnpack: none(), colorAdjust: none(),
		},
		colorTexture: grid(3, 3, vec4f(0.5, 0.5, 0.5, 1.0)),
		normalTexture: grid(3, 3, vec4f(0.5, 1.0, 0.5, 0.5)),
		depthTexture: grid(3, 3, none()),
		paletteTexture: grid(4, 2, none()),
		coverageTexture: grid(3, 3, vec4f(1.0)),
	};
}

test "the toon ramp steps a point light's energy into bands" {
	const at = vec4f(0, 0, 1, 1);
	const tint = vec4f(1, 1, 1, 4);
	const facing = toonPointLightAt(vec3f(0.0), vec3f(0, 0, 1), at, tint, 1.0, 4.0);
	assert within(facing.x, 0.5) && within(facing.z, 0.5);
	const away = toonPointLightAt(vec3f(0.0), vec3f(0, 0, -1), at, tint, 1.0, 4.0);
	assert away.x == 0.0;
	const unweighted = toonPointLightAt(vec3f(0.0), vec3f(0, 0, -1), at, tint, 0.0, 4.0);
	assert within(unweighted.y, 0.5);
}

test "zero toon levels keep the point light unstepped" {
	const at = vec4f(0, 0, 1, 1);
	const tint = vec4f(1, 1, 1, 4);
	const lit = toonPointLightAt(vec3f(0.0), vec3f(0, 0, 1), at,
		tint, 1.0, 0.0);
	assert within(lit.x, 0.5625) && within(lit.z, 0.5625);
	const unweighted = toonPointLightAt(vec3f(0.0), vec3f(0, 0, -1),
		at, tint, 0.0, 0.0);
	assert within(unweighted.y, 0.5625);
}

test "pixel-art lit stages carry the clip depth into the normal target" {
	let bindings: VertexBindings = {
		keptRows: [], jointRows: [], morphWeights: [], morphOffsets: [], morphDescriptors: [],
		vertexParams: {
			viewProj: mat4x4f(vec4f(1, 0, 0, 0), vec4f(0, 1, 0, 0),
				vec4f(0, 0, 0.5, 0), vec4f(0, 0, 0, 1)),
			cameraRight: vec4f(1, 0, 0, 0), cameraUp: vec4f(0, 1, 0, 0), cameraPosition: none(),
		},
	};
	const point = pixelArtLitVs(
		{
			position: vec3f(1, 2, 3), normal: vec3f(0, 0, 1), color: vec4f(1, 1, 1, 1),
			instanceRow0: vec4f(1.0, 0.0, 0.0, 0.0), instanceRow1: vec4f(0.0, 1.0, 0.0, 0.0),
			instanceRow2: vec4f(0.0, 0.0, 1.0, 0.0), instanceColor: vec4f(1.0),
		},
		bindings, noKey(),
	);
	assert point.depth01 == 1.5 && point.clip.z == 1.5 && point.worldNormal.z == 1;
	const shaded = pixelArtLitFs({
		worldPosition: vec3f(0.0), worldNormal: vec3f(0, 0, 2), baseColor: vec4f(0.5, 0.25, 1, 1),
		depth01: 0.25, frontFacing: true,
	}, plainLit(), noKey());
	assert within(shaded.color.x, 0.5) && within(shaded.color.y, 0.25) && shaded.color.w == 1;
	assert shaded.normal.x == 0.5 && shaded.normal.z == 1 && shaded.normal.w == 0.25;
}

test "a solid surface writes alpha 1 to the pixel-art colour target, the post pass's outline mask" {
	const white = grid(1, 1, vec4f(1, 1, 1, 1));
	const faint = grid(1, 1, vec4f(1, 1, 1, 0.25));
	const colour = vec4f(0.5, 0.25, 1, 0.5);
	const up = vec3f(0, 0, 1);
	for (const solid of [false, true]) {
		const params = vec4f(4.0, 0.0, solid ? MATERIAL_SOLID : 0.0, 0.0);
		let lit = plainLit();
		lit.materialParams.material = params;
		lit.baseTexture = faint;
		const unlit: UnlitBindings = {
			unlitMaterialParams: { material: params, materialColor: vec4f(1, 1, 1, 1) },
			frameParams: { frame: vec4f(0, 1, 0, 0) },
			shadowMap: { width: 0, height: 0, layers: 0, texels: [] },
			shadowDepthMap: { width: 0, height: 0, layers: 0, texels: [] },
			baseTexture: faint, baseSampler: { nearest: true }, backTexture: white,
			dissolveTexture: white, dissolveSampler: { nearest: true },
			reflectionTexture: { size: 0, texels: [] },
		};
		const plain = pixelArtLitFs({
			worldPosition: vec3f(0.0), worldNormal: up, baseColor: colour, depth01: 0.25, frontFacing: true,
		}, lit, noKey());
		const textured = pixelArtLitTexturedFs({
			worldTangent: none(), worldPosition: vec3f(0.0), worldNormal: up, surfaceUv: vec2f(0.5, 0.5),
			baseColor: colour, depth01: 0.25, frontFacing: true,
		}, lit, noKey());
		const bare = pixelArtUnlitTexturedFs({
			worldNormal: up, worldPosition: vec3f(0.0), surfaceUv: vec2f(0.5, 0.5), baseColor: colour,
			depth01: 0.25, frontFacing: true,
		}, unlit, noKey());
		assert within(plain.color.w, solid ? 1.0 : 0.5);
		assert within(textured.color.w, solid ? 1.0 : 0.125);
		assert within(bare.color.w, solid ? 1.0 : 0.125);
	}
}

test "pixel-art billboard lights by distance and writes cutout alpha 0" {
	const input: PixelArtBillboardFragmentInput = {
		uv: vec2f(0.5, 0.5), rootPosition: vec3f(0.0), instanceColor: vec4f(0.5, 0.25, 1, 0.75),
		depth01: 0.5,
	};
	const lights: SceneLights = sceneLights(vec4f(0, 0, 0, 1), none(), none(),
		[pointRecord(vec4f(0, 0, 1, 1), vec4f(1, 1, 1, 4))]);
	let b: BillboardBindings = {
		billboardParams: { billboardColor: vec4f(1, 1, 1, 1), billboard: none() },
		lightParams: lights.lightParams,
		lightRecords: lights.lightRecords,
		clusterRecords: lights.clusterRecords,
		clusterIndices: lights.clusterIndices,
		frameParams: { frame: vec4f(0, 1, 0, 0) },
		billboardTexture: grid(1, 1, vec4f(1, 1, 1, 1)),
		billboardSampler: { nearest: true },
		sceneDepth: grid(1, 1, vec4f(1, 1, 1, 1)),
	};
	const plain = pixelArtBillboardFs(input, b, { cutout: false, premultiplied: false });
	assert plain.color.x == 0.5 && plain.color.w == 0.75;
	assert plain.normal.y == 1 && plain.normal.w == 0.5;
	const cutout = pixelArtBillboardFs(input, b, { cutout: true, premultiplied: false });
	assert cutout.color.x == 0.5 && cutout.color.w == 0.0;
	assert cutout.coverage.x == 1 && plain.coverage.x == 1;
	const premultiplied = pixelArtBillboardFs(input, b, { cutout: false, premultiplied: true });
	assert within(premultiplied.color.x, 0.375) && premultiplied.color.w == 0.75;
	b.billboardParams.billboard = vec4f(4, 1, 0, 0);
	const lit = pixelArtBillboardFs(input, b, { cutout: false, premultiplied: false });
	assert within(lit.color.x, channelToSrgb(channelToLinear(0.5) + 0.5));
}

test "pixel-art particle writes cutout alpha 0 and a flat normal" {
	const shaded = pixelArtParticleFs({ particleColor: vec4f(0.5, 0.25, 1, 0.75), depth01: 0.125 },
		{ frameParams: { frame: vec4f(0, 1, 0, 0) } }, { cutout: true });
	assert shaded.color.x == 0.5 && shaded.color.w == 0.0;
	assert shaded.normal.x == 0.5 && shaded.normal.y == 1 && shaded.normal.w == 0.125;
	assert shaded.coverage.x == 1;
}

test "post darkens a depth edge, fogs by the unpacked depth and reads the palette" {
	const centre = { position: vec4f(1.5, 1.5, 0.5, 1.0) };
	let b = plainPost();
	const plain = postFs(centre, b).color;
	assert plain.x == 0.5 && plain.w == 1.0;
	put(b.normalTexture, 1, 1, vec4f(0.5, 1.0, 0.5, 0.2));
	b.postParams.features = vec4f(1, 0, 0, 0);
	b.postParams.edge = vec4f(0.1, 0.5, 0.5, 1.0);
	const outlined = postFs(centre, b).color;
	assert within(outlined.x, 0.25) && within(outlined.z, 0.25);
	b = plainPost();
	b.postParams.features = vec4f(0, 0, 1, 0);
	b.depthTexture = grid(3, 3, vec4f(0.25, 0, 0, 0));
	b.postParams.depthUnpack = vec4f(2, 0, 0, 0);
	b.postParams.fog = vec4f(0, 1, 1, 0);
	b.postParams.fogColor = vec4f(1, 0, 0, 0);
	const fogged = postFs(centre, b).color;
	assert within(fogged.x, 0.75) && within(fogged.y, 0.25);
	b = plainPost();
	b.postParams.features = vec4f(0, 1, 0, 2);
	put(b.paletteTexture, 3, 1, vec4f(0, 1, 0, 1));
	const quantized = postFs(centre, b).color;
	assert quantized.x == 0 && quantized.y == 1 && quantized.w == 1;
}

test "transparent post distinguishes cutout coverage from the outline flag" {
	const centre = { position: vec4f(1.5, 1.5, 0.5, 1.0) };
	let b = plainPost();
	b.postParams.colorAdjust = vec4f(0, 1, 0, 0);
	b.depthTexture = grid(3, 3, vec4f(1, 0, 0, 0));
	b.coverageTexture = grid(3, 3, none());
	put(b.normalTexture, 1, 1, vec4f(0.5, 1, 0.5, 1));
	put(b.colorTexture, 1, 1, none());
	b.postParams.fog = vec4f(0, 1, 1, 0);
	b.postParams.fogColor = vec4f(1, 0, 0, 0);
	const output = postFs(centre, b);
	const empty = output.over;
	assert empty.x == 0 && empty.y == 0 && empty.w == 0;
	assert output.color.x == 1 && output.color.w == 1;
	b.postParams.fog = vec4f(0, 1, 0, 0);
	put(b.colorTexture, 1, 1, vec4f(0.2, 0.6, 0.3, 0));
	put(b.coverageTexture, 1, 1, vec4f(1.0));
	for (const depth of [0.5 as float32, 0.9999 as float32, 1.0 as float32]) {
		put(b.depthTexture, 1, 1, vec4f(depth, 0, 0, 0));
		const grass = postFs(centre, b).over;
		assert within(grass.x, 0.2) && within(grass.y, 0.6);
		assert grass.w == 1;
	}
}

test "transparent post quantizes straight color and returns premultiplied alpha" {
	const centre = { position: vec4f(1.5, 1.5, 0.5, 1.0) };
	let b = plainPost();
	b.postParams.colorAdjust = vec4f(0, 1, 0, 0);
	b.depthTexture = grid(3, 3, vec4f(1, 0, 0, 0));
	b.coverageTexture = grid(3, 3, none());
	put(b.colorTexture, 1, 1, vec4f(0.125, 0.125, 0.125, 0.25));
	b.postParams.features = vec4f(0, 1, 0, 2);
	put(b.paletteTexture, 3, 1, vec4f(0, 1, 0, 1));
	const quantized = postFs(centre, b).over;
	assert quantized.x == 0 && quantized.y == 0.25;
	assert quantized.w == 0.25;
}

test "blit reads the scene texel under the scaled fragment, clamped, alpha 1" {
	let scene = grid(4, 4, none());
	for (let y = 0; y < 4; y++) {
		for (let x = 0; x < 4; x++) {
			put(scene, x, y, vec4f((x as float32) / 4.0, (y as float32) / 4.0, 0.0, 0.5));
		}
	}
	let b: BlitBindings = {
		blitParams: { pixel: vec4f(2, 2, 0, 0), coverage: none() },
		sceneTexture: scene,
		coverageTexture: grid(4, 4, none()),
	};
	const texel = blitFs({ position: vec4f(5.5, 3.5, 0.5, 1.0) }, b);
	assert texel.x == 0.5 && texel.y == 0.25 && texel.w == 1.0;
	b.blitParams.pixel = vec4f(2, 2, 1, 0);
	assert blitFs({ position: vec4f(5.5, 3.5, 0.5, 1.0) }, b).x == 0.75;
	assert blitFs({ position: vec4f(100.5, 0.5, 0.5, 1.0) }, b).x == 0.75;
}

test "transparent blit uses coverage without treating cutout alpha as empty" {
	let b: BlitBindings = {
		blitParams: { pixel: vec4f(2, 2, 0, 0), coverage: vec4f(1, 0, 0, 0) },
		sceneTexture: grid(2, 2, none()),
		coverageTexture: grid(2, 2, none()),
	};
	const input = { position: vec4f(2.5, 0.5, 0.5, 1) };
	const empty = blitFs(input, b);
	assert empty.x == 0 && empty.w == 0;
	put(b.sceneTexture, 1, 0, vec4f(0.2, 0.6, 0.3, 0));
	put(b.coverageTexture, 1, 0, vec4f(1.0));
	const grass = blitFs(input, b);
	assert within(grass.y, 0.6) && grass.w == 1;
	put(b.sceneTexture, 1, 0, vec4f(0.1, 0.2, 0.3, 0.5));
	put(b.coverageTexture, 1, 0, none());
	const translucent = blitFs(input, b);
	assert within(translucent.y, 0.2) && translucent.w == 0.5;
	b.blitParams.coverage = vec4f(1, 1, 0, 0);
	const post = blitFs(input, b);
	assert within(post.x, 0.1) && post.w == 0.5;
}

test "every pixel-art scene stage writes the normal target unconditionally" {
	const lit: string = glslLinked(pixelArtLitFs, pixelArtLitVs);
	assert lit.includes("layout(location=1) out vec4 normal;");
	assert !lit.includes("NORMAL_MRT") && lit.includes("in float depth01;");
}
