// void2d rendering — sync (transform cache + content bounds), draw (dispatch + cull + filter),
// getBounds. Extracted from node.ms so each file has one responsibility.

import { refinePicture, pictureTile, pictureBox } from "./picture";
import { MaskBox } from "./pictureMask";
import { Picture } from "./pictureData";
import {
	Scene2D, View2D, NodeRef, DrawKind, Changed, Content2D, GraphicsMesh, Scroll2D, TileCell, NO_SLOT,
	NO_NODE_2D, Enclosure, LaneFrame, NO_FRAME,
	GRID_REPEATS_BORDERS,
	GRID_REPEATS_CENTER,
} from "./node";
import { sinf, cosf } from "../math/mat4";
import { Homography2D, clippedBounds, homographyOf, identityHomography } from "./homography";
import {
	DrawContext2D,
	currentContext,
	targetDepth,
	contextSerial,
	paintStateIn,
	PaintIndex,
	PaintState,
	recordPaint,
	markPaintState,
	paintStateOf,
	paintStartOf,
	paintEndOf,
	saveRange,
	noteRange,
	copyPainted,
	copyUiInstances,
	currentSpliceSource,
	setSpliceSource,
	limitWrites,
	unlimitWrites,
	layLanes,
	lanesReorderable,
	laneSourceHolding,
	laneOutputOf,
	laneOffsetOf,
	laneSourceOffsetOf,
	commandField,
	commandView,
	commandCount,
	targetCommandCount,
	Pipeline,
	BreakReason,
	NO_EFFECT,
	NO_SHADER,
	CMD_SHADER,
	CMD_SHADER_BLOCK,
	NO_MASK,
	NO_SCOPE,
	CMD_EFFECT,
	CMD_VERTEX_OFFSET,
	CMD_INSTANCE_OFFSET,
	CMD_BREAK,
	CMD_BLEND,
	CMD_SAMPLER,
	RoundClip,
	NO_ROUND_CLIP,
	pushGlyphInstance,
	recolourUiInstance,
	uiInstanceCount,
	writesLimited,
	skipUiInstances,
	refuseWrites,
	writesRefused,
	uiWritesSpilled,
	beginSegments,
	endSegments,
	GRADIENT_RAMP_FLOATS,
	AppTexture,
} from "./displayList";
import {
	fillQuad,
	drawSpriteAffine,
	beginSprites,
	appendSprite,
	rewriteSprite,
	spriteInstancingAvailable,
	drawUiInstance,
	drawUiInstancePart,
	instancePartsAvailable,
	useGlyphRun,
	originXOffset,
	originYOffset,
	uiInstancingAvailable,
	imageQuad,
	setHomography,
	clearHomography,
	projecting,
	imageQuadUV,
	drawMeshRange,
	setEffect,
	setGradientEffect,
	setSampler,
	setShader,
	clearShader,
	pushRoundedClip,
	roundClipOf,
	popClip,
	clipIntersectsQuad,
	glyphPageView,
	beginTarget,
	endTarget,
	blurPass,
	currentRenderScale,
	paintIndex,
	resumePaint,
	continuesLike,
	continueAfter,
	carried,
	enterScope,
	leaveScope,
	inScope,
	splitRun,
	closeLaneRun,
	restoreLaneRun,
	reopenLast,
	FRINGE_HALF_WIDTH,
} from "./draw";
import { InstanceMode, SDF_GLYPH_FLAG, RAW_COVERAGE_FLAG, UiInstance, uiInstance } from "./instance";
import { boxInterior, stripsAround } from "./boxInterior";
import {
	NO_LABEL_TEXT,
	shapeLabel,
	placeLabel,
	firstGlyphPageHandle,
	glyphPageHandle,
	glyphPageKind,
	markGlyphPageDrawn,
	labelTexts,
	LabelText,
	HighlightSpan,
	PlacedGlyph,
	PlacedLine,
	LineEmitKey,
	NO_LINE_EMIT_KEY,
	NOT_EMITTED,
	TextRegime,
	translationOnly,
	Decoration,
	DecorationKind,
	CURSOR_WIDTH,
	NO_CURSOR,
	cursorShown,
	labelLines,
	labelRefusal,
	refreshSelection,
	rowEnd,
	glyphAtlas,
	uvRect,
} from "./labelText";
import {
	TextLayout,
	TextStyle,
	LineBox,
	LineOptions,
	LineShapes,
	LineWrap,
	TextRun,
	PLAIN_LINES,
	NO_RUN,
	TextError,
	WrapAffinity,
	shapeText,
	wrapText,
} from "./textLayout";
import { TextDirection } from "./textDirection";
import { GlyphPage, GlyphTile, NO_GLYPH_PAGE, PageKind, tile } from "./glyphAtlas";
import { PlacedIcon, placeIcon } from "./icon";
import {
	Vec2,
	Color,
	Tile,
	Transform2D,
	Bounds2D,
	Filter,
	FilterKind,
	Smooth,
	vec2,
	rgba,
	premultipliedTargetTile,
	trs2d,
	inverse2d,
	emptyBounds,
	STALE_VIEW,
} from "./types";
import { BlendMode } from "../gpu/state";
import { Mat4 } from "../math/math3d";
import { roundedRectDistance } from "./sdf";
import { FilterPlan, planFilter, resolutionScale, targetRect } from "./filterPlan";
import { shaderBlockFloats, shaderTextureCount } from "./programs.ms";
import { sqrtf } from "../math/mat4";
import { RenderTarget } from "../gpu/target";
import { PixelFormat, contextGeneration } from "../gpu/door";
import { colorMatrixAlphaOnly, colorMatrixAlphaMask, NO_COLOR_MATRIX } from "./effect";
import {
	NO_BOX_STYLE, BorderStyle, BorderWidths, BoxFill, BoxFillKind, BoxShadow, CornerRadii, boxStyles,
	paintsAlone,
} from "./boxStyle";
import { GradientSpace } from "./gradient";
import { axisAligned, snapEdge, snapOffset, snapBoxEdges, snapStroke } from "./snap";
import {
	GraphicsOpKind, GRAPHICS_OP_FLOATS, GFX_OP_KIND, GFX_OP_INDEX_OFFSET,
	GFX_OP_INDEX_COUNT, GFX_OP_SPACE, GFX_OP_DITHER, GFX_OP_MIDDLE,
	GFX_OP_COLOR0, GFX_OP_COLOR1, GFX_OP_COLOR2, GFX_OP_PARAMS,
} from "./graphics";
import { NO_IMAGE_STYLE, imageStyles, fitImage } from "./imageStyle";

function fmin4(a: float32, b: float32, c: float32, d: float32): float32 {
	let m: float32 = a;
	if (b < m) { m = b; }
	if (c < m) { m = c; }
	if (d < m) { m = d; }
	return m;
}

function fmax4(a: float32, b: float32, c: float32, d: float32): float32 {
	let m: float32 = a;
	if (b > m) { m = b; }
	if (c > m) { m = c; }
	if (d > m) { m = d; }
	return m;
}

const SELECTION_RADIUS: float32 = 2.0;
const SELECTION_MARGIN: float32 = 8.0;

function animFrame(s: Scene2D, i: int32): int32 {
	if (s.kinds[i] !== DrawKind.Anim) { return NO_FRAME; }
	return s.anims[s.payloads[i]].frameIndex();
}

function placedBounds(t: Tile, w: float32, h: float32): Bounds2D {
	const dx: float32 = tileOffsetX(t, w);
	const dy: float32 = tileOffsetY(t, h);
	return { xMin: dx, yMin: dy, xMax: dx + w, yMax: dy + h };
}
function showsEditing(s: Scene2D, i: int32): boolean {
	if (s.payloads[i] == NO_LABEL_TEXT) { return false; }
	const text: LabelText = labelTexts[s.payloads[i]];
	return text.highlighted() || text.cursorIndex != NO_CURSOR;
}

function tileOffsetX(t: Tile, width: float32): float32 {
	return t.w != 0.0 ? t.dx * width / t.w : t.dx;
}

function tileOffsetY(t: Tile, height: float32): float32 {
	return t.h != 0.0 ? t.dy * height / t.h : t.dy;
}

export function cellMatrix(c: TileCell): Transform2D {
	if (c.skew != 0.0) {
		const co: float32 = cosf(c.rotation);
		const si: float32 = sinf(c.rotation);
		return {
			a: co * c.scaleX, b: si * c.scaleX,
			c: c.scaleY * (c.skew * co - si), d: c.scaleY * (c.skew * si + co),
			tx: c.x, ty: c.y,
		};
	}
	if (c.rotation == 0.0) {
		return { a: c.scaleX, b: 0.0, c: 0.0, d: c.scaleY, tx: c.x, ty: c.y };
	}
	return trs2d(c.x, c.y, c.rotation, c.scaleX, c.scaleY);
}

export function cellBounds(t: Tile, m: Transform2D): Bounds2D {
	const a = vec2(t.dx, t.dy) * m;
	const b = vec2(t.dx + t.w, t.dy) * m;
	const c = vec2(t.dx + t.w, t.dy + t.h) * m;
	const d = vec2(t.dx, t.dy + t.h) * m;
	return {
		xMin: fmin4(a.x, b.x, c.x, d.x), yMin: fmin4(a.y, b.y, c.y, d.y),
		xMax: fmax4(a.x, b.x, c.x, d.x), yMax: fmax4(a.y, b.y, c.y, d.y),
	};
}

function tileBounds(s: Scene2D, i: int32): void {
	const p: int32 = s.payloads[i];
	if (!s.tileGroups[p].boundsStale) { return; }
	let xMin: float32 = 1e30;
	let yMin: float32 = 1e30;
	let xMax: float32 = -1e30;
	let yMax: float32 = -1e30;
	for (let k: int32 = 0; k < (s.tileCells[p].length as int32); k++) {
		const cell: Bounds2D = cellBounds(s.tileCells[p][k].tile, cellMatrix(s.tileCells[p][k]));
		if (cell.xMin < xMin) { xMin = cell.xMin; }
		if (cell.yMin < yMin) { yMin = cell.yMin; }
		if (cell.xMax > xMax) { xMax = cell.xMax; }
		if (cell.yMax > yMax) { yMax = cell.yMax; }
	}
	if (xMin > xMax) { xMin = 0.0; xMax = 0.0; yMin = 0.0; yMax = 0.0; }
	s.bounds[i] = { xMin: xMin, yMin: yMin, xMax: xMax, yMax: yMax };
	s.tileGroups[p].boundsStale = false;
}


when (voidTextOutline) {
	function outlineReach(s: Scene2D, i: int32): float32 {
		const payload: int32 = s.payloads[i];
		if (payload == NO_LABEL_TEXT) { return 0.0; }
		const text: LabelText = labelTexts[payload];
		if (!(text.outlineWidth > 0.0) || !(text.outlineColor.a > 0.0)) { return 0.0; }
		const world = s.worlds[i];
		const det: float32 = Math.abs(world.a * world.d - world.b * world.c) as float32;
		const linear: float32 = Math.sqrt(det) as float32;
		const devicePerLocal: float32 = linear * currentRenderScale();
		if (!(devicePerLocal > 0.0)) { return text.outlineWidth; }
		return text.outlineWidth + 1.0 / devicePerLocal;
	}
} else {
	function outlineReach(s: Scene2D, i: int32): float32 {
		return 0.0;
	}
}

function localBounds(s: Scene2D, i: int32, query: boolean): Bounds2D {
	const own: Bounds2D = ownBounds(s, i, query);
	if (query || s.kinds[i] !== DrawKind.Label) { return own; }
	const reach: float32 = outlineReach(s, i);
	if (reach <= 0.0) { return own; }
	return {
		xMin: own.xMin - reach, yMin: own.yMin - reach,
		xMax: own.xMax + reach, yMax: own.yMax + reach,
	};
}

function ownBounds(s: Scene2D, i: int32, query: boolean): Bounds2D {
	const kind: DrawKind = s.kinds[i];
	const payload: int32 = s.payloads[i];
	const w: float32 = s.contents[i].w;
	const h: float32 = s.contents[i].h;
	if (kind === DrawKind.Label && !query && showsEditing(s, i)) {
		const lineSpacing: float32 = labelTexts[payload].style.lineSpacing;
		const leading: float32 = lineSpacing > 0.0 ? lineSpacing * 0.5 : 0.0;
		return {
			xMin: s.bounds[i].xMin - SELECTION_MARGIN, yMin: s.bounds[i].yMin - leading,
			xMax: labelTexts[payload].rowsXMax + SELECTION_MARGIN, yMax: s.bounds[i].yMax + leading,
		};
	}
	if (kind === DrawKind.Label && payload != NO_LABEL_TEXT &&
		(labelTexts[payload].runs.length as int32) > 0) {
		return {
			xMin: s.bounds[i].xMin, yMin: s.bounds[i].yMin,
			xMax: labelTexts[payload].rowsXMax, yMax: s.bounds[i].yMax,
		};
	}
	if (kind === DrawKind.TileGroup) {
		tileBounds(s, i);
		return s.bounds[i];
	}
	if (kind === DrawKind.Graphics || kind === DrawKind.Label) {
		return s.bounds[i];
	}
	if (kind === DrawKind.Selection) {
		return { xMin: -SELECTION_MARGIN, yMin: 0.0, xMax: w + SELECTION_MARGIN, yMax: h };
	}
	if (kind === DrawKind.Sprite || kind === DrawKind.Anim || kind === DrawKind.ScaleGrid) {
		const frame: int32 = animFrame(s, i);
		if (frame != NO_FRAME) { return placedBounds(s.anims[payload].frames[frame], w, h); }
		return placedBounds(s.contents[i].tile, w, h);
	}
	return { xMin: 0.0, yMin: 0.0, xMax: w, yMax: h };
}

function fringeBounds(lb: Bounds2D, world: Transform2D): Bounds2D {
	const det: float32 = world.a * world.d - world.b * world.c;
	const scale: float32 = currentRenderScale();
	if (det == 0.0 || !(scale > 0.0)) { return lb; }
	const reach: float32 = 2.0 * FRINGE_HALF_WIDTH / (scale * (det < 0.0 ? -det : det));
	const x: float32 = reach * sqrtf(world.c * world.c + world.d * world.d);
	const y: float32 = reach * sqrtf(world.a * world.a + world.b * world.b);
	return { xMin: lb.xMin - x, yMin: lb.yMin - y, xMax: lb.xMax + x, yMax: lb.yMax + y };
}

function boxRenderBounds(s: Scene2D, i: int32, world: Transform2D, lb: Bounds2D): Bounds2D {
	if (s.kinds[i] === DrawKind.Graphics && s.meshes[s.payloads[i]].fringed) {
		return fringeBounds(lb, world);
	}
	if (s.kinds[i] !== DrawKind.Rect) { return lb; }
	let xMin: float32 = lb.xMin;
	let yMin: float32 = lb.yMin;
	let xMax: float32 = lb.xMax;
	let yMax: float32 = lb.yMax;
	const aligned: boolean = axisAligned(world.a, world.b, world.c, world.d);
	const scale: float32 = currentRenderScale();
	let deviceAX: float32 = 0.0;
	let deviceDX: float32 = 0.0;
	if (aligned) {
		deviceAX = world.a * scale;
		deviceDX = world.d * scale;
		const snapped = snapBoxEdges(
			xMin, yMin, xMax - xMin, yMax - yMin,
			deviceAX, world.tx * scale, deviceDX, world.ty * scale,
		);
		xMin = snapped[0];
		yMin = snapped[1];
		xMax = xMin + snapped[2];
		yMax = yMin + snapped[3];
	}
	if (s.payloads[i] == NO_BOX_STYLE) {
		return { xMin: xMin, yMin: yMin, xMax: xMax, yMax: yMax };
	}
	const margin: Vec2 = dropMargin(boxStyles[s.payloads[i]].shadows, aligned, deviceAX, deviceDX);
	return {
		xMin: xMin - margin.x, yMin: yMin - margin.y, xMax: xMax + margin.x, yMax: yMax + margin.y,
	};
}

function renderScaleGrid(s: Scene2D, i: int32, world: Transform2D, col: Color): void {
	drawScaleGrid(s.contents[i], s.payloads[i], s.contents[i].tile, world, col, s.paints[i].blend);
}

struct GridSpan {
	to0: float32;
	to1: float32;
	from0: float32;
	from1: float32;
}

const GRID_SEAM: float32 = 0.001;

function gridPieces(cell: GridSpan, repeats: boolean): int32 {
	const step: float32 = cell.from1 - cell.from0;
	if (!repeats) { return 1; }
	if (step <= 0.0 || cell.to1 <= cell.to0) { return 0; }
	return Math.ceil(((cell.to1 - cell.to0) / step - GRID_SEAM) as float64) as int32;
}

function gridPiece(cell: GridSpan, repeats: boolean, k: int32, count: int32): GridSpan {
	if (!repeats) { return cell; }
	const step: float32 = cell.from1 - cell.from0;
	const start: float32 = cell.to0 + (k as float32) * step;
	const end: float32 = k + 1 == count ? cell.to1 : start + step;
	return { to0: start, to1: end, from0: cell.from0, from1: cell.from0 + end - start };
}

