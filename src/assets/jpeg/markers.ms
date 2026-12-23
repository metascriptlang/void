import { atEof, get16be, get8, mad2Valid, mad3Valid, skip, zeros32, zeros8 } from "../stbCommon";
import { DEZIGZAG, FAST_SIZE, JpegDecoder, MARKER_NONE } from "./decoder";
import { buildFastAc, buildHuffman, reason } from "./entropy";
import { isRestart, jpegFinish, parseEntropyCodedData } from "./scan";

export enum Scan {
	Load,
	Type,
	Header,
}

function getMarker(this j: JpegDecoder): int32 {
	if (j.marker != MARKER_NONE) {
		const x = j.marker;
		j.marker = MARKER_NONE;
		return x;
	}
	let x = j.get8();
	if (x != 0xFF) { return MARKER_NONE; }
	while (x == 0xFF) { x = j.get8(); }
	return x;
}

function markerDri(this j: JpegDecoder): Result<void, string> {
	if (j.get16be() != 4) { return Result.err("bad DRI len"); }
	j.restartInterval = j.get16be();
	return Result.ok(null);
}

function markerDqt(this j: JpegDecoder): Result<void, string> {
	let l = j.get16be() - 2;
	while (l > 0) {
		const q = j.get8();
		const p = q >> 4;
		const sixteen = p != 0;
		const t = q & 15;
		if (p != 0 && p != 1) { return Result.err("bad DQT type"); }
		if (t > 3) { return Result.err("bad DQT table"); }
		for (let i: int32 = 0; i < 64; i++) {
			j.dequant[t * 64 + DEZIGZAG[i]] = (sixteen ? j.get16be() : j.get8()) & 0xFFFF;
		}
		l -= sixteen ? 129 : 65;
	}
	return l == 0 ? Result.ok(null) : Result.err("");
}

function markerDht(this j: JpegDecoder): Result<void, string> {
	let l = j.get16be() - 2;
	while (l > 0) {
		const sizes: int32[] = zeros32(16);
		let n: int32 = 0;
		const q = j.get8();
		const tc = q >> 4;
		const th = q & 15;
		if (tc > 1 || th > 3) { return Result.err("bad DHT header"); }
		for (let i: int32 = 0; i < 16; i++) {
			sizes[i] = j.get8();
			n += sizes[i];
		}
		if (n > 256) { return Result.err("bad DHT header"); }
		l -= 17;
		const h = tc == 0 ? j.huffDc[th] : j.huffAc[th];
		try h.buildHuffman(sizes);
		for (let i: int32 = 0; i < n; i++) { h.values[i] = j.get8() as uint8; }
		if (tc != 0) { buildFastAc(j.fastAc, th * FAST_SIZE, h); }
		l -= n;
	}
	return l == 0 ? Result.ok(null) : Result.err("");
}

function markerApp(this j: JpegDecoder, m: int32): Result<void, string> {
	if ((m >= 0xE0 && m <= 0xEF) || m == 0xFE) {
		let l = j.get16be();
		if (l < 2) { return Result.err(m == 0xFE ? "bad COM len" : "bad APP len"); }
		l -= 2;

		if (m == 0xE0 && l >= 5) {
			const tag: int32[] = [74, 70, 73, 70, 0];
			let ok = true;
			for (let i: int32 = 0; i < 5; i++) {
				if (j.get8() != tag[i]) { ok = false; }
			}
			l -= 5;
			if (ok) { j.jfif = true; }
		} else if (m == 0xEE && l >= 12) {
			const tag: int32[] = [65, 100, 111, 98, 101, 0];
			let ok = true;
			for (let i: int32 = 0; i < 6; i++) {
				if (j.get8() != tag[i]) { ok = false; }
			}
			l -= 6;
			if (ok) {
				j.get8();
				j.get16be();
				j.get16be();
				j.app14ColorTransform = j.get8();
				l -= 6;
			}
		}

		j.skip(l);
		return Result.ok(null);
	}
	return Result.err("unknown marker");
}

