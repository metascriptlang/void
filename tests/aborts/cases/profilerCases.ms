// flags: -d:voidProfiler
// expect overlayNoGlyph: void2d profiler overlay: the 5x7 font has no glyph for 'c'
import "../../../src/host/gpu";
import { argv } from "std/process";
import { OverlayMode } from "../../../src/void2d/profiler";
import { OverlayInk, layoutOverlay } from "../../../src/void2d/profilerOverlay";

function run(name: string): void {
	if (name == "overlayNoGlyph") {
		const layout = layoutOverlay({
			mode: OverlayMode.Minimal,
			rows: [{ left: [{ text: "cur 1.0 MS", ink: OverlayInk.Text }], right: "" }],
			paces: [],
			draws: [],
		});
		console.log(`laid out ${layout.rects.length} rects with a character that has no glyph`);
	} else {
		console.log(`no case named '${name}'`);
		process.exit(2);
	}
	console.log(`${name} returned`);
}

run((argv.length as int32) > 1 ? argv[1] : "");
