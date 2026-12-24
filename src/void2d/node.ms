import { Tile } from "./types";
import { FlexStyle, LayoutMeasure, YGNode, freeLayoutTreeAt } from "../../../yoga/src/index";
import { NO_BOX_STYLE, releaseBoxStyle } from "./boxStyle";
import { NO_LABEL_TEXT, releaseLabelText, releaseLabelGlyphs } from "./labelText";
import { releaseIconPlacement, releaseIconTile } from "./icon";
import { NO_IMAGE_STYLE, releaseImageStyle } from "./imageStyle";
import { DrawKind, Changed, NO_COLOR_MATRIX_ROW, NO_SHADER_ROW, Order2D } from "./node/records";
import { NO_NODE_2D, NO_PAYLOAD, Scene2D } from "./node/store";
import { NodeRef, refOf, liveRow, markChanged, setPosition } from "./node/nodeRef";
import { defaultPaint, noLayout } from "./node/rows";
import { setSize } from "./node/content";
import { dropPictureMask } from "./node/graphics";

export {
	DrawKind,
	Changed,
	NO_COLOR_MATRIX_ROW,
	NO_SHADER_ROW,
	NO_FRAME,
	ALL_TILES,
	Local2D,
	Paint2D,
	Content2D,
	Order2D,
	Layout2D,
	Scroll2D,
	AnimFrames,
	GraphicsMesh,
	TileCell,
	TileGroupRow,
} from "./node/records";
export {
	NO_NODE_2D,
	NO_SLOT,
	NodeId2D,
	Enclosure,
	LaneFrame,
	View2D,
	Scene2D,
	holdsView,
	requireOpen,
	nodeCount,
} from "./node/store";
export {
	NodeRef,
	planar,
	projected,
	refOf,
	isLive,
	liveRow,
	markChanged,
	kind,
	local,
	setLocal,
	setX,
	setY,
	setPosition,
	at,
	move,
	setRotation,
	rotate,
	setScale,
	scale,
	setScaleX,
	setScaleY,
	setPivot,
} from "./node/nodeRef";
export { setTransform3d, projection } from "./node/transform3d";
export { retryRefused, refreshOrder, parkOutside, clearChanges, settleTiles } from "./node/changes";
export { newRow, group } from "./node/rows";
export {
	paint,
	setPaint,
	setColor,
	setAlpha,
	setColorAdd,
	setColorKey,
	setColorMatrix,
	colorMatrix,
	colorMatrixOf,
	setBlend,
	setSmooth,
	setTileWrap,
} from "./node/paint";
export { setShader, clearShader, shaderOf, shaderTexturesAt, shaderBlockAt } from "./node/shader";
export { filterChain, setFilter, asMaskFilter, shaderFilter, setFilters } from "./node/filters";
export {
	content,
	setContent,
	setSize,
	icon,
	setIcon,
	scaleGrid,
	GRID_REPEATS_BORDERS,
	GRID_REPEATS_CENTER,
	setGridRepeat,
	underline,
	selection,
} from "./node/content";
export { setTile, tileGroup, setTiles, appendTiles, setRange, count } from "./node/tiles";
export { dropPictureMask, graphics, clear } from "./node/graphics";
export { rect, setBoxStyle, setBackground, clearBackground } from "./node/box";
export { sprite, setImageStyle, imageStyleOf } from "./node/image";
export {
	frameIndex,
	frameDelayMs,
	advanceAnim,
	animDueSeconds,
	anim,
	animFrames,
	setFrame,
	setFrameDelays,
	setFrames,
	setFps,
	setSpeed,
	setLooping,
	setPaused,
} from "./node/anim";
export {
	mask,
	scroll,
	scrollScope,
	maskRounded,
	setMaskRadii,
	setScrollX,
	setScrollY,
	scrollTo,
	scrollBy,
	setScrollBounds,
	childWorld,
	childWorldOf,
	ownScroll,
} from "./node/mask";
export { setHitShape, localToGlobal, globalToLocal } from "./node/points";
export {
	labelRow,
	label,
	text,
	textStyle,
	setText,
	setTextStyle,
	setFont,
	setTextAlign,
	setLetterSpacing,
	setLineSpacing,
	setLineHeight,
	setMaxWidth,
	setTextRuns,
	setShapingBreaks,
	setCellWidths,
	setConstraintWidths,
	setTextDirection,
	textDirection,
	setTruncate,
	setMaxLines,
	setHangingIndent,
	setWordBreak,
	SelectionRange,
	setSelectionRange,
	setHighlights,
	setCursorIndex,
	setCursorBlinkTime,
	setForceWidth,
	setOutline,
} from "./node/label";
export { TextHighlight } from "./labelText";

