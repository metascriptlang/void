import {
	Vec2,
	Color,
	Tile,
	Transform2D,
	Bounds2D,
	Filter,
	FilterChain,
	FilterKind,
	Smooth,
	Camera,
	ScaleMode,
	rgba,
	whiteTile,
	TextureSource,
	WHITE_SOURCE,
	identity2d,
	inverse2d,
	trs2d,
	vec2,
	noFilter,
	noFilters,
	maskFilter,
	emptyBounds,
} from "./types";
import { checkFilterChain } from "./filterPlan";
import { Homography2D, homographyOfMatrix3d, identityHomography } from "./homography";
import { BlendMode } from "../gpu/state";
when (voidProfiler) {
	import { profilerInvalidated } from "./frameMarks";
}
import { sinf, cosf } from "../math/mat4";
import { Mat4 } from "../math/math3d";
import { NO_COLOR_MATRIX } from "./effect";
import { FlexStyle, LayoutMeasure, YGNode, freeLayoutTreeAt } from "../../../yoga/src/index";
import {
	BoxStyle,
	CornerRadii,
	NO_BOX_STYLE,
	allocateBoxStyle,
	checkFill,
	updateBoxStyle,
	releaseBoxStyle,
} from "./boxStyle";
import {
	LabelText,
	labelTexts,
	NO_LABEL_TEXT,
	allocateLabelText,
	releaseLabelText,
	releaseLabelGlyphs,
	setLabelRuns,
	setLabelShapingBreaks,
	setLabelDirection,
	labelDirection,
	setLabelLines,
	setLabelCellWidths,
	setLabelConstraintWidths,
	labelLines,
	setLabelSelection,
	setLabelHighlights,
	TextHighlight,
	setLabelCursor,
	setLabelBlinkTime,
	setLabelOutline,
} from "./labelText";
import {
	IconId,
	allocateIconPlacement,
	releaseIconPlacement,
	releaseIconTile,
	retargetIconPlacement,
} from "./icon";
import { PICTURE_SETTLED_FRAMES, releasePictureMask } from "./pictureMask";
import { FontId } from "./font";
import { Picture } from "./pictureData";
import { Align, TextRun, TextStyle, Truncate, WrapAffinity } from "./textLayout";
import { TextDirection } from "./textDirection";
import {
	ImageStyle, NO_IMAGE_STYLE, allocateImageStyle, updateImageStyle, releaseImageStyle,
} from "./imageStyle";
import {
	DrawContext2D, PaintIndex, SHADER_BLOCK_FLOATS, NO_SHADER, AppTexture, readAppTexture,
	writeAppTexture,
} from "./displayList";
import { Shader2D, shaderBlockFloats, shaderName, shaderTextureCount } from "./programs.ms";

export enum DrawKind {
	Group,
	Rect,
	Sprite,
	Label,
	Anim,
	Graphics,
	Mask,
	ScaleGrid,
	Underline,
	Selection,
	TileGroup,
	Icon,
}

export enum Changed {
	Local,
	Paint,
	Content,
	Text,
	Filter,
	Order,
	Tree,
	Scroll,
}

export const NO_NODE_2D: int32 = -1;
export const NO_SLOT: int32 = -1;
const NO_PAYLOAD: int32 = -1;
const LAST_GENERATION: int32 = 2147483647;
const NO_FRAMES: Tile[] = [];
export const NO_COLOR_MATRIX_ROW: int32 = -1;
export const NO_SHADER_ROW: int32 = -1;
export const NO_FRAME: int32 = -1;
export const ALL_TILES: int32 = 2147483647;

export struct NodeId2D {
	index: int32;
	generation: int32;
}

export struct NodeRef {
	scene: Scene2D;
	id: NodeId2D;
}

export struct Local2D {
	x: float32;
	y: float32;
	scaleX: float32;
	scaleY: float32;
	rotation: float32;
	pivotX: float32;
	pivotY: float32;
}

export struct Paint2D {
	color: Color;
	alpha: float32;
	colorAdd: Color;
	colorKey: Color;
	colorMatrixRow: int32;
	shaderRow: int32;
	blend: BlendMode;
	// h2d.Drawable.smooth / .tileWrap. `Smooth.Inherit` takes the scene's default, so a node
	// that says nothing follows the scene and a node that says something wins over it.
	// `tileWrap` is false by default: a Tile is a sub-rect of an atlas page, and REPEAT on a
	// sub-rect wraps a neighbour's pixels in at the seam rather than repeating the tile.
	smooth: Smooth;
	tileWrap: boolean;
}

export struct Content2D {
	w: float32;
	h: float32;
	tile: Tile;
	borderL: float32;
	borderT: float32;
	borderR: float32;
	borderB: float32;
}

export struct Order2D {
	zIndex: int32;
	visible: boolean;
	name: string;
	noOverlap: boolean;
	layerSlot: boolean;
}

export enum Enclosure {
	Clip,
	Scope,
	Lanes,
}

export struct LaneFrame {
	row: int32;
	marks: int32;
	opened: PaintIndex;
	openSplit: boolean;
	targets: int32;
}

export struct Layout2D {
	style: FlexStyle | null;
	lastStyle: FlexStyle | null;
	yg: Ptr<YGNode> | null;
}

export struct Scroll2D {
	x: float32;
	y: float32;
	bounded: boolean;
	bounds: Bounds2D;
	radii: CornerRadii;
}

const NO_SCROLL: Scroll2D = {
	x: 0.0, y: 0.0, bounded: false, bounds: { xMin: 0.0, yMin: 0.0, xMax: 0.0, yMax: 0.0 },
	radii: { topLeft: 0.0, topRight: 0.0, bottomRight: 0.0, bottomLeft: 0.0 },
};

export struct AnimFrames {
	frames: Tile[];
	fps: float32;
	clock: float32;
	imageStyle: int32;
	delaysMs: Vec<int32>;
	speed: float32;
	looping: boolean;
	paused: boolean;
	current: int32;
	carryMs: float32;
	cycles: int32;
	ended: boolean;
}

// `mesh` holds x y u v r g b a and `edges` EDGE_FLOATS for each vertex, stored where a triangle first names it;
// `indices` names three a triangle, as h2d.Graphics keeps its content.
export interface GraphicsMesh {
	mesh: float32[];
	edges: float32[];
	indices: int32[];
	antialias: boolean;
	fringed: boolean;
	vertexCount: int32;
	records: float32[];
	ramps: float32[];
	source: TextureSource;
	alphaPremultiplied: boolean;
	stale: boolean;
	picture: Picture | null;
	pictureWidth: float32;
	pictureHeight: float32;
	flatScale: float32;
	meshed: boolean;
	drawnFrame: int32;
	stillFrames: int32;
	maskTile: int32;
}

export struct TileCell {
	x: float32;
	y: float32;
	tile: Tile;
	color: Color;
	scaleX: float32;
	scaleY: float32;
	rotation: float32;
	// The shear after the scale and before the rotation: a point at local y moves by skew * y along x.
	skew: float32;
}

export struct TileGroupRow {
	first: int32;
	count: int32;
	boundsStale: boolean;
	reshaped: boolean;
	retileSerial: int32;
}

// The half of a frame that belongs to one view of the tree: its display list and the spare it
// splices from, the linear part of its view baked into the worlds, the whole-pixel shift its camera
// scope applies, and the shift its culls were taken at. A scene owns one (`primary`) and draws the
// views `addView` made after it, each in one pass over the tree synced once (h2d `Scene.cameras`).
export interface View2D {
	context: DrawContext2D;
	spareContext: DrawContext2D;
	viewMat: Transform2D;
	viewShift: Vec2;
	viewFold: float32;
	culledShift: Vec2;
	viewInit: boolean;
	primary: boolean;
	// An added view's camera and scale mode. The primary view's are Scene2D's `cam` and
	// `setScaleMode`, as h2d keeps `Scene.camera` and `Scene.scaleMode`.
	cam: Camera;
	scaleMode: ScaleMode;
	designW: float32;
	designH: float32;
	// The children of the root it draws (h2d `Camera.layerVisible`); empty draws every one.
	layers: Vec<NodeId2D>;
	// The viewport as fractions of the window (h2d `viewportX`..`viewportHeight` over the scene
	// size), and `viewport`, the rect it was last recorded at in window units.
	viewX: float32;
	viewY: float32;
	viewW: float32;
	viewH: float32;
	clipViewport: boolean;
	viewport: Bounds2D;
	// An added view whose linear part differs from the primary's keeps worlds of its own; while
	// another view records, these hold its rows, and the scene's arrays the recording view's.
	ownWorlds: boolean;
	worlds: Vec<Transform2D>;
	moved: Vec<boolean>;
	culls: Vec<Bounds2D>;
}

