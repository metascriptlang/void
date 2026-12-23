import { fakeTexture } from "../../src/test/helpers";
import { DrawKind, NodeRef, Scene2D } from "../../src/void2d/node";
import { fillGradientRect, fillRect } from "../../src/void2d/graphics";
import { add, paint, tick } from "../../src/void2d/scene";
import { frameEnd } from "../../src/void2d/draw";
import { BorderWidths, BoxStyle, CornerRadii, castShadow } from "../../src/void2d/boxStyle";
import { ImageStyle, ObjectFit } from "../../src/void2d/imageStyle";
import { Align } from "../../src/void2d/textStyle";
import { BlendMode } from "../../src/gpu/state";
import { Color, rgba, tile } from "../../src/void2d/types";
import { TextRun, Truncate } from "../../src/void2d/textLayout";
import { H, Recording, W, capture, difference, plainRun, ranges, tileCell } from "./retain";

enum EditKind {
	Frame,
	Move,
	Turn,
	Zoom,
	Recolour,
	Fade,
	Show,
	Reorder,
	Resize,
	Retext,
	Restyle,
	Caret,
	Select,
	Scroll,
	Round,
	Box,
	Blend,
	Tint,
	Redraw,
	Retile,
	Reparent,
	Detach,
	Create,
	Dispose,
	Shadow,
	Picture,
	Wrap,
	Pan,
	Tick,
}
const EDIT_KINDS: int32 = 29;

struct Edit {
	kind: EditKind;
	node: int32;
	a: int32;
	b: int32;
}

interface World {
	s: Scene2D;
	nodes: NodeRef[];
}

const WHITE: Color = rgba(1.0, 1.0, 1.0, 1.0);
const CLEAR: Color = rgba(0.0, 0.0, 0.0, 0.0);
const TEXTS: string[] = ["", "12", "34", "two\nlines", "a longer line of text", "x\n\ny", "caret"];

function colourOf(a: int32): Color {
	return rgba(((a % 5) as float32) / 4.0, ((a % 3) as float32) / 2.0, 0.5,
		a % 4 == 0 ? 0.5 : (a % 7 == 0 ? 0.0 : 1.0));
}

// No two nodes share a tint: neighbours with one effect record it once in a whole frame, while a patch
// that makes them alike leaves both rows and one more draw of the same picture.
function tintOf(n: NodeRef, a: int32): Color {
	return { ...colourOf(a), b: ((n.id.index % 100) as float32) * 0.01, a: 1.0 };
}

function made(s: Scene2D, a: int32): NodeRef {
	const size: float32 = 8.0 + ((a % 4) as float32) * 12.0;
	switch (a % 8) {
		case 0: return s.group();
		case 1: return s.label(TEXTS[a % (TEXTS.length as int32)], 8.0, WHITE);
		case 2: return s.mask(size * 2.0, size);
		case 3: return s.sprite(tile(fakeTexture(11 + ((a / 8 % 2) as uint32)), size, size));
		case 4: return a % 16 == 4
			? s.graphics().fillRect(0.0, 0.0, size, 4.0, colourOf(a))
			: s.graphics().fillGradientRect(0.0, 0.0, size, 4.0, WHITE, colourOf(a / 16 % 2), 0.0);
		case 5: return s.tileGroup().setTiles([tileCell(0.0, 0.0, 11), tileCell(8.0, 0.0, 12)]);
		default: return s.rect(size, size, colourOf(a));
	}
}

function world(): World {
	const s = Scene2D.create(rgba(0.0, 0.0, 0.0, 1.0));
	const w: World = { s, nodes: [] };
	for (let k: int32 = 0; k < 16; k++) {
		const n = made(s, k).at(((k % 4) * 45) as float32, ((k / 4) * 28) as float32);
		if (k >= 8 && k % 3 == 0) { w.nodes[(k % 2) * 8].addChild(n); } else { s.add(n); }
		w.nodes.push(n);
	}
	return w;
}

function isInside(n: NodeRef, top: NodeRef): boolean {
	let up: NodeRef | null = n;
	while (up !== null) {
		if (up.id.index == top.id.index) { return true; }
		up = up.parent();
	}
	return false;
}

function runsOf(n: NodeRef, a: int32): TextRun[] {
	const units: int32 = n.text().length as int32;
	const cut: int32 = a % (units + 1);
	return [plainRun(cut, colourOf(a)), { ...plainRun(units - cut, WHITE), background: colourOf(a + 1) }];
}

