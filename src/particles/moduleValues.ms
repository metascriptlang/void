// What a particle's modules are worth at its age, read from a step's tables.

import { StepBindings, tableRow } from "./stepBindings";
import {
	DRAW_COLOR, DRAW_COLOR_LIFE, DRAW_COLOR_SPEED, MoveValues, NoisePush, SheetRows, SimParams, SimParticle,
	StartValues, dragBySize, intoSimulation, noisePush, orbitVelocity, rotationSign, sheetFrame, sheetTime, within,
} from "./simBlocks";
import { mix, unitDraw } from "./curve";
import {
	ASK_CONSTANTS, ASK_HEADER, EACH_STEP, SIM_VALUES, SIM_VALUE_ROWS, SPEED_VALUE_ROW, START_VALUES, START_VALUE_ROWS,
	V_ACCELERATION, V_ARC_SPEED, V_BOUNCE, V_DAMPEN, V_DRAG, V_EXTERNAL, V_FORCE, V_FRAME, V_GRAVITY, V_INFLUENCE,
	V_INHERIT, V_LIFETIME, V_LIFETIME_BY_SPEED, V_LIMIT, V_LOSS, V_NOISE_POSITION, V_NOISE_SIZE, V_NOISE_SPIN,
	V_NOISE_STRENGTH, V_OFFSET, V_ORBITAL, V_RADIAL, V_RADIUS_SPEED, V_REMAP, V_SIZE, V_SPEED_SCALE, V_SPEED_SPIN,
	V_SPIN, V_START_FRAME, V_START_INHERIT, V_START_ROTATION, V_START_SIZE, V_START_SPEED, V_VELOCITY,
} from "./simTables";
import { Vec3f, Vec4f, max, saturate, vec2i, vec2u, vec3f, vec4f } from "../shader/std";
import { NoiseDrift, noiseField } from "./noise";
import { GRADIENT_FIXED, keyColorMix, segmentValue } from "./curveRows";

// The tables of simTables.ms, read as curve.ms evaluates T0's compiled curves and gradients, row
// for row.
function tableCurve(b: StepBindings, at: int32, t: float32): float32 {
	const head = tableRow(b, at);
	if (!(t > head.x)) { return head.y; }
	if (!(t < head.z)) { return head.w; }
	const n = tableRow(b, at + 1).x as int32;
	let i: int32 = 0;
	while (i + 1 < n && tableRow(b, at + 5 + i * 3).x <= t) { i = i + 1; }
	const k = at + 2 + i * 3;
	return segmentValue(tableRow(b, k), tableRow(b, k + 1), tableRow(b, k + 2), t);
}

// MinMaxCurve.Evaluate (curve.ms) over CurveMode's numbers.
export function tableMinMaxCurve(b: StepBindings, at: int32, t: float32, r: float32): float32 {
	const head = tableRow(b, at);
	if (head.x == 0.0) { return head.y; }
	if (head.x == 3.0) { return head.z + (head.y - head.z) * r; }
	let high: float32 = 0.0;
	let low: float32 = 0.0;
	const curves: int32 = head.x == 1.0 ? 1 : 2;
	for (let i = 0; i < curves; i++) {
		const v = tableCurve(b, i == 0 ? at + 1 : head.w as int32, t);
		if (i == 0) { high = v; } else { low = v; }
	}
	if (head.x == 1.0) { return high * head.y; }
	return (low + (high - low) * r) * head.y;
}

function tableGradient(b: StepBindings, at: int32, t: float32): Vec4f {
	const head = tableRow(b, at);
	const colors = head.x as int32;
	let rgb = vec3f(1.0, 1.0, 1.0);
	if (colors > 0) {
		const first = tableRow(b, at + 1);
		rgb = first.xyz;
		if (t > first.w) {
			rgb = tableRow(b, at + colors).xyz;
			for (let i = 1; i < colors; i++) {
				const right = tableRow(b, at + 1 + i);
				if (t <= right.w) {
					const left = tableRow(b, at + i);
					const span = right.w - left.w;
					const u: float32 = span > 0.0 ? (t - left.w) / span : 1.0;
					if (head.z == GRADIENT_FIXED) { rgb = right.xyz; } else { rgb = keyColorMix(left.xyz, right.xyz, u, head.z, head.w); }
					break;
				}
			}
		}
	}
	const alphas = head.y as int32;
	const base = at + 1 + colors;
	let alpha: float32 = 1.0;
	if (alphas > 0) {
		const first = tableRow(b, base);
		alpha = first.x;
		if (t > first.y) {
			alpha = tableRow(b, base + alphas - 1).x;
			for (let i = 1; i < alphas; i++) {
				const right = tableRow(b, base + i);
				if (t <= right.y) {
					const left = tableRow(b, base + i - 1);
					const span = right.y - left.y;
					const u: float32 = span > 0.0 ? (t - left.y) / span : 1.0;
					alpha = head.z == GRADIENT_FIXED ? right.x : left.x + (right.x - left.x) * u;
					break;
				}
			}
		}
	}
	return vec4f(rgb.x, rgb.y, rgb.z, alpha);
}

