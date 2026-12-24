import { Tile } from "./types";
import { NO_BOX_STYLE, releaseBoxStyle } from "./boxStyle";
import { NO_LABEL_TEXT, releaseLabelText } from "./labelText";
import { releaseIconPlacement } from "./icon";
import { NO_IMAGE_STYLE, releaseImageStyle } from "./imageStyle";
import { DrawKind, Changed, NO_COLOR_MATRIX_ROW, NO_SHADER_ROW, Order2D } from "./node/records";
import { NO_NODE_2D, NO_PAYLOAD, Scene2D } from "./node/store";
import { NodeRef, liveRow, markChanged } from "./node/nodeRef";
import { defaultPaint, noLayout } from "./node/rows";
import { dropPictureMask } from "./node/graphics";
import { releaseLayout } from "./node/layout";
import { settle, detach } from "./node/tree";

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
export {
	setLayoutStyle,
	layoutChildCount,
	layoutChildAt,
	layoutGetStyle,
	layoutGetLastStyle,
	layoutSetLastStyle,
	layoutGetYg,
	layoutSetYg,
	layoutGetMeasure,
	layoutSetFrame,
} from "./node/layout";
export {
	addChild,
	addChildAt,
	removeChild,
	removeChildren,
	remove,
	parent,
	numChildren,
	getChildAt,
	getChildIndex,
} from "./node/tree";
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
