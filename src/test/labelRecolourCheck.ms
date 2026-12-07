import { TextRun, UnderlineStyle } from "../void2d/textLayout";
import { DEFAULT_FONT } from "../void2d/font";
import { Decoration, DecorationKind, labelTexts } from "../void2d/labelText";
import { Scene2D, NodeRef } from "../void2d/node";
import { add, paint } from "../void2d/scene";
import { frameEnd } from "../void2d/draw";
import { Color, rgba } from "../void2d/types";
import { PaintIndex, paintStartOf, paintEndOf, uiInstanceCount, uiInstanceWord, uploaded } from "../void2d/displayList";
import { UI_WORDS, WORD_UI_COLOR_FILL } from "../void2d/instanceLayout";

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

function words(s: Scene2D): Vec<uint32> {
	let out: Vec<uint32> = [];
	for (let i: int32 = 0; i < uiInstanceCount(); i++) {
		for (let w: int32 = 0; w < UI_WORDS; w++) { out.push(uiInstanceWord(i, w)); }
	}
	return out;
}

function written(s: Scene2D): Vec<uint32> {
	s.paint(200.0, 120.0, 1.0);
	const out: Vec<uint32> = words(s);
	frameEnd();
	s.clearChanges();
	s.retryRefused();
	return out;
}

function fullWrite(s: Scene2D): Vec<uint32> {
	s.view.context.painted = false;
	s.view.viewInit = false;
	return written(s);
}

function recolourScene(background: Color): NodeRef {
	const s = Scene2D.create(rgba(0.0, 0.0, 0.0, 1.0));
	const label = s.label("alpha\nbeta", 8.0, rgba(1.0, 1.0, 1.0, 1.0)).at(4.0, 4.0);
	label.setTextRuns([
		{ ...run(6, rgba(1.0, 0.0, 0.0, 1.0)), background: background },
		run(4, rgba(0.0, 1.0, 0.0, 1.0)),
	]);
	s.add(label);
	written(s);
	written(s);
	return label;
}

test "a colour-only run change rewrites only the colour words of the label's records" {
	const label = recolourScene(rgba(0.0, 0.0, 0.0, 0.0));
	const s: Scene2D = label.scene;
	const before: Vec<uint32> = written(s);
	uploaded();
	const patches: int32 = s.patches;
	const skipped: int32 = s.view.context.uiSkipped;
	label.setTextRuns([run(6, rgba(0.0, 0.0, 1.0, 1.0)), run(4, rgba(0.0, 1.0, 0.0, 1.0))]);
	const after: Vec<uint32> = written(s);
	const start: PaintIndex = paintStartOf(label.id.index);
	const end: PaintIndex = paintEndOf(label.id.index);
	assert s.patches == patches + 1;
	assert after.length == before.length && end.uiInstances > start.uiInstances;
	assert s.view.context.uiSkipped - skipped == end.uiInstances - start.uiInstances;
	let changed: int32 = 0;
	for (let k: int32 = 0; k < (after.length as int32); k++) {
		if (after[k] == before[k]) { continue; }
		assert k % UI_WORDS == WORD_UI_COLOR_FILL;
		changed++;
	}
	assert changed > 0;
	assert s.view.context.dirtyUiTotal > 0 && s.view.context.dirtyUi[0] >= start.uiInstances;
	assert s.view.context.dirtyUi[s.view.context.dirtyUiTotal * 2 - 1] <= end.uiInstances;
	let marked: int32 = 0;
	for (let p: int32 = 0; p < s.view.context.dirtyUiTotal; p++) {
		marked += s.view.context.dirtyUi[p * 2 + 1] - s.view.context.dirtyUi[p * 2];
	}
	assert marked == changed;
	const fresh: Vec<uint32> = fullWrite(s);
	assert fresh.length == after.length;
	for (let k: int32 = 0; k < (fresh.length as int32); k++) { assert fresh[k] == after[k]; }
}

test "a run change of colour and background writes what a full frame writes" {
	const label = recolourScene(rgba(0.0, 0.0, 1.0, 1.0));
	const s: Scene2D = label.scene;
	label.setTextRuns([
		{ ...run(6, rgba(1.0, 1.0, 0.0, 1.0)), background: rgba(1.0, 0.0, 1.0, 1.0) },
		run(4, rgba(0.0, 1.0, 0.0, 1.0)),
	]);
	const after: Vec<uint32> = written(s);
	const fresh: Vec<uint32> = fullWrite(s);
	assert fresh.length == after.length;
	for (let k: int32 = 0; k < (fresh.length as int32); k++) { assert fresh[k] == after[k]; }
}
