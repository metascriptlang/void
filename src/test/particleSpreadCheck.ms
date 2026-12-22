import { Vec3, vec3, identity } from "../math/math3d";
import { MeshShapeType, ParticleSystemAsset, ShapeModule, ShapeType, SpreadModule } from "../particles/asset";
import { constantCurve } from "../particles/curve";
import { ShapeSlot, sampleShape, shapeRows, spreadDirection } from "../particles/shape";
import {
	POS_X, POS_Y, POS_Z, ParticleSystem, ParticleSystemError, VEL_X, VEL_Y, VEL_Z, placeSpawnMesh, playSystem, updateSystem,
} from "../particles/system";
import { SpawnMeshError } from "../particles/spawnMesh";
import { MeshData, addTriangle, addVertex, empty } from "../void3d/meshData";
import { placeSpawnMeshData } from "../void3d/particleSpawnMesh";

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

const HALF: float32[3] = [2.0, 0.5, 1.0];

function boxMesh(): MeshData {
	let data = MeshData.empty();
	for (let axis = 0; axis < 3; axis++) {
		for (const side of [-1.0, 1.0] as float32[2]) {
			const first: int32 = axis * 8 + (side > 0.0 ? 4 : 0);
			for (let k = 0; k < 4; k++) {
				let p: float32[3] = [0.0, 0.0, 0.0];
				let n: float32[3] = [0.0, 0.0, 0.0];
				p[axis] = side * HALF[axis];
				n[axis] = side;
				p[(axis + 1) % 3] = (k % 2 == 0 ? -1.0 : 1.0) as float32 * HALF[(axis + 1) % 3];
				p[(axis + 2) % 3] = (k < 2 ? -1.0 : 1.0) as float32 * HALF[(axis + 2) % 3];
				const _added = addVertex(data, vec3(p[0], p[1], p[2]), vec3(n[0], n[1], n[2]), { red: 1.0, green: 1.0, blue: 1.0, alpha: 1.0 });
			}
			if (!addTriangle(data, first, first + 1, first + 2).ok || !addTriangle(data, first + 1, first + 3, first + 2).ok) { unreachable; }
		}
	}
	return data;
}

test "a mesh's spawns leave a box's faces along their normals, and one never given or malformed is refused" {
	let a = ParticleSystemAsset.defaults();
	a.main.startSpeed = constantCurve(0.0);
	a.main.gravityModifier = constantCurve(0.0);
	a.shape = { ...a.shape, enabled: true, shapeType: ShapeType.Mesh, meshShapeType: MeshShapeType.Triangle, normalOffset: 0.25 };
	a.emission.bursts = [{ time: 0.0, count: constantCurve(300.0), cycleCount: 1, repeatInterval: 0.01, probability: 1.0 }];
	const made = ParticleSystem.create(a, 7);
	if (!made.ok) { unreachable; }
	let sys = made.value;
	const without = updateSystem(sys, 1.0 / 60.0, identity());
	assert !without.ok && without.error == ParticleSystemError.MissingVolume;
	const zero: Vec3 = vec3(0.0, 0.0, 0.0);
	const short = placeSpawnMesh(sys, [zero, zero], [zero], [0, 1, 0]);
	assert !short.ok && short.error == SpawnMeshError.NormalCount;
	const outside = placeSpawnMesh(sys, [zero], [zero], [0, 0, 1]);
	assert !outside.ok && outside.error == SpawnMeshError.Triangles;
	const given = placeSpawnMeshData(sys, boxMesh());
	assert given.ok && given.value == 12;
	playSystem(sys, identity());
	assert updateSystem(sys, 1.0 / 60.0, identity()).ok && sys.count >= 300;
	let faces: int32[3] = [0, 0, 0];
	for (let i = 0; i < sys.count; i++) {
		const p: float32[3] = [sys.data[POS_X * sys.stride + i], sys.data[POS_Y * sys.stride + i], sys.data[POS_Z * sys.stride + i]];
		for (let axis = 0; axis < 3; axis++) {
			if (near(Math.abs(p[axis]) as float32, HALF[axis] + 0.25, 1e-4)) { faces[axis] = faces[axis] + 1; }
		}
	}
	// Faces of 1 by 2, 2 by 4 and 4 by 1, twice each: 2, 8 and 4 of 14, within four standard deviations.
	const all: float32 = sys.count as float32;
	assert faces[0] + faces[1] + faces[2] == sys.count;
	assert near((faces[0] as float32) / all, 2.0 / 14.0, 0.09) && near((faces[1] as float32) / all, 8.0 / 14.0, 0.12);
}
