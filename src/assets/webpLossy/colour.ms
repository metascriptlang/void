// Copyright 2010 Google Inc., under libwebp-COPYING.txt.

import { FrameDecoder } from "./decoder";

function clipYuv(v: int32): uint32 {
	return (v < 0 ? 0 : v > 16383 ? 255 : v >> 6) as uint32;
}

// chroma holds U in its low half and V in its high half.
function rgbaWord(luma: uint8, chroma: uint32): uint32 {
	const y = ((luma as int32) * 19077) >> 8;
	const u = (chroma & 0xFF) as int32;
	const v = ((chroma >> 16) & 0xFF) as int32;
	const r = clipYuv(y + ((v * 26149) >> 8) - 14234);
	const g = clipYuv(y - ((u * 6419) >> 8) - ((v * 13320) >> 8) + 8708);
	const b = clipYuv(y + ((u * 33050) >> 8) - 17685);
	return 0xFF000000 | (b << 16) | (g << 8) | r;
}

// libwebp's fancy upsampling, one output row at a time: each pixel takes 9/16 of its own chroma
// sample, 3/16 of the two beside it and 1/16 of the one across.
export function emitRow(this d: FrameDecoder, out: uint32[], y: int32): void {
	const width = d.width;
	const near = (y >> 1) * d.strideUv;
	const lastRow = ((d.height + 1) >> 1) - 1;
	const farRow = (y & 1) == 1 ? Math.min((y >> 1) + 1, lastRow) : Math.max((y >> 1) - 1, 0);
	const far = farRow * d.strideUv;
	const us = d.planeU;
	const vs = d.planeV;
	const luma = y * d.strideY;
	const row = y * width;
	let nearLeft: uint32 = (us[near] as uint32) | ((vs[near] as uint32) << 16);
	let farLeft: uint32 = (us[far] as uint32) | ((vs[far] as uint32) << 16);
	out[row] = rgbaWord(d.planeY[luma], (3 * nearLeft + farLeft + 0x00020002) >> 2);
	const lastPair = (width - 1) >> 1;
	for (let x: int32 = 1; x <= lastPair; x++) {
		const nearRight: uint32 = (us[near + x] as uint32) | ((vs[near + x] as uint32) << 16);
		const farRight: uint32 = (us[far + x] as uint32) | ((vs[far + x] as uint32) << 16);
		const sum = nearLeft + nearRight + farLeft + farRight + 0x00080008;
		const left = (((sum + 2 * (nearRight + farLeft)) >> 3) + nearLeft) >> 1;
		const right = (((sum + 2 * (nearLeft + farRight)) >> 3) + nearRight) >> 1;
		out[row + 2 * x - 1] = rgbaWord(d.planeY[luma + 2 * x - 1], left);
		out[row + 2 * x] = rgbaWord(d.planeY[luma + 2 * x], right);
		nearLeft = nearRight;
		farLeft = farRight;
	}
	if ((width & 1) == 0) {
		out[row + width - 1] = rgbaWord(
			d.planeY[luma + width - 1], (3 * nearLeft + farLeft + 0x00020002) >> 2,
		);
	}
}
