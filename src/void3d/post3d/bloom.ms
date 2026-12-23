import {
	Sampler,
	Texture2d,
	Vec2f,
	Vec3f,
	Vec4f,
	binding,
	clamp,
	dot,
	max,
	textureSample,
	vec2f,
	vec3f,
	vec4f,
} from "../../shader/std";
import { PostInput } from "./fullscreen";

// Bevy 157e1ce6 bevy_post_process bloom.wesl BloomUniforms, for a fullscreen pass of one mip:
// bloomTexel.xy one texel of the source, .zw one texel of the target; bloomBlend.x the upsample's
// blend factor (mod.rs compute_blend_factor); bloomThreshold the soft threshold's precomputations
// (settings.rs), x above 0 when the prefilter is on.
export struct BloomParams {
	bloomTexel: Vec4f;
	bloomBlend: Vec4f;
	bloomThreshold: Vec4f;
}

export struct BloomBindings {
	@binding(0) bloomSource: Texture2d;
	@binding(0) bloomSampler: Sampler;
	@binding(0) bloomParams: BloomParams;
}

function bloomTap(b: BloomBindings, uv: Vec2f, offset: Vec2f): Vec3f {
	const at = uv + offset * b.bloomParams.bloomTexel.xy;
	return textureSample(b.bloomSource, b.bloomSampler, at).xyz;
}

// bloom.wesl karis_average, Rec. 709 luminance.
function bloomKaris(color: Vec3f): float32 {
	const luma = dot(color, vec3f(0.2126, 0.7152, 0.0722)) / 4.0;
	return 1.0 / (1.0 + luma);
}

// bloom.wesl sample_input_13_tap ([COD] slide 153), the uniform-scale offsets; with karis, [COD]
// slide 168's firefly reduction, per group, in linear light.
function bloom13(b: BloomBindings, uv: Vec2f, karis: boolean): Vec3f {
	const a = bloomTap(b, uv, vec2f(-2.0, 2.0));
	const bb = bloomTap(b, uv, vec2f(0.0, 2.0));
	const c = bloomTap(b, uv, vec2f(2.0, 2.0));
	const d = bloomTap(b, uv, vec2f(-2.0, 0.0));
	const e = bloomTap(b, uv, vec2f(0.0, 0.0));
	const f = bloomTap(b, uv, vec2f(2.0, 0.0));
	const g = bloomTap(b, uv, vec2f(-2.0, -2.0));
	const h = bloomTap(b, uv, vec2f(0.0, -2.0));
	const i = bloomTap(b, uv, vec2f(2.0, -2.0));
	const j = bloomTap(b, uv, vec2f(-1.0, 1.0));
	const k = bloomTap(b, uv, vec2f(1.0, 1.0));
	const l = bloomTap(b, uv, vec2f(-1.0, -1.0));
	const m = bloomTap(b, uv, vec2f(1.0, -1.0));
	if (karis) {
		let group0 = (a + bb + d + e) * (0.125 / 4.0);
		let group1 = (bb + c + e + f) * (0.125 / 4.0);
		let group2 = (d + e + g + h) * (0.125 / 4.0);
		let group3 = (e + f + h + i) * (0.125 / 4.0);
		let group4 = (j + k + l + m) * (0.5 / 4.0);
		group0 = group0 * bloomKaris(group0);
		group1 = group1 * bloomKaris(group1);
		group2 = group2 * bloomKaris(group2);
		group3 = group3 * bloomKaris(group3);
		group4 = group4 * bloomKaris(group4);
		return group0 + group1 + group2 + group3 + group4;
	}
	let sum = (a + c + g + i) * 0.03125;
	sum = sum + (bb + d + f + h) * 0.0625;
	sum = sum + (e + j + k + l + m) * 0.125;
	return sum;
}

function softThreshold(b: BloomBindings, color: Vec3f): Vec3f {
	const threshold = b.bloomParams.bloomThreshold;
	const brightness = max(color.x, max(color.y, color.z));
	let softness = clamp(brightness - threshold.y, 0.0, threshold.z);
	softness = softness * softness * threshold.w;
	const contribution = max(brightness - threshold.x, softness);
	return color * (contribution / max(brightness, 0.00001));
}

// bloom.wesl downsample_first: the HDR target into mip 0, fireflies averaged out, floored at
// 0.0001 so a black region does not stay black through the chain, then the soft threshold.
export function bloomDownsampleFirstFs(input: PostInput, b: BloomBindings): Vec4f {
	const uv = input.position.xy * b.bloomParams.bloomTexel.zw;
	let sum = clamp(bloom13(b, uv, true), vec3f(0.0001), vec3f(3.40282347e37));
	if (b.bloomParams.bloomThreshold.x > 0.0) {
		sum = softThreshold(b, sum);
	}
	return vec4f(sum, 1.0);
}

// bloom.wesl downsample: mip i-1 into mip i.
export function bloomDownsampleFs(input: PostInput, b: BloomBindings): Vec4f {
	return vec4f(bloom13(b, input.position.xy * b.bloomParams.bloomTexel.zw, false), 1.0);
}

// bloom.wesl upsample ([COD] slide 162, the 3x3 tent), mip i onto mip i-1 or the HDR target. The
// blend factor rides in alpha in place of Bevy's blend constant (upsampling_pipeline.rs TODO): the
// pipeline blends One / OneMinusSrcAlpha (energy conserving) or One / One (additive) on colour,
// and leaves the target's alpha as it is.
export function bloomUpsampleFs(input: PostInput, b: BloomBindings): Vec4f {
	const uv = input.position.xy * b.bloomParams.bloomTexel.zw;
	let sum = bloomTap(b, uv, vec2f(0.0, 0.0)) * 0.25;
	sum = sum + (bloomTap(b, uv, vec2f(0.0, 1.0)) + bloomTap(b, uv, vec2f(-1.0, 0.0)) +
		bloomTap(b, uv, vec2f(1.0, 0.0)) + bloomTap(b, uv, vec2f(0.0, -1.0))) * 0.125;
	sum = sum + (bloomTap(b, uv, vec2f(-1.0, 1.0)) + bloomTap(b, uv, vec2f(1.0, 1.0)) +
		bloomTap(b, uv, vec2f(-1.0, -1.0)) + bloomTap(b, uv, vec2f(1.0, -1.0))) * 0.0625;
	const factor = b.bloomParams.bloomBlend.x;
	return vec4f(sum * factor, factor);
}
