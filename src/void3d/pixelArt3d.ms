// The pixel-art preset's programs as MetaScript shader functions. tools/irPrograms.ms
// prints them into programModules.ms for scripts/regen-shaders.sh. Every scene stage also
// writes the normal target, its alpha the clip depth the post pass outlines and fogs by.

import {
	Texture2d,
	Vec2f,
	Vec2i,
	Vec3f,
	Vec4f,
	abs,
	binding,
	builtin,
	clamp,
	discard,
	dot,
	feature,
	floor,
	length,
	location,
	max,
	mix,
	normalize,
	sampleType,
	smoothstep,
	textureDimensions,
	textureLoad,
	textureSample,
	upperLeft3x3,
	vec2f,
	vec2i,
	vec3f,
	vec3i,
	vec4f,
	hook,
} from "../shader/std";
import {
	BillboardAttributes,
	BillboardBindings,
	BillboardKey,
	LitAttributes,
	LitBindings,
	LitKey,
	PARTICLE_CORNERS,
	ParticleAttributes,
	ParticleBindings,
	ParticleKey,
	ParticleVisualPixelArtVaryings,
	VertexWorld,
	TexturedAttributes,
	UnlitBindings,
	VertexBindings,
	backUv,
	backUvMatrixOf,
	backUvOffsetOf,
	billboardPoint,
	colorAddOf,
	colorKeyOf,
	colorKeyed,
	colorMatrixOf,
	colorTransformed,
	cubeMapped,
	sinusDeformOf,
	sinusUv,
	dirShadowAt,
	ambientLight,
	recordDiffuse,
	sunDiffuse,
	SurfaceIncoming,
	fillLight,
	surfaceOf,
	dissolveEdgeOf,
	distanceFade,
	distanceFadeOf,
	flipbookBlend,
	flipbookGridOf,
	flipbookPlayOf,
	flipbookUvs,
	dissolveEdgeOver,
	dissolveOf,
	emissiveOf,
	emittedOver,
	faceOf,
	facingNormal,
	writtenAlpha,
	linearToSrgb,
	mappedNormal,
	materialColorOf,
	materialOf,
	movedUv,
	saturated,
	tintedSurface,
	skinNormal,
	skinWorld,
	handednessOf,
	instanceWorld,
	morphVertex,
	placedIn,
	litClusterOf,
	litLightOf,
	litTexelOf,
	billboardTexelOf,
	srgbToLinear,
	straightTexel,
	toneMapped,
	unlitShade,
	uvMatrixOf,
	uvMotionOf,
	forwardSpecularAt,
	recordSpecularAt,
} from "./shader3d";
import { OUTLINE_OFFSETS, PostInput } from "./post3d";

export struct PixelArtLitVaryings {
	worldPosition: Vec3f;
	worldNormal: Vec3f;
	baseColor: Vec4f;
	depth01: float32;
	@builtin(position) clip: Vec4f;
}

export struct PixelArtLitFragmentInput {
	worldPosition: Vec3f;
	worldNormal: Vec3f;
	baseColor: Vec4f;
	depth01: float32;
	@builtin(frontFacing) frontFacing: boolean;
	@builtin(position) fragCoord: Vec4f;
}

export struct PixelArtLitTexturedVaryings {
	@feature(NORMAL_MAP) worldTangent: Vec4f;
	worldPosition: Vec3f;
	worldNormal: Vec3f;
	surfaceUv: Vec2f;
	baseColor: Vec4f;
	depth01: float32;
	@builtin(position) clip: Vec4f;
}

export struct PixelArtLitTexturedFragmentInput {
	@feature(NORMAL_MAP) worldTangent: Vec4f;
	worldPosition: Vec3f;
	worldNormal: Vec3f;
	surfaceUv: Vec2f;
	baseColor: Vec4f;
	depth01: float32;
	@builtin(frontFacing) frontFacing: boolean;
	@builtin(position) fragCoord: Vec4f;
}

