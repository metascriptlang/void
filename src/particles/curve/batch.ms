import { SEGMENT_CUBIC, cubicValue, segmentValue } from "../curveRows";
import { CurveMode } from "./authored";
import {
	GradientMode, ParticleColorSpace, ParticleColor, ColorKey, AlphaKey, Gradient, GradientKind,
	MinMaxGradient, WHITE, mixRgb,
} from "./gradient";
import { CurveSegment, CompiledCurve, CompiledMinMaxCurve } from "./compiled";

// How many particles the batched evaluations below take at once: a loop over them vectorizes, where
// evaluate() is a call a particle. They give evaluate()'s values to the bit.
export const BATCH: int32 = 128;

function curveBatch(
	curve: Borrow<CompiledCurve>, t: Borrow<float32[BATCH]>, m: int32, ref out: float32[BATCH],
): void {
	for (let k = 0; k < m; k++) { out[k] = 0.0; }
	if (curve.empty) { return; }
	for (let i = 0; i < (curve.segments.length as int32); i++) {
		const seg: CurveSegment = curve.segments[i];
		const from: float32 = i == 0 ? Number.NEGATIVE_INFINITY as float32 : seg.a.x;
		if (seg.a.z != SEGMENT_CUBIC) {
			for (let k = 0; k < m; k++) {
				out[k] = from <= t[k] ? segmentValue(seg.a, seg.b, seg.c, t[k]) : out[k];
			}
			continue;
		}
		for (let k = 0; k < m; k++) {
			const at: float32 = t[k];
			const was: float32 = out[k];
			const value: float32 = cubicValue(seg.b, (at - seg.a.x) * seg.a.y);
			out[k] = from <= at ? value : was;
		}
	}
	const first: float32 = curve.first;
	const last: float32 = curve.last;
	const opening: float32 = curve.firstValue;
	const closing: float32 = curve.lastValue;
	for (let k = 0; k < m; k++) {
		const at: float32 = t[k];
		const was: float32 = out[k];
		const ended: float32 = !(at < last) ? closing : was;
		out[k] = !(at > first) ? opening : ended;
	}
}

export function evaluateBatch(
	value: Borrow<CompiledMinMaxCurve>, t: Borrow<float32[BATCH]>, r: Borrow<float32[BATCH]>,
	m: int32, ref out: float32[BATCH],
): void {
	const scalar: float32 = value.scalar;
	if (value.mode == CurveMode.Constant) {
		for (let k = 0; k < m; k++) { out[k] = scalar; }
		return;
	}
	if (value.mode == CurveMode.TwoConstants) {
		for (let k = 0; k < m; k++) {
			out[k] = value.minScalar + (scalar - value.minScalar) * r[k];
		}
		return;
	}
	curveBatch(value.maxCurve, t, m, out);
	if (value.mode == CurveMode.TwoCurves) {
		let low: float32[BATCH] = [0.0];
		curveBatch(value.minCurve, t, m, low);
		for (let k = 0; k < m; k++) { out[k] = low[k] + (out[k] - low[k]) * r[k]; }
	}
	for (let k = 0; k < m; k++) { out[k] = out[k] * scalar; }
}

// The four channels of a batch of colours.
export struct ColorBatch {
	r: float32[BATCH];
	g: float32[BATCH];
	b: float32[BATCH];
	a: float32[BATCH];
}

function mixChannel(
	ref out: float32[BATCH], from: float32, to: float32, held: Borrow<int32[BATCH]>,
	us: Borrow<float32[BATCH]>, m: int32,
): void {
	for (let k = 0; k < m; k++) {
		const was: float32 = out[k];
		const mixed: float32 = from + (to - from) * us[k];
		out[k] = held[k] != 0 ? mixed : was;
	}
}

