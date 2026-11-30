// The multi-texture sprite program on the CPU: slot k reads texture k, and slot 0 is the one-texture
// sprite program's colour for the same inputs.

import { Wrap } from "../gpu/state";
import { Texture2d, Vec4f, vec2f, vec4f } from "../shader/std";
import {
	SPRITE_MULTI_SLOTS,
	SpriteMultiBindings,
	SpriteParams,
	SpriteVertexBindings,
	spriteFs,
	spriteMultiFs,
	spriteMultiVs,
	spriteVs,
} from "../void2d/shader2d";

function near(a: Vec4f, b: Vec4f): boolean {
	return Math.abs(a.x - b.x) < 1.0e-5 && Math.abs(a.y - b.y) < 1.0e-5 &&
		Math.abs(a.z - b.z) < 1.0e-5 && Math.abs(a.w - b.w) < 1.0e-5;
}

function texelOf(k: int32): Vec4f {
	return vec4f(0.05 + 0.06 * (k as float32), 0.9 - 0.05 * (k as float32), 0.25, 0.8);
}

function filled(texel: Vec4f): Texture2d {
	return { width: 1, height: 1, texels: [texel.x, texel.y, texel.z, texel.w] };
}

function bindings(): SpriteMultiBindings {
	return {
		spriteTex0: filled(texelOf(0)),
		spriteTex1: filled(texelOf(1)),
		spriteTex2: filled(texelOf(2)),
		spriteTex3: filled(texelOf(3)),
		spriteTex4: filled(texelOf(4)),
		spriteTex5: filled(texelOf(5)),
		spriteTex6: filled(texelOf(6)),
		spriteTex7: filled(texelOf(7)),
		spriteTex8: filled(texelOf(8)),
		spriteTex9: filled(texelOf(9)),
		spriteTex10: filled(texelOf(10)),
		spriteTex11: filled(texelOf(11)),
		spriteTex12: filled(texelOf(12)),
		spriteTex13: filled(texelOf(13)),
		spriteTex14: filled(texelOf(14)),
		spriteSmp: { nearest: true, wrap: Wrap.Clamp },
	};
}

const PREMULT: float32[] = [0.0, 1.0];
const TINT: Vec4f = vec4f(1.0, 1.0, 1.0, 0.5);
const NO_CLIP: Vec4f = vec4f(0.0);
const ROUND_EDGE: Vec4f = vec4f(-3.0, 0.0, 4.0, 4.0);
const ROUND_RADII: Vec4f = vec4f(2.0, 0.0, 0.0, 0.0);

function multiAt(slot: int32, premultiplied: float32, round: Vec4f, radii: Vec4f): Vec4f {
	return spriteMultiFs({
		uv: vec2f(0.5, 0.5),
		color: TINT,
		srcPremult: premultiplied,
		clipDistance: vec4f(1.0),
		clipRound: round,
		clipCorners: radii,
		slot,
	}, bindings());
}

function singleOf(texel: Vec4f, premultiplied: float32, round: Vec4f, radii: Vec4f): Vec4f {
	return spriteFs({
		uv: vec2f(0.5, 0.5),
		color: TINT,
		srcPremult: premultiplied,
		clipDistance: vec4f(1.0),
		clipRound: round,
		clipCorners: radii,
	}, {
		spriteTex: filled(texel),
		spriteSmp: { nearest: true, wrap: Wrap.Clamp },
	});
}

test "slot k returns texture k's colour for every k, and the last texture is the default" {
	assert SPRITE_MULTI_SLOTS == 15;
	for (let k = 0; k < SPRITE_MULTI_SLOTS; k++) {
		for (const premultiplied of PREMULT) {
			assert near(multiAt(k, premultiplied, NO_CLIP, NO_CLIP),
				singleOf(texelOf(k), premultiplied, NO_CLIP, NO_CLIP));
		}
	}
	assert near(multiAt(SPRITE_MULTI_SLOTS + 3, 0.0, NO_CLIP, NO_CLIP),
		singleOf(texelOf(SPRITE_MULTI_SLOTS - 1), 0.0, NO_CLIP, NO_CLIP));
	assert !near(multiAt(0, 0.0, NO_CLIP, NO_CLIP), multiAt(1, 0.0, NO_CLIP, NO_CLIP));
}

test "slot 0 keeps the sprite program's clip coverage" {
	for (const premultiplied of PREMULT) {
		assert near(multiAt(0, premultiplied, ROUND_EDGE, ROUND_RADII),
			singleOf(texelOf(0), premultiplied, ROUND_EDGE, ROUND_RADII));
	}
}

test "the vertex stage rounds the per-instance slot and keeps the sprite program's varyings" {
	const params: SpriteParams = {
		viewport: vec4f(100.0, 50.0, 0.0, 0.0),
		clipU: vec4f(0.0),
		clipV: vec4f(0.0),
		clipRoundU: vec4f(0.0),
		clipRoundV: vec4f(0.0),
		clipRadii: vec4f(0.0),
		shift: vec4f(0.0),
	};
	const vertexBindings: SpriteVertexBindings = { sprite_params: params };
	const single = spriteVs({
		corner: vec2f(1.0, 0.0),
		iAffine: vec4f(1.0, 0.0, 0.0, 1.0),
		iOriginSize: vec4f(10.0, 20.0, 30.0, 40.0),
		iUv: vec4f(0.0, 0.0, 1.0, 1.0),
		iColor: TINT,
	}, vertexBindings);
	for (const slot of [0, 7, 14]) {
		const multi = spriteMultiVs({
			corner: vec2f(1.0, 0.0),
			iAffine: vec4f(1.0, 0.0, 0.0, 1.0),
			iOriginSize: vec4f(10.0, 20.0, 30.0, 40.0),
			iUv: vec4f(0.0, 0.0, 1.0, 1.0),
			iColor: TINT,
			iSlot: slot as float32,
		}, vertexBindings);
		assert multi.slot == slot;
		assert near(multi.clip, single.clip);
		assert near(vec4f(multi.uv.x, multi.uv.y, multi.srcPremult, 0.0),
			vec4f(single.uv.x, single.uv.y, single.srcPremult, 0.0));
	}
}
