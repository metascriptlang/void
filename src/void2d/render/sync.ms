import { refinePicture } from "../picture";
import { Scene2D, NodeRef, DrawKind, Changed, GraphicsMesh } from "../node";
import { shapeLabel, labelTexts, LabelText, refreshSelection, rowEnd } from "../labelText";
import { LineBox, LineShapes, LineWrap } from "../textLayout";
import { Transform2D } from "../types";
import { layerShown } from "./scan";

export function shapeIfChanged(s: Scene2D, i: int32): void {
	const payload: int32 = s.payloads[i];
	const shaped: LabelText = labelTexts[payload];
	if (!shaped.stale && !shaped.fontsChanged()) {
		refreshSelection(shaped);
		return;
	}
	shapeLabel(payload, shaped.text, shaped.style);
	let xMin: float32 = 0.0;
	let xMax: float32 = 0.0;
	for (const line of shaped.layout.lines) {
		if (line.x < xMin) { xMin = line.x; }
		if (line.x + line.width > xMax) { xMax = line.x + line.width; }
	}
	let yMin: float32 = 0.0;
	let yMax: float32 = shaped.layout.height;
	const shapes: LineShapes = shaped.lineShapes;
	for (let li: int32 = 0; li < (shapes.rowStarts.length as int32); li++) {
		const wrap: LineWrap = shapes.lines[li].wrap;
		const rowBase: int32 = shapes.rowStarts[li];
		for (let r: int32 = 0; r < (wrap.rows.length as int32); r++) {
			const k: int32 = 4 * r;
			if (wrap.ink[k] > wrap.ink[k + 2]) { continue; }
			const row: LineBox = shaped.layout.lines[rowBase + r];
			const dx: float32 = row.x - wrap.rows[r].x;
			const dy: float32 = row.top - wrap.rows[r].top;
			if (wrap.ink[k] + dx < xMin) { xMin = wrap.ink[k] + dx; }
			if (wrap.ink[k + 1] + dy < yMin) { yMin = wrap.ink[k + 1] + dy; }
			if (wrap.ink[k + 2] + dx > xMax) { xMax = wrap.ink[k + 2] + dx; }
			if (wrap.ink[k + 3] + dy > yMax) { yMax = wrap.ink[k + 3] + dy; }
		}
	}
	let rowsXMax: float32 = xMax;
	for (let li = 0; li < (shaped.layout.lines.length as int32); li++) {
		const end: float32 = shaped.layout.rowEnd(li);
		if (end > rowsXMax) { rowsXMax = end; }
	}
	s.bounds[i] = { xMin: xMin, yMin: yMin, xMax: xMax, yMax: yMax };
	shaped.rowsXMax = rowsXMax;
	shaped.stale = false;
	refreshSelection(shaped);
}

export function meshBounds(s: Scene2D, i: int32): void {
	const m: GraphicsMesh = s.meshes[s.payloads[i]];
	if (!m.stale) { return; }
	let xMin: float32 = 1e30;
	let yMin: float32 = 1e30;
	let xMax: float32 = -1e30;
	let yMax: float32 = -1e30;
	for (let mi: int32 = 0; mi + 8 <= (m.mesh.length as int32); mi += 8) {
		const mx: float32 = m.mesh[mi];
		const my: float32 = m.mesh[mi + 1];
		if (mx < xMin) { xMin = mx; }
		if (my < yMin) { yMin = my; }
		if (mx > xMax) { xMax = mx; }
		if (my > yMax) { yMax = my; }
	}
	if (xMin > xMax) { xMin = 0.0; xMax = 0.0; yMin = 0.0; yMax = 0.0; }
	s.bounds[i] = { xMin: xMin, yMin: yMin, xMax: xMax, yMax: yMax };
	m.vertexCount = m.indices.length as int32;
	m.stale = false;
}

function syncRow(s: Scene2D, i: int32, parentWorld: Transform2D, parentChanged: boolean): void {
	const worldChanged: boolean = parentChanged || s.changed[i].has(Changed.Local);
	if (worldChanged) {
		s.worlds[i] = parentWorld * s.localMatrices[i];
	}
	if (s.kinds[i] === DrawKind.Label) { shapeIfChanged(s, i); }
	if (s.kinds[i] === DrawKind.Graphics) { refinePicture(s, i); meshBounds(s, i); }
	const inner: Transform2D = s.childWorld(i);
	for (let k: int32 = 0; k < (s.children[i].length as int32); k++) {
		syncRow(s, s.children[i][k], inner, worldChanged);
	}
}

export function sync(this n: NodeRef, parentWorld: Transform2D, parentChanged: boolean): void {
	syncRow(n.scene, n.liveRow("sync"), parentWorld, parentChanged);
}

export function syncOrder(this s: Scene2D, view: Transform2D, viewChanged: boolean): void {
	for (let p: int32 = 0; p < (s.order.length as int32); p++) {
		const i: int32 = s.order[p];
		const up: int32 = s.parents[i];
		const parentMoved: boolean = p == 0 ? viewChanged : s.moved[up];
		const moved: boolean = parentMoved || s.changed[i].has(Changed.Local);
		if (moved) {
			s.worlds[i] = (p == 0 ? view : s.childWorld(up)) * s.localMatrices[i];
		}
		s.moved[i] = moved;
		if (s.kinds[i] === DrawKind.Label) { shapeIfChanged(s, i); }
		if (s.kinds[i] === DrawKind.Graphics) { refinePicture(s, i); meshBounds(s, i); }
	}
}

// syncOrder over the layers an added view with worlds of its own draws; the primary view syncs
// every row, because queries and the views that share its worlds read them.
export function syncShown(this s: Scene2D, view: Transform2D, viewChanged: boolean): void {
	const n: int32 = s.order.length as int32;
	let p: int32 = 0;
	while (p < n) {
		const i: int32 = s.order[p];
		if (!layerShown(s, i)) {
			p = s.orderEnd[p];
		} else {
			const up: int32 = s.parents[i];
			const parentMoved: boolean = p == 0 ? viewChanged : s.moved[up];
			const moved: boolean = parentMoved || s.changed[i].has(Changed.Local);
			if (moved) {
				s.worlds[i] = (p == 0 ? view : s.childWorld(up)) * s.localMatrices[i];
			}
			s.moved[i] = moved;
			if (s.kinds[i] === DrawKind.Label) { shapeIfChanged(s, i); }
			if (s.kinds[i] === DrawKind.Graphics) { refinePicture(s, i); meshBounds(s, i); }
			p = p + 1;
		}
	}
}
