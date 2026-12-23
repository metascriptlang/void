import {
	Sampler,
	Texture2d,
	Vec2f,
	Vec4f,
	binding,
	builtin,
	textureSample,
	vec4f,
} from "../../shader/std";

export struct BlurAttributes {
	pos: Vec2f;
	uv0: Vec2f;
}

export struct BlurVaryings {
	uv: Vec2f;
	@builtin(position) clip: Vec4f;
}

export struct BlurInput {
	uv: Vec2f;
}

export struct BlurParams {
	dir: Vec4f;
}

export struct BlurBindings {
	@binding(0) srcTex: Texture2d;
	@binding(0) srcSmp: Sampler;
	@binding(0) blur_params: BlurParams;
}

export function blurVs(input: BlurAttributes): BlurVaryings {
	return { uv: input.uv0, clip: vec4f(input.pos, 0.0, 1.0) };
}

// Separable Gaussian blur (h2d.filter.Blur): `dir.xy` is the per-tap UV step, (radius/texW, 0) for
// the horizontal pass and (0, radius/texH) for the vertical; two passes make the 2D blur.
export function blurFs(input: BlurInput, b: BlurBindings): Vec4f {
	const step = b.blur_params.dir.xy;
	const o1 = step * 1.384615;
	const o2 = step * 3.230769;
	let sum = textureSample(b.srcTex, b.srcSmp, input.uv) * 0.227027;
	sum += textureSample(b.srcTex, b.srcSmp, input.uv + o1) * 0.316216;
	sum += textureSample(b.srcTex, b.srcSmp, input.uv - o1) * 0.316216;
	sum += textureSample(b.srcTex, b.srcSmp, input.uv + o2) * 0.070270;
	sum += textureSample(b.srcTex, b.srcSmp, input.uv - o2) * 0.070270;
	return sum;
}