export struct PixelArtUnlitTexturedVaryings {
	worldNormal: Vec3f;
	@feature(UV_TRANSFORM, SHADOWED, CUBE_MAP) worldPosition: Vec3f;
	surfaceUv: Vec2f;
	baseColor: Vec4f;
	depth01: float32;
	@builtin(position) clip: Vec4f;
}

export struct PixelArtUnlitTexturedFragmentInput {
	worldNormal: Vec3f;
	@feature(UV_TRANSFORM, SHADOWED, CUBE_MAP) worldPosition: Vec3f;
	surfaceUv: Vec2f;
	baseColor: Vec4f;
	depth01: float32;
	@builtin(frontFacing) frontFacing: boolean;
}

export struct PixelArtBillboardFragmentInput {
	uv: Vec2f;
	rootPosition: Vec3f;
	instanceColor: Vec4f;
	depth01: float32;
}

export struct PixelArtParticleVaryings {
	particleColor: Vec4f;
	depth01: float32;
	@builtin(position) clip: Vec4f;
}

export struct PixelArtParticleFragmentInput {
	particleColor: Vec4f;
	depth01: float32;
}

export struct PixelArtOutput {
	@location(0) color: Vec4f;
	@location(1) normal: Vec4f;
	@location(2) coverage: Vec4f;
}

export struct PostParams {
	edge: Vec4f;
	fog: Vec4f;
	fogColor: Vec4f;
	features: Vec4f;
	colorAdjust: Vec4f;
}

export struct PostBindings {
	@binding(0) postParams: PostParams;
	@binding(0) colorTexture: Texture2d;
	@binding(1) normalTexture: Texture2d;
	@binding(2) @sampleType(unfilterable_float) depthTexture: Texture2d;
	@binding(3) paletteTexture: Texture2d;
	@binding(5) coverageTexture: Texture2d;
}

export struct BlitParams {
	pixel: Vec4f;
	coverage: Vec4f;
}

export struct BlitBindings {
	@binding(0) blitParams: BlitParams;
	@binding(0) sceneTexture: Texture2d;
	@binding(1) coverageTexture: Texture2d;
}

// The toon ramp: the point light's energy stepped into `levels` bands. normalWeight 0 lights a
// billboard by distance alone.
export function toonPointLightAt(
	position: Vec3f,
	normal: Vec3f,
	at: Vec4f,
	tint: Vec4f,
	normalWeight: float32,
	levels: float32,
): Vec3f {
	const toLight = at.xyz - position;
	const distance = length(toLight);
	const falloff = clamp(1.0 - distance / abs(tint.a), 0.0, 1.0);
	const facing = mix(1.0, max(dot(normal, toLight / max(distance, 0.0001)), 0.0), normalWeight);
	const energy = falloff * falloff * facing * at.w;
	let level = energy;
	if (levels > 0.0) {
		level = floor(energy * levels + 0.35) / levels;
	}
	return srgbToLinear(tint.rgb) * level;
}

// The core's litShade with the point lights on the toon ramp, material.x bands.
export function toonShade(
	surface: SurfaceIncoming,
	surfaceNormal: Vec3f,
	frag: Vec2f,
	b: LitBindings,
	key: LitKey,
): Vec4f {
	const params = materialOf(b, key);
	const n = surface.normal;
	const position = surface.position;
	const albedo = surface.albedo;
	const dir = b.lightParams.dirLight;
	let shadow: float32 = 1.0;
	if (key.shadowed) {
		shadow = dirShadowAt(position, surfaceNormal, b, key);
	}
	const sun = dir.w * shadow;
	let light = ambientLight(n, position, albedo, srgbToLinear(b.lightParams.ambient.rgb)) +
		sunDiffuse(n, position, albedo, dir.xyz, srgbToLinear(b.lightParams.dirColor.rgb), dir.w,
			shadow);
	if (key.forwardSpecular) {
		light = light + srgbToLinear(b.lightParams.dirColor.rgb) *
			forwardSpecularAt(n, normalize(dir.xyz), position, b) * sun;
	}
	light = light + fillLight(n, position, albedo, b, key);
	const cluster = litClusterOf(frag, position, b);
	for (let k = 0; k < cluster.y + cluster.z; k++) {
		const i = litLightOf(b, cluster, k);
		const at = litTexelOf(b, i, 0);
		const tint = litTexelOf(b, i, 1);
		light = light + recordDiffuse(n, position, albedo, at, tint, 1.0,
			toonPointLightAt(position, n, at, tint, 1.0, params.x));
		if (key.forwardSpecular) {
			light = light + recordSpecularAt(position, n, at, tint, litTexelOf(b, i, 2),
				litTexelOf(b, i, 3), litTexelOf(b, i, 4), litTexelOf(b, i, 5), b);
		}
	}
	return vec4f(linearToSrgb(albedo * light + surface.emission), surface.alpha);
}

