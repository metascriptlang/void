// What a particle's age and speed make of its angles, size, colour, sheet frame and custom data.

import { vec3 } from "../../math/math3d";
import { CustomDataMode, Range, TextureSheetAnimationModule } from "../asset";
import {
	DRAW_COLOR_LIFE, DRAW_COLOR_SPEED, DRAW_SIZE_LIFE, DRAW_SIZE_SPEED, DRAW_FRAME,
	DRAW_ROTATION_LIFE, DRAW_ROTATION_SPEED, DRAW_START_FRAME, SheetRows, rotationSign, sheetFrame,
	sheetTime, turned,
} from "../simBlocks";
import { sheetRows } from "../simTables";
import {
	BATCH, ColorBatch, CompiledMinMaxCurve, CurveMode, MinMaxGradient, ParticleColor, evaluateBatch,
	unitDraw,
} from "../curve";
import { CompiledCurves } from "../compiled";
import {
	AxesBatch, axesBatch, batchSize, readAxes, readColumn, writeAxes, writeColumn,
} from "../columnBatch";
import { Vec3f, Vec4f, vec3f, vec4f } from "../../shader/std";
import {
	MOVE_X, AGE, LIFETIME, START_SIZE_X, SIZE_X, ROT_X, START_R, START_G, START_B, START_A, COLOR_R,
	COLOR_G, COLOR_B, COLOR_A, FRAME, CUSTOM1_X, CUSTOM2_X, PENDING,
} from "../columns";
import { ParticleSystem, put } from "./state";
import { DRAW_CUSTOM } from "./draws";
import { saturate, within } from "./values";
import { KEPT_SPIN, KEPT_SIZE, KEPT_LIFE } from "./kept";

// What the curves of a batch's looks are read by; `us` and `rs` hold the times and the draws of the
// module that reads them now.
struct LooksBatch {
	seeds: uint32[BATCH];
	ages: float32[BATCH];
	tNs: float32[BATCH];
	speeds: float32[BATCH];
	us: float32[BATCH];
	rs: float32[BATCH];
}

// The angles, size, colour, sheet frame and custom data of every live particle at its age and
// speed.
export function writeLooks(ref sys: ParticleSystem, h: float32): void {
	const live: int32 = sys.count;
	const readsSpeed: boolean = sys.asset.rotationBySpeed.enabled || sys.asset.sizeBySpeed.enabled
		|| sys.asset.colorBySpeed.enabled || sys.asset.textureSheetAnimation.enabled;
	const noiseTurns: boolean = sys.asset.noise.enabled
		&& (sys.curves.noiseRotation.mode != CurveMode.Constant
			|| sys.curves.noiseRotation.scalar != 0.0);
	const turns: boolean = sys.asset.rotationOverLifetime.enabled
		|| sys.asset.rotationBySpeed.enabled || noiseTurns;
	let b: LooksBatch = {
		seeds: [0], ages: [0.0], tNs: [0.0], speeds: [0.0], us: [0.0], rs: [0.0],
	};
	for (let at = 0; at < live; at += BATCH) {
		const m: int32 = batchSize(live, at);
		readLooks(sys, at, m, b);
		if (readsSpeed) { readSpeeds(sys, at, m, b); }
		if (turns) { turnBatch(sys, at, m, h, b); }
		sizeBatch(sys, at, m, b);
		tintBatch(sys, at, m, b);
		if (sys.asset.textureSheetAnimation.enabled) {
			for (let k = 0; k < m; k++) {
				const frame = frameAt(sys, b.seeds[k], b.tNs[k], b.ages[k], b.speeds[k]);
				put(sys, FRAME, at + k, frame);
			}
		}
		for (let k = 0; sys.asset.customData.enabled && k < m; k++) {
			writeCustom(sys, at + k, false, b.tNs[k], b.seeds[k]);
			writeCustom(sys, at + k, true, b.tNs[k], b.seeds[k] + 1);
		}
		let born = sys.data[PENDING * sys.stride + at..PENDING * sys.stride + at + m];
		for (let k = 0; k < m; k++) { born[k] = -1.0; }
	}
}

