import "../host/gpuWindow";
import { MOST_COVERING_BOXES, coveringBoxes, refreshBoxes } from "../void2d/coveringBoxes";
import { CoveringBox } from "../void2d/coverage";
import { DrawContext2D, currentContext, resolveScopes } from "../void2d/displayList";
import { frameEnd } from "../void2d/draw";
import { floatBits } from "../void2d/floatBits";
import {
	UI_WORDS, WORD_UI_AFFINE, WORD_UI_COLOR_FILL, WORD_UI_ORIGIN_SIZE,
} from "../void2d/instanceLayout";
import {
	NodeRef, Scene2D, addChild, at, mask, rect, rotate, scrollTo, setAlpha, setBlend, setBoxStyle,
	setColorAdd, setDepth, setMaskRadii,
} from "../void2d/node";
import {
	BorderWidths, BoxStyle, CornerRadii, castShadow, create, linearFill, uniform,
} from "../void2d/boxStyle";
import { GradientSpace } from "../void2d/gradient";
import { refreshScopes } from "../void2d/render";
import { add, paint } from "../void2d/scene";
import { Color, rgba } from "../void2d/types";
import { BlendMode } from "../gpu/state";

const BLACK: Color = rgba(0.0, 0.0, 0.0, 1.0);
const INK: Color = rgba(0.2, 0.3, 0.4, 1.0);
const LEAF: Color = rgba(0.1, 0.8, 0.2, 1.0);

function coversOf(
	build: (s: Scene2D) => void, dpi: float32 = 1.0, opening: int32 = 0,
): Vec<CoveringBox> {
	const s = Scene2D.create(BLACK);
	build(s);
	s.paint(1000.0, 800.0, dpi);
	s.refreshScopes();
	const l: DrawContext2D = currentContext();
	resolveScopes();
	let boxes: Vec<int32> = [];
	refreshBoxes(boxes, l.uiInstances, l.uiInstanceTotal, [], -1, dpi);
	let found: Vec<CoveringBox> = [];
	coveringBoxes(
		found, boxes, l.commands, l.commandTotal, l.scopeValues, l.scopeTotal, l.uiInstances,
		{ width: (1000.0 * dpi) as int32, height: (800.0 * dpi) as int32, dpi }, opening,
	);
	frameEnd();
	return found;
}

function insideIs(box: CoveringBox, x0: int32, y0: int32, x1: int32, y1: int32): boolean {
	const r = box.inside;
	return r.x0 == x0 && r.y0 == y0 && r.x1 == x1 && r.y1 == y1;
}

function style(radius: float32, border: float32): BoxStyle {
	return BoxStyle.create(CornerRadii.uniform(radius), BorderWidths.uniform(border), LEAF);
}

function card(s: Scene2D): NodeRef { return s.rect(300.0, 200.0, INK).at(100.0, 100.0); }

test "opaque boxes are found topmost first, a pixel inside their edges" {
	const found = coversOf((s): void => {
		s.add(card(s));
		s.add(s.rect(400.0, 300.0, LEAF).at(50.0, 60.0));
	});
	assert found.length == 2 && found[0].instance == 1 && found[1].instance == 0;
	assert insideIs(found[0], 51, 61, 449, 359) && insideIs(found[1], 101, 101, 399, 299);
	const doubled = coversOf((s): void => { s.add(card(s)); }, 2.0);
	assert doubled.length == 1 && insideIs(doubled[0], 201, 201, 799, 599);
}

test "corners and borders stay out of the inside, and a frame's edge cuts it" {
	const found = coversOf((s): void => {
		s.add(card(s).setBoxStyle(style(20.0, 4.0)));
		s.add(s.rect(900.0, 300.0, LEAF).at(-100.0, 700.0));
		s.add(s.rect(900.0, 300.0, LEAF).at(-100.0, 785.0));
	});
	assert found.length == 2 && insideIs(found[0], 0, 701, 799, 800) && found[1].instance == 0;
	const r = found[1].inside;
	assert r.x0 > 104 && r.x0 < 122 && r.x1 < 396 && r.x1 > 378 && r.y0 > 104 && r.y1 < 296;
}

test "a box that lets anything through, or is small, turned, tinted or blended, covers nothing" {
	const shadow: BoxStyle = style(0.0, 0.0).castShadow(BLACK, 0.0, 4.0, 8.0);
	const ramp: BoxStyle = style(0.0, 0.0).linearFill(90.0, INK, 0.0, LEAF, 1.0, GradientSpace.Srgb);
	const boxes: ((s: Scene2D) => NodeRef)[] = [
		(s) => s.rect(300.0, 200.0, rgba(0.2, 0.3, 0.4, 0.99)).at(100.0, 100.0),
		(s) => card(s).setAlpha(0.5),
		(s) => s.rect(120.0, 120.0, INK).at(100.0, 100.0),
		(s) => card(s).rotate(0.01),
		(s) => card(s).setBlend(BlendMode.Add),
		(s) => card(s).setColorAdd(rgba(0.1, 0.0, 0.0, 0.0)),
		(s) => card(s).setBoxStyle(shadow),
		(s) => card(s).setBoxStyle(ramp),
	];
	for (let k: int32 = 0; k < (boxes.length as int32); k++) {
		const build = boxes[k];
		const found = coversOf((s): void => { s.add(build(s)); });
		assert found.length == 0, `box ${k} covers`;
	}
}

