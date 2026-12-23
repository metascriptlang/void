export function cosf(x: float32): float32 {
	return Math.cos(x as float64) as float32;
}

export function sinf(x: float32): float32 {
	return Math.sin(x as float64) as float32;
}

export function atan2f(y: float32, x: float32): float32 {
	return Math.atan2(y as float64, x as float64) as float32;
}

export function acosf(x: float32): float32 {
	return Math.acos(x as float64) as float32;
}

export function ceilf(x: float32): float32 {
	return Math.ceil(x as float64) as float32;
}

// nsvg__roundf: x + 0.5 is a double in the C and floorf takes it back as a float.
export function roundf(x: float32): float32 {
	if (x >= 0) {
		const up: float32 = ((x as float64) + 0.5) as float32;
		return Math.floor(up as float64) as float32;
	}
	const down: float32 = ((x as float64) - 0.5) as float32;
	return Math.ceil(down as float64) as float32;
}

export function clampf(a: float32, mn: float32, mx: float32): float32 {
	if (a != a) {
		return mn;
	}
	return a < mn ? mn : a > mx ? mx : a;
}

export function fmodf(a: float32, b: float32): float32 {
	return ((a as float64) % (b as float64)) as float32;
}
