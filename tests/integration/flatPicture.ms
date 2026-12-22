import { gfxSetup } from "../../src/host/gpu";
import { ImageEntry, loadImage, releaseImage } from "../../src/assets/imageLoad";
import { ImageTexture, imageTexture, release } from "../../src/assets/imageTexture";
import { LoadState, settleLoads } from "../../src/loader/load";
import { setup2d } from "../../src/void2d/draw";
import { Scene2D, setScale, sprite } from "../../src/void2d/node";
import { create, present } from "../../src/void2d/scene";
import { rgba, tile } from "../../src/void2d/types";
import { voidCaptureBackend, voidCaptureExit, voidCaptureGrab, voidCapturePixel } from "../capture/capture.h";

@include("../../src/host/bridge.h");
extern function voidRunConfigured(
	w: int32, h: int32, sampleCount: int32, highDpi: int32,
	init: () => void, frame: () => void,
): void;

// Two texels of red over two of blue, drawn by void2d as high as the canvas: a loaded picture that is
// taken for a render target is drawn upside down where the GL origin is at the bottom.
const RED_OVER_BLUE = "data:image/png;base64,iVBORw0KGgoAAAANSUhEUgAAAAIAAAACCAIAAAD91JpzAAAAEUlEQVR42mP4z8AARAxg8j8AG/ID/Y4I1K8AAAAASUVORK5CYII=";
const WIDTH: int32 = 320;
const HEIGHT: int32 = 240;

let entry: ImageEntry = new ImageEntry(RED_OVER_BLUE);
let scene: Scene2D | null = null;
let picture: ImageTexture | null = null;
let frames: int32 = 0;
let done = false;

function finish(said: string, code: int32): void {
	console.log(said);
	done = true;
	voidCaptureExit(code);
}

function init(): void {
	gfxSetup();
	setup2d();
	if (voidCaptureBackend() == 0) { finish("FAIL flat picture: no capture backend", 1); return; }
	entry = loadImage(RED_OVER_BLUE);
}

function mount(): void {
	const made = imageTexture(entry);
	if (!made.ok) { finish(`FAIL flat picture: refused, ${made.error.toString()}`, 1); return; }
	const drawn = Scene2D.create(rgba(0.0, 0.0, 0.0, 1.0));
	drawn.add(drawn.sprite(tile(made.value.texture, 2.0, 2.0)).setScale((HEIGHT as float32) / 2.0));
	picture = made.value;
	scene = drawn;
}

function read(y: int32): string {
	const rgb: int64 = voidCapturePixel(0, HEIGHT / 2, y) >> 8;
	const red = (rgb >> 16) & 255;
	const blue = rgb & 255;
	return red > 200 && blue < 50 ? "red" : blue > 200 && red < 50 ? "blue" : `${rgb}`;
}

function frame(): void {
	const _waiting = settleLoads();
	if (done || entry.loadState() == LoadState.Pending) { return; }
	if (entry.state == LoadState.Failed) { finish(`FAIL flat picture: ${entry.error}`, 1); return; }
	if (scene === null) { mount(); }
	if (scene === null) { return; }
	scene.present();
	frames++;
	if (frames < 2) { return; }
	if (voidCaptureGrab(0) == 0) { finish("FAIL flat picture: readback failed", 1); return; }
	const top = read(HEIGHT / 8);
	const bottom = read(HEIGHT - HEIGHT / 8);
	picture!.release();
	entry.releaseImage();
	if (top != "red" || bottom != "blue") { finish(`FAIL flat picture: ${top} over ${bottom}, not red over blue`, 1); return; }
	finish("PASS flat picture: red over blue", 0);
}

voidRunConfigured(WIDTH, HEIGHT, 1, 0, init, frame);
