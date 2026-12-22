import { Vec3, vec3, identity } from "../math/math3d";
import { ParticleSystemAsset, ShapeModule, ShapeType, SpreadModule } from "../particles/asset";
import { constantCurve } from "../particles/curve";
import { ShapeSlot, sampleShape, shapeRows, spreadDirection } from "../particles/shape";
import { ParticleSystem, playSystem, updateSystem, VEL_X, VEL_Y, VEL_Z } from "../particles/system";

// Godot's start direction (get_random_direction_from_spread, particle_process_material.cpp:775-807)
// and its sphere (cpp:645-651) at f62fdbde.

const SLOT: ShapeSlot = { index: 0, count: 1, arcTimer: 0.0, radiusTimer: 0.0 };
const SAMPLES: uint32 = 2000;

function near(a: float32, b: float32, tol: float32): boolean {
	const d: float32 = a - b;
	return d < tol && d > -tol;
}

function spread(direction: Vec3, degrees: float32, flatness: float32): SpreadModule {
	return { enabled: true, direction: direction, spread: degrees, flatness: flatness };
}

test "no spread starts every particle along the direction" {
	for (let seed: uint32 = 1; seed < 50; seed++) {
		const d: Vec3 = spreadDirection(spread(vec3(1.0, 2.0, 0.0), 0.0, 0.0), seed, false);
		const axis: Vec3 = vec3(1.0, 2.0, 0.0).normalized();
		assert near(d.x, axis.x, 1e-5) && near(d.y, axis.y, 1e-5) && near(d.z, 0.0, 1e-5);
	}
}

test "full flatness keeps every direction in the plane of the direction and Godot's binormal" {
	for (let seed: uint32 = 1; seed < SAMPLES; seed++) {
		const d: Vec3 = spreadDirection(spread(vec3(1.0, 0.0, 0.0), 80.0, 1.0), seed, false);
		assert near(d.y, 0.0, 1e-5) && near(d.length(), 1.0, 1e-5);
	}
}

test "an upward direction takes z as the binormal, as Godot's parallel case does" {
	for (let seed: uint32 = 1; seed < SAMPLES; seed++) {
		const d: Vec3 = spreadDirection(spread(vec3(0.0, 1.0, 0.0), 30.0, 1.0), seed, false);
		assert d.y > 0.85 && near(d.length(), 1.0, 1e-5);
		assert near(d.x, 0.0, 1e-5);
	}
}

test "in 2D the direction turns within the spread around the direction's angle" {
	const spreadRad: float32 = 20.0 * 3.14159 / 180.0;
	for (let seed: uint32 = 1; seed < SAMPLES; seed++) {
		const d: Vec3 = spreadDirection(spread(vec3(0.0, 1.0, 0.0), 20.0, 0.0), seed, true);
		const angle: float32 = Math.atan2(d.y as float64, d.x as float64) as float32;
		assert d.z == 0.0 && angle <= 3.14159 / 2.0 + spreadRad + 1e-5 && angle >= 3.14159 / 2.0 - spreadRad - 1e-5;
	}
}

test "the start velocity takes the spread direction, whatever the shape put the particle" {
	let a = ParticleSystemAsset.defaults();
	a.main.duration = 100.0;
	a.main.startLifetime = constantCurve(100.0);
	a.main.startSpeed = constantCurve(3.0);
	a.main.gravityModifier = constantCurve(0.0);
	a.shape = { ...a.shape, enabled: true, shapeType: ShapeType.Box };
	a.spread = spread(vec3(0.0, 1.0, 1.0), 25.0, 0.3);
	a.emission.rateOverTime = constantCurve(0.0);
	a.emission.bursts = [{ time: 0.0, count: constantCurve(8.0), cycleCount: 1, repeatInterval: 0.01, probability: 1.0 }];
	const made = ParticleSystem.create(a, 7);
	if (!made.ok) { unreachable; }
	let sys = made.value;
	playSystem(sys, identity());
	const done = updateSystem(sys, 1.0 / 60.0, identity());
	if (!done.ok || sys.count != 8) { unreachable; }
	for (let i = 0; i < sys.count; i++) {
		const v: Vec3 = vec3(sys.data[VEL_X * sys.stride + i], sys.data[VEL_Y * sys.stride + i], sys.data[VEL_Z * sys.stride + i]);
		const want: Vec3 = spreadDirection(a.spread, sys.seeds[i], false).scaled(3.0);
		assert near(v.x, want.x, 1e-4) && near(v.y, want.y, 1e-4) && near(v.z, want.z, 1e-4);
	}
}

test "Godot's sphere puts a point within the radius at a linear fraction, crowding the centre" {
	let shape: ShapeModule = ParticleSystemAsset.defaults().shape;
	shape = { ...shape, enabled: true, shapeType: ShapeType.GodotSphere, radius: 2.0 };
	let sum: float32 = 0.0;
	for (let seed: uint32 = 1; seed <= SAMPLES; seed++) {
		const r: float32 = sampleShape(shapeRows(shape), seed, SLOT).position.length();
		assert r <= 2.0 + 1e-5;
		sum = sum + r;
	}
	// Linear p: the mean distance is half the radius; Unity's uniform volume gives three quarters.
	assert near(sum / (SAMPLES as float32), 1.0, 0.05);
}
