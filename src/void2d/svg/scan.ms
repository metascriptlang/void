import { SvgRefusal } from "./refusal";
import { Scan, notSvg, startsAt, findText } from "./scan/state";
import { checkPaintReferences } from "./scan/paintReference";
import { scanTag } from "./scan/tag";

// scan() of svgMask.c over the bytes of `text` up to its first NUL; `bytes` is that prefix.
export function scanSource(
	text: string,
	bytes: uint8[],
): Result<void, SvgRefusal> {
	const sc = new Scan();
	sc.text = text;
	sc.bytes = bytes;
	sc.length = bytes.length as int32;
	for (let i: int32 = 0; i < sc.length; i++) {
		const c = bytes[i] as int32;
		sc.lowered.push((c >= "A".code && c <= "Z".code ? c + 32 : c) as uint8);
	}
	return scanAll(sc);
}

function scanAll(sc: Scan): Result<void, SvgRefusal> {
	const s = sc.bytes;
	const length = sc.length;
	let i: int32 = 0;
	while (i < length) {
		if (s[i] != "<".code) {
			i += 1;
			continue;
		}
		if (startsAt(sc, i, length, "<!--")) {
			i = findText(sc, length, i + 4, "-->");
			if (i == length) {
				return notSvg("an unterminated comment");
			}
			i += 3;
		} else if (startsAt(sc, i, length, "<![CDATA[")) {
			i = findText(sc, length, i + 9, "]]>");
			if (i == length) {
				return notSvg("an unterminated CDATA section");
			}
			i += 3;
		} else if (startsAt(sc, i, length, "<?")) {
			i = findText(sc, length, i + 2, "?>");
			if (i == length) {
				return notSvg("an unterminated processing instruction");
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
				return notSvg("an unterminated declaration");
			}
			i += 1;
		} else if (startsAt(sc, i, length, "</")) {
			i = findText(sc, length, i + 2, ">");
			if (i == length) {
				return notSvg("an unterminated end tag");
			}
			i += 1;
		} else {
			sc.at = i;
			try scanTag(sc);
			i = sc.at;
		}
	}
	if (sc.svgCount == 0) {
		return notSvg("no <svg> element");
	}
	return checkPaintReferences(sc);
}
