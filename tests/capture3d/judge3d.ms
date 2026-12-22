// Judges the frames tests/capture3d/captures.ms wrote; a directory holds frame_<n>.ppm.
//   golden <backend> <baseline> <dir>   against tests/golden3d/d3d12: byte for byte or a listed budget
//                                       on d3d12, METAL_MOVES elsewhere
//   same <dir> <dir> <n>...             the named frames are byte-identical
//   grey <plain> <greyed>               the greyed ground is the plain one's linear light, scaled
//   flame <forward>                     the flame's texel colours reach the frame unchanged
//   anchor <forward> <anchored>         a bottom-left anchor moves the flame right by one shift
//   hud <campfire> <over> <under>       the HUD changes only its own pixels, and by its own colours

import { ensureDir } from "std/fs";
import { argv, exit } from "std/process";
import {
	FLAME_BODY,
	FLAME_CORE,
	FLAME_EDGE,
	GROUND,
	Texel,
} from "../../src/examples/campfireColours";
import { colorSaturated, identity } from "../../src/math/math3d";
import { Verdict, judgeLoaded, readPendingBudgets } from "../golden/judge";
import {
	voidPngDiff,
	voidPngDiffOverOne,
	voidPngHeight,
	voidPngLoad,
	voidPngPixel,
	voidPngWidth,
	voidPngWriteDiffMask,
} from "../golden/pngio.h";
import { GREY_GROUND } from "./greyGround";

const GOLDEN = "tests/golden3d/d3d12";
const MASKS = "out/golden3d";
const FRAMES = ["1", "6", "11", "16"];
const FLAME: Texel[] = [FLAME_CORE, FLAME_BODY, FLAME_EDGE];
const CLIPPED: float64 = 0.999;
const RATIO_TOLERANCE: float64 = 0.006;
// The pixels Metal may draw more than one level off: a thin blade or an outline lands on the next art
// texel on another rasterizer. The largest count of the four frames, 2026-12-23, rounded up; a frame
// without its particles or with a stone unturned moves more, and a scene not named here moves none.
const METAL_MOVES: Record<string, int32> = {
	before: 5700,
	m3palette: 3300,
	m3preview: 3450,
	m3direct: 3700,
	m3depth: 3900,
	m6spin: 5700,
	m11look: 3900,
	m11particles: 5700,
	m12greydirect: 3700,
	m12greypalette: 3300,
	m14forward: 3450,
	m16anchor: 3450,
	m22textured: 30,
	m22texturedoutline: 280,
	m22texturedpixelart: 30,
};

interface Box {
	left: int32;
	right: int32;
	top: int32;
	bottom: int32;
}

const BAR: Box = { left: 40, right: 360, top: 40, bottom: 72 };
const PANEL: Box = { left: 40, right: 1240, top: 600, bottom: 690 };

let failures = 0;

function fail(message: string): void {
	console.log(`FAIL ${message}`);
	failures += 1;
}

function load(slot: int32, file: string): void {
	if (voidPngLoad(slot, file) == 0) {
		console.log(`FAIL ${file} is missing or unreadable`);
		exit(1);
	}
}

function loadFrames(frame: string, under: string, over: string): void {
	load(0, `${under}/frame_${frame}.ppm`);
	load(1, `${over}/frame_${frame}.ppm`);
	if (voidPngWidth(0) != voidPngWidth(1) || voidPngHeight(0) != voidPngHeight(1)) {
		console.log(`FAIL frame ${frame}: ${under} and ${over} differ in size`);
		exit(1);
	}
}

function nearly(key: string, allowed: int32, mask: string): void {
	if (voidPngDiff() < 0) {
		fail(`${key}: the golden and the capture differ in size`);
		return;
	}
	const moved = voidPngDiffOverOne();
	if (moved > allowed) {
		voidPngWriteDiffMask(mask);
		fail(`${key}: ${moved} px are more than one level off, ${allowed} may be`);
		return;
	}
	console.log(`PASS ${key}: ${moved} px are more than one level off, ${allowed} may be`);
}

