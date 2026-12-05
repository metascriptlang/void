import { TextRun, UnderlineStyle } from "../void2d/textLayout";
import { DEFAULT_FONT } from "../void2d/font";
import { Decoration, DecorationKind, labelTexts } from "../void2d/labelText";
import { Scene2D, NodeRef } from "../void2d/node";
import { add, paint } from "../void2d/scene";
import { frameEnd } from "../void2d/draw";
import { Color, rgba } from "../void2d/types";

const MARKER: Decoration = {
	kind: DecorationKind.Background, x: -1.0, y: -1.0, w: 0.0, h: 0.0, color: rgba(0.0, 0.0, 0.0, 0.0),
	cell: 0.0,
};

function run(len: int32, color: Color): TextRun {
	const clear: Color = rgba(0.0, 0.0, 0.0, 0.0);
	return {
		len: len, font: DEFAULT_FONT, color: color, background: clear, underline: clear,
		underlineStyle: UnderlineStyle.Solid, strikethrough: clear, overline: clear,
	};
}

function frame(s: Scene2D): void {
	s.paint(200.0, 120.0, 1.0);
	frameEnd();
	s.clearChanges();
	s.retryRefused();
}

function markedLabel(): NodeRef {
	const s = Scene2D.create(rgba(0.0, 0.0, 0.0, 1.0));
	const label = s.label("abcd", 8.0, rgba(1.0, 1.0, 1.0, 1.0)).at(4.0, 4.0);
	label.setTextRuns([
		{ ...run(2, rgba(1.0, 0.0, 0.0, 1.0)), underline: rgba(0.0, 1.0, 0.0, 1.0) },
		run(2, rgba(0.0, 0.0, 1.0, 1.0)),
	]);
	s.add(label);
	frame(s);
	labelTexts[label.scene.payloads[label.id.index]].decorations.push(MARKER);
	return label;
}

test "a colour-only run change takes the new colour and keeps the layout and decoration list" {
	const label = markedLabel();
	const e = labelTexts[label.scene.payloads[label.id.index]];
	const decorations: int32 = e.decorations.length as int32;
	const glyphs: int32 = e.layout.glyphs.length as int32;
	const red: Color = rgba(1.0, 1.0, 0.0, 1.0);
	label.setTextRuns([
		{ ...run(2, red), underline: rgba(0.0, 1.0, 0.0, 1.0) },
		run(2, rgba(0.0, 0.0, 1.0, 1.0)),
	]);
	assert !e.reshape && e.runs[0].color == red;
	assert (e.decorations.length as int32) == decorations && e.decorations[decorations - 1] == MARKER;
	assert (e.layout.glyphs.length as int32) == glyphs;
}

test "a run change of a decoration field recomputes the decoration list" {
	const label = markedLabel();
	const e = labelTexts[label.scene.payloads[label.id.index]];
	label.setTextRuns([
		{ ...run(2, rgba(1.0, 0.0, 0.0, 1.0)), underline: rgba(1.0, 1.0, 1.0, 1.0) },
		run(2, rgba(0.0, 0.0, 1.0, 1.0)),
	]);
	assert !e.reshape;
	assert e.decorations.length == 1 && e.decorations[0].color == rgba(1.0, 1.0, 1.0, 1.0);
}
