import { Buffer } from "std/core/buffer";
import { percentBytes } from "./percent";

export function dataBytes(url: string): Result<Buffer, string> {
	const comma = url.indexOf(",") as int32;
	if (comma < 0) { return Result.err("a data: URL without a comma"); }
	const fragment = url.indexOf("#") as int32;
	const payload = percentBytes(url.substring(comma + 1, fragment > comma ? fragment : url.length as int32));
	if (!isBase64(url.substring(0, comma))) { return Result.ok(Buffer.from(payload)); }
	return base64Bytes(payload);
}

// A data: URL as a browser reads one (WHATWG fetch, "data: URL processor").
function isBase64(head: string): boolean {
	const at = head.lastIndexOf(";") as int32;
	return at >= 0 && head.substring(at + 1).trim().toLowerCase() == "base64";
}

function isBase64Digit(byte: uint8): boolean {
	const code = byte as int32;
	return (code >= 65 && code <= 90) || (code >= 97 && code <= 122) || (code >= 48 && code <= 57) || code == 43 || code == 47;
}

// Blanks anywhere and the padding left out are fine; anything else is refused, as fetch refuses it
// (WHATWG infra, "forgiving-base64 decode").
function base64Bytes(payload: readonly uint8[]): Result<Buffer, string> {
	const digits = payload.filter((byte: uint8): boolean => byte != 32 && (byte < 9 || byte > 13 || byte == 11));
	const padded = digits.length % 4 == 0;
	for (let i = 0; i < 2 && padded && digits.length > 0 && digits[digits.length - 1] == 61; i++) { digits.pop(); }
	if (digits.length % 4 == 1 || !digits.every(isBase64Digit)) { return Result.err("a data: URL with broken base64"); }
	return Result.ok(Buffer.fromString(digits.asString(), "base64"));
}
