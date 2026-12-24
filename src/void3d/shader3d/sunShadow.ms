import {
	Vec3f,
	Vec4f,
	clamp,
	mix,
	textureLoad,
	textureSampleCompareLevel,
	vec2f,
	vec2i,
} from "../../shader/std";
import { PCF_SAMPLES, mapCoord, pcfTexelOf, poissonOffset, poissonRotation } from "../shadowLookup";
import {
	cascadeBlendOf,
	cascadeCountOf,
	cascadeDepthOf,
	cascadeIndexOf,
	cascadeLitOf,
	cascadeReceiverOf,
	cascadeTexelOf,
} from "../cascadeShadow";
import { LitBindings, LitKey, UnlitBindings } from "./bindings";

// h3d.shader.ShadowSampling.sampleShadow with SAMPLING_NONE, on the maps dirShadowMap.ms draws. A
// spot's matrix is perspective, so the product is divided by w (ShadowSampling.hx:49-53); a
// position behind the spot (w <= 0), like a half of the block nobody wrote, reads lit.
// PENDING3D: spot-shadow-behind-lit
export function dirShadowAt(position: Vec3f, normal: Vec3f, b: LitBindings, key: LitKey): float32 {
	const depth = cascadeDepthOf(position, b.frameParams.cameraPosition.xyz,
		b.shadowParams.cascadeView);
	const count = cascadeCountOf(b.shadowParams.cascadeInfo);
	// A cascade known when the shader compiles: indexing the matrices by a value costs a Mali-G615 0.6 ms a frame.
	if (count == 1) {
		if (depth >= b.shadowParams.cascadeFar.x) {
			return 1.0;
		}
		return cascadeShadowAt(position, normal, b, 0, key);
	}
	const cascade = cascadeIndexOf(depth, b.shadowParams.cascadeFar, b.shadowParams.cascadeInfo);
	if (cascade >= count) {
		return 1.0;
	}
	const lit = cascadeShadowAt(position, normal, b, cascade, key);
	const blend = cascadeBlendOf(depth, cascade, b.shadowParams.cascadeFar,
		b.shadowParams.cascadeInfo);
	if (blend > 0.0) {
		return mix(lit, cascadeShadowAt(position, normal, b, cascade + 1, key), blend);
	}
	return lit;
}

export function cascadeShadowAt(
	position: Vec3f,
	normal: Vec3f,
	b: LitBindings,
	cascade: int32,
	key: LitKey,
): float32 {
	const at = cascadeReceiverOf(position, normal, b.shadowParams.cascadeMatrices[cascade],
		b.shadowParams.cascadeView, b.shadowParams.cascadeFilter.y);
	if (key.shadowPcf5) {
		return cascadePcf5At(mapCoord(at, b.shadowParams.cascadeMatrices[cascade]), b, cascade);
	}
	const texel = cascadeTexelOf(at, b.shadowParams.cascadeMatrices[cascade],
		b.shadowParams.cascadeView);
	const scale = b.shadowParams.cascadeFilter.x;
	let lit: float32 = 0.0;
	if (texel.w < 0.5 || scale <= 0.0) {
		const stored = textureLoad(b.shadowMap, vec2i(texel.xy), cascade, 0).x;
		lit = cascadeLitOf(texel, stored, b.shadowParams.cascadeInfo);
	} else {
		const uv = mapCoord(at, b.shadowParams.cascadeMatrices[cascade]);
		const size = (b.shadowParams.cascadeView.w + 0.5) as int32;
		const rotation = poissonRotation(at);
		for (let tap = 0; tap < PCF_SAMPLES; tap++) {
			const at = pcfTexelOf(uv, size, poissonOffset(tap, rotation, scale));
			const stored = textureLoad(b.shadowMap, at, cascade, 0).x;
			lit = lit + cascadeLitOf(texel, stored, b.shadowParams.cascadeInfo);
		}
		lit = lit / (PCF_SAMPLES as float32);
	}
	return lit;
}

// Godot's gl_compatibility SHADOW_MODE_PCF_5 (drivers/gles3/shaders/scene.glsl:1192-1199, Godot
// 4.5): the receiver's point and four axial points a filter step away, each a bilinear hardware
// comparison of 2x2 texels, where Pcf reads and compares PCF_SAMPLES texels in the shader.
export function cascadePcf5At(at: Vec4f, b: LitBindings, cascade: int32): float32 {
	if (at.w < 0.5) {
		return 1.0;
	}
	const uv = at.xy;
	const step = b.shadowParams.cascadeFilter.x / b.shadowParams.cascadeView.w;
	const reference = clamp(at.z, 0.0, 1.0) - b.shadowParams.cascadeInfo.z;
	let lit: float32 = textureSampleCompareLevel(b.shadowDepthMap, b.shadowCompareSampler, uv,
		cascade, reference);
	lit = lit + textureSampleCompareLevel(b.shadowDepthMap, b.shadowCompareSampler,
		uv + vec2f(step, 0.0), cascade, reference);
	lit = lit + textureSampleCompareLevel(b.shadowDepthMap, b.shadowCompareSampler,
		uv - vec2f(step, 0.0), cascade, reference);
	lit = lit + textureSampleCompareLevel(b.shadowDepthMap, b.shadowCompareSampler,
		uv + vec2f(0.0, step), cascade, reference);
	lit = lit + textureSampleCompareLevel(b.shadowDepthMap, b.shadowCompareSampler,
		uv - vec2f(0.0, step), cascade, reference);
	return mix(1.0, lit / 5.0, b.shadowParams.cascadeInfo.w);
}