function apply(w: World, e: Edit): void {
	if (w.nodes.length == 0) {
		w.nodes.push(w.s.add(made(w.s, e.b)));
		return;
	}
	const n: NodeRef = w.nodes[e.node % (w.nodes.length as int32)];
	const other: NodeRef = w.nodes[e.a % (w.nodes.length as int32)];
	const kind: DrawKind = n.kind();
	const x: float32 = (e.a % 480 - 40) as float32 * 0.5;
	const y: float32 = (e.b % 320 - 40) as float32 * 0.5;
	switch (e.kind) {
		case EditKind.Move: n.setPosition(x, y); break;
		case EditKind.Turn: n.setRotation(((e.a % 4) as float32) * 0.25); break;
		case EditKind.Zoom: n.setScaleX(((e.a % 4) as float32) * 0.5).setScaleY(((e.b % 3 + 1) as float32) * 0.5); break;
		case EditKind.Recolour: n.setColor(colourOf(e.a)); break;
		case EditKind.Fade: n.setAlpha(((e.a % 3) as float32) * 0.5); break;
		case EditKind.Show: n.setVisible(e.a % 3 != 0); break;
		case EditKind.Reorder: n.setZIndex(e.a % 4 - 1); break;
		case EditKind.Blend: n.setBlend(e.a % 2 == 0 ? BlendMode.Alpha : BlendMode.Add); break;
		case EditKind.Tint: n.setColorAdd(e.a % 3 == 0 ? CLEAR : tintOf(n, e.a)); break;
		case EditKind.Resize:
			if (kind == DrawKind.Rect || kind == DrawKind.Mask) {
				n.setSize((e.a % 60) as float32, (e.b % 40) as float32);
			}
			break;
		case EditKind.Box:
			if (kind == DrawKind.Rect) {
				n.setBoxStyle(BoxStyle.create(CornerRadii.uniform((e.a % 5) as float32),
					BorderWidths.uniform((e.b % 3) as float32), colourOf(e.a)));
			}
			break;
		case EditKind.Retext:
			if (kind == DrawKind.Label) {
				n.setText(TEXTS[e.a % (TEXTS.length as int32)]);
				n.setTextRuns(e.b % 2 == 0 ? [] : runsOf(n, e.b));
			}
			break;
		case EditKind.Restyle:
			if (kind == DrawKind.Label) { n.setTextRuns(runsOf(n, e.a)); }
			break;
		case EditKind.Caret:
			if (kind == DrawKind.Label) { n.setCursorIndex(e.a % 5 - 1, colourOf(e.b)); }
			break;
		case EditKind.Select:
			if (kind == DrawKind.Label) {
				n.setSelectionRange({ start: e.a % 3, length: e.b % 6 }, rgba(0.2, 0.4, 0.8, 0.5));
			}
			break;
		case EditKind.Scroll:
			if (kind == DrawKind.Mask) { n.scrollTo((e.a % 20) as float32, (e.b % 20) as float32); }
			break;
		case EditKind.Round:
			if (kind == DrawKind.Mask) { n.setMaskRadii(CornerRadii.uniform((e.a % 4) as float32)); }
			break;
		case EditKind.Redraw:
			if (kind == DrawKind.Graphics) {
				if (e.a % 3 == 0) { n.clear(); }
				if (e.a % 2 == 0) {
					n.fillRect((e.a % 20) as float32, (e.b % 20) as float32, 6.0, 3.0, colourOf(e.b));
				} else {
					n.fillGradientRect((e.a % 20) as float32, (e.b % 20) as float32, 6.0, 3.0, WHITE,
						colourOf(e.b % 2), 0.0);
				}
			}
			break;
		case EditKind.Retile:
			if (kind == DrawKind.TileGroup) {
				n.setTile(e.a % 2, { ...tileCell((e.b % 3 * 8) as float32, 0.0, 11), color: colourOf(e.a) });
			}
			break;
		case EditKind.Reparent:
			if (!isInside(other, n)) { other.addChildAt(n, e.b % 4); }
			break;
		case EditKind.Detach: n.remove(); break;
		case EditKind.Create:
			if ((w.nodes.length as int32) < 60) {
				const born: NodeRef = made(w.s, e.b).at(x, y);
				other.addChild(born);
				w.nodes.push(born);
			}
			break;
		case EditKind.Dispose:
			if (e.b % 4 == 0) {
				n.dispose();
				w.nodes = w.nodes.filter((kept: NodeRef): boolean => kept.isLive());
			}
			break;
		case EditKind.Shadow:
			if (kind == DrawKind.Rect) {
				n.setBoxStyle(BoxStyle.create(CornerRadii.uniform((e.a % 4) as float32),
					BorderWidths.uniform((e.b % 2) as float32), WHITE)
					.castShadow(colourOf(e.b), (e.a % 3) as float32, 1.0, (e.b % 5) as float32));
			}
			break;
		case EditKind.Picture:
			if (kind == DrawKind.Sprite) {
				n.setImageStyle({
					radii: CornerRadii.uniform((e.a % 4) as float32), grayscale: e.b % 2 == 0,
					fit: e.a % 2 == 0 ? ObjectFit.Fill : ObjectFit.Contain,
				});
			}
			break;
		case EditKind.Wrap:
			if (kind == DrawKind.Label) {
				n.setMaxWidth(((e.a % 5) * 12) as float32).setTextAlign(e.b % 2 == 0 ? Align.Left : Align.MultilineCenter);
				n.setTruncate(e.b % 3 == 0 ? Truncate.End : Truncate.None).setForceWidth(e.b % 5 == 0 ? 6.0 : 0.0);
			}
			break;
		case EditKind.Pan:
			w.s.cam.x = x * 0.25;
			w.s.cam.zoom = e.b % 5 == 0 ? 1.5 : 1.0;
			break;
		case EditKind.Tick: w.s.tick(0.3); break;
		case EditKind.Frame: break;
	}
}

