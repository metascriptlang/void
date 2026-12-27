import { WHITE_SOURCE } from "../types";
import { claimRow } from "../freeRows";
import { PICTURE_SETTLED_FRAMES, releasePictureMask } from "../pictureMask";
import { DrawKind, Changed, GraphicsMesh, notPlaced } from "./records";
import { Scene2D } from "./store";
import { NodeRef, refOf, liveRow, markChanged } from "./nodeRef";
import { newRow } from "./rows";
import { reshape } from "./tiles";
import { stop } from "../stop";

export function dropPictureMask(m: GraphicsMesh): void {
	if (m.maskTile >= 0) { releasePictureMask(m.maskTile); }
	m.maskTile = -1;
}

export function emptyMesh(m: GraphicsMesh): void {
	m.mesh = [];
	m.edges = [];
	m.indices = [];
	m.records = [];
	m.ramps = [];
	m.placed = notPlaced();
	dropPictureMask(m);
}

export function graphics(this s: Scene2D): NodeRef {
	const payload: int32 = claimRow(s.meshes, s.freeMeshes, {
		mesh: [], edges: [], indices: [], antialias: true, fringed: false, vertexCount: 0,
		records: [], ramps: [], source: WHITE_SOURCE, alphaPremultiplied: false, stale: true,
		picture: null, pictureWidth: 0.0, pictureHeight: 0.0, flatScale: 0.0,
		meshed: false, drawnFrame: -1, stillFrames: PICTURE_SETTLED_FRAMES, maskTile: -1,
		placed: notPlaced(),
	});
	return s.refOf(s.newRow(DrawKind.Graphics, payload));
}

export function clear(this n: NodeRef): NodeRef {
	const i: int32 = n.liveRow("clear");
	const s: Scene2D = n.scene;
	const kind: DrawKind = s.kinds[i];
	if (kind !== DrawKind.Graphics && kind !== DrawKind.TileGroup) {
		stop(`clear asked of a ${kind.toString()} node; only a Graphics or a TileGroup ` +
			"can be cleared");
	}
	const p: int32 = s.payloads[i];
	if (kind === DrawKind.TileGroup) {
		if ((s.tileCells[p].length as int32) == 0) { return n; }
		s.tileCells[p] = new Array(0);
		s.reshape(i);
		return n;
	}
	emptyMesh(s.meshes[p]);
	s.meshes[p].fringed = false;
	s.meshes[p].source = WHITE_SOURCE;
	s.meshes[p].alphaPremultiplied = false;
	s.meshes[p].stale = true;
	s.meshes[p].picture = null;
	s.markChanged(i, Changed.Content);
	return n;
}