@inline function readLooks(
	sys: Borrow<ParticleSystem>, at: int32, m: int32, ref b: LooksBatch,
): void {
	const seeds = sys.seeds[at..at + m];
	for (let k = 0; k < m; k++) { b.seeds[k] = seeds[k]; }
	readColumn(sys.data, sys.stride, AGE, at, m, b.ages);
	readColumn(sys.data, sys.stride, LIFETIME, at, m, b.tNs);
	for (let k = 0; k < m; k++) { b.tNs[k] = saturate(b.ages[k] / b.tNs[k]); }
}

@inline function readSpeeds(
	sys: Borrow<ParticleSystem>, at: int32, m: int32, ref b: LooksBatch,
): void {
	let move: AxesBatch = axesBatch();
	readAxes(sys.data, sys.stride, MOVE_X, at, m, move);
	for (let k = 0; k < m; k++) {
		b.speeds[k] = vec3(move.x[k], move.y[k], move.z[k]).length();
	}
}

// The draws of the module whose stream is `stream`.
@inline function draw(ref b: LooksBatch, stream: uint32, m: int32): void {
	for (let k = 0; k < m; k++) { b.rs[k] = unitDraw(b.seeds[k], stream); }
}

// Its times, for a module that reads its curves at the speed's place in `range`.
@inline function timeBySpeed(ref b: LooksBatch, range: Range, m: int32): void {
	for (let k = 0; k < m; k++) { b.us[k] = within(range, b.speeds[k]); }
}

// Turns the batch at `at` by the noise's spins, radians a second about z, and the angular
// velocities of rotation over lifetime and by speed, integrated per step.
function turnBatch(
	ref sys: ParticleSystem, at: int32, m: int32, h: float32, ref b: LooksBatch,
): void {
	const stride: int32 = sys.stride;
	let spin: AxesBatch = axesBatch();
	if (sys.asset.noise.enabled) { readColumn(sys.kept, stride, KEPT_SPIN, at, m, spin.z); }
	if (sys.asset.rotationOverLifetime.enabled) { spinOverLifetime(sys, at, m, b, spin); }
	if (sys.asset.rotationBySpeed.enabled) { spinBySpeed(sys, m, b, spin); }
	let dts: float32[BATCH] = [0.0];
	readColumn(sys.data, stride, PENDING, at, m, dts);
	let angles: AxesBatch = axesBatch();
	readAxes(sys.data, stride, ROT_X, at, m, angles);
	const flips: float32 = sys.asset.main.flipRotation;
	for (let k = 0; k < m; k++) {
		const turn: Vec3f = turned(
			vec3f(angles.x[k], angles.y[k], angles.z[k]), vec3f(spin.x[k], spin.y[k], spin.z[k]),
			flips > 0.0 ? rotationSign(b.seeds[k], flips) : 1.0, dts[k] >= 0.0 ? dts[k] : h,
		);
		angles.x[k] = turn.x;
		angles.y[k] = turn.y;
		angles.z[k] = turn.z;
	}
	writeAxes(sys.data, stride, ROT_X, at, m, angles);
}

function spinOverLifetime(
	sys: Borrow<ParticleSystem>, at: int32, m: int32, ref b: LooksBatch, ref spin: AxesBatch,
): void {
	const c: Borrow<CompiledCurves> = sys.curves;
	let by: float32[BATCH] = [0.0];
	if (sys.kept.length > 0) {
		readColumn(sys.kept, sys.stride, KEPT_LIFE, at, m, b.us);
	} else {
		for (let k = 0; k < m; k++) { b.us[k] = b.tNs[k]; }
	}
	draw(b, DRAW_ROTATION_LIFE, m);
	evaluateBatch(c.rotationZ, b.us, b.rs, m, by);
	for (let k = 0; k < m; k++) { spin.z[k] = spin.z[k] + by[k]; }
	if (!sys.asset.rotationOverLifetime.separateAxes) { return; }
	evaluateBatch(c.rotationX, b.us, b.rs, m, spin.x);
	evaluateBatch(c.rotationY, b.us, b.rs, m, spin.y);
}

