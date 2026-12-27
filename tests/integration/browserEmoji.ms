// With no emoji font in the app, the web build draws each emoji grapheme in the browser's colours,
// as one glyph, and leaves room for it before the next letter.
import { gfxSetup } from "../../src/host/gpu";
import { setup2d } from "../../src/void2d/draw";
import { Scene2D, NodeRef, setPosition } from "../../src/void2d/node";
import { label } from "../../src/void2d/node/label";
import { add, present } from "../../src/void2d/scene";
import { glyphInkBox } from "../../src/void2d/face";
import { DEFAULT_FONT, fontFace } from "../../src/void2d/font";
import { labelTexts } from "../../src/void2d/labelText";
import { LaidGlyph, NO_GLYPH } from "../../src/void2d/textLayout";
import { rgba } from "../../src/void2d/types";
import {
	voidCaptureBackend, voidCaptureGrab, voidCapturePixel, voidCaptureExit,
} from "../capture/capture.h";
import { voidRunConfigured } from "../harness/window";

const EMOJI: string[] = ["😀", "❤️", "🇯🇵", "1️⃣", "👩‍💻", "👍🏽", "🏳️‍🌈"];
const NO_TEXT_FACE_HAS: string = "🕸";
const PRIMARY_KEEPS: string = "©";
const SIZE: float32 = 13.0;
const ROW: int32 = 24;
const WIDTH: int32 = 64;
const HEIGHT: int32 = 216;
const CHROMA: int32 = 40;
const INK_PADDING: float32 = 2.0;

const scene: Scene2D = Scene2D.create(rgba(1.0, 1.0, 1.0, 1.0));
let labels: Vec<int32> = [];
let frames: int32 = 0;

function check(ok: boolean, what: string): void {
	if (!ok) {
		console.log(`FAIL browserEmoji: ${what}`);
		voidCaptureExit(1);
	}
}

function row(text: string, at: int32): void {
	const node: NodeRef = scene.label(text, SIZE, rgba(0.0, 0.0, 0.0, 1.0));
	node.setPosition(4.0, (at * ROW + 2) as float32);
	scene.add(node);
	labels.push(node.scene.payloads[node.id.index]);
}

function init(): void {
	gfxSetup();
	setup2d();
	for (let i: int32 = 0; i < (EMOJI.length as int32); i++) { row(`${EMOJI[i]}H`, i); }
	row(`${PRIMARY_KEEPS}H`, EMOJI.length as int32);
	row(`${NO_TEXT_FACE_HAS}H`, (EMOJI.length as int32) + 1);
}

function drawnGlyphs(at: int32): Vec<LaidGlyph> {
	let drawn: Vec<LaidGlyph> = [];
	for (const g of labelTexts[labels[at]].layout.glyphs) {
		if (g.glyph != NO_GLYPH) { drawn.push(g); }
	}
	return drawn;
}

function colouredPixels(at: int32): int32 {
	let coloured: int32 = 0;
	for (let y: int32 = at * ROW; y < (at + 1) * ROW; y++) {
		for (let x: int32 = 0; x < WIDTH; x++) {
			const pixel = voidCapturePixel(0, x, y);
			const r = ((pixel >> 24) & 0xFF) as int32;
			const g = ((pixel >> 16) & 0xFF) as int32;
			const b = ((pixel >> 8) & 0xFF) as int32;
			if (Math.max(r, Math.max(g, b)) - Math.min(r, Math.min(g, b)) > CHROMA) {
				coloured += 1;
			}
		}
	}
	return coloured;
}

function judge(): void {
	const primary: int32 = fontFace(DEFAULT_FONT);
	let counts: string = "";
	for (let i: int32 = 0; i < (EMOJI.length as int32); i++) {
		const drawn = drawnGlyphs(i);
		check(drawn.length == 2, `${EMOJI[i]}H laid out as ${drawn.length} glyphs, not 2`);
		const emoji: LaidGlyph = drawn[0];
		check(drawn[1].face == primary, `the H after ${EMOJI[i]} left the bundled face`);
		const ink = glyphInkBox(emoji.face, emoji.glyph, SIZE);
		const inked: float32 = ink[2] - ink[0] - INK_PADDING;
		check(inked > 0.0, `${EMOJI[i]} has no ink`);
		check(emoji.advance >= inked * 0.85,
			`${EMOJI[i]} advances ${emoji.advance} px and is ${inked} px wide`);
		const coloured: int32 = colouredPixels(i);
		check(coloured > 0, `${EMOJI[i]} left no colour on the screen`);
		counts += ` ${EMOJI[i]} ${coloured}`;
	}
	const kept: int32 = EMOJI.length as int32;
	check(drawnGlyphs(kept)[0].face == primary, `${PRIMARY_KEEPS} left the bundled face`);
	check(colouredPixels(kept) == 0, `${PRIMARY_KEEPS} is drawn in colour`);
	check(drawnGlyphs(kept + 1)[0].face != primary, `${NO_TEXT_FACE_HAS} fell to the bundled face`);
	console.log(`PASS browserEmoji: coloured pixels${counts}`);
	voidCaptureExit(0);
}

function frame(): void {
	scene.present();
	frames += 1;
	if (frames < 3) { return; }
	check(voidCaptureBackend() != 0, "no readback backend");
	check(voidCaptureGrab(0) == 1, "the capture failed");
	judge();
}

voidRunConfigured(WIDTH, HEIGHT, 1, 0, init, frame);
