import { StepBindings, tableRow } from "../stepBindings";
import { unitDraw } from "../curve";
import { EACH_STEP } from "../simTables";
import { Vec3f, Vec4f, vec2i, vec2u, vec3f, vec4f } from "../../shader/std";
import { GRADIENT_FIXED, keyColorMix, segmentValue } from "../curveRows";

// The tables of simTables.ms, read as curve.ms evaluates T0's compiled curves and gradients, row
// for row.
function tableCurve(b: StepBindings, at: int32, t: float32): float32 {
	const head = tableRow(b, at);
	if (!(t > head.x)) { return head.y; }
	if (!(t < head.z)) { return head.w; }
	const n = tableRow(b, at + 1).x as int32;
	let i: int32 = 0;
	while (i + 1 < n && tableRow(b, at + 5 + i * 3).x <= t) { i = i + 1; }
	const k = at + 2 + i * 3;
	return segmentValue(tableRow(b, k), tableRow(b, k + 1), tableRow(b, k + 2), t);
}

// MinMaxCurve.Evaluate (curve.ms) over CurveMode's numbers.
export function tableMinMaxCurve(b: StepBindings, at: int32, t: float32, r: float32): float32 {
	const head = tableRow(b, at);
	if (head.x == 0.0) { return head.y; }
	if (head.x == 3.0) { return head.z + (head.y - head.z) * r; }
	let high: float32 = 0.0;
	let low: float32 = 0.0;
	const curves: int32 = head.x == 1.0 ? 1 : 2;
	for (let i = 0; i < curves; i++) {
		const v = tableCurve(b, i == 0 ? at + 1 : head.w as int32, t);
		if (i == 0) { high = v; } else { low = v; }
	}
	if (head.x == 1.0) { return high * head.y; }
	return (low + (high - low) * r) * head.y;
}

function tableGradient(b: StepBindings, at: int32, t: float32): Vec4f {
	const head = tableRow(b, at);
	const colors = head.x as int32;
	let rgb = vec3f(1.0, 1.0, 1.0);
	if (colors > 0) {
		const first = tableRow(b, at + 1);
		rgb = first.xyz;
		if (t > first.w) {
			rgb = tableRow(b, at + colors).xyz;
			for (let i = 1; i < colors; i++) {
				const right = tableRow(b, at + 1 + i);
				if (t <= right.w) {
					const left = tableRow(b, at + i);
					const span = right.w - left.w;
					const u: float32 = span > 0.0 ? (t - left.w) / span : 1.0;
					if (head.z == GRADIENT_FIXED) {
						rgb = right.xyz;
					} else {
						rgb = keyColorMix(left.xyz, right.xyz, u, head.z, head.w);
					}
					break;
				}
			}
		}
	}
	const alphas = head.y as int32;
	const base = at + 1 + colors;
	let alpha: float32 = 1.0;
	if (alphas > 0) {
		const first = tableRow(b, base);
		alpha = first.x;
		if (t > first.y) {
			alpha = tableRow(b, base + alphas - 1).x;
			for (let i = 1; i < alphas; i++) {
				const right = tableRow(b, base + i);
				if (t <= right.y) {
					const left = tableRow(b, base + i - 1);
					const span = right.y - left.y;
					const u: float32 = span > 0.0 ? (t - left.y) / span : 1.0;
					alpha = head.z == GRADIENT_FIXED ? right.x : left.x + (right.x - left.x) * u;
					break;
				}
			}
		}
	}
	return vec4f(rgb.x, rgb.y, rgb.z, alpha);
}

function lerp4(a: Vec4f, c: Vec4f, u: float32): Vec4f {
	return vec4f(
		a.x + (c.x - a.x) * u, a.y + (c.y - a.y) * u, a.z + (c.z - a.z) * u,
		a.w + (c.w - a.w) * u,
	);
}

// MinMaxGradient.Evaluate (curve.ms) over GradientKind's numbers.
export function tableMinMaxGradient(b: StepBindings, at: int32, t: float32, r: float32): Vec4f {
	const head = tableRow(b, at);
	if (head.x == 0.0) { return tableRow(b, at + 2); }
	if (head.x == 2.0) { return lerp4(tableRow(b, at + 1), tableRow(b, at + 2), r); }
	let high = vec4f(0.0, 0.0, 0.0, 0.0);
	let low = vec4f(0.0, 0.0, 0.0, 0.0);
	const gradients: int32 = head.x == 3.0 ? 2 : 1;
	for (let i = 0; i < gradients; i++) {
		const c = tableGradient(b, (i == 0 ? head.y : head.z) as int32, head.x == 4.0 ? r : t);
		if (i == 0) { high = c; } else { low = c; }
	}
	return head.x == 3.0 ? lerp4(low, high, r) : high;
}

// The value of ask `q` (simTables.ms), read at the one of the loop's `times` it names; `fresh`
// seeds a draw made anew each step.
export function asked(
	b: StepBindings, q: Vec4f, seed: uint32, fresh: uint32, times: Vec3f,
): float32 {
	const t: float32 = q.z == 1.0 ? times.y : (q.z == 2.0 ? times.z : times.x);
	const salt = vec2u(vec2i(q.w as int32, 0)).x / 2;
	let r: float32 = 0.0;
	if (salt > 0) { r = unitDraw(q.z == EACH_STEP ? fresh : seed, salt); }
	return tableMinMaxCurve(b, q.x as int32, t, r);
}

export function givesAll(q: Vec4f): boolean {
	return vec2u(vec2i(q.w as int32, 0)).x % 2 == 1;
}
