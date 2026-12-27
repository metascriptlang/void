// A letter taller than an atlas page is drawn from a texture of its own: inside its strokes the ink
// is full, between them there is none, and a small label beside it still reads the shared page.
import { gfxSetup } from "../../src/host/gpu";
import { setup2d } from "../../src/void2d/draw";
import { Scene2D, NodeRef, setPosition } from "../../src/void2d/node";
import { label } from "../../src/void2d/node/label";
import { add, present } from "../../src/void2d/scene";
import { GLYPH_PAGE_SIZE, GlyphTile, tile } from "../../src/void2d/glyphAtlas";
import { PlacedGlyph, glyphAtlas, labelTexts } from "../../src/void2d/labelText";
import { Color, rgba } from "../../src/void2d/types";
import {
	voidCaptureBackend, voidCaptureGrab, voidCapturePixel, voidCaptureExit,
} from "../capture/capture.h";
import { voidRunConfigured } from "../harness/window";

const WIDTH: int32 = 320;
const HEIGHT: int32 = 240;
const LETTER_PX: float32 = 1600.0;
const HALF_CROSSBAR: int32 = 40;

const scene: Scene2D = Scene2D.create(rgba(0.0, 0.0, 0.0, 1.0));
const WHITE: Color = rgba(1.0, 1.0, 1.0, 1.0);
const letter: NodeRef = scene.label("H", LETTER_PX, WHITE);
const small: NodeRef = scene.label("H", 24.0, WHITE);
let frames: int32 = 0;

function check(ok: boolean, what: string): void {
	if (!ok) {
		console.log(`FAIL bigGlyph: ${what}`);
		voidCaptureExit(1);
	}
}

function placedOf(node: NodeRef): PlacedGlyph {
	return labelTexts[node.scene.payloads[node.id.index]].placed[0];
}

function init(): void {
	gfxSetup();
	setup2d();
	scene.add(letter);
	scene.add(small);
	small.setPosition(8.0, 8.0);
}

// Puts the crossbar's middle at the middle of the window.
function centreCrossbar(): void {
	const p: PlacedGlyph = placedOf(letter);
	letter.setPosition(
		(WIDTH / 2) as float32 - p.x - p.w * 0.5, (HEIGHT / 2) as float32 - p.y - p.h * 0.5,
	);
}

function red(x: int32, y: int32): int32 { return ((voidCapturePixel(0, x, y) >> 24) & 0xFF) as int32; }

function judge(): void {
	const t: GlyphTile = glyphAtlas.tile(placedOf(letter).tile);
	check(t.height > GLYPH_PAGE_SIZE, `the letter is ${t.height} px tall, within a page`);
	const middle: int32 = red(WIDTH / 2, HEIGHT / 2);
	const inside: int32 = red(WIDTH - 4, HEIGHT / 2 + HALF_CROSSBAR);
	const below: int32 = red(WIDTH / 2, HEIGHT - 4);
	let smallInk: int32 = 0;
	for (let y: int32 = 8; y < 40; y++) {
		for (let x: int32 = 8; x < 40; x++) { if (red(x, y) > 128) { smallInk += 1; } }
	}
	console.log(`bigGlyph: ${t.width}x${t.height} tile, crossbar ${middle} ${inside}, ` +
		`under it ${below}, small letter ${smallInk} px`);
	check(middle == 255 && inside == 255, "the crossbar has holes");
	check(below == 0, "ink under the crossbar");
	check(smallInk > 40 && smallInk < 400, "the small letter beside it is not drawn");
	console.log("PASS bigGlyph: a letter taller than a page draws from a texture of its own");
	voidCaptureExit(0);
}

function frame(): void {
	scene.present();
	frames += 1;
	if (frames == 1) { centreCrossbar(); }
	if (frames < 4) { return; }
	check(voidCaptureBackend() != 0, "no readback backend");
	check(voidCaptureGrab(0) == 1, "the capture failed");
	judge();
}

voidRunConfigured(WIDTH, HEIGHT, 1, 0, init, frame);
