import { DEFAULT_FONT, FontId } from "../void2d/font";
import { allocateLabelText, shapeLabel } from "../void2d/labelText";
import { plainStyle } from "./layoutHelpers";

// The index of a new label that holds `text` on one line.
export function shapedLabel(text: string, size: float32, font: FontId = DEFAULT_FONT): int32 {
	const index = allocateLabelText();
	shapeLabel(index, text, plainStyle(font, size));
	return index;
}