test "a clip cuts the inside, and a rounded one by its corners" {
	const masked = (s: Scene2D, radius: float32): void => {
		const view = s.mask(400.0, 300.0).at(200.0, 100.0);
		if (radius > 0.0) { view.setMaskRadii(CornerRadii.uniform(radius)); }
		view.addChild(s.rect(900.0, 900.0, INK).at(-50.0, -50.0));
		s.add(view);
	};
	const square = coversOf((s): void => { masked(s, 0.0); });
	assert square.length == 1 && insideIs(square[0], 200, 100, 600, 400);
	const round = coversOf((s): void => { masked(s, 30.0); });
	assert round.length == 1 && insideIs(round[0], 231, 101, 569, 399);
}

test "the inside moves with a scroll and ends with its view" {
	const found = coversOf((s): void => {
		const view = s.mask(400.0, 300.0).at(200.0, 100.0);
		view.addChild(s.rect(400.0, 250.0, INK));
		view.addChild(s.rect(400.0, 400.0, LEAF).at(0.0, 260.0));
		view.scrollTo(0.0, 100.0);
		s.add(view);
	});
	assert found.length == 2 && insideIs(found[0], 201, 261, 599, 400);
	assert insideIs(found[1], 201, 100, 599, 249);
}

test "no more than the most are kept, the topmost, and the clear colour's own box is not one" {
	const pile = (s: Scene2D): void => {
		s.add(s.rect(1000.0, 800.0, INK));
		for (let i: int32 = 0; i < 14; i++) { s.add(card(s)); }
	};
	const found = coversOf(pile);
	assert (found.length as int32) == MOST_COVERING_BOXES && found[0].instance == 14;
	assert found[found.length - 1].instance == 15 - MOST_COVERING_BOXES;
	const few = (s: Scene2D): void => { s.add(s.rect(1000.0, 800.0, INK)); s.add(card(s)); };
	assert coversOf(few).length == 2;
	const opened = coversOf(few, 1.0, 1);
	assert opened.length == 1 && opened[0].instance == 1;
}

test "a node at a depth keeps the depth buffer for the nodes" {
	assert coversOf((s): void => {
		s.add(card(s));
		s.add(s.rect(20.0, 20.0, LEAF).setDepth(0.5));
	}).length == 0;
}

const LISTED: int32 = 64;

function putBox(ref ui: Vec<uint32>, i: int32, covers: boolean): void {
	const at: int32 = i * UI_WORDS;
	const side: uint32 = floatBits(covers ? 200.0 : 20.0);
	ui[at + WORD_UI_AFFINE] = floatBits(1.0);
	ui[at + WORD_UI_AFFINE + 3] = floatBits(1.0);
	ui[at + WORD_UI_ORIGIN_SIZE + 2] = side;
	ui[at + WORD_UI_ORIGIN_SIZE + 3] = side;
	ui[at + WORD_UI_COLOR_FILL] = 0xFF000000;
}

function sameBoxes(a: Readonly<Span<int32>>, b: Readonly<Span<int32>>): boolean {
	if (a.length != b.length) { return false; }
	for (let i: int32 = 0; i < (a.length as int32); i++) { if (a[i] != b[i]) { return false; } }
	return true;
}

test "reading only the ranges that changed keeps the boxes a whole reading finds" {
	let ui: Vec<uint32> = [];
	for (let i: int32 = 0; i < LISTED * UI_WORDS; i++) { ui.push(0); }
	let seed: int32 = 7;
	const next = (below: int32): int32 => {
		seed = (seed * 1103 + 12345) % 65536;
		return seed % below;
	};
	for (let i: int32 = 0; i < LISTED; i++) { putBox(ui, i, next(3) == 0); }
	let count: int32 = LISTED;
	let kept: Vec<int32> = [];
	refreshBoxes(kept, ui, count, [], -1, 1.0);
	let changed: int32 = 0;
	for (let round: int32 = 0; round < 200; round++) {
		let ranges: Vec<int32> = [];
		const was: int32 = count;
		count = LISTED / 2 + next(LISTED / 2);
		if (count > was) { ranges.push(was); ranges.push(count); }
		for (let r: int32 = 0; r < 3; r++) {
			const from: int32 = next(count);
			const to: int32 = Math.min(from + next(6), LISTED);
			ranges.push(from);
			ranges.push(to);
		}
		for (let r: int32 = 0; r < (ranges.length as int32) / 2; r++) {
			for (let i: int32 = ranges[r * 2]; i < ranges[r * 2 + 1]; i++) { putBox(ui, i, next(3) == 0); }
		}
		const before: int32 = kept.length as int32;
		refreshBoxes(kept, ui, count, ranges, (ranges.length as int32) / 2, 1.0);
		let whole: Vec<int32> = [];
		refreshBoxes(whole, ui, count, [], -1, 1.0);
		assert sameBoxes(kept, whole), `round ${round}: ${kept.length} kept, ${whole.length} there`;
		if (before != (kept.length as int32)) { changed++; }
	}
	assert changed > 50;
}
