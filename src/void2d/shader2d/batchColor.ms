import {
	Mat4x4f,
	Sampler,
	Texture2d,
	Vec2f,
	Vec4f,
	abs,
	binding,
	clamp,
	dot,
	floor,
	fwidth,
	length,
	max,
	mix,
	sqrt,
	textureDimensions,
	textureSample,
	vec2f,
	vec3f,
	vec4f,
} from "../../shader/std";
import { PATTERN_TIE_BIAS, floorMod, stripeCoverage } from "./pattern";
import { applyContrastAndGamma, sdfCoverage, sdfTexelsPerPixel } from "./text";
import { mixColorSpace, ditherColor, overCoverage } from "./colour";

export struct BatchInput {
	uv: Vec2f;
	color: Vec4f;
	srcPremult: float32;
	coverageTexture: float32;
	clipDistance: Vec4f;
	clipRound: Vec4f;
	clipCorners: Vec4f;
	pixel: Vec2f;
}

// h2d.Drawable's colour pipeline: the per-vertex tint, then colorMatrix, then colorAdd. The
// defaults (identity, zero) leave the pixel alone, so nodes with no effect batch together.
export struct BatchEffect {
	colorMatrix: Mat4x4f;
	colorAdd: Vec4f;
	colorKey: Vec4f;
	gradientMeta: Vec4f;
	gradientParams: Vec4f;
	gradientColor0: Vec4f;
	gradientColor1: Vec4f;
	gradientColor2: Vec4f;
	gammaRatios: Vec4f;
	textParams: Vec4f;
	sourceParams: Vec4f;
	gradientStops: Vec4f[4];
	gradientRamp: Vec4f[16];
}

export struct BatchBindings {
	@binding(0) tex: Texture2d;
	@binding(0) smp: Sampler;
	@binding(1) void2d_fx: BatchEffect;
}

function mixGradient(b: BatchBindings, x: Vec4f, y: Vec4f, t: float32): Vec4f {
	return mixColorSpace(x, y, t, b.void2d_fx.gradientMeta.y > 0.5);
}

function gradientAt(b: BatchBindings, t: float32): Vec4f {
	const middle = b.void2d_fx.gradientMeta.w;
	const c0 = b.void2d_fx.gradientColor0;
	const c1 = b.void2d_fx.gradientColor1;
	if (middle > 0.0 && middle < 1.0) {
		if (t < middle) {
			return mixGradient(b, c0, c1, t / middle);
		}
		return mixGradient(b, c1, b.void2d_fx.gradientColor2, (t - middle) / (1.0 - middle));
	}
	return mixGradient(b, c0, c1, t);
}

function laneOf(v: Vec4f, k: int32): float32 {
	if (k == 0) { return v.x; }
	if (k == 1) { return v.y; }
	if (k == 2) { return v.z; }
	return v.w;
}

// Impeller's uniform fill (linear_gradient_uniform_fill.frag): the first stop's colour up to it,
// the last stop's past it, and between two stops the mix of their unpremultiplied colours.
export function gradientRampAt(b: BatchBindings, t: float32): Vec4f {
	const count = (b.void2d_fx.gradientParams.x + 0.5) as int32;
	let color = b.void2d_fx.gradientRamp[0];
	let lo = b.void2d_fx.gradientStops[0].x;
	let open = t > lo;
	for (let g = 0; g < 4; g++) {
		for (let k = 0; k < 4; k++) {
			const i = g * 4 + k;
			if (open && i >= 1 && i < count) {
				const hi = laneOf(b.void2d_fx.gradientStops[g], k);
				color = b.void2d_fx.gradientRamp[i];
				if (t <= hi) {
					const span = hi - lo;
					color = mixGradient(
						b,
						b.void2d_fx.gradientRamp[i - 1],
						b.void2d_fx.gradientRamp[i],
						span > 0.0 ? (t - lo) / span : 1.0,
					);
					open = false;
				}
				lo = hi;
			}
		}
	}
	return color;
}