export function pixelArtLitVs(
	input: LitAttributes,
	b: VertexBindings,
	key: LitKey,
): PixelArtLitVaryings {
	let matrix = instanceWorld(input.instanceRow0, input.instanceRow1, input.instanceRow2);
	let color = input.color * input.instanceColor;
	if (key.skinned) {
		matrix = skinWorld(b, key, input.instanceRow0, input.skinJoints, input.skinWeights);
		color = input.color;
	}
	let placed: VertexWorld = {
		local: input.position,
		position: (matrix * vec4f(input.position, 1.0)).xyz,
		normal: skinNormal(matrix, input.normal),
	};
	if (key.morphed) {
		placed = placedIn(matrix, morphVertex(b, input.instanceColor.x, input.vertexIndex,
			{ position: input.position, normal: input.normal, tangent: vec3f(0.0) }));
		color = input.color;
	}
	const moved = hook(placed);
	const clip = b.vertexParams.viewProj * vec4f(moved.position, 1.0);
	return {
		worldPosition: moved.position,
		worldNormal: moved.normal,
		baseColor: color,
		// PENDING3D: pixel-art-depth-orthographic
		depth01: clip.z,
		clip: clip,
	};
}

export function pixelArtLitFs(
	input: PixelArtLitFragmentInput,
	b: LitBindings,
	key: LitKey,
): PixelArtOutput {
	const params = materialOf(b, key);
	const n = facingNormal(normalize(input.worldNormal), params.z, input.frontFacing);
	let surfaceColor = tintedSurface(b, key, input.baseColor);
	if (key.cubeMap) {
		surfaceColor = cubeMapped(b, key, surfaceColor, n, input.worldPosition);
	}
	if (key.colorTransform) {
		surfaceColor = colorTransformed(surfaceColor, colorMatrixOf(b, key), colorAddOf(b, key));
	}
	const shaped = surfaceOf(n, input.worldPosition, surfaceColor, b, key);
	const shaded = toonShade(shaped, n, input.fragCoord.xy, b, key);
	if (key.cutout) {
		if (shaded.a < params.w) {
			discard();
		}
	}
	return {
		color: vec4f(toneMapped(shaded.rgb, b.frameParams.frame), writtenAlpha(params.z, shaded.a)),
		normal: vec4f(shaped.normal * 0.5 + 0.5, input.depth01),
		coverage: vec4f(1.0),
	};
}

