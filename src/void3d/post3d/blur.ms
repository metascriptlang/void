import {
	Sampler,
	Texture2d,
	Vec4f,
	binding,
	textureDimensions,
	textureSample,
	vec2f,
	vec4f,
} from "../../shader/std";
import { PostInput } from "./fullscreen";

// blur.ms BLUR_*: the step between taps in UV with the weight count; per tap, its weight and its
// offset in steps per tap index.
export struct BlurParams {
	blurPixel: Vec4f;
	blurTaps: Vec4f[16];
}

export struct BlurBindings {
	@binding(0) blurSource: Texture2d;
	@binding(0) blurSampler: Sampler;
	@binding(0) blurParams: BlurParams;
}

// h3d.shader.Blur's plain branch: one direction of the separable blur over a source the target's
// size, each tap weighted and placed by Blur.calcValues.
export function blurFs(input: PostInput, b: BlurBindings): Vec4f {
	const size = textureDimensions(b.blurSource, 0);
	const uv = input.position.xy / vec2f(size.x as float32, size.y as float32);
	const count = b.blurParams.blurPixel.z as int32;
	let color = vec4f(0.0, 0.0, 0.0, 0.0);
	for (let i = 1 - count; i < count; i++) {
		const tap = b.blurParams.blurTaps[i < 0 ? -i : i];
		const at = uv + b.blurParams.blurPixel.xy * (tap.y * (i as float32));
		color = color + textureSample(b.blurSource, b.blurSampler, at) * tap.x;
	}
	return color;
}
