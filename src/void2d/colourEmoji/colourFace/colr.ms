import { colourFaceReason, clearReason, fail } from "./reason";
import { COLOUR_OK, ColourFace, reportedBefore } from "./face";
import { Rd, firstNotBelow, rd8, rd16, rd32, tableSpan } from "./reader";

export const COLOUR_MAX_LAYERS: int32 = 256;

const FOREGROUND: int32 = 0xFFFF;

export struct ColourLayer {
	glyph: int32;
	r: uint8;
	g: uint8;
	b: uint8;
	a: uint8;
}

export function openColr(face: ColourFace, bytes: uint8[]): int32 {
	if (!face.cpal.found) {
		return fail("COLR is present without CPAL");
	}
	const c = tableSpan(bytes, face.colr);
	const version = rd16(c, 0);
	const bases = rd16(c, 2);
	const basesAt = rd32(c, 4);
	const layersAt = rd32(c, 8);
	const layers = rd16(c, 12);
	if (c.bad) {
		return fail("COLR is shorter than its header");
	}
	if (version > 1) {
		return fail(`COLR version ${version} is not 0 or 1`);
	}
	if (bases == 0) {
		return version == 1
			? fail(
					"COLR v1 holds a paint graph and no v0 layers, which is all that is read",
				)
			: fail("COLR holds no base glyph records");
	}
	if (
		basesAt + 6 * (bases as int64) > c.n ||
		layersAt + 4 * (layers as int64) > c.n
	) {
		return fail("COLR records run past the table");
	}
	face.colrBases = basesAt;
	face.colrBaseCount = bases;
	face.colrLayers = layersAt;
	face.colrLayerCount = layers;
	return openCpal(face, bytes);
}

function openCpal(face: ColourFace, bytes: uint8[]): int32 {
	const p = tableSpan(bytes, face.cpal);
	const version = rd16(p, 0);
	const entries = rd16(p, 2);
	const palettes = rd16(p, 4);
	const records = rd16(p, 6);
	const recordsAt = rd32(p, 8);
	const first = rd16(p, 12);
	if (p.bad) {
		return fail("CPAL is shorter than its header");
	}
	if (version > 1) {
		return fail(`CPAL version ${version} is not 0 or 1`);
	}
	if (palettes == 0 || entries == 0) {
		return fail("CPAL holds no palette");
	}
	if (first + entries > records || recordsAt + 4 * (records as int64) > p.n) {
		return fail("CPAL palette 0 runs past its colour records");
	}
	face.paletteAt = recordsAt + 4 * (first as int64);
	face.paletteEntries = entries;
	return COLOUR_OK;
}

export function colourFaceHasLayers(face: ColourFace): boolean {
	return face.colr.found;
}

function baseRecord(face: ColourFace, c: Rd, glyph: int32): int64 | null {
	const base = firstNotBelow(c, face.colrBases, 6, face.colrBaseCount, glyph);
	if (base == face.colrBaseCount) {
		return null;
	}
	const record = face.colrBases + 6 * base;
	return rd16(c, record) == glyph ? record : null;
}

function paletteColour(
	face: ColourFace,
	palette: Rd,
	entry: int32,
	glyph: int32,
): ColourLayer {
	const at = face.paletteAt + 4 * (entry as int64);
	return {
		glyph,
		b: rd8(palette, at) as uint8,
		g: rd8(palette, at + 1) as uint8,
		r: rd8(palette, at + 2) as uint8,
		a: rd8(palette, at + 3) as uint8,
	};
}