export interface Scene2D {
	closed: boolean;
	generations: Vec<int32>;
	free: Vec<int32>;
	retired: int32;
	kinds: Vec<DrawKind>;
	payloads: Vec<int32>;
	changed: Vec<BitSet<Changed>>;
	dirty: Vec<int32>;
	// Rows changed while outside the tree: their bits stay until a frame has them in its order.
	waiting: Vec<int32>;
	structureChanged: boolean;
	frameOwed: boolean;
	maskSources: Vec<boolean>;
	locals: Vec<Local2D>;
	paints: Vec<Paint2D>;
	contents: Vec<Content2D>;
	filters: Vec<FilterChain>;
	projections: Vec<Homography2D>;
	orders: Vec<Order2D>;
	layouts: Vec<Layout2D>;
	parents: Vec<int32>;
	children: Vec<Vec<int32>>;
	order: Vec<int32>;
	orderEnd: Vec<int32>;
	slots: Vec<int32>;
	orderBuilds: int32;
	localMatrices: Vec<Transform2D>;
	worlds: Vec<Transform2D>;
	bounds: Vec<Bounds2D>;
	culls: Vec<Bounds2D>;
	alphas: Vec<float32>;
	moved: Vec<boolean>;
	maskEnds: Vec<int32>;
	maskKinds: Vec<Enclosure>;
	lanes: Vec<LaneFrame>;
	laneMarks: Vec<int32>;
	repaint: Vec<int32>;
	queued: Vec<int32>;
	propagated: Vec<int32>;
	dirtySlots: Vec<float64>;
	propagationVisits: int32;
	patchSerial: int32;
	retry: Vec<int32>;
	scanNeeded: boolean;
	patches: int32;
	splices: int32;
	repainted: int32;
	reused: int32;
	anims: Vec<AnimFrames>;
	freeAnims: Vec<int32>;
	colorMatrices: Vec<Mat4>;
	freeColorMatrices: Vec<int32>;
	shaderUses: Vec<int32>;
	shaderBlocks: Vec<float32>;
	freeShaderRows: Vec<int32>;
	meshes: Vec<GraphicsMesh>;
	freeMeshes: Vec<int32>;
	tileGroups: Vec<TileGroupRow>;
	tileCells: Vec<Vec<TileCell>>;
	tileEdits: Vec<Vec<int32>>;
	freeTileGroups: Vec<int32>;
	retile: Vec<int32>;
	retiled: int32;
	scrolls: Vec<Scroll2D>;
	freeScrolls: Vec<int32>;
	hitShapes: Map<int32, Vec2[]>;
	stack: Vec<int32>;
	root: int32;
	view: View2D;
	views: View2D[];
	clear: Color;
	cam: Camera;
	scaleMode: ScaleMode;
	designW: float32;
	designH: float32;
	// What a node's `Smooth.Inherit` resolves to. h2d keeps this on the render context and
	// defaults it to nearest (`h2d/RenderContext.hx:52`); HEAPS.md "Do not copy from h2d"
	// rejects that default, because scaled UI and text are the common case here, not pixel
	// art. A pixel-art scene sets it false once instead of tagging every node.
	defaultSmooth: boolean;
}

export function frameIndex(this a: AnimFrames): int32 {
	if ((a.frames.length as int32) == 0) { return NO_FRAME; }
	return a.current;
}

export function frameDelayMs(this a: AnimFrames, index: int32): float32 {
	if ((a.delaysMs.length as int32) > 0) { return a.delaysMs[index] as float32; }
	if (a.fps <= 0.0) { return 0.0; }
	return 1000.0 / a.fps;
}

function cycleMs(a: AnimFrames): float32 {
	let total: float32 = 0.0;
	for (let i: int32 = 0; i < (a.frames.length as int32); i++) {
		total = total + a.frameDelayMs(i);
	}
	return total;
}

export function advanceAnim(this s: Scene2D, payload: int32, dt: float32): void {
	if (dt < 0.0) {
		console.log(`void2d: an Anim was advanced by ${dt} s; time only moves forward`);
		unreachable;
	}
	if (s.anims[payload].paused || (s.anims[payload].frames.length as int32) == 0) { return; }
	s.anims[payload].clock = s.anims[payload].clock + dt * s.anims[payload].speed;
	const landed: AnimLanding = s.anims[payload].landing(dt);
	s.anims[payload].current = landed.current;
	s.anims[payload].carryMs = landed.carryMs;
	s.anims[payload].cycles = s.anims[payload].cycles + landed.cycles;
	if (landed.ended) { s.anims[payload].ended = true; }
}

struct AnimLanding {
	current: int32;
	carryMs: float32;
	cycles: int32;
	ended: boolean;
}

// The frame a playing Anim shows after dt more seconds, and the milliseconds carried into it.
function landing(this a: AnimFrames, dt: float32): AnimLanding {
	const len: int32 = a.frames.length as int32;
	const total: float32 = cycleMs(a);
	if (total <= 0.0 || a.ended) {
		return { current: a.current, carryMs: a.carryMs, cycles: 0, ended: a.ended };
	}
	const step: float32 = dt * a.speed;
	let wide: float64 = (a.carryMs as float64) + (step as float64) * 1000.0;
	let cycles: int32 = 0;
	if (a.looping) {
		const whole: float64 = Math.floor(wide / (total as float64));
		cycles = whole as int32;
		wide = wide - whole * (total as float64);
	}
	let carry: float32 = wide as float32;
	let current: int32 = a.current;
	let delay: float32 = a.frameDelayMs(current);
	let ended: boolean = false;
	while (carry >= delay) {
		carry = carry - delay;
		if (current + 1 < len) {
			current = current + 1;
		} else if (a.looping) {
			current = 0;
			cycles = cycles + 1;
		} else {
			carry = 0.0;
			cycles = cycles + 1;
			ended = true;
			break;
		}
		delay = a.frameDelayMs(current);
	}
	return { current: current, carryMs: carry, cycles: cycles, ended: ended };
}

// Seconds of advanceAnim after which the shown frame changes; Infinity when it never will:
// paused, still, one frame, a stopped one-shot, or a loop whose other frames all last 0 ms.
export function animDueSeconds(this a: AnimFrames): float32 {
	const len: int32 = a.frames.length as int32;
	const total: float32 = cycleMs(a);
	if (a.paused || a.speed <= 0.0 || len < 2 || total <= 0.0) { return Infinity as float32; }
	const delay: float32 = a.frameDelayMs(a.current);
	if (a.looping ? delay >= total : a.current == len - 1) { return Infinity as float32; }
	const left: float32 = delay > a.carryMs ? delay - a.carryMs : 0.0;
	let due: float32 = (((left as float64) / 1000.0) / (a.speed as float64)) as float32;
	let nudge: float32 = (due > 0.000001 ? due : 0.000001) * 0.0000001;
	for (let k: int32 = 0; a.landing(due).current == a.current; k++) {
		if (k == 64) {
			console.log(`void2d: an Anim on frame ${a.current} with ${a.carryMs} ms carried never changes frame`);
			unreachable;
		}
		due = due + nudge;
		nudge = nudge * 2.0;
	}
	return due;
}

function freshBits(): BitSet<Changed> {
	return (0 as BitSet<Changed>).incl(Changed.Local);
}

function defaultLocal(): Local2D {
	return { x: 0.0, y: 0.0, scaleX: 1.0, scaleY: 1.0, rotation: 0.0, pivotX: 0.0, pivotY: 0.0 };
}

function defaultPaint(): Paint2D {
	return {
		color: rgba(1.0, 1.0, 1.0, 1.0),
		alpha: 1.0,
		colorAdd: rgba(0.0, 0.0, 0.0, 0.0),
		colorKey: rgba(0.0, 0.0, 0.0, 0.0),
		colorMatrixRow: NO_COLOR_MATRIX_ROW,
		shaderRow: NO_SHADER_ROW,
		blend: BlendMode.Alpha,
		smooth: Smooth.Inherit,
		tileWrap: false,
	};
}

function defaultContent(): Content2D {
	return {
		w: 0.0, h: 0.0, tile: whiteTile(0.0, 0.0), borderL: 0.0, borderT: 0.0, borderR: 0.0,
		borderB: 0.0,
	};
}

function noLayout(): Layout2D {
	return { style: null, lastStyle: null, yg: null };
}

function localMatrix(l: Local2D): Transform2D {
	return trs2d(l.x, l.y, l.rotation, l.scaleX, l.scaleY) *
		trs2d(-l.pivotX, -l.pivotY, 0.0, 1.0, 1.0);
}

// A projection with no perspective row and w above zero is an affine map, so it joins the local
// matrix and the node draws as any other; the rest draw through a target (render.ms drawProjected).
export function planar(m: Homography2D): boolean {
	return m.g == 0.0 && m.h == 0.0 && m.i > 0.0;
}

export function projected(this s: Scene2D, i: int32): boolean {
	return !planar(s.projections[i]);
}

function planeMatrix(m: Homography2D): Transform2D {
	if (!planar(m)) { return identity2d(); }
	return { a: m.a / m.i, b: m.b / m.i, c: m.c / m.i, d: m.d / m.i, tx: m.tx / m.i, ty: m.ty / m.i };
}

export function newRow(this s: Scene2D, kind: DrawKind, payload: int32): int32 {
	s.requireOpen("creating a node");
	const noBounds: Bounds2D = { xMin: 0.0, yMin: 0.0, xMax: 0.0, yMax: 0.0 };
	const order: Order2D = { zIndex: 0, visible: true, name: "", noOverlap: false, layerSlot: false };
	const reusable: int32 = s.free.length as int32;
	if (reusable > 0) {
		const i: int32 = s.free.pop();
		s.kinds[i] = kind;
		s.payloads[i] = payload;
		s.locals[i] = defaultLocal();
		s.paints[i] = defaultPaint();
		s.contents[i] = defaultContent();
		s.filters[i] = noFilters();
		s.projections[i] = identityHomography();
		s.orders[i] = order;
		s.layouts[i] = noLayout();
		s.parents[i] = NO_NODE_2D;
		s.localMatrices[i] = identity2d();
		s.worlds[i] = identity2d();
		s.bounds[i] = noBounds;
		s.culls[i] = emptyBounds();
		s.slots[i] = NO_SLOT;
		s.alphas[i] = 1.0;
		s.moved[i] = false;
		s.queued[i] = 0;
		s.propagated[i] = 0;
		s.maskSources[i] = false;
		s.hitShapes.delete(i);
		const listed: boolean = !s.changed[i].isEmpty();
		s.changed[i] = freshBits();
		if (!listed) { s.dirty.push(i); }
		return i;
	}
	const i: int32 = s.kinds.length as int32;
	s.generations.push(1);
	s.kinds.push(kind);
	s.payloads.push(payload);
	s.changed.push(freshBits());
	s.dirty.push(i);
	s.maskSources.push(false);
	s.locals.push(defaultLocal());
	s.paints.push(defaultPaint());
	s.contents.push(defaultContent());
	s.filters.push(noFilters());
	s.projections.push(identityHomography());
	s.orders.push(order);
	s.layouts.push(noLayout());
	s.parents.push(NO_NODE_2D);
	s.children.push(new Array(0));
	s.localMatrices.push(identity2d());
	s.worlds.push(identity2d());
	s.bounds.push(noBounds);
	s.culls.push(emptyBounds());
	s.slots.push(NO_SLOT);
	s.alphas.push(1.0);
	s.moved.push(false);
	s.queued.push(0);
	s.propagated.push(0);
	return i;
}

