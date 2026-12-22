// A palette leaves a real frame a couple of dozen colours, so the count alone cannot tell it from a
// blank one; a blank frame is one colour over nearly every pixel. Not a comparison with a baseline.
import { argv, exit } from "std/process";
import { voidPngHeight, voidPngLoad, voidPngPixel, voidPngWidth } from "../golden/pngio.h";

const FEWEST_COLOURS = 8;
const LARGEST_SHARE = 90;

function main(): void {
	const file = argv[argv.length - 1];
	if (voidPngLoad(0, file) == 0) {
		console.log(`FAIL device frame: ${file} is not a readable PNG`);
		exit(1);
	}
	const width = voidPngWidth(0);
	const height = voidPngHeight(0);
	const pixels = new Map<int32, int32>();
	let largest: int32 = 0;
	for (let y = 0; y < height; y++) {
		for (let x = 0; x < width; x++) {
			const colour: int32 = voidPngPixel(0, x, y, 0) * 65536 +
				voidPngPixel(0, x, y, 1) * 256 + voidPngPixel(0, x, y, 2);
			const count: int32 = (pixels.get(colour) ?? 0) + 1;
			pixels.set(colour, count);
			if (count > largest) { largest = count; }
		}
	}
	const share = (100.0 * (largest as float64)) / ((width * height) as float64);
	const right = pixels.size >= FEWEST_COLOURS && share <= LARGEST_SHARE;
	console.log(`${right ? "PASS" : "FAIL"} device frame: ${pixels.size} colours, ` +
		`the largest over ${share.toFixed(1)}% of ${width}x${height}`);
	exit(right ? 0 : 1);
}

main();
