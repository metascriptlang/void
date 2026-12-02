export struct Color {
	r: float32;
	g: float32;
	b: float32;
	a: float32;
}

export function rgba(r: float32, g: float32, b: float32, a: float32): Color {
	return { r: r, g: g, b: b, a: a };
}
