import { WHITE_SOURCE } from "../types";
import { PICTURE_SETTLED_FRAMES, releasePictureMask } from "../pictureMask";
import { DrawKind, Changed, GraphicsMesh } from "./records";
import { Scene2D } from "./store";
import { NodeRef, refOf, liveRow, markChanged } from "./nodeRef";
import { newRow } from "./rows";
import { reshape } from "./tiles";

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