const LAST_GENERATION: int32 = 2147483647;
const NO_FRAMES: Tile[] = [];

export function order(this n: NodeRef): Order2D { return n.scene.orders[n.liveRow("order")]; }

function putOrder(this s: Scene2D, i: int32, o: Order2D): void {
	if (s.orders[i] == o) { return; }
	const restack: boolean = s.orders[i].zIndex != o.zIndex;
	s.orders[i] = o;
	s.markChanged(i, Changed.Order);
	const parent: int32 = s.parents[i];
	if (restack && parent != NO_NODE_2D) {
		for (let k: int32 = 0; k < (s.children[parent].length as int32); k++) {
			if (s.children[parent][k] == i) { s.settle(parent, k); break; }
		}
		s.markChanged(parent, Changed.Tree);
		s.structureChanged = true;
	}
}

export function setOrder(this n: NodeRef, o: Order2D): NodeRef {
	n.scene.putOrder(n.liveRow("setOrder"), o);
	return n;
}

export function setVisible(this n: NodeRef, visible: boolean): NodeRef {
	const i: int32 = n.liveRow("setVisible");
	n.scene.putOrder(i, { ...n.scene.orders[i], visible: visible });
	return n;
}

export function setZIndex(this n: NodeRef, zIndex: int32): NodeRef {
	const i: int32 = n.liveRow("setZIndex");
	n.scene.putOrder(i, { ...n.scene.orders[i], zIndex: zIndex });
	return n;
}

export function setNoOverlap(this n: NodeRef, promise: boolean): NodeRef {
	const i: int32 = n.liveRow("setNoOverlap");
	n.scene.putOrder(i, { ...n.scene.orders[i], noOverlap: promise });
	return n;
}

export function setLayerSlot(this n: NodeRef, slot: boolean): NodeRef {
	const i: int32 = n.liveRow("setLayerSlot");
	n.scene.putOrder(i, { ...n.scene.orders[i], layerSlot: slot });
	return n;
}

export function setName(this n: NodeRef, name: string): NodeRef {
	const i: int32 = n.liveRow("setName");
	n.scene.putOrder(i, { ...n.scene.orders[i], name: name });
	return n;
}

export function setLayoutStyle(this n: NodeRef, style: FlexStyle | null): NodeRef {
	const i: int32 = n.liveRow("setLayoutStyle");
	n.scene.layouts[i] = { ...n.scene.layouts[i], style: style };
	return n;
}

export function layoutChildCount(this n: NodeRef): int32 {
	return n.scene.children[n.liveRow("layoutChildCount")].length as int32;
}

export function layoutChildAt(this n: NodeRef, k: int32): NodeRef {
	return n.scene.refOf(n.scene.children[n.liveRow("layoutChildAt")][k]);
}

export function layoutGetStyle(this n: NodeRef): FlexStyle | null {
	return n.scene.layouts[n.liveRow("layoutGetStyle")].style;
}

export function layoutGetLastStyle(this n: NodeRef): FlexStyle | null {
	return n.scene.layouts[n.liveRow("layoutGetLastStyle")].lastStyle;
}