function drawScaleGrid(
	grid: Content2D, repeats: int32, t: Tile, world: Transform2D, col: Color, blend: BlendMode,
): void {
	const srcW: float32 = t.w;
	const srcH: float32 = t.h;
	if (srcW <= 0.0 || srcH <= 0.0) { return; }
	const ox: float32 = tileOffsetX(t, grid.w);
	const oy: float32 = tileOffsetY(t, grid.h);
	const sx: float32[4] = [0.0, grid.borderL, srcW - grid.borderR, srcW];
	const sy: float32[4] = [0.0, grid.borderT, srcH - grid.borderB, srcH];
	const dx: float32[4] = [ox, ox + grid.borderL, ox + grid.w - grid.borderR, ox + grid.w];
	const dy: float32[4] = [oy, oy + grid.borderT, oy + grid.h - grid.borderB, oy + grid.h];
	const du: float32 = t.u1 - t.u0;
	const dv: float32 = t.v1 - t.v0;
	for (let cj: int32 = 0; cj < 3; cj++) {
		for (let ci: int32 = 0; ci < 3; ci++) {
			const on: boolean =
				(repeats & (ci == 1 && cj == 1 ? GRID_REPEATS_CENTER : GRID_REPEATS_BORDERS)) != 0;
			const wide: GridSpan = { to0: dx[ci], to1: dx[ci + 1], from0: sx[ci], from1: sx[ci + 1] };
			const tall: GridSpan = { to0: dy[cj], to1: dy[cj + 1], from0: sy[cj], from1: sy[cj + 1] };
			const across: boolean = on && ci == 1;
			const down: boolean = on && cj == 1;
			const columns: int32 = gridPieces(wide, across);
			const rows: int32 = gridPieces(tall, down);
			for (let r: int32 = 0; r < rows; r++) {
				const y: GridSpan = gridPiece(tall, down, r, rows);
				for (let k: int32 = 0; k < columns; k++) {
					const x: GridSpan = gridPiece(wide, across, k, columns);
					imageQuadUV(
						t.source.view(), t.alphaPremultiplied,
						t.u0 + (x.from0 / srcW) * du, t.v0 + (y.from0 / srcH) * dv,
						t.u0 + (x.from1 / srcW) * du, t.v0 + (y.from1 / srcH) * dv,
						vec2(x.to0, y.to0) * world, vec2(x.to1, y.to0) * world,
						vec2(x.to1, y.to1) * world, vec2(x.to0, y.to1) * world, col, blend,
					);
				}
			}
		}
	}
}

