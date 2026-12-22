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

let clear: Vec<float32> = [0.1, 0.4];

function init(): void {
	if (clear.length == 2) clear.push(0.9);
	measureText();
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
	beginScreenPassWith(clear[0], clear[1], clear[2], 1.0);
	endPass();
	commit();
}

setViewSampleCount(4);
embedRegister(init, frame);
