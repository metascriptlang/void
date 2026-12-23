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
	mix,
	textureSample,
	vec2f,
	vec4f,
} from "../../shader/std";
import { clipEdgeDistance, roundClipPoint, roundClipCoverage } from "./clip";
import { PixelColor } from "./pixelColor";

// viewport.xy the framebuffer size in pixels, .z flipV, .w a source already premultiplied;
// clipU/clipV an edge axis in xy and its accepted projection interval in zw, off when w <= z;
// clipRoundU/V a rounded clip's axis, offset and half extent in device pixels and clipRadii its
// corners TL TR BR BL, off when all four are zero.
export struct SpriteParams {
	viewport: Vec4f;
	clipU: Vec4f;
	clipV: Vec4f;
	clipRoundU: Vec4f;
	clipRoundV: Vec4f;
	clipRadii: Vec4f;
	shift: Vec4f;
}

export struct SpriteVertexBindings {
	@binding(0) sprite_params: SpriteParams;
}

// `corner` steps per vertex over the unit quad; the rest per instance: iAffine a,b,c,d,
// iOriginSize tx,ty,w,h, iUv u0,v0,u1,v1.
export struct SpriteAttributes {
	corner: Vec2f;
	iAffine: Vec4f;
	iOriginSize: Vec4f;
	iUv: Vec4f;
	iColor: Vec4f;
}

export struct SpriteVaryings {
	uv: Vec2f;
	color: Vec4f;
	srcPremult: float32;
	clipDistance: Vec4f;
	clipRound: Vec4f;
	clipCorners: Vec4f;
	@builtin(position) clip: Vec4f;
}

export struct SpriteInput {
	uv: Vec2f;
	color: Vec4f;
	srcPremult: float32;
	clipDistance: Vec4f;
	clipRound: Vec4f;
	clipCorners: Vec4f;
}

export struct SpriteBindings {
	@binding(0) spriteTex: Texture2d;
	@binding(0) spriteSmp: Sampler;
}

// The flat sprite pipeline (VOID2D.md "P2"): one 64-byte instance per quad and no SDF maths, so a
// sprite-only scene never pays for the UI pipeline. The affine rides per instance instead of being
// applied on the CPU, which keeps the instance bytes unchanged from frame to frame.
export function spriteVs(input: SpriteAttributes, b: SpriteVertexBindings): SpriteVaryings {
	const local = input.corner * input.iOriginSize.zw;
	const world = vec2f(
		input.iAffine.x * local.x + input.iAffine.z * local.y + input.iOriginSize.x,
		input.iAffine.y * local.x + input.iAffine.w * local.y + input.iOriginSize.y,
	);
	const viewport = b.sprite_params.viewport;
	const moved = world + b.sprite_params.shift.xy;
	const clipDistance = clipEdgeDistance(world, b.sprite_params.clipU, b.sprite_params.clipV);
	const clipRadii = b.sprite_params.clipRadii;
	const clipRound = roundClipPoint(
		world, b.sprite_params.clipRoundU, b.sprite_params.clipRoundV, clipRadii);
	const ndc = vec2f(moved.x / viewport.x * 2.0 - 1.0, 1.0 - moved.y / viewport.y * 2.0);
	const t = mix(input.iUv.xy, input.iUv.zw, input.corner);
	return {
		uv: viewport.z > 0.5 ? vec2f(t.x, 1.0 - t.y) : t,
		color: input.iColor,
		srcPremult: viewport.w,
		clipDistance: clipDistance,
		clipRound: clipRound,
		clipCorners: clipRadii,
		clip: vec4f(ndc, 0.0, 1.0),
	};
}

export function spriteFs(input: SpriteInput, b: SpriteBindings): Vec4f {
	const d = input.clipDistance;
	if (min(min(d.x, d.y), min(d.z, d.w)) < 0.0) {
		discard();
	}
	const clipCoverage = roundClipCoverage(input.clipRound, input.clipCorners);
	if (clipCoverage <= 0.0) {
		discard();
	}
	const shaded: PixelColor = {
		color: spriteShade(textureSample(b.spriteTex, b.spriteSmp, input.uv), input.color,
			input.srcPremult),
		uv: input.uv,
	};
	return hook(shaded).color * clipCoverage;
}

export function spriteShade(sampled: Vec4f, tint: Vec4f, srcPremult: float32): Vec4f {
	const c = sampled * tint;
	const straight = vec4f(mix(c.xyz, c.xyz * tint.w, srcPremult), c.w);
	const premult = vec4f(straight.xyz * straight.w, straight.w);
	return mix(premult, straight, srcPremult);
}

// The same four programs without the rounded clip, for a draw whose clip radii are all zero: no
// clipRound or clipCorners varyings and no roundClipCoverage. Each vertex stage is its program's
// own with those two outputs dropped, each fragment stage its program's with them zero.
export struct SpritePlainVaryings {
	uv: Vec2f;
	color: Vec4f;
	srcPremult: float32;
	clipDistance: Vec4f;
	@builtin(position) clip: Vec4f;
}

export struct SpritePlainInput {
	uv: Vec2f;
	color: Vec4f;
	srcPremult: float32;
	clipDistance: Vec4f;
}

export function spritePlainVs(input: SpriteAttributes, b: SpriteVertexBindings): SpritePlainVaryings {
	const v = spriteVs(input, b);
	return {
		uv: v.uv,
		color: v.color,
		srcPremult: v.srcPremult,
		clipDistance: v.clipDistance,
		clip: v.clip,
	};
}

export function spritePlainFs(input: SpritePlainInput, b: SpriteBindings): Vec4f {
	const d = input.clipDistance;
	if (min(min(d.x, d.y), min(d.z, d.w)) < 0.0) {
		discard();
	}
	const shaded: PixelColor = {
		color: spriteShade(textureSample(b.spriteTex, b.spriteSmp, input.uv), input.color,
			input.srcPremult),
		uv: input.uv,
	};
	return hook(shaded).color;
}