export function holdsView(this s: Scene2D, v: View2D): boolean {
	if (v === s.view) { return true; }
	for (const w of s.views) {
		if (w === v) { return true; }
	}
	return false;
}

export function refOf(this s: Scene2D, i: int32): NodeRef {
	return { scene: s, id: { index: i, generation: s.generations[i] } };
}

export function requireOpen(this s: Scene2D, call: string): void {
	if (!s.closed) { return; }
	console.log(`void2d: ${call} on a closed scene`);
	unreachable;
}

export function nodeCount(this s: Scene2D): int32 {
	return (s.kinds.length as int32) - (s.free.length as int32) - s.retired;
}

export function isLive(this n: NodeRef): boolean {
	if (n.scene.closed) { return false; }
	const i: int32 = n.id.index;
	if (i < 0 || i >= (n.scene.generations.length as int32)) { return false; }
	return n.scene.generations[i] == n.id.generation;
}

export function liveRow(this n: NodeRef, call: string): int32 {
	if (n.isLive()) { return n.id.index; }
	if (n.scene.closed) {
		console.log(`void2d: ${call} on node ${n.id.index} of a closed scene`);
		unreachable;
	}
	const i: int32 = n.id.index;
	const rows: int32 = n.scene.generations.length as int32;
	const now: int32 = i >= 0 && i < rows ? n.scene.generations[i] : 0;
	console.log(
		`void2d: ${call} on stale node ${i}: the handle has generation ${n.id.generation}, ` +
		`the row ${now}`,
	);
	unreachable;
	return i;
}

// Whether a change to row i can alter the picture: it is under the root with every row up to there
// visible. A row's own visibility counts while it is hidden, and a hidden mask's subtree draws
// through the node it masks.
function reachesPicture(s: Scene2D, i: int32, what: Changed): boolean {
	let row: int32 = i;
	while (row != s.root) {
		if (s.maskSources[row]) { return true; }
		if (!s.orders[row].visible && (row != i || what !== Changed.Order)) { return false; }
		row = s.parents[row];
		if (row == NO_NODE_2D) { return false; }
	}
	return s.orders[row].visible || what === Changed.Order;
}

export function markChanged(this s: Scene2D, i: int32, what: Changed): void {
	const bits: BitSet<Changed> = s.changed[i];
	if (bits.has(what)) { return; }
	s.changed[i] = bits.incl(what);
	if (!s.frameOwed) { s.frameOwed = reachesPicture(s, i, what); }
	if (bits.isEmpty()) {
		s.dirty.push(i);
		when (voidProfiler) {
			if (s.frameOwed) { profilerInvalidated(); }
		}
	}
}

export function retryRefused(this s: Scene2D): void {
	while ((s.retry.length as int32) > 0) { s.markChanged(s.retry.pop(), Changed.Text); }
}

export function refreshOrder(this s: Scene2D): void {
	if (!s.structureChanged) { return; }
	for (let p: int32 = 0; p < (s.order.length as int32); p++) {
		s.slots[s.order[p]] = NO_SLOT;
	}
	while ((s.order.length as int32) > 0) { s.order.pop(); }
	while ((s.orderEnd.length as int32) > 0) { s.orderEnd.pop(); }
	s.stack.push(s.root);
	while ((s.stack.length as int32) > 0) {
		const i: int32 = s.stack.pop();
		s.slots[i] = s.order.length as int32;
		s.order.push(i);
		s.orderEnd.push(0);
		for (let k: int32 = (s.children[i].length as int32) - 1; k >= 0; k--) {
			s.stack.push(s.children[i][k]);
		}
	}
	for (let p: int32 = (s.order.length as int32) - 1; p >= 0; p--) {
		const i: int32 = s.order[p];
		const count: int32 = s.children[i].length as int32;
		s.orderEnd[p] = count > 0 ? s.orderEnd[s.slots[s.children[i][count - 1]]] : p + 1;
	}
	s.orderBuilds = s.orderBuilds + 1;
	let kept: int32 = 0;
	for (let k: int32 = 0; k < (s.waiting.length as int32); k++) {
		const i: int32 = s.waiting[k];
		if (s.slots[i] != NO_SLOT) {
			s.dirty.push(i);
		} else {
			s.waiting[kept] = i;
			kept = kept + 1;
		}
	}
	s.waiting.length = kept;
}

// Takes the rows outside the tree off the dirty list, so the frame about to be drawn, which does not
// visit them, does not clear their marks either.
export function parkOutside(this s: Scene2D): void {
	let kept: int32 = 0;
	for (let k: int32 = 0; k < (s.dirty.length as int32); k++) {
		const i: int32 = s.dirty[k];
		if (s.slots[i] != NO_SLOT) {
			s.dirty[kept] = i;
			kept = kept + 1;
			continue;
		}
		s.waiting.push(i);
		if (s.kinds[i] === DrawKind.TileGroup) { s.settleTiles(i); }
	}
	s.dirty.length = kept;
}

export function clearChanges(this s: Scene2D): void {
	while ((s.dirty.length as int32) > 0) {
		const i: int32 = s.dirty.pop();
		s.changed[i] = 0 as BitSet<Changed>;
		if (s.kinds[i] === DrawKind.TileGroup) { s.settleTiles(i); }
	}
	s.structureChanged = false;
	s.frameOwed = false;
}

function requireKind(n: NodeRef, i: int32, kind: DrawKind, call: string, what: string): void {
	const actual: DrawKind = n.scene.kinds[i];
	if (actual === kind) { return; }
	console.log(
		`void2d: ${call} asked of a ${actual.toString()} node; ` +
		`only a ${kind.toString()} has ${what}`,
	);
	unreachable;
}

export function labelRow(this n: NodeRef, call: string): int32 {
	const i: int32 = n.liveRow(call);
	requireKind(n, i, DrawKind.Label, call, "text");
	return i;
}

export function kind(this n: NodeRef): DrawKind { return n.scene.kinds[n.liveRow("kind")]; }
export function local(this n: NodeRef): Local2D { return n.scene.locals[n.liveRow("local")]; }
export function paint(this n: NodeRef): Paint2D { return n.scene.paints[n.liveRow("paint")]; }
export function content(this n: NodeRef): Content2D {
	return n.scene.contents[n.liveRow("content")];
}
export function filterChain(this n: NodeRef): FilterChain {
	return n.scene.filters[n.liveRow("filterChain")];
}
export function order(this n: NodeRef): Order2D { return n.scene.orders[n.liveRow("order")]; }

function putLocal(this s: Scene2D, i: int32, l: Local2D): void {
	if (s.locals[i] == l) { return; }
	s.locals[i] = l;
	s.localMatrices[i] = localMatrix(l) * planeMatrix(s.projections[i]);
	s.markChanged(i, Changed.Local);
}

export function setLocal(this n: NodeRef, l: Local2D): NodeRef {
	n.scene.putLocal(n.liveRow("setLocal"), l);
	return n;
}

function stopOnMovedColorMatrix(): void {
	console.log("void2d: setPaint cannot move a node's color matrix row; " +
		"setColorMatrix sets the matrix");
	unreachable;
}

function stopOnMovedShader(): void {
	console.log("void2d: setPaint cannot move a node's shader row; setShader sets the shader");
	unreachable;
}

function putPaint(this s: Scene2D, i: int32, p: Paint2D): void {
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

function putContent(this s: Scene2D, i: int32, c: Content2D): void {
	if (s.contents[i] == c) { return; }
	s.contents[i] = c;
	s.markChanged(i, Changed.Content);
}

export function setContent(this n: NodeRef, c: Content2D): NodeRef {
	n.scene.putContent(n.liveRow("setContent"), c);
	return n;
}

function putFilter(this s: Scene2D, i: int32, c: FilterChain): void {
	checkFilterChain(c);
	if (s.filters[i] == c) { return; }
	s.filters[i] = c;
	s.markChanged(i, Changed.Filter);
}

function stopOnMatrix3d(what: string): void {
	console.log(`void2d: setTransform3d ${what}`);
	unreachable;
}

// A projection draws its subtree through a target as a filter chain does, so a change to it is a
// Filter change as well as a Local one.
function putProjection(this s: Scene2D, i: int32, m: Homography2D): void {
	if (s.projections[i] == m) { return; }
	s.projections[i] = m;
	s.localMatrices[i] = localMatrix(s.locals[i]) * planeMatrix(m);
	s.markChanged(i, Changed.Local);
	s.markChanged(i, Changed.Filter);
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
		stopOnMatrix3d("maps the whole plane to w = 0 (numbers 3, 7 and 15 are zero), so no point " +
			"of it has a place on the screen");
	}
	n.scene.putProjection(i, h);
	return n;
}

export function projection(this n: NodeRef): Homography2D {
	return n.scene.projections[n.liveRow("projection")];
}

export function setFilter(this n: NodeRef, f: Filter): NodeRef {
	const steps: Vec<Filter> = f.kind === FilterKind.None || f.isIdentityStep() ? [] : [f];
	n.scene.putFilter(n.liveRow("setFilter"), { steps: steps });
	return n;
}

