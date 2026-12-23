import { printable } from "./reason";
import { Rd, rd32, int32Of } from "./reader";

const PNG_SIGNATURE: uint8[] = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A];
const IHDR: uint8[] = [0x49, 0x48, 0x44, 0x52];

export struct PngSize {
	width: int32;
	height: int32;
}

export function pngInfo(s: Rd, at: int64, length: int64): PngSize | null {
	if (length < 24 || at < 0 || at > s.n || s.n - at < length) {
		return null;
	}
	const i = (s.base + at) as int32;
	for (let k: int32 = 0; k < 8; k++) {
		if (s.p[i + k] != PNG_SIGNATURE[k]) {
			return null;
		}
	}
	for (let k: int32 = 0; k < 4; k++) {
		if (s.p[i + 12 + k] != IHDR[k]) {
			return null;
		}
	}
	return {
		width: int32Of(rd32(s, at + 16)),
		height: int32Of(rd32(s, at + 20)),
	};
}

export function pngReason(reason: string): string {
	let text = "";
	for (let i: int32 = 0; i < reason.length && i < 63; i++) {
		text += printable(reason.charCodeAt(i));
	}
	return text;
}
