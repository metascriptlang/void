import { getGlyphBox, i16At, u16At, u32At } from "../../trueType";
import { asInt32, hasTag, truncInt } from "../../trueType/fontInfo";
import { FaceHeights, GlyphFace, faceAt } from "../state";
import { needSlots } from "../spans";
import {
	advanceUnits,
	faceVMetrics,
	findGlyph,
	lineUnits,
	validFace,
	void2dGlyphScale,
} from "./lookup";

when (js || (c && (macos || ios || emcc))) {
	import { platformUnitsBox } from "../platform";
}

struct TableSlice {
	offset: int64;
	length: int32;
}

function findTableSlice(face: GlyphFace, tag: string): TableSlice {
	when (emcc || js) {
		if (face.browser) {
			return { offset: -1, length: 0 };
		}
	}
	const data = face.info.data;
	const font: int64 = face.info.fontstart as int64;
	const tables = data.u16At(font + 4);
	for (let table: int32 = 0; table < tables; table++) {
		const record: int64 = font + 12 + 16 * (table as int64);
		if (!data.hasTag(record, tag)) {
			continue;
		}
		return {
			offset: data.u32At(record + 8),
			length: asInt32(data.u32At(record + 12)),
		};
	}
	return { offset: -1, length: 0 };
}

struct Ink {
	present: boolean;
	x0: int32;
	y0: int32;
	x1: int32;
	y1: int32;
}

function glyphInk(face: GlyphFace, glyph: int32): Ink {
	when (js || (c && (macos || ios || emcc))) {
		const platform = face.platform;
		if (platform != null) {
			const box = platformUnitsBox(platform, glyph);
			return {
				present: box[2] > box[0] && box[3] > box[1],
				x0: truncInt(Math.floor(box[0] as float64)),
				y0: truncInt(Math.floor(box[1] as float64)),
				x1: truncInt(Math.ceil(box[2] as float64)),
				y1: truncInt(Math.ceil(box[3] as float64)),
			};
		}
	}
	const box = getGlyphBox(face.info, glyph);
	if (box == null) {
		return { present: false, x0: 0, y0: 0, x1: 0, y1: 0 };
	}
	return { present: true, x0: box.x0, y0: box.y0, x1: box.x1, y1: box.y1 };
}

function glyphHeight(face: GlyphFace, codepoint: int32): float32 {
	const glyph = findGlyph(face, codepoint);
	if (glyph == 0) {
		return 0.0;
	}
	const ink = glyphInk(face, glyph);
	if (!ink.present) {
		return 0.0;
	}
	return (ink.y1 - ink.y0) as float32;
}

struct AsciiExtent {
	height: float32;
	cellWidth: float32;
}

function asciiExtent(face: GlyphFace): AsciiExtent {
	let top: int32 = 0;
	let bottom: int32 = 0;
	let widest: int32 = 0;
	for (let codepoint: int32 = 32; codepoint < 127; codepoint++) {
		const glyph = findGlyph(face, codepoint);
		if (glyph == 0) {
			continue;
		}
		const advance = advanceUnits(face, glyph);
		if (advance > widest) {
			widest = advance;
		}
		const ink = glyphInk(face, glyph);
		if (ink.present) {
			if (ink.y1 > top) {
				top = ink.y1;
			}
			if (ink.y0 < bottom) {
				bottom = ink.y0;
			}
		}
	}
	return { height: (top - bottom) as float32, cellWidth: widest as float32 };
}

function ideographWidth(face: GlyphFace): float32 {
	const glyph = findGlyph(face, 0x6C34);
	if (glyph == 0) {
		return 0.0;
	}
	const advance = advanceUnits(face, glyph);
	const ink = glyphInk(face, glyph);
	if (ink.present && ink.x1 - ink.x0 > advance) {
		return 0.0;
	}
	return advance as float32;
}

