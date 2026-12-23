import { TextDirection, joinsRightToLeft, possiblyRtl } from "../textDirection";
import { BidiClass, bidiClassOf } from "../bidi";
import { Codepoint } from "./codepoints";
import { textShapingOn } from "./shaperCells";

export enum TextErrorKind {
	ArabicNeedsShaper,
}

export struct TextError {
	kind: TextErrorKind;
	index: int32;
}

export function describe(this e: TextError): string {
	return match (e.kind) {
		TextErrorKind.ArabicNeedsShaper =>
			`joining right-to-left text at UTF-16 index ${e.index} needs -d:voidShaper`,
	};
}

export function refusedText(
	cps: Readonly<Span<Codepoint>>, direction: TextDirection,
): Result<void, TextError> {
	if (textShapingOn()) { return Result.ok(null); }
	for (const cp of cps) {
		if (joinsRightToLeft(cp.value) ||
			(possiblyRtl(cp.value) && bidiClassOf(cp.value) == BidiClass.AL)) {
			return Result.err({ kind: TextErrorKind.ArabicNeedsShaper, index: cp.index });
		}
	}
	return Result.ok(null);
}