function lerp4(a: Vec4f, c: Vec4f, u: float32): Vec4f {
	return vec4f(a.x + (c.x - a.x) * u, a.y + (c.y - a.y) * u, a.z + (c.z - a.z) * u, a.w + (c.w - a.w) * u);
}

// MinMaxGradient.Evaluate (curve.ms) over GradientKind's numbers.
export function tableMinMaxGradient(b: StepBindings, at: int32, t: float32, r: float32): Vec4f {
	const head = tableRow(b, at);
	if (head.x == 0.0) { return tableRow(b, at + 2); }
	if (head.x == 2.0) { return lerp4(tableRow(b, at + 1), tableRow(b, at + 2), r); }
	let high = vec4f(0.0, 0.0, 0.0, 0.0);
	let low = vec4f(0.0, 0.0, 0.0, 0.0);
	const gradients: int32 = head.x == 3.0 ? 2 : 1;
	for (let i = 0; i < gradients; i++) {
		const c = tableGradient(b, (i == 0 ? head.y : head.z) as int32, head.x == 4.0 ? r : t);
		if (i == 0) { high = c; } else { low = c; }
	}
	return head.x == 3.0 ? lerp4(low, high, r) : high;
}

// The value of ask `q` (simTables.ms), read at the one of the loop's `times` it names; `fresh` seeds
// a draw made anew each step.
export function asked(b: StepBindings, q: Vec4f, seed: uint32, fresh: uint32, times: Vec3f): float32 {
	const t: float32 = q.z == 1.0 ? times.y : (q.z == 2.0 ? times.z : times.x);
	const salt = vec2u(vec2i(q.w as int32, 0)).x / 2;
	let r: float32 = 0.0;
	if (salt > 0) { r = unitDraw(q.z == EACH_STEP ? fresh : seed, salt); }
	return tableMinMaxCurve(b, q.x as int32, t, r);
}

export function givesAll(q: Vec4f): boolean {
	return vec2u(vec2i(q.w as int32, 0)).x % 2 == 1;
}

// The values of a particle's modules at its age, a module that is off at what leaves the particle
// alone, and its noise. Named, because no shader language returns an array alike.
export struct ModuleValues {
	influence: float32;
	gravity: float32;
	inherit: float32;
	speedScale: float32;
	force: Vec3f;
	velocity: Vec3f;
	orbital: Vec3f;
	offset: Vec3f;
	radial: float32;
	limit: Vec3f;
	drag: float32;
	spin: Vec3f;
	size: Vec3f;
	frame: float32;
	startFrame: float32;
	external: float32;
	acceleration: Vec3f;
	// Collision's bounce, dampen and lifetimeLoss.
	collision: Vec3f;
	noise: NoisePush;
}

