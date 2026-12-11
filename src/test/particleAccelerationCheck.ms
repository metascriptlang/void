import { Vec3, vec3, identity } from "../math/math3d";
import { ParticleSystemAsset } from "../particles/asset";
import { constantCurve } from "../particles/curve";
import { ParticleSystem, playSystem, updateSystem, POS_X, POS_Y, POS_Z, VEL_X, VEL_Y, VEL_Z } from "../particles/system";

// Godot's accelerations (particle_process_material.cpp:965-989 at f62fdbde), one particle at a time:
//   force = gravity + normalize(VELOCITY) * linear_accel + normalize(pos - org) * radial_accel
//         + normalize(cross(normalize(pos - org), normalize(gravity))) * tangent_accel
//   VELOCITY += force * DELTA
// and under DISABLE_Z the tangent is normalize(diff.yx * vec2(-1, 1)).

const STEP: float64 = 1.0 / 60.0;
const DT: float32 = STEP as float32;

function near(a: float32, b: float32): boolean {
	const d: float32 = a - b;
	return d < 1e-4 && d > -1e-4;
}

function nearVec(a: Vec3, b: Vec3): boolean {
	return near(a.x, b.x) && near(a.y, b.y) && near(a.z, b.z);
}

function accelerated(speed: float32, gravity: float32, linear: float32, radial: float32, tangential: float32): ParticleSystemAsset {
	let a = ParticleSystemAsset.defaults();
	a.main.duration = 100.0;
	a.main.startLifetime = constantCurve(100.0);
	a.main.startSpeed = constantCurve(speed);
	a.main.gravityModifier = constantCurve(gravity);
	a.shape.enabled = false;
	a.emission.rateOverTime = constantCurve(0.0);
	a.emission.bursts = [{ time: 0.0, count: constantCurve(1.0), cycleCount: 1, repeatInterval: 0.01, probability: 1.0 }];
	a.accelerations = {
		enabled: true, linear: constantCurve(linear), radial: constantCurve(radial),
		tangential: constantCurve(tangential),
	};
	return a;
}

// Born, then moved one more step so it sits off the emitter's origin.
function started(asset: ParticleSystemAsset): ParticleSystem {
	const made = ParticleSystem.create(asset, 7);
	if (!made.ok) { unreachable; }
	let sys = made.value;
	sys.clock.fixedStep = STEP;
	sys.clock.maxFrameTime = 1.0;
	playSystem(sys, identity());
	frame(sys);
	frame(sys);
	if (sys.count != 1) { unreachable; }
	return sys;
}

function frame(ref sys: ParticleSystem): void {
	const done = updateSystem(sys, STEP, identity());
	if (!done.ok) { unreachable; }
}

function positionOf(sys: ParticleSystem): Vec3 {
	return vec3(sys.data[POS_X * sys.stride], sys.data[POS_Y * sys.stride], sys.data[POS_Z * sys.stride]);
}

function velocityOf(sys: ParticleSystem): Vec3 {
	return vec3(sys.data[VEL_X * sys.stride], sys.data[VEL_Y * sys.stride], sys.data[VEL_Z * sys.stride]);
}

test "linear acceleration pushes along the velocity" {
	let sys = started(accelerated(2.0, 0.0, 3.0, 0.0, 0.0));
	const v: Vec3 = velocityOf(sys);
	frame(sys);
	assert nearVec(velocityOf(sys), v + v.normalized().scaled(3.0 * DT));
}

test "radial acceleration pushes away from the emitter's origin" {
	let sys = started(accelerated(2.0, 0.0, 0.0, -1.5, 0.0));
	const v: Vec3 = velocityOf(sys);
	const away: Vec3 = positionOf(sys).normalized();
	frame(sys);
	assert nearVec(velocityOf(sys), v + away.scaled(-1.5 * DT));
}

test "tangential acceleration turns around the origin across gravity, joined with gravity" {
	let sys = started(accelerated(2.0, 1.0, 0.0, 0.0, 4.0));
	const v: Vec3 = velocityOf(sys);
	const gravity: Vec3 = sys.gravity;
	const around: Vec3 = positionOf(sys).normalized().cross(gravity.normalized()).normalized();
	frame(sys);
	assert nearVec(velocityOf(sys), v + (around.scaled(4.0) + gravity).scaled(DT));
}

test "without gravity the tangential term adds nothing, as Godot's normalized zero does" {
	let sys = started(accelerated(2.0, 0.0, 0.0, 0.0, 4.0));
	const v: Vec3 = velocityOf(sys);
	frame(sys);
	assert nearVec(velocityOf(sys), v);
}

test "in 2D the tangent is the offset turned a quarter in the xy plane" {
	let a = accelerated(0.0, 1.0, 0.0, 0.0, 4.0);
	a.space2D = true;
	let sys = started(a);
	const v: Vec3 = velocityOf(sys);
	const diff: Vec3 = positionOf(sys);
	const around: Vec3 = vec3(-diff.y, diff.x, 0.0).normalized();
	frame(sys);
	assert diff.y < 0.0;
	assert nearVec(velocityOf(sys), v + (around.scaled(4.0) + sys.gravity).scaled(DT));
}
