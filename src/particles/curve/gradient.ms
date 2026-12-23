import { keyColorMix } from "../curveRows";
import { vec3f } from "../../shader/std";
import { CurveError } from "./authored";

export enum GradientMode {
	Blend,
	Fixed,
	PerceptualBlend,
}

// The colour space a gradient blends in; keys are always stored sRGB-encoded, as Unity stores them.
export enum ParticleColorSpace {
	Gamma,
	Linear,
}

export struct ParticleColor {
	r: float32;
	g: float32;
	b: float32;
	a: float32;
}

export struct ColorKey {
	color: ParticleColor;
	time: float32;
}

export struct AlphaKey {
	alpha: float32;
	time: float32;
}

export struct Gradient {
	colorKeys: Vec<ColorKey>;
	alphaKeys: Vec<AlphaKey>;
	mode: GradientMode;
	colorSpace: ParticleColorSpace;
}

// ParticleSystemGradientMode (PSE:112).
export enum GradientKind {
	Color,
	Gradient,
	TwoColors,
	TwoGradients,
	RandomColor,
}

export struct MinMaxGradient {
	mode: GradientKind;
	minColor: ParticleColor;
	maxColor: ParticleColor;
	maxGradient: Gradient;
	minGradient: Gradient;
}

export const MAX_GRADIENT_KEYS: int32 = 8;

export const WHITE: ParticleColor = { r: 1.0, g: 1.0, b: 1.0, a: 1.0 };

export function rgbaColor(r: float32, g: float32, b: float32, a: float32): ParticleColor {
	return { r: r, g: g, b: b, a: a };
}

export function solidGradient(color: ParticleColor): Gradient {
	return {
		colorKeys: [{ color: color, time: 0.0 }],
		alphaKeys: [{ alpha: color.a, time: 0.0 }],
		mode: GradientMode.Blend,
		colorSpace: ParticleColorSpace.Gamma,
	};
}

export function constantColor(color: ParticleColor): MinMaxGradient {
	return {
		mode: GradientKind.Color, minColor: color, maxColor: color,
		maxGradient: solidGradient(color), minGradient: solidGradient(color),
	};
}

export function gradientOf(gradient: Gradient): MinMaxGradient {
	return {
		mode: GradientKind.Gradient, minColor: WHITE, maxColor: WHITE,
		maxGradient: gradient, minGradient: solidGradient(WHITE),
	};
}

export function validate(this gradient: Gradient): Result<int32, CurveError> {
	const colors: int32 = gradient.colorKeys.length as int32;
	const alphas: int32 = gradient.alphaKeys.length as int32;
	if (colors > MAX_GRADIENT_KEYS || alphas > MAX_GRADIENT_KEYS) {
		return Result.err(CurveError.TooManyKeys);
	}
	for (let i = 1; i < colors; i++) {
		if (gradient.colorKeys[i].time < gradient.colorKeys[i - 1].time) {
			return Result.err(CurveError.UnorderedKeys);
		}
	}
	for (let i = 1; i < alphas; i++) {
		if (gradient.alphaKeys[i].time < gradient.alphaKeys[i - 1].time) {
			return Result.err(CurveError.UnorderedKeys);
		}
	}
	return Result.ok(colors);
}

@inline export function mixRgb(
	a: ParticleColor, b: ParticleColor, u: float32, g: Gradient,
): ParticleColor {
	const c = keyColorMix(
		vec3f(a.r, a.g, a.b), vec3f(b.r, b.g, b.b), u, (g.mode as int32) as float32,
		(g.colorSpace as int32) as float32,
	);
	return { r: c.x, g: c.y, b: c.z, a: 1.0 };
}

function colorAt(g: Gradient, t: float32): ParticleColor {
	const n: int32 = g.colorKeys.length as int32;
	if (n == 0) { return WHITE; }
	if (t <= g.colorKeys[0].time) { return g.colorKeys[0].color; }
	for (let i = 1; i < n; i++) {
		const right: ColorKey = g.colorKeys[i];
		if (t <= right.time) {
			const left: ColorKey = g.colorKeys[i - 1];
			if (g.mode == GradientMode.Fixed) { return right.color; }
			const span: float32 = right.time - left.time;
			const u: float32 = span > 0.0 ? (t - left.time) / span : 1.0;
			return mixRgb(left.color, right.color, u, g);
		}
	}
	return g.colorKeys[n - 1].color;
}

function alphaAt(g: Gradient, t: float32): float32 {
	const n: int32 = g.alphaKeys.length as int32;
	if (n == 0) { return 1.0; }
	if (t <= g.alphaKeys[0].time) { return g.alphaKeys[0].alpha; }
	for (let i = 1; i < n; i++) {
		const right: AlphaKey = g.alphaKeys[i];
		if (t <= right.time) {
			const left: AlphaKey = g.alphaKeys[i - 1];
			if (g.mode == GradientMode.Fixed) { return right.alpha; }
			const span: float32 = right.time - left.time;
			const u: float32 = span > 0.0 ? (t - left.time) / span : 1.0;
			return left.alpha + (right.alpha - left.alpha) * u;
		}
	}
	return g.alphaKeys[n - 1].alpha;
}

// Gradient.Evaluate: colour and alpha on their own key tracks.
export function evaluate(this g: Gradient, t: float32): ParticleColor {
	const rgb: ParticleColor = colorAt(g, t);
	return { r: rgb.r, g: rgb.g, b: rgb.b, a: alphaAt(g, t) };
}

function lerpColor(a: ParticleColor, b: ParticleColor, u: float32): ParticleColor {
	return {
		r: a.r + (b.r - a.r) * u, g: a.g + (b.g - a.g) * u,
		b: a.b + (b.b - a.b) * u, a: a.a + (b.a - a.a) * u,
	};
}

// MinMaxGradient.Evaluate (PSS:845-860).
export function evaluate(this value: MinMaxGradient, t: float32, r: float32): ParticleColor {
	return match (value.mode) {
		GradientKind.Color => value.maxColor,
		GradientKind.Gradient => value.maxGradient.evaluate(t),
		GradientKind.TwoColors => lerpColor(value.minColor, value.maxColor, r),
		GradientKind.TwoGradients =>
			lerpColor(value.minGradient.evaluate(t), value.maxGradient.evaluate(t), r),
		GradientKind.RandomColor => value.maxGradient.evaluate(r),
	};
}

export function validate(this value: MinMaxGradient): Result<int32, CurveError> {
	const _max = try value.maxGradient.validate();
	return value.minGradient.validate();
}

export function times(this a: ParticleColor, b: ParticleColor): ParticleColor {
	return { r: a.r * b.r, g: a.g * b.g, b: a.b * b.b, a: a.a * b.a };
}