export function pixelArtLitTexturedVs(
	input: TexturedAttributes,
	b: VertexBindings,
	key: LitKey,
): PixelArtLitTexturedVaryings {
	let matrix = instanceWorld(input.instanceRow0, input.instanceRow1, input.instanceRow2);
	let color = input.color * input.instanceColor;
	if (key.skinned) {
		matrix = skinWorld(b, key, input.instanceRow0, input.skinJoints, input.skinWeights);
		color = input.color;
	}
	let tangent = vec3f(0.0);
	if (key.normalMap) { tangent = input.tangent.xyz; }
	let placed: VertexWorld = {
		local: input.position,
		position: (matrix * vec4f(input.position, 1.0)).xyz,
		normal: skinNormal(matrix, input.normal),
	};
	if (key.morphed) {
		const shape = morphVertex(b, input.instanceColor.x, input.vertexIndex,
			{ position: input.position, normal: input.normal, tangent: tangent });
		placed = placedIn(matrix, shape);
		tangent = shape.tangent;
		color = input.color;
	}
	const moved = hook(placed);
	const clip = b.vertexParams.viewProj * vec4f(moved.position, 1.0);
	return {
		worldPosition: moved.position,
		worldNormal: moved.normal,
		worldTangent: vec4f(
			upperLeft3x3(matrix) * tangent, input.tangent.w * handednessOf(matrix),
		),
		surfaceUv: input.uv,
		baseColor: color,
		depth01: clip.z,
		clip: clip,
	};
}

export function pixelArtLitTexturedFs(
	input: PixelArtLitTexturedFragmentInput,
	b: LitBindings,
	key: LitKey,
): PixelArtOutput {
	const params = materialOf(b, key);
	let uv = input.surfaceUv;
	if (key.uvTransform) {
		const time = b.frameParams.frame.x;
		uv = movedUv(input.surfaceUv, uvMatrixOf(b, key), uvMotionOf(b, key), time);
		uv = sinusUv(uv, sinusDeformOf(b, key), time);
	}
	let baseUv = uv;
	let nextUv = uv;
	let blend: float32 = 0.0;
	if (key.uvTransform) {
		const grid = flipbookGridOf(b, key);
		const play = flipbookPlayOf(b, key);
		if (grid.z > 0.0) {
			const time = b.frameParams.frame.x;
			const frames = flipbookUvs(uv, grid, play, time);
			baseUv = frames.xy;
			nextUv = frames.zw;
			blend = flipbookBlend(grid, play, time);
		}
	}
	let texel = textureSample(b.baseTexture, b.baseSampler, baseUv);
	if (blend > 0.0) {
		texel = mix(texel, textureSample(b.baseTexture, b.baseSampler, nextUv), blend);
	}
	if (key.backTexture) {
		const backAt = backUv(input.surfaceUv, backUvMatrixOf(b, key), backUvOffsetOf(b, key));
		const backTexel = textureSample(b.backTexture, b.baseSampler, backAt);
		texel = input.frontFacing ? texel : backTexel;
	}
	if (key.uvTransform) {
		if (colorKeyed(texel, colorKeyOf(b, key))) {
			discard();
		}
	}
	let noise: float32 = 0.0;
	if (key.dissolve) {
		noise = textureSample(b.dissolveTexture, b.dissolveSampler, input.surfaceUv).x;
		if (noise < dissolveOf(b, key).x) {
			discard();
		}
	}
	if (key.premultiplied) {
		texel = straightTexel(texel);
	}
	const surfaceNormal = facingNormal(normalize(input.worldNormal), params.z, input.frontFacing);
	let n = surfaceNormal;
	if (key.normalMap) {
		const normalTexel = textureSample(b.normalTexture, b.baseSampler, uv).rgb;
		const face = faceOf(params.z, input.frontFacing);
		n = mappedNormal(normalize(input.worldNormal), input.worldTangent, face, normalTexel);
	}
	let surfaceColor = tintedSurface(
		b, key, vec4f(input.baseColor.rgb * texel.rgb, input.baseColor.a * texel.a),
	);
	if (key.cubeMap) {
		surfaceColor = cubeMapped(b, key, surfaceColor, n, input.worldPosition);
	}
	if (key.colorTransform) {
		surfaceColor = colorTransformed(surfaceColor, colorMatrixOf(b, key), colorAddOf(b, key));
	}
	const shaped = surfaceOf(n, input.worldPosition, surfaceColor, b, key);
	let shaded = toonShade(shaped, surfaceNormal, input.fragCoord.xy, b, key);
	if (key.emissive) {
		const glow = textureSample(b.emissiveTexture, b.baseSampler, uv).rgb;
		shaded = emittedOver(shaded, glow, emissiveOf(b, key));
	}
	if (key.dissolve) {
		shaded = dissolveEdgeOver(shaded, noise, dissolveOf(b, key), dissolveEdgeOf(b, key));
	}
	if (key.cutout) {
		if (shaded.a < params.w) {
			discard();
		}
	}
	if (key.uvTransform) {
		const eye = b.frameParams.cameraPosition.xyz;
		const fade = distanceFade(length(input.worldPosition - eye), distanceFadeOf(b, key));
		shaded = vec4f(shaded.rgb, shaded.a * fade);
	}
	let color = vec4f(toneMapped(shaded.rgb, b.frameParams.frame), writtenAlpha(params.z, shaded.a));
	if (key.premultiplied) {
		color = vec4f(color.rgb * color.a, color.a);
	}
	return { color: color, normal: vec4f(shaped.normal * 0.5 + 0.5, input.depth01),
		coverage: vec4f(1.0) };
}

