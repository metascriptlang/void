import { FLAME_BODY, FLAME_CORE, FLAME_EDGE, Texel } from "../campfireColours";
import { nextRandom } from "./random";

export const ATLAS_CELLS: int32 = 4;
export const TUFT_CELL: int32 = 16;
export const FLAME_FRAMES: int32 = 4;
export const FLAME_CELL_WIDTH: int32 = 16;
const FLAME_CELL_HEIGHT: int32 = 20;

export struct Atlas {
	pixels: Vec<uint32>;
	width: int32;
	height: int32;
}

function blank(this typeof Atlas, width: int32, height: int32): Atlas {
	return { pixels: new Array(width * height), width: width, height: height };
}

function put(this ref atlas: Atlas, x: int32, y: int32, texel: Texel): void {
	atlas.pixels[y * atlas.width + x] = (0xFF000000 as uint32) |
		((texel.blue as uint32) << (16 as uint32)) |
		((texel.green as uint32) << (8 as uint32)) |
		(texel.red as uint32);
}

export function tuftAtlas(): Atlas {
	let atlas: Atlas = Atlas.blank(TUFT_CELL * ATLAS_CELLS, TUFT_CELL);
	for (let variant = 0; variant < ATLAS_CELLS; variant++) {
		const cellLeft: int32 = variant * TUFT_CELL;
		const bladeCount: int32 = 5 + variant;
		for (let blade = 0; blade < bladeCount; blade++) {
			const rootX: float32 = 4.0 + nextRandom() * 8.0;
			const bladeHeight: int32 = 6 + ((nextRandom() * 9.0) as int32);
			const lean: float32 = (rootX - 8.0) * 0.14 + (nextRandom() - 0.5) * 0.4;
			for (let step = 0; step < bladeHeight; step++) {
				const offset: int32 = (rootX + lean * (step as float32)) as int32;
				// The `as int32` is not decoration: Math.min/max answer float64 and the narrowing
				// is an error, so without it this file does not compile. It used to be applied
				// only by the gate's sed, which meant the example built in out/tmp and nowhere
				// else — the `entries` stage now builds what it blesses.
				const clamped: int32 = (Math.max(0, Math.min(TUFT_CELL - 1, offset)) as int32);
				const shade: int32 = 120 + (135 * step) / bladeHeight;
				atlas.put(
					cellLeft + clamped,
					atlas.height - 1 - step,
					{ red: shade, green: shade, blue: shade },
				);
			}
		}
	}
	return atlas;
}

function flameTexel(spread: float32, rise: float32): Texel {
	if (spread < 0.45 && rise < 0.6) { return FLAME_CORE; }
	return spread < 0.75 ? FLAME_BODY : FLAME_EDGE;
}

export function flameAtlas(): Atlas {
	const height: int32 = FLAME_CELL_HEIGHT;
	let atlas: Atlas = Atlas.blank(FLAME_CELL_WIDTH * FLAME_FRAMES, height);
	for (let frame = 0; frame < FLAME_FRAMES; frame++) {
		const cellLeft: int32 = frame * FLAME_CELL_WIDTH;
		const sway: float32 = (nextRandom() - 0.5) * 2.0;
		for (let y = 0; y < height; y++) {
			const rise: float32 = ((height - 1 - y) as float32) / ((height - 1) as float32);
			const halfWidth: float32 =
				5.5 * (1.0 - rise) * (1.1 - 0.3 * rise) + (nextRandom() - 0.5) * 1.2;
			if (halfWidth < 0.5) { continue; }
			const center: float32 = 8.0 + sway * rise * rise * 3.0;
			for (let x = 0; x < FLAME_CELL_WIDTH; x++) {
				const off: float32 = (x as float32) + 0.5 - center;
				const spread: float32 = (Math.abs(off) as float32) / halfWidth;
				if (spread >= 1.0) { continue; }
				atlas.put(cellLeft + x, y, flameTexel(spread, rise));
			}
		}
	}
	return atlas;
}