function readLayers(
	face: ColourFace,
	bytes: uint8[],
	c: Rd,
	glyph: int32,
	first: int32,
	count: int32,
	out: ColourLayer[],
): int32 {
	const palette = tableSpan(bytes, face.cpal);
	for (let i: int32 = 0; i < count; i++) {
		const layer = face.colrLayers + 4 * ((first as int64) + (i as int64));
		const layerGlyph = rd16(c, layer);
		const entry = rd16(c, layer + 2);
		if (c.bad) {
			return fail("COLR is cut off inside its layer records");
		}
		if (layerGlyph >= face.numGlyphs) {
			return fail(
				`COLR glyph ${glyph} layer ${i} names glyph ${layerGlyph} of ${face.numGlyphs}`,
			);
		}
		if (entry == FOREGROUND) {
			return fail(
				`COLR glyph ${glyph} layer ${i} uses the foreground colour ` +
					`(palette index 0xFFFF), which a colour tile cannot hold`,
			);
		}
		if (entry >= face.paletteEntries) {
			return fail(
				`COLR glyph ${glyph} layer ${i} uses palette index ${entry} ` +
					`of ${face.paletteEntries}`,
			);
		}
		out[i] = paletteColour(face, palette, entry, layerGlyph);
		if (palette.bad) {
			return fail("CPAL is cut off inside palette 0");
		}
	}
	return count;
}

function layersOf(
	face: ColourFace,
	bytes: uint8[],
	glyph: int32,
	out: ColourLayer[],
	capacity: int32,
): int32 {
	clearReason();
	if (!face.colr.found || glyph < 0 || glyph >= 0x10000) {
		return 0;
	}
	const c = tableSpan(bytes, face.colr);
	const record = baseRecord(face, c, glyph);
	if (record == null) {
		return 0;
	}
	const first = rd16(c, record + 2);
	const count = rd16(c, record + 4);
	if (c.bad) {
		return fail("COLR is cut off inside its base glyph records");
	}
	if (count == 0) {
		return 0;
	}
	if (count > COLOUR_MAX_LAYERS || count > capacity) {
		return fail(
			`COLR glyph ${glyph} has ${count} layers, at most ${COLOUR_MAX_LAYERS} are read`,
		);
	}
	if (first + count > face.colrLayerCount) {
		return fail(`COLR glyph ${glyph} layers run past the layer records`);
	}
	return readLayers(face, bytes, c, glyph, first, count, out);
}

export function colourGlyphLayers(
	face: ColourFace,
	bytes: uint8[],
	glyph: int32,
	out: ColourLayer[],
	capacity: int32,
): int32 {
	const count = layersOf(face, bytes, glyph, out, capacity);
	if (count < 0 && !reportedBefore(face, glyph)) {
		console.error(`void2d: colour glyph ${glyph} refused: ${colourFaceReason()}`);
	}
	return count;
}

export function colourCompose(
	dst: uint32[],
	stride: int32,
	dw: int32,
	dh: int32,
	coverage: uint8[],
	coverageStride: int32,
	ox: int32,
	oy: int32,
	cw: int32,
	ch: int32,
	colour: ColourLayer,
): void {
	for (let y: int32 = 0; y < ch; y++) {
		for (let x: int32 = 0; x < cw; x++) {
			const tx = ox + x;
			const ty = oy + y;
			if (tx < 0 || ty < 0 || tx >= dw || ty >= dh) {
				continue;
			}
			const cov: uint32 = coverage[y * coverageStride + x] as uint32;
			if (cov == 0) {
				continue;
			}
			const sa: uint32 = (cov * (colour.a as uint32) + 127) / 255;
			const sr: uint32 = ((colour.r as uint32) * sa + 127) / 255;
			const sg: uint32 = ((colour.g as uint32) * sa + 127) / 255;
			const sb: uint32 = ((colour.b as uint32) * sa + 127) / 255;
			const at = ty * stride + tx;
			const old: uint32 = dst[at];
			const inv: uint32 = 255 - sa;
			const r: uint32 = sr + ((old & 255) * inv + 127) / 255;
			const g: uint32 = sg + (((old >> 8) & 255) * inv + 127) / 255;
			const b: uint32 = sb + (((old >> 16) & 255) * inv + 127) / 255;
			const a: uint32 = sa + (((old >> 24) & 255) * inv + 127) / 255;
			dst[at] = r | (g << 8) | (b << 16) | (a << 24);
		}
	}
}