function processMarker(this j: JpegDecoder, m: int32): Result<void, string> {
	return match (m) {
		0xFF => Result.err("expected marker"),
		0xDD => j.markerDri(),
		0xDB => j.markerDqt(),
		0xC4 => j.markerDht(),
		_ => j.markerApp(m),
	};
}

// After we see SOS.
function processScanHeader(this j: JpegDecoder): Result<void, string> {
	const ls = j.get16be();
	j.scanN = j.get8();
	if (j.scanN < 1 || j.scanN > 4 || j.scanN > j.imgN) {
		return Result.err("bad SOS component count");
	}
	if (ls != 6 + 2 * j.scanN) { return Result.err("bad SOS len"); }
	for (let i: int32 = 0; i < j.scanN; i++) {
		const id = j.get8();
		const q = j.get8();
		let which: int32 = 0;
		while (which < j.imgN) {
			if (j.comps[which].id == id) { break; }
			which++;
		}
		if (which == j.imgN) { return Result.err(""); }
		j.comps[which].hd = q >> 4;
		if (j.comps[which].hd > 3) { return Result.err("bad DC huff"); }
		j.comps[which].ha = q & 15;
		if (j.comps[which].ha > 3) { return Result.err("bad AC huff"); }
		j.order[i] = which;
	}

	j.specStart = j.get8();
	j.specEnd = j.get8();
	const aa = j.get8();
	j.succHigh = aa >> 4;
	j.succLow = aa & 15;
	if (j.progressive) {
		if (j.specStart > 63 || j.specEnd > 63 || j.specStart > j.specEnd || j.succHigh > 13
			|| j.succLow > 13) {
			return Result.err("bad SOS");
		}
	} else {
		if (j.specStart != 0) { return Result.err("bad SOS"); }
		if (j.succHigh != 0 || j.succLow != 0) { return Result.err("bad SOS"); }
		j.specEnd = 63;
	}
	return Result.ok(null);
}

function processFrameHeader(this j: JpegDecoder, scan: Scan): Result<void, string> {
	let hMax: int32 = 1;
	let vMax: int32 = 1;
	const lf = j.get16be();
	if (lf < 11) { return Result.err("bad SOF len"); }
	const p = j.get8();
	if (p != 8) { return Result.err("only 8-bit"); }
	j.imgY = j.get16be();
	if (j.imgY == 0) { return Result.err("no header height"); }
	j.imgX = j.get16be();
	if (j.imgX == 0) { return Result.err("0 width"); }
	if (j.imgY > j.maxSide) { return Result.err("too large"); }
	if (j.imgX > j.maxSide) { return Result.err("too large"); }
	const c = j.get8();
	if (c != 3 && c != 1 && c != 4) { return Result.err("bad component count"); }
	j.imgN = c;

	if (lf != 8 + 3 * j.imgN) { return Result.err("bad SOF len"); }

	const rgbTag: int32[] = [82, 71, 66];
	j.rgb = 0;
	for (let i: int32 = 0; i < j.imgN; i++) {
		const comp = j.comps[i];
		comp.id = j.get8();
		if (j.imgN == 3 && comp.id == rgbTag[i]) { j.rgb++; }
		const q = j.get8();
		comp.h = q >> 4;
		if (comp.h == 0 || comp.h > 4) { return Result.err("bad H"); }
		comp.v = q & 15;
		if (comp.v == 0 || comp.v > 4) { return Result.err("bad V"); }
		comp.tq = j.get8();
		if (comp.tq > 3) { return Result.err("bad TQ"); }
	}

	if (scan != Scan.Load) { return Result.ok(null); }

	if (!mad3Valid(j.imgX, j.imgY, j.imgN, 0)) { return Result.err("too large"); }

	for (let i: int32 = 0; i < j.imgN; i++) {
		if (j.comps[i].h > hMax) { hMax = j.comps[i].h; }
		if (j.comps[i].v > vMax) { vMax = j.comps[i].v; }
	}

	for (let i: int32 = 0; i < j.imgN; i++) {
		if (hMax % j.comps[i].h != 0) { return Result.err("bad H"); }
		if (vMax % j.comps[i].v != 0) { return Result.err("bad V"); }
	}

	j.imgHMax = hMax;
	j.imgVMax = vMax;
	j.imgMcuW = hMax * 8;
	j.imgMcuH = vMax * 8;
	j.imgMcuX = (j.imgX + j.imgMcuW - 1) / j.imgMcuW;
	j.imgMcuY = (j.imgY + j.imgMcuH - 1) / j.imgMcuH;

	for (let i: int32 = 0; i < j.imgN; i++) {
		const comp = j.comps[i];
		comp.x = (j.imgX * comp.h + hMax - 1) / hMax;
		comp.y = (j.imgY * comp.v + vMax - 1) / vMax;
		comp.w2 = j.imgMcuX * comp.h * 8;
		comp.h2 = j.imgMcuY * comp.v * 8;
		if (!mad2Valid(comp.w2, comp.h2, 15)) { return Result.err("outofmem"); }
		comp.data = zeros8(comp.w2 * comp.h2);
		if (j.progressive) {
			comp.coeffW = comp.w2 / 8;
			comp.coeffH = comp.h2 / 8;
			if (!mad3Valid(comp.w2, comp.h2, 2, 15)) { return Result.err("outofmem"); }
			comp.coeff = zeros32(comp.w2 * comp.h2);
		}
	}
	return Result.ok(null);
}

