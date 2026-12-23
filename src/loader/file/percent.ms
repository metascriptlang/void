import { Buffer } from "std/core/buffer";

function hexDigit(code: int32): int32 {
	if (code >= 48 && code <= 57) { return code - 48; }
	if (code >= 65 && code <= 70) { return code - 55; }
	return code >= 97 && code <= 102 ? code - 87 : -1;
}

// RFC 3986 §2.1; a percent sign no two hex digits follow stays.
export function percentBytes(text: string): uint8[] {
	const written = Buffer.fromString(text, "utf8");
	const bytes: uint8[] = [];
	for (let i = 0; i < written.length; i++) {
		const spelled = written[i] == (37 as uint8) && i + 2 < written.length;
		const high = spelled ? hexDigit(written[i + 1] as int32) : -1;
		const low = spelled ? hexDigit(written[i + 2] as int32) : -1;
		if (high < 0 || low < 0) { bytes.push(written[i]); continue; }
		bytes.push((high * 16 + low) as uint8);
		i += 2;
	}
	return bytes;
}

// `text` for a URL read as a path.
export function percentDecoded(text: string): string {
	return text.includes("%") ? percentBytes(text).asString() : text;
}
