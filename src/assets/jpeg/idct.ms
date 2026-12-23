// The integer inverse cosine transform of a block. What stb_image leaves to an int's wrap-around,
// on corrupt coefficients, is done in uint32 so a hostile file cannot stop the program.

import { JpegDecoder } from "./decoder";

// Arithmetic shift right of a wrapped int.
function sar(x: uint32, n: int32): uint32 {
	return (x >> (n as uint32)) | (((x >> 31) * 0xFFFFFFFF) << ((32 - n) as uint32));
}

// take a -128..127 value and clamp it to 0..255; x is an int in two's complement.
function clamp(x: uint32): int32 {
	if (x > 255) { return (x >> 31) != 0 ? 0 : 255; }
	return x as int32;
}

// derived from jidctint -- DCT_ISLOW. Fills r with x0 x1 x2 x3 t0 t1 t2 t3.
function idct1d(
	r: uint32[], s0: uint32, s1: uint32, s2: uint32, s3: uint32, s4: uint32, s5: uint32,
	s6: uint32, s7: uint32,
): void {
	let p2 = s2;
	let p3 = s6;
	let p1 = (p2 + p3) * 2217;
	let t2 = p1 - p3 * 7567;
	let t3 = p1 + p2 * 3135;
	p2 = s0;
	p3 = s4;
	let t0 = (p2 + p3) * 4096;
	let t1 = (p2 - p3) * 4096;
	r[0] = t0 + t3;
	r[3] = t0 - t3;
	r[1] = t1 + t2;
	r[2] = t1 - t2;
	t0 = s7;
	t1 = s5;
	t2 = s3;
	t3 = s1;
	p3 = t0 + t2;
	let p4 = t1 + t3;
	p1 = t0 + t3;
	p2 = t1 + t2;
	const p5 = (p3 + p4) * 4816;
	t0 = t0 * 1223;
	t1 = t1 * 8410;
	t2 = t2 * 12586;
	t3 = t3 * 6149;
	p1 = p5 - p1 * 3685;
	p2 = p5 - p2 * 10497;
	p3 = 0 - p3 * 8034;
	p4 = 0 - p4 * 1597;
	t3 += p1 + p4;
	t2 += p2 + p3;
	t1 += p2 + p4;
	t0 += p1 + p3;
	r[4] = t0;
	r[5] = t1;
	r[6] = t2;
	r[7] = t3;
}

export function idctBlock(
	this j: JpegDecoder, out: uint8[], outOff: int32, outStride: int32, data: int32[], dataOff: int32,
): void {
	const val = j.idctVal;
	const r = j.idctOut;
	for (let i: int32 = 0; i < 8; i++) {
		const d = dataOff + i;
		if (data[d + 8] == 0 && data[d + 16] == 0 && data[d + 24] == 0 && data[d + 32] == 0
			&& data[d + 40] == 0 && data[d + 48] == 0 && data[d + 56] == 0) {
			const dcterm = (data[d] * 4) as uint32;
			for (let n: int32 = 0; n < 64; n += 8) { val[i + n] = dcterm; }
		} else {
			idct1d(
				r, data[d] as uint32, data[d + 8] as uint32, data[d + 16] as uint32,
				data[d + 24] as uint32, data[d + 32] as uint32, data[d + 40] as uint32,
				data[d + 48] as uint32, data[d + 56] as uint32,
			);
			const x0 = r[0] + 512;
			const x1 = r[1] + 512;
			const x2 = r[2] + 512;
			const x3 = r[3] + 512;
			val[i] = sar(x0 + r[7], 10);
			val[i + 56] = sar(x0 - r[7], 10);
			val[i + 8] = sar(x1 + r[6], 10);
			val[i + 48] = sar(x1 - r[6], 10);
			val[i + 16] = sar(x2 + r[5], 10);
			val[i + 40] = sar(x2 - r[5], 10);
			val[i + 24] = sar(x3 + r[4], 10);
			val[i + 32] = sar(x3 - r[4], 10);
		}
	}

	for (let i: int32 = 0; i < 8; i++) {
		const v = i * 8;
		const o = outOff + i * outStride;
		idct1d(r, val[v], val[v + 1], val[v + 2], val[v + 3], val[v + 4], val[v + 5], val[v + 6], val[v + 7]);
		const bias: uint32 = 65536 + (128 << 17);
		const x0 = r[0] + bias;
		const x1 = r[1] + bias;
		const x2 = r[2] + bias;
		const x3 = r[3] + bias;
		out[o] = clamp(sar(x0 + r[7], 17)) as uint8;
		out[o + 7] = clamp(sar(x0 - r[7], 17)) as uint8;
		out[o + 1] = clamp(sar(x1 + r[6], 17)) as uint8;
		out[o + 6] = clamp(sar(x1 - r[6], 17)) as uint8;
		out[o + 2] = clamp(sar(x2 + r[5], 17)) as uint8;
		out[o + 5] = clamp(sar(x2 - r[5], 17)) as uint8;
		out[o + 3] = clamp(sar(x3 + r[4], 17)) as uint8;
		out[o + 4] = clamp(sar(x3 - r[4], 17)) as uint8;
	}
}
