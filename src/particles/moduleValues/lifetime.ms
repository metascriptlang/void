import { StepBindings, tableRow } from "../stepBindings";
import {
	MoveValues, NoisePush, SheetRows, SimParams, SimParticle, dragBySize, intoSimulation,
	noisePush, orbitVelocity, sheetFrame, sheetTime,
} from "../simBlocks";
import { mix } from "../curve";
import {
	ASK_CONSTANTS, ASK_HEADER, SIM_VALUES, SIM_VALUE_ROWS, V_ACCELERATION, V_BOUNCE, V_DAMPEN,
	V_DRAG, V_EXTERNAL, V_FORCE, V_FRAME, V_GRAVITY, V_INFLUENCE, V_INHERIT, V_LIMIT, V_LOSS,
	V_NOISE_POSITION, V_NOISE_SIZE, V_NOISE_SPIN, V_NOISE_STRENGTH, V_OFFSET, V_ORBITAL, V_RADIAL,
	V_REMAP, V_SIZE, V_SPEED_SCALE, V_SPIN, V_START_FRAME, V_VELOCITY,
} from "../simTables";
import { Vec3f, saturate, vec2i, vec2u, vec3f, vec4f } from "../../shader/std";
import { NoiseDrift, noiseField } from "../noise";
import { asked, givesAll } from "./tables";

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

export function modulesOf(
	b: StepBindings, s: SimParams, seed: uint32, aged: SimParticle, tN: float32,
): ModuleValues {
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
			const times = vec3f(
				(field.x + 1.0) * 0.5, (field.y + 1.0) * 0.5, (field.z + 1.0) * 0.5,
			);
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

export function movesOf(
	b: StepBindings, s: SimParams, aged: SimParticle, values: ModuleValues, width: float32,
	dt: float32,
): MoveValues {
	let m: MoveValues = {
		gravity: values.gravity,
		influence: saturate(values.influence),
		force: vec3f(0.0, 0.0, 0.0),
		animated: values.noise.velocity + s.emitter.xyz * values.inherit,
		speedScale: values.speedScale,
		drag: 0.0, dragBySpeed: 0.0, cap: vec4f(0.0, 0.0, 0.0, -1.0), dampen: 0.0,
	};
	if (s.motion.y >= 0.0) {
		m.force = intoSimulation(s, values.force, tableRow(b, s.motion.y as int32).x);
	}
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

export function sheetFrameOf(
	b: StepBindings, s: SimParams, seed: uint32, values: ModuleValues, age: float32, speed: float32,
): float32 {
	const at = s.modules.w as int32;
	const sheet: SheetRows = {
		mode: tableRow(b, at), tiles: tableRow(b, at + 1), speeds: tableRow(b, at + 2),
	};
	return sheetFrame(sheet, seed, values.frame, values.startFrame, age, speed);
}