export function layoutSetLastStyle(this n: NodeRef, s: FlexStyle | null): void {
	const i: int32 = n.liveRow("layoutSetLastStyle");
	n.scene.layouts[i] = { ...n.scene.layouts[i], lastStyle: s };
}

export function layoutGetYg(this n: NodeRef): Ptr<YGNode> | null {
	return n.scene.layouts[n.liveRow("layoutGetYg")].yg;
}

export function layoutSetYg(this n: NodeRef, yg: Ptr<YGNode> | null): void {
	const i: int32 = n.liveRow("layoutSetYg");
	n.scene.layouts[i] = { ...n.scene.layouts[i], yg: yg };
}

export function layoutGetMeasure(this n: NodeRef): LayoutMeasure | null {
	n.liveRow("layoutGetMeasure");
	return null;
}

export function layoutSetFrame(
	this n: NodeRef,
	x: float32,
	y: float32,
	w: float32,
	h: float32,
): void {
	n.setPosition(x, y).setSize(w, h);
}

function settle(this s: Scene2D, parent: int32, at: int32): void {
	const child: int32 = s.children[parent][at];
	const z: int32 = s.orders[child].zIndex;
	let k: int32 = at;
	while (k > 0 && s.orders[s.children[parent][k - 1]].zIndex > z) {
		s.children[parent][k] = s.children[parent][k - 1];
		k = k - 1;
	}
	const last: int32 = (s.children[parent].length as int32) - 1;
	while (k < last && s.orders[s.children[parent][k + 1]].zIndex < z) {
		s.children[parent][k] = s.children[parent][k + 1];
		k = k + 1;
	}
	s.children[parent][k] = child;
}

function detach(this s: Scene2D, child: int32): void {
	const parent: int32 = s.parents[child];
	if (parent == NO_NODE_2D) { return; }
	const count: int32 = s.children[parent].length as int32;
	for (let k: int32 = 0; k < count; k++) {
		if (s.children[parent][k] == child) {
			for (let j: int32 = k; j < count - 1; j++) {
				s.children[parent][j] = s.children[parent][j + 1];
			}
			s.children[parent].pop();
			break;
		}
	}
	s.parents[child] = NO_NODE_2D;
	s.markChanged(parent, Changed.Tree);
	s.structureChanged = true;
}

function releaseGlyphs(this s: Scene2D, top: int32): void {
	s.stack.push(top);
	while ((s.stack.length as int32) > 0) {
		const i: int32 = s.stack.pop();
		if (s.kinds[i] === DrawKind.Label && s.payloads[i] != NO_LABEL_TEXT) {
			releaseLabelGlyphs(s.payloads[i]);
		}
		if (s.kinds[i] === DrawKind.Icon && s.payloads[i] != NO_PAYLOAD) {
			releaseIconTile(s.payloads[i]);
		}
		if (s.kinds[i] === DrawKind.Graphics && s.payloads[i] != NO_PAYLOAD) {
			dropPictureMask(s.meshes[s.payloads[i]]);
		}
		for (let k: int32 = 0; k < (s.children[i].length as int32); k++) {
			s.stack.push(s.children[i][k]);
		}
	}
}

// Returns the CHILD, not the parent. It used to return the parent, which made
// `const n = s.add(node); n.alpha = 0.5;` - the h2d idiom, `new Bitmap(tile, parent)` with
// the handle kept - silently configure the scene root instead, and
// `s.add(a).addChild(b)` silently make `b` a sibling of `a` rather than its child. Nothing
// read the old return value, so nothing depended on the chaining it offered; what it cost was
// that the obvious reading of `add(x)` was wrong and said nothing.
export function addChild(this n: NodeRef, c: NodeRef): NodeRef {
	const count: int32 = n.scene.children[n.liveRow("addChild")].length as int32;
	return n.addChildAt(c, count);
}

