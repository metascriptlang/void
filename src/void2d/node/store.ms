import { Vec2, Color, Transform2D, Bounds2D, FilterChain, Camera, ScaleMode } from "../types";
import { Homography2D } from "../homography";
import { Mat4 } from "../../math/math3d";
import { DrawContext2D, PaintIndex } from "../displayList";
import { stop } from "../stop";
import {
	DrawKind,
	Changed,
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
} from "./records";

export const NO_NODE_2D: int32 = -1;
export const NO_SLOT: int32 = -1;
export const NO_PAYLOAD: int32 = -1;

export struct NodeId2D {
	index: int32;
	generation: int32;
}

export enum Enclosure {
	Clip,
	Scope,
	Depth,
	Lanes,
}

export struct LaneFrame {
	row: int32;
	marks: int32;
	opened: PaintIndex;
	openSplit: boolean;
	targets: int32;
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
	depths: Vec<float32>;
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
	skipsHidden: boolean;
}

export function holdsView(this s: Scene2D, v: View2D): boolean {
	if (v === s.view) { return true; }
	for (const w of s.views) {
		if (w === v) { return true; }
	}
	return false;
}

export function requireOpen(this s: Scene2D, call: string): void {
	if (s.closed) { stop(`${call} on a closed scene`); }
}

export function nodeCount(this s: Scene2D): int32 {
	return (s.kinds.length as int32) - (s.free.length as int32) - s.retired;
}
