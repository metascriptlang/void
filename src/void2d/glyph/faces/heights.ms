import { GlyphBox, getGlyphBox, i16At, u16At, u32At } from "../../trueType";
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

function tableSlice(this face: GlyphFace, tag: string): TableSlice | null {
	when (emcc || js) {
		if (face.browser) {
			return null;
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
	return null;
}

function glyphInk(face: GlyphFace, glyph: int32): GlyphBox | null {
	when (js || (c && (macos || ios || emcc))) {
		const platform = face.platform;
		if (platform != null) {
			const box = platformUnitsBox(platform, glyph);
			if (!(box[2] > box[0]) || !(box[3] > box[1])) {
				return null;
			}
			return {
				x0: truncInt(Math.floor(box[0] as float64)),
				y0: truncInt(Math.floor(box[1] as float64)),
				x1: truncInt(Math.ceil(box[2] as float64)),
				y1: truncInt(Math.ceil(box[3] as float64)),
			};
		}
	}
	return getGlyphBox(face.info, glyph);
}

function glyphHeight(face: GlyphFace, codepoint: int32): float32 {
	const glyph = findGlyph(face, codepoint);
	if (glyph == 0) {
		return 0.0;
	}
	const ink = glyphInk(face, glyph);
	return ink == null ? 0.0 : ((ink.y1 - ink.y0) as float32);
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
		widest = Math.max(widest, advanceUnits(face, glyph));
		const ink = glyphInk(face, glyph);
		if (ink != null) {
			top = Math.max(top, ink.y1);
			bottom = Math.min(bottom, ink.y0);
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
	if (ink != null && ink.x1 - ink.x0 > advance) {
		return 0.0;
	}
	return advance as float32;
}

function measureHeights(face: GlyphFace): FaceHeights {
	const vertical = faceVMetrics(face);
	const ascent = vertical.ascent;
	const os2 = face.tableSlice("OS/2");
	const data = face.info.data;
	let ex: float32 = 0.0;
	let cap: float32 = 0.0;
	if (os2 != null && data.u16At(os2.offset) >= 2 && os2.length >= 90) {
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
		cap,
		ex,
		ic,
		capEstimate,
		exEstimate,
		icEstimate,
		lineHeight: vertical.lineUnits() as float32,
	};
}

struct Bar {
	top: float32;
	thickness: float32;
}

function underlineOf(face: GlyphFace): Bar {
	const estimate: float32 = 0.15 * face.heights.exEstimate;
	const post = face.tableSlice("post");
	if (post == null || post.length < 12) {
		return { top: -estimate, thickness: estimate };
	}
	const data = face.info.data;
	const position = data.i16At(post.offset + 8);
	const size = data.i16At(post.offset + 10);
	const thickness: float32 = size > 0 ? (size as float32) : estimate;
	return {
		top: size != 0 || position != 0 ? (position as float32) : -thickness,
		thickness,
	};
}

function strikeOf(face: GlyphFace, underline: Bar): Bar {
	const exHeight: float32 = face.heights.exEstimate;
	const os2 = face.tableSlice("OS/2");
	if (os2 == null || os2.length < 30) {
		return {
			top: (exHeight + underline.thickness) * 0.5,
			thickness: underline.thickness,
		};
	}
	const data = face.info.data;
	const size = data.i16At(os2.offset + 26);
	const position = data.i16At(os2.offset + 28);
	const thickness: float32 =
		size > 0 ? (size as float32) : underline.thickness;
	return {
		top:
			size != 0 || position != 0
				? (position as float32)
				: (exHeight + thickness) * 0.5,
		thickness,
	};
}

function measureFace(face: GlyphFace): void {
	if (face.measured) {
		return;
	}
	face.heights = measureHeights(face);
	const underline = underlineOf(face);
	const strike = strikeOf(face, underline);
	face.underlineTop = underline.top;
	face.underlineThickness = underline.thickness;
	face.strikeTop = strike.top;
	face.strikeThickness = strike.thickness;
	face.measured = true;
}

export function void2dGlyphFaceHeights(face: int32, out: Span<float32>): void {
	needSlots("void2dGlyphFaceHeights", out.length as int64, 7);
	out[0 .. 7].fill(0.0);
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
	out[0 .. 4].fill(0.0);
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
