import {
	Sampler,
	Texture2d,
	Vec2f,
	Vec4f,
	discard,
	feature,
	length,
	textureSample,
	vec2f,
	vec4f,
} from "../../shader/std";
import { FrameParams } from "./sceneBlocks";
import {
	EmissiveMaterialParams,
	MovingEmissiveMaterialParams,
	MovingMaterialParams,
	PbrEmissiveMaterialParams,
} from "./materialBlocks";
import { LitFaded, LitShaded, SampleUv, SurfaceTexel, SurfaceUv, VertexUv } from "./phases";
import { flipbookBlend, flipbookCells, sinusUv } from "./surfaceUv";
import { colorKeyed, dissolveEdgeOver, distanceFade, emittedOver } from "./effects";

export struct FlipbookFrames {
	animatedUv: Vec2f;
	animatedUv2: Vec2f;
	blend: float32;
}

export struct EmissiveBindings {
	emissiveMaterialParams: EmissiveMaterialParams;
	movingEmissiveMaterialParams: MovingEmissiveMaterialParams;
	pbrEmissiveMaterialParams: PbrEmissiveMaterialParams;
	emissiveTexture: Texture2d;
	baseSampler: Sampler;
}

export struct EmissiveKey {
	@feature(PBR) pbr: boolean;
	@feature(UV_TRANSFORM) uvTransform: boolean;
	@feature(BACK_TEXTURE) backTexture: boolean;
	@feature(DISSOLVE) dissolve: boolean;
}

export struct DissolveBindings {
	movingMaterialParams: MovingMaterialParams;
	movingEmissiveMaterialParams: MovingEmissiveMaterialParams;
	dissolveTexture: Texture2d;
	dissolveSampler: Sampler;
}

export struct DissolveKey {
	@feature(EMISSIVE) emissive: boolean;
}

export struct UvTransformBindings {
	movingMaterialParams: MovingMaterialParams;
	movingEmissiveMaterialParams: MovingEmissiveMaterialParams;
	frameParams: FrameParams;
}

export struct UvTransformKey {
	@feature(EMISSIVE) emissive: boolean;
}

function emissionOf(b: EmissiveBindings, key: EmissiveKey): Vec4f {
	if (key.pbr) {
		return b.pbrEmissiveMaterialParams.emissive;
	} else {
		if (key.uvTransform || key.backTexture || key.dissolve) {
			return b.movingEmissiveMaterialParams.emissive;
		} else {
			return b.emissiveMaterialParams.emissive;
		}
	}
}

export function emissive(lit: LitShaded, b: EmissiveBindings, key: EmissiveKey): LitShaded {
	const glow = textureSample(b.emissiveTexture, b.baseSampler, lit.uv).rgb;
	const color = emittedOver(lit.color, glow, emissionOf(b, key));
	return { color: color, uv: lit.uv, noise: lit.noise };
}

function dissolveParamsOf(b: DissolveBindings, key: DissolveKey): Vec4f {
	if (key.emissive) {
		return b.movingEmissiveMaterialParams.dissolve;
	} else {
		return b.movingMaterialParams.dissolve;
	}
}

function dissolveEdgeColorOf(b: DissolveBindings, key: DissolveKey): Vec4f {
	if (key.emissive) {
		return b.movingEmissiveMaterialParams.dissolveEdge;
	} else {
		return b.movingMaterialParams.dissolveEdge;
	}
}

export function dissolveDiscard(
	surface: SurfaceTexel,
	b: DissolveBindings,
	key: DissolveKey,
): SurfaceTexel {
	const noise = textureSample(b.dissolveTexture, b.dissolveSampler, surface.surfaceUv).x;
	if (noise < dissolveParamsOf(b, key).x) {
		discard();
	}
	return { texel: surface.texel, surfaceUv: surface.surfaceUv, noise: noise };
}

