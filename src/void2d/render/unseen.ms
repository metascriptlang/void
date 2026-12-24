import { Scene2D } from "../node";
import { NO_SHADER } from "../displayList";
import { Color, FilterKind } from "../types";
import { BlendMode } from "../../gpu/state";
import { Mat4 } from "../../math/math3d";

function writesWhereSourceIsEmpty(blend: BlendMode): boolean {
	return blend == BlendMode.None || blend == BlendMode.Multiply || blend == BlendMode.Min;
}

function raisesAlpha(matrix: Mat4, add: Color): boolean {
	return add.a != 0.0 || matrix.m14 != 0.0 || matrix.m24 != 0.0 || matrix.m34 != 0.0;
}

export function rowUnseen(s: Scene2D, i: int32, alpha: float32): boolean {
	return alpha == 0.0 && !writesWhereSourceIsEmpty(s.paints[i].blend) &&
		s.shaderOf(i) == NO_SHADER && !raisesAlpha(s.colorMatrixOf(i), s.paints[i].colorAdd);
}

export function filteredUnseen(s: Scene2D, i: int32, alpha: float32): boolean {
	if (alpha != 0.0 || writesWhereSourceIsEmpty(s.paints[i].blend)) { return false; }
	const last: int32 = (s.filters[i].steps.length as int32) - 1;
	return last < 0 || s.filters[i].steps[last].kind !== FilterKind.ColorMatrix ||
		!raisesAlpha(s.filters[i].steps[last].matrix, s.filters[i].steps[last].color);
}