function gradientBatch(
	g: Borrow<Gradient>, t: Borrow<float32[BATCH]>, m: int32, ref out: ColorBatch,
): void {
	let held: int32[BATCH] = [0];
	let us: float32[BATCH] = [0.0];
	const colors: int32 = g.colorKeys.length as int32;
	const first: ColorKey = colors > 0 ? g.colorKeys[0] : { color: WHITE, time: 0.0 };
	const start: float32 = first.time;
	const end: ParticleColor = colors > 0 ? g.colorKeys[colors - 1].color : WHITE;
	for (let k = 0; k < m; k++) {
		const before: boolean = t[k] <= start;
		out.r[k] = before ? first.color.r : end.r;
		out.g[k] = before ? first.color.g : end.g;
		out.b[k] = before ? first.color.b : end.b;
	}
	const steady: boolean = g.mode == GradientMode.Fixed
		|| g.mode == GradientMode.Blend && g.colorSpace != ParticleColorSpace.Linear;
	for (let i = 1; i < colors; i++) {
		const left: ColorKey = g.colorKeys[i - 1];
		const right: ColorKey = g.colorKeys[i];
		const span: float32 = right.time - left.time;
		const from: ParticleColor = g.mode == GradientMode.Fixed ? right.color : left.color;
		if (steady) {
			for (let k = 0; k < m; k++) {
				held[k] = (t[k] > left.time ? 1 : 0) & (t[k] <= right.time ? 1 : 0);
				us[k] = (t[k] - left.time) / span;
			}
			mixChannel(out.r, from.r, right.color.r, held, us, m);
			mixChannel(out.g, from.g, right.color.g, held, us, m);
			mixChannel(out.b, from.b, right.color.b, held, us, m);
		}
		for (let k = 0; !steady && k < m; k++) {
			if (!(t[k] > left.time && t[k] <= right.time)) { continue; }
			const mixed: ParticleColor = mixRgb(
				left.color, right.color, (t[k] - left.time) / span, g,
			);
			out.r[k] = mixed.r;
			out.g[k] = mixed.g;
			out.b[k] = mixed.b;
		}
	}
	const alphas: int32 = g.alphaKeys.length as int32;
	const opening: AlphaKey = alphas > 0 ? g.alphaKeys[0] : { alpha: 1.0, time: 0.0 };
	const closing: float32 = alphas > 0 ? g.alphaKeys[alphas - 1].alpha : 1.0;
	for (let k = 0; k < m; k++) { out.a[k] = t[k] <= opening.time ? opening.alpha : closing; }
	for (let i = 1; i < alphas; i++) {
		const left: AlphaKey = g.alphaKeys[i - 1];
		const right: AlphaKey = g.alphaKeys[i];
		const span: float32 = right.time - left.time;
		const from: float32 = g.mode == GradientMode.Fixed ? right.alpha : left.alpha;
		for (let k = 0; k < m; k++) {
			held[k] = (t[k] > left.time ? 1 : 0) & (t[k] <= right.time ? 1 : 0);
			us[k] = (t[k] - left.time) / span;
		}
		mixChannel(out.a, from, right.alpha, held, us, m);
	}
}

export function evaluateBatch(
	value: Borrow<MinMaxGradient>, t: Borrow<float32[BATCH]>, r: Borrow<float32[BATCH]>, m: int32,
	ref out: ColorBatch,
): void {
	if (value.mode == GradientKind.Color || value.mode == GradientKind.TwoColors) {
		const low: ParticleColor = value.mode == GradientKind.Color
			? value.maxColor : value.minColor;
		const high: ParticleColor = value.maxColor;
		for (let k = 0; k < m; k++) {
			const u: float32 = value.mode == GradientKind.Color ? 0.0 : r[k];
			out.r[k] = low.r + (high.r - low.r) * u;
			out.g[k] = low.g + (high.g - low.g) * u;
			out.b[k] = low.b + (high.b - low.b) * u;
			out.a[k] = low.a + (high.a - low.a) * u;
		}
		return;
	}
	if (value.mode == GradientKind.RandomColor) {
		gradientBatch(value.maxGradient, r, m, out);
		return;
	}
	gradientBatch(value.maxGradient, t, m, out);
	if (value.mode != GradientKind.TwoGradients) { return; }
	let low: ColorBatch = { r: [0.0], g: [0.0], b: [0.0], a: [0.0] };
	gradientBatch(value.minGradient, t, m, low);
	for (let k = 0; k < m; k++) {
		out.r[k] = low.r[k] + (out.r[k] - low.r[k]) * r[k];
		out.g[k] = low.g[k] + (out.g[k] - low.g[k]) * r[k];
		out.b[k] = low.b[k] + (out.b[k] - low.b[k]) * r[k];
		out.a[k] = low.a[k] + (out.a[k] - low.a[k]) * r[k];
	}
}