function measureHeights(face: GlyphFace): FaceHeights {
	const vertical = faceVMetrics(face);
	const ascent = vertical.ascent;
	const os2 = findTableSlice(face, "OS/2");
	const data = face.info.data;
	let ex: float32 = 0.0;
	let cap: float32 = 0.0;
	if (os2.offset >= 0 && data.u16At(os2.offset) >= 2 && os2.length >= 90) {
		ex = data.i16At(os2.offset + 86) as float32;
		cap = data.i16At(os2.offset + 88) as float32;
	} else {
		ex = glyphHeight(face, 120);
		cap = glyphHeight(face, 72);
	}
	const ic = ideographWidth(face);
	const capEstimate: float32 = cap > 0.0 ? cap : 0.75 * (ascent as float32);
	const exEstimate: float32 = ex > 0.0 ? ex : 0.75 * capEstimate;
	const extent = asciiExtent(face);
	let asciiHeight: float32 = extent.height;
	if (asciiHeight <= 0.0) {
		asciiHeight = 1.5 * capEstimate;
	}
	const twoCells: float32 = 2.0 * extent.cellWidth;
	const icEstimate: float32 =
		ic > 0.0 ? ic : asciiHeight < twoCells ? asciiHeight : twoCells;
	return {
		cap: cap,
		ex: ex,
		ic: ic,
		capEstimate: capEstimate,
		exEstimate: exEstimate,
		icEstimate: icEstimate,
		lineHeight: vertical.lineUnits() as float32,
	};
}

function measureFace(face: GlyphFace): void {
	if (face.measured) {
		return;
	}
	face.heights = measureHeights(face);
	const post = findTableSlice(face, "post");
	const os2 = findTableSlice(face, "OS/2");
	const data = face.info.data;
	const hasPost = post.offset >= 0 && post.length >= 12;
	const hasOs2 = os2.offset >= 0 && os2.length >= 30;
	const exHeight: float32 = face.heights.exEstimate;
	const underlinePosition = hasPost ? data.i16At(post.offset + 8) : 0;
	const underlineSize = hasPost ? data.i16At(post.offset + 10) : 0;
	face.underlineThickness =
		underlineSize > 0 ? (underlineSize as float32) : 0.15 * exHeight;
	face.underlineTop =
		hasPost && (underlineSize != 0 || underlinePosition != 0)
			? (underlinePosition as float32)
			: -face.underlineThickness;
	const strikeSize = hasOs2 ? data.i16At(os2.offset + 26) : 0;
	const strikePosition = hasOs2 ? data.i16At(os2.offset + 28) : 0;
	face.strikeThickness =
		strikeSize > 0 ? (strikeSize as float32) : face.underlineThickness;
	face.strikeTop =
		hasOs2 && (strikeSize != 0 || strikePosition != 0)
			? (strikePosition as float32)
			: (exHeight + face.strikeThickness) * 0.5;
	face.measured = true;
}

export function void2dGlyphFaceHeights(face: int32, out: Span<float32>): void {
	needSlots("void2dGlyphFaceHeights", out.length as int64, 7);
	for (let i: int32 = 0; i < 7; i++) {
		out[i] = 0.0;
	}
	if (!validFace(face)) {
		return;
	}
	const f = faceAt(face);
	measureFace(f);
	const heights = f.heights;
	const perEm = void2dGlyphScale(face, 1.0);
	out[0] = (heights.ic > 0.0 ? heights.ic : 0.0) * perEm;
	out[1] = (heights.ex > 0.0 ? heights.ex : 0.0) * perEm;
	out[2] = (heights.cap > 0.0 ? heights.cap : 0.0) * perEm;
	out[3] = heights.icEstimate * perEm;
	out[4] = heights.exEstimate * perEm;
	out[5] = heights.capEstimate * perEm;
	out[6] = heights.lineHeight * perEm;
}

export function void2dGlyphDecoration(
	face: int32,
	sizePx: float32,
	out: Span<float32>,
): void {
	needSlots("void2dGlyphDecoration", out.length as int64, 4);
	out[0] = 0.0;
	out[1] = 0.0;
	out[2] = 0.0;
	out[3] = 0.0;
	if (!validFace(face)) {
		return;
	}
	const f = faceAt(face);
	measureFace(f);
	const scale = void2dGlyphScale(face, sizePx);
	out[0] = -f.underlineTop * scale;
	out[1] = f.underlineThickness * scale;
	out[2] = -f.strikeTop * scale;
	out[3] = f.strikeThickness * scale;
}