// An SVG radial gradient whose focal point lies inside its circle, in the space where that circle
// is the unit circle: t puts the point on the circle of radius t centred at (1 - t) * focal. This
// is Skia's two-point conical gradient with r0 = 0 (skia.org/docs/dev/design/conical).
export function focalRadialT(uv: Vec2f, focal: Vec2f): float32 {
	const d = uv - focal;
	const a = dot(focal, focal) - 1.0;
	const half = -dot(d, focal);
	return (half - sqrt(half * half - a * dot(d, d))) / a;
}

export function batchColor(input: BatchInput, b: BatchBindings, uvDx: Vec2f, uvDy: Vec2f): Vec4f {
	const meta = b.void2d_fx.gradientMeta;
	const params = b.void2d_fx.gradientParams;
	const gradientKind = (meta.x + 0.5) as int32;
	let texel = vec4f(0.0);
	let tint = input.color;
	if (gradientKind == 1 || gradientKind == 2) {
		const t = gradientKind == 1 ? clamp(input.uv.x, 0.0, 1.0) :
			clamp(length(input.uv), 0.0, 1.0);
		texel = gradientAt(b, t);
		if (meta.z > 0.5) {
			texel = ditherColor(texel * tint, input.pixel);
			tint = vec4f(1.0);
		}
	} else if (gradientKind == 5 || gradientKind == 6) {
		let t = input.uv.x;
		if (gradientKind == 6) {
			t = focalRadialT(input.uv, params.yz);
		}
		texel = gradientRampAt(b, t);
		if (meta.z > 0.5) {
			texel = ditherColor(texel * tint, input.pixel);
			tint = vec4f(1.0);
		}
	} else if (gradientKind == 3) {
		const spacing = max(params.x, 1.0);
		const width = clamp(params.y, 0.0, spacing);
		const across = vec2f(uvDx.x + uvDx.y, uvDy.x + uvDy.y);
		const coverage = stripeCoverage(input.uv.x + input.uv.y, spacing, width, length(across));
		texel = overCoverage(b.void2d_fx.gradientColor1, b.void2d_fx.gradientColor0, coverage);
	} else if (gradientKind == 4) {
		const cell = max(params.x, 1.0);
		const at = input.uv + fwidth(input.uv) * PATTERN_TIE_BIAS;
		const parity = floorMod(floor(at.x / cell) + floor(at.y / cell), 2.0);
		texel = parity < 1.0 ? b.void2d_fx.gradientColor0 : b.void2d_fx.gradientColor1;
	} else {
		texel = textureSample(b.tex, b.smp, input.uv);
		if (b.void2d_fx.sourceParams.x > 0.5) {
			texel = vec4f(texel.w > 0.0 ? texel.xyz / texel.w : vec3f(0.0), texel.w);
		}
		if (input.coverageTexture > 0.5) {
			let coverage = texel.x;
			if (input.coverageTexture > 1.5) {
				const pageSize = vec2f(textureDimensions(b.tex, 0));
				coverage = sdfCoverage(coverage, sdfTexelsPerPixel(uvDx, uvDy, pageSize));
			}
			const gamma = applyContrastAndGamma(coverage, input.color.xyz,
				b.void2d_fx.textParams.x, b.void2d_fx.gammaRatios);
			texel = vec4f(1.0, 1.0, 1.0, gamma);
		}
	}
	const key = b.void2d_fx.colorKey;
	if (key.w > 0.5) {
		const kd = abs(texel.xyz - key.xyz);
		if (kd.x + kd.y + kd.z < 0.08) {
			texel.w = 0.0;
		}
	}
	let c = texel * tint;
	// A premultiplied source (a render target the pass wrote through premultiplied blending)
	// already carries its coverage in rgb, so a tint alpha scales rgb as well; otherwise fading it
	// changes only the coverage, measured on filter/groupOpacity.
	c = vec4f(mix(c.xyz, c.xyz * input.color.w, input.srcPremult), c.w);
	c = b.void2d_fx.colorMatrix * c;
	c = c + b.void2d_fx.colorAdd;
	const premult = vec4f(c.xyz * c.w, c.w);
	return mix(premult, c, input.srcPremult);
}