export function decodeJpegHeader(this j: JpegDecoder, scan: Scan): Result<void, string> {
	j.jfif = false;
	j.app14ColorTransform = -1;
	j.marker = MARKER_NONE;
	let m = j.getMarker();
	if (m != 0xD8) { return Result.err("no SOI"); }
	if (scan == Scan.Type) { return Result.ok(null); }
	m = j.getMarker();
	while (!(m == 0xC0 || m == 0xC1 || m == 0xC2)) {
		try j.processMarker(m);
		m = j.getMarker();
		while (m == MARKER_NONE) {
			if (j.atEof()) { return Result.err("no SOF"); }
			m = j.getMarker();
		}
	}
	j.progressive = m == 0xC2;
	return j.processFrameHeader(scan);
}

function skipJunkAtEnd(this j: JpegDecoder): int32 {
	while (!j.atEof()) {
		let x = j.get8();
		while (x == 0xFF) {
			if (j.atEof()) { return MARKER_NONE; }
			x = j.get8();
			if (x != 0x00 && x != 0xFF) { return x; }
		}
	}
	return MARKER_NONE;
}

// Decode the image to YCbCr.
export function decodeJpegImage(this j: JpegDecoder): Result<void, string> {
	j.restartInterval = 0;
	try j.decodeJpegHeader(Scan.Load);
	let m = j.getMarker();
	while (m != 0xD9) {
		if (m == 0xDA) {
			try j.processScanHeader();
			const scanned = j.parseEntropyCodedData();
			if (!scanned.ok) { return Result.err(scanned.error.reason()); }
			if (j.marker == MARKER_NONE) { j.marker = j.skipJunkAtEnd(); }
			m = j.getMarker();
			if (isRestart(m)) { m = j.getMarker(); }
		} else if (m == 0xDC) {
			const ld = j.get16be();
			const nl = j.get16be();
			if (ld != 4) { return Result.err("bad DNL len"); }
			if (nl != j.imgY) { return Result.err("bad DNL height"); }
			m = j.getMarker();
		} else {
			if (!j.processMarker(m).ok) { return Result.ok(null); }
			m = j.getMarker();
		}
	}
	j.jpegFinish();
	return Result.ok(null);
}
