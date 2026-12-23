import { lengthSquared, scaled, unitOrZero } from "../shapeBlock";
import { Vec3f, Vec4f, max, pow, sin, sqrt, vec3f } from "../../shader/std";
import { SimParams } from "./step";

const DEGREE: float32 = 0.017453292519943295;

// `v` of a module whose space is not the simulation's when `crosses` is 1.
export function intoSimulation(s: SimParams, v: Vec3f, crosses: float32): Vec3f {
	if (crosses == 0.0) { return v; }
	return vec3f(
		v.x * s.acrossX.x + v.y * s.acrossX.y + v.z * s.acrossX.z,
		v.x * s.acrossY.x + v.y * s.acrossY.y + v.z * s.acrossY.z,
		v.x * s.acrossZ.x + v.y * s.acrossZ.y + v.z * s.acrossZ.z,
	);
}

// `v` of the simulation's space in the other one.
export function outOfSimulation(s: SimParams, v: Vec3f): Vec3f {
	return vec3f(
		v.x * s.backX.x + v.y * s.backX.y + v.z * s.backX.z,
		v.x * s.backY.x + v.y * s.backY.y + v.z * s.backY.z,
		v.x * s.backZ.x + v.y * s.backZ.y + v.z * s.backZ.z,
	);
}

// sin to its last bits near 0. A shader's own is held to an absolute error only (Vulkan allows
// 2^-11), and a particle just born turns by a few millionths, which orbitVelocity divides by as
// short a time.
function sineOf(x: float32): float32 {
	if (x > 1.0 || x < -1.0) { return sin(x); }
	const q: float32 = x * x;
	return x * (1.0 - q / 6.0 * (1.0 - q / 20.0 * (1.0 - q / 42.0 * (1.0 - q / 72.0))));
}

// How far turning `v` about X, then Y, then Z by the angles of `turn` moves it.
function turnOffset(v: Vec3f, turn: Vec3f): Vec3f {
	const half: Vec3f = vec3f(sineOf(turn.x * 0.5), sineOf(turn.y * 0.5), sineOf(turn.z * 0.5));
	const cosLess1: Vec3f = vec3f(
		-2.0 * half.x * half.x, -2.0 * half.y * half.y, -2.0 * half.z * half.z,
	);
	const sine: Vec3f = vec3f(sineOf(turn.x), sineOf(turn.y), sineOf(turn.z));
	const x: Vec3f = vec3f(0.0, v.y * cosLess1.x - v.z * sine.x, v.y * sine.x + v.z * cosLess1.x);
	const a: Vec3f = v + x;
	const y: Vec3f = x
		+ vec3f(a.x * cosLess1.y + a.z * sine.y, 0.0, a.z * cosLess1.y - a.x * sine.y);
	const c: Vec3f = v + y;
	return y + vec3f(c.x * cosLess1.z - c.y * sine.z, c.x * sine.z + c.y * cosLess1.z, 0.0);
}

// A particle born on a step's edge has none of the step left on one target and an ulp of it on the
// other. It turns as fast on both.
const SHORTEST_TURN: float32 = 1e-6;

// velocityOverLifetime's orbital and radial parts for a particle `from` the orbit's centre: Godot's
// exact orbit, the offset turned by the step's angle so the radius holds, and a pull that never
// overshoots the centre in one step.
export function orbitVelocity(from: Vec3f, orbital: Vec3f, radial: float32, dt: float32): Vec3f {
	let v: Vec3f = vec3f(0.0, 0.0, 0.0);
	const span: float32 = max(dt, SHORTEST_TURN);
	if (orbital.x != 0.0 || orbital.y != 0.0 || orbital.z != 0.0) {
		v = scaled(turnOffset(from, scaled(orbital, span)), 1.0 / span);
	}
	if (radial != 0.0) {
		const distance: float32 = sqrt(lengthSquared(from));
		let push: float32 = radial;
		if (push < 0.0 && -push * span > distance) { push = -distance / span; }
		v = v + scaled(unitOrZero(from), push);
	}
	return v;
}

// The drag on a particle `width` wide, over its cross-section.
export function dragBySize(drag: float32, width: float32): float32 {
	const radius: float32 = width * 0.5;
	return drag * 3.141592653589793 * radius * radius;
}

// limitVelocityOverLifetime's drag: a fixed amount off the speed, the direction kept, times the
// speed squared when `bySpeed` is 1 (tests/unity/goldens/drag1_size2_speed10*).
export function dragged(v: Vec3f, drag: float32, bySpeed: float32, dt: float32): Vec3f {
	const speed: float32 = sqrt(lengthSquared(v));
	if (!(drag > 0.0 && speed > 0.0)) { return v; }
	const slower: float32 = speed - (bySpeed == 1.0 ? drag * speed * speed : drag) * dt;
	return slower > 0.0 ? scaled(v, slower / speed) : vec3f(0.0, 0.0, 0.0);
}

// The signed part of `v` beyond `cap` in magnitude.
function excess(v: float32, cap: float32): float32 {
	if (v > cap) { return v - cap; }
	if (v < -cap) { return v + cap; }
	return 0.0;
}

// `velocity` after limitVelocityOverLifetime clamps its sum with `animated`: a cap on each axis
// when cap.w is 1, else cap.x on the speed. The excess decays by (1 - dampen) every 1/30 s at any
// step size (tests/unity/goldens/limit_velocity_dampen05_dt30, _dt60).
export function limited(
	velocity: Vec3f, animated: Vec3f, cap: Vec4f, dampen: float32, dt: float32,
): Vec3f {
	if (!(dt > 0.0)) { return velocity; }
	const removed: float32 = 1.0 - pow(1.0 - dampen, 30.0 * dt);
	const total: Vec3f = velocity + animated;
	if (cap.w == 1.0) {
		return velocity - scaled(
			vec3f(excess(total.x, cap.x), excess(total.y, cap.y), excess(total.z, cap.z)), removed,
		);
	}
	const speed: float32 = sqrt(lengthSquared(total));
	if (speed > cap.x) { return velocity - scaled(total, removed * (speed - cap.x) / speed); }
	return velocity;
}

// What the Noise module gives a particle: a velocity set anew each step, radians a second about z
// and a factor of its size.
export struct NoisePush {
	velocity: Vec3f;
	spin: float32;
	size: float32;
}

// The push of the field value `n`, already remapped, with the module's curves at the particle's
// age: `strength` per axis, `position` the damped position amount, `spin` degrees a second, `grow`.
export function noisePush(
	n: Vec3f, strength: Vec3f, position: float32, spin: float32, grow: float32,
): NoisePush {
	return {
		velocity: scaled(vec3f(n.x * strength.x, n.y * strength.y, n.z * strength.z), position),
		spin: n.x * spin * DEGREE,
		size: 1.0 + n.y * grow,
	};
}
