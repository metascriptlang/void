// The text scenes: forty lines of source the warm-up zooms over, plain, with colour emoji, turned
// through the distance-field regime and outlined.

import { DEFAULT_FONT, addFallbackFont } from "../../void2d/font";
import { NodeRef, Scene2D } from "../../void2d/node";
import { add } from "../../void2d/scene";
import { rgba } from "../../void2d/types";

export const CODE_LINE: string =
	"fn layout(node: &Node, width: f32) -> Size { node.measure(width) } // 0123456789";
export const CODE_LINES: int32 = 40;

const OUTLINE_WIDTH: float32 = 2.0;
const EMOJI_FACE: string = "tests/fonts/NotoColorEmoji-subset.ttf";
const EMOJI_LINE: string = "emoji \u{1F600}\u{1F44D}\u{1F680}\u{1F389} 0123456789";

function codeLine(line: int32): string { return CODE_LINE; }

function emojiLine(line: int32): string { return line % 8 == 7 ? EMOJI_LINE : CODE_LINE; }

function blockOf(s: Scene2D, textOf: (line: int32) => string): NodeRef {
	const block = s.group();
	for (let line = 0; line < CODE_LINES; line++) {
		const y: float32 = 8.0 + (line as float32) * 17.0;
		block.addChild(s.label(textOf(line), 13.0, rgba(0.86, 0.90, 0.98, 1.0)).at(8.0, y));
	}
	s.add(block);
	return block;
}

export function codeBlock(s: Scene2D): NodeRef { return blockOf(s, codeLine); }

export function emojiBlock(s: Scene2D): NodeRef {
	addFallbackFont(DEFAULT_FONT, EMOJI_FACE);
	return blockOf(s, emojiLine);
}

export function outlinedBlock(s: Scene2D): NodeRef {
	const block = codeBlock(s);
	for (let line = 0; line < CODE_LINES; line++) {
		block.getChildAt(line).setOutline(OUTLINE_WIDTH, rgba(0.08, 0.09, 0.12, 1.0));
	}
	return block;
}