export function pixelArtUnlitTexturedVs(
	input: TexturedAttributes,
	b: VertexBindings,
	key: LitKey,
): PixelArtUnlitTexturedVaryings {
	if (key.morphed) {
		let matrix = instanceWorld(input.instanceRow0, input.instanceRow1, input.instanceRow2);
		if (key.skinned) {
			matrix = skinWorld(b, key, input.instanceRow0, input.skinJoints, input.skinWeights);
		}
		const placed = placedIn(matrix, morphVertex(b, input.instanceColor.x, input.vertexIndex,
			{ position: input.position, normal: input.normal, tangent: vec3f(0.0) }));
		const clip = b.vertexParams.viewProj * vec4f(placed.position, 1.0);
		return {
			worldNormal: placed.normal,
			worldPosition: placed.position,
			surfaceUv: input.uv,
			baseColor: input.color,
			depth01: clip.z,
			clip: clip,
		};
	} else if (key.skinned) {
		const matrix = skinWorld(b, key, input.instanceRow0, input.skinJoints, input.skinWeights);
		const world = matrix * vec4f(input.position, 1.0);
		const clip = b.vertexParams.viewProj * world;
		return {
			worldNormal: skinNormal(matrix, input.normal),
			worldPosition: world.xyz,
			surfaceUv: input.uv,
			baseColor: input.color,
			depth01: clip.z,
			clip: clip,
		};
	} else {
		const matrix = instanceWorld(input.instanceRow0, input.instanceRow1, input.instanceRow2);
		const world = matrix * vec4f(input.position, 1.0);
		const clip = b.vertexParams.viewProj * world;
		return {
			worldNormal: skinNormal(matrix, input.normal),
			worldPosition: world.xyz,
			surfaceUv: input.uv,
			baseColor: input.color * input.instanceColor,
			depth01: clip.z,
			clip: clip,
		};
	}
}

