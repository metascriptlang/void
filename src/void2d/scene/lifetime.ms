import { Scene2D, View2D, NodeRef, DrawKind, NO_NODE_2D } from "../node";
import { closeContextTargets } from "../render/targetPool";
import { DrawContext2D, NO_REPAINT, retireContext } from "../displayList";
import { void2dReleaseList } from "../batcher";
import { stop } from "../stop";
import { Color, ScaleMode, Vec2, camera, emptyBounds, identity2d, vec2 } from "../types";

export function create(this typeof View2D, primary: boolean): View2D {
	const context: DrawContext2D = DrawContext2D.create();
	return {
		context: context, spareContext: DrawContext2D.twin(context.id),
		viewMat: identity2d(), viewShift: vec2(0.0, 0.0), viewFold: 1.0,
		culledShift: vec2(0.0, 0.0), viewInit: false, primary: primary,
		cam: camera(), scaleMode: ScaleMode.Resize, designW: 0.0, designH: 0.0,
		layers: [], viewX: 0.0, viewY: 0.0, viewW: 1.0, viewH: 1.0, clipViewport: true,
		viewport: emptyBounds(), ownWorlds: false, worlds: [], moved: [], culls: [],
	};
}

export function create(this typeof Scene2D, clear: Color): Scene2D {
	const s: Scene2D = {
		closed: false,
		generations: [], free: [], retired: 0, kinds: [], payloads: [], changed: [], dirty: [],
		waiting: [], structureChanged: true, frameOwed: true, maskSources: [], locals: [],
		paints: [], contents: [], filters: [], projections: [], orders: [],
		layouts: [], parents: [], children: [], order: [], orderEnd: [], slots: [],
		orderBuilds: 0, localMatrices: [], worlds: [], bounds: [], alphas: [], depths: [],
		moved: [],
		maskEnds: [], maskKinds: [], lanes: [], laneMarks: [], repaint: [], queued: [],
		propagated: [], dirtySlots: [], propagationVisits: 0, patchSerial: 0,
		retry: [], scanNeeded: false,
		patches: 0, splices: 0, repainted: NO_REPAINT, reused: 0,
		anims: [], freeAnims: [], colorMatrices: [], freeColorMatrices: [],
		shaderUses: [], shaderBlocks: [], freeShaderRows: [],
		meshes: [], freeMeshes: [], tileGroups: [], tileCells: [],
		tileEdits: [], freeTileGroups: [], retile: [], retiled: 0, scrolls: [], freeScrolls: [],
		hitShapes: new Map<int32, Vec2[]>(),
		stack: [], root: NO_NODE_2D, view: View2D.create(true), views: [],
		clear: clear, cam: camera(), scaleMode: ScaleMode.Resize, designW: 0.0, designH: 0.0,
		defaultSmooth: true, skipsHidden: false, culls: [],
	};
	s.root = s.newRow(DrawKind.Group, NO_NODE_2D);
	return s;
}

export function add(this s: Scene2D, c: NodeRef): NodeRef {
	s.requireOpen("add");
	return s.refOf(s.root).addChild(c);
}

export function close(this s: Scene2D): void {
	s.requireOpen("close");
	retireView(s.view);
	for (const v of s.views) { retireView(v); }
	s.closeRows();
}

function retireView(v: View2D): void {
	const id: int32 = v.context.id;
	closeContextTargets(id);
	void2dReleaseList(id);
	retireContext(id);
}

export function releaseGpu(this s: Scene2D): void {
	s.requireOpen("releaseGpu");
	releaseViewGpu(s.view);
	for (const v of s.views) { releaseViewGpu(v); }
}

function releaseViewGpu(v: View2D): void {
	const l: DrawContext2D = v.context;
	if (l.prepared) { stop(`releaseGpu Scene2D context ${l.id} between prepare and drawScreen`); }
	closeContextTargets(l.id);
	void2dReleaseList(l.id);
	l.painted = false;
}

export function isClosed(this s: Scene2D): boolean { return s.closed; }