function spinBySpeed(
	sys: Borrow<ParticleSystem>, m: int32, ref b: LooksBatch, ref spin: AxesBatch,
): void {
	const c: Borrow<CompiledCurves> = sys.curves;
	let by: float32[BATCH] = [0.0];
	draw(b, DRAW_ROTATION_SPEED, m);
	timeBySpeed(b, sys.asset.rotationBySpeed.range, m);
	evaluateBatch(c.rotationBySpeedZ, b.us, b.rs, m, by);
	for (let k = 0; k < m; k++) { spin.z[k] = spin.z[k] + by[k]; }
	if (!sys.asset.rotationBySpeed.separateAxes) { return; }
	evaluateBatch(c.rotationBySpeedX, b.us, b.rs, m, by);
	for (let k = 0; k < m; k++) { spin.x[k] = spin.x[k] + by[k]; }
	evaluateBatch(c.rotationBySpeedY, b.us, b.rs, m, by);
	for (let k = 0; k < m; k++) { spin.y[k] = spin.y[k] + by[k]; }
}

function sizeBatch(ref sys: ParticleSystem, at: int32, m: int32, ref b: LooksBatch): void {
	const stride: int32 = sys.stride;
	const c: Borrow<CompiledCurves> = sys.curves;
	let size: AxesBatch = axesBatch();
	readAxes(sys.data, stride, START_SIZE_X, at, m, size);
	if (sys.asset.noise.enabled) {
		const swells = sys.kept[KEPT_SIZE * stride + at..KEPT_SIZE * stride + at + m];
		for (let k = 0; k < m; k++) {
			size.x[k] = size.x[k] * swells[k];
			size.y[k] = size.y[k] * swells[k];
			size.z[k] = size.z[k] * swells[k];
		}
	}
	if (sys.asset.sizeOverLifetime.enabled) {
		draw(b, DRAW_SIZE_LIFE, m);
		scaleBatch(
			c.sizeX, c.sizeY, c.sizeZ, sys.asset.sizeOverLifetime.separateAxes, b.tNs, b.rs, m,
			size,
		);
	}
	if (sys.asset.sizeBySpeed.enabled) {
		draw(b, DRAW_SIZE_SPEED, m);
		timeBySpeed(b, sys.asset.sizeBySpeed.range, m);
		scaleBatch(
			c.sizeBySpeedX, c.sizeBySpeedY, c.sizeBySpeedZ, sys.asset.sizeBySpeed.separateAxes,
			b.us, b.rs, m, size,
		);
	}
	writeAxes(sys.data, stride, SIZE_X, at, m, size);
}

// Scales `size` by three curves, or by `x` along every axis unless they are `separate`.
function scaleBatch(
	x: Borrow<CompiledMinMaxCurve>, y: Borrow<CompiledMinMaxCurve>, z: Borrow<CompiledMinMaxCurve>,
	separate: boolean, ts: Borrow<float32[BATCH]>, rs: Borrow<float32[BATCH]>, m: int32,
	ref size: AxesBatch,
): void {
	let by: float32[BATCH] = [0.0];
	evaluateBatch(x, ts, rs, m, by);
	for (let k = 0; k < m; k++) { size.x[k] = size.x[k] * by[k]; }
	if (separate) { evaluateBatch(y, ts, rs, m, by); }
	for (let k = 0; k < m; k++) { size.y[k] = size.y[k] * by[k]; }
	if (separate) { evaluateBatch(z, ts, rs, m, by); }
	for (let k = 0; k < m; k++) { size.z[k] = size.z[k] * by[k]; }
}

