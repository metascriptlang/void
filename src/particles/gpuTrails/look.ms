import { Vec3f, Vec4f, vec3f, vec4f } from "../../shader/std";
import { unitDraw } from "../curve";
import { GRADIENT_FIXED, keyColorMix, segmentValue } from "../curveRows";
import { DRAW_TRAIL_LOOK, TrailEnd, trailShare, trailU, trailWidth } from "../trailBlock";
import { TrailBindings } from "./bindings";

function mixed(a: Vec4f, c: Vec4f, u: float32): Vec4f {
	return vec4f(
		a.x + (c.x - a.x) * u, a.y + (c.y - a.y) * u, a.z + (c.z - a.z) * u, a.w + (c.w - a.w) * u,
	);
}

function curveAt(b: TrailBindings, at: int32, t: float32): float32 {
	const head = b.tables.rows[at];
	if (!(t > head.x)) { return head.y; }
	if (!(t < head.z)) { return head.w; }
	const n = b.tables.rows[at + 1].x as int32;
	let i: int32 = 0;
	while (i + 1 < n && b.tables.rows[at + 5 + i * 3].x <= t) { i = i + 1; }
	const k = at + 2 + i * 3;
	return segmentValue(b.tables.rows[k], b.tables.rows[k + 1], b.tables.rows[k + 2], t);
}

// A MinMaxCurve of simTables.ms, its two curves read by one loop so the kernel holds curveAt once.
function widthAt(b: TrailBindings, at: int32, t: float32, r: float32): float32 {
	const head = b.tables.rows[at];
	if (head.x == 0.0) { return head.y; }
	if (head.x == 3.0) { return head.z + (head.y - head.z) * r; }
	let high: float32 = 0.0;
	let low: float32 = 0.0;
	const curves: int32 = head.x == 1.0 ? 1 : 2;
	for (let i: int32 = 0; i < curves; i++) {
		const v = curveAt(b, i == 0 ? at + 1 : head.w as int32, t);
		if (i == 0) { high = v; } else { low = v; }
	}
	if (head.x == 1.0) { return high * head.y; }
	return (low + (high - low) * r) * head.y;
}

function gradientAt(b: TrailBindings, at: int32, t: float32): Vec4f {
	const head = b.tables.rows[at];
	const colors = head.x as int32;
	let rgb = vec3f(1.0, 1.0, 1.0);
	if (colors > 0) {
		rgb = b.tables.rows[at + 1].xyz;
		if (t > b.tables.rows[at + 1].w) {
			rgb = b.tables.rows[at + colors].xyz;
			for (let i: int32 = 1; i < colors; i++) {
				const right = b.tables.rows[at + 1 + i];
				if (t <= right.w) {
					const left = b.tables.rows[at + i];
					const span: float32 = right.w - left.w;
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
		alpha = b.tables.rows[base].x;
		if (t > b.tables.rows[base].y) {
			alpha = b.tables.rows[base + alphas - 1].x;
			for (let i: int32 = 1; i < alphas; i++) {
				const right = b.tables.rows[base + i];
				if (t <= right.y) {
					const left = b.tables.rows[base + i - 1];
					const span: float32 = right.y - left.y;
					const u: float32 = span > 0.0 ? (t - left.y) / span : 1.0;
					alpha = head.z == GRADIENT_FIXED ? right.x : left.x + (right.x - left.x) * u;
					break;
				}
			}
		}
	}
	return vec4f(rgb.x, rgb.y, rgb.z, alpha);
}

// A MinMaxGradient of simTables.ms, its two gradients read by one loop.
function colorAt(b: TrailBindings, at: int32, t: float32, r: float32): Vec4f {
	const head = b.tables.rows[at];
	if (head.x == 0.0) { return b.tables.rows[at + 2]; }
	if (head.x == 2.0) { return mixed(b.tables.rows[at + 1], b.tables.rows[at + 2], r); }
	const when: float32 = head.x == 4.0 ? r : t;
	const gradients: int32 = head.x == 3.0 ? 2 : 1;
	let color = vec4f(0.0, 0.0, 0.0, 0.0);
	for (let i: int32 = 0; i < gradients; i++) {
		const c = gradientAt(b, i == 0 ? head.y as int32 : head.z as int32, when);
		if (i == 0) { color = c; } else { color = mixed(c, color, r); }
	}
	return color;
}

// Vertex `k` of a chain of `n`, newest first, `s` along its `total`: trail.ms trailTint and
// finishChain for a particle of size `size` and colour `color` at `tN` of its lifetime.
export function endOf(
	b: TrailBindings, place: Vec3f, size: float32, color: Vec4f, tN: float32, seed: uint32,
	s: float32, total: float32, k: float32, n: float32, travelled: float32,
): TrailEnd {
	const share = trailShare(s, total);
	const r = unitDraw(seed, DRAW_TRAIL_LOOK);
	let look = vec4f(1.0, 1.0, 1.0, 1.0);
	if (b.params.modes.w == 1.0) { look = color; }
	for (let g: int32 = 0; g < 2; g++) {
		const row: float32 = g == 0 ? b.params.looks.y : b.params.looks.z;
		look = look * colorAt(b, row as int32, g == 0 ? tN : share, g == 0 ? 0.0 : r);
	}
	return {
		place,
		width: trailWidth(widthAt(b, b.params.looks.x as int32, share, r), size, b.params.modes.z),
		color: look,
		u: trailU(b.params.modes.x, b.params.modes.y, share, s, k, n, travelled),
	};
}
