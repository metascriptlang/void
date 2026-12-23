import { vec3 } from "../../math/math3d";
import { ParticleSystemAsset, CustomDataMode, TextureSheetAnimationModule } from "../asset";
import {
	DRAW_COLOR_LIFE, DRAW_COLOR_SPEED, DRAW_SIZE_LIFE, DRAW_SIZE_SPEED, DRAW_FRAME,
	DRAW_ROTATION_LIFE, DRAW_ROTATION_SPEED, DRAW_START_FRAME, SheetRows, rotationSign, sheetFrame,
	sheetTime, turned,
} from "../simBlocks";
import { sheetRows } from "../simTables";
import { BATCH, ColorBatch, ParticleColor, CurveMode, evaluateBatch, unitDraw } from "../curve";
import { CompiledCurves } from "../compiled";
import { batchSize } from "../columnBatch";
import { Vec3f, Vec4f, vec3f, vec4f } from "../../shader/std";
import {
	MOVE_X, MOVE_Y, MOVE_Z, AGE, LIFETIME, START_SIZE_X, START_SIZE_Y, START_SIZE_Z, SIZE_X, SIZE_Y,
	SIZE_Z, ROT_X, ROT_Y, ROT_Z, START_R, START_G, START_B, START_A, COLOR_R, COLOR_G, COLOR_B,
	COLOR_A, FRAME, CUSTOM1_X, CUSTOM2_X, PENDING,
} from "../columns";
import { ParticleSystem, put } from "./state";
import { DRAW_CUSTOM } from "./draws";
import { saturate, within } from "./values";
import { KEPT_SPIN, KEPT_SIZE, KEPT_LIFE } from "./kept";