export function dirShadowAt(position: Vec3f, normal: Vec3f, b: UnlitBindings, key: LitKey): float32 {
	const depth = cascadeDepthOf(position, b.frameParams.cameraPosition.xyz,
		b.shadowParams.cascadeView);
	const count = cascadeCountOf(b.shadowParams.cascadeInfo);
	// A cascade known when the shader compiles: indexing the matrices by a value costs a Mali-G615 0.6 ms a frame.
	if (count == 1) {
		if (depth >= b.shadowParams.cascadeFar.x) {
			return 1.0;
		}
		return cascadeShadowAt(position, normal, b, 0, key);
	}
	const cascade = cascadeIndexOf(depth, b.shadowParams.cascadeFar, b.shadowParams.cascadeInfo);
	if (cascade >= count) {
		return 1.0;
	}
	const lit = cascadeShadowAt(position, normal, b, cascade, key);
	const blend = cascadeBlendOf(depth, cascade, b.shadowParams.cascadeFar,
		b.shadowParams.cascadeInfo);
	if (blend > 0.0) {
		return mix(lit, cascadeShadowAt(position, normal, b, cascade + 1, key), blend);
	}
	return lit;
}

export function cascadeShadowAt(
	position: Vec3f,
	normal: Vec3f,
	b: UnlitBindings,
	cascade: int32,
	key: LitKey,
): float32 {
	const at = cascadeReceiverOf(position, normal, b.shadowParams.cascadeMatrices[cascade],
		b.shadowParams.cascadeView, b.shadowParams.cascadeFilter.y);
	if (key.shadowPcf5) {
		return cascadePcf5At(mapCoord(at, b.shadowParams.cascadeMatrices[cascade]), b, cascade);
	}
	const texel = cascadeTexelOf(at, b.shadowParams.cascadeMatrices[cascade],
		b.shadowParams.cascadeView);
	const scale = b.shadowParams.cascadeFilter.x;
	let lit: float32 = 0.0;
	if (texel.w < 0.5 || scale <= 0.0) {
		const stored = textureLoad(b.shadowMap, vec2i(texel.xy), cascade, 0).x;
		lit = cascadeLitOf(texel, stored, b.shadowParams.cascadeInfo);
	} else {
		const uv = mapCoord(at, b.shadowParams.cascadeMatrices[cascade]);
		const size = (b.shadowParams.cascadeView.w + 0.5) as int32;
		const rotation = poissonRotation(at);
		for (let tap = 0; tap < PCF_SAMPLES; tap++) {
			const at = pcfTexelOf(uv, size, poissonOffset(tap, rotation, scale));
			const stored = textureLoad(b.shadowMap, at, cascade, 0).x;
			lit = lit + cascadeLitOf(texel, stored, b.shadowParams.cascadeInfo);
		}
		lit = lit / (PCF_SAMPLES as float32);
	}
	return lit;
}

export function cascadePcf5At(at: Vec4f, b: UnlitBindings, cascade: int32): float32 {
	if (at.w < 0.5) {
		return 1.0;
	}
	const uv = at.xy;
	const step = b.shadowParams.cascadeFilter.x / b.shadowParams.cascadeView.w;
	const reference = clamp(at.z, 0.0, 1.0) - b.shadowParams.cascadeInfo.z;
	let lit: float32 = textureSampleCompareLevel(b.shadowDepthMap, b.shadowCompareSampler, uv,
		cascade, reference);
	lit = lit + textureSampleCompareLevel(b.shadowDepthMap, b.shadowCompareSampler,
		uv + vec2f(step, 0.0), cascade, reference);
	lit = lit + textureSampleCompareLevel(b.shadowDepthMap, b.shadowCompareSampler,
		uv - vec2f(step, 0.0), cascade, reference);
	lit = lit + textureSampleCompareLevel(b.shadowDepthMap, b.shadowCompareSampler,
		uv + vec2f(0.0, step), cascade, reference);
	lit = lit + textureSampleCompareLevel(b.shadowDepthMap, b.shadowCompareSampler,
		uv - vec2f(0.0, step), cascade, reference);
	return mix(1.0, lit / 5.0, b.shadowParams.cascadeInfo.w);
}
