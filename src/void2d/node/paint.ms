import { Color, Smooth } from "../types";
import { BlendMode } from "../../gpu/state";
import { Mat4 } from "../../math/math3d";
import { NO_COLOR_MATRIX } from "../effect";
import { Changed, NO_COLOR_MATRIX_ROW, Paint2D } from "./records";
import { Scene2D } from "./store";
import { NodeRef, liveRow, markChanged } from "./nodeRef";

export function paint(this n: NodeRef): Paint2D { return n.scene.paints[n.liveRow("paint")]; }

function stopOnMovedColorMatrix(): void {
	console.log("void2d: setPaint cannot move a node's color matrix row; " +
		"setColorMatrix sets the matrix");
	unreachable;
}

function stopOnMovedShader(): void {
	console.log("void2d: setPaint cannot move a node's shader row; setShader sets the shader");
	unreachable;
}

export function putPaint(this s: Scene2D, i: int32, p: Paint2D): void {
	if (s.paints[i] == p) { return; }
	if (p.colorMatrixRow != s.paints[i].colorMatrixRow) { stopOnMovedColorMatrix(); }
	if (p.shaderRow != s.paints[i].shaderRow) { stopOnMovedShader(); }
	s.paints[i] = p;
	s.markChanged(i, Changed.Paint);
}

export function setPaint(this n: NodeRef, p: Paint2D): NodeRef {
	n.scene.putPaint(n.liveRow("setPaint"), p);
	return n;
}

export function setColor(this n: NodeRef, c: Color): NodeRef {
	const i: int32 = n.liveRow("setColor");
	n.scene.putPaint(i, { ...n.scene.paints[i], color: c });
	return n;
}

export function setAlpha(this n: NodeRef, alpha: float32): NodeRef {
	const i: int32 = n.liveRow("setAlpha");
	n.scene.putPaint(i, { ...n.scene.paints[i], alpha: alpha });
	return n;
}

export function setColorAdd(this n: NodeRef, c: Color): NodeRef {
	const i: int32 = n.liveRow("setColorAdd");
	n.scene.putPaint(i, { ...n.scene.paints[i], colorAdd: c });
	return n;
}

export function setColorKey(this n: NodeRef, c: Color): NodeRef {
	const i: int32 = n.liveRow("setColorKey");
	n.scene.putPaint(i, { ...n.scene.paints[i], colorKey: c });
	return n;
}

export function setBlend(this n: NodeRef, blend: BlendMode): NodeRef {
	const i: int32 = n.liveRow("setBlend");
	n.scene.putPaint(i, { ...n.scene.paints[i], blend: blend });
	return n;
}

export function setSmooth(this n: NodeRef, smooth: Smooth): NodeRef {
	const i: int32 = n.liveRow("setSmooth");
	n.scene.putPaint(i, { ...n.scene.paints[i], smooth: smooth });
	return n;
}

export function setTileWrap(this n: NodeRef, wrap: boolean): NodeRef {
	const i: int32 = n.liveRow("setTileWrap");
	n.scene.putPaint(i, { ...n.scene.paints[i], tileWrap: wrap });
	return n;
}

function claimColorMatrix(this s: Scene2D, m: Mat4): int32 {
	const free: int32 = s.freeColorMatrices.length as int32;
	if (free > 0) {
		const row: int32 = s.freeColorMatrices[free - 1];
		s.freeColorMatrices.pop();
		s.colorMatrices[row] = m;
		return row;
	}
	s.colorMatrices.push(m);
	return (s.colorMatrices.length as int32) - 1;
}

export function setColorMatrix(this n: NodeRef, m: Mat4): NodeRef {
	const i: int32 = n.liveRow("setColorMatrix");
	const s: Scene2D = n.scene;
	const row: int32 = s.paints[i].colorMatrixRow;
	if (m == NO_COLOR_MATRIX) {
		if (row == NO_COLOR_MATRIX_ROW) { return n; }
		s.freeColorMatrices.push(row);
		s.paints[i] = { ...s.paints[i], colorMatrixRow: NO_COLOR_MATRIX_ROW };
	} else if (row == NO_COLOR_MATRIX_ROW) {
		s.paints[i] = { ...s.paints[i], colorMatrixRow: s.claimColorMatrix(m) };
	} else {
		if (s.colorMatrices[row] == m) { return n; }
		s.colorMatrices[row] = m;
	}
	s.markChanged(i, Changed.Paint);
	return n;
}

export function colorMatrix(this n: NodeRef): Mat4 {
	return n.scene.colorMatrixOf(n.liveRow("colorMatrix"));
}

export function colorMatrixOf(this s: Scene2D, i: int32): Mat4 {
	const row: int32 = s.paints[i].colorMatrixRow;
	return row == NO_COLOR_MATRIX_ROW ? NO_COLOR_MATRIX : s.colorMatrices[row];
}
