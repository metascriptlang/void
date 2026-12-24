// A target cleared to a colour and read back without waiting, on every web build of the views page.

import {
	LoadAction, PixelFormat, ReadState, TextureRead, doorFinishRead, doorStartRead,
} from "../gpu/doorGpu";
import { endPass, formatRenderable } from "../gpu/door";
import { NO_DEPTH, RenderTarget, beginPass } from "../gpu/target";

const WIDTH: int32 = 3;
const HEIGHT: int32 = 2;

struct Waiting {
	name: string;
	read: TextureRead;
	ended: boolean;
}

let reads: Waiting[] = [];

function start(name: string, format: PixelFormat): void {
	const target: RenderTarget = RenderTarget.allocate(WIDTH, HEIGHT, format, false);
	beginPass([target.asColor(LoadAction.Clear, { x: 1.0, y: 0.6, z: 0.2, w: 1.0 })], NO_DEPTH);
	endPass();
	reads.push({ name, read: doorStartRead(target.image, 0, 0, WIDTH, HEIGHT), ended: false });
	target.close();
}

export function startReadBack(): void {
	start("rgba8", PixelFormat.Rgba8);
	if (formatRenderable(PixelFormat.Bgra8)) { start("bgra8", PixelFormat.Bgra8); }
}

// Called each frame.
export function settleReadBack(): void {
	for (let k: int32 = 0; k < (reads.length as int32); k++) {
		if (!reads[k].ended) { reads[k].ended = settled(reads[k]); }
	}
}

function settled({ name, read }: Waiting): boolean {
	let texels: Vec<uint8> = new Array(WIDTH * HEIGHT * 4);
	const state: ReadState = doorFinishRead(read, texels);
	if (state == ReadState.Pending) { return false; }
	let right: boolean = state == ReadState.Done;
	for (let at: int32 = 0; right && at < WIDTH * HEIGHT * 4; at += 4) {
		right = texels[at] == 255 && texels[at + 1] == 153 && texels[at + 2] == 51 && texels[at + 3] == 255;
	}
	console.log(`views: ${name} target read back ${right}`);
	return true;
}