export function addChildAt(this n: NodeRef, c: NodeRef, index: int32): NodeRef {
	const parent: int32 = n.liveRow("addChildAt");
	const child: int32 = c.liveRow("addChildAt");
	const s: Scene2D = n.scene;
	if (c.scene !== s) {
		console.log(`void2d: addChild of node ${child} from another scene under node ${parent}`);
		unreachable;
	}
	if (child == s.root) {
		console.log(`void2d: addChild of the scene root under node ${parent}`);
		unreachable;
	}
	let up: int32 = parent;
	while (up != NO_NODE_2D) {
		if (up == child) {
			console.log(
				`void2d: addChild would put node ${child} under node ${parent}, which is inside it`,
			);
			unreachable;
		}
		up = s.parents[up];
	}
	const from: int32 = s.parents[child];
	if (from != NO_NODE_2D && from != parent) { s.releaseLayout(child); }
	s.detach(child);
	const count: int32 = s.children[parent].length as int32;
	const at: int32 = Math.max(0, Math.min(index, count));
	s.children[parent].push(child);
	for (let k: int32 = count; k > at; k--) {
		s.children[parent][k] = s.children[parent][k - 1];
	}
	s.children[parent][at] = child;
	s.parents[child] = parent;
	s.settle(parent, at);
	s.markChanged(parent, Changed.Tree);
	s.markChanged(child, Changed.Local);
	s.structureChanged = true;
	return c;
}

function releaseLayout(this s: Scene2D, top: int32): void {
	if (s.layouts[top].yg === null) { return; }
	freeLayoutTreeAt(s.refOf(top));
}

export function removeChild(this n: NodeRef, c: NodeRef): void {
	const parent: int32 = n.liveRow("removeChild");
	const child: int32 = c.liveRow("removeChild");
	if (c.scene !== n.scene || n.scene.parents[child] != parent) { return; }
	n.scene.detach(child);
	n.scene.releaseGlyphs(child);
	n.scene.releaseLayout(child);
}

export function removeChildren(this n: NodeRef): void {
	const parent: int32 = n.liveRow("removeChildren");
	const s: Scene2D = n.scene;
	const count: int32 = s.children[parent].length as int32;
	if (count == 0) { return; }
	for (let k: int32 = 0; k < count; k++) {
		const child: int32 = s.children[parent][k];
		s.parents[child] = NO_NODE_2D;
		s.releaseGlyphs(child);
		s.releaseLayout(child);
	}
	s.children[parent] = new Array(0);
	s.markChanged(parent, Changed.Tree);
	s.structureChanged = true;
}

export function remove(this n: NodeRef): void {
	const i: int32 = n.liveRow("remove");
	const parent: int32 = n.scene.parents[i];
	if (parent == NO_NODE_2D) { return; }
	n.scene.refOf(parent).removeChild(n);
}

export function parent(this n: NodeRef): NodeRef | null {
	const up: int32 = n.scene.parents[n.liveRow("parent")];
	if (up == NO_NODE_2D) { return null; }
	return n.scene.refOf(up);
}

export function numChildren(this n: NodeRef): int32 {
	return n.scene.children[n.liveRow("numChildren")].length as int32;
}

export function getChildAt(this n: NodeRef, index: int32): NodeRef {
	const i: int32 = n.liveRow("getChildAt");
	const count: int32 = n.scene.children[i].length as int32;
	if (index < 0 || index >= count) {
		console.log(`void2d: getChildAt(${index}) on node ${i}, which has ${count} children`);
		unreachable;
	}
	return n.scene.refOf(n.scene.children[i][index]);
}

export function getChildIndex(this n: NodeRef, c: NodeRef): int32 {
	const i: int32 = n.liveRow("getChildIndex");
	const child: int32 = c.liveRow("getChildIndex");
	if (c.scene !== n.scene) { return -1; }
	for (let k: int32 = 0; k < (n.scene.children[i].length as int32); k++) {
		if (n.scene.children[i][k] == child) { return k; }
	}
	return -1;
}

