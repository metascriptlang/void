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
	floor,
	location,
	mix,
	sampleType,
	smoothstep,
	textureDimensions,
	textureLoad,
	textureSample,
	vec2f,
	vec2i,
	vec3f,
	vec3i,
	vec4f,
} from "../shader/std";
import {
	BillboardAttributes,
	BillboardBindings,
	BillboardKey,
	PARTICLE_CORNERS,
	ParticleAttributes,
	ParticleBindings,
	ParticleKey,
	ParticleVisualPixelArtVaryings,
	VertexBindings,
	billboardPoint,
	billboardTexelOf,
	linearToSrgb,
	saturated,
	srgbToLinear,
	straightTexel,
	toneMapped,
} from "./shader3d";
import { OUTLINE_OFFSETS, PostInput } from "./post3d";
import { PixelArtOutput } from "./pixelArt3d/output";
import { toonPointLightAt } from "./pixelArt3d/toon";

export { PixelArtOutput } from "./pixelArt3d/output";
export { toonPointLightAt, toonShade } from "./pixelArt3d/toon";
export {
	PixelArtLitVaryings,
	PixelArtLitFragmentInput,
	pixelArtLitVs,
	pixelArtLitFs,
} from "./pixelArt3d/lit";
export {
	PixelArtLitTexturedVaryings,
	PixelArtLitTexturedFragmentInput,
	pixelArtLitTexturedVs,
	pixelArtLitTexturedFs,
} from "./pixelArt3d/litTextured";
export {
	PixelArtUnlitTexturedVaryings,
	PixelArtUnlitTexturedFragmentInput,
	pixelArtUnlitTexturedVs,
	pixelArtUnlitTexturedFs,
} from "./pixelArt3d/unlitTextured";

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