export function pixelArtUnlitTexturedFs(
	input: PixelArtUnlitTexturedFragmentInput,
	b: UnlitBindings,
	key: LitKey,
): PixelArtOutput {
	const params = materialOf(b, key);
	let uv = input.surfaceUv;
	if (key.uvTransform) {
		const matrix = b.movingUnlitMaterialParams.uvMatrix;
		const motion = b.movingUnlitMaterialParams.uvMotion;
		uv = movedUv(input.surfaceUv, matrix, motion, b.frameParams.frame.x);
		uv = sinusUv(uv, b.movingUnlitMaterialParams.sinusDeform, b.frameParams.frame.x);
	}
	let baseUv = uv;
	let nextUv = uv;
	let blend: float32 = 0.0;
	if (key.uvTransform) {
		const grid = b.movingUnlitMaterialParams.flipbookGrid;
		const play = b.movingUnlitMaterialParams.flipbookPlay;
		if (grid.z > 0.0) {
			const time = b.frameParams.frame.x;
			const frames = flipbookUvs(uv, grid, play, time);
			baseUv = frames.xy;
			nextUv = frames.zw;
			blend = flipbookBlend(grid, play, time);
		}
	}
	let texel = textureSample(b.baseTexture, b.baseSampler, baseUv);
	if (blend > 0.0) {
		texel = mix(texel, textureSample(b.baseTexture, b.baseSampler, nextUv), blend);
	}
	if (key.backTexture) {
		const backMatrix = b.movingUnlitMaterialParams.backUvMatrix;
		const backOffset = b.movingUnlitMaterialParams.backUvOffset;
		const backAt = backUv(input.surfaceUv, backMatrix, backOffset);
		const backTexel = textureSample(b.backTexture, b.baseSampler, backAt);
		texel = input.frontFacing ? texel : backTexel;
	}
	if (key.uvTransform) {
		if (colorKeyed(texel, b.movingUnlitMaterialParams.colorKey)) {
			discard();
		}
	}
	let noise: float32 = 0.0;
	if (key.dissolve) {
		noise = textureSample(b.dissolveTexture, b.dissolveSampler, input.surfaceUv).x;
		if (noise < b.movingUnlitMaterialParams.dissolve.x) {
			discard();
		}
	}
	if (key.premultiplied) {
		texel = straightTexel(texel);
	}
	const n = facingNormal(normalize(input.worldNormal), params.z, input.frontFacing);
	if (key.cubeMap) {
		texel = cubeMapped(b, key, texel, n, input.worldPosition);
	}
	let shadow: float32 = 1.0;
	if (key.shadowed) {
		shadow = dirShadowAt(input.worldPosition, n, b, key);
	}
	let shaded = unlitShade(texel, input.baseColor, materialColorOf(b, key), shadow);
	if (key.colorTransform) {
		shaded = colorTransformed(shaded, b.colorTransformUnlitMaterialParams.colorMatrix,
			b.colorTransformUnlitMaterialParams.colorAdd);
	}
	if (key.dissolve) {
		const edge = b.movingUnlitMaterialParams.dissolveEdge;
		shaded = dissolveEdgeOver(shaded, noise, b.movingUnlitMaterialParams.dissolve, edge);
	}
	if (key.cutout) {
		if (shaded.a < params.w) {
			discard();
		}
	}
	if (key.uvTransform) {
		const eye = b.frameParams.cameraPosition.xyz;
		const range = b.movingUnlitMaterialParams.distanceFade;
		const fade = distanceFade(length(input.worldPosition - eye), range);
		shaded = vec4f(shaded.rgb, shaded.a * fade);
	}
	let color = vec4f(toneMapped(shaded.rgb, b.frameParams.frame), writtenAlpha(params.z, shaded.a));
	if (key.premultiplied) {
		color = vec4f(color.rgb * color.a, color.a);
	}
	return { color: color, normal: vec4f(n * 0.5 + 0.5, input.depth01),
		coverage: vec4f(1.0) };
}

export function pixelArtBillboardVs(
	input: BillboardAttributes,
	b: VertexBindings,
): ParticleVisualPixelArtVaryings {
	const corner = PARTICLE_CORNERS[input.index % 6];
	const world = billboardPoint(input.position, input.size, input.anchor, corner,
		b.vertexParams.cameraRight.xyz, b.vertexParams.cameraUp.xyz);
	const clip = b.vertexParams.viewProj * vec4f(world, 1.0);
	return {
		uv: vec2f(corner.x > 0.0 ? input.tile.z : input.tile.x,
			corner.y > 0.0 ? input.tile.y : input.tile.w),
		rootPosition: input.position,
		instanceColor: input.color,
		depth01: clip.z,
		clip: clip,
	};
}