// The angles, size, colour, sheet frame and custom data of every live particle at its age and speed.
export function writeLooks(ref sys: ParticleSystem, h: float32): void {
	const stride: int32 = sys.stride;
	const live: int32 = sys.count;
	const keeps: boolean = sys.kept.length > 0;
	const noises: boolean = sys.asset.noise.enabled;
	const noiseTurns: boolean = sys.curves.noiseRotation.mode != CurveMode.Constant || sys.curves.noiseRotation.scalar != 0.0;
	const turns: boolean = sys.asset.rotationOverLifetime.enabled;
	const turnsBySpeed: boolean = sys.asset.rotationBySpeed.enabled;
	const sizesBySpeed: boolean = sys.asset.sizeBySpeed.enabled;
	const tintsBySpeed: boolean = sys.asset.colorBySpeed.enabled;
	const sheet: boolean = sys.asset.textureSheetAnimation.enabled;
	let seeds: uint32[BATCH] = [0];
	let ages: float32[BATCH] = [0.0]; let tNs: float32[BATCH] = [0.0]; let speeds: float32[BATCH] = [0.0];
	let x: float32[BATCH] = [0.0]; let y: float32[BATCH] = [0.0]; let z: float32[BATCH] = [0.0]; let w: float32[BATCH] = [0.0];
	let rs: float32[BATCH] = [0.0]; let us: float32[BATCH] = [0.0]; let by: float32[BATCH] = [0.0];
	let tint: ColorBatch = { r: [0.0], g: [0.0], b: [0.0], a: [0.0] };
	for (let at = 0; at < live; at += BATCH) {
		const m: int32 = batchSize(live, at);
		{ const from = sys.seeds[at..at + m]; for (let k = 0; k < m; k++) { seeds[k] = from[k]; } }
		{ const from = sys.data[AGE * stride + at..AGE * stride + at + m]; for (let k = 0; k < m; k++) { ages[k] = from[k]; } }
		{ const from = sys.data[LIFETIME * stride + at..LIFETIME * stride + at + m]; for (let k = 0; k < m; k++) { tNs[k] = from[k]; } }
		for (let k = 0; k < m; k++) { tNs[k] = saturate(ages[k] / tNs[k]); }
		if (turnsBySpeed || sizesBySpeed || tintsBySpeed || sheet) {
			{ const from = sys.data[MOVE_X * stride + at..MOVE_X * stride + at + m]; for (let k = 0; k < m; k++) { x[k] = from[k]; } }
			{ const from = sys.data[MOVE_Y * stride + at..MOVE_Y * stride + at + m]; for (let k = 0; k < m; k++) { y[k] = from[k]; } }
			{ const from = sys.data[MOVE_Z * stride + at..MOVE_Z * stride + at + m]; for (let k = 0; k < m; k++) { z[k] = from[k]; } }
			for (let k = 0; k < m; k++) { speeds[k] = vec3(x[k], y[k], z[k]).length(); }
		}
		if (turns || turnsBySpeed || noises && noiseTurns) {
			{ const from = sys.data[PENDING * stride + at..PENDING * stride + at + m]; for (let k = 0; k < m; k++) { by[k] = from[k]; } }
			for (let k = 0; k < m; k++) {
				by[k] = by[k] >= 0.0 ? by[k] : h;
				us[k] = tNs[k];
				rs[k] = 0.0;
			}
			if (keeps) { const from = sys.kept[KEPT_LIFE * stride + at..KEPT_LIFE * stride + at + m]; for (let k = 0; k < m; k++) { us[k] = from[k]; } }
			if (noises) { const from = sys.kept[KEPT_SPIN * stride + at..KEPT_SPIN * stride + at + m]; for (let k = 0; k < m; k++) { rs[k] = from[k]; } }
			turnBatch(sys, at, m, seeds, us, speeds, by, rs);
		}
		{ const from = sys.data[START_SIZE_X * stride + at..START_SIZE_X * stride + at + m]; for (let k = 0; k < m; k++) { x[k] = from[k]; } }
		{ const from = sys.data[START_SIZE_Y * stride + at..START_SIZE_Y * stride + at + m]; for (let k = 0; k < m; k++) { y[k] = from[k]; } }
		{ const from = sys.data[START_SIZE_Z * stride + at..START_SIZE_Z * stride + at + m]; for (let k = 0; k < m; k++) { z[k] = from[k]; } }
		if (noises) {
			const from = sys.kept[KEPT_SIZE * stride + at..KEPT_SIZE * stride + at + m];
			for (let k = 0; k < m; k++) {
				x[k] = x[k] * from[k];
				y[k] = y[k] * from[k];
				z[k] = z[k] * from[k];
			}
		}
		if (sys.asset.sizeOverLifetime.enabled) {
			const separate: boolean = sys.asset.sizeOverLifetime.separateAxes;
			for (let k = 0; k < m; k++) { rs[k] = unitDraw(seeds[k], DRAW_SIZE_LIFE); }
			evaluateBatch(sys.curves.sizeX, tNs, rs, m, by);
			for (let k = 0; k < m; k++) { x[k] = x[k] * by[k]; }
			if (separate) { evaluateBatch(sys.curves.sizeY, tNs, rs, m, by); }
			for (let k = 0; k < m; k++) { y[k] = y[k] * by[k]; }
			if (separate) { evaluateBatch(sys.curves.sizeZ, tNs, rs, m, by); }
			for (let k = 0; k < m; k++) { z[k] = z[k] * by[k]; }
		}
		if (sizesBySpeed) {
			const separate: boolean = sys.asset.sizeBySpeed.separateAxes;
			for (let k = 0; k < m; k++) {
				rs[k] = unitDraw(seeds[k], DRAW_SIZE_SPEED);
				us[k] = within(sys.asset.sizeBySpeed.range, speeds[k]);
			}
			evaluateBatch(sys.curves.sizeBySpeedX, us, rs, m, by);
			for (let k = 0; k < m; k++) { x[k] = x[k] * by[k]; }
			if (separate) { evaluateBatch(sys.curves.sizeBySpeedY, us, rs, m, by); }
			for (let k = 0; k < m; k++) { y[k] = y[k] * by[k]; }
			if (separate) { evaluateBatch(sys.curves.sizeBySpeedZ, us, rs, m, by); }
			for (let k = 0; k < m; k++) { z[k] = z[k] * by[k]; }
		}
		{ let to = sys.data[SIZE_X * stride + at..SIZE_X * stride + at + m]; for (let k = 0; k < m; k++) { to[k] = x[k]; } }
		{ let to = sys.data[SIZE_Y * stride + at..SIZE_Y * stride + at + m]; for (let k = 0; k < m; k++) { to[k] = y[k]; } }
		{ let to = sys.data[SIZE_Z * stride + at..SIZE_Z * stride + at + m]; for (let k = 0; k < m; k++) { to[k] = z[k]; } }
		{ const from = sys.data[START_R * stride + at..START_R * stride + at + m]; for (let k = 0; k < m; k++) { x[k] = from[k]; } }
		{ const from = sys.data[START_G * stride + at..START_G * stride + at + m]; for (let k = 0; k < m; k++) { y[k] = from[k]; } }
		{ const from = sys.data[START_B * stride + at..START_B * stride + at + m]; for (let k = 0; k < m; k++) { z[k] = from[k]; } }
		{ const from = sys.data[START_A * stride + at..START_A * stride + at + m]; for (let k = 0; k < m; k++) { w[k] = from[k]; } }
		for (let pass = 0; pass < 2; pass++) {
			if (!(pass == 0 ? sys.asset.colorOverLifetime.enabled : tintsBySpeed)) { continue; }
			const stream: uint32 = pass == 0 ? DRAW_COLOR_LIFE : DRAW_COLOR_SPEED;
			for (let k = 0; k < m; k++) { rs[k] = unitDraw(seeds[k], stream); }
			if (pass == 0) {
				evaluateBatch(sys.asset.colorOverLifetime.color, tNs, rs, m, tint);
			} else {
				for (let k = 0; k < m; k++) { us[k] = within(sys.asset.colorBySpeed.range, speeds[k]); }
				evaluateBatch(sys.asset.colorBySpeed.color, us, rs, m, tint);
			}
			for (let k = 0; k < m; k++) {
				x[k] = x[k] * tint.r[k];
				y[k] = y[k] * tint.g[k];
				z[k] = z[k] * tint.b[k];
				w[k] = w[k] * tint.a[k];
			}
		}
		{ let to = sys.data[COLOR_R * stride + at..COLOR_R * stride + at + m]; for (let k = 0; k < m; k++) { to[k] = x[k]; } }
		{ let to = sys.data[COLOR_G * stride + at..COLOR_G * stride + at + m]; for (let k = 0; k < m; k++) { to[k] = y[k]; } }
		{ let to = sys.data[COLOR_B * stride + at..COLOR_B * stride + at + m]; for (let k = 0; k < m; k++) { to[k] = z[k]; } }
		{ let to = sys.data[COLOR_A * stride + at..COLOR_A * stride + at + m]; for (let k = 0; k < m; k++) { to[k] = w[k]; } }
		for (let k = 0; sheet && k < m; k++) { put(sys, FRAME, at + k, frameAt(sys, seeds[k], tNs[k], ages[k], speeds[k])); }
		for (let k = 0; sys.asset.customData.enabled && k < m; k++) {
			writeCustom(sys, at + k, false, tNs[k], seeds[k]);
			writeCustom(sys, at + k, true, tNs[k], seeds[k] + 1);
		}
		let born = sys.data[PENDING * stride + at..PENDING * stride + at + m];
		for (let k = 0; k < m; k++) { born[k] = -1.0; }
	}
}

