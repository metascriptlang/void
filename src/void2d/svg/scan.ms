import { Scan, notSvg, startsAt, findText } from "./scan/state";
import { unresolvedPaintReference } from "./scan/paintReference";
import { scanTag } from "./scan/tag";

export { SVG_REFUSED } from "./scan/state";

export const SVG_NO_SIZE: int32 = -3;
export const SVG_NO_MEMORY: int32 = -4;
export const SVG_BAD_HANDLE: int32 = -5;
export const SVG_TOO_LARGE: int32 = -7;

export class ScanResult {
	code: int32 = 0;
	reason: string = "";
}

// scan() of svgMask.c over the bytes of `text` up to its first NUL; `bytes` is that prefix.
export function scanSource(text: string, bytes: uint8[]): ScanResult {
	const sc = new Scan();
	sc.text = text;
	sc.bytes = bytes;
	sc.length = bytes.length as int32;
	for (let i: int32 = 0; i < sc.length; i++) {
		const c = bytes[i] as int32;
		sc.lowered.push((c >= "A".code && c <= "Z".code ? c + 32 : c) as uint8);
	}
	const result = new ScanResult();
	result.code = scanAll(sc);
	result.reason = sc.reason;
	return result;
}

function scanAll(sc: Scan): int32 {
	const s = sc.bytes;
	const length = sc.length;
	const cursor: int32[] = [0];
	let i: int32 = 0;
	while (i < length) {
		if (s[i] != "<".code) {
			i += 1;
			continue;
		}
		if (startsAt(sc, i, length, "<!--")) {
			i = findText(sc, length, i + 4, "-->");
			if (i == length) {
				return notSvg(sc, "an unterminated comment");
			}
			i += 3;
		} else if (startsAt(sc, i, length, "<![CDATA[")) {
			i = findText(sc, length, i + 9, "]]>");
			if (i == length) {
				return notSvg(sc, "an unterminated CDATA section");
			}
			i += 3;
		} else if (startsAt(sc, i, length, "<?")) {
			i = findText(sc, length, i + 2, "?>");
			if (i == length) {
				return notSvg(sc, "an unterminated processing instruction");
			}
			i += 2;
		} else if (startsAt(sc, i, length, "<!")) {
			let depth: int32 = 0;
			i += 2;
			while (i < length && !(s[i] == ">".code && depth == 0)) {
				if (s[i] == "[".code) {
					depth += 1;
				}
				if (s[i] == "]".code) {
					depth -= 1;
				}
				i += 1;
			}
			if (i == length) {
				return notSvg(sc, "an unterminated declaration");
			}
			i += 1;
		} else if (startsAt(sc, i, length, "</")) {
			i = findText(sc, length, i + 2, ">");
			if (i == length) {
				return notSvg(sc, "an unterminated end tag");
			}
			i += 1;
		} else {
			cursor[0] = i;
			const code = scanTag(sc, cursor);
			if (code != 0) {
				return code;
			}
			i = cursor[0];
		}
	}
	if (sc.svgCount == 0) {
		return notSvg(sc, "no <svg> element");
	}
	return unresolvedPaintReference(sc);
}