function releasePayload(this s: Scene2D, i: int32): void {
	const payload: int32 = s.payloads[i];
	match (s.kinds[i]) {
		DrawKind.Rect => {
			if (payload != NO_BOX_STYLE) { releaseBoxStyle(payload); }
		},
		DrawKind.Sprite => {
			if (payload != NO_IMAGE_STYLE) { releaseImageStyle(payload); }
		},
		DrawKind.Anim => {
			const style: int32 = s.anims[payload].imageStyle;
			if (style != NO_IMAGE_STYLE) { releaseImageStyle(style); }
			s.anims[payload].frames = NO_FRAMES;
			s.anims[payload].delaysMs = [];
			s.freeAnims.push(payload);
		},
		DrawKind.Label => {
			if (payload != NO_LABEL_TEXT) { releaseLabelText(payload); }
		},
		DrawKind.Graphics => {
			s.meshes[payload].mesh = [];
			s.meshes[payload].edges = [];
			s.meshes[payload].indices = [];
			s.meshes[payload].records = [];
			s.meshes[payload].ramps = [];
			dropPictureMask(s.meshes[payload]);
			s.freeMeshes.push(payload);
		},
		DrawKind.Mask => {
			if (payload != NO_PAYLOAD) { s.freeScrolls.push(payload); }
		},
		DrawKind.TileGroup => {
			s.tileCells[payload] = new Array(0);
			s.tileEdits[payload] = new Array(0);
			s.freeTileGroups.push(payload);
		},
		DrawKind.Group | DrawKind.ScaleGrid => {},
		DrawKind.Underline | DrawKind.Selection => {},
		DrawKind.Icon => {
			if (payload != NO_PAYLOAD) { releaseIconPlacement(payload); }
		},
	}
	s.payloads[i] = NO_PAYLOAD;
}

function freeRow(this s: Scene2D, i: int32): void {
	s.releasePayload(i);
	const matrixRow: int32 = s.paints[i].colorMatrixRow;
	if (matrixRow != NO_COLOR_MATRIX_ROW) { s.freeColorMatrices.push(matrixRow); }
	const shaderRow: int32 = s.paints[i].shaderRow;
	if (shaderRow != NO_SHADER_ROW) { s.freeShaderRows.push(shaderRow); }
	s.kinds[i] = DrawKind.Group;
	s.parents[i] = NO_NODE_2D;
	s.children[i] = new Array(0);
	s.paints[i] = defaultPaint();
	s.orders[i] = { zIndex: 0, visible: true, name: "", noOverlap: false, layerSlot: false };
	s.layouts[i] = noLayout();
	const generation: int32 = s.generations[i];
	if (generation == LAST_GENERATION) {
		s.generations[i] = 0;
		s.retired = s.retired + 1;
	} else {
		s.generations[i] = generation + 1;
		s.free.push(i);
	}
}

export function dispose(this n: NodeRef): void {
	const top: int32 = n.liveRow("dispose");
	const s: Scene2D = n.scene;
	if (top == s.root) {
		console.log("void2d: dispose asked of the scene root");
		unreachable;
	}
	s.freeSubtree(top);
}

function freeSubtree(this s: Scene2D, top: int32): void {
	s.detach(top);
	s.stack.push(top);
	while ((s.stack.length as int32) > 0) {
		const i: int32 = s.stack.pop();
		for (let k: int32 = 0; k < (s.children[i].length as int32); k++) {
			s.stack.push(s.children[i][k]);
		}
		s.releaseLayout(i);
		s.freeRow(i);
	}
}

export function closeRows(this s: Scene2D): void {
	const rows: int32 = s.generations.length as int32;
	let freed: Vec<boolean> = new Array(0);
	for (let i: int32 = 0; i < rows; i++) { freed.push(s.generations[i] == 0); }
	for (const i of s.free) { freed[i] = true; }
	let tops: Vec<int32> = new Array(0);
	for (let i: int32 = 0; i < rows; i++) {
		if (!freed[i] && s.parents[i] == NO_NODE_2D) { tops.push(i); }
	}
	for (const top of tops) { s.freeSubtree(top); }
	s.closed = true;
}