// Turns the batch at `at` by its spins, radians a second about z from the noise, and the angular
// velocities of rotation over lifetime and by speed, integrated per step.
function turnBatch(
	ref sys: ParticleSystem, at: int32, m: int32, seeds: uint32[BATCH], tNs: float32[BATCH], speeds: float32[BATCH],
	dts: float32[BATCH], spins: float32[BATCH],
): void {
	const stride: int32 = sys.stride;
	const asset: Borrow<ParticleSystemAsset> = sys.asset;
	const overLife: boolean = asset.rotationOverLifetime.enabled;
	const bySpeed: boolean = asset.rotationBySpeed.enabled;
	const flips: boolean = asset.main.flipRotation > 0.0;
	let rs: float32[BATCH] = [0.0]; let us: float32[BATCH] = [0.0]; let by: float32[BATCH] = [0.0];
	let wx: float32[BATCH] = [0.0]; let wy: float32[BATCH] = [0.0]; let wz: float32[BATCH] = [0.0];
	for (let k = 0; k < m; k++) { wz[k] = spins[k]; }
	if (overLife) {
		for (let k = 0; k < m; k++) { rs[k] = unitDraw(seeds[k], DRAW_ROTATION_LIFE); }
		evaluateBatch(sys.curves.rotationZ, tNs, rs, m, by);
		for (let k = 0; k < m; k++) { wz[k] = wz[k] + by[k]; }
		if (asset.rotationOverLifetime.separateAxes) {
			evaluateBatch(sys.curves.rotationX, tNs, rs, m, wx);
			evaluateBatch(sys.curves.rotationY, tNs, rs, m, wy);
		}
	}
	if (bySpeed) {
		for (let k = 0; k < m; k++) {
			rs[k] = unitDraw(seeds[k], DRAW_ROTATION_SPEED);
			us[k] = within(asset.rotationBySpeed.range, speeds[k]);
		}
		evaluateBatch(sys.curves.rotationBySpeedZ, us, rs, m, by);
		for (let k = 0; k < m; k++) { wz[k] = wz[k] + by[k]; }
		if (asset.rotationBySpeed.separateAxes) {
			evaluateBatch(sys.curves.rotationBySpeedX, us, rs, m, by);
			for (let k = 0; k < m; k++) { wx[k] = wx[k] + by[k]; }
			evaluateBatch(sys.curves.rotationBySpeedY, us, rs, m, by);
			for (let k = 0; k < m; k++) { wy[k] = wy[k] + by[k]; }
		}
	}
	let x: float32[BATCH] = [0.0]; let y: float32[BATCH] = [0.0]; let z: float32[BATCH] = [0.0];
	{ const from = sys.data[ROT_X * stride + at..ROT_X * stride + at + m]; for (let k = 0; k < m; k++) { x[k] = from[k]; } }
	{ const from = sys.data[ROT_Y * stride + at..ROT_Y * stride + at + m]; for (let k = 0; k < m; k++) { y[k] = from[k]; } }
	{ const from = sys.data[ROT_Z * stride + at..ROT_Z * stride + at + m]; for (let k = 0; k < m; k++) { z[k] = from[k]; } }
	for (let k = 0; k < m; k++) {
		const angles: Vec3f = turned(
			vec3f(x[k], y[k], z[k]), vec3f(wx[k], wy[k], wz[k]), flips ? rotationSign(seeds[k], asset.main.flipRotation) : 1.0, dts[k],
		);
		x[k] = angles.x;
		y[k] = angles.y;
		z[k] = angles.z;
	}
	{ let to = sys.data[ROT_X * stride + at..ROT_X * stride + at + m]; for (let k = 0; k < m; k++) { to[k] = x[k]; } }
	{ let to = sys.data[ROT_Y * stride + at..ROT_Y * stride + at + m]; for (let k = 0; k < m; k++) { to[k] = y[k]; } }
	{ let to = sys.data[ROT_Z * stride + at..ROT_Z * stride + at + m]; for (let k = 0; k < m; k++) { to[k] = z[k]; } }
}