export function modulesOf(b: StepBindings, s: SimParams, seed: uint32, aged: SimParticle, tN: float32): ModuleValues {
	let v: float32[SIM_VALUES] = [0.0];
	for (let i = 0; i < SIM_VALUE_ROWS; i++) {
		const row = tableRow(b, ASK_CONSTANTS + i);
		v[i * 4] = row.x;
		v[i * 4 + 1] = row.y;
		v[i * 4 + 2] = row.z;
		v[i * 4 + 3] = row.w;
	}
	const asks = tableRow(b, ASK_HEADER);
	const fresh = mix(seed, vec2u(vec2i(s.origin.w as int32, 0)).x);
	let sheetT: float32 = 0.0;
	if (s.modules.w >= 0.0) { sheetT = sheetTime(tN, tableRow(b, s.modules.w as int32).y); }
	for (let i = asks.x as int32; i < (asks.y as int32); i++) {
		const q = tableRow(b, i);
		const to = q.y as int32;
		const value = asked(b, q, seed, fresh, vec3f(tN, sheetT, s.turbulence.w));
		v[to] = value;
		if (givesAll(q)) {
			v[to + 1] = value;
			v[to + 2] = value;
		}
	}
	let noise: NoisePush = { velocity: vec3f(0.0, 0.0, 0.0), spin: 0.0, size: 1.0 };
	if (s.modules.x >= 0.0) {
		const at = s.modules.x as int32;
		const settings = tableRow(b, at + 1);
		const drift: NoiseDrift = { cell: s.noiseCell, fraction: s.noiseFraction };
		let field = noiseField(aged.position, tableRow(b, at), settings.y, drift);
		if (settings.z == 1.0) {
			const times = vec3f((field.x + 1.0) * 0.5, (field.y + 1.0) * 0.5, (field.z + 1.0) * 0.5);
			for (let i = asks.y as int32; i < (asks.z as int32); i++) {
				const q = tableRow(b, i);
				v[q.y as int32] = asked(b, q, seed, seed, times);
			}
			field = vec3f(v[V_REMAP], v[V_REMAP + 1], v[V_REMAP + 2]);
		}
		noise = noisePush(
			field, vec3f(v[V_NOISE_STRENGTH], v[V_NOISE_STRENGTH + 1], v[V_NOISE_STRENGTH + 2]),
			v[V_NOISE_POSITION] * settings.x, v[V_NOISE_SPIN], v[V_NOISE_SIZE],
		);
	}
	return {
		influence: s.motion.x >= 0.0 ? v[V_INFLUENCE] : s.turbulence.z,
		gravity: v[V_GRAVITY],
		inherit: v[V_INHERIT],
		speedScale: v[V_SPEED_SCALE],
		force: vec3f(v[V_FORCE], v[V_FORCE + 1], v[V_FORCE + 2]),
		velocity: vec3f(v[V_VELOCITY], v[V_VELOCITY + 1], v[V_VELOCITY + 2]),
		orbital: vec3f(v[V_ORBITAL], v[V_ORBITAL + 1], v[V_ORBITAL + 2]),
		offset: vec3f(v[V_OFFSET], v[V_OFFSET + 1], v[V_OFFSET + 2]),
		radial: v[V_RADIAL],
		limit: vec3f(v[V_LIMIT], v[V_LIMIT + 1], v[V_LIMIT + 2]),
		drag: v[V_DRAG],
		spin: vec3f(v[V_SPIN], v[V_SPIN + 1], v[V_SPIN + 2]),
		size: vec3f(v[V_SIZE], v[V_SIZE + 1], v[V_SIZE + 2]),
		frame: v[V_FRAME],
		startFrame: v[V_START_FRAME],
		external: v[V_EXTERNAL],
		acceleration: vec3f(v[V_ACCELERATION], v[V_ACCELERATION + 1], v[V_ACCELERATION + 2]),
		collision: vec3f(v[V_BOUNCE], v[V_DAMPEN], v[V_LOSS]),
		noise,
	};
}

// The start values of a particle at its birth's cycle time, T0's spawnAt draws.
export function startOf(b: StepBindings, s: SimParams, seed: uint32, cycleN: float32): StartValues {
	let v: float32[START_VALUES] = [0.0];
	for (let i = 0; i < START_VALUE_ROWS; i++) {
		const row = tableRow(b, ASK_CONSTANTS + i);
		v[i * 4] = row.x;
		v[i * 4 + 1] = row.y;
		v[i * 4 + 2] = row.z;
		v[i * 4 + 3] = row.w;
	}
	const asks = tableRow(b, ASK_HEADER);
	for (let i = asks.x as int32; i < (asks.y as int32); i++) {
		const q = tableRow(b, i);
		const to = q.y as int32;
		const value = asked(b, q, seed, seed, vec3f(cycleN, s.emitter.w, 0.0));
		v[to] = value;
		if (givesAll(q)) {
			v[to + 1] = value;
			v[to + 2] = value;
		}
	}
	const sign: float32 = s.start.w >= 0.0 ? rotationSign(seed, s.speedLooks.w) : 0.0;
	return {
		lifetime: v[V_LIFETIME] * v[V_LIFETIME_BY_SPEED],
		inherit: v[V_START_INHERIT],
		speed: v[V_START_SPEED],
		size: vec3f(max(0.0, v[V_START_SIZE]), max(0.0, v[V_START_SIZE + 1]), max(0.0, v[V_START_SIZE + 2])),
		rotation: vec3f(v[V_START_ROTATION] * sign, v[V_START_ROTATION + 1] * sign, v[V_START_ROTATION + 2] * sign),
		arcSpeed: v[V_ARC_SPEED],
		radiusSpeed: v[V_RADIUS_SPEED],
		color: tableMinMaxGradient(b, s.start.z as int32, cycleN, unitDraw(seed, DRAW_COLOR)),
	};
}

