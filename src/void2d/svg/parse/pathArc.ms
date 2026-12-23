import { floatToInt } from "../text";
import { absf, NSVG_PI, sqrtf } from "../xform";
import { Parser } from "./state";
import { lineTo, cubicBezTo } from "./outline";
import { Pen } from "./pathCommand";

function sqr(x: float32): float32 {
	const r: float32 = x * x;
	return r;
}

function vmag(x: float32, y: float32): float32 {
	const sum: float32 = x * x + y * y;
	return sqrtf(sum);
}

function vecrat(ux: float32, uy: float32, vx: float32, vy: float32): float32 {
	const dot: float32 = ux * vx + uy * vy;
	const magnitude: float32 = vmag(ux, uy) * vmag(vx, vy);
	const r: float32 = dot / magnitude;
	return r;
}

function vecang(ux: float32, uy: float32, vx: float32, vy: float32): float32 {
	let r = vecrat(ux, uy, vx, vy);
	if (r < -1.0) {
		r = -1.0;
	}
	if (r > 1.0) {
		r = 1.0;
	}
	const left: float32 = ux * vy;
	const right: float32 = uy * vx;
	const sign: float32 = left < right ? -1.0 : 1.0;
	const angle: float32 = Math.acos(r as float64) as float32;
	const result: float32 = sign * angle;
	return result;
}

// The handle length of each of `ndivs` equal cubic pieces of a sweep of `da`, signed with it.
function arcKappa(da: float32, ndivs: int32): float32 {
	let hda: float32 = da / (ndivs as float32) / 2.0;
	if (hda < 0.001 && hda > -0.001) {
		hda = hda * 0.5;
	} else {
		const cosHda: float32 = Math.cos(hda as float64) as float32;
		const sinHda: float32 = Math.sin(hda as float64) as float32;
		hda = (1.0 - cosHda) / sinHda;
	}
	const kappa: float32 = absf((4.0 / 3.0) * hda);
	return da < 0.0 ? -kappa : kappa;
}

// The ellipse arc of radii rx, ry from angle a1 over da, placed by t.
function arcCurves(
	p: Parser,
	rx: float32,
	ry: float32,
	a1: float32,
	da: float32,
	t: float32[],
): void {
	const divs: float32 = absf(da) / (NSVG_PI * 0.5) + 1.0;
	const ndivs: int32 = floatToInt(divs);
	const kappa = arcKappa(da, ndivs);
	let px: float32 = 0.0;
	let py: float32 = 0.0;
	let ptanx: float32 = 0.0;
	let ptany: float32 = 0.0;
	for (let i: int32 = 0; i <= ndivs; i++) {
		const fraction: float32 = (i as float32) / (ndivs as float32);
		const a: float32 = a1 + da * fraction;
		const dx: float32 = Math.cos(a as float64) as float32;
		const dy: float32 = Math.sin(a as float64) as float32;
		const ex: float32 = dx * rx;
		const ey: float32 = dy * ry;
		const x: float32 = ex * t[0] + ey * t[2] + t[4];
		const y: float32 = ex * t[1] + ey * t[3] + t[5];
		const tx0: float32 = -dy * rx * kappa;
		const ty0: float32 = dx * ry * kappa;
		const tanx: float32 = tx0 * t[0] + ty0 * t[2];
		const tany: float32 = tx0 * t[1] + ty0 * t[3];
		if (i > 0) {
			cubicBezTo(p, px + ptanx, py + ptany, x - tanx, y - tany, x, y);
		}
		px = x;
		py = y;
		ptanx = tanx;
		ptany = tany;
	}
}

export function pathArcTo(p: Parser, pen: Pen, args: float32[], rel: boolean): void {
	let rx: float32 = absf(args[0]);
	let ry: float32 = absf(args[1]);
	const rotx: float32 = (args[2] / 180.0) * NSVG_PI;
	const fa = (absf(args[3]) as float64) > 1e-6;
	const fs = (absf(args[4]) as float64) > 1e-6;
	const x1 = pen.cpx;
	const y1 = pen.cpy;
	let x2: float32 = 0.0;
	let y2: float32 = 0.0;
	if (rel) {
		x2 = pen.cpx + args[5];
		y2 = pen.cpy + args[6];
	} else {
		x2 = args[5];
		y2 = args[6];
	}

	const dx: float32 = x1 - x2;
	const dy: float32 = y1 - y2;
	let d: float32 = sqrtf(dx * dx + dy * dy);
	if (d < 0.000001 || rx < 0.000001 || ry < 0.000001) {
		lineTo(p, x2, y2);
		pen.cpx = x2;
		pen.cpy = y2;
		return;
	}

	const sinrx: float32 = Math.sin(rotx as float64) as float32;
	const cosrx: float32 = Math.cos(rotx as float64) as float32;

	const x1p: float32 = (cosrx * dx) / 2.0 + (sinrx * dy) / 2.0;
	const y1p: float32 = (-sinrx * dx) / 2.0 + (cosrx * dy) / 2.0;
	d = sqr(x1p) / sqr(rx) + sqr(y1p) / sqr(ry);
	if (d > 1) {
		d = sqrtf(d);
		rx = rx * d;
		ry = ry * d;
	}
	let s: float32 = 0.0;
	let sa: float32 = sqr(rx) * sqr(ry) - sqr(rx) * sqr(y1p) - sqr(ry) * sqr(x1p);
	const sb: float32 = sqr(rx) * sqr(y1p) + sqr(ry) * sqr(x1p);
	if (sa < 0.0) {
		sa = 0.0;
	}
	if (sb > 0.0) {
		const ratio: float32 = sa / sb;
		s = sqrtf(ratio);
	}
	if (fa == fs) {
		s = -s;
	}
	const cxp: float32 = (s * rx * y1p) / ry;
	const cyp: float32 = (s * -ry * x1p) / rx;

	const cx: float32 = (x1 + x2) / 2.0 + cosrx * cxp - sinrx * cyp;
	const cy: float32 = (y1 + y2) / 2.0 + sinrx * cxp + cosrx * cyp;

	const ux: float32 = (x1p - cxp) / rx;
	const uy: float32 = (y1p - cyp) / ry;
	const vx: float32 = (-x1p - cxp) / rx;
	const vy: float32 = (-y1p - cyp) / ry;
	const a1: float32 = vecang(1.0, 0.0, ux, uy);
	let da: float32 = vecang(ux, uy, vx, vy);

	if (!fs && da > 0) {
		da = da - 2 * NSVG_PI;
	} else if (fs && da < 0) {
		da = da + 2 * NSVG_PI;
	}

	if (da != da) {
		p.refusal = "a path arc whose numbers overflow";
		pen.cpx = x2;
		pen.cpy = y2;
		return;
	}
	arcCurves(p, rx, ry, a1, da, [cosrx, sinrx, -sinrx, cosrx, cx, cy]);
	pen.cpx = x2;
	pen.cpy = y2;
}