function tintBatch(ref sys: ParticleSystem, at: int32, m: int32, ref b: LooksBatch): void {
	const stride: int32 = sys.stride;
	let color: ColorBatch = { r: [0.0], g: [0.0], b: [0.0], a: [0.0] };
	readColumn(sys.data, stride, START_R, at, m, color.r);
	readColumn(sys.data, stride, START_G, at, m, color.g);
	readColumn(sys.data, stride, START_B, at, m, color.b);
	readColumn(sys.data, stride, START_A, at, m, color.a);
	if (sys.asset.colorOverLifetime.enabled) {
		draw(b, DRAW_COLOR_LIFE, m);
		multiplyColor(sys.asset.colorOverLifetime.color, b.tNs, b.rs, m, color);
	}
	if (sys.asset.colorBySpeed.enabled) {
		draw(b, DRAW_COLOR_SPEED, m);
		timeBySpeed(b, sys.asset.colorBySpeed.range, m);
		multiplyColor(sys.asset.colorBySpeed.color, b.us, b.rs, m, color);
	}
	writeColumn(sys.data, stride, COLOR_R, at, m, color.r);
	writeColumn(sys.data, stride, COLOR_G, at, m, color.g);
	writeColumn(sys.data, stride, COLOR_B, at, m, color.b);
	writeColumn(sys.data, stride, COLOR_A, at, m, color.a);
}

function multiplyColor(
	by: Borrow<MinMaxGradient>, ts: Borrow<float32[BATCH]>, rs: Borrow<float32[BATCH]>, m: int32,
	ref color: ColorBatch,
): void {
	let tint: ColorBatch = { r: [0.0], g: [0.0], b: [0.0], a: [0.0] };
	evaluateBatch(by, ts, rs, m, tint);
	for (let k = 0; k < m; k++) {
		color.r[k] = color.r[k] * tint.r[k];
		color.g[k] = color.g[k] * tint.g[k];
		color.b[k] = color.b[k] * tint.b[k];
		color.a[k] = color.a[k] * tint.a[k];
	}
}

// Texture Sheet Animation: the frame over lifetime, by speed or at a frame rate, offset by the
// start frame and confined to one row in SingleRow mode.
function frameAt(
	sys: ParticleSystem, seed: uint32, tN: float32, age: float32, speed: float32,
): float32 {
	const c: Borrow<CompiledCurves> = sys.curves;
	const module: Borrow<TextureSheetAnimationModule> = sys.asset.textureSheetAnimation;
	const sheet: SheetRows = sheetRows(module);
	return sheetFrame(
		sheet, seed,
		c.frameOverTime.evaluate(sheetTime(tN, sheet.mode.y), unitDraw(seed, DRAW_FRAME)),
		c.startFrame.evaluate(0.0, unitDraw(seed, DRAW_START_FRAME)), age, speed,
	);
}

// Custom data stream one, or two when `second`.
function writeCustom(
	ref sys: ParticleSystem, i: int32, second: boolean, tN: float32, seed: uint32,
): void {
	const mode: CustomDataMode = second
		? sys.asset.customData.second.mode : sys.asset.customData.first.mode;
	if (mode == CustomDataMode.Disabled) { return; }
	const c: Borrow<CompiledCurves> = sys.curves;
	const r: float32 = unitDraw(seed, DRAW_CUSTOM);
	const first: int32 = second ? CUSTOM2_X : CUSTOM1_X;
	let v: Vec4f = vec4f(0.0, 0.0, 0.0, 0.0);
	if (mode == CustomDataMode.Color) {
		const color: ParticleColor = second
			? sys.asset.customData.second.color.evaluate(tN, r)
			: sys.asset.customData.first.color.evaluate(tN, r);
		v = vec4f(color.r, color.g, color.b, color.a);
	} else if (second) {
		v = vec4f(
			c.custom2X.evaluate(tN, r), c.custom2Y.evaluate(tN, r), c.custom2Z.evaluate(tN, r),
			c.custom2W.evaluate(tN, r),
		);
	} else {
		v = vec4f(
			c.custom1X.evaluate(tN, r), c.custom1Y.evaluate(tN, r), c.custom1Z.evaluate(tN, r),
			c.custom1W.evaluate(tN, r),
		);
	}
	put(sys, first, i, v.x);
	put(sys, first + 1, i, v.y);
	put(sys, first + 2, i, v.z);
	put(sys, first + 3, i, v.w);
}
