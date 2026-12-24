import { Homography2D, homographyOfMatrix3d, identityHomography } from "../homography";
import { NodeRef, liveRow, putProjection } from "./nodeRef";
import { stop } from "../stop";

function stopOnMatrix3d(what: string): void {
	stop(`setTransform3d ${what}`);
}

// CSS transform-style flat (CSS Transforms 2 §6): the subtree is flattened into the node's plane,
// then the plane is transformed by `m`, a CSS matrix3d of 16 numbers in column-major order in the
// node's local points (origin at its top-left, before its pivot); null is no transform. A plane
// with perspective draws through a target and composites as one quad, as Chromium's cc draws a
// render surface through its RenderPassDrawQuad; the part at w <= 0 is clipped away, drawn and hit
// nowhere.
export function setTransform3d(this n: NodeRef, m: Readonly<Span<float64>> | null): NodeRef {
	const i: int32 = n.liveRow("setTransform3d");
	if (m === null) {
		n.scene.putProjection(i, identityHomography());
		return n;
	}
	const matrix: Readonly<Span<float64>> = m as Readonly<Span<float64>>;
	if ((matrix.length as int32) != 16) {
		stopOnMatrix3d(`takes 16 numbers, column-major, given ${matrix.length}`);
	}
	for (let k: int32 = 0; k < 16; k++) {
		if (!Number.isFinite(matrix[k])) {
			stopOnMatrix3d(`takes finite numbers; number ${k} is ${matrix[k]}`);
		}
	}
	const h: Homography2D = homographyOfMatrix3d(matrix);
	const narrowed: float32[9] = [h.a, h.b, h.c, h.d, h.tx, h.ty, h.g, h.h, h.i];
	for (const v of narrowed) {
		if (!Number.isFinite(v as float64)) {
			stopOnMatrix3d(`takes numbers a float32 holds; one is past it and became ${v}`);
		}
	}
	if (h.g == 0.0 && h.h == 0.0 && h.i == 0.0) {
		stopOnMatrix3d("maps the whole plane to w = 0 (numbers 3, 7 and 15 are zero), " +
			"so no point of it has a place on the screen");
	}
	n.scene.putProjection(i, h);
	return n;
}

export function projection(this n: NodeRef): Homography2D {
	return n.scene.projections[n.liveRow("projection")];
}
