// Void — browser host-view entry: each view clears to a colour whose last channel only init writes.
// The page starts and stops views itself: Module.voidStart(canvas) starts one and returns its stop
// (docs/EMBED.md "Web").

import { embedRegister, setViewSampleCount } from "../host/gpu";
import { asset } from "../loader/asset";
import { Scene2D, setFont } from "../void2d/node";
import { close } from "../void2d/scene";
import { DEFAULT_FONT, fontFace } from "../void2d/font";
import { loadFont } from "../void2d/fontLoad";
import { textWidth } from "../void2d/render";
import { rgba } from "../void2d/types";
import { beginScreenPassWith, endPass, commit } from "../gpu/door";
import { settleReadBack, startReadBack } from "./webReadBack";
import { loadImage, releaseImage } from "../assets/imageLoad";
import { imageTexture, release } from "../assets/imageTexture";
import { asView } from "../gpu/texture";
import { ImageId, NO_VIEW } from "../gpu/handles";

when (webgl2) {
	import { doorReadTexture } from "../gpu/doorGpu.ms";
	import { sizeOnDevice } from "../gpu/texture";

	// Whether the texel is bright in the channel `high` and dark in `low`.
	function texelShows(image: ImageId, x: int32, y: int32, high: int32, low: int32): boolean {
		let texel: Vec<uint8> = new Array(4);
		return doorReadTexture(image, x, y, 1, 1, texel) == 1 && texel[high] > 200 &&
			texel[low] < 50;
	}
}

const RED: int32 = 0;
const GREEN: int32 = 1;
const BLUE: int32 = 2;

let clear: Vec<float32> = [0.1, 0.4];

function init(): void {
	if (clear.length == 2) { clear.push(0.9); }
	startReadBack();
	measureText();
	showPictures();
}

// A picture longer than a texture is drawn smaller, and a phone's picture stands upright.
async function showPictures(): Promise<void> {
	const wide = loadImage(asset("../../tests/fixtures/png/wide20000.png"));
	const phone = loadImage(asset("../../tests/fixtures/jpeg/phoneOnSide.jpg"));
	await wide.loaded;
	await phone.loaded;
	const made = imageTexture(wide);
	if (!made.ok) { console.log("views: the wide picture was refused"); return; }
	const texture = made.value.texture;
	let shown = texture.asView() != NO_VIEW && texture.width == 20000;
	when (webgl2) {
		const held = sizeOnDevice(wide.width, wide.height);
		shown = shown && texelShows(texture.image, 0, 0, RED, BLUE) &&
			texelShows(texture.image, held.width - 1, 0, BLUE, RED) &&
			texelShows(texture.image, 0, held.height - 1, GREEN, RED);
	}
	console.log(`views: wide picture shown ${shown}`);
	console.log(`views: phone picture shown ${phone.width == 16 && phone.height == 24}`);
	made.value.release();
	wide.releaseImage();
	phone.releaseImage();
}

// Init measures text, so the default font is there before a view starts, and a font that arrives
// while views run changes what a label measures.
async function measureText(): Promise<void> {
	const scene = Scene2D.create(rgba(0.0, 0.0, 0.0, 1.0));
	const label = scene.label("Views", 24.0, rgba(1.0, 1.0, 1.0, 1.0));
	console.log(`views: default font measured ${label.textWidth() > 0.0}`);
	const entry = loadFont(asset("../../tests/fonts/cascadiaSubset.ttf"));
	label.setFont(entry.font);
	const before = label.textWidth();
	await entry.loaded;
	console.log(`views: loaded font measured ${label.textWidth() != before && fontFace(entry.font) != fontFace(DEFAULT_FONT)}`);
	scene.close();
}

function frame(): void {
	settleReadBack();
	beginScreenPassWith(clear[0], clear[1], clear[2], 1.0);
	endPass();
	commit();
}

setViewSampleCount(4);
embedRegister(init, frame);