// The Mask filter step whose mask is this node's subtree (h2d.filter.Mask, `Mask.hx:54`):
// `host.setFilter(maskNode.asMaskFilter(false))`. The node must be in the host's scene, hidden,
// before the host in the tree and not one of its ancestors; the draw stops on a node that is not.
export function asMaskFilter(this mask: NodeRef, smoothAlpha: boolean): Filter {
	const i: int32 = mask.liveRow("asMaskFilter");
	mask.scene.maskSources[i] = true;
	return maskFilter(i, mask.id.generation, smoothAlpha);
}

// h2d.filter.Shader (`h2d/filter/Shader.hx:72-77`): the subtree's target shaded by the app's
// segment into a target of its own, then composited like a Blur step. The texture at `inputParam`
// is the step before's picture, and the one at `sourceParam` the subtree before any step.
export function shaderFilter(
	shader: Shader2D, block: Readonly<Span<float32>>, textures: TextureSource[] = [],
	inputParam: int32 = -1, samplers: Readonly<Span<int32>> = [], sourceParam: int32 = -1,
): Filter {
	const floats: int32 = shaderBlockFloats(shader.index);
	const count: int32 = shaderTextureCount(shader.index);
	const given: int32 = textures.length as int32;
	const params: int32 = given + (inputParam >= 0 ? 1 : 0) + (sourceParam >= 0 ? 1 : 0);
	if (shader.index <= 0 || (block.length as int32) != floats || params != count ||
		inputParam >= count || inputParam < -1 || sourceParam >= count || sourceParam < -1 ||
		(inputParam >= 0 && inputParam == sourceParam) ||
		(samplers.length > 0 && (samplers.length as int32) != given)) {
		console.log(`void2d: shaderFilter '${shaderName(shader.index)}' takes a block of ` +
			`${floats} floats and ${count} textures, given ${block.length} floats, ${given} ` +
			`textures besides input param ${inputParam} and source param ${sourceParam}, ` +
			`${samplers.length} samplers`);
		unreachable;
	}
	let copy: Vec<float32> = [];
	for (let k: int32 = 0; k < floats; k++) { copy.push(block[k]); }
	let views: Vec<uint32> = [];
	let smoothing: Vec<int32> = [];
	let next: int32 = 0;
	for (let t: int32 = 0; t < count; t++) {
		if (t == inputParam || t == sourceParam) {
			views.push(0);
			smoothing.push(SMOOTH_CLAMP_SAMPLER);
			continue;
		}
		const sampler: int32 = samplers.length > 0 ? samplers[next] : SMOOTH_CLAMP_SAMPLER;
		if (sampler < 0 || sampler > 3) {
			console.log(`void2d: shaderFilter '${shaderName(shader.index)}' given sampler ` +
				`${sampler}; a sampler index is 0 to 3`);
			unreachable;
		}
		views.push(textures[next].view());
		smoothing.push(sampler);
		next++;
	}
	return { ...noFilter(), kind: FilterKind.Shader, shader: shader.index, shaderBlock: copy,
		shaderViews: views, shaderSamplers: smoothing, shaderInput: inputParam,
		shaderSource: sourceParam };
}

export function setFilters(this n: NodeRef, steps: Readonly<Span<Filter>>): NodeRef {
	let chain: Vec<Filter> = [];
	for (let k: int32 = 0; k < (steps.length as int32); k++) {
		if (!steps[k].isIdentityStep()) { chain.push(steps[k]); }
	}
	n.scene.putFilter(n.liveRow("setFilters"), { steps: chain });
	return n;
}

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

export function setX(this n: NodeRef, x: float32): NodeRef {
	const i: int32 = n.liveRow("setX");
	n.scene.putLocal(i, { ...n.scene.locals[i], x: x });
	return n;
}

export function setY(this n: NodeRef, y: float32): NodeRef {
	const i: int32 = n.liveRow("setY");
	n.scene.putLocal(i, { ...n.scene.locals[i], y: y });
	return n;
}

export function setPosition(this n: NodeRef, x: float32, y: float32): NodeRef {
	const i: int32 = n.liveRow("setPosition");
	n.scene.putLocal(i, { ...n.scene.locals[i], x: x, y: y });
	return n;
}

export function at(this n: NodeRef, x: float32, y: float32): NodeRef {
	const i: int32 = n.liveRow("at");
	n.scene.putLocal(i, { ...n.scene.locals[i], x: x, y: y });
	return n;
}

export function move(this n: NodeRef, dx: float32, dy: float32): NodeRef {
	const i: int32 = n.liveRow("move");
	const l: Local2D = n.scene.locals[i];
	const co: float32 = cosf(l.rotation);
	const si: float32 = sinf(l.rotation);
	n.scene.putLocal(i, { ...l, x: l.x + dx * co - dy * si, y: l.y + dx * si + dy * co });
	return n;
}

export function setRotation(this n: NodeRef, rotation: float32): NodeRef {
	const i: int32 = n.liveRow("setRotation");
	n.scene.putLocal(i, { ...n.scene.locals[i], rotation: rotation });
	return n;
}

export function rotate(this n: NodeRef, v: float32): NodeRef {
	const i: int32 = n.liveRow("rotate");
	const l: Local2D = n.scene.locals[i];
	n.scene.putLocal(i, { ...l, rotation: l.rotation + v });
	return n;
}

export function setScale(this n: NodeRef, v: float32): NodeRef {
	const i: int32 = n.liveRow("setScale");
	n.scene.putLocal(i, { ...n.scene.locals[i], scaleX: v, scaleY: v });
	return n;
}

export function scale(this n: NodeRef, v: float32): NodeRef {
	const i: int32 = n.liveRow("scale");
	const l: Local2D = n.scene.locals[i];
	n.scene.putLocal(i, { ...l, scaleX: l.scaleX * v, scaleY: l.scaleY * v });
	return n;
}

export function setScaleX(this n: NodeRef, v: float32): NodeRef {
	const i: int32 = n.liveRow("setScaleX");
	n.scene.putLocal(i, { ...n.scene.locals[i], scaleX: v });
	return n;
}

export function setScaleY(this n: NodeRef, v: float32): NodeRef {
	const i: int32 = n.liveRow("setScaleY");
	n.scene.putLocal(i, { ...n.scene.locals[i], scaleY: v });
	return n;
}