export function movesOf(
	b: StepBindings, s: SimParams, aged: SimParticle, values: ModuleValues, width: float32, dt: float32,
): MoveValues {
	let m: MoveValues = {
		gravity: values.gravity,
		influence: saturate(values.influence),
		force: vec3f(0.0, 0.0, 0.0), animated: values.noise.velocity + s.emitter.xyz * values.inherit,
		speedScale: values.speedScale,
		drag: 0.0, dragBySpeed: 0.0, cap: vec4f(0.0, 0.0, 0.0, -1.0), dampen: 0.0,
	};
	if (s.motion.y >= 0.0) { m.force = intoSimulation(s, values.force, tableRow(b, s.motion.y as int32).x); }
	if (s.motion.z >= 0.0) {
		const from = aged.position - (s.origin.xyz + values.offset);
		const linear = intoSimulation(s, values.velocity, tableRow(b, s.motion.z as int32).x);
		m.animated = linear + orbitVelocity(from, values.orbital, values.radial, dt) + m.animated;
	}
	if (s.motion.w >= 0.0) {
		const limit = tableRow(b, s.motion.w as int32);
		m.drag = values.drag;
		if (limit.z == 1.0) { m.drag = dragBySize(values.drag, width); }
		m.dragBySpeed = limit.y;
		m.cap = vec4f(values.limit.x, values.limit.y, values.limit.z, limit.x);
		m.dampen = limit.w;
	}
	return m;
}

// What the modules by speed give at `speed`: V_SPEED_SPIN's three values and V_SPEED_SIZE's.
export struct SpeedValues {
	spin: Vec3f;
	size: Vec3f;
}

export function speedValuesOf(b: StepBindings, s: SimParams, seed: uint32, speed: float32): SpeedValues {
	const asks = tableRow(b, ASK_HEADER);
	let bySpeed = vec3f(0.0, 0.0, 0.0);
	if (s.modules.z >= 0.0) {
		const range = tableRow(b, s.modules.z as int32);
		bySpeed.x = within(range.x, range.y, speed);
	}
	if (s.speedLooks.x >= 0.0) {
		const range = tableRow(b, s.speedLooks.x as int32);
		bySpeed.y = within(range.x, range.y, speed);
	}
	let fast: float32[8] = [0.0];
	for (let i = 0; i < 2; i++) {
		const row = tableRow(b, ASK_CONSTANTS + SPEED_VALUE_ROW + i);
		fast[i * 4] = row.x;
		fast[i * 4 + 1] = row.y;
		fast[i * 4 + 2] = row.z;
		fast[i * 4 + 3] = row.w;
	}
	for (let i = asks.z as int32; i < (asks.w as int32); i++) {
		const q = tableRow(b, i);
		const to = q.y as int32;
		const value = asked(b, q, seed, seed, bySpeed);
		fast[to - V_SPEED_SPIN] = value;
		if (givesAll(q)) {
			fast[to - V_SPEED_SPIN + 1] = value;
			fast[to - V_SPEED_SPIN + 2] = value;
		}
	}
	return { spin: vec3f(fast[0], fast[1], fast[2]), size: vec3f(fast[3], fast[4], fast[5]) };
}

// The colour over lifetime times the colour by speed.
export function tintOf(b: StepBindings, s: SimParams, seed: uint32, tN: float32, speed: float32): Vec4f {
	let c = vec4f(1.0, 1.0, 1.0, 1.0);
	for (let i = 0; i < 2; i++) {
		let gradient: float32 = s.looks.w;
		let t: float32 = tN;
		let salt: uint32 = DRAW_COLOR_LIFE;
		if (i == 1) {
			gradient = -1.0;
			salt = DRAW_COLOR_SPEED;
			if (s.speedLooks.y >= 0.0) {
				const at = tableRow(b, s.speedLooks.y as int32);
				gradient = at.x;
				t = within(at.y, at.z, speed);
			}
		}
		if (gradient >= 0.0) { c = c * tableMinMaxGradient(b, gradient as int32, t, unitDraw(seed, salt)); }
	}
	return c;
}

export function sheetFrameOf(
	b: StepBindings, s: SimParams, seed: uint32, values: ModuleValues, age: float32, speed: float32,
): float32 {
	const at = s.modules.w as int32;
	const sheet: SheetRows = { mode: tableRow(b, at), tiles: tableRow(b, at + 1), speeds: tableRow(b, at + 2) };
	return sheetFrame(sheet, seed, values.frame, values.startFrame, age, speed);
}