function golden(backend: string, baseline: string, dir: string): void {
	if (!ensureDir(MASKS).ok) {
		fail(`cannot make ${MASKS}`);
	}
	const budgets = readPendingBudgets("golden3d:");
	if (budgets.malformed > 0) {
		fail(`${budgets.malformed} unreadable golden3d rows`);
	}
	for (const frame of FRAMES) {
		const key = `${baseline}_${frame}`;
		load(0, `${GOLDEN}/${key}.png`);
		load(1, `${dir}/frame_${frame}.ppm`);
		const mask = `${MASKS}/${key}.${backend}.diff.png`;
		if (backend != "d3d12") {
			nearly(key, METAL_MOVES[baseline] ?? 0, mask);
			continue;
		}
		const verdict = judgeLoaded(key, key, false, budgets.rows, mask);
		if (verdict == Verdict.Fail) {
			failures += 1;
		}
	}
}

function same(first: string, second: string, frames: string[]): void {
	for (const frame of frames) {
		loadFrames(frame, first, second);
		const differ = voidPngDiff();
		if (differ != 0) {
			fail(
				`frame ${frame}: ${differ} pixels differ between two captures that draw one picture`,
			);
		}
	}
	if (frames.length == 0) {
		fail("same names no frame");
	}
}

function decoded(value: float64): float64 {
	return value <= 0.04045
		? value * 0.0773993808
		: Math.pow(value * 0.9478672986 + 0.0521327014, 2.4);
}

function encoded(value: float64): float64 {
	return value <= 0.0031308 ? value * 12.92 : 1.055 * Math.pow(value, 0.41666) - 0.055;
}

function grey(plain: string, greyed: string): void {
	const m = identity().colorSaturated(GREY_GROUND);
	const r = GROUND.red as float64;
	const g = GROUND.green as float64;
	const b = GROUND.blue as float64;
	const ratios: float64[] = [
		decoded(r * m.m11 + g * m.m21 + b * m.m31) / decoded(r),
		decoded(r * m.m12 + g * m.m22 + b * m.m32) / decoded(g),
		decoded(r * m.m13 + g * m.m23 + b * m.m33) / decoded(b),
	];
	// Per byte and channel: the scaled linear light, and what it encodes to.
	const scaled = ratios.map((ratio: float64): float64[] =>
		Array.from({ length: 256 }, (_: unknown, v: number): float64 => decoded(v / 255.0) * ratio),
	);
	const predicted = scaled.map((row: float64[]): float64[] => row.map(encoded));
	for (const frame of FRAMES) {
		loadFrames(frame, plain, greyed);
		let ground = 0;
		let clipped = 0;
		let off = 0;
		for (let y = 0; y < voidPngHeight(0); y++) {
			for (let x = 0; x < voidPngWidth(0); x++) {
				let changed = false;
				let clips = false;
				let misses = false;
				for (let c = 0; c < 3; c++) {
					const before = voidPngPixel(0, x, y, c);
					const after = voidPngPixel(1, x, y, c);
					changed = changed || before != after;
					clips = clips || scaled[c][before] >= CLIPPED || before / 255.0 >= CLIPPED;
					misses =
						misses || Math.abs(predicted[c][before] - after / 255.0) > RATIO_TOLERANCE;
				}
				if (!changed) {
					continue;
				}
				ground += 1;
				clipped += clips ? 1 : 0;
				off += misses && !clips ? 1 : 0;
			}
		}
		if (ground == clipped) {
			fail(`frame ${frame}: ${ground} ground pixels changed, ${clipped} of them clip at 255`);
		}
		if (off != 0) {
			fail(
				`frame ${frame}: ${off} of ${ground} ground pixels are not the scaled linear light`,
			);
		}
		console.log(`frame ${frame}: ${ground} ground pixels, ${clipped} clipped, ${off} off`);
	}
}

function isTexel(slot: int32, x: int32, y: int32, texel: Texel): boolean {
	return (
		voidPngPixel(slot, x, y, 0) == texel.red &&
		voidPngPixel(slot, x, y, 1) == texel.green &&
		voidPngPixel(slot, x, y, 2) == texel.blue
	);
}

function flame(forward: string): void {
	for (const frame of FRAMES) {
		load(0, `${forward}/frame_${frame}.ppm`);
		for (const texel of FLAME) {
			let count = 0;
			for (let y = 0; y < voidPngHeight(0); y++) {
				for (let x = 0; x < voidPngWidth(0); x++) {
					count += isTexel(0, x, y, texel) ? 1 : 0;
				}
			}
			const name = `rgb(${texel.red}, ${texel.green}, ${texel.blue})`;
			console.log(`frame ${frame}: ${count} pixels of ${name}`);
			if (count == 0) {
				fail(`frame ${frame} has no pixel of the flame's ${name}`);
			}
		}
	}
}

