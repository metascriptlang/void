// Void Math — float32 scalar functions

export const PI: float32 = 3.141592653589793;
export const TAU: float32 = 6.283185307179586;

@inline export function sinf(x: float32): float32 {
	return Math.sin(x as float64) as float32;
}

@inline export function cosf(x: float32): float32 {
	return Math.cos(x as float64) as float32;
}

@inline export function sqrtf(x: float32): float32 {
	return Math.sqrt(x as float64) as float32;
}

@inline export function atan2f(y: float32, x: float32): float32 {
	return Math.atan2(y as float64, x as float64) as float32;
}

@inline export function absf(x: float32): float32 {
	return x < 0.0 ? -x : x;
}
