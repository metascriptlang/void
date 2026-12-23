// Copyright 2010 Google Inc., under libwebp-COPYING.txt.

import { FrameDecoder } from "./decoder";
import { predict4x4, predictBlock } from "./predict";
import { BPS, U_OFF, V_OFF, Y_OFF, copySamples } from "./samples";
import { transformBlock, transformChroma } from "./transform";

export function startRow(this d: FrameDecoder, mbY: int32): void {
	const work = d.work;
	for (let y: int32 = 0; y < 16; y++) { work[Y_OFF + y * BPS - 1] = 129; }
	for (let y: int32 = 0; y < 8; y++) {
		work[U_OFF + y * BPS - 1] = 129;
		work[V_OFF + y * BPS - 1] = 129;
	}
	if (mbY > 0) {
		work[Y_OFF - BPS - 1] = 129;
		work[U_OFF - BPS - 1] = 129;
		work[V_OFF - BPS - 1] = 129;
	} else {
		for (let x: int32 = -1; x < 20; x++) { work[Y_OFF - BPS + x] = 127; }
		for (let x: int32 = -1; x < 8; x++) {
			work[U_OFF - BPS + x] = 127;
			work[V_OFF - BPS + x] = 127;
		}
	}
}

export function reconstruct(this d: FrameDecoder, mbX: int32, mbY: int32): void {
	const work = d.work;
	if (mbX > 0) {
		for (let y: int32 = -1; y < 16; y++) {
			copySamples(work, Y_OFF + y * BPS - 4, work, Y_OFF + y * BPS + 12, 4);
		}
		for (let y: int32 = -1; y < 8; y++) {
			copySamples(work, U_OFF + y * BPS - 4, work, U_OFF + y * BPS + 4, 4);
			copySamples(work, V_OFF + y * BPS - 4, work, V_OFF + y * BPS + 4, 4);
		}
	}
	if (mbY > 0) {
		copySamples(work, Y_OFF - BPS, d.topY, 16 * mbX, 16);
		copySamples(work, U_OFF - BPS, d.topU, 8 * mbX, 8);
		copySamples(work, V_OFF - BPS, d.topV, 8 * mbX, 8);
	}

	if (d.isI4x4[mbX]) {
		const topRight = Y_OFF - BPS + 16;
		if (mbY > 0) {
			if (mbX >= d.mbW - 1) {
				const edge = d.topY[16 * mbX + 15];
				for (let i: int32 = 0; i < 4; i++) { work[topRight + i] = edge; }
			} else {
				copySamples(work, topRight, d.topY, 16 * mbX + 16, 4);
			}
		}
		for (let y: int32 = 4; y < 16; y += 4) { copySamples(work, topRight + y * BPS, work, topRight, 4); }
		for (let n: int32 = 0; n < 16; n++) {
			const at = Y_OFF + (n & 3) * 4 + (n >> 2) * 4 * BPS;
			predict4x4(work, at, d.lumaModes[16 * mbX + n]);
			d.transformBlock((d.nonZeroY >> ((30 - 2 * n) as uint32)) & 3, 16 * n, at);
		}
	} else {
		predictBlock(work, Y_OFF, 16, d.lumaModes[16 * mbX], mbX > 0, mbY > 0);
		for (let n: int32 = 0; n < 16; n++) {
			const at = Y_OFF + (n & 3) * 4 + (n >> 2) * 4 * BPS;
			d.transformBlock((d.nonZeroY >> ((30 - 2 * n) as uint32)) & 3, 16 * n, at);
		}
	}
	predictBlock(work, U_OFF, 8, d.chromaMode[mbX], mbX > 0, mbY > 0);
	predictBlock(work, V_OFF, 8, d.chromaMode[mbX], mbX > 0, mbY > 0);
	d.transformChroma(d.nonZeroUv, 256, U_OFF);
	d.transformChroma(d.nonZeroUv >> 8, 320, V_OFF);

	copySamples(d.topY, 16 * mbX, work, Y_OFF + 15 * BPS, 16);
	copySamples(d.topU, 8 * mbX, work, U_OFF + 7 * BPS, 8);
	copySamples(d.topV, 8 * mbX, work, V_OFF + 7 * BPS, 8);

	const y0 = (mbY * d.strideY + mbX) * 16;
	const uv0 = (mbY * d.strideUv + mbX) * 8;
	for (let y: int32 = 0; y < 16; y++) {
		copySamples(d.planeY, y0 + y * d.strideY, work, Y_OFF + y * BPS, 16);
	}
	for (let y: int32 = 0; y < 8; y++) {
		copySamples(d.planeU, uv0 + y * d.strideUv, work, U_OFF + y * BPS, 8);
		copySamples(d.planeV, uv0 + y * d.strideUv, work, V_OFF + y * BPS, 8);
	}
}