function flameBox(slot: int32): Box | null {
	const box: Box = { left: voidPngWidth(slot), right: -1, top: voidPngHeight(slot), bottom: -1 };
	for (let y = 0; y < voidPngHeight(slot); y++) {
		for (let x = 0; x < voidPngWidth(slot); x++) {
			if (FLAME.some((texel: Texel): boolean => isTexel(slot, x, y, texel))) {
				box.left = Math.min(box.left, x);
				box.right = Math.max(box.right, x);
				box.top = Math.min(box.top, y);
				box.bottom = Math.max(box.bottom, y);
			}
		}
	}
	return box.right < 0 ? null : box;
}

function anchor(forward: string, anchored: string): void {
	for (const frame of FRAMES) {
		loadFrames(frame, forward, anchored);
		const from = flameBox(0);
		const to = flameBox(1);
		if (from == null || to == null) {
			fail(`frame ${frame}: the flame's texels are not in both frames`);
			continue;
		}
		const left = to.left - from.left;
		const right = to.right - from.right;
		console.log(`frame ${frame}: the flame's edges moved by ${left} and ${right}`);
		if (from.top != to.top || from.bottom != to.bottom) {
			fail(`frame ${frame}: the flame's rows moved`);
		}
		if (left <= 0 || right <= 0 || Math.abs(left - right) > 1) {
			fail(`frame ${frame}: the flame's edges did not move right by one shift`);
		}
	}
}

function inside(box: Box, x: int32, y: int32): boolean {
	return x >= box.left && x < box.right && y >= box.top && y < box.bottom;
}

interface HudMisses {
	outside: int32;
	bar: int32;
	panel: int32;
}

// Slot 0 is the campfire alone and slot 1 the campfire with the HUD: a yellow bar, and black at half
// alpha, which leaves half of what lies under it to within the GPU's rounding.
function hudMisses(): HudMisses {
	const misses: HudMisses = { outside: 0, bar: 0, panel: 0 };
	const yellow: Texel = { red: 255, green: 255, blue: 0 };
	for (let y = 0; y < voidPngHeight(0); y++) {
		for (let x = 0; x < voidPngWidth(0); x++) {
			if (inside(BAR, x, y)) {
				misses.bar += isTexel(1, x, y, yellow) ? 0 : 1;
				continue;
			}
			const covered = inside(PANEL, x, y);
			let wrong = false;
			for (let c = 0; c < 3; c++) {
				const under = voidPngPixel(0, x, y, c);
				const over = voidPngPixel(1, x, y, c);
				wrong = wrong || (covered ? Math.abs(over - under / 2.0) > 1.0 : over != under);
			}
			if (wrong && covered) {
				misses.panel += 1;
			} else if (wrong) {
				misses.outside += 1;
			}
		}
	}
	return misses;
}

function hud(campfire: string, over: string, under: string): void {
	for (const frame of FRAMES) {
		loadFrames(frame, campfire, over);
		const misses = hudMisses();
		if (misses.outside + misses.bar + misses.panel != 0) {
			fail(
				`frame ${frame}: wrong pixels: ${misses.outside} outside the HUD, ` +
					`${misses.bar} in its bar, ${misses.panel} in its panel`,
			);
		}
		loadFrames(frame, campfire, under);
		if (hudMisses().bar == 0) {
			fail(`frame ${frame}: the control, the campfire drawn over the HUD, passed`);
		}
	}
}

function run(words: string[]): void {
	const rule = words[0] ?? "";
	const wanted: int32 = match (rule) {
		"golden" => 4,
		"same" => words.length,
		"grey" => 3,
		"flame" => 2,
		"anchor" => 3,
		"hud" => 4,
		_ => -1,
	};
	if (words.length != wanted || words.length < 2) {
		console.log(`FAIL judge3d cannot read: ${words.join(" ")}`);
		exit(1);
	}
	match (rule) {
		"golden" => golden(words[1], words[2], words[3]),
		"same" => same(words[1], words[2], words.slice(3)),
		"grey" => grey(words[1], words[2]),
		"flame" => flame(words[1]),
		"anchor" => anchor(words[1], words[2]),
		_ => hud(words[1], words[2], words[3]),
	};
}

run(argv.slice(1));
console.log(`judge3d: ${failures} failures`);
exit(failures == 0 ? 0 : 1);
