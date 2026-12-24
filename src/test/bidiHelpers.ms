import { FontId, addFont } from "../void2d/font";
import { setTextShaping, textShapingOn } from "../void2d/textLayout";

export function hebrewFont(): FontId {
	const added = addFont("tests/fonts/notoSansHebrewSubset.ttf");
	if (added.ok) { return added.value; }
	console.log("the Hebrew subset did not load");
	unreachable;
}

// Turns shaping off and answers what it was, for the caller to put back.
export function plainShaping(): boolean {
	const was: boolean = textShapingOn();
	setTextShaping(false);
	return was;
}
