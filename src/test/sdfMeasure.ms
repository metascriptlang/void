import { glyphIndex, loadFace, pageTexel } from "../void2d/face";
import { GlyphAtlas, GlyphPageHandle, GlyphTile, pageHandle } from "../void2d/glyphAtlas";
import { SDF_EM, sampleField, sdfCoverage } from "../void2d/textSdf";

export const BASE_PX: float32 = 16.0;
const SUPERSAMPLE: int32 = 4;
const PI: float32 = 3.14159265;

export struct Measure {
	mae: float32;
	p99: float32;
	ink: float32;
	pixels: int32;
}

export struct Subject {
	face: int32;
	glyph: int32;
}

// A glyph's texels, one byte each, placed from its origin.
export struct GlyphTexels {
	left: int32;
	top: int32;
	width: int32;
	height: int32;
	bytes: Vec<uint8>;
}

let subjects: Vec<Subject> = new Array(0);

function pickSubjects(): Vec<Subject> {
	if ((subjects.length as int32) == 0) {
		const latin = try loadFace("assets/font.ttf") catch -1;
		const cjk = try loadFace("tests/fonts/NotoSansSC-subset.ttf") catch -1;
		for (const c of [65, 87, 103, 64, 56, 82, 97, 101, 115, 107, 77, 81, 106, 90, 116, 66]) {
			subjects.push({ face: latin, glyph: glyphIndex(latin, c as int32) });
		}
		let found: int32 = 0;
		for (let cp = 0x4e00; cp < 0xa000 && found < 4; cp = cp + 97) {
			const glyph: int32 = glyphIndex(cjk, cp);
			if (glyph != 0) {
				subjects.push({ face: cjk, glyph: glyph });
				found = found + 1;
			}
		}
	}
	return subjects;
}

export function pageBytes(
	page: GlyphPageHandle, x: int32, y: int32, width: int32, height: int32,
): Vec<uint8> {
	let bytes: Vec<uint8> = new Array(0);
	for (let row = 0; row < height; row++) {
		for (let col = 0; col < width; col++) {
			bytes.push(pageTexel(page, x + col, y + row) as uint8);
		}
	}
	return bytes;
}

export function tileTexels(atlas: GlyphAtlas, t: GlyphTile): GlyphTexels {
	return {
		left: t.left, top: t.top, width: t.width, height: t.height,
		bytes: t.width == 0 ? [] : pageBytes(atlas.pageHandle(t.page), t.x, t.y, t.width, t.height),
	};
}

// How far each subject's field, sampled at `zoom` and turned by `degrees`, reads from its coverage
// rasterized at that size, four times finer when turned.
export function measureFields(
	zoom: float32, degrees: float32, fieldOf: (subject: Subject) => GlyphTexels,
	coverageOf: (subject: Subject, sizePx: float32) => GlyphTexels,
): Measure {
	const s: float32 = BASE_PX * zoom;
	const theta: float32 = degrees * PI / (180.0 as float32);
	const cs: float32 = Math.cos(theta) as float32;
	const sn: float32 = Math.sin(theta) as float32;
	const perPixel: float32 = SDF_EM / s;
	const exact: boolean = degrees == 0.0;
	const n: int32 = exact ? 1 : SUPERSAMPLE;
	const fine: float32 = n as float32;
	let histogram: Vec<int32> = new Array(256);
	for (let b = 0; b < 256; b++) { histogram[b] = 0; }
	let sumError: float32 = 0.0;
	let counted: int32 = 0;
	let sdfInk: float32 = 0.0;
	let refInk: float32 = 0.0;
	for (const subject of pickSubjects()) {
		const t = fieldOf(subject);
		if (t.width == 0) { continue; }
		const cover = coverageOf(subject, s * fine);
		const toDevice: float32 = s / SDF_EM;
		const gx0: float32 = (t.left as float32) * toDevice;
		const gx1: float32 = ((t.left + t.width) as float32) * toDevice;
		const gy0: float32 = (t.top as float32) * toDevice;
		const gy1: float32 = ((t.top + t.height) as float32) * toDevice;
		let minX: float32 = 1.0e9;
		let maxX: float32 = -1.0e9;
		let minY: float32 = 1.0e9;
		let maxY: float32 = -1.0e9;
		for (const gx of [gx0, gx1]) {
			for (const gy of [gy0, gy1]) {
				const dx: float32 = (cs * gx - sn * gy) as float32;
				const dy: float32 = (sn * gx + cs * gy) as float32;
				if (dx < minX) { minX = dx; }
				if (dx > maxX) { maxX = dx; }
				if (dy < minY) { minY = dy; }
				if (dy > maxY) { maxY = dy; }
			}
		}
		const i0: int32 = (Math.floor(minX) as int32) - 1;
		const i1: int32 = (Math.ceil(maxX) as int32) + 1;
		const j0: int32 = (Math.floor(minY) as int32) - 1;
		const j1: int32 = (Math.ceil(maxY) as int32) + 1;
		for (let j = j0; j < j1; j++) {
			for (let i = i0; i < i1; i++) {
				const cx: float32 = (i as float32) + 0.5;
				const cy: float32 = (j as float32) + 0.5;
				const u: float32 = ((cs * cx + sn * cy) as float32) * perPixel;
				const v: float32 = ((cs * cy - sn * cx) as float32) * perPixel;
				const field: float32 = sampleField(t.bytes, t.width, t.width, t.height,
					u - (t.left as float32), v - (t.top as float32));
				const got: float32 = sdfCoverage(field, perPixel);
				const step: float32 = 1.0 / fine;
				let total: float32 = 0.0;
				for (let b = 0; b < n; b++) {
					for (let a = 0; a < n; a++) {
						const sx: float32 = (i as float32) + ((a as float32) + 0.5) * step;
						const sy: float32 = (j as float32) + ((b as float32) + 0.5) * step;
						const hx: float32 = ((cs * sx + sn * sy) as float32) * fine;
						const hy: float32 = ((cs * sy - sn * sx) as float32) * fine;
						const col: int32 = (Math.floor(hx) as int32) - cover.left;
						const row: int32 = (Math.floor(hy) as int32) - cover.top;
						if (col >= 0 && row >= 0 && col < cover.width && row < cover.height) {
							const texel = cover.bytes[row * cover.width + col];
							total = total + (texel as float32) / 255.0;
						}
					}
				}
				const want: float32 = total * step * step;
				sdfInk = sdfInk + got;
				refInk = refInk + want;
				if (got == 0.0 && want == 0.0) { continue; }
				let error: float32 = got - want;
				if (error < 0.0) { error = -error; }
				sumError = sumError + error;
				counted = counted + 1;
				const bin: int32 = Math.floor(error * 255.0 + 0.5) as int32;
				histogram[bin] = histogram[bin] + 1;
			}
		}
	}
	let seen: int32 = 0;
	let p99: float32 = 1.0;
	for (let b = 0; b < 256; b++) {
		seen = seen + histogram[b];
		if ((seen as float32) >= (counted as float32) * 0.99) {
			p99 = (b as float32) / 255.0;
			break;
		}
	}
	return {
		mae: sumError / (counted as float32),
		p99: p99,
		ink: sdfInk / refInk,
		pixels: counted,
	};
}
