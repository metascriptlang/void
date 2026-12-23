import { printable } from "./reason";
import { Rd, rd32, int32Of } from "./reader";

const PNG_SIGNATURE: uint8[] = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A];
const IHDR: uint8[] = [0x49, 0x48, 0x44, 0x52];

export class PngSize {
	width: int32 = 0;
	height: int32 = 0;
}

export function pngInfo(s: Rd, at: int64, length: int64, size: PngSize): boolean {
	if (length < 24 || at < 0 || at > s.n || s.n - at < length) {
		return false;
	}
	const i = (s.base + at) as int32;
	for (let k: int32 = 0; k < 8; k++) {
		if (s.p[i + k] != PNG_SIGNATURE[k]) {
			return false;
		}
	}
	for (let k: int32 = 0; k < 4; k++) {
		if (s.p[i + 12 + k] != IHDR[k]) {
			return false;
		}
	}
	size.width = int32Of(rd32(s, at + 16));
	size.height = int32Of(rd32(s, at + 20));
	return true;
}

export function pngReason(reason: string): string {
	let text = "";
	for (let i: int32 = 0; i < reason.length && i < 63; i++) {
		text += printable(reason.charCodeAt(i));
	}
	return text;
}
