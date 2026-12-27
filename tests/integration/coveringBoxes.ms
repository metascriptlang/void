// What opaque boxes hide is not drawn, and the picture is the same: two scenes of the same nodes,
// one with setSkipsHidden, drawn after each other and compared pixel by pixel while they scroll,
// change colour, gain a card and lose it. VOID_COVERS_UNASKED=1 leaves the screen without a depth
// buffer.
import { gfxSetup, setScreenDepth } from "../../src/host/gpu";
import { BlendMode } from "../../src/gpu/state";
import {
	NodeRef, Scene2D, addChild, at, label, mask, rect, remove, rotate, scrollTo, setAlpha, setBlend,
	setBoxStyle, setColor, setFilter, setMaskRadii, sprite,
} from "../../src/void2d/node";
import {
	BorderWidths, BoxStyle, CornerRadii, castShadow, create, uniform,
} from "../../src/void2d/boxStyle";
import { add, create, presentAt, setSkipsHidden } from "../../src/void2d/scene";
import { drawCallCount, setup2d } from "../../src/void2d/draw";
import { Color, blurFilter, rgba, whiteTile } from "../../src/void2d/types";
import {
	voidCaptureBackend, voidCaptureEnvInt, voidCaptureExit, voidCaptureGrab, voidCaptureSlotsDiffer,
	voidCaptureUniform,
} from "../capture/captureApi";
import { voidRunConfigured } from "../harness/window";

const WIDTH: int32 = 640;
const HEIGHT: int32 = 480;
const WHITE: Color = rgba(1.0, 1.0, 1.0, 1.0);
const NIGHT: Color = rgba(0.05, 0.06, 0.09, 1.0);
const PANEL: Color = rgba(0.12, 0.15, 0.22, 1.0);
const CARD: Color = rgba(0.85, 0.87, 0.9, 1.0);
const LEAF: Color = rgba(0.1, 0.7, 0.35, 1.0);

interface Desk {
	scene: Scene2D;
	view: NodeRef;
	sheet: NodeRef;
	card: NodeRef;
	extra: NodeRef | null;
	draws: int32;
}

function framed(radius: float32, border: float32): BoxStyle {
	return BoxStyle.create(CornerRadii.uniform(radius), BorderWidths.uniform(border), LEAF);
}

function build(skips: boolean): Desk {
	const s = Scene2D.create(WHITE);
	s.setSkipsHidden(skips);
	s.add(s.rect(WIDTH as float32, HEIGHT as float32, NIGHT));
	s.add(s.label("under the panel", 40.0, WHITE).at(30.0, 40.0));
	s.add(s.rect(560.0, 400.0, PANEL).at(20.0, 30.0));
	s.add(s.sprite(whiteTile(180.0, 90.0)).setColor(LEAF).at(330.0, 80.0));
	s.add(s.rect(200.0, 200.0, LEAF).at(380.0, 160.0).rotate(0.2));
	const card = s.add(s.rect(300.0, 260.0, CARD).at(60.4, 80.7).setBoxStyle(framed(24.0, 3.0)));
	s.add(s.label("on the card", 22.0, NIGHT).at(90.0, 100.0));
	const view = s.mask(240.0, 200.0).at(300.0, 200.0).setMaskRadii(CornerRadii.uniform(18.0));
	const sheet = s.rect(240.0, 700.0, WHITE);
	view.addChild(sheet);
	for (let i: int32 = 0; i < 6; i++) {
		const top: float32 = 10.0 + 105.0 * (i as float32);
		view.addChild(s.rect(200.0, 90.0, i % 2 == 0 ? CARD : LEAF).at(20.0, top));
		view.addChild(s.label(`row ${i}`, 18.0, NIGHT).at(30.0, top + 20.0));
	}
	s.add(view);
	s.add(s.rect(220.0, 180.0, LEAF).at(200.0, 250.0).setAlpha(0.4));
	const shadowed: BoxStyle = framed(12.0, 0.0).castShadow(NIGHT, 0.0, 6.0, 12.0);
	s.add(s.rect(180.0, 150.0, PANEL).at(420.0, 20.0).setBoxStyle(shadowed));
	s.add(s.rect(160.0, 140.0, CARD).at(30.0, 320.0).setBlend(BlendMode.Multiply));
	const soft = s.rect(150.0, 140.0, LEAF).at(470.0, 330.0);
	soft.setFilter(blurFilter(2.0));
	s.add(soft);
	return { scene: s, view, sheet, card, extra: null, draws: 0 };
}

let desks: Vec<Desk> = [];
let step: int32 = 0;
let nth: int32 = 0;
let covered: int32 = 0;

function change(d: Desk): void {
	match (step % 6) {
		1 => { d.view.scrollTo(0.0, 37.0 * (step as float32)); },
		2 => { d.card.setColor(step < 6 ? LEAF : CARD); },
		3 => { d.extra = d.scene.add(d.scene.rect(260.0, 200.0, PANEL).at(150.0, 130.0)); },
		4 => { d.sheet.setColor(rgba(0.9, 0.8, 0.7, step < 6 ? 0.5 : 1.0)); },
		5 => {
			if (d.extra != null) { d.extra.remove(); }
			d.extra = null;
		},
		_ => {},
	}
}

function fail(message: string): void {
	console.log(`FAIL covering boxes: step ${step}: ${message}`);
	voidCaptureExit(1);
}

function draw(slot: int32): void {
	change(desks[slot]);
	desks[slot].scene.presentAt(1.0);
	desks[slot].draws = drawCallCount();
	if (voidCaptureGrab(slot) == 0) { fail("readback failed"); }
}

function init(): void {
	if (voidCaptureBackend() == 0) { voidCaptureExit(3); }
	if (voidCaptureEnvInt("VOID_COVERS_UNASKED", 0) == 0) { setScreenDepth(true); }
	gfxSetup();
	setup2d();
	desks.push(build(false));
	desks.push(build(true));
}

function frame(): void {
	draw(nth);
	nth = 1 - nth;
	if (nth == 1) { return; }
	const boxes: int32 = desks[1].scene.view.context.covers.length as int32;
	if (voidCaptureUniform(0) != 0) { fail("the frame is one colour"); }
	const differ: int32 = voidCaptureSlotsDiffer();
	if (differ != 0) { fail(`${differ} pixels differ with ${boxes} covering boxes`); }
	if (boxes < 3) { fail(`only ${boxes} covering boxes`); }
	covered = covered + boxes;
	step = step + 1;
	if (step < 12) { return; }
	console.log(`PASS covering boxes: 12 pictures the same with ${covered} boxes drawn first, ` +
		`${desks[0].draws} draws and ${desks[1].draws}`);
	voidCaptureExit(0);
}

voidRunConfigured(WIDTH, HEIGHT, 1, 0, init, frame);
