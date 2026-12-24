import { Color, rgba } from "../types";

// A filter target always starts empty: what is not drawn into it must not composite.
export const transparent: Color = rgba(0.0, 0.0, 0.0, 0.0);

export function faded(this c: Color, alpha: float32): Color {
	return rgba(c.r, c.g, c.b, c.a * alpha);
}
