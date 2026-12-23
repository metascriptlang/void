import {
	Sampler,
	Texture2d,
	Vec2f,
	Vec4f,
	binding,
	builtin,
	discard,
	hook,
	min,
	textureSample,
	vec2f,
	vec4f,
} from "../../shader/std";
import { SpriteVertexBindings, spriteVs, spriteShade } from "./sprite";
import { roundClipCoverage } from "./clip";
import { PixelColor } from "./pixelColor";

export const SPRITE_MULTI_SLOTS: int32 = 15;

// The unit quad the sprite program reads from its per-vertex stream, by vertex index.
export const SPRITE_CORNERS: Vec2f[6] = [
	vec2f(0.0, 0.0), vec2f(1.0, 0.0), vec2f(1.0, 1.0),
	vec2f(0.0, 0.0), vec2f(1.0, 1.0), vec2f(0.0, 1.0),
];

// The sprite program over SPRITE_MULTI_SLOTS textures: iSlot, one float per instance in its own
// stream (vertex buffer 0), picks the texture; the sprite lanes keep their locations in vertex
// buffer 1, and the corner comes from the vertex index because the door has two vertex buffers.
// The sampler is shared by every slot.
export struct SpriteMultiAttributes {
	iSlot: float32;
	iAffine: Vec4f;
	iOriginSize: Vec4f;
	iUv: Vec4f;
	iColor: Vec4f;
	@builtin(vertexIndex) index: uint32;
}

export struct SpriteMultiVaryings {
	uv: Vec2f;
	color: Vec4f;
	srcPremult: float32;
	clipDistance: Vec4f;
	clipRound: Vec4f;
	clipCorners: Vec4f;
	slot: int32;
	@builtin(position) clip: Vec4f;
}

export struct SpriteMultiInput {
	uv: Vec2f;
	color: Vec4f;
	srcPremult: float32;
	clipDistance: Vec4f;
	clipRound: Vec4f;
	clipCorners: Vec4f;
	slot: int32;
}

export struct SpriteMultiBindings {
	@binding(0) spriteTex0: Texture2d;
	@binding(1) spriteTex1: Texture2d;
	@binding(2) spriteTex2: Texture2d;
	@binding(3) spriteTex3: Texture2d;
	@binding(4) spriteTex4: Texture2d;
	@binding(5) spriteTex5: Texture2d;
	@binding(6) spriteTex6: Texture2d;
	@binding(7) spriteTex7: Texture2d;
	@binding(8) spriteTex8: Texture2d;
	@binding(9) spriteTex9: Texture2d;
	@binding(10) spriteTex10: Texture2d;
	@binding(11) spriteTex11: Texture2d;
	@binding(12) spriteTex12: Texture2d;
	@binding(13) spriteTex13: Texture2d;
	@binding(14) spriteTex14: Texture2d;
	@binding(0) spriteSmp: Sampler;
}

export function spriteMultiVs(
	input: SpriteMultiAttributes, b: SpriteVertexBindings,
): SpriteMultiVaryings {
	const v = spriteVs({
		corner: SPRITE_CORNERS[input.index % 6],
		iAffine: input.iAffine,
		iOriginSize: input.iOriginSize,
		iUv: input.iUv,
		iColor: input.iColor,
	}, b);
	return {
		uv: v.uv,
		color: v.color,
		srcPremult: v.srcPremult,
		clipDistance: v.clipDistance,
		clipRound: v.clipRound,
		clipCorners: v.clipCorners,
		slot: (input.iSlot + 0.5) as int32,
		clip: v.clip,
	};
}

export function spriteMultiFs(input: SpriteMultiInput, b: SpriteMultiBindings): Vec4f {
	const d = input.clipDistance;
	if (min(min(d.x, d.y), min(d.z, d.w)) < 0.0) {
		discard();
	}
	const clipCoverage = roundClipCoverage(input.clipRound, input.clipCorners);
	if (clipCoverage <= 0.0) {
		discard();
	}
	const shaded: PixelColor = {
		color: spriteShade(spriteMultiSample(input.slot, input.uv, b), input.color,
			input.srcPremult),
		uv: input.uv,
	};
	return hook(shaded).color * clipCoverage;
}

function spriteMultiSample(slot: int32, uv: Vec2f, b: SpriteMultiBindings): Vec4f {
	let sampled = vec4f(0.0);
	switch (slot) {
		case 0:
			sampled = textureSample(b.spriteTex0, b.spriteSmp, uv);
			break;
		case 1:
			sampled = textureSample(b.spriteTex1, b.spriteSmp, uv);
			break;
		case 2:
			sampled = textureSample(b.spriteTex2, b.spriteSmp, uv);
			break;
		case 3:
			sampled = textureSample(b.spriteTex3, b.spriteSmp, uv);
			break;
		case 4:
			sampled = textureSample(b.spriteTex4, b.spriteSmp, uv);
			break;
		case 5:
			sampled = textureSample(b.spriteTex5, b.spriteSmp, uv);
			break;
		case 6:
			sampled = textureSample(b.spriteTex6, b.spriteSmp, uv);
			break;
		case 7:
			sampled = textureSample(b.spriteTex7, b.spriteSmp, uv);
			break;
		case 8:
			sampled = textureSample(b.spriteTex8, b.spriteSmp, uv);
			break;
		case 9:
			sampled = textureSample(b.spriteTex9, b.spriteSmp, uv);
			break;
		case 10:
			sampled = textureSample(b.spriteTex10, b.spriteSmp, uv);
			break;
		case 11:
			sampled = textureSample(b.spriteTex11, b.spriteSmp, uv);
			break;
		case 12:
			sampled = textureSample(b.spriteTex12, b.spriteSmp, uv);
			break;
		case 13:
			sampled = textureSample(b.spriteTex13, b.spriteSmp, uv);
			break;
		default:
			sampled = textureSample(b.spriteTex14, b.spriteSmp, uv);
			break;
	}
	return sampled;
}

export struct SpriteMultiPlainVaryings {
	uv: Vec2f;
	color: Vec4f;
	srcPremult: float32;
	clipDistance: Vec4f;
	slot: int32;
	@builtin(position) clip: Vec4f;
}

export struct SpriteMultiPlainInput {
	uv: Vec2f;
	color: Vec4f;
	srcPremult: float32;
	clipDistance: Vec4f;
	slot: int32;
}

export function spriteMultiPlainVs(
	input: SpriteMultiAttributes, b: SpriteVertexBindings,
): SpriteMultiPlainVaryings {
	const v = spriteMultiVs(input, b);
	return {
		uv: v.uv,
		color: v.color,
		srcPremult: v.srcPremult,
		clipDistance: v.clipDistance,
		slot: v.slot,
		clip: v.clip,
	};
}

export function spriteMultiPlainFs(input: SpriteMultiPlainInput, b: SpriteMultiBindings): Vec4f {
	const d = input.clipDistance;
	if (min(min(d.x, d.y), min(d.z, d.w)) < 0.0) {
		discard();
	}
	const shaded: PixelColor = {
		color: spriteShade(spriteMultiSample(input.slot, input.uv, b), input.color,
			input.srcPremult),
		uv: input.uv,
	};
	return hook(shaded).color;
}
