import { GlyphBox } from "../../trueType";
import { truncInt } from "../../trueType/fontInfo";
import { spriteCanvasInk } from "../../spriteGlyph";
import { faceAt, fixed, state } from "../state";
import { needSlots } from "../spans";
import { void2dGlyphDecoration } from "./heights";
import {
	faceVMetrics,
	lineUnits,
	spriteAsciiUnits,
	validFace,
	void2dGlyphScale,
} from "./lookup";

struct Cell {
	width: int32;
	height: int32;
	baseline: int32;
	line: int32;
}

let heldFace: int32 = -1;
let heldSize: float32 = 0.0;
let heldCell: Cell | null = null;

function measureCell(face: int32, sizePx: float32): Cell | null {
	const f = faceAt(face);
	const scale = void2dGlyphScale(face, sizePx);
	const vertical = faceVMetrics(f);
	const faceHeight: float64 =
		(vertical.lineUnits() as float64) * (scale as float64);
	const faceWidth: float64 =
		(spriteAsciiUnits(f) as float64) * (scale as float64);
	if (!(faceHeight > 0.0) || !(faceWidth > 0.0)) {
		return null;
	}
	const cellHeight: float64 = Math.floor(faceHeight + 0.5);
	const halfGap: float64 =
		((vertical.lineGap as float64) * (scale as float64)) / 2.0;
	const faceBaseline: float64 =
		halfGap + ((-vertical.descent) as float64) * (scale as float64);
	const cellBaseline: float64 = Math.floor(
		faceBaseline - (cellHeight - faceHeight) / 2.0 + 0.5,
	);
	let decoration: Vec<float32> = [0.0, 0.0, 0.0, 0.0];
	void2dGlyphDecoration(face, sizePx, decoration);
	const thickness: float64 = Math.ceil(decoration[1] as float64);
	return {
		width: Math.max(truncInt(Math.floor(faceWidth + 0.5)), 1),
		height: Math.max(truncInt(cellHeight), 1),
		baseline: truncInt(cellHeight) - truncInt(cellBaseline),
		line: thickness > 1.0 ? truncInt(thickness) : 1,
	};
}

function cellOf(face: int32, sizePx: float32): Cell | null {
	if (face != heldFace || sizePx != heldSize) {
		heldCell = measureCell(face, sizePx);
		heldFace = face;
		heldSize = sizePx;
	}
	return heldCell;
}

export function void2dGlyphFaceIsSprite(face: int32): int32 {
	return validFace(face) && state.faces[face].sprite ? 1 : 0;
}

export function void2dGlyphSpriteCell(
	face: int32,
	sizePx: float32,
	out: Span<int32>,
): void {
	needSlots("void2dGlyphSpriteCell", out.length as int64, 4);
	out[0 .. 4].fill(0);
	if (void2dGlyphFaceIsSprite(face) == 0 || !(sizePx > 0.0)) {
		return;
	}
	const cell = cellOf(face, sizePx);
	if (cell == null) {
		return;
	}
	out[0] = cell.width;
	out[1] = cell.height;
	out[2] = cell.baseline;
	out[3] = cell.line;
}

export struct SpriteRows {
	box: GlyphBox;
	pixels: uint8[];
	origin: int32;
	stride: int32;
}

export function spriteInk(
	face: int32,
	glyph: int32,
	sizePx: float32,
): SpriteRows | null {
	const cell = cellOf(face, sizePx);
	if (cell == null) {
		console.error(
			`void2d: sprite face ${face} has no cell at ${fixed(sizePx, 2)} px, ` +
				`its glyph is not drawn`,
		);
		return null;
	}
	const ink = spriteCanvasInk(glyph, cell.width, cell.height, cell.line);
	if (!ink.ok) {
		console.error(
			`void2d: sprite glyph ${glyph} at ${fixed(sizePx, 2)} px ` +
				`(cell ${cell.width}x${cell.height}, line ${cell.line}) ` +
				`is refused with ${ink.error.toString()}, it is not drawn`,
		);
		return null;
	}
	return {
		box: {
			x0: ink.value.left,
			y0: ink.value.top - cell.baseline,
			x1: ink.value.right,
			y1: ink.value.bottom - cell.baseline,
		},
		pixels: ink.value.pixels,
		origin: ink.value.origin,
		stride: ink.value.stride,
	};
}