struct Painted {
	list: Recording;
	ranges: Vec<int32>;
}

function painted(s: Scene2D, whole: boolean): Painted {
	if (whole) {
		s.view.context.painted = false;
		s.view.viewInit = false;
	}
	s.paint(W, H, 1.0);
	const out: Painted = { list: capture(), ranges: ranges(s) };
	frameEnd();
	s.clearChanges();
	s.retryRefused();
	return out;
}

const SAME: int32 = -1;

struct Divergence {
	at: int32;
	why: string;
}

function divergence(edits: Edit[]): int32 { return compared(edits).at; }

let patched: int32 = 0;
let spliced: int32 = 0;

// Two worlds take the same edits, one always repainted whole, the other only by what the edits touched, so
// a wrong frame stays wrong and later frames are judged on what earlier ones left.
function compared(edits: Edit[]): Divergence {
	const kept: World = world();
	const whole: World = world();
	painted(kept.s, false);
	painted(whole.s, true);
	for (let i: int32 = 0; i < (edits.length as int32); i++) {
		if (edits[i].kind != EditKind.Frame) {
			apply(kept, edits[i]);
			apply(whole, edits[i]);
			continue;
		}
		const patches: int32 = kept.s.patches;
		const splices: int32 = kept.s.splices;
		const a: Painted = painted(kept.s, false);
		patched += kept.s.patches - patches;
		spliced += kept.s.splices - splices;
		const b: Painted = painted(whole.s, true);
		const listed: string = difference(a.list, b.list);
		const why: string = listed != "" ? listed : rangeDifference(a.ranges, b.ranges);
		if (why != "") { return { at: i, why }; }
	}
	return { at: SAME, why: "" };
}

function rangeDifference(a: Vec<int32>, b: Vec<int32>): string {
	if ((a.length as int32) != (b.length as int32)) { return `${a.length} paint range values against ${b.length}`; }
	for (let k: int32 = 0; k < (a.length as int32); k++) {
		if (a[k] != b[k]) { return `paint range value ${k} is ${a[k]} against ${b[k]}`; }
	}
	return "";
}

function shrunk(failing: Edit[]): Edit[] {
	let edits: Edit[] = failing.slice(0, divergence(failing) + 1);
	for (let i: int32 = (edits.length as int32) - 2; i >= 0; i--) {
		const fewer: Edit[] = edits.filter((_: Edit, k: number): boolean => k as int32 != i);
		const at: int32 = divergence(fewer);
		if (at != SAME) {
			edits = fewer.slice(0, at + 1);
			i = Math.min(i, edits.length as int32);
		}
	}
	return edits;
}

function history(seedOf: uint32, frames: int32): Edit[] {
	let seed: uint32 = seedOf;
	const next = (below: int32): int32 => {
		seed = seed ^ (seed << 13);
		seed = seed ^ (seed >> 17);
		seed = seed ^ (seed << 5);
		return (seed % (below as uint32)) as int32;
	};
	const out: Edit[] = [];
	for (let f: int32 = 0; f < frames; f++) {
		const count: int32 = next(4);
		for (let k: int32 = 0; k < count; k++) {
			out.push({ kind: next(EDIT_KINDS) as EditKind, node: next(1000), a: next(1000), b: next(1000) });
		}
		out.push({ kind: EditKind.Frame, node: 0, a: 0, b: 0 });
	}
	return out;
}

const HISTORIES: int32 = 60;

test "a scene kept through seeded edits draws what one repainted whole every frame draws" {
	let wrong: int32 = 0;
	for (let h: int32 = 1; h <= HISTORIES; h++) {
		const edits: Edit[] = history((h as uint32) * 2654435761, 60);
		if (divergence(edits) == SAME) { continue; }
		wrong++;
		if (wrong > 3) { continue; }
		const least: Edit[] = shrunk(edits);
		console.log(`history ${h}: ${compared(least).why}, after no fewer edits than`);
		for (const e of least) {
			console.log(`  ${e.kind.toString()} node ${e.node} a ${e.a} b ${e.b}`);
		}
	}
	assert wrong == 0;
	assert patched > HISTORIES * 10 && spliced > HISTORIES * 10;
}