// Lit by the point lights at the root raised billboard.z, on billboard.x bands. A cutout pixel
// writes alpha 0, so the post pass outlines it as background. The point it is lit at is not the
// fragment, whose cluster need not list that point's lights, so every light of the frame is read
// (clusterScreen.z of them): a pixel-art scene's few lights, not a clustered scene's many.
export function pixelArtBillboardFs(
	input: PixelArtBillboardFragmentInput,
	b: BillboardBindings,
	key: BillboardKey,
): PixelArtOutput {
	let texel = textureSample(b.billboardTexture, b.billboardSampler, input.uv);
	if (key.premultiplied) {
		texel = straightTexel(texel);
	}
	const tint = b.billboardParams.billboardColor;
	const alpha = tint.a * texel.a * input.instanceColor.a;
	if (key.cutout) {
		if (alpha < 0.5) {
			discard();
		}
	}
	let rgb = tint.rgb * texel.rgb * input.instanceColor.rgb;
	const shape = b.billboardParams.billboard;
	if (shape.y != 0.0) {
		const lightPoint = input.rootPosition + vec3f(0.0, shape.z, 0.0);
		let points = vec3f(0.0);
		for (let i = 0; i < ((b.lightParams.clusterScreen.z + 0.5) as int32); i++) {
			const up = vec3f(0.0, 1.0, 0.0);
			points = points + toonPointLightAt(lightPoint, up, billboardTexelOf(b, i, 0),
				billboardTexelOf(b, i, 1), 0.0, shape.x);
		}
		rgb = linearToSrgb(srgbToLinear(rgb) + points);
	}
	rgb = toneMapped(rgb, b.frameParams.frame);
	let color = vec4f(rgb, alpha);
	if (key.cutout) {
		color = vec4f(rgb, 0.0);
	}
	if (key.premultiplied) {
		color = vec4f(rgb * alpha, alpha);
	}
	return { color: color, normal: vec4f(0.5, 1.0, 0.5, input.depth01),
		coverage: vec4f(1.0) };
}

export function pixelArtParticleVs(
	input: ParticleAttributes, b: VertexBindings,
): PixelArtParticleVaryings {
	const corner = PARTICLE_CORNERS[input.index % 6];
	const right = b.vertexParams.cameraRight.xyz;
	const up = b.vertexParams.cameraUp.xyz;
	const world = input.root.xyz + right * (corner.x * input.root.w) +
		up * (corner.y * input.root.w);
	const clip = b.vertexParams.viewProj * vec4f(world, 1.0);
	return { particleColor: input.color, depth01: clip.z, clip: clip };
}

export function pixelArtParticleFs(
	input: PixelArtParticleFragmentInput,
	b: ParticleBindings,
	key: ParticleKey,
): PixelArtOutput {
	let color = input.particleColor;
	if (key.cutout) {
		if (color.a < 0.5) {
			discard();
		}
		color = vec4f(color.rgb, 0.0);
	}
	return {
		color: vec4f(toneMapped(color.rgb, b.frameParams.frame), color.a),
		normal: vec4f(0.5, 1.0, 0.5, input.depth01),
		coverage: vec4f(1.0),
	};
}

function postNormalAt(b: PostBindings, p: Vec2i, size: Vec2i): Vec4f {
	return textureLoad(b.normalTexture, clamp(p, vec2i(0, 0), size - vec2i(1, 1)), 0);
}

// features.z picks the depth: the scene's depth attachment, or the 8-bit copy they pack into the normal target's alpha.
function postDepthAt(b: PostBindings, normal: Vec4f, p: Vec2i, size: Vec2i): float32 {
	let depth = normal.w;
	if (b.postParams.features.z > 0.5) {
		const q = clamp(p, vec2i(0, 0), size - vec2i(1, 1));
		depth = textureLoad(b.depthTexture, q, 0).x;
	}
	return depth;
}

// features.w levels per channel; the LUT is levels * levels wide, red + blue * levels across,
// green down (palette.ms).
function paletteColor(b: PostBindings, rgb: Vec3f): Vec3f {
	const levels = b.postParams.features.w as int32;
	const q = vec3i(clamp(rgb, vec3f(0.0), vec3f(1.0)) * ((levels - 1) as float32) + 0.5);
	return textureLoad(b.paletteTexture, vec2i(q.x + q.z * levels, q.y), 0).rgb;
}

