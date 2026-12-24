import { Color, rgba } from "../../src/void2d/types";

function channel(p: float32, q: float32, t0: float32): float32 {
	let t: float32 = t0;
	if (t < 0.0) { t = t + 1.0; }
	if (t > 1.0) { t = t - 1.0; }
	if (t < 1.0 / 6.0) { return p + (q - p) * 6.0 * t; }
	if (t < 0.5) { return q; }
	if (t < 2.0 / 3.0) { return p + (q - p) * (2.0 / 3.0 - t) * 6.0; }
	return p;
}

export function hsl(hue: float32, s: float32, l: float32): Color {
	const q: float32 = l < 0.5 ? l * (1.0 + s) : l + s - l * s;
	const p: float32 = 2.0 * l - q;
	const h: float32 = hue / 360.0;
	return rgba(channel(p, q, h + 1.0 / 3.0), channel(p, q, h), channel(p, q, h - 1.0 / 3.0), 1.0);
}
