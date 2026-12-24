import { Tile } from "../types";
import { NO_BOX_STYLE, releaseBoxStyle } from "../boxStyle";
import { NO_LABEL_TEXT, releaseLabelText } from "../labelText";
import { releaseIconPlacement } from "../icon";
import { NO_IMAGE_STYLE, releaseImageStyle } from "../imageStyle";
import { DrawKind, NO_COLOR_MATRIX_ROW, NO_SHADER_ROW } from "./records";
import { NO_NODE_2D, NO_PAYLOAD, Scene2D } from "./store";
import { NodeRef, liveRow } from "./nodeRef";
import { defaultPaint, noLayout } from "./rows";
import { dropPictureMask } from "./graphics";
import { releaseLayout } from "./layout";
import { detach } from "./tree";

const LAST_GENERATION: int32 = 2147483647;
const NO_FRAMES: Tile[] = [];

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