export function setPivot(this n: NodeRef, x: float32, y: float32): NodeRef {
	const i: int32 = n.liveRow("setPivot");
	n.scene.putLocal(i, { ...n.scene.locals[i], pivotX: x, pivotY: y });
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

function claimShaderRow(this s: Scene2D): int32 {
	const free: int32 = s.freeShaderRows.length as int32;
	if (free > 0) {
		const row: int32 = s.freeShaderRows[free - 1];
		s.freeShaderRows.pop();
		return row;
	}
	s.shaderUses.push(NO_SHADER);
	for (let k: int32 = 0; k < SHADER_BLOCK_FLOATS; k++) { s.shaderBlocks.push(0.0); }
	return (s.shaderUses.length as int32) - 1;
}

const SMOOTH_CLAMP_SAMPLER: int32 = 2;

// h2d.Drawable.addShader with one shader per drawable: the node and what it draws go through
// the app's programs, with `block` written as its uniform block (writeUniform of the block type)
// and one texture per Sampler2D param, each with a sampler index 0 to 3 (smooth bit 2, wrap bit 1;
// none given is smooth and clamped). The views are read when this is called. `PixelColor.uv` is the
// texture's under an image or a glyph, 0 to 1 over any other box, and (0, 0) in a Graphics fill that
// has no gradient or picture.
export function setShader(
	this n: NodeRef, shader: Shader2D, block: Readonly<Span<float32>>,
	textures: TextureSource[] = [], samplers: Readonly<Span<int32>> = [],
): NodeRef {
	const i: int32 = n.liveRow("setShader");
	const s: Scene2D = n.scene;
	const floats: int32 = shaderBlockFloats(shader.index);
	const count: int32 = shaderTextureCount(shader.index);
	if ((block.length as int32) != floats || (textures.length as int32) != count ||
		(samplers.length > 0 && (samplers.length as int32) != count)) {
		console.log(`void2d: shader '${shaderName(shader.index)}' takes a block of ${floats} ` +
			`floats and ${count} textures with their samplers, given ${block.length} floats, ` +
			`${textures.length} textures, ${samplers.length} samplers`);
		unreachable;
	}
	const bound: AppTexture[] = [];
	for (let t: int32 = 0; t < count; t++) {
		const sampler: int32 = samplers.length > 0 ? samplers[t] : SMOOTH_CLAMP_SAMPLER;
		if (sampler < 0 || sampler > 3) {
			console.log(`void2d: shader '${shaderName(shader.index)}' given sampler ${sampler}; ` +
				"a sampler index is 0 to 3");
			unreachable;
		}
		bound.push({ view: textures[t].view(), sampler: sampler });
	}
	let row: int32 = s.paints[i].shaderRow;
	if (row == NO_SHADER_ROW) {
		row = s.claimShaderRow();
		s.paints[i] = { ...s.paints[i], shaderRow: row };
	} else if (s.shaderUses[row] == shader.index) {
		let same: boolean = true;
		for (let k: int32 = 0; k < floats; k++) {
			if (s.shaderBlocks[row * SHADER_BLOCK_FLOATS + k] != block[k]) { same = false; }
		}
		for (let t: int32 = 0; t < count; t++) {
			const held: AppTexture = readAppTexture(s.shaderBlocks, row, count, t);
			if (held.view != bound[t].view || held.sampler != bound[t].sampler) { same = false; }
		}
		if (same) { return n; }
	}
	s.shaderUses[row] = shader.index;
	for (let k: int32 = 0; k < SHADER_BLOCK_FLOATS; k++) {
		s.shaderBlocks[row * SHADER_BLOCK_FLOATS + k] = k < floats ? block[k] : 0.0;
	}
	for (let t: int32 = 0; t < count; t++) {
		writeAppTexture(s.shaderBlocks, row, count, t, bound[t]);
	}
	s.markChanged(i, Changed.Paint);
	return n;
}

export function clearShader(this n: NodeRef): NodeRef {
	const i: int32 = n.liveRow("clearShader");
	const s: Scene2D = n.scene;
	const row: int32 = s.paints[i].shaderRow;
	if (row == NO_SHADER_ROW) { return n; }
	s.freeShaderRows.push(row);
	s.paints[i] = { ...s.paints[i], shaderRow: NO_SHADER_ROW };
	s.markChanged(i, Changed.Paint);
	return n;
}

export function shaderOf(this s: Scene2D, i: int32): int32 {
	const row: int32 = s.paints[i].shaderRow;
	return row == NO_SHADER_ROW ? NO_SHADER : s.shaderUses[row];
}

export function shaderTexturesAt(this s: Scene2D, i: int32): AppTexture[] {
	const row: int32 = s.paints[i].shaderRow;
	const out: AppTexture[] = [];
	if (row == NO_SHADER_ROW) { return out; }
	const count: int32 = shaderTextureCount(s.shaderUses[row]);
	for (let t: int32 = 0; t < count; t++) { out.push(readAppTexture(s.shaderBlocks, row, count, t)); }
	return out;
}

export function shaderBlockAt(this s: Scene2D, i: int32): int32 {
	const row: int32 = s.paints[i].shaderRow;
	return row == NO_SHADER_ROW ? 0 : row * SHADER_BLOCK_FLOATS;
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

export function setSize(this n: NodeRef, w: float32, h: float32): NodeRef {
	const i: int32 = n.liveRow("setSize");
	n.scene.putContent(i, { ...n.scene.contents[i], w: w, h: h });
	return n;
}

export function setTile(this n: NodeRef, t: Tile): NodeRef {
	const i: int32 = n.liveRow("setTile");
	n.scene.putContent(i, { ...n.scene.contents[i], tile: t });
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

export function group(this s: Scene2D): NodeRef {
	return s.refOf(s.newRow(DrawKind.Group, NO_PAYLOAD));
}

function sized(this s: Scene2D, kind: DrawKind, payload: int32, w: float32, h: float32): int32 {
	const i: int32 = s.newRow(kind, payload);
	s.contents[i] = { ...s.contents[i], w: w, h: h };
	return i;
}

export function rect(this s: Scene2D, w: float32, h: float32, color: Color): NodeRef {
	const i: int32 = s.sized(DrawKind.Rect, NO_BOX_STYLE, w, h);
	s.paints[i] = { ...s.paints[i], color: color };
	return s.refOf(i);
}

export function sprite(this s: Scene2D, t: Tile): NodeRef {
	const i: int32 = s.sized(DrawKind.Sprite, NO_IMAGE_STYLE, t.w, t.h);
	s.contents[i] = { ...s.contents[i], tile: t };
	return s.refOf(i);
}

export function label(this s: Scene2D, text: string, size: float32, color: Color): NodeRef {
	const payload: int32 = allocateLabelText();
	labelTexts[payload].text = text;
	labelTexts[payload].style = { ...labelTexts[payload].style, size: size };
	const i: int32 = s.newRow(DrawKind.Label, payload);
	s.paints[i] = { ...s.paints[i], color: color };
	return s.refOf(i);
}

function stopOnBadIconSize(w: float32, h: float32): void {
	console.log(`void2d: icon asked for a ${w}x${h} box; both sides must be zero or more`);
	unreachable;
}

export function icon(this s: Scene2D, id: IconId, w: float32, h: float32, color: Color): NodeRef {
	if (!(w >= 0.0) || !(h >= 0.0)) { stopOnBadIconSize(w, h); }
	const i: int32 = s.sized(DrawKind.Icon, allocateIconPlacement(id), w, h);
	s.paints[i] = { ...s.paints[i], color: color };
	return s.refOf(i);
}

export function setIcon(this n: NodeRef, id: IconId): NodeRef {
	const i: int32 = n.liveRow("setIcon");
	requireKind(n, i, DrawKind.Icon, "setIcon", "an icon");
	if (retargetIconPlacement(n.scene.payloads[i], id)) { n.scene.markChanged(i, Changed.Content); }
	return n;
}

export function anim(this s: Scene2D, frames: Tile[], fps: float32): NodeRef {
	const row: AnimFrames = {
		frames: frames, fps: fps, clock: 0.0, imageStyle: NO_IMAGE_STYLE,
		delaysMs: [], speed: 1.0, looping: true, paused: false, current: 0, carryMs: 0.0,
		cycles: 0, ended: false,
	};
	let payload: int32 = s.anims.length as int32;
	if ((s.freeAnims.length as int32) > 0) {
		payload = s.freeAnims.pop();
		s.anims[payload] = row;
	} else {
		s.anims.push(row);
	}
	const first: boolean = (frames.length as int32) > 0;
	const w: float32 = first ? frames[0].w : 0.0;
	const h: float32 = first ? frames[0].h : 0.0;
	return s.refOf(s.sized(DrawKind.Anim, payload, w, h));
}

export function dropPictureMask(m: GraphicsMesh): void {
	if (m.maskTile >= 0) { releasePictureMask(m.maskTile); }
	m.maskTile = -1;
}

export function graphics(this s: Scene2D): NodeRef {
	const row: GraphicsMesh = {
		mesh: [], edges: [], indices: [], antialias: true, fringed: false, vertexCount: 0, records: [], ramps: [],
		source: WHITE_SOURCE, alphaPremultiplied: false, stale: true,
		picture: null, pictureWidth: 0.0, pictureHeight: 0.0, flatScale: 0.0,
		meshed: false, drawnFrame: -1, stillFrames: PICTURE_SETTLED_FRAMES, maskTile: -1,
	};
	let payload: int32 = s.meshes.length as int32;
	if ((s.freeMeshes.length as int32) > 0) {
		payload = s.freeMeshes.pop();
		s.meshes[payload] = row;
	} else {
		s.meshes.push(row);
	}
	return s.refOf(s.newRow(DrawKind.Graphics, payload));
}

export function mask(this s: Scene2D, w: float32, h: float32): NodeRef {
	return s.refOf(s.sized(DrawKind.Mask, NO_PAYLOAD, w, h));
}

export function tileGroup(this s: Scene2D): NodeRef {
	const row: TileGroupRow = {
		first: 0, count: ALL_TILES, boundsStale: false, reshaped: true, retileSerial: -1,
	};
	let payload: int32 = s.tileGroups.length as int32;
	if ((s.freeTileGroups.length as int32) > 0) {
		payload = s.freeTileGroups.pop();
		s.tileGroups[payload] = row;
	} else {
		s.tileGroups.push(row);
		s.tileCells.push(new Array(0));
		s.tileEdits.push(new Array(0));
	}
	return s.refOf(s.newRow(DrawKind.TileGroup, payload));
}

function reshape(this s: Scene2D, i: int32): void {
	const p: int32 = s.payloads[i];
	s.tileGroups[p].boundsStale = true;
	s.tileGroups[p].reshaped = true;
	s.markChanged(i, Changed.Content);
}

function sameShape(a: TileCell, b: TileCell): boolean {
	return a.x == b.x && a.y == b.y && a.scaleX == b.scaleX && a.scaleY == b.scaleY &&
		a.rotation == b.rotation && a.skew == b.skew && a.tile.source.sameAs(b.tile.source) && a.tile.w == b.tile.w &&
		a.tile.h == b.tile.h && a.tile.dx == b.tile.dx && a.tile.dy == b.tile.dy;
}

export function settleTiles(this s: Scene2D, i: int32): void {
	const p: int32 = s.payloads[i];
	s.tileGroups[p].reshaped = false;
	while ((s.tileEdits[p].length as int32) > 0) { s.tileEdits[p].pop(); }
}

function tileGroupRow(n: NodeRef, call: string): int32 {
	const i: int32 = n.liveRow(call);
	requireKind(n, i, DrawKind.TileGroup, call, "tiles");
	return i;
}

function putTiles(this s: Scene2D, i: int32, cells: TileCell[]): void {
	const p: int32 = s.payloads[i];
	const have: int32 = s.tileCells[p].length as int32;
	const want: int32 = cells.length as int32;
	let same: boolean = have == want;
	for (let k: int32 = 0; k < want && same; k++) { same = s.tileCells[p][k] == cells[k]; }
	if (same) { return; }
	for (let k: int32 = 0; k < want; k++) {
		if (k < have) {
			s.tileCells[p][k] = cells[k];
		} else {
			s.tileCells[p].push(cells[k]);
		}
	}
	while ((s.tileCells[p].length as int32) > want) { s.tileCells[p].pop(); }
	s.reshape(i);
}

export function setTiles(this n: NodeRef, cells: TileCell[]): NodeRef {
	n.scene.putTiles(tileGroupRow(n, "setTiles"), cells);
	return n;
}

function pushTiles(this s: Scene2D, i: int32, cells: TileCell[]): void {
	if ((cells.length as int32) == 0) { return; }
	const p: int32 = s.payloads[i];
	for (let k: int32 = 0; k < (cells.length as int32); k++) { s.tileCells[p].push(cells[k]); }
	s.reshape(i);
}

export function appendTiles(this n: NodeRef, cells: TileCell[]): NodeRef {
	n.scene.pushTiles(tileGroupRow(n, "appendTiles"), cells);
	return n;
}

function putTile(this s: Scene2D, i: int32, index: int32, cell: TileCell): void {
	const p: int32 = s.payloads[i];
	const count: int32 = s.tileCells[p].length as int32;
	if (index < 0 || index >= count) {
		console.log(`void2d: setTile(${index}) on tile group ${i}, which holds ${count} tiles`);
		unreachable;
	}
	if (s.tileCells[p][index] == cell) { return; }
	const kept: boolean = sameShape(s.tileCells[p][index], cell);
	s.tileCells[p][index] = cell;
	const edits: int32 = s.tileEdits[p].length as int32;
	if (!kept || s.tileGroups[p].reshaped || edits >= Math.max(16, count / 8)) {
		s.reshape(i);
		return;
	}
	s.tileEdits[p].push(index);
	s.markChanged(i, Changed.Content);
}

export function setTile(this n: NodeRef, index: int32, cell: TileCell): NodeRef {
	n.scene.putTile(tileGroupRow(n, "setTile"), index, cell);
	return n;
}

export function setRange(this n: NodeRef, first: int32, count: int32): NodeRef {
	const i: int32 = tileGroupRow(n, "setRange");
	if (first < 0 || count < 0) {
		console.log(
			`void2d: setRange(${first}, ${count}) on tile group ${i}: a range starts at tile 0 ` +
			"or later and holds 0 tiles or more",
		);
		unreachable;
	}
	const s: Scene2D = n.scene;
	const p: int32 = s.payloads[i];
	const row: TileGroupRow = s.tileGroups[p];
	if (row.first == first && row.count == count) { return n; }
	s.tileGroups[p] = { ...row, first: first, count: count, reshaped: true };
	s.markChanged(i, Changed.Content);
	return n;
}

export function count(this n: NodeRef): int32 {
	const i: int32 = tileGroupRow(n, "count");
	return n.scene.tileCells[n.scene.payloads[i]].length as int32;
}

export function clear(this n: NodeRef): NodeRef {
	const i: int32 = n.liveRow("clear");
	const s: Scene2D = n.scene;
	const kind: DrawKind = s.kinds[i];
	if (kind !== DrawKind.Graphics && kind !== DrawKind.TileGroup) {
		console.log(
			`void2d: clear asked of a ${kind.toString()} node; only a Graphics or a TileGroup ` +
			"can be cleared",
		);
		unreachable;
	}
	const p: int32 = s.payloads[i];
	if (kind === DrawKind.TileGroup) {
		if ((s.tileCells[p].length as int32) == 0) { return n; }
		s.tileCells[p] = new Array(0);
		s.reshape(i);
		return n;
	}
	s.meshes[p].mesh = [];
	s.meshes[p].edges = [];
	s.meshes[p].indices = [];
	s.meshes[p].fringed = false;
	s.meshes[p].records = [];
	s.meshes[p].ramps = [];
	s.meshes[p].source = WHITE_SOURCE;
	s.meshes[p].alphaPremultiplied = false;
	s.meshes[p].stale = true;
	s.meshes[p].picture = null;
	dropPictureMask(s.meshes[p]);
	s.markChanged(i, Changed.Content);
	return n;
}

export function scaleGrid(
	this s: Scene2D,
	t: Tile,
	borderL: float32,
	borderT: float32,
	borderR: float32,
	borderB: float32,
): NodeRef {
	const i: int32 = s.newRow(DrawKind.ScaleGrid, 0);
	s.contents[i] = {
		w: t.w, h: t.h, tile: t, borderL: borderL, borderT: borderT, borderR: borderR,
		borderB: borderB,
	};
	return s.refOf(i);
}

export const GRID_REPEATS_BORDERS: int32 = 1;
export const GRID_REPEATS_CENTER: int32 = 2;

// h2d.ScaleGrid.tileBorders and tileCenter: the edges, and the middle, repeat at the picture's own
// size and are cut at the end, instead of stretching.
export function setGridRepeat(this n: NodeRef, borders: boolean, center: boolean): NodeRef {
	const i: int32 = n.liveRow("setGridRepeat");
	requireKind(n, i, DrawKind.ScaleGrid, "setGridRepeat", "a border that repeats");
	const repeats: int32 = (borders ? GRID_REPEATS_BORDERS : 0) | (center ? GRID_REPEATS_CENTER : 0);
	if (n.scene.payloads[i] == repeats) { return n; }
	n.scene.payloads[i] = repeats;
	n.scene.markChanged(i, Changed.Content);
	return n;
}

export function underline(
	this s: Scene2D,
	w: float32,
	thickness: float32,
	color: Color,
	wavy: boolean,
): NodeRef {
	const i: int32 = s.newRow(DrawKind.Underline, NO_PAYLOAD);
	const h: float32 = wavy ? thickness * 3.0 : thickness;
	s.contents[i] = {
		...s.contents[i],
		w: w,
		h: h,
		borderL: thickness,
		borderT: wavy ? 1.0 : 0.0,
	};
	s.paints[i] = { ...s.paints[i], color: color };
	return s.refOf(i);
}

export function selection(
	this s: Scene2D,
	w: float32,
	h: float32,
	color: Color,
	prevOffsetX: float32,
	prevWidth: float32,
	nextOffsetX: float32,
	nextWidth: float32,
): NodeRef {
	const i: int32 = s.newRow(DrawKind.Selection, NO_PAYLOAD);
	s.contents[i] = {
		...s.contents[i],
		w: w,
		h: h,
		borderL: prevOffsetX,
		borderT: prevWidth,
		borderR: nextOffsetX,
		borderB: nextWidth,
	};
	s.paints[i] = { ...s.paints[i], color: color };
	return s.refOf(i);
}

export function scroll(this n: NodeRef): Scroll2D {
	const i: int32 = n.liveRow("scroll");
	requireKind(n, i, DrawKind.Mask, "scroll", "a scroll");
	const payload: int32 = n.scene.payloads[i];
	return payload == NO_PAYLOAD ? NO_SCROLL : n.scene.scrolls[payload];
}

function scrollRow(s: Scene2D, i: int32): int32 {
	if (s.payloads[i] != NO_PAYLOAD) { return s.payloads[i]; }
	let row: int32 = s.scrolls.length as int32;
	if ((s.freeScrolls.length as int32) > 0) {
		row = s.freeScrolls.pop();
		s.scrolls[row] = NO_SCROLL;
	} else {
		s.scrolls.push(NO_SCROLL);
	}
	s.payloads[i] = row;
	return row;
}

function clampScroll(v: float32, min: float32, max: float32): float32 {
	if (v < min) { return min; }
	if (v > max) { return max; }
	return v;
}

function putScroll(n: NodeRef, call: string, x: float32, y: float32): void {
	const i: int32 = n.liveRow(call);
	requireKind(n, i, DrawKind.Mask, call, "a scroll");
	const s: Scene2D = n.scene;
	const fresh: boolean = s.payloads[i] == NO_PAYLOAD;
	const row: int32 = scrollRow(s, i);
	if (fresh) { s.markChanged(i, Changed.Local); }
	const now: Scroll2D = s.scrolls[row];
	let nx: float32 = x;
	let ny: float32 = y;
	if (now.bounded) {
		nx = clampScroll(x, now.bounds.xMin, now.bounds.xMax - s.contents[i].w);
		ny = clampScroll(y, now.bounds.yMin, now.bounds.yMax - s.contents[i].h);
	}
	if (nx == now.x && ny == now.y) { return; }
	s.scrolls[row] = { ...now, x: nx, y: ny };
	s.markChanged(i, s.scrollScope(i) ? Changed.Scroll : Changed.Local);
}

export function scrollScope(this s: Scene2D, i: int32): boolean {
	if (s.kinds[i] !== DrawKind.Mask || s.payloads[i] == NO_PAYLOAD) { return false; }
	let up: int32 = i;
	while (up != NO_NODE_2D) {
		if (s.kinds[up] === DrawKind.Mask && (s.worlds[up].b != 0.0 || s.worlds[up].c != 0.0
				|| s.maskRounded(up))) {
			return false;
		}
		up = s.parents[up];
	}
	return true;
}

export function maskRounded(this s: Scene2D, i: int32): boolean {
	if (s.kinds[i] !== DrawKind.Mask || s.payloads[i] == NO_PAYLOAD) { return false; }
	const r: CornerRadii = s.scrolls[s.payloads[i]].radii;
	return r.topLeft > 0.0 || r.topRight > 0.0 || r.bottomRight > 0.0 || r.bottomLeft > 0.0;
}

// CSS `overflow: hidden` with `border-radius`: the Mask clips its children to its rect with these
// corners, antialiased as a UI box with the same radii is.
export function setMaskRadii(this n: NodeRef, radii: CornerRadii): NodeRef {
	const i: int32 = n.liveRow("setMaskRadii");
	requireKind(n, i, DrawKind.Mask, "setMaskRadii", "corner radii");
	if (radii.topLeft < 0.0 || radii.topRight < 0.0 || radii.bottomRight < 0.0
			|| radii.bottomLeft < 0.0) {
		console.log(`void2d: setMaskRadii takes radii of zero or more, not ${radii.topLeft}, ` +
			`${radii.topRight}, ${radii.bottomRight}, ${radii.bottomLeft}`);
		unreachable;
	}
	const s: Scene2D = n.scene;
	if (n.scroll().radii == radii) { return n; }
	const row: int32 = scrollRow(s, i);
	s.scrolls[row] = { ...s.scrolls[row], radii: radii };
	s.markChanged(i, Changed.Local);
	return n;
}

// h2d.Interactive.shape: hitTest answers by this polygon (non-zero winding), in the node's own
// units, instead of by its rectangle; no points gives the rectangle back.
export function setHitShape(this n: NodeRef, points: Readonly<Span<Vec2>>): NodeRef {
	const i: int32 = n.liveRow("setHitShape");
	if (n.scene.kinds[i] === DrawKind.Mask || points.length == 1 || points.length == 2) {
		console.log(`void2d: setHitShape on node ${i} takes no points or at least 3, not ` +
			`${points.length}, and no Mask, which is hit by its rect and setMaskRadii`);
		unreachable;
	}
	if (points.length == 0) {
		n.scene.hitShapes.delete(i);
		return n;
	}
	const kept: Vec2[] = [];
	for (const p of points) { kept.push(p); }
	n.scene.hitShapes.set(i, kept);
	return n;
}

export function setScrollX(this n: NodeRef, x: float32): NodeRef {
	putScroll(n, "setScrollX", x, n.scroll().y);
	return n;
}

export function setScrollY(this n: NodeRef, y: float32): NodeRef {
	putScroll(n, "setScrollY", n.scroll().x, y);
	return n;
}

export function scrollTo(this n: NodeRef, x: float32, y: float32): NodeRef {
	putScroll(n, "scrollTo", x, y);
	return n;
}

export function scrollBy(this n: NodeRef, dx: float32, dy: float32): NodeRef {
	const now: Scroll2D = n.scroll();
	putScroll(n, "scrollBy", now.x + dx, now.y + dy);
	return n;
}

export function setScrollBounds(this n: NodeRef, bounds: Bounds2D | null): NodeRef {
	const i: int32 = n.liveRow("setScrollBounds");
	requireKind(n, i, DrawKind.Mask, "setScrollBounds", "a scroll");
	const fresh: boolean = n.scene.payloads[i] == NO_PAYLOAD;
	const row: int32 = scrollRow(n.scene, i);
	if (fresh) { n.scene.markChanged(i, Changed.Local); }
	const now: Scroll2D = n.scene.scrolls[row];
	if (bounds === null) {
		n.scene.scrolls[row] = { ...now, bounded: false };
	} else {
		n.scene.scrolls[row] = { ...now, bounded: true, bounds: bounds as Bounds2D };
	}
	return n;
}

export function childWorld(this s: Scene2D, up: int32): Transform2D {
	return s.childWorldOf(up, s.worlds[up]);
}

export function childWorldOf(this s: Scene2D, up: int32, world: Transform2D): Transform2D {
	if (s.kinds[up] !== DrawKind.Mask || s.payloads[up] == NO_PAYLOAD) { return world; }
	if (s.scrollScope(up)) { return world; }
	const sc: Scroll2D = s.scrolls[s.payloads[up]];
	return world * trs2d(-sc.x, -sc.y, 0.0, 1.0, 1.0);
}

export function animFrames(this n: NodeRef): AnimFrames {
	const i: int32 = n.liveRow("animFrames");
	requireKind(n, i, DrawKind.Anim, "animFrames", "frames");
	return n.scene.anims[n.scene.payloads[i]];
}

export function setFrame(this n: NodeRef, index: int32): NodeRef {
	const i: int32 = n.liveRow("setFrame");
	requireKind(n, i, DrawKind.Anim, "setFrame", "frames");
	const s: Scene2D = n.scene;
	const row: AnimFrames = s.anims[s.payloads[i]];
	const len: int32 = row.frames.length as int32;
	if (index < 0 || index >= len) {
		console.log(`void2d: setFrame(${index}) on an Anim of ${len} frames`);
		unreachable;
	}
	const shown: int32 = row.frameIndex();
	s.anims[s.payloads[i]] = { ...row, current: index, carryMs: 0.0, ended: false };
	if (index != shown) { s.markChanged(i, Changed.Content); }
	return n;
}

export function setFrameDelays(this n: NodeRef, delaysMs: Vec<int32>): NodeRef {
	const i: int32 = n.liveRow("setFrameDelays");
	requireKind(n, i, DrawKind.Anim, "setFrameDelays", "frames");
	const s: Scene2D = n.scene;
	const row: AnimFrames = s.anims[s.payloads[i]];
	const count: int32 = delaysMs.length as int32;
	const len: int32 = row.frames.length as int32;
	if (count != 0 && count != len) {
		console.log(`void2d: setFrameDelays got ${count} delays for an Anim of ${len} frames`);
		unreachable;
	}
	for (let k: int32 = 0; k < count; k++) {
		if (delaysMs[k] <= 0) {
			console.log(`void2d: setFrameDelays frame ${k} has a delay of ${delaysMs[k]} ms`);
			unreachable;
		}
	}
	s.anims[s.payloads[i]] = { ...row, delaysMs: delaysMs, carryMs: 0.0 };
	return n;
}

export function setFrames(this n: NodeRef, frames: Tile[]): NodeRef {
	const i: int32 = n.liveRow("setFrames");
	requireKind(n, i, DrawKind.Anim, "setFrames", "frames");
	const s: Scene2D = n.scene;
	const row: AnimFrames = s.anims[s.payloads[i]];
	const delays: int32 = row.delaysMs.length as int32;
	const len: int32 = frames.length as int32;
	if (delays != 0 && delays != len) {
		console.log(`void2d: setFrames got ${len} frames for an Anim holding ${delays} frame delays`);
		unreachable;
	}
	s.anims[s.payloads[i]] = { ...row, frames: frames, current: 0, carryMs: 0.0, ended: false };
	s.markChanged(i, Changed.Content);
	return n;
}

export function setFps(this n: NodeRef, fps: float32): NodeRef {
	const i: int32 = n.liveRow("setFps");
	requireKind(n, i, DrawKind.Anim, "setFps", "frames");
	if (!(fps >= 0.0)) {
		console.log(`void2d: setFps(${fps}) on an Anim; a frame rate is 0 or more`);
		unreachable;
	}
	const s: Scene2D = n.scene;
	s.anims[s.payloads[i]] = { ...s.anims[s.payloads[i]], fps: fps, carryMs: 0.0 };
	return n;
}

export function setSpeed(this n: NodeRef, speed: float32): NodeRef {
	const i: int32 = n.liveRow("setSpeed");
	requireKind(n, i, DrawKind.Anim, "setSpeed", "frames");
	if (speed < 0.0) {
		console.log(`void2d: setSpeed(${speed}) on an Anim; a speed is 0 or more`);
		unreachable;
	}
	const s: Scene2D = n.scene;
	s.anims[s.payloads[i]] = { ...s.anims[s.payloads[i]], speed: speed };
	return n;
}

export function setLooping(this n: NodeRef, looping: boolean): NodeRef {
	const i: int32 = n.liveRow("setLooping");
	requireKind(n, i, DrawKind.Anim, "setLooping", "frames");
	const s: Scene2D = n.scene;
	s.anims[s.payloads[i]] = { ...s.anims[s.payloads[i]], looping: looping, ended: false };
	return n;
}

export function setPaused(this n: NodeRef, paused: boolean): NodeRef {
	const i: int32 = n.liveRow("setPaused");
	requireKind(n, i, DrawKind.Anim, "setPaused", "frames");
	const s: Scene2D = n.scene;
	s.anims[s.payloads[i]] = { ...s.anims[s.payloads[i]], paused: paused };
	return n;
}

export function setBoxStyle(this n: NodeRef, style: BoxStyle): NodeRef {
	const i: int32 = n.liveRow("setBoxStyle");
	checkFill(style.fill);
	takePaintable(n, i, "setBoxStyle");
	const s: Scene2D = n.scene;
	if (s.payloads[i] == NO_BOX_STYLE) {
		s.payloads[i] = allocateBoxStyle(style);
	} else {
		updateBoxStyle(s.payloads[i], style);
	}
	s.markChanged(i, Changed.Content);
	return n;
}

function stopOnUnpaintable(call: string, actual: DrawKind): void {
	console.log(`void2d: ${call} asked of a ${actual.toString()} node; ` +
		"only a Group or a Rect can take a background");
	unreachable;
}

function takePaintable(n: NodeRef, i: int32, call: string): void {
	const actual: DrawKind = n.scene.kinds[i];
	if (actual === DrawKind.Rect) { return; }
	if (actual !== DrawKind.Group) { stopOnUnpaintable(call, actual); }
	n.scene.kinds[i] = DrawKind.Rect;
	n.scene.putPaint(i, { ...n.scene.paints[i], color: rgba(0.0, 0.0, 0.0, 0.0) });
	n.scene.markChanged(i, Changed.Content);
}

export function setBackground(this n: NodeRef, c: Color): NodeRef {
	const i: int32 = n.liveRow("setBackground");
	takePaintable(n, i, "setBackground");
	n.scene.putPaint(i, { ...n.scene.paints[i], color: c });
	return n;
}

export function clearBackground(this n: NodeRef): NodeRef {
	const i: int32 = n.liveRow("clearBackground");
	const s: Scene2D = n.scene;
	const actual: DrawKind = s.kinds[i];
	if (actual !== DrawKind.Rect && actual !== DrawKind.Group) {
		stopOnUnpaintable("clearBackground", actual);
	}
	if (actual === DrawKind.Rect) {
		const payload: int32 = s.payloads[i];
		if (payload != NO_BOX_STYLE) {
			releaseBoxStyle(payload);
			s.payloads[i] = NO_PAYLOAD;
		}
		s.kinds[i] = DrawKind.Group;
		s.putPaint(i, { ...s.paints[i], color: rgba(0.0, 0.0, 0.0, 0.0) });
	}
	s.markChanged(i, Changed.Content);
	return n;
}

export function setImageStyle(this n: NodeRef, style: ImageStyle): NodeRef {
	const i: int32 = n.liveRow("setImageStyle");
	const s: Scene2D = n.scene;
	const kind: DrawKind = s.kinds[i];
	if (kind !== DrawKind.Sprite && kind !== DrawKind.Anim) {
		console.log(
			`void2d: setImageStyle asked of a ${kind.toString()} node; only a Sprite or an ` +
			"Anim has an image style",
		);
		unreachable;
	}
	const current: int32 = s.imageStyleOf(i);
	let next: int32 = current;
	if (current == NO_IMAGE_STYLE) {
		next = allocateImageStyle(style);
	} else {
		updateImageStyle(current, style);
	}
	if (kind === DrawKind.Anim) {
		s.anims[s.payloads[i]].imageStyle = next;
	} else {
		s.payloads[i] = next;
	}
	s.markChanged(i, Changed.Content);
	return n;
}

export function imageStyleOf(this s: Scene2D, i: int32): int32 {
	match (s.kinds[i]) {
		DrawKind.Sprite => { return s.payloads[i]; },
		DrawKind.Anim => { return s.anims[s.payloads[i]].imageStyle; },
		_ => { return NO_IMAGE_STYLE; },
	}
}

function labelEntry(n: NodeRef, call: string): int32 {
	return n.scene.payloads[n.labelRow(call)];
}

function textChanged(n: NodeRef, call: string): int32 {
	const i: int32 = n.labelRow(call);
	const payload: int32 = n.scene.payloads[i];
	labelTexts[payload].stale = true;
	n.scene.markChanged(i, Changed.Text);
	return payload;
}

export function text(this n: NodeRef): string {
	return labelTexts[labelEntry(n, "text")].text;
}

export function textStyle(this n: NodeRef): TextStyle {
	return labelTexts[labelEntry(n, "textStyle")].style;
}

export function setText(this n: NodeRef, value: string): NodeRef {
	const i: int32 = n.labelRow("setText");
	const entry: LabelText = labelTexts[n.scene.payloads[i]];
	if (entry.text.equals(value)) { return n; }
	entry.text = value;
	entry.stale = true;
	n.scene.markChanged(i, Changed.Text);
	return n;
}

function putTextStyle(n: NodeRef, i: int32, style: TextStyle): void {
	const entry: LabelText = labelTexts[n.scene.payloads[i]];
	if (entry.style == style) { return; }
	entry.style = style;
	entry.stale = true;
	n.scene.markChanged(i, Changed.Text);
}

export function setTextStyle(this n: NodeRef, style: TextStyle): NodeRef {
	putTextStyle(n, n.labelRow("setTextStyle"), style);
	return n;
}

export function setFont(this n: NodeRef, font: FontId): NodeRef {
	const i: int32 = n.labelRow("setFont");
	putTextStyle(n, i, { ...labelTexts[n.scene.payloads[i]].style, font: font });
	return n;
}

export function setTextAlign(this n: NodeRef, align: Align): NodeRef {
	const i: int32 = n.labelRow("setTextAlign");
	putTextStyle(n, i, { ...labelTexts[n.scene.payloads[i]].style, align: align });
	return n;
}

export function setLetterSpacing(this n: NodeRef, spacing: float32): NodeRef {
	const i: int32 = n.labelRow("setLetterSpacing");
	putTextStyle(n, i, { ...labelTexts[n.scene.payloads[i]].style, letterSpacing: spacing });
	return n;
}

export function setLineSpacing(this n: NodeRef, spacing: float32): NodeRef {
	const i: int32 = n.labelRow("setLineSpacing");
	putTextStyle(n, i, { ...labelTexts[n.scene.payloads[i]].style, lineSpacing: spacing });
	return n;
}

export function setLineHeight(this n: NodeRef, height: float32): NodeRef {
	const i: int32 = n.labelRow("setLineHeight");
	putTextStyle(n, i, { ...labelTexts[n.scene.payloads[i]].style, lineHeight: height });
	return n;
}

export function setMaxWidth(this n: NodeRef, width: float32): NodeRef {
	const i: int32 = n.labelRow("setMaxWidth");
	putTextStyle(n, i, { ...labelTexts[n.scene.payloads[i]].style, maxWidth: width });
	return n;
}

export function setTextRuns(this n: NodeRef, runs: Readonly<Span<TextRun>>): NodeRef {
	const i: int32 = n.labelRow("setTextRuns");
	const reshapes: boolean = setLabelRuns(n.scene.payloads[i], runs);
	if (reshapes) {
		textChanged(n, "setTextRuns");
	} else {
		n.scene.markChanged(i, Changed.Paint);
	}
	return n;
}

export function setShapingBreaks(this n: NodeRef, breaks: Readonly<Span<int32>>): NodeRef {
	setLabelShapingBreaks(textChanged(n, "setShapingBreaks"), breaks);
	return n;
}

export function setCellWidths(this n: NodeRef, widths: Readonly<Span<uint8>>): NodeRef {
	setLabelCellWidths(textChanged(n, "setCellWidths"), widths);
	return n;
}

export function setConstraintWidths(this n: NodeRef, widths: Readonly<Span<uint8>>): NodeRef {
	setLabelConstraintWidths(textChanged(n, "setConstraintWidths"), widths);
	return n;
}

export function setTextDirection(this n: NodeRef, direction: TextDirection): NodeRef {
	setLabelDirection(textChanged(n, "setTextDirection"), direction);
	return n;
}

export function textDirection(this n: NodeRef): TextDirection {
	return labelDirection(labelEntry(n, "textDirection"));
}

export function setTruncate(this n: NodeRef, truncate: Truncate): NodeRef {
	const index: int32 = textChanged(n, "setTruncate");
	setLabelLines(index, { ...labelLines(index), truncate: truncate });
	return n;
}

// GPUI's line_clamp; setTruncate puts the ellipsis on the last row, and 0 shows every row.
export function setMaxLines(this n: NodeRef, rows: int32): NodeRef {
	const index: int32 = textChanged(n, "setMaxLines");
	setLabelLines(index, { ...labelLines(index), maxLines: rows });
	return n;
}

export function setHangingIndent(this n: NodeRef, indent: float32): NodeRef {
	const index: int32 = textChanged(n, "setHangingIndent");
	setLabelLines(index, { ...labelLines(index), hangingIndent: indent });
	return n;
}

// h2d's Text.wordBreak.
export function setWordBreak(this n: NodeRef, on: boolean): NodeRef {
	const index: int32 = textChanged(n, "setWordBreak");
	setLabelLines(index, { ...labelLines(index), wordBreak: on });
	return n;
}

export { TextHighlight } from "./labelText";

// h2d's TextInput.selectionRange; a length of 0 clears it.
export struct SelectionRange {
	start: int32;
	length: int32;
}

export function setSelectionRange(this n: NodeRef, range: SelectionRange, color: Color): NodeRef {
	const i: int32 = n.labelRow("setSelectionRange");
	setLabelSelection(n.scene.payloads[i], range.start, range.length, color);
	n.scene.markChanged(i, Changed.Text);
	return n;
}

// Ranges filled behind the text and under the selection, in the order given, each joined across its
// rows as the selection is: search results, other people's selections. An empty list clears them.
export function setHighlights(this n: NodeRef, highlights: Readonly<Span<TextHighlight>>): NodeRef {
	const i: int32 = n.labelRow("setHighlights");
	setLabelHighlights(n.scene.payloads[i], highlights);
	n.scene.markChanged(i, Changed.Text);
	return n;
}

// h2d's TextInput.cursorIndex; -1 hides the caret, and moving it restarts the blink.
export function setCursorIndex(
	this n: NodeRef, index: int32, color: Color, affinity: WrapAffinity = WrapAffinity.Upstream,
): NodeRef {
	const i: int32 = n.labelRow("setCursorIndex");
	setLabelCursor(n.scene.payloads[i], index, color, affinity);
	n.scene.markChanged(i, Changed.Text);
	return n;
}

// h2d's TextInput.cursorBlinkTime, 0.5 s by default; 0 keeps the caret on, for a host that
// blinks it itself through setCursorIndex.
export function setCursorBlinkTime(this n: NodeRef, seconds: float32): NodeRef {
	const i: int32 = n.labelRow("setCursorBlinkTime");
	setLabelBlinkTime(n.scene.payloads[i], seconds);
	n.scene.markChanged(i, Changed.Text);
	return n;
}

export function setForceWidth(this n: NodeRef, cell: float32): NodeRef {
	const index: int32 = textChanged(n, "setForceWidth");
	setLabelLines(index, { ...labelLines(index), forceWidth: cell });
	return n;
}

// Godot's LabelSettings.outline_size and outline_color, one outline per label; a width of 0
// clears it. The width is in the label's own units, like its size.
export function setOutline(this n: NodeRef, width: float32, color: Color): NodeRef {
	const i: int32 = n.labelRow("setOutline");
	if (!(width >= 0.0)) {
		console.log(`void2d text outline: setOutline width ${width} is not zero or above`);
		unreachable;
	}
	setLabelOutline(n.scene.payloads[i], width, color);
	n.scene.markChanged(i, Changed.Text);
	return n;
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

export function ownScroll(this s: Scene2D, i: int32): Vec2 {
	if (s.kinds[i] !== DrawKind.Mask || s.payloads[i] == NO_PAYLOAD) { return vec2(0.0, 0.0); }
	const sc: Scroll2D = s.scrolls[s.payloads[i]];
	return vec2(sc.x, sc.y);
}

function scrolledLocal(s: Scene2D, i: int32): Transform2D {
	const by: Vec2 = s.ownScroll(i);
	if (by.x == 0.0 && by.y == 0.0) { return s.localMatrices[i]; }
	return s.localMatrices[i] * trs2d(-by.x, -by.y, 0.0, 1.0, 1.0);
}

function absoluteMatrix(s: Scene2D, i: int32): Transform2D {
	let m: Transform2D = scrolledLocal(s, i);
	let top: int32 = i;
	while (s.parents[top] != NO_NODE_2D) {
		top = s.parents[top];
		m = scrolledLocal(s, top) * m;
	}
	if (top != s.root) { return m; }
	const v: View2D = s.view;
	const view: Transform2D = { ...v.viewMat, tx: v.viewShift.x, ty: v.viewShift.y };
	return view * m;
}

export function localToGlobal(this n: NodeRef, p: Vec2): Vec2 {
	return p * absoluteMatrix(n.scene, n.liveRow("localToGlobal"));
}

export function globalToLocal(this n: NodeRef, p: Vec2): Vec2 {
	return p * inverse2d(absoluteMatrix(n.scene, n.liveRow("globalToLocal")));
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