function shapeIfChanged(s: Scene2D, i: int32): void {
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

function meshBounds(s: Scene2D, i: int32): void {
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
// A row the recording view draws: every row but a child of the root its layers leave out.
function layerShown(s: Scene2D, i: int32): boolean {
	const v: View2D = s.view;
	if ((v.layers.length as int32) == 0 || s.parents[i] != s.root) { return true; }
	for (let k: int32 = 0; k < (v.layers.length as int32); k++) {
		if (v.layers[k].index == i && v.layers[k].generation == s.generations[i]) { return true; }
	}
	return false;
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

const deviceGrid: Transform2D = trs2d(0.0, 0.0, 0.0, 1.0, 1.0);

function sharedGlyphView(): uint32 {
	return glyphPageView(firstGlyphPageHandle());
}

function faded(this c: Color, alpha: float32): Color {
	return rgba(c.r, c.g, c.b, c.a * alpha);
}

function tinted(this c: Color, by: Color): Color {
	return rgba(c.r * by.r, c.g * by.g, c.b * by.b, c.a * by.a);
}

// A run segment's box in local units, its edges on device pixels when the label is
// axis-aligned; `thickness` > 0 makes the height a stroke of at least one device pixel.
export function segmentBox(
	x0: float32,
	x1: float32,
	y: float32,
	height: float32,
	stroke: boolean,
	world: Transform2D,
	scale: float32,
): [float32, float32, float32, float32] {
	if (!axisAligned(world.a, world.b, world.c, world.d)) { return [x0, y, x1 - x0, height]; }
	const a: float32 = world.a * scale;
	const d: float32 = world.d * scale;
	const tx: float32 = world.tx * scale;
	const ty: float32 = world.ty * scale;
	const left: float32 = snapEdge(a * x0 + tx);
	const right: float32 = snapEdge(a * x1 + tx);
	const top: float32 = snapEdge(d * y + ty);
	const bottom: float32 = stroke ? top + snapStroke(height * d) : snapEdge(d * (y + height) + ty);
	return [(left - tx) / a, (top - ty) / d, (right - left) / a, (bottom - top) / d];
}

function emitRunBox(
	blend: BlendMode,
	world: Transform2D,
	box: [float32, float32, float32, float32],
	fill: Color,
): void {
	const [x, y, w, h] = box;
	if (w <= 0.0 || h <= 0.0) { return; }
	const origin = vec2(x, y) * world;
	drawUiInstance(sharedGlyphView(), blend,
		uiInstance(InstanceMode.Box, world, origin.x, origin.y, w, h, fill));
}

const LINE_SOLID: float32 = 0.0;
const LINE_WAVY: float32 = 1.0;
const LINE_DOTTED: float32 = 2.0;
const LINE_DASHED: float32 = 3.0;

function emitRunLine(
	blend: BlendMode,
	world: Transform2D,
	box: [float32, float32, float32, float32],
	pattern: float32,
	repeat: float32,
	fill: Color,
): void {
	const [x, y, w, h] = box;
	if (w <= 0.0 || h <= 0.0) { return; }
	const quadH: float32 = pattern == LINE_WAVY ? repeat * 3.0 : h;
	const origin = vec2(x, y + (h - quadH) * 0.5) * world;
	drawUiInstance(sharedGlyphView(), blend, {
		...uiInstance(InstanceMode.Underline, world, origin.x, origin.y, w, quadH, fill),
		borders: [h, pattern, x, repeat],
	});
}

function linePattern(kind: DecorationKind): float32 {
	return match (kind) {
		DecorationKind.WavyUnderline => LINE_WAVY,
		DecorationKind.DottedUnderline => LINE_DOTTED,
		DecorationKind.DashedUnderline => LINE_DASHED,
		_ => LINE_SOLID,
	};
}

function emitDecorations(
	blend: BlendMode,
	text: LabelText,
	world: Transform2D,
	na: float32,
	backgrounds: boolean,
): void {
	const scale: float32 = currentRenderScale();
	for (let i = 0; i < (text.decorations.length as int32); i++) {
		const d: Decoration = text.decorations[i];
		const background: boolean = d.kind == DecorationKind.Background;
		if (background != backgrounds) { continue; }
		if (d.kind == DecorationKind.DoubleUnderline) {
			const bar: float32 = d.h / 3.0;
			const upper = segmentBox(d.x, d.x + d.w, d.y, bar, true, world, scale);
			const lower = segmentBox(d.x, d.x + d.w, d.y + 2.0 * bar, bar, true, world, scale);
			emitRunLine(blend, world, upper, LINE_SOLID, 0.0, d.color.faded(na));
			emitRunLine(blend, world, lower, LINE_SOLID, 0.0, d.color.faded(na));
			continue;
		}
		const box = segmentBox(d.x, d.x + d.w, d.y, d.h, !background, world, scale);
		if (background) {
			emitRunBox(blend, world, box, d.color.faded(na));
		} else {
			const repeat: float32 = d.kind == DecorationKind.WavyUnderline ? d.h : d.cell;
			emitRunLine(blend, world, box, linePattern(d.kind), repeat, d.color.faded(na));
		}
	}
}

const NO_SPAN: [float32, float32] = [0.0, -1.0];

// The span of the same highlight on the row above (`step` -1) or below (1) that shares the most
// of span `k`'s width.
function neighbourSpan(this text: LabelText, k: int32, step: int32): [float32, float32] {
	const own: HighlightSpan = text.highlightSpans[k];
	let best: [float32, float32] = NO_SPAN;
	let reach: float32 = -1e30;
	for (let n: int32 = k + step; n >= 0 && n < (text.highlightSpans.length as int32); n += step) {
		const span: HighlightSpan = text.highlightSpans[n];
		if (span.highlight != own.highlight || Math.abs(span.row - own.row) > 1) { break; }
		if (span.row == own.row) { continue; }
		const overlap: float32 = Math.min(span.x1, own.x1) - Math.max(span.x0, own.x0);
		if (overlap > reach || (step < 0 && overlap == reach)) {
			reach = overlap;
			best = [span.x0, span.x1];
		}
	}
	return best;
}

// Makepad's selection (draw_selection.rs:5-113): a quad per row carrying its neighbours' x and
// width; the fragment shader joins them with Zed's corners (selectionDistance). Highlights are
// drawn in the order given, the selection over them.
function emitHighlights(blend: BlendMode, text: LabelText, world: Transform2D, na: float32): void {
	const leading: float32 = text.style.lineSpacing * 0.5;
	for (let k: int32 = 0; k < (text.highlightSpans.length as int32); k++) {
		const span: HighlightSpan = text.highlightSpans[k];
		const x0: float32 = span.x0;
		if (span.x1 <= x0) { continue; }
		const [p0, p1] = text.neighbourSpan(k, -1);
		const [q0, q1] = text.neighbourSpan(k, 1);
		const line: LineBox = text.layout.lines[span.row];
		const w: float32 = span.x1 - x0;
		const h: float32 = line.height + text.style.lineSpacing;
		const origin = vec2(x0 - SELECTION_MARGIN, line.top - leading) * world;
		drawUiInstance(sharedGlyphView(), blend, {
			...uiInstance(
				InstanceMode.Selection, world, origin.x, origin.y, w + SELECTION_MARGIN * 2.0, h,
				text.highlightColor(span.highlight).faded(na),
			),
			borders: [w * 0.5, h * 0.5, SELECTION_RADIUS, 0.0],
			params1: [
				p1 > p0 ? p0 - x0 : 0.0, p1 > p0 ? p1 - p0 : 0.0,
				q1 > q0 ? q0 - x0 : 0.0, q1 > q0 ? q1 - q0 : 0.0,
			],
		});
	}
}

// Ghostty's caret (GHOSTTY.md:90): an instance of its own, so a blink rewrites no glyph.
function emitCaret(blend: BlendMode, text: LabelText, world: Transform2D, na: float32): void {
	if (text.cursorIndex == NO_CURSOR || (text.layout.lines.length as int32) == 0) { return; }
	const line: LineBox = text.layout.lineBoxAt(text.cursorIndex, text.cursorAffinity);
	const x: float32 = text.cursorX;
	const scale: float32 = currentRenderScale();
	let box: [float32, float32, float32, float32] = [x, line.top, CURSOR_WIDTH, line.height];
	if (axisAligned(world.a, world.b, world.c, world.d)) {
		const a: float32 = world.a * scale;
		const snapped = segmentBox(x, x + CURSOR_WIDTH, line.top, line.height, false, world, scale);
		box = [snapped[0], snapped[1], snapStroke(CURSOR_WIDTH * a) / a, snapped[3]];
	}
	emitRunBox(blend, world, box, text.cursorColor.faded(cursorShown(text) ? na : 0.0));
}


struct GlyphSpace {
	world: Transform2D;
	affine: Transform2D;
	exact: boolean;
	instanced: boolean;
	originX: float32;
	originY: float32;
	scale: float32;
	shiftX: float32;
	shiftY: float32;
}

function glyphFlag(kind: PageKind): float32 {
	if (kind == PageKind.Sdf) { return SDF_GLYPH_FLAG; }
	return kind == PageKind.Mask ? RAW_COVERAGE_FLAG : 0.0;
}

function emitGlyph(
	space: GlyphSpace,
	blend: BlendMode,
	view: uint32,
	p: PlacedGlyph,
	kind: PageKind,
	fill: Color,
): void {
	let x: float32 = 0.0;
	let y: float32 = 0.0;
	let w: float32 = p.w;
	let h: float32 = p.h;
	if (space.exact) {
		x = (space.originX + p.x) / space.scale;
		y = (space.originY + p.y) / space.scale;
		w = p.w / space.scale;
		h = p.h / space.scale;
	} else {
		x = space.world.a * p.x + space.world.c * p.y + space.world.tx;
		y = space.world.b * p.x + space.world.d * p.y + space.world.ty;
	}
	const affine: Transform2D = space.affine;
	const colour: boolean = kind == PageKind.Rgba;
	if (space.instanced && colour) {
		pushGlyphInstance(
			InstanceMode.Image, 0.0, 1.0, affine, x, y, w, h, p.u0, p.v0, p.u1, p.v1, fill,
			space.shiftX, space.shiftY,
		);
	} else if (space.instanced) {
		pushGlyphInstance(
			InstanceMode.Glyph, glyphFlag(kind), 0.0,
			affine, x, y, w, h, p.u0, p.v0, p.u1, p.v1, fill, space.shiftX, space.shiftY,
		);
	} else {
		const rx: float32 = affine.a * w;
		const ry: float32 = affine.b * w;
		const dx: float32 = affine.c * h;
		const dy: float32 = affine.d * h;
		imageQuadUV(view, colour, p.u0, p.v0, p.u1, p.v1,
			vec2(x, y),
			vec2(x + rx, y + ry),
			vec2(x + rx + dx, y + ry + dy),
			vec2(x + dx, y + dy),
			fill, blend);
	}
}

when (voidTextOutline) {
	function emitOutline(space: GlyphSpace, blend: BlendMode, text: LabelText, na: float32): void {
		if ((text.placedOutline.length as int32) == 0) { return; }
		const ink: Color = text.outlineColor.faded(na);
		let viewPage: GlyphPage = NO_GLYPH_PAGE;
		let kind: PageKind = PageKind.Coverage;
		let view: uint32 = 0;
		for (const p of text.placedOutline) {
			if (p.w <= 0.0 || p.h <= 0.0) { continue; }
			if (p.page != viewPage) {
				kind = glyphPageKind(p.page);
				view = glyphPageView(glyphPageHandle(p.page));
				viewPage = p.page;
				markGlyphPageDrawn(p.page);
				if (space.instanced) { useGlyphRun(view, blend); }
			}
			emitGlyph(space, blend, view, p, kind, ink);
		}
	}
} else {
	function emitOutline(space: GlyphSpace, blend: BlendMode, text: LabelText, na: float32): void {
	}
}

function forgetOverwrittenLines(text: LabelText, from: int32): void {
	const written: int32 = uiInstanceCount();
	for (let li: int32 = from; li < (text.placedLines.length as int32); li++) {
		if (text.placedLines[li].emitAt != NOT_EMITTED && text.placedLines[li].emitAt < written) {
			text.placedLines[li].emitAt = NOT_EMITTED;
		}
	}
}

function sameRunColours(text: LabelText): boolean {
	if (text.runs.length != text.emitRunColours.length) { return false; }
	for (let k: int32 = 0; k < (text.runs.length as int32); k++) {
		if (text.runs[k].color != text.emitRunColours[k]) { return false; }
	}
	return true;
}

function recolourLine(
	text: LabelText, line: PlacedLine, first: int32, col: Color, styled: boolean,
): void {
	let written: int32 = 0;
	for (let k: int32 = line.first; k < line.first + line.count; k++) {
		const p: PlacedGlyph = text.placed[k];
		if (p.w <= 0.0 || p.h <= 0.0) { continue; }
		const run: Color = styled && p.run != NO_RUN ? text.runs[p.run].color.tinted(col) : col;
		recolourUiInstance(first + written, run);
		written++;
	}
	if (written != line.emitCount) {
		console.log(`void2d: a recoloured line holds ${written} glyph records, not ${line.emitCount}`);
		unreachable;
	}
}

function emitLabel(s: Scene2D, i: int32, world: Transform2D, col: Color, na: float32): void {
	const payload: int32 = s.payloads[i];
	if (payload == NO_LABEL_TEXT) { return; }
	const blend: BlendMode = s.paints[i].blend;
	const scale: float32 = currentRenderScale();
	const fold: float32 = s.view.viewFold;
	const designWorld: Transform2D = {
		a: world.a / fold, b: world.b / fold, c: world.c / fold, d: world.d / fold,
		tx: world.tx / fold, ty: world.ty / fold,
	};
	const text = placeLabel(payload, designWorld, scale * fold);
	if (text.placementRetryable) { s.retry.push(i); }
	const editing: boolean = (text.runs.length as int32) > 0 || text.highlighted() ||
		text.cursorIndex != NO_CURSOR;
	const instanced: boolean = uiInstancingAvailable() || editing;
	const styled: boolean = (text.runs.length as int32) > 0;
	if (styled) { emitDecorations(blend, text, world, na, true); }
	if (text.highlighted()) { emitHighlights(blend, text, world, na); }
	const originX: float32 = Math.floor(world.tx * scale) as float32;
	const originY: float32 = Math.floor(world.ty * scale) as float32;
	const exact: boolean = text.regime == TextRegime.PixelExact;
	const space: GlyphSpace = {
		world: world,
		affine: exact ? deviceGrid : world,
		exact: exact,
		instanced: instanced,
		originX: originX,
		originY: originY,
		scale: scale,
		shiftX: originXOffset(),
		shiftY: originYOffset(),
	};
	if (text.regime == TextRegime.Sdf) { setSampler(Smooth.On, false); }
	emitOutline(space, blend, text, na);
	const passes: int32 = text.colourGlyphs > 0 ? 2 : 1;
	const scaled: boolean = !translationOnly(world);
	const lineEmits: boolean = instanced && passes == 1 && (s.lanes.length as int32) == 0;
	const key: LineEmitKey = {
		world: world, col: col, scale: scale, shiftX: space.shiftX, shiftY: space.shiftY,
		context: currentContext().id,
		serial: currentContext().resetSerial,
		clip: currentContext().clip,
	};
	const keyed: boolean = lineEmits && writesLimited() && text.emitKey == key;
	const sameColours: boolean = sameRunColours(text);
	const recolours: boolean = keyed && !sameColours;
	const source: DrawContext2D | null = currentSpliceSource();
	let copies: boolean = false;
	if (lineEmits && source !== null && sameColours) {
		const sourceKey: LineEmitKey = {
			world: world, col: col, scale: scale, shiftX: space.shiftX, shiftY: space.shiftY,
			context: key.context, serial: (source as DrawContext2D).resetSerial, clip: key.clip,
		};
		copies = text.emitKey == sourceKey;
	}
	const lineCount: int32 = text.placedLines.length as int32;
	const placedEnd: int32 = lineCount > 0
		? text.placedLines[lineCount - 1].first + text.placedLines[lineCount - 1].count
		: 0;
	if (placedEnd != (text.placed.length as int32)) {
		console.log(`void2d: a label's lines hold ${placedEnd} of its ${text.placed.length} glyphs`);
		unreachable;
	}
	for (let pass: int32 = 0; pass < passes; pass++) {
		if (pass == 1 && scaled) { setSampler(Smooth.On, false); }
		let seenPage: GlyphPage = NO_GLYPH_PAGE;
		let kind: PageKind = PageKind.Coverage;
		let viewPage: GlyphPage = NO_GLYPH_PAGE;
		let view: uint32 = 0;
		for (let li: int32 = 0; li < lineCount; li++) {
			const line: PlacedLine = text.placedLines[li];
			const kept: boolean = line.emitAt != NOT_EMITTED &&
				(line.emitCount == 0 || line.emitPage != NO_GLYPH_PAGE);
			const skipped: boolean = kept && keyed && line.emitAt == uiInstanceCount();
			if (kept && keyed && !skipped) {
				forgetOverwrittenLines(text, li);
				refuseWrites();
				return;
			}
			if (skipped || (kept && copies)) {
				if (line.emitCount > 0 && line.emitPage != viewPage) {
					kind = glyphPageKind(line.emitPage);
					seenPage = line.emitPage;
					view = glyphPageView(glyphPageHandle(line.emitPage));
					viewPage = line.emitPage;
					markGlyphPageDrawn(line.emitPage);
					useGlyphRun(view, blend);
				}
				if (skipped) {
					const first: int32 = uiInstanceCount();
					skipUiInstances(line.emitCount);
					if (recolours) { recolourLine(text, line, first, col, styled); }
				} else {
					const at: int32 = uiInstanceCount();
					copyUiInstances(source as DrawContext2D, line.emitAt, line.emitCount);
					text.placedLines[li].emitAt = at;
				}
				continue;
			}
			const at: int32 = uiInstanceCount();
			let linePage: GlyphPage = NO_GLYPH_PAGE;
			let mixed: boolean = false;
			for (let k: int32 = line.first; k < line.first + line.count; k++) {
				const p: PlacedGlyph = text.placed[k];
				if (p.w <= 0.0 || p.h <= 0.0) { continue; }
				if (p.page != seenPage) {
					kind = glyphPageKind(p.page);
					seenPage = p.page;
				}
				if (passes == 2 && (kind == PageKind.Rgba) != (pass == 1)) { continue; }
				if (p.page != viewPage) {
					view = glyphPageView(glyphPageHandle(p.page));
					viewPage = p.page;
					markGlyphPageDrawn(p.page);
					if (space.instanced) { useGlyphRun(view, blend); }
				}
				if (linePage == NO_GLYPH_PAGE) { linePage = p.page; }
				if (p.page != linePage) { mixed = true; }
				const run: Color = styled && p.run != NO_RUN ? text.runs[p.run].color.tinted(col) : col;
				const fill: Color = kind == PageKind.Rgba ? rgba(1.0, 1.0, 1.0, run.a) : run;
				emitGlyph(space, blend, view, p, kind, fill);
			}
			text.placedLines[li].emitAt = lineEmits && !uiWritesSpilled() ? at : NOT_EMITTED;
			text.placedLines[li].emitCount = uiInstanceCount() - at;
			text.placedLines[li].emitPage = mixed ? NO_GLYPH_PAGE : linePage;
		}
	}
	text.emitKey = lineEmits ? key : NO_LINE_EMIT_KEY;
	text.linesEmitted = lineEmits;
	if (lineEmits && !sameColours) {
		text.emitRunColours.length = 0;
		for (const r of text.runs) { text.emitRunColours.push(r.color); }
	}
	if (styled) { emitDecorations(blend, text, world, na, false); }
	if (instanced) { emitCaret(blend, text, world, na); }
}

function emitIcon(s: Scene2D, i: int32, world: Transform2D, col: Color): void {
	const scale: float32 = currentRenderScale();
	const placed: PlacedIcon = placeIcon(
		s.payloads[i], s.contents[i].w, s.contents[i].h, world, scale, s.views.length == 0,
	);
	if (placed.refused || placed.settling) { s.retry.push(i); }
	if (!placed.drawn) { return; }
	emitMask(s.paints[i].blend, world, placed.exact, placed.glyph, PageKind.Coverage, col);
}

// Draws the picture from its mask tile, its origin on the nearest device pixel as an icon's is.
function emitPictureMask(s: Scene2D, i: int32, world: Transform2D, na: float32): boolean {
	const blend: BlendMode = s.paints[i].blend;
	const plain: boolean = blend == BlendMode.Alpha && uiInstancingAvailable() && s.shaderOf(i) == NO_SHADER &&
		!projecting();
	const index: int32 = pictureTile(s, i, world, plain);
	const p: Picture | null = s.meshes[s.payloads[i]].picture;
	if (index < 0 || p == null || p.tint == null) { return false; }
	const tile: GlyphTile = glyphAtlas.tile(index);
	const [u0, v0, u1, v1] = tile.uvRect();
	const box: MaskBox = pictureBox(s, i);
	const scale: float32 = currentRenderScale();
	const left: float32 = Math.floor(world.tx * scale + 0.5) as float32 + (box.x as float32);
	const top: float32 = Math.floor(world.ty * scale + 0.5) as float32 + (box.y as float32);
	const glyph: PlacedGlyph = {
		tile: index, page: tile.page, x: left - (Math.floor(world.tx * scale) as float32),
		y: top - (Math.floor(world.ty * scale) as float32), w: box.w as float32, h: box.h as float32,
		u0: u0, v0: v0, u1: u1, v1: v1, run: NO_RUN,
	};
	emitMask(blend, world, true, glyph, PageKind.Mask, p.tint.faded(na));
	return true;
}

function emitMask(
	blend: BlendMode, world: Transform2D, exact: boolean, glyph: PlacedGlyph, kind: PageKind, col: Color,
): void {
	const scale: float32 = currentRenderScale();
	const space: GlyphSpace = {
		world: world,
		affine: exact ? deviceGrid : world,
		exact: exact,
		instanced: uiInstancingAvailable(),
		originX: Math.floor(world.tx * scale) as float32,
		originY: Math.floor(world.ty * scale) as float32,
		scale: scale,
		shiftX: originXOffset(),
		shiftY: originYOffset(),
	};
	setSampler(Smooth.On, false);
	markGlyphPageDrawn(glyph.page);
	const view: uint32 = glyphPageView(glyphPageHandle(glyph.page));
	if (space.instanced) { useGlyphRun(view, blend); }
	emitGlyph(space, blend, view, glyph, kind, col);
	setSampler(Smooth.Inherit, false);
}

function emitStyledImage(
	s: Scene2D,
	i: int32,
	t: Tile,
	world: Transform2D,
	col: Color,
	sizeX: float32,
	sizeY: float32,
	lbMin: Vec2,
): boolean {
	const styleIndex: int32 = s.imageStyleOf(i);
	if (styleIndex == NO_IMAGE_STYLE) { return false; }
	const style = imageStyles[styleIndex];
	const fitted = fitImage(t, sizeX, sizeY, style.fit);
	if (fitted.w <= 0.0 || fitted.h <= 0.0) { return true; }
	const origin = vec2(lbMin.x + fitted.x, lbMin.y + fitted.y) * world;
	drawUiInstance(t.source.view(), s.paints[i].blend, {
		...uiInstance(InstanceMode.Image, world, origin.x, origin.y, fitted.w, fitted.h, col),
		uvRadii: [fitted.u0, fitted.v0, fitted.u1, fitted.v1],
		borders: [
			style.radii.topLeft, style.radii.topRight,
			style.radii.bottomRight, style.radii.bottomLeft,
		],
		params: [t.u0, t.v0, t.u1],
		params1: [style.grayscale ? 1.0 : 0.0, t.alphaPremultiplied ? 1.0 : 0.0, t.v1, 0.0],
	});
	return true;
}

function drawnEnd(s: Scene2D, p: int32): int32 {
	const total: int32 = s.tileCells[p].length as int32;
	const first: int32 = s.tileGroups[p].first;
	const window: int32 = s.tileGroups[p].count;
	return window >= total - first ? total : first + window;
}

function tileTint(c: Color, col: Color): Color {
	return rgba(c.r * col.r, c.g * col.g, c.b * col.b, c.a * col.a);
}

function emitTiles(
	s: Scene2D, i: int32, world: Transform2D, col: Color, blend: BlendMode, instanced: boolean,
): void {
	const p: int32 = s.payloads[i];
	const end: int32 = drawnEnd(s, p);
	let open: boolean = false;
	let view: uint32 = 0;
	let premultiplied: boolean = false;
	for (let k: int32 = s.tileGroups[p].first; k < end; k++) {
		const m: Transform2D = world * cellMatrix(s.tileCells[p][k]);
		const tint: Color = tileTint(s.tileCells[p][k].color, col);
		if (instanced) {
			const tileView: uint32 = s.tileCells[p][k].tile.source.view();
			const cellPremultiplied: boolean = s.tileCells[p][k].tile.alphaPremultiplied;
			if (!open || tileView != view || cellPremultiplied != premultiplied) {
				beginSprites(tileView, cellPremultiplied, blend);
				open = true;
				view = tileView;
				premultiplied = cellPremultiplied;
			}
			appendTile(s.tileCells[p][k].tile, m, tint);
		} else {
			quadTile(s.tileCells[p][k].tile, m, tint, blend);
		}
	}
}

function appendTile(t: Tile, m: Transform2D, tint: Color): void {
	const origin = vec2(t.dx, t.dy) * m;
	appendSprite(m, origin.x, origin.y, t.w, t.h, t.u0, t.v0, t.u1, t.v1, tint);
}

function quadTile(t: Tile, m: Transform2D, tint: Color, blend: BlendMode): void {
	imageQuad(
		t, vec2(t.dx, t.dy) * m, vec2(t.dx + t.w, t.dy) * m, vec2(t.dx + t.w, t.dy + t.h) * m,
		vec2(t.dx, t.dy + t.h) * m, tint, blend,
	);
}

function emitPlainImage(
	s: Scene2D, i: int32, t: Tile, world: Transform2D, col: Color, blend: BlendMode,
	instanced: boolean, tl: Vec2, sizeX: float32, sizeY: float32,
): boolean {
	if (!instanced || s.imageStyleOf(i) != NO_IMAGE_STYLE) { return false; }
	const view: uint32 = t.source.currentView();
	if (view == STALE_VIEW) { return false; }
	drawSpriteAffine(
		view, t.alphaPremultiplied, blend, world, tl.x, tl.y, sizeX, sizeY,
		t.u0, t.v0, t.u1, t.v1, col);
	return true;
}

function emitImage(
	s: Scene2D, i: int32, t: Tile, world: Transform2D, col: Color, blend: BlendMode,
	instanced: boolean, tl: Vec2, tr: Vec2, br: Vec2, bl: Vec2,
	sizeX: float32, sizeY: float32, lbMin: Vec2,
): void {
	if (emitStyledImage(s, i, t, world, col, sizeX, sizeY, lbMin)) { return; }
	if (instanced) {
		drawSpriteAffine(
			t.source.view(), t.alphaPremultiplied, blend, world, tl.x, tl.y, sizeX, sizeY,
			t.u0, t.v0, t.u1, t.v1, col);
	} else {
		imageQuad(t, tl, tr, br, bl, col, blend);
	}
}

function fillFlags(f: BoxFill): float32 {
	const oklab: float32 = f.space == GradientSpace.Oklab ? 1.0 : 0.0;
	const dither: float32 = f.dither ? 2.0 : 0.0;
	return oklab + dither;
}

function fillParams(f: BoxFill): [float32, float32, float32, float32] {
	match (f.kind) {
		BoxFillKind.Linear => { return [f.angle, f.fromStop, f.toStop, 0.0]; },
		BoxFillKind.Slash => { return [f.stripe, f.gap, 0.0, 0.0]; },
		BoxFillKind.Checker => { return [f.cell, 0.0, 0.0, 0.0]; },
		BoxFillKind.Solid => { return [0.0, 0.0, 0.0, 0.0]; },
	}
}

function shadowOffset(offset: float32, aligned: boolean, device: float32): float32 {
	return aligned ? snapOffset(offset * device) / device : offset;
}

function dropMargin(
	shadows: Readonly<Span<BoxShadow>>, aligned: boolean, deviceAX: float32, deviceDX: float32,
): Vec2 {
	let mx: float32 = 0.0;
	let my: float32 = 0.0;
	for (const shadow of shadows) {
		if (shadow.inset || !(shadow.color.a > 0.0)) { continue; }
		const grow: float32 = shadow.spread > 0.0 ? shadow.spread : 0.0;
		const reach: float32 = 3.0 * shadow.blur + grow;
		const ox: float32 = shadowOffset(shadow.offsetX, aligned, deviceAX);
		const oy: float32 = shadowOffset(shadow.offsetY, aligned, deviceDX);
		const x: float32 = reach + (ox < 0.0 ? -ox : ox);
		const y: float32 = reach + (oy < 0.0 ? -oy : oy);
		if (x > mx) { mx = x; }
		if (y > my) { my = y; }
	}
	return vec2(mx, my);
}

function drawBoxShadow(
	world: Transform2D, at: Vec2, w: float32, h: float32, half: Vec2,
	radii: [float32, float32, float32, float32], shadow: BoxShadow,
	aligned: boolean, deviceAX: float32, deviceDX: float32, na: float32, blend: BlendMode,
): void {
	const c: Color = shadow.color;
	const smallest: float32 = half.x < half.y ? half.x : half.y;
	const spread: float32 = !shadow.inset && shadow.spread < -smallest ? -smallest : shadow.spread;
	drawUiInstance(sharedGlyphView(), blend, {
		...uiInstance(InstanceMode.Shadow, world, at.x, at.y, w, h, transparent),
		uvRadii: radii,
		borders: [half.x, half.y, shadow.blur, shadow.inset ? 1.0 : 0.0],
		params1: [
			shadowOffset(shadow.offsetX, aligned, deviceAX),
			shadowOffset(shadow.offsetY, aligned, deviceDX),
			spread,
			0.0,
		],
		extra: rgba(c.r, c.g, c.b, c.a * na),
	});
}

// GPUI's insert_quad (window.rs:5283 @a923622) for a box with a border and no fill: the box again
// for each strip around its interior, so the interior is not shaded for nothing. A filled box stays
// whole, because without a depth pass its parts shade the same pixels.
function emitHollowBox(box: UiInstance, scale: float32, blend: BlendMode): boolean {
	const deviceX: float32 = box.affine.a * scale;
	const deviceY: float32 = box.affine.d * scale;
	const most: float32 = deviceX > deviceY ? deviceX : deviceY;
	const [tl, tr, br, bl] = box.uvRadii;
	const [left, top, right, bottom] = box.borders;
	const whole: Bounds2D = {
		xMin: box.x * scale, yMin: box.y * scale,
		xMax: box.x * scale + box.w * deviceX, yMax: box.y * scale + box.h * deviceY,
	};
	const inside = boxInterior(whole, [tl * most, tr * most, br * most, bl * most],
		[left * deviceX, top * deviceY, right * deviceX, bottom * deviceY]);
	if (inside == null) { return false; }
	for (const part of stripsAround(whole, inside)) {
		drawUiInstancePart(sharedGlyphView(), blend, box, {
			xMin: part.xMin / scale, yMin: part.yMin / scale,
			xMax: part.xMax / scale, yMax: part.yMax / scale,
		});
	}
	return true;
}

// cardOneInstance: one visible shadow with no spread over a solid fill is ONE instance carrying
// shadow, fill and border; an inset one also needs an opaque solid border, because its shader path
// draws no fill under the ring. Anything else is GPUI's paint order as instances: drop shadows, the
// fill, inset shadows, then the border. The visible box is snapped before its quad is inflated,
// otherwise a fractional shadow margin moves the reconstructed fill edge off the device grid.
function emitBox(
	s: Scene2D, i: int32, world: Transform2D, na: float32, col: Color, blend: BlendMode,
	quad: Bounds2D,
): void {
	const at = vec2(quad.xMin, quad.yMin) * world;
	const w: float32 = quad.xMax - quad.xMin;
	const h: float32 = quad.yMax - quad.yMin;
	const payload: int32 = s.payloads[i];
	if (payload == NO_BOX_STYLE) {
		drawUiInstance(sharedGlyphView(), blend,
			uiInstance(InstanceMode.Box, world, at.x, at.y, w, h, col));
		return;
	}
	const aligned: boolean = axisAligned(world.a, world.b, world.c, world.d);
	const scale: float32 = currentRenderScale();
	const deviceAX: float32 = aligned ? world.a * scale : 0.0;
	const deviceDX: float32 = aligned ? world.d * scale : 0.0;
	const corner: CornerRadii = boxStyles[payload].radii;
	const side: BorderWidths = boxStyles[payload].borders;
	const fill: BoxFill = boxStyles[payload].fill;
	const radii: [float32, float32, float32, float32] =
		[corner.topLeft, corner.topRight, corner.bottomRight, corner.bottomLeft];
	let borders: [float32, float32, float32, float32] = [side.left, side.top, side.right, side.bottom];
	if (aligned) {
		borders = [
			snapStroke(borders[0] * deviceAX) / deviceAX,
			snapStroke(borders[1] * deviceDX) / deviceDX,
			snapStroke(borders[2] * deviceAX) / deviceAX,
			snapStroke(borders[3] * deviceDX) / deviceDX,
		];
	}
	const source: Color = boxStyles[payload].borderColor;
	const edge: Color = rgba(source.r, source.g, source.b, source.a * na);
	const bordered: boolean = borders[0] + borders[1] + borders[2] + borders[3] > 0.0;
	const dashes: float32 = boxStyles[payload].borderStyle === BorderStyle.Dashed ? 2.0 : 0.0;
	const seeThrough: float32 = dashes + (bordered ? 1.0 - source.a : 0.0);
	let visible: int32 = 0;
	let insets: int32 = 0;
	let only: int32 = 0;
	for (let k: int32 = 0; k < (boxStyles[payload].shadows.length as int32); k++) {
		if (!(boxStyles[payload].shadows[k].color.a > 0.0)) { continue; }
		visible = visible + 1;
		only = k;
		if (boxStyles[payload].shadows[k].inset) { insets = insets + 1; }
	}
	const filled: boolean = fill.kind !== BoxFillKind.Solid;
	const oneCard: boolean = visible == 0 || (visible == 1 &&
		boxStyles[payload].shadows[only].spread == 0.0 && (insets == 0 || seeThrough == 0.0));
	if (!filled && oneCard) {
		let params1: [float32, float32, float32, float32] = [0.0, 0.0, 0.0, 0.0];
		let extra: Color = transparent;
		if (visible == 1) {
			const shadow: BoxShadow = boxStyles[payload].shadows[only];
			params1 = [
				shadowOffset(shadow.offsetX, aligned, deviceAX),
				shadowOffset(shadow.offsetY, aligned, deviceDX),
				shadow.blur,
				shadow.inset ? 1.0 : 0.0,
			];
			extra = rgba(shadow.color.r, shadow.color.g, shadow.color.b, shadow.color.a * na);
		}
		const box: UiInstance = {
			...uiInstance(InstanceMode.Box, world, at.x, at.y, w, h, col),
			uvRadii: radii,
			borders: borders,
			params: [seeThrough, 0.0, 0.0],
			params1: params1,
			border: edge,
			extra: extra,
		};
		const hollow: boolean = aligned && visible == 0 && col.a <= 0.0 &&
			rowUnseen(s, i, 0.0) && instancePartsAvailable();
		if (!hollow || !emitHollowBox(box, scale, blend)) {
			drawUiInstance(sharedGlyphView(), blend, box);
		}
		return;
	}
	const margin: Vec2 = dropMargin(boxStyles[payload].shadows, aligned, deviceAX, deviceDX);
	const boxAt = vec2(quad.xMin + margin.x, quad.yMin + margin.y) * world;
	const bw: float32 = w - 2.0 * margin.x;
	const bh: float32 = h - 2.0 * margin.y;
	const half: Vec2 = vec2(bw * 0.5, bh * 0.5);
	for (const shadow of boxStyles[payload].shadows) {
		if (shadow.inset || !(shadow.color.a > 0.0)) { continue; }
		drawBoxShadow(world, at, w, h, half, radii, shadow, aligned, deviceAX, deviceDX, na, blend);
	}
	const under: float32 = insets > 0 && seeThrough > 0.0 ? 1.0 : seeThrough;
	drawUiInstance(sharedGlyphView(), blend, {
		...uiInstance(InstanceMode.Box, world, boxAt.x, boxAt.y, bw, bh,
			filled ? fill.from.faded(na) : col),
		uvRadii: radii,
		borders: borders,
		params: [under, (fill.kind as int32) as float32, fillFlags(fill)],
		params1: fillParams(fill),
		border: insets > 0 ? transparent : edge,
		extra: filled ? fill.to.faded(na) : transparent,
	});
	if (insets == 0) { return; }
	for (const shadow of boxStyles[payload].shadows) {
		if (!shadow.inset || !(shadow.color.a > 0.0)) { continue; }
		drawBoxShadow(world, boxAt, bw, bh, half, radii, shadow, aligned, deviceAX, deviceDX, na,
			blend);
	}
	if (edge.a > 0.0 && bordered) {
		drawUiInstance(sharedGlyphView(), blend, {
			...uiInstance(InstanceMode.Box, world, boxAt.x, boxAt.y, bw, bh, transparent),
			uvRadii: radii,
			borders: borders,
			params: [seeThrough, 0.0, 0.0],
			border: edge,
		});
	}
}

function emitNode(
	s: Scene2D, i: int32, world: Transform2D, na: float32, col: Color,
	tl: Vec2, tr: Vec2, br: Vec2, bl: Vec2, sizeX: float32, sizeY: float32, lbMin: Vec2,
	boxBounds: Bounds2D,
): void {
	const blend: BlendMode = s.paints[i].blend;
	const payload: int32 = s.payloads[i];
	// A shape of operations sets an effect for each; one here would part it from an equal gradient before it.
	const ownEffects: boolean = s.kinds[i] === DrawKind.Graphics &&
		s.meshes[payload].picture == null && (s.meshes[payload].records.length as int32) > 0;
	if (!ownEffects) { setEffect(s.colorMatrixOf(i), s.paints[i].colorAdd, s.paints[i].colorKey); }
	const shader: int32 = s.shaderOf(i);
	const blockAt: int32 = s.shaderBlockAt(i);
	const block = s.shaderBlocks[blockAt..blockAt + shaderBlockFloats(shader)];
	if (shaderTextureCount(shader) == 0) {
		setShader(shader, block);
	} else {
		setShader(shader, block, s.shaderTexturesAt(i));
	}
	setSampler(s.paints[i].smooth, s.paints[i].tileWrap);
	// P2: a flat quad becomes one instance instead of six transformed vertices, whenever the
	// program can express it. `tl` is the origin because it is what the node's local
	// (xMin,yMin) maps to, and the shader rebuilds the other three corners from the same
	// affine - so a rotated quad is the same pixels by construction and not by a second code
	// path.
	//
	// A Rect goes to the UNIFIED UI pipeline and a Sprite or an Anim to the flat sprite one,
	// and that is the line guardrail 8 draws: a box is a UI primitive whose edges are covered
	// analytically, a sheet quad is a sprite that never runs SDF maths. benchSprites is the
	// scene that measures the second half of that sentence.
	const instanced: boolean = spriteInstancingAvailable();
	match (s.kinds[i]) {
		DrawKind.Rect => {
			if (uiInstancingAvailable() || payload != NO_BOX_STYLE) {
				emitBox(s, i, world, na, col, blend, boxBounds);
			} else {
				fillQuad(tl, tr, br, bl, col, blend);
			}
		},
		DrawKind.Sprite => {
			if (!emitPlainImage(s, i, s.contents[i].tile, world, col, blend, instanced,
				tl, sizeX, sizeY)) {
				emitImage(s, i, s.contents[i].tile, world, col, blend, instanced,
					tl, tr, br, bl, sizeX, sizeY, lbMin);
			}
		},
		DrawKind.Anim => {
			const frame: int32 = animFrame(s, i);
			if (frame != NO_FRAME && !emitPlainImage(s, i, s.anims[payload].frames[frame], world,
				col, blend, instanced, tl, sizeX, sizeY)) {
				emitImage(s, i, s.anims[payload].frames[frame], world, col, blend, instanced,
					tl, tr, br, bl, sizeX, sizeY, lbMin);
			}
		},
		DrawKind.Underline => {
			drawUiInstance(sharedGlyphView(), blend, {
				...uiInstance(InstanceMode.Underline, world, tl.x, tl.y, sizeX, sizeY, col),
				borders: [s.contents[i].borderL, s.contents[i].borderT, 0.0, s.contents[i].borderL],
			});
		},
		DrawKind.Selection => {
			const band: Content2D = s.contents[i];
			drawUiInstance(sharedGlyphView(), blend, {
				...uiInstance(InstanceMode.Selection, world, tl.x, tl.y, sizeX, sizeY, col),
				borders: [band.w * 0.5, band.h * 0.5, SELECTION_RADIUS, 0.0],
				params1: [band.borderL, band.borderT, band.borderR, band.borderB],
			});
		},
		DrawKind.Label => {
			emitLabel(s, i, world, col, na);
		},
		DrawKind.Icon => {
			emitIcon(s, i, world, col);
		},
		DrawKind.Graphics => {
			emitGraphics(s, i, world, na, blend);
		},
		DrawKind.ScaleGrid => {
			renderScaleGrid(s, i, world, col);
		},
		DrawKind.TileGroup => {
			emitTiles(s, i, world, col, blend, instanced);
		},
		DrawKind.Group | DrawKind.Mask => {},
	}
}

function emitGraphics(
	s: Scene2D, i: int32, world: Transform2D, na: float32, blend: BlendMode,
): void {
	if (emitPictureMask(s, i, world, na)) { return; }
	const geometry: GraphicsMesh = s.meshes[s.payloads[i]];
	const ops: float32[] = geometry.records;
	const opTotal: int32 = ops.length as int32;
	if (opTotal == 0) {
		drawMeshRange(
			geometry.mesh, geometry.edges, geometry.indices, 0,
			geometry.indices.length as int32, geometry.source.view(),
			geometry.alphaPremultiplied, blend, world, na);
	} else {
		const stride: int32 = GRAPHICS_OP_FLOATS;
		for (let oi: int32 = 0; oi + stride <= opTotal; oi += stride) {
			const kind: int32 = ops[oi + GFX_OP_KIND] as int32;
			const offset: int32 = ops[oi + GFX_OP_INDEX_OFFSET] as int32;
			const count: int32 = ops[oi + GFX_OP_INDEX_COUNT] as int32;
			if (kind == GraphicsOpKind.Mesh as int32) {
				setEffect(
					s.colorMatrixOf(i), s.paints[i].colorAdd, s.paints[i].colorKey,
				);
				drawMeshRange(
					geometry.mesh, geometry.edges, geometry.indices, offset, count,
					geometry.source.view(), geometry.alphaPremultiplied, blend, world, na);
			} else {
				const c0: Color = rgba(
					ops[oi + GFX_OP_COLOR0], ops[oi + GFX_OP_COLOR0 + 1],
					ops[oi + GFX_OP_COLOR0 + 2], ops[oi + GFX_OP_COLOR0 + 3]);
				const c1: Color = rgba(
					ops[oi + GFX_OP_COLOR1], ops[oi + GFX_OP_COLOR1 + 1],
					ops[oi + GFX_OP_COLOR1 + 2], ops[oi + GFX_OP_COLOR1 + 3]);
				const c2: Color = rgba(
					ops[oi + GFX_OP_COLOR2], ops[oi + GFX_OP_COLOR2 + 1],
					ops[oi + GFX_OP_COLOR2 + 2], ops[oi + GFX_OP_COLOR2 + 3]);
				const rampAt: int32 = rampFloats(kind) > 0 ? (ops[oi + GFX_OP_PARAMS + 3] as int32) * GRADIENT_RAMP_FLOATS : 0;
				setGradientEffect(
					s.colorMatrixOf(i), s.paints[i].colorAdd, s.paints[i].colorKey,
					kind, ops[oi + GFX_OP_SPACE] as int32,
					ops[oi + GFX_OP_DITHER] != 0.0, ops[oi + GFX_OP_MIDDLE],
					ops[oi + GFX_OP_PARAMS], ops[oi + GFX_OP_PARAMS + 1],
					ops[oi + GFX_OP_PARAMS + 2], ops[oi + GFX_OP_PARAMS + 3],
					c0, c1, c2, geometry.ramps[rampAt..rampAt + rampFloats(kind)]);
				drawMeshRange(
					geometry.mesh, geometry.edges, geometry.indices, offset, count, 0, false,
					blend, world, na);
			}
		}
	}
}

function rampFloats(kind: int32): int32 {
	const ramped: boolean = kind == GraphicsOpKind.LinearRamp as int32 || kind == GraphicsOpKind.FocalRadialRamp as int32;
	return ramped ? GRADIENT_RAMP_FLOATS : 0;
}

// A filter target always starts empty: what is not drawn into it must not composite.
const transparent: Color = rgba(0.0, 0.0, 0.0, 0.0);

let poolTargets: Vec<RenderTarget> = [];
let poolOwner: Vec<int32> = [];
let poolSerial: Vec<int32> = [];
let poolRow: Vec<int32> = [];
let poolSeq: Vec<int32> = [];
let poolClock: int32 = 0;
let heldRow: int32 = NO_NODE_2D;
let adoptFrom: int32 = -1;
let adoptSerial: int32 = 0;
let adoptMissed: boolean = false;
let freshFilters: int32 = 0;

export function acquireFrameTarget(w: int32, h: int32): RenderTarget { return acquireTarget(w, h); }
export function renderTargetsAlive(): int32 { return poolTargets.length as int32; }

export function closeContextTargets(id: int32): void {
	let i: int32 = 0;
	while (i < (poolTargets.length as int32)) {
		if (poolOwner[i] != id) {
			i = i + 1;
			continue;
		}
		poolTargets[i].close();
		const last: int32 = (poolTargets.length as int32) - 1;
		poolTargets[i] = poolTargets[last];
		poolOwner[i] = poolOwner[last];
		poolSerial[i] = poolSerial[last];
		poolRow[i] = poolRow[last];
		poolSeq[i] = poolSeq[last];
		poolTargets.pop();
		poolOwner.pop();
		poolSerial.pop();
		poolRow.pop();
		poolSeq.pop();
	}
}

function holdTargets(row: int32, adopted: DrawContext2D | null): void {
	heldRow = row;
	adoptFrom = adopted !== null ? adopted.id : -1;
	adoptSerial = adopted !== null ? adopted.resetSerial : 0;
	adoptMissed = false;
}

function releaseHold(): boolean {
	adoptFrom = -1;
	heldRow = NO_NODE_2D;
	return !adoptMissed;
}

function adoptPoolContext(): void {
	const generation: int32 = contextGeneration();
	for (let i: int32 = 0; i < (poolTargets.length as int32); i++) {
		if (poolTargets[i].generation == generation) { continue; }
		poolTargets[i].resize(poolTargets[i].width, poolTargets[i].height);
	}
}

function oldestHeld(): int32 {
	let best: int32 = -1;
	for (let i: int32 = 0; i < (poolTargets.length as int32); i++) {
		if (poolOwner[i] != adoptFrom || poolSerial[i] != adoptSerial) { continue; }
		if (poolRow[i] == heldRow && (best < 0 || poolSeq[i] < poolSeq[best])) { best = i; }
	}
	return best;
}

function acquireTarget(w: int32, h: int32): RenderTarget {
	adoptPoolContext();
	const owner: DrawContext2D = currentContext();
	if (adoptFrom >= 0) {
		const held: int32 = oldestHeld();
		if (held >= 0 && poolTargets[held].width == w && poolTargets[held].height == h) {
			poolOwner[held] = owner.id;
			poolSerial[held] = contextSerial(owner.id);
			return poolTargets[held];
		}
		adoptMissed = true;
	}
	for (let i: int32 = 0; i < (poolTargets.length as int32); i++) {
		const free: boolean = contextSerial(poolOwner[i]) != poolSerial[i];
		if (free && poolTargets[i].width == w && poolTargets[i].height == h) {
			poolOwner[i] = owner.id;
			poolSerial[i] = contextSerial(owner.id);
			poolRow[i] = heldRow;
			poolSeq[i] = poolClock;
			poolClock = poolClock + 1;
			return poolTargets[i];
		}
	}
	const target: RenderTarget = RenderTarget.allocate(w, h, PixelFormat.Rgba8, true);
	poolTargets.push(target);
	poolOwner.push(owner.id);
	poolSerial.push(contextSerial(owner.id));
	poolRow.push(heldRow);
	poolSeq.push(poolClock);
	poolClock = poolClock + 1;
	return target;
}

// Guardrail 3: downsample by 2^k, then blur at a one-texel step - never widen the tap
// spacing. The shader is a five-tap linear-sampled Gaussian whose offsets (1.384615 and
// 3.230769 texels) are the classic sigma-2 kernel, so it is only a Gaussian when `dir` is one
// texel. The pre-P1 code passed `radius / size`, which put the outer taps at 3.2 * radius
// texels: at radius 12 that samples 39 texels away and the result is a comb, not a blur.
// Halving until the radius is about two texels keeps the kernel in its valid regime and makes
// a wide blur cheaper rather than more wrong.
export function blurTargetPooled(
	rt: RenderTarget,
	w: int32,
	h: int32,
	radius: float32,
): RenderTarget {
	let src: RenderTarget = rt;
	let sw: int32 = w;
	let sh: int32 = h;
	let r: float32 = radius;
	while (r > 2.0 && sw >= 8 && sh >= 8) {
		const dw: int32 = sw / 2;
		const dh: int32 = sh / 2;
		const dst: RenderTarget = acquireTarget(dw, dh);
		beginTarget(dst, dw as float32, dh as float32, 1.0, 0.0, 0.0, transparent);
		blitTarget(src, dw as float32, dh as float32);
		endTarget();
		src = dst;
		sw = dw;
		sh = dh;
		r = r * 0.5;
	}
	const tmp: RenderTarget = acquireTarget(sw, sh);
	beginTarget(tmp, sw as float32, sh as float32, 1.0, 0.0, 0.0, transparent);
	blurPass(src.asTexture(), 1.0 / (sw as float32), 0.0);
	endTarget();
	const out: RenderTarget = acquireTarget(sw, sh);
	beginTarget(out, sw as float32, sh as float32, 1.0, 0.0, 0.0, transparent);
	blurPass(tmp.asTexture(), 0.0, 1.0 / (sh as float32));
	endTarget();
	return out;
}

// One half-scale copy. `BlendMode.None` writes the source through instead of compositing it
// over the target's transparent black, which would otherwise darken every edge texel.
function blitTarget(src: RenderTarget, w: float32, h: float32): void {
	// The target starts with no colour effect, but its sampler inherits the scene default.
	// State both requirements explicitly: downsampling is linear-clamp and effect-free.
	setEffect(NO_COLOR_MATRIX, rgba(0.0, 0.0, 0.0, 0.0), rgba(0.0, 0.0, 0.0, 0.0));
	setSampler(Smooth.On, false);
	imageQuad(
		premultipliedTargetTile(src, w, h),
		vec2(0.0, 0.0), vec2(w, 0.0), vec2(w, h), vec2(0.0, h),
		rgba(1.0, 1.0, 1.0, 1.0), BlendMode.None);
}

function throughTarget(s: Scene2D, i: int32): boolean {
	return s.filters[i].steps.length > 0 || s.projected(i);
}

function drawRow(s: Scene2D, i: int32, a: float32, vw: float32, vh: float32): void {
	if (!s.orders[i].visible) { return; }
	if (throughTarget(s, i)) {
		drawFiltered(s, i, a, vw, vh);
		return;
	}
	drawContent(s, i, a, s.paints[i].alpha, vw, vh);
}

export function draw(this n: NodeRef, a: float32, vw: float32, vh: float32): void {
	drawRow(n.scene, n.liveRow("draw"), a, vw, vh);
}

function writesWhereSourceIsEmpty(blend: BlendMode): boolean {
	return blend == BlendMode.None || blend == BlendMode.Multiply || blend == BlendMode.Min;
}

function raisesAlpha(matrix: Mat4, add: Color): boolean {
	return add.a != 0.0 || matrix.m14 != 0.0 || matrix.m24 != 0.0 || matrix.m34 != 0.0;
}

function rowUnseen(s: Scene2D, i: int32, alpha: float32): boolean {
	return alpha == 0.0 && !writesWhereSourceIsEmpty(s.paints[i].blend) &&
		s.shaderOf(i) == NO_SHADER && !raisesAlpha(s.colorMatrixOf(i), s.paints[i].colorAdd);
}

function filteredUnseen(s: Scene2D, i: int32, alpha: float32): boolean {
	if (alpha != 0.0 || writesWhereSourceIsEmpty(s.paints[i].blend)) { return false; }
	const last: int32 = (s.filters[i].steps.length as int32) - 1;
	return last < 0 || s.filters[i].steps[last].kind !== FilterKind.ColorMatrix ||
		!raisesAlpha(s.filters[i].steps[last].matrix, s.filters[i].steps[last].color);
}

function drawOwn(s: Scene2D, i: int32, na: float32, vw: float32, vh: float32): void {
	if (rowUnseen(s, i, na)) {
		s.culls[i] = emptyBounds();
		return;
	}
	const world = s.worlds[i];
	const color: Color = s.paints[i].color;
	const col = rgba(color.r, color.g, color.b, color.a * na);
	const lb = localBounds(s, i, false);
	const tl = vec2(lb.xMin, lb.yMin) * world;
	const tr = vec2(lb.xMax, lb.yMin) * world;
	const br = vec2(lb.xMax, lb.yMax) * world;
	const bl = vec2(lb.xMin, lb.yMax) * world;
	const vb = boxRenderBounds(s, i, world, lb);
	const reshaped: boolean = vb != lb;
	const vtl = reshaped ? vec2(vb.xMin, vb.yMin) * world : tl;
	const vtr = reshaped ? vec2(vb.xMax, vb.yMin) * world : tr;
	const vbr = reshaped ? vec2(vb.xMax, vb.yMax) * world : br;
	const vbl = reshaped ? vec2(vb.xMin, vb.yMax) * world : bl;
	const reach: Bounds2D = {
		xMin: fmin4(vtl.x, vtr.x, vbr.x, vbl.x), yMin: fmin4(vtl.y, vtr.y, vbr.y, vbl.y),
		xMax: fmax4(vtl.x, vtr.x, vbr.x, vbl.x), yMax: fmax4(vtl.y, vtr.y, vbr.y, vbl.y),
	};
	const scoped: boolean = inScope();
	const clipped: boolean = clipIntersectsQuad(vtl, vtr, vbr, vbl);
	const unpainted: boolean = s.kinds[i] === DrawKind.Rect
		&& s.paints[i].color.a <= 0.0
		&& (s.payloads[i] == NO_BOX_STYLE
			|| (rowUnseen(s, i, 0.0) && !boxStyles[s.payloads[i]].paintsAlone()));
	const blank: boolean = s.kinds[i] === DrawKind.Group || s.kinds[i] === DrawKind.Mask
		|| unpainted;
	s.culls[i] = scoped || !clipped || blank ? emptyBounds() : reach;
	const onscreen: boolean = (scoped || seenInPass(s, reach, vw, vh)) && clipped;
	if (onscreen && !blank) {
		emitNode(
			s, i, world, na, col, tl, tr, br, bl,
			lb.xMax - lb.xMin, lb.yMax - lb.yMin, vec2(lb.xMin, lb.yMin), vb,
		);
	}
}

// Inside a target the pass is the target's rect, which for a node with a 3D transform or in a
// scroll scope is its whole plane, not the window: cc culls a render surface's layers against the
// surface's content rect.
function seenInPass(s: Scene2D, b: Bounds2D, vw: float32, vh: float32): boolean {
	if (targetDepth() > 0) {
		const ctx: DrawContext2D = currentContext();
		return b.xMax >= ctx.originX && b.xMin <= ctx.originX + ctx.fbW
			&& b.yMax >= ctx.originY && b.yMin <= ctx.originY + ctx.fbH;
	}
	return seenAt(b, s.view.viewShift, vw, vh);
}

function seenAt(b: Bounds2D, shift: Vec2, vw: float32, vh: float32): boolean {
	return b.xMax >= 0.0 - shift.x && b.xMin <= vw - shift.x
		&& b.yMax >= 0.0 - shift.y && b.yMin <= vh - shift.y;
}

function panOrder(s: Scene2D, vw: float32, vh: float32): void {
	const was: Vec2 = s.view.culledShift;
	const now: Vec2 = s.view.viewShift;
	const dpi: float32 = currentRenderScale();
	for (let p: int32 = 0; p < (s.order.length as int32); p++) {
		const i: int32 = s.order[p];
		const reach: Bounds2D = s.culls[i];
		if (reach.xMin > reach.xMax) { continue; }
		const state: PaintState = paintStateOf(i);
		if (state == PaintState.InTarget) {
			if (s.filters[i].steps.length > 0 && !s.projected(i)
				&& targetRect(reach, was, vw, vh, dpi * s.filters[i].resolutionScale(), false)
					!= targetRect(reach, now, vw, vh, dpi * s.filters[i].resolutionScale(), false)) {
				s.scanNeeded = true;
			}
		} else if (state == PaintState.InLanes) {
			if (seenAt(reach, was, vw, vh) != seenAt(reach, now, vw, vh)) { s.scanNeeded = true; }
		} else if (state == PaintState.Painted && s.queued[i] != s.patchSerial
			&& seenAt(reach, was, vw, vh) != seenAt(reach, now, vw, vh)) {
			s.queued[i] = s.patchSerial;
			s.repaint.push(i);
		}
	}
}

function pushMask(s: Scene2D, i: int32): boolean {
	const world = s.worlds[i];
	const lb = localBounds(s, i, false);
	const tl: Vec2 = vec2(lb.xMin, lb.yMin) * world;
	const tr: Vec2 = vec2(lb.xMax, lb.yMin) * world;
	const bl: Vec2 = vec2(lb.xMin, lb.yMax) * world;
	const round: RoundClip = s.maskRounded(i)
		? roundClipOf(tl, tr, bl, lb.xMax - lb.xMin, lb.yMax - lb.yMin, s.scrolls[s.payloads[i]].radii)
		: NO_ROUND_CLIP;
	return pushRoundedClip(tl, tr, vec2(lb.xMax, lb.yMax) * world, bl, round);
}

export function snappedShift(v: float32, scale: float32): float32 {
	if (scale <= 0.0) { return v; }
	return (Math.round((v * scale) as float64) as float32) / scale;
}

function localShift(s: Scene2D, i: int32, scale: float32): Vec2 {
	const by: Vec2 = scopeShift(s, i, s.worlds[i]);
	return vec2(snappedShift(by.x, scale), snappedShift(by.y, scale));
}

function enterScopeOf(s: Scene2D, i: int32): void {
	const world = s.worlds[i];
	const lb = localBounds(s, i, false);
	const by: Vec2 = localShift(s, i, currentRenderScale());
	enterScope(
		i,
		vec2(lb.xMin, lb.yMin) * world,
		vec2(lb.xMax, lb.yMin) * world,
		vec2(lb.xMax, lb.yMax) * world,
		vec2(lb.xMin, lb.yMax) * world,
		by.x,
		by.y,
	);
}

export function refreshScopes(this s: Scene2D): void {
	const l: DrawContext2D = s.view.context;
	for (let k: int32 = 0; k < l.scopeTotal; k++) {
		const r = l.scopes[k];
		const by: Vec2 = k == l.cameraScope ? s.view.viewShift : localShift(s, r.row, r.scale);
		l.scopes[k] = { ...r, dx: by.x, dy: by.y };
	}
}

function drawContent(
	s: Scene2D,
	i: int32,
	a: float32,
	own: float32,
	vw: float32,
	vh: float32,
): void {
	const na: float32 = a * own;
	drawOwn(s, i, na, vw, vh);
	if (s.scrollScope(i)) {
		enterScopeOf(s, i);
		for (let k: int32 = 0; k < (s.children[i].length as int32); k++) {
			drawRow(s, s.children[i][k], na, vw, vh);
		}
		leaveScope();
		return;
	}
	const masking: boolean = s.kinds[i] === DrawKind.Mask;
	if (!masking || pushMask(s, i)) {
		for (let k: int32 = 0; k < (s.children[i].length as int32); k++) {
			drawRow(s, s.children[i][k], na, vw, vh);
		}
	}
	if (masking) {
		popClip();
	}
}

export function drawOrder(this s: Scene2D, vw: float32, vh: float32): void {
	scanOrder(s, vw, vh, null);
}

export function spliceOrder(this s: Scene2D, old: DrawContext2D, vw: float32, vh: float32): void {
	scanOrder(s, vw, vh, old);
}

function reusable(s: Scene2D, i: int32, old: DrawContext2D): boolean {
	if (paintStateIn(old, i) != PaintState.Painted) { return false; }
	if (s.queued[i] == s.patchSerial || !s.changed[i].isEmpty()) { return false; }
	return continuesLike(old, old.paintStarts[i], old.paintEnds[i]);
}

let overlapRows: Vec<int32> = [];
let overlapBoxes: Vec<Bounds2D> = [];

function keyOf(b: Bounds2D, alongX: boolean): float32 { return alongX ? b.xMin : b.yMin; }

when (debug) {
	function checkNoOverlap(s: Scene2D, parent: int32): void {
		while ((overlapRows.length as int32) > 0) { overlapRows.pop(); }
		while ((overlapBoxes.length as int32) > 0) { overlapBoxes.pop(); }
		let spanX0: float32 = 1e30;
		let spanX1: float32 = -1e30;
		let spanY0: float32 = 1e30;
		let spanY1: float32 = -1e30;
		let widths: float32 = 0.0;
		let heights: float32 = 0.0;
		for (let k: int32 = 0; k < (s.children[parent].length as int32); k++) {
			const c: int32 = s.children[parent][k];
			if (!s.orders[c].visible) { continue; }
			let b: Bounds2D = emptyBounds();
			shiftedBounds(s, c, b, vec2(0.0, 0.0), true, false, s.worlds[c]);
			if (b.xMax <= b.xMin || b.yMax <= b.yMin) { continue; }
			overlapRows.push(c);
			overlapBoxes.push(b);
			if (b.xMin < spanX0) { spanX0 = b.xMin; }
			if (b.xMax > spanX1) { spanX1 = b.xMax; }
			if (b.yMin < spanY0) { spanY0 = b.yMin; }
			if (b.yMax > spanY1) { spanY1 = b.yMax; }
			widths = widths + (b.xMax - b.xMin);
			heights = heights + (b.yMax - b.yMin);
		}
		const alongX: boolean = widths * (spanY1 - spanY0) <= heights * (spanX1 - spanX0);
		const m: int32 = overlapRows.length as int32;
		for (let a: int32 = 1; a < m; a++) {
			const row: int32 = overlapRows[a];
			const box: Bounds2D = overlapBoxes[a];
			let k: int32 = a - 1;
			while (k >= 0 && keyOf(overlapBoxes[k], alongX) > keyOf(box, alongX)) {
				overlapRows[k + 1] = overlapRows[k];
				overlapBoxes[k + 1] = overlapBoxes[k];
				k = k - 1;
			}
			overlapRows[k + 1] = row;
			overlapBoxes[k + 1] = box;
		}
		for (let a: int32 = 0; a < m; a++) {
			const ba: Bounds2D = overlapBoxes[a];
			const reach: float32 = alongX ? ba.xMax : ba.yMax;
			for (let b: int32 = a + 1; b < m && keyOf(overlapBoxes[b], alongX) < reach; b++) {
				const bb: Bounds2D = overlapBoxes[b];
				if (ba.xMin < bb.xMax && bb.xMin < ba.xMax && ba.yMin < bb.yMax && bb.yMin < ba.yMax) {
					console.log(
						`void2d: node ${parent} promised setNoOverlap, but its children ` +
						`${overlapRows[a]} and ${overlapRows[b]} overlap`,
					);
					unreachable;
				}
			}
		}
	}
} else {
	function checkNoOverlap(s: Scene2D, parent: int32): void {}
}

function lanesFor(s: Scene2D, i: int32): boolean {
	return s.orders[i].noOverlap && (s.children[i].length as int32) >= 2;
}

function laneParent(s: Scene2D): int32 {
	const frames: int32 = s.lanes.length as int32;
	return frames > 0 ? s.lanes[frames - 1].row : NO_NODE_2D;
}

function openLanes(s: Scene2D, i: int32, end: int32): void {
	const split: boolean = splitRun();
	s.lanes.push({
		row: i, marks: s.laneMarks.length as int32, opened: paintIndex(), openSplit: split,
		targets: targetCommandCount(),
	});
	s.maskEnds.push(end);
	s.maskKinds.push(Enclosure.Lanes);
}

function closeEnclosure(s: Scene2D): void {
	s.maskEnds.pop();
	match (s.maskKinds.pop()) {
		Enclosure.Clip => { popClip(); },
		Enclosure.Scope => { leaveScope(); },
		Enclosure.Lanes => { closeLanes(s); },
	}
}

function closeLanes(s: Scene2D): void {
	const frame: LaneFrame = s.lanes.pop();
	const recorded: boolean = closeLaneRun();
	const c0: int32 = frame.opened.commands;
	const c1: int32 = commandCount();
	const end: int32 = s.laneMarks.length as int32;
	const reorder: boolean = targetCommandCount() == frame.targets &&
		end > frame.marks && s.laneMarks[frame.marks] == c0 && lanesReorderable(c0, c1);
	const pred: int32 = frame.openSplit ? c0 - 1 : -1;
	layLanes(c0, c1, s.laneMarks[frame.marks..end], reorder, pred, frame.opened);
	remapLaneRows(s, frame.row, c0, c1);
	if (recorded) {
		reopenLast();
	} else {
		restoreLaneRun();
	}
	while ((s.laneMarks.length as int32) > frame.marks) { s.laneMarks.pop(); }
	checkNoOverlap(s, frame.row);
}

function remapLaneRows(s: Scene2D, parent: int32, c0: int32, c1: int32): void {
	const top: int32 = s.slots[parent];
	for (let q: int32 = top + 1; q < s.orderEnd[top]; q++) {
		const r: int32 = s.order[q];
		if (paintStateOf(r) != PaintState.Painted) { continue; }
		const start: PaintIndex = paintStartOf(r);
		const end: PaintIndex = paintEndOf(r);
		const sprites: int32 = end.spriteInstances - start.spriteInstances;
		const ui: int32 = end.uiInstances - start.uiInstances;
		const vertices: int32 = end.vertices - start.vertices;
		const streams: int32 = (sprites > 0 ? 1 : 0) + (ui > 0 ? 1 : 0) + (vertices > 0 ? 1 : 0);
		if (streams == 0) { continue; }
		let pipeline: Pipeline = Pipeline.Vertex;
		let at: int32 = start.vertices;
		let count: int32 = vertices;
		if (sprites > 0) { pipeline = Pipeline.Sprite; at = start.spriteInstances; count = sprites; }
		if (ui > 0) { pipeline = Pipeline.Ui; at = start.uiInstances; count = ui; }
		const src: int32 = streams == 1 ? laneSourceHolding(pipeline, at, count, c0) : -1;
		if (src < 0) {
			markPaintState(r, PaintState.InLanes);
			continue;
		}
		const out: int32 = laneOutputOf(src, c0);
		const moved: int32 = laneOffsetOf(src, c0) + (at - laneSourceOffsetOf(src, c0));
		const effect: int32 = commandField(out, CMD_EFFECT) as int32;
		const lane: PaintIndex = {
			...start,
			commands: out,
			effects: start.effects,
			blocks: start.blocks,
			shader: commandField(out, CMD_SHADER) as int32,
			block: commandField(out, CMD_SHADER_BLOCK) as int32,
			runOpen: true,
			runStart: commandField(out,
				pipeline == Pipeline.Vertex ? CMD_VERTEX_OFFSET : CMD_INSTANCE_OFFSET) as int32,
			pipeline: pipeline,
			reason: (commandField(out, CMD_BREAK) as int32) as BreakReason,
			view: commandView(out),
			blend: (commandField(out, CMD_BLEND) as int32) as BlendMode,
			sampler: commandField(out, CMD_SAMPLER) as int32,
			effect: effect,
		};
		const placed: PaintIndex = match (pipeline) {
			Pipeline.Sprite => ({ ...lane, spriteInstances: moved }),
			Pipeline.Ui => ({ ...lane, uiInstances: moved }),
			Pipeline.Vertex => ({ ...lane, vertices: moved }),
		};
		const past: PaintIndex = match (pipeline) {
			Pipeline.Sprite => ({ ...placed, spriteInstances: moved + count }),
			Pipeline.Ui => ({ ...placed, uiInstances: moved + count }),
			Pipeline.Vertex => ({ ...placed, points: end.points, vertices: moved + count }),
		};
		recordPaint(r, placed, past);
	}
}

function rowsTouched(s: Scene2D, slot: int32): boolean {
	for (let p: int32 = slot; p < s.orderEnd[slot]; p++) {
		const r: int32 = s.order[p];
		if (s.queued[r] == s.patchSerial || !s.changed[r].isEmpty()) { return true; }
	}
	return false;
}

function filterClean(s: Scene2D, i: int32, old: DrawContext2D): boolean {
	if (old.targetsPending || !old.frameLive || paintStateIn(old, i) != PaintState.InTarget) {
		return false;
	}
	if (inScope() || s.view.viewShift != s.view.culledShift || rowsTouched(s, s.slots[i])) { return false; }
	for (let k: int32 = 0; k < (s.filters[i].steps.length as int32); k++) {
		const step: Filter = s.filters[i].steps[k];
		if (step.kind !== FilterKind.Mask) { continue; }
		const m: int32 = step.mask;
		if (m < 0 || m >= (s.generations.length as int32) || s.generations[m] != step.maskGeneration
			|| s.slots[m] == NO_SLOT || rowsTouched(s, s.slots[m])) { return false; }
	}
	return true;
}

function scanOrder(s: Scene2D, vw: float32, vh: float32, old: DrawContext2D | null): void {
	setSpliceSource(old);
	s.reused = 0;
	freshFilters = 0;
	const n: int32 = s.order.length as int32;
	let p: int32 = 0;
	while (p < n) {
		while ((s.maskEnds.length as int32) > 0 && s.maskEnds[(s.maskEnds.length as int32) - 1] <= p) {
			closeEnclosure(s);
		}
		const i: int32 = s.order[p];
		const end: int32 = s.orderEnd[p];
		if (s.parents[i] != NO_NODE_2D && s.parents[i] == laneParent(s)) {
			splitRun();
			s.laneMarks.push(commandCount());
		}
		const a: float32 = p == 0 ? 1.0 : s.alphas[s.parents[i]];
		if (!s.orders[i].visible || !layerShown(s, i)) {
			markRows(s, p, end, PaintState.Unpainted);
			p = end;
		} else if (throughTarget(s, i)) {
			markRows(s, p, end, PaintState.InTarget);
			const keep: boolean = old !== null && filterClean(s, i, old as DrawContext2D);
			holdTargets(i, keep ? old as DrawContext2D : null);
			drawFiltered(s, i, a, vw, vh);
			const adoptedAll: boolean = releaseHold();
			if (!keep || !adoptedAll) { freshFilters = freshFilters + 1; }
			p = end;
		} else {
			const na: float32 = a * s.paints[i].alpha;
			s.alphas[i] = na;
			if (s.orders[i].layerSlot) {
				if ((s.lanes.length as int32) > 0) {
					console.log(`void2d: layer slot on node ${i} inside a noOverlap subtree`);
					unreachable;
				}
				splitRun();
			}
			const start: PaintIndex = paintIndex();
			let q: int32 = p + 1;
			if (old !== null && reusable(s, i, old as DrawContext2D)) {
				const source: DrawContext2D = old as DrawContext2D;
				const first: PaintIndex = source.paintStarts[i];
				let last: PaintIndex = source.paintEnds[i];
				if (s.kinds[i] !== DrawKind.Mask && !lanesFor(s, i)) {
					while (q < n && joins(s, source, q, last)) {
						last = source.paintEnds[s.order[q]];
						q = q + 1;
					}
				}
				copyPainted(source, first, last);
				continueAfter(first, last, start);
				for (let r: int32 = p; r < q; r++) {
					const j: int32 = s.order[r];
					recordPaint(
						j,
						carried(source.paintStarts[j], first, start),
						carried(source.paintEnds[j], first, start),
					);
				}
				s.reused = s.reused + (q - p);
			} else {
				drawOwn(s, i, na, vw, vh);
				recordPaint(i, start, paintIndex());
			}
			let into: boolean = q == p + 1;
			if (into && s.kinds[i] === DrawKind.Mask) {
				if (s.scrollScope(i)) {
					enterScopeOf(s, i);
					s.maskEnds.push(end);
					s.maskKinds.push(Enclosure.Scope);
				} else if (pushMask(s, i)) {
					s.maskEnds.push(end);
					s.maskKinds.push(Enclosure.Clip);
				} else {
					popClip();
					markRows(s, p + 1, end, PaintState.Unpainted);
					into = false;
					q = end;
				}
			}
			if (into && lanesFor(s, i)) { openLanes(s, i, end); }
			p = into ? p + 1 : q;
		}
	}
	while ((s.maskEnds.length as int32) > 0) { closeEnclosure(s); }
	if (old !== null && freshFilters == 0 && !(old as DrawContext2D).targetsPending
		&& (old as DrawContext2D).frameLive) {
		currentContext().targetsPending = false;
	}
	setSpliceSource(null);
}

function joins(s: Scene2D, source: DrawContext2D, q: int32, last: PaintIndex): boolean {
	const ends: int32 = s.maskEnds.length as int32;
	if (ends > 0 && s.maskEnds[ends - 1] <= q) { return false; }
	const j: int32 = s.order[q];
	if (!s.orders[j].visible || throughTarget(s, j)) { return false; }
	if (s.kinds[j] === DrawKind.Mask || lanesFor(s, j) || s.parents[j] == laneParent(s)) {
		return false;
	}
	if (paintStateIn(source, j) != PaintState.Painted) { return false; }
	if (s.queued[j] == s.patchSerial || !s.changed[j].isEmpty()) { return false; }
	const end: PaintIndex = source.paintEnds[j];
	if (end.commands != last.commands || end.effects != last.effects || end.effect != NO_EFFECT ||
		end.blocks != last.blocks || end.shader != NO_SHADER) {
		return false;
	}
	return source.paintStarts[j] == last;
}

function markRows(s: Scene2D, from: int32, to: int32, state: PaintState): void {
	for (let p: int32 = from; p < to; p++) { markPaintState(s.order[p], state); }
}

function retilable(s: Scene2D, i: int32, redrawn: boolean): boolean {
	if (s.kinds[i] !== DrawKind.TileGroup || redrawn) { return false; }
	if (s.changed[i] != (0 as BitSet<Changed>).incl(Changed.Content)) { return false; }
	const p: int32 = s.payloads[i];
	if (s.tileGroups[p].reshaped) { return false; }
	const start: PaintIndex = paintStartOf(i);
	const end: PaintIndex = paintEndOf(i);
	if (end.vertices != start.vertices || end.uiInstances != start.uiInstances) { return false; }
	const drawn: int32 = Math.max(0, drawnEnd(s, p) - s.tileGroups[p].first);
	return end.spriteInstances - start.spriteInstances == drawn;
}

function queueRetile(s: Scene2D, i: int32): void {
	const p: int32 = s.payloads[i];
	if (s.tileGroups[p].retileSerial == s.patchSerial) { return; }
	s.tileGroups[p].retileSerial = s.patchSerial;
	s.retile.push(i);
}

function rewriteTile(instance: int32, t: Tile, m: Transform2D, tint: Color): void {
	const origin = vec2(t.dx, t.dy) * m;
	rewriteSprite(instance, m, origin.x, origin.y, t.w, t.h, t.u0, t.v0, t.u1, t.v1, tint);
}

function retileRow(s: Scene2D, i: int32): void {
	const p: int32 = s.payloads[i];
	const start: PaintIndex = paintStartOf(i);
	const world: Transform2D = s.worlds[i];
	const color: Color = s.paints[i].color;
	const col: Color = rgba(color.r, color.g, color.b, color.a * s.alphas[i]);
	const first: int32 = s.tileGroups[p].first;
	const end: int32 = drawnEnd(s, p);
	for (let e: int32 = 0; e < (s.tileEdits[p].length as int32); e++) {
		const k: int32 = s.tileEdits[p][e];
		if (k < first || k >= end) { continue; }
		const at: PaintIndex = { ...start, spriteInstances: start.spriteInstances + (k - first) };
		const past: PaintIndex = { ...at, spriteInstances: at.spriteInstances + 1 };
		const m: Transform2D = world * cellMatrix(s.tileCells[p][k]);
		saveRange(at, past);
		const tint: Color = tileTint(s.tileCells[p][k].color, col);
		rewriteTile(at.spriteInstances, s.tileCells[p][k].tile, m, tint);
		noteRange(at, past);
	}
}

// A plain sprite whose only change is where it sits: its record is one sprite instance and
// nothing else, outside every clip and scope, and it stays on screen. Anything else goes through
// drawOwn, which also decides what a sprite that leaves or enters the cull rect records.
function restampable(s: Scene2D, i: int32, vw: float32, vh: float32): boolean {
	if (s.kinds[i] !== DrawKind.Sprite || rowUnseen(s, i, s.alphas[i])) { return false; }
	const bits: BitSet<Changed> = s.changed[i];
	if (!bits.isEmpty() && bits != (0 as BitSet<Changed>).incl(Changed.Local)) { return false; }
	if (s.imageStyleOf(i) != NO_IMAGE_STYLE || s.contents[i].tile.source.currentView() == STALE_VIEW) {
		return false;
	}
	const start: PaintIndex = paintStartOf(i);
	const end: PaintIndex = paintEndOf(i);
	if (end.spriteInstances - start.spriteInstances != 1 || end.vertices != start.vertices ||
		end.uiInstances != start.uiInstances || end.effects != start.effects ||
		start.effect != NO_EFFECT || end.effect != NO_EFFECT || start.mask != NO_MASK ||
		end.blocks != start.blocks || start.shader != NO_SHADER || end.shader != NO_SHADER ||
		(start.scope != NO_SCOPE && start.scope != s.view.context.cameraScope)) { return false; }
	const world: Transform2D = s.worlds[i];
	const lb: Bounds2D = localBounds(s, i, false);
	const tl: Vec2 = vec2(lb.xMin, lb.yMin) * world;
	const tr: Vec2 = vec2(lb.xMax, lb.yMin) * world;
	const br: Vec2 = vec2(lb.xMax, lb.yMax) * world;
	const bl: Vec2 = vec2(lb.xMin, lb.yMax) * world;
	const reach: Bounds2D = {
		xMin: fmin4(tl.x, tr.x, br.x, bl.x), yMin: fmin4(tl.y, tr.y, br.y, bl.y),
		xMax: fmax4(tl.x, tr.x, br.x, bl.x), yMax: fmax4(tl.y, tr.y, br.y, bl.y),
	};
	if (!seenInPass(s, reach, vw, vh)) { return false; }
	s.culls[i] = reach;
	return true;
}

// The record is rewritten without the saveRange/noteRange byte comparison retileRow does: a row
// reaches here because its world moved, so its bytes differ, and the sprite buffer goes up whole
// either way (dirtySprites is one flag). A moved-and-moved-back row uploads the buffer for nothing.
function restampRow(s: Scene2D, i: int32): void {
	const at: int32 = paintStartOf(i).spriteInstances;
	const world: Transform2D = s.worlds[i];
	const color: Color = s.paints[i].color;
	const lb: Bounds2D = localBounds(s, i, false);
	const t: Tile = s.contents[i].tile;
	const origin: Vec2 = vec2(lb.xMin, lb.yMin) * world;
	rewriteSprite(
		at, world, origin.x, origin.y, lb.xMax - lb.xMin, lb.yMax - lb.yMin,
		t.u0, t.v0, t.u1, t.v1, rgba(color.r, color.g, color.b, color.a * s.alphas[i]));
	s.view.context.dirtySprites = true;
}

function descend(s: Scene2D, d: int32, overlapping: boolean, vw: float32, vh: float32): void {
	const top: int32 = s.slots[d];
	if (top == NO_SLOT) { return; }
	const bits: BitSet<Changed> = s.changed[d];
	if (bits == (0 as BitSet<Changed>).incl(Changed.Scroll) && s.scrollScope(d)) { return; }
	if (bits.has(Changed.Tree) || bits.has(Changed.Order) || bits.has(Changed.Filter)) {
		s.scanNeeded = true;
	}
	if (s.kinds[d] === DrawKind.Mask) { s.scanNeeded = true; }
	if (overlapping && s.propagated[d] == s.patchSerial) { return; }
	const end: int32 = s.orderEnd[top];
	let p: int32 = top;
	while (p < end) {
		s.propagationVisits = s.propagationVisits + 1;
		const i: int32 = s.order[p];
		const up: int32 = s.parents[i];
		const world: Transform2D = (p == 0 ? s.view.viewMat : s.childWorld(up)) * s.localMatrices[i];
		const alpha: float32 = ((p == 0 ? 1.0 : s.alphas[up]) * s.paints[i].alpha) as float32;
		const moved: boolean = world != s.worlds[i];
		if (p > top && !moved && alpha == s.alphas[i] && s.changed[i].isEmpty()) {
			p = s.orderEnd[p];
		} else {
			if (overlapping) { s.propagated[i] = s.patchSerial; }
			const state: PaintState = paintStateOf(i);
			if (state == PaintState.InTarget || state == PaintState.InLanes) { s.scanNeeded = true; }
			if (state == PaintState.InTarget) { s.queued[i] = s.patchSerial; }
			if (moved && s.kinds[i] === DrawKind.Mask) { s.scanNeeded = true; }
			const faded: boolean = alpha != s.alphas[i];
			s.worlds[i] = world;
			s.alphas[i] = alpha;
			if (s.kinds[i] === DrawKind.Label) { shapeIfChanged(s, i); }
			if (s.kinds[i] === DrawKind.Graphics) { refinePicture(s, i); meshBounds(s, i); }
			if (state == PaintState.Painted && s.queued[i] != s.patchSerial) {
				if (retilable(s, i, moved || faded)) {
					queueRetile(s, i);
				} else if (restampable(s, i, vw, vh)) {
					s.retile.push(i);
				} else {
					s.queued[i] = s.patchSerial;
					s.repaint.push(i);
				}
			}
			p = p + 1;
		}
	}
}

function emitsLines(s: Scene2D, i: int32): boolean {
	if (s.kinds[i] !== DrawKind.Label) { return false; }
	const payload: int32 = s.payloads[i];
	return payload != NO_LABEL_TEXT && labelTexts[payload].linesEmitted;
}

// The splice after a refused patch copies every row not queued, so the rows this one meant to
// rewrite in place join the queue.
function leaveToSplice(s: Scene2D): boolean {
	for (const i of s.retile) { s.queued[i] = s.patchSerial; }
	return false;
}

export function patchOrder(this s: Scene2D, vw: float32, vh: float32): boolean {
	s.patchSerial = s.patchSerial + 1;
	while ((s.repaint.length as int32) > 0) { s.repaint.pop(); }
	while ((s.retile.length as int32) > 0) { s.retile.pop(); }
	s.scanNeeded = s.structureChanged;
	let sorted: boolean = true;
	let branch: boolean = false;
	let previous: int32 = NO_SLOT;
	for (let k: int32 = 0; k < (s.dirty.length as int32); k++) {
		const slot: int32 = s.slots[s.dirty[k]];
		if (slot == NO_SLOT) { continue; }
		if (slot < previous) { sorted = false; }
		if (s.orderEnd[slot] > slot + 1) { branch = true; }
		previous = slot;
	}
	if (branch) {
		for (let k: int32 = 0; k < (s.dirty.length as int32); k++) {
			s.propagated[s.dirty[k]] = s.patchSerial ^ 1;
		}
	}
	if (sorted || !branch) {
		for (let k: int32 = 0; k < (s.dirty.length as int32); k++) {
			descend(s, s.dirty[k], branch, vw, vh);
		}
	} else {
		for (let k: int32 = 0; k < (s.dirty.length as int32); k++) {
			const slot: int32 = s.slots[s.dirty[k]];
			if (slot != NO_SLOT) { s.dirtySlots.push(slot as float64); }
		}
		s.dirtySlots.sort();
		for (let k: int32 = 0; k < (s.dirtySlots.length as int32); k++) {
			descend(s, s.order[s.dirtySlots[k] as int32], true, vw, vh);
		}
		while ((s.dirtySlots.length as int32) > 0) { s.dirtySlots.pop(); }
	}
	if (s.view.viewShift != s.view.culledShift) { panOrder(s, vw, vh); }
	if (s.scanNeeded) { return leaveToSplice(s); }
	for (let k: int32 = 0; k < (s.repaint.length as int32); k++) {
		const i: int32 = s.repaint[k];
		const start: PaintIndex = paintStartOf(i);
		const end: PaintIndex = paintEndOf(i);
		const segmented: boolean = emitsLines(s, i);
		if (segmented) { beginSegments(start); } else { saveRange(start, end); }
		limitWrites(end);
		resumePaint(start);
		drawOwn(s, i, s.alphas[i], vw, vh);
		const kept: boolean = paintIndex() == end && !writesRefused();
		unlimitWrites();
		if (segmented) { endSegments(start, end); }
		if (!kept) { return leaveToSplice(s); }
		if (!segmented) { noteRange(start, end); }
	}
	for (let k: int32 = 0; k < (s.retile.length as int32); k++) {
		const i: int32 = s.retile[k];
		if (s.queued[i] != s.patchSerial) {
			if (s.kinds[i] === DrawKind.Sprite) { restampRow(s, i); } else { retileRow(s, i); }
			s.retiled = s.retiled + 1;
		}
	}
	return true;
}

// h2d.Object.drawFilters (`h2d/Object.hx:896-956`), which the pre-P1 version got wrong in
// five separate ways. What it does now, and what each line replaces:
//
//   - **the node itself enters the target**, through `drawContent`; before, only `n.children`
//     did, so a filtered Graphics lost its own geometry and kept its children's.
//   - **alpha is applied once.** The subtree goes into the target at alpha 1 and the target is
//     composited at the accumulated alpha. Before, `a * n.alpha` was used for both, so a group
//     at 0.5 came out at 0.25.
//   - **object-local space through a filter matrix**, which here is the translation the
//     emitter subtracts from every vertex (`draw.ms` `originX/originY`). Before, the subtree
//     was re-synced against a second world matrix and then synced back, so it was walked and
//     transformed twice a frame and `localToGlobal` answered in target coordinates in between.
//   - **bounds clipped to the viewport**, so a filtered node mostly offscreen allocates a
//     target the size of the visible part instead of the size of the node.
//   - **no pass is opened here at all.** `beginTarget` brackets a region of the display list;
//     the replay opens the pass, outside the swapchain pass. Before, `beginRT` opened a pass
//     inside the open swapchain pass - sokol's `!_sg.cur_pass.valid` assertion in a debug
//     build, a frame of nothing but the clear colour in release, because the nested `begin2d`
//     also reset the list the frame was being recorded into.
//
// A node with a 3D transform takes the same path with no step or with its chain: the subtree enters
// a target over its whole plane, not the viewport's part of it, because the plane's off-screen part
// can tilt into view, and the result composites through the plane's homography, cc's render surface
// drawn as a RenderPassDrawQuad. Its reach is the clipped image of the plane.
function drawFiltered(s: Scene2D, i: int32, a: float32, vw: float32, vh: float32): void {
	const last: int32 = (s.filters[i].steps.length as int32) - 1;
	const blend: BlendMode = s.paints[i].blend;
	const flat: boolean = !s.projected(i);
	let b = emptyBounds();
	s.culls[i] = emptyBounds();
	if (filteredUnseen(s, i, a * s.paints[i].alpha)) { return; }
	planeRow(s, i, b);
	if (b.xMin >= b.xMax || b.yMin >= b.yMax) { return; }
	if (!flat && !invertible(s.worlds[i])) { return; }
	const dpi: float32 = currentRenderScale();
	const plan: FilterPlan = planFilter(
		b, s.filters[i], s.view.viewShift, vw, vh, dpi, inScope() || !flat);
	const toScreen: Homography2D = flat ? identityHomography() : worldProjection(s, i, s.worlds[i]);
	let seen: Bounds2D = plan.padded;
	if (!flat) {
		seen = emptyBounds();
		clippedBounds(toScreen, plan.padded, seen);
		if (seen.xMax < seen.xMin || (toScreen.g == 0.0 && toScreen.h == 0.0)) { return; }
	}
	// Clipped to the viewport: a target is only ever needed for the part that can be seen.
	const reach: Bounds2D = inScope() ? emptyBounds() : seen;
	s.culls[i] = reach;
	const device: Bounds2D = plan.device;
	if (device.xMax <= device.xMin || device.yMax <= device.yMin) { return; }
	const xMin: float32 = device.xMin / plan.scale;
	const yMin: float32 = device.yMin / plan.scale;
	const rtW: int32 = plan.width;
	const rtH: int32 = plan.height;
	const logicalW: float32 = (rtW as float32) / plan.scale;
	const logicalH: float32 = (rtH as float32) / plan.scale;
	const rt: RenderTarget = acquireTarget(rtW, rtH);

	// The subtree at alpha 1, in target space. One walk, one sync, no GPU call.
	beginTarget(rt, logicalW, logicalH, plan.scale, xMin, yMin, transparent);
	drawContent(s, i, 1.0, 1.0, vw, vh);
	endTarget();
	s.culls[i] = reach;

	if (last < 0) {
		setHomography(toScreen);
		setEffect(NO_COLOR_MATRIX, rgba(0.0, 0.0, 0.0, 0.0), rgba(0.0, 0.0, 0.0, 0.0));
		clearShader();
		setSampler(Smooth.On, false);
		imageQuad(premultipliedTargetTile(rt, rtW as float32, rtH as float32), vec2(xMin, yMin),
			vec2(xMin + logicalW, yMin), vec2(xMin + logicalW, yMin + logicalH),
			vec2(xMin, yMin + logicalH), rgba(1.0, 1.0, 1.0, a * s.paints[i].alpha), blend);
		clearHomography();
		return;
	}
	// Every step but the last renders into a target the next one reads; the last composites into
	// the open pass, which is the whole path when there is one step.
	let sharp: RenderTarget = rt;
	for (let k: int32 = 0; k < last; k++) {
		sharp = runStep(s, i, k, sharp, rt, plan, xMin, yMin, vw, vh);
	}
	const kind: FilterKind = s.filters[i].steps[last].kind;
	const radius: float32 = s.filters[i].steps[last].radius;
	if (kind === FilterKind.Outline || kind === FilterKind.Mask || kind === FilterKind.Shader) {
		sharp = runStep(s, i, last, sharp, rt, plan, xMin, yMin, vw, vh);
	}
	let src: RenderTarget = sharp;
	if (radius > 0.0 && kind !== FilterKind.Outline) {
		src = blurTargetPooled(sharp, rtW, rtH, radius * plan.scale);
	}
	if (!flat) { setHomography(toScreen); }
	compositeFilter(s, i, src, sharp, plan, xMin, yMin, a * s.paints[i].alpha, blend);
	if (!flat) { clearHomography(); }
}

function runStep(
	s: Scene2D, i: int32, k: int32, src: RenderTarget, subtree: RenderTarget, plan: FilterPlan,
	xMin: float32, yMin: float32, vw: float32, vh: float32,
): RenderTarget {
	const beside: RenderTarget = s.filters[i].steps[k].kind === FilterKind.Mask
		? maskTarget(s, i, k, plan, xMin, yMin, vw, vh) : subtree;
	return filterStage(s, i, k, src, beside, plan.width, plan.height, plan.scale);
}

function compositeFilter(
	s: Scene2D, i: int32, src: RenderTarget, sharp: RenderTarget, plan: FilterPlan, xMin: float32,
	yMin: float32, na: float32, blend: BlendMode,
): void {
	const last: int32 = (s.filters[i].steps.length as int32) - 1;
	const kind: FilterKind = s.filters[i].steps[last].kind;
	const color: Color = s.filters[i].steps[last].color;
	const rtW: int32 = plan.width;
	const rtH: int32 = plan.height;
	const qx1: float32 = xMin + (rtW as float32) / plan.scale;
	const qy1: float32 = yMin + (rtH as float32) / plan.scale;
	const rtTile: Tile = premultipliedTargetTile(src, rtW as float32, rtH as float32);
	// Same reason as `blitTarget`: a composite that inherits the previous sibling's colour
	// matrix gets tinted, and one that inherits its sampler gets point-sampled. A render
	// target is always composited linear-clamp with no colour pipeline; the silhouette below
	// sets its own effect and puts this one back afterwards.
	setEffect(NO_COLOR_MATRIX, rgba(0.0, 0.0, 0.0, 0.0), rgba(0.0, 0.0, 0.0, 0.0));
	clearShader();
	setSampler(Smooth.On, false);
	if (kind === FilterKind.ColorMatrix) {
		setEffect(s.filters[i].steps[last].matrix, color, rgba(0.0, 0.0, 0.0, 0.0));
		imageQuad(rtTile, vec2(xMin, yMin), vec2(qx1, yMin), vec2(qx1, qy1), vec2(xMin, qy1),
			rgba(1.0, 1.0, 1.0, na), blend);
		setEffect(NO_COLOR_MATRIX, rgba(0.0, 0.0, 0.0, 0.0), rgba(0.0, 0.0, 0.0, 0.0));
		return;
	}
	if (kind === FilterKind.Blur || kind === FilterKind.Outline || kind === FilterKind.Mask ||
		kind === FilterKind.Shader) {
		imageQuad(rtTile, vec2(xMin, yMin), vec2(qx1, yMin), vec2(qx1, qy1), vec2(xMin, qy1),
			rgba(1.0, 1.0, 1.0, na), blend);
		return;
	}
	// Glow and DropShadow composite a tinted silhouette of the blur, then the sharp original
	// on top, both at the accumulated alpha.
	//
	// Both halves used to be wrong here and a whole phase of green filter goldens missed it.
	// The sharp copy was produced by `drawContent(n, na, ...)` - a SECOND walk of the subtree
	// straight into the swapchain - and `drawContent` opens with `na = a * n.alpha`, so the
	// alpha was applied twice and the copy drew at `a * alpha^2`. Measured on
	// `filter/dropShadowAlpha` before this line changed: the subject's interior read
	// (76, 68, 45), which is `0.25 * subject + 0.75 * clear` to the byte, against
	// (131, 113, 60) for the once-applied value.
	//
	// It is composited from `rt` now, which already holds the subtree at alpha 1 - that is
	// what h2d does (`h2d/filter/Glow.hx` draws the blurred pass and then the source texture,
	// not a re-render) - so the group composites exactly once, the second walk is gone, and
	// the "one walk, one sync" this function claims is true for these two kinds as well.
	setEffect(colorMatrixAlphaOnly(s.filters[i].steps[last].gain),
		rgba(color.r, color.g, color.b, 0.0), rgba(0.0, 0.0, 0.0, 0.0));
	const ox: float32 = kind === FilterKind.DropShadow ? s.filters[i].steps[last].offsetX : 0.0;
	const oy: float32 = kind === FilterKind.DropShadow ? s.filters[i].steps[last].offsetY : 0.0;
	const fblend: BlendMode = kind === FilterKind.Glow ? BlendMode.Add : BlendMode.Alpha;
	imageQuad(rtTile, vec2(xMin + ox, yMin + oy), vec2(qx1 + ox, yMin + oy),
		vec2(qx1 + ox, qy1 + oy), vec2(xMin + ox, qy1 + oy), rgba(1.0, 1.0, 1.0, na), fblend);
	setEffect(NO_COLOR_MATRIX, rgba(0.0, 0.0, 0.0, 0.0), rgba(0.0, 0.0, 0.0, 0.0));
	const sharpTile: Tile = premultipliedTargetTile(sharp, rtW as float32, rtH as float32);
	imageQuad(sharpTile, vec2(xMin, yMin), vec2(qx1, yMin), vec2(qx1, qy1), vec2(xMin, qy1),
		rgba(1.0, 1.0, 1.0, na), blend);
}

// One step of a chain rendered into a target of its own, in device pixels from the origin, so
// the next step reads it like it read the subtree's target. `scale` is device pixels per
// logical pixel, which turns the step's logical radius and offset into pixels.
function maskStopOn(what: string): void {
	console.log(`void2d filter: ${what}`);
	unreachable;
}

// The mask subtree of a Mask step, recorded into a target of its own over the same device rect
// as the filtered subtree, so one uv reads both and the mask matrix h2d builds
// (`h2d/filter/AbstractMask.hx:getMaskTexture`) is the identity. The same rules h2d states
// (`AbstractMask.hx` doc of `mask`) hold: not an ancestor, no filter of its own, drawn before the
// node it masks. The mask node is hidden (`visible` false), which is what h2d's `Hide` filter does.
function maskTarget(
	s: Scene2D, i: int32, k: int32, plan: FilterPlan, xMin: float32, yMin: float32,
	vw: float32, vh: float32,
): RenderTarget {
	const m: int32 = s.filters[i].steps[k].mask;
	const rows: int32 = s.generations.length as int32;
	if (m < 0 || m >= rows || s.generations[m] != s.filters[i].steps[k].maskGeneration) {
		maskStopOn(`the mask node of node ${i} (row ${m}) is gone`);
	}
	if (s.slots[m] == NO_SLOT) { maskStopOn(`the mask node of node ${i} is not in the tree`); }
	if (s.orders[m].visible) {
		maskStopOn(`the mask node of node ${i} is visible; hide it with visible false, ` +
			`it draws only through the mask`);
	}
	if (throughTarget(s, m)) {
		maskStopOn(`the mask node of node ${i} has a filter or a 3D transform of its own`);
	}
	for (let up: int32 = s.parents[i]; up != NO_NODE_2D; up = s.parents[up]) {
		if (up == m) { maskStopOn(`the mask node of node ${i} is one of its ancestors`); }
	}
	if (s.slots[m] > s.slots[i]) {
		maskStopOn(`the mask node of node ${i} comes after it in the tree; ` +
			`the mask must precede the node it masks`);
	}
	if (inScope()) {
		maskStopOn(`node ${i} is masked inside a scroll scope; a Mask filter outside one only`);
	}
	markRows(s, s.slots[m], s.orderEnd[s.slots[m]], PaintState.InTarget);
	const rtW: int32 = plan.width;
	const rtH: int32 = plan.height;
	const mt: RenderTarget = acquireTarget(rtW, rtH);
	beginTarget(mt, (rtW as float32) / plan.scale, (rtH as float32) / plan.scale, plan.scale,
		xMin, yMin, transparent);
	drawContent(s, m, 1.0, 1.0, vw, vh);
	endTarget();
	return mt;
}

function filterStage(
	s: Scene2D, i: int32, k: int32, src: RenderTarget, beside: RenderTarget, w: int32, h: int32,
	scale: float32,
): RenderTarget {
	const kind: FilterKind = s.filters[i].steps[k].kind;
	const radius: float32 = s.filters[i].steps[k].radius;
	const color: Color = s.filters[i].steps[k].color;
	const wf: float32 = w as float32;
	const hf: float32 = h as float32;
	const none: Color = rgba(0.0, 0.0, 0.0, 0.0);
	if (kind === FilterKind.Blur && radius <= 0.0) { return src; }
	// h2d.filter.Shader renders its screen shader over the subtree's target into a target of its
	// own (`h2d/filter/Shader.hx:72-77`); here the app's segment shades that copy.
	if (kind === FilterKind.Shader) {
		const shaded: RenderTarget = acquireTarget(w, h);
		beginTarget(shaded, wf, hf, 1.0, 0.0, 0.0, transparent);
		const bound: AppTexture[] = [];
		for (let t: int32 = 0; t < (s.filters[i].steps[k].shaderViews.length as int32); t++) {
			const view: uint32 = t == s.filters[i].steps[k].shaderInput ? src.asTexture()
				: t == s.filters[i].steps[k].shaderSource ? beside.asTexture()
				: s.filters[i].steps[k].shaderViews[t];
			bound.push({ view: view, sampler: s.filters[i].steps[k].shaderSamplers[t] });
		}
		setShader(s.filters[i].steps[k].shader, s.filters[i].steps[k].shaderBlock, bound);
		blitTarget(src, wf, hf);
		clearShader();
		endTarget();
		return shaded;
	}
	if (kind === FilterKind.ColorMatrix) {
		const graded: RenderTarget = acquireTarget(w, h);
		beginTarget(graded, wf, hf, 1.0, 0.0, 0.0, transparent);
		setEffect(s.filters[i].steps[k].matrix, color, none);
		setSampler(Smooth.On, false);
		imageQuad(premultipliedTargetTile(src, wf, hf), vec2(0.0, 0.0), vec2(wf, 0.0),
			vec2(wf, hf), vec2(0.0, hf), rgba(1.0, 1.0, 1.0, 1.0), BlendMode.Alpha);
		setEffect(NO_COLOR_MATRIX, none, none);
		endTarget();
		return graded;
	}
	if (kind === FilterKind.Mask) {
		const masked: RenderTarget = acquireTarget(w, h);
		beginTarget(masked, wf, hf, 1.0, 0.0, 0.0, transparent);
		blitTarget(src, wf, hf);
		// Any alpha above zero keeps the pixel unless smoothAlpha: an 8-bit coverage of 1/255 or
		// more saturates the gain, which is Heaps' `float(k.a > 0)`.
		setEffect(colorMatrixAlphaMask(s.filters[i].steps[k].smoothAlpha ? 1.0 : 255.0), none, none);
		imageQuad(premultipliedTargetTile(beside, wf, hf), vec2(0.0, 0.0), vec2(wf, 0.0),
			vec2(wf, hf), vec2(0.0, hf), rgba(1.0, 1.0, 1.0, 1.0), BlendMode.Multiply);
		setEffect(NO_COLOR_MATRIX, none, none);
		endTarget();
		return masked;
	}
	let blurred: RenderTarget = src;
	if (kind !== FilterKind.Outline && radius > 0.0) {
		blurred = blurTargetPooled(src, w, h, radius * scale);
	}
	const out: RenderTarget = acquireTarget(w, h);
	beginTarget(out, wf, hf, 1.0, 0.0, 0.0, transparent);
	if (kind === FilterKind.Blur) {
		blitTarget(blurred, wf, hf);
		endTarget();
		return out;
	}
	setEffect(colorMatrixAlphaOnly(kind === FilterKind.Outline ? color.a : s.filters[i].steps[k].gain),
		rgba(color.r, color.g, color.b, 0.0), none);
	setSampler(Smooth.On, false);
	const stamp: Tile = premultipliedTargetTile(blurred, wf, hf);
	const white: Color = rgba(1.0, 1.0, 1.0, 1.0);
	if (kind === FilterKind.Outline) {
		const step: float32 = 6.2831855 / (s.filters[i].steps[k].samples as float32);
		for (let n: int32 = 1; n <= s.filters[i].steps[k].samples; n++) {
			const ox: float32 = radius * scale * cosf(step * (n as float32));
			const oy: float32 = radius * scale * sinf(step * (n as float32));
			imageQuad(stamp, vec2(ox, oy), vec2(wf + ox, oy), vec2(wf + ox, hf + oy), vec2(ox, hf + oy),
				white, BlendMode.Max);
		}
	} else {
		const ox: float32 = kind === FilterKind.DropShadow ? s.filters[i].steps[k].offsetX * scale : 0.0;
		const oy: float32 = kind === FilterKind.DropShadow ? s.filters[i].steps[k].offsetY * scale : 0.0;
		const shadow: BlendMode = kind === FilterKind.Glow ? BlendMode.Add : BlendMode.Alpha;
		imageQuad(stamp, vec2(ox, oy), vec2(wf + ox, oy), vec2(wf + ox, hf + oy), vec2(ox, hf + oy),
			white, shadow);
	}
	setEffect(NO_COLOR_MATRIX, none, none);
	imageQuad(premultipliedTargetTile(src, wf, hf), vec2(0.0, 0.0), vec2(wf, 0.0), vec2(wf, hf),
		vec2(0.0, hf), white, BlendMode.Alpha);
	endTarget();
	return out;
}

function scopeShift(s: Scene2D, i: int32, world: Transform2D): Vec2 {
	const sc: Scroll2D = s.scrolls[s.payloads[i]];
	return vec2(-sc.x * world.a, -sc.y * world.d);
}

// The world a query sees: composed from the live locals as syncOrder composes them, so a bounds
// query before a frame answers as Heaps' getBounds does after its syncPos (h2d/Object.hx:146,
// 631 at 25f9a88f). It leaves s.worlds alone: descend reads a world that differs from the cached
// one as a move to repaint.
function liveWorld(s: Scene2D, i: int32): Transform2D {
	const up: int32 = s.parents[i];
	if (up != NO_NODE_2D) { return s.childWorldOf(up, liveWorld(s, up)) * s.localMatrices[i]; }
	if (i == s.root) { return s.view.viewMat * s.localMatrices[i]; }
	return s.localMatrices[i];
}

function childWorldFor(
	s: Scene2D, i: int32, child: int32, world: Transform2D, query: boolean,
): Transform2D {
	if (!query) { return s.worlds[child]; }
	return s.childWorldOf(i, world) * s.localMatrices[child];
}

function planeRow(s: Scene2D, i: int32, ref out: Bounds2D): void {
	planeBounds(s, i, out, vec2(0.0, 0.0), false, false, s.worlds[i]);
}

// What a node with a 3D transform maps its world plane through: its world, its projection in its
// local points, and back, so the subtree drawn in world space lands where world * projection puts it.
function worldProjection(s: Scene2D, i: int32, world: Transform2D): Homography2D {
	return homographyOf(world) * s.projections[i] * homographyOf(inverse2d(world));
}

function invertible(m: Transform2D): boolean {
	return m.a * m.d - m.b * m.c != 0.0;
}

function shiftedBounds(
	s: Scene2D, i: int32, ref out: Bounds2D, shift: Vec2, scoped: boolean, query: boolean,
	world: Transform2D,
): void {
	if (!s.projected(i)) {
		planeBounds(s, i, out, shift, scoped, query, world);
		return;
	}
	if (!invertible(world)) { return; }
	let plane: Bounds2D = emptyBounds();
	planeBounds(s, i, plane, vec2(0.0, 0.0), scoped, query, world);
	if (plane.xMax <= plane.xMin || plane.yMax <= plane.yMin) { return; }
	let seen: Bounds2D = emptyBounds();
	clippedBounds(worldProjection(s, i, world), plane, seen);
	if (seen.xMax < seen.xMin || seen.yMax < seen.yMin) { return; }
	if (seen.xMin + shift.x < out.xMin) { out.xMin = seen.xMin + shift.x; }
	if (seen.yMin + shift.y < out.yMin) { out.yMin = seen.yMin + shift.y; }
	if (seen.xMax + shift.x > out.xMax) { out.xMax = seen.xMax + shift.x; }
	if (seen.yMax + shift.y > out.yMax) { out.yMax = seen.yMax + shift.y; }
}

function planeBounds(
	s: Scene2D, i: int32, ref out: Bounds2D, shift: Vec2, scoped: boolean, query: boolean,
	world: Transform2D,
): void {
	const lb = localBounds(s, i, query);
	if (scoped && s.kinds[i] === DrawKind.Mask) {
		maskedBounds(s, i, out, shift, lb, world, query);
		return;
	}
	const vb = boxRenderBounds(s, i, world, lb);
	if (vb.xMax > vb.xMin && vb.yMax > vb.yMin) {
		const btl = vec2(vb.xMin, vb.yMin) * world;
		const btr = vec2(vb.xMax, vb.yMin) * world;
		const bbr = vec2(vb.xMax, vb.yMax) * world;
		const bbl = vec2(vb.xMin, vb.yMax) * world;
		const bxMin: float32 = fmin4(btl.x, btr.x, bbr.x, bbl.x) + shift.x;
		const byMin: float32 = fmin4(btl.y, btr.y, bbr.y, bbl.y) + shift.y;
		const bxMax: float32 = fmax4(btl.x, btr.x, bbr.x, bbl.x) + shift.x;
		const byMax: float32 = fmax4(btl.y, btr.y, bbr.y, bbl.y) + shift.y;
		if (bxMin < out.xMin) { out.xMin = bxMin; }
		if (byMin < out.yMin) { out.yMin = byMin; }
		if (bxMax > out.xMax) { out.xMax = bxMax; }
		if (byMax > out.yMax) { out.yMax = byMax; }
	}
	let inner: Vec2 = shift;
	if (scoped && s.scrollScope(i)) {
		const by: Vec2 = scopeShift(s, i, world);
		inner = vec2(shift.x + by.x, shift.y + by.y);
	}
	for (let k: int32 = 0; k < (s.children[i].length as int32); k++) {
		const child: int32 = s.children[i][k];
		if (s.orders[child].visible) {
			const childWorld: Transform2D = childWorldFor(s, i, child, world, query);
			shiftedBounds(s, child, out, inner, scoped, query, childWorld);
		}
	}
}

function maskedBounds(
	s: Scene2D, i: int32, ref out: Bounds2D, shift: Vec2, lb: Bounds2D, world: Transform2D,
	query: boolean,
): void {
	let inner: Vec2 = shift;
	if (s.scrollScope(i)) {
		const by: Vec2 = scopeShift(s, i, world);
		inner = vec2(shift.x + by.x, shift.y + by.y);
	}
	let content: Bounds2D = emptyBounds();
	for (let k: int32 = 0; k < (s.children[i].length as int32); k++) {
		const child: int32 = s.children[i][k];
		if (s.orders[child].visible) {
			const childWorld: Transform2D = childWorldFor(s, i, child, world, query);
			shiftedBounds(s, child, content, inner, true, query, childWorld);
		}
	}
	const mtl = vec2(lb.xMin, lb.yMin) * world;
	const mtr = vec2(lb.xMax, lb.yMin) * world;
	const mbr = vec2(lb.xMax, lb.yMax) * world;
	const mbl = vec2(lb.xMin, lb.yMax) * world;
	const xMin: float32 = fmin4(mtl.x, mtr.x, mbr.x, mbl.x) + shift.x;
	const yMin: float32 = fmin4(mtl.y, mtr.y, mbr.y, mbl.y) + shift.y;
	const xMax: float32 = fmax4(mtl.x, mtr.x, mbr.x, mbl.x) + shift.x;
	const yMax: float32 = fmax4(mtl.y, mtr.y, mbr.y, mbl.y) + shift.y;
	if (content.xMin < xMin) { content.xMin = xMin; }
	if (content.yMin < yMin) { content.yMin = yMin; }
	if (content.xMax > xMax) { content.xMax = xMax; }
	if (content.yMax > yMax) { content.yMax = yMax; }
	if (content.xMax <= content.xMin || content.yMax <= content.yMin) { return; }
	if (content.xMin < out.xMin) { out.xMin = content.xMin; }
	if (content.yMin < out.yMin) { out.yMin = content.yMin; }
	if (content.xMax > out.xMax) { out.xMax = content.xMax; }
	if (content.yMax > out.yMax) { out.yMax = content.yMax; }
}

// Up from the node in the order the frame composes it: a scroll scope shifts what it holds, and a
// node with a 3D transform maps its plane, holding those shifts, through its homography.
export function getBounds(this n: NodeRef, ref out: Bounds2D): void {
	const s: Scene2D = n.scene;
	const i: int32 = n.liveRow("getBounds");
	out = emptyBounds();
	const world: Transform2D = liveWorld(s, i);
	shiftedBounds(s, i, out, vec2(0.0, 0.0), true, true, world);
	if (out.xMax <= out.xMin || out.yMax <= out.yMin) {
		const origin: Vec2 = vec2(0.0, 0.0) * ownWorld(s, i, world);
		out = { xMin: origin.x, yMin: origin.y, xMax: origin.x, yMax: origin.y };
	}
	let top: int32 = i;
	let up: int32 = s.parents[i];
	while (up != NO_NODE_2D) {
		if (s.scrollScope(up)) { out = shiftedBy(out, scopeShift(s, up, liveWorld(s, up))); }
		if (s.projected(up)) {
			const upWorld: Transform2D = liveWorld(s, up);
			if (!invertible(upWorld)) { out = emptyBounds(); return; }
			let seen: Bounds2D = emptyBounds();
			clippedBounds(worldProjection(s, up, upWorld), out, seen);
			out = seen;
			if (out.xMax < out.xMin) { return; }
		}
		top = up;
		up = s.parents[up];
	}
	if (top == s.root) { out = shiftedBy(out, s.view.viewShift); }
}

function shiftedBy(b: Bounds2D, by: Vec2): Bounds2D {
	return { xMin: b.xMin + by.x, yMin: b.yMin + by.y, xMax: b.xMax + by.x, yMax: b.yMax + by.y };
}

function hitLocal(s: Scene2D, i: int32, ref p: Vec2, view: Transform2D): boolean {
	if (!s.orders[i].visible) { return false; }
	const up: int32 = s.parents[i];
	if (up != NO_NODE_2D) {
		if (!hitLocal(s, up, p, view)) { return false; }
	} else if (i == s.root) {
		if (view.a * view.d - view.b * view.c == 0.0) { return false; }
		p = p * inverse2d(view);
	}
	const m: Transform2D = s.localMatrices[i];
	if (m.a * m.d - m.b * m.c == 0.0) { return false; }
	p = p * inverse2d(m);
	if (s.projected(i) && !s.projections[i].unproject(p)) { return false; }
	if (s.kinds[i] === DrawKind.Mask) {
		if (s.contents[i].w <= 0.0 || s.contents[i].h <= 0.0 ||
			p.x < 0.0 || p.x > s.contents[i].w || p.y < 0.0 || p.y > s.contents[i].h) {
			return false;
		}
		if (s.maskRounded(i) && !insideCorners(
			p, s.contents[i].w, s.contents[i].h, s.scrolls[s.payloads[i]].radii)) {
			return false;
		}
		const by: Vec2 = s.ownScroll(i);
		p = vec2(p.x + by.x, p.y + by.y);
	}
	return true;
}

function insideCorners(p: Vec2, w: float32, h: float32, r: CornerRadii): boolean {
	const x: float32 = p.x - w * 0.5;
	const y: float32 = p.y - h * 0.5;
	const radius: float32 = x < 0.0
		? (y < 0.0 ? r.topLeft : r.bottomLeft) : (y < 0.0 ? r.topRight : r.bottomRight);
	return roundedRectDistance(x, y, w * 0.5, h * 0.5, radius) <= 0.0;
}

// h2d.col.Polygon.contains (h2d/col/Polygon.hx:239-251).
function insideShape(points: Vec2[], p: Vec2): boolean {
	let winding: int32 = 0;
	let a: Vec2 = points[points.length - 1];
	for (const b of points) {
		const side: float32 = (a.x - b.x) * (p.y - b.y) - (a.y - b.y) * (p.x - b.x);
		if (b.y <= p.y) {
			if (a.y > p.y && side > 0.0) { winding = winding + 1; }
		} else if (a.y <= p.y && side < 0.0) {
			winding = winding - 1;
		}
		a = b;
	}
	return winding != 0;
}

export function viewTransform(this v: View2D): Transform2D {
	return { ...v.viewMat, tx: v.viewShift.x, ty: v.viewShift.y };
}

export function hitTest(this n: NodeRef, p: Vec2): boolean {
	return hitThrough(n, n.scene.view, p, "hitTest");
}

// hitTest of a point on the screen through one view of the scene, the one `viewAt` names under it
// (h2d `interactiveCamera`); hitTest itself goes through the primary view.
export function hitTestIn(this n: NodeRef, v: View2D, p: Vec2): boolean {
	if (!n.scene.holdsView(v)) {
		console.log(`void2d: hitTestIn on node ${n.id.index} through a view of another scene`);
		unreachable;
	}
	return hitThrough(n, v, p, "hitTestIn");
}

function hitThrough(n: NodeRef, v: View2D, p: Vec2, call: string): boolean {
	const s: Scene2D = n.scene;
	const i: int32 = n.liveRow(call);
	let local: Vec2 = p;
	if (!hitLocal(s, i, local, v.viewTransform())) { return false; }
	if (s.kinds[i] === DrawKind.Mask) { return true; }
	const shape = s.hitShapes.get(i);
	if (shape !== undefined) { return insideShape(shape, local); }
	if (s.kinds[i] === DrawKind.Label) { shapeIfChanged(s, i); }
	if (s.kinds[i] === DrawKind.Graphics) { refinePicture(s, i); meshBounds(s, i); }
	const lb: Bounds2D = localBounds(s, i, true);
	const inside: boolean = lb.xMax > lb.xMin && lb.yMax > lb.yMin &&
		local.x >= lb.xMin && local.x <= lb.xMax && local.y >= lb.yMin && local.y <= lb.yMax;
	if (!inside || s.kinds[i] !== DrawKind.Rect || s.payloads[i] == NO_BOX_STYLE) { return inside; }
	return insideCorners(vec2(local.x - lb.xMin, local.y - lb.yMin), lb.xMax - lb.xMin,
		lb.yMax - lb.yMin, boxStyles[s.payloads[i]].radii);
}

function ownWorld(s: Scene2D, i: int32, world: Transform2D): Transform2D {
	const by: Vec2 = s.ownScroll(i);
	if (by.x == 0.0 && by.y == 0.0) { return world; }
	return world * trs2d(-by.x, -by.y, 0.0, 1.0, 1.0);
}

function shapedPayload(n: NodeRef, call: string): int32 {
	const i: int32 = n.labelRow(call);
	shapeIfChanged(n.scene, i);
	return n.scene.payloads[i];
}

export function textLayout(this n: NodeRef): TextLayout {
	return labelTexts[shapedPayload(n, "textLayout")].layout;
}

export function textWidth(this n: NodeRef): float32 {
	return labelTexts[shapedPayload(n, "textWidth")].layout.width;
}

export function textHeight(this n: NodeRef): float32 {
	return labelTexts[shapedPayload(n, "textHeight")].layout.height;
}

function layoutLike(
	payload: int32, text: string, style: TextStyle,
): Result<TextLayout, TextError> {
	const noRuns: Vec<TextRun> = new Array(0);
	const noBreaks: Vec<int32> = new Array(0);
	const options: LineOptions = payload == NO_LABEL_TEXT ? PLAIN_LINES : labelLines(payload);
	const direction: TextDirection =
		payload == NO_LABEL_TEXT ? TextDirection.Auto : labelTexts[payload].direction;
	const shaped = try shapeText(text, style, noRuns, noBreaks, direction);
	return Result.ok(wrapText(shaped, style, options));
}

export function calcTextWidth(this n: NodeRef, text: string): Result<float32, TextError> {
	const payload: int32 = n.scene.payloads[n.labelRow("calcTextWidth")];
	const laid = try layoutLike(payload, text, { ...labelTexts[payload].style, maxWidth: 0.0 });
	return Result.ok(laid.width);
}

export function splitText(this n: NodeRef, text: string): Result<string, TextError> {
	const payload: int32 = n.scene.payloads[n.labelRow("splitText")];
	const laid = try layoutLike(payload, text, labelTexts[payload].style);
	return Result.ok(laid.splitText(text));
}

export function textStatus(this n: NodeRef): Result<void, TextError> {
	return labelRefusal(shapedPayload(n, "textStatus"));
}

export function xForIndex(
	this n: NodeRef, index: int32, affinity: WrapAffinity = WrapAffinity.Upstream,
): float32 {
	return labelTexts[shapedPayload(n, "xForIndex")].layout.xForIndex(index, affinity);
}

export function indexAt(this n: NodeRef, x: float32, y: float32): int32 {
	return labelTexts[shapedPayload(n, "indexAt")].layout.indexAt(x, y);
}

export function characterAt(this n: NodeRef, x: float32, y: float32): int32 {
	return labelTexts[shapedPayload(n, "characterAt")].layout.characterAt(x, y);
}

// Where a label left room for the TextBox of one of its runs, in the label's own space; null when
// truncation or maxLines cut that part of the text away. Put a child of the label there.
export function textBox(this n: NodeRef, run: int32): Bounds2D | null {
	const entry: LabelText = labelTexts[shapedPayload(n, "textBox")];
	if (run < 0 || run >= (entry.runs.length as int32)) {
		console.log(`void2d: textBox of run ${run}, and the label has ${entry.runs.length}`);
		unreachable;
	}
	return entry.layout.boxOfRun(run, entry.runs[run].box);
}

export function lineBoxAt(
	this n: NodeRef, index: int32, affinity: WrapAffinity = WrapAffinity.Upstream,
): LineBox {
	return labelTexts[shapedPayload(n, "lineBoxAt")].layout.lineBoxAt(index, affinity);
}