function sceneCoverage(color: Vec4f, opaqueCoverage: float32): float32 {
	return opaqueCoverage > 0.5 ? 1.0 : clamp(color.a, 0.0, 1.0);
}

// Outline from depth and normal edges, fog by depth, then palette quantization through a LUT:
// one pass, because the palette only needs this pixel's outlined colour (docs/VOID3D.md, M3).
function postRgb(input: PostInput, b: PostBindings, straight: Vec3f): Vec3f {
	const size = textureDimensions(b.colorTexture, 0);
	const p = vec2i(input.position.xy);
	const color = textureLoad(b.colorTexture, p, 0);
	const center = postNormalAt(b, p, size);
	const centerDepth = postDepthAt(b, center, p, size);
	const edge = b.postParams.edge;
	let rgb = straight;
	if (b.postParams.features.x > 0.5) {
		const n = center.xyz * 2.0 - 1.0;
		let depthEdge: float32 = 0.0;
		let normalEdge: float32 = 0.0;
		for (let i = 0; i < 4; i++) {
			const neighbor = postNormalAt(b, p + OUTLINE_OFFSETS[i], size);
			const depthDelta = postDepthAt(b, neighbor, p + OUTLINE_OFFSETS[i], size) - centerDepth;
			if (depthDelta > edge.x) {
				depthEdge = 1.0;
			}
			const nq = neighbor.xyz * 2.0 - 1.0;
			if (abs(depthDelta) < edge.x && dot(n, nq) < edge.y && n.y > nq.y + 0.1) {
				normalEdge = 1.0;
			}
		}
		rgb = mix(rgb, rgb * edge.z, depthEdge * color.a);
		rgb = mix(rgb, rgb * edge.w + vec3f(0.02), normalEdge * color.a * (1.0 - depthEdge));
	}
	const fog = b.postParams.fog;
	const haze = smoothstep(fog.x, fog.y, centerDepth) * fog.z;
	rgb = mix(rgb, b.postParams.fogColor.rgb, haze);
	rgb = saturated(rgb, b.postParams.colorAdjust.x);
	if (b.postParams.features.y > 0.5) {
		rgb = paletteColor(b, rgb);
	}
	return rgb;
}

export struct PixelArtPostOutput {
	@location(0) color: Vec4f;
	@location(1) over: Vec4f;
}

export function postFs(input: PostInput, b: PostBindings): PixelArtPostOutput {
	const p = vec2i(input.position.xy);
	const color = textureLoad(b.colorTexture, p, 0);
	const legacy = postRgb(input, b, color.rgb);
	let coverage: float32 = 1.0;
	if (b.postParams.colorAdjust.y > 0.5) {
		coverage = sceneCoverage(color, textureLoad(b.coverageTexture, p, 0).x);
	}
	let straight = color.rgb;
	if (coverage > 0.0 && coverage < 1.0) {
		straight = straight / coverage;
	}
	const over = postRgb(input, b, straight);
	return {
		color: vec4f(legacy, 1.0),
		over: vec4f(over * coverage, coverage),
	};
}

export function blitFs(input: PostInput, b: BlitBindings): Vec4f {
	const size = textureDimensions(b.sceneTexture, 0);
	const p = vec2i(floor((input.position.xy + b.blitParams.pixel.zw) / b.blitParams.pixel.x));
	const q = clamp(p, vec2i(0, 0), size - vec2i(1, 1));
	const texel = textureLoad(b.sceneTexture, q, 0);
	if (b.blitParams.coverage.x < 0.5) {
		return vec4f(texel.rgb, 1.0);
	}
	if (b.blitParams.coverage.y > 0.5) {
		return texel;
	}
	const coverage = sceneCoverage(texel, textureLoad(b.coverageTexture, q, 0).x);
	return vec4f(texel.rgb, coverage);
}