// Texture Sheet Animation: the frame over lifetime, by speed or at a frame rate, offset by the
// start frame and confined to one row in SingleRow mode.
function frameAt(sys: ParticleSystem, seed: uint32, tN: float32, age: float32, speed: float32): float32 {
	const c: Borrow<CompiledCurves> = sys.curves;
	const module: Borrow<TextureSheetAnimationModule> = sys.asset.textureSheetAnimation;
	const sheet: SheetRows = sheetRows(module);
	return sheetFrame(
		sheet, seed, c.frameOverTime.evaluate(sheetTime(tN, sheet.mode.y), unitDraw(seed, DRAW_FRAME)),
		c.startFrame.evaluate(0.0, unitDraw(seed, DRAW_START_FRAME)), age, speed,
	);
}

// Custom data stream one, or two when `second`.
function writeCustom(ref sys: ParticleSystem, i: int32, second: boolean, tN: float32, seed: uint32): void {
	const mode: CustomDataMode = second ? sys.asset.customData.second.mode : sys.asset.customData.first.mode;
	if (mode == CustomDataMode.Disabled) { return; }
	const r: float32 = unitDraw(seed, DRAW_CUSTOM);
	const first: int32 = second ? CUSTOM2_X : CUSTOM1_X;
	let v: Vec4f = vec4f(0.0, 0.0, 0.0, 0.0);
	if (mode == CustomDataMode.Color) {
		const color: ParticleColor = second ?
			sys.asset.customData.second.color.evaluate(tN, r) : sys.asset.customData.first.color.evaluate(tN, r);
		v = vec4f(color.r, color.g, color.b, color.a);
	} else if (second) {
		v = vec4f(
			sys.curves.custom2X.evaluate(tN, r), sys.curves.custom2Y.evaluate(tN, r), sys.curves.custom2Z.evaluate(tN, r),
			sys.curves.custom2W.evaluate(tN, r),
		);
	} else {
		v = vec4f(
			sys.curves.custom1X.evaluate(tN, r), sys.curves.custom1Y.evaluate(tN, r), sys.curves.custom1Z.evaluate(tN, r),
			sys.curves.custom1W.evaluate(tN, r),
		);
	}
	put(sys, first, i, v.x);
	put(sys, first + 1, i, v.y);
	put(sys, first + 2, i, v.z);
	put(sys, first + 3, i, v.w);
}
