import { GlyphBox, getFontVMetrics } from "../../trueType";
import { truncInt } from "../../trueType/fontInfo";
import { spriteCanvasInk } from "../../spriteGlyph";
import { faceAt, fixed, state } from "../state";
import { needSlots } from "../spans";
import { void2dGlyphDecoration } from "./heights";
import { spriteAsciiUnits, validFace, void2dGlyphScale } from "./lookup";

function spriteCellCompute(
	face: int32,
	sizePx: float32,
	cell: int32[],
): boolean {
	const f = faceAt(face);
	const scale = void2dGlyphScale(face, sizePx);
	const vertical = getFontVMetrics(f.info);
	const faceHeight: float64 =
		((vertical.ascent - vertical.descent + vertical.lineGap) as float64) *
		(scale as float64);
	const faceWidth: float64 =
		(spriteAsciiUnits(f) as float64) * (scale as float64);
	if (!(faceHeight > 0.0) || !(faceWidth > 0.0)) {
		return false;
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
	cell[0] = truncInt(Math.floor(faceWidth + 0.5));
	cell[1] = truncInt(cellHeight);
	cell[2] = truncInt(cellHeight) - truncInt(cellBaseline);
	cell[3] = thickness > 1.0 ? truncInt(thickness) : 1;
	if (cell[0] < 1) {
		cell[0] = 1;
	}
	if (cell[1] < 1) {
		cell[1] = 1;
	}
	return true;
}

function spriteCell(face: int32, sizePx: float32, cell: int32[]): boolean {
	if (face != state.cellFace || sizePx != state.cellSize) {
		state.cellOk = spriteCellCompute(face, sizePx, state.cellValue);
		state.cellFace = face;
		state.cellSize = sizePx;
	}
	for (let k: int32 = 0; k < 4; k++) {
		cell[k] = state.cellValue[k];
	}
	return state.cellOk;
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
	out[0] = 0;
	out[1] = 0;
	out[2] = 0;
	out[3] = 0;
	if (void2dGlyphFaceIsSprite(face) == 0 || !(sizePx > 0.0)) {
		return;
	}
	const cell: int32[] = [0, 0, 0, 0];
	if (spriteCell(face, sizePx, cell)) {
		for (let k: int32 = 0; k < 4; k++) {
			out[k] = cell[k];
		}
	}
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
	const cell: int32[] = [0, 0, 0, 0];
	if (!spriteCell(face, sizePx, cell)) {
		console.error(
			`void2d: sprite face ${face} has no cell at ${fixed(sizePx, 2)} px, its glyph is not drawn`,
		);
		return null;
	}
	const ink = spriteCanvasInk(glyph, cell[0], cell[1], cell[3]);
	if (!ink.ok) {
		console.error(
			`void2d: sprite glyph ${glyph} at ${fixed(sizePx, 2)} px (cell ${cell[0]}x${cell[1]}, line ${cell[3]}) ` +
				`is refused with ${ink.error.toString()}, it is not drawn`,
		);
		return null;
	}
	return {
		box: {
			x0: ink.value.left,
			y0: ink.value.top - cell[2],
			x1: ink.value.right,
			y1: ink.value.bottom - cell[2],
		},
		pixels: ink.value.pixels,
		origin: ink.value.origin,
		stride: ink.value.stride,
	};
}