export function dissolveEdge(lit: LitShaded, b: DissolveBindings, key: DissolveKey): LitShaded {
	const color = dissolveEdgeOver(lit.color, lit.noise, dissolveParamsOf(b, key),
		dissolveEdgeColorOf(b, key));
	return { color: color, uv: lit.uv, noise: lit.noise };
}

function uvSinusDeformOf(b: UvTransformBindings, key: UvTransformKey): Vec4f {
	if (key.emissive) {
		return b.movingEmissiveMaterialParams.sinusDeform;
	} else {
		return b.movingMaterialParams.sinusDeform;
	}
}

function uvFlipbookGridOf(b: UvTransformBindings, key: UvTransformKey): Vec4f {
	if (key.emissive) {
		return b.movingEmissiveMaterialParams.flipbookGrid;
	} else {
		return b.movingMaterialParams.flipbookGrid;
	}
}

function uvFlipbookPlayOf(b: UvTransformBindings, key: UvTransformKey): Vec4f {
	if (key.emissive) {
		return b.movingEmissiveMaterialParams.flipbookPlay;
	} else {
		return b.movingMaterialParams.flipbookPlay;
	}
}

function uvColorKeyOf(b: UvTransformBindings, key: UvTransformKey): Vec4f {
	if (key.emissive) {
		return b.movingEmissiveMaterialParams.colorKey;
	} else {
		return b.movingMaterialParams.colorKey;
	}
}

function uvDistanceFadeOf(b: UvTransformBindings, key: UvTransformKey): Vec4f {
	if (key.emissive) {
		return b.movingEmissiveMaterialParams.distanceFade;
	} else {
		return b.movingMaterialParams.distanceFade;
	}
}

export function uvSinus(
	surface: SurfaceUv,
	b: UvTransformBindings,
	key: UvTransformKey,
): SurfaceUv {
	return { uv: sinusUv(surface.uv, uvSinusDeformOf(b, key), b.frameParams.frame.x) };
}

export function flipbookFrames(
	vertex: VertexUv,
	b: UvTransformBindings,
	key: UvTransformKey,
): FlipbookFrames {
	const grid = uvFlipbookGridOf(b, key);
	const play = uvFlipbookPlayOf(b, key);
	let frames: FlipbookFrames = { animatedUv: vec2f(0.0), animatedUv2: vec2f(0.0), blend: 0.0 };
	if (grid.z > 0.0) {
		const time = b.frameParams.frame.x;
		const cells = flipbookCells(grid, play, time);
		frames = {
			animatedUv: cells.xy,
			animatedUv2: cells.zw,
			blend: flipbookBlend(grid, play, time),
		};
	}
	return frames;
}

export function uvFlipbook(
	sample: SampleUv,
	b: UvTransformBindings,
	key: UvTransformKey,
	frames: FlipbookFrames,
): SampleUv {
	const grid = uvFlipbookGridOf(b, key);
	let flipped = sample;
	if (grid.z > 0.0) {
		const cell = sample.baseUv / grid.xy;
		flipped = {
			baseUv: cell + frames.animatedUv,
			nextUv: cell + frames.animatedUv2,
			blend: frames.blend,
		};
	}
	return flipped;
}

export function uvColorKey(
	surface: SurfaceTexel,
	b: UvTransformBindings,
	key: UvTransformKey,
): SurfaceTexel {
	if (colorKeyed(surface.texel, uvColorKeyOf(b, key))) {
		discard();
	}
	return surface;
}

export function uvDistanceFade(
	faded: LitFaded,
	b: UvTransformBindings,
	key: UvTransformKey,
): LitFaded {
	const eye = b.frameParams.cameraPosition.xyz;
	const fade = distanceFade(length(faded.worldPosition - eye), uvDistanceFadeOf(b, key));
	return {
		color: vec4f(faded.color.rgb, faded.color.a * fade),
		worldPosition: faded.worldPosition,
	};
}
