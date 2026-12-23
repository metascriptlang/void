// What the GPU target gained after particleExecutorCheck.ms, each held to the CPU target's particles by
// their seeds (particlePairs.ms): surfaces, triggers and fields, a distance field and a depth buffer,
// what the emitter gives, an app's module, prewarm, every sort mode, meshes and sub-emitters.

import { particleModule, ModuleInput, moved } from "../particles/particleModule";
import { ModuleUse, ParticleSystemAsset } from "../particles/asset";
import { constantCurve } from "../particles/curve";
import { SimParticle } from "../particles/simBlocks";
import { ParticleSystem, ParticleSystemError, POS_X, VEL_Y, playSystem, updateSystem } from "../particles/system";
import { identity } from "../math/math3d";
import { vec3f, vec4f } from "../shader/std";

// Turns a particle about y at `a.x` a second and pushes it by `b`, the more the older it is.
function swirl(p: SimParticle, m: ModuleInput): SimParticle {
	const around = vec3f(-p.position.z, 0.0, p.position.x) * (m.a.x * m.dt);
	return moved(p, p.position + around, p.velocity + m.b.xyz * (m.dt * m.tN));
}

particleModule(swirlModule, swirl);

test "an app's module moves the CPU target's particles after their own modules, in the asset's order" {
	let a = ParticleSystemAsset.defaults();
	a.main.gravityModifier = constantCurve(0.0);
	a.main.startSpeed = constantCurve(0.0);
	a.main.startLifetime = constantCurve(1.0);
	a.emission.rateOverTime = constantCurve(0.0);
	a.emission.bursts = [{ time: 0.0, count: constantCurve(1.0), cycleCount: 1, repeatInterval: 0.01, probability: 1.0 }];
	a.shape.enabled = false;
	const rise: ModuleUse = { module: swirlModule, values: [vec4f(0.0, 0.0, 0.0, 0.0), vec4f(0.0, 60.0, 0.0, 0.0)] };
	a.modules = [rise, rise];
	const made = ParticleSystem.create(a, 1);
	if (!made.ok) { throw new Error("particleParityCheck: refused"); }
	let sys = made.value;
	playSystem(sys, identity());
	for (let n = 0; n < 30; n++) { assert updateSystem(sys, 1.0 / 60.0, identity()).ok; }
	assert sys.count == 1;
	// Two uses of 60 * dt * tN over 30 steps of dt, tN its age at each step's end.
	const rose = sys.data[VEL_Y * sys.stride];
	assert rose > 14.0 && rose < 16.5 && sys.data[POS_X * sys.stride] == 0.0;
	a.modules = [{ module: 99, values: [vec4f(0.0, 0.0, 0.0, 0.0)] }];
	const unknown = ParticleSystem.create(a, 1);
	assert !unknown.ok && unknown.error == ParticleSystemError.UnknownModule;
}

when (!voidDummy && (voidVulkan || windows || (macos && !voidGlCore))) {
	import {
		ColliderShape, CollisionType, ForceField, ForceFieldShape, InheritVelocityMode, MeshDistribution, MeshShapeType, ParticleCollider,
		ParticleSortMode, ParticleVolume, RenderAlignment, RenderMode, SdfCollision, ShapeType, SimTarget, SimulationSpace,
		SubEmitterProperty, SubEmitterType, TriggerAction,
	} from "../particles/asset";
	import { curveOf, key, twoConstants, twoCurves } from "../particles/curve";
	import { AGE, MOVE_X, MOVE_Y, MOVE_Z, PARTICLE_COLUMNS, POS_X, POS_Y, POS_Z, SIZE_X, SIZE_Y, SIZE_Z } from "../particles/columns";
	import { COUNTERS, COUNT_ALIVE, aliveList, columnsBuffer, countersBuffer, seedsBuffer } from "../particles/gpuExecutor";
	import { GpuOrder, MeshStream, orderGpu } from "../particles/gpuDraw";
	import { everything } from "../particles/gpuCull";
	import { closeGpuTarget, gpuTargetOf, writeGpuTargetMeshes, writeGpuTargetVisuals } from "../particles/system";
	import { Camera3D, ProjectionKind } from "../void3d/camera";
	import { Frustum3D, intersectsSphere } from "../void3d/frustum";
	import { EffectInstance, closeEffect, playEffect, updateEffect } from "../particles/effect";
	import { SceneDepth, depthCamera, noSceneDepth } from "../particles/sceneDepth";
	import { axisRows } from "../particles/spawnRun";
	import { placed as placedAt } from "../void3d/particleWriter";
	import { MeshDrawOrder, MeshRun, meshIndexOf, writeMeshParticles } from "../void3d/particleMeshWriter";
	import { PARTICLE_MESH_INSTANCE_STRIDE, PARTICLE_VISUAL_INSTANCE_STRIDE, ParticleWriter3D, drawOrder, planesOf, writeParticles } from "../void3d/particleWriter";
	import { Mat4, Vec3, Vec4, inverse, scaling, transformDirection, translation, vec3 } from "../math/math3d";
	import { bitcastU32toF32 } from "../shader/std";
	import {
		PixelFormat, doorDepthZeroToOne, doorDestroyImage, doorDestroyView, doorMakeDataImage, doorMakeTextureView,
		doorOriginTopLeft, doorSubmitFrame, doorUpdateDataFloats,
	} from "../gpu/doorGpu";
	import {
		Allowed, Around, EXACT, Written, bothTargets, closeDoor, differs, dropped, emitting, nothingAround, openDoor, placeAround, played, words,
		worldAt, writable,
	} from "./particlePairs";
	import { STEP } from "./particlePairs";
	import { GPU_SIM_MIN_CAPACITY, autoGpu } from "../particles/simTarget";
	import { Scene2D } from "../void2d/node";
	import "../void2d/scene";
	import { particles, play, update } from "../void2d/particles2d";
	import { rgba } from "../void2d/color";
	import { identity2d, whiteTile } from "../void2d/types";
	import { FIELD_TOLERANCE, sphereField, twoTriangles } from "./particleVolumes";

	const NO_BOX: Vec3 = vec3(0.0, 0.0, 0.0);

	function ball(at: Vec3, radius: float32, layer: int32): ParticleCollider {
		return { shape: ColliderShape.Sphere, center: at, extents: NO_BOX, end: NO_BOX, radius, layer };
	}

	// One start size for all and none of the looks over lifetime, which a hit's lifetimeLoss would show one
	// step apart on the two targets.
	function plainLooks(shape: ShapeType, target: SimTarget): ParticleSystemAsset {
		let a = emitting(shape, target);
		a.main.startSize3D = false;
		a.main.startSizeX = constantCurve(0.1);
		a.sizeOverLifetime.enabled = false;
		a.colorOverLifetime.enabled = false;
		return a;
	}

	function struck(target: SimTarget): ParticleSystemAsset {
		let a = plainLooks(ShapeType.Cone, target);
		a.collision = {
			...a.collision, enabled: true, collisionType: CollisionType.World, bounce: twoConstants(0.3, 0.8),
			dampen: constantCurve(0.1), lifetimeLoss: constantCurve(0.05), minKillSpeed: 0.2, collidesWith: 0b101,
			planes: [{ point: vec3(0.0, -0.6, 0.0), normal: vec3(0.0, 1.0, 0.0) }],
		};
		a.trigger = {
			...a.trigger, enabled: true, inside: TriggerAction.Ignore, enter: TriggerAction.Kill,
			colliders: [
				ball(vec3(1.5, 0.5, 1.0), 0.5, 0),
				{ shape: ColliderShape.Box, center: vec3(0.0, 1.8, 0.0), extents: vec3(3.0, 0.2, 3.0), end: NO_BOX, radius: 0.0, layer: 0 },
			],
		};
		return a;
	}

	const FORKING: Allowed = { ...EXACT, strays: 0.02, least: 400 };

	test "planes, colliders by layer and triggers that kill stop the same particles on both targets" {
		openDoor();
		const around: Around = {
			...nothingAround(),
			colliders: [
				ball(vec3(0.8, 0.2, 0.4), 0.4, 0), ball(vec3(0.0, 0.5, 0.0), 5.0, 1),
				{ shape: ColliderShape.Capsule, center: vec3(1.0, 0.0, -1.0), extents: NO_BOX, end: vec3(2.0, 0.6, -1.0), radius: 0.3, layer: 2 },
				{ shape: ColliderShape.Box, center: vec3(-0.8, 0.0, 0.0), extents: vec3(0.2, 0.6, 0.6), end: NO_BOX, radius: 0.0, layer: 0 },
			],
		};
		const what = bothTargets("surfaces and triggers", struck, identity(), around, FORKING);
		assert what == "";
	}

	function field(shape: ForceFieldShape, at: Vec3, layer: int32): ForceField {
		return {
			shape, position: at, startRange: 0.5, endRange: 3.0, length: 2.0, direction: vec3(1.0, 2.0, 0.0), gravity: 1.5,
			gravityFocus: 0.3, drag: 0.4, multiplyDragByParticleSize: layer == 0, multiplyDragByParticleVelocity: layer == 0, layer,
		};
	}

	function pushedBy(target: SimTarget): ParticleSystemAsset {
		let a = plainLooks(ShapeType.Sphere, target);
		a.externalForces = { ...a.externalForces, enabled: true, multiplier: twoConstants(0.5, 1.0), influenceMask: 0b11 };
		a.accelerations = {
			enabled: true, linear: twoConstants(-0.5, 1.0), radial: constantCurve(-1.2),
			tangential: curveOf(2.0, { keys: [key(0.0, 0.0), key(1.0, 1.0)] }),
		};
		a.conformToSphere = { ...a.conformToSphere, enabled: true, center: vec3(1.0, 0.5, 0.0), radius: 0.8, attractionForce: 4.0 };
		return a;
	}

	test "force fields, Godot's accelerations and the pull onto a sphere match on both targets" {
		openDoor();
		const around: Around = {
			...nothingAround(),
			forceFields: [
				field(ForceFieldShape.Sphere, vec3(0.5, 0.5, 0.0), 0), field(ForceFieldShape.Box, vec3(-1.0, 0.0, 1.0), 1),
				field(ForceFieldShape.Cylinder, vec3(1.0, 0.0, 0.0), 1), field(ForceFieldShape.Hemisphere, vec3(0.0, 0.0, 0.0), 2),
			],
		};
		const what = bothTargets("force fields", pushedBy, identity(), around, FORKING);
		assert what == "";
	}

	// A smooth whirl about y over 8 texels a side: a linear filter's eight bits then move a value little.
	function whirl(): ParticleVolume {
		let texels: float32[] = [];
		for (let z = 0; z < 8; z++) {
			for (let y = 0; y < 8; y++) {
				for (let x = 0; x < 8; x++) {
					texels.push(0.5 - ((z as float32) - 3.5) / 16.0);
					texels.push(0.55);
					texels.push(0.5 + ((x as float32) - 3.5) / 16.0);
					texels.push(1.0);
				}
			}
		}
		return {
			texture: { width: 8, height: 8, depth: 8, texels }, position: vec3(0.5, 0.5, 0.0), rotation: vec3(0.0, 20.0, 0.0),
			scale: vec3(3.0, 3.0, 3.0),
		};
	}

	// The device filters a texture with eight bits of a texel's width, the CPU target with all it has.
	const FILTERED: Allowed = { ...EXACT, strays: 0.03, least: 400, near: 0.01 };

	test "a vector field draws particles the same way on both targets, closed or repeating" {
		openDoor();
		for (const closed of [true, false]) {
			const make = (target: SimTarget): ParticleSystemAsset => {
				let a = plainLooks(ShapeType.Sphere, target);
				a.vectorField = { ...a.vectorField, enabled: true, intensity: 1.5, relative: closed, drag: 2.0, closed, conserveMagnitude: closed };
				return a;
			};
			const what = bothTargets(
				`vector field${closed ? " closed" : ""}`, make, identity(), { ...nothingAround(), vectorField: whirl() }, FILTERED,
			);
			assert what == "";
		}
	}

	test "a distance field stops particles and draws them to its surface on both targets" {
		openDoor();
		for (const mode of [SdfCollision.Solid, SdfCollision.Inverted, SdfCollision.None]) {
			const make = (target: SimTarget): ParticleSystemAsset => {
				let a = plainLooks(ShapeType.Sphere, target);
				a.shape.radius = 0.2;
				a.collision = { ...a.collision, enabled: mode != SdfCollision.None, sdf: mode, bounce: constantCurve(0.4), radiusScale: 0.5 };
				a.conformToSdf = { ...a.conformToSdf, enabled: mode == SdfCollision.None, attractionForce: 6.0 };
				return a;
			};
			const at = mode == SdfCollision.Inverted ? vec3(0.2, 0.2, 0.0) : vec3(0.3, -1.3, 0.0);
			const what = bothTargets(
				`distance field ${mode}`, make, identity(), { ...nothingAround(), distanceField: sphereField(at) },
				{ ...FILTERED, strays: 0.05, near: 0.02, velocity: false },
			);
			assert what == "";
		}
	}

	test "spawns on a mesh and on a distance field stand at the same places on both targets" {
		openDoor();
		for (const by of [MeshShapeType.Vertex, MeshShapeType.Edge, MeshShapeType.Triangle]) {
			const make = (target: SimTarget): ParticleSystemAsset => {
				let a = plainLooks(ShapeType.Mesh, target);
				a.shape = {
					...a.shape, meshShapeType: by, normalOffset: 0.2, scale: vec3(0.5, 1.0, 0.25), rotation: vec3(20.0, 30.0, 0.0),
					randomDirectionAmount: by == MeshShapeType.Edge ? 0.3 : 0.0,
				};
				return a;
			};
			assert bothTargets(`mesh ${by}`, make, identity(), { ...nothingAround(), mesh: twoTriangles() }, EXACT) == "";
		}
		for (const thickness of [0.0, 0.3, 1.0] as float32[3]) {
			const make = (target: SimTarget): ParticleSystemAsset => {
				let a = plainLooks(ShapeType.DistanceField, target);
				a.shape.radiusThickness = thickness;
				return a;
			};
			// The way out of the surface is read from half floats on the GPU, 0.01 of the box apart, so it is
			// known to a few hundredths of its length.
			const around: Around = { ...nothingAround(), distanceField: sphereField(vec3(0.3, 0.5, -0.2)) };
			assert bothTargets(`field ${thickness}`, make, identity(), around, { ...FILTERED, near: 0.06, velocity: false }) == "";
			let still = make(SimTarget.Cpu);
			still.main.startSpeed = constantCurve(0.0);
			still.main.gravityModifier = constantCurve(0.0);
			still.shape.randomPositionAmount = 0.0;
			let placed = ParticleSystem.create(still, 9);
			if (!placed.ok) { throw new Error(`particleParityCheck: ${placed.error}`); }
			let sys = placeAround(placed.value, around);
			playSystem(sys, identity());
			for (let n = 0; n < 20; n++) { assert updateSystem(sys, STEP, identity()).ok; }
			let nearest: float32 = 9.0;
			let farthest: float32 = 0.0;
			for (let i = 0; i < sys.count; i++) {
				const from = placedAt(sys, i) - vec3(0.3, 0.5, -0.2);
				nearest = Math.min(nearest, from.length()) as float32;
				farthest = Math.max(farthest, from.length()) as float32;
			}
			console.log(`particleParityCheck field ${thickness}: ${sys.count} between ${nearest} and ${farthest} of a sphere of 1`);
			assert farthest < 1.0 + FIELD_TOLERANCE && nearest > 1.0 - 2.0 * thickness - 2.0 * FIELD_TOLERANCE;
			assert thickness == 0.0 || nearest < 1.0 - thickness * 0.5;
		}
	}

	// An orthographic or a perspective camera at `eye` looking at the origin, rows as math3d's.
	function lookingAt(eye: Vec3, orthographic: boolean): Mat4 {
		const f = vec3(-eye.x, -eye.y, -eye.z).normalized();
		const r = vec3(0.0, 1.0, 0.0).cross(f).normalized();
		const u = f.cross(r);
		const nearest: float32 = 1.0;
		const farthest: float32 = 20.0;
		const s: float32 = orthographic ? 0.25 : 1.5;
		const a: float32 = orthographic ? 1.0 / (farthest - nearest) : farthest / (farthest - nearest);
		const w: float32 = orthographic ? 0.0 : 1.0;
		return {
			m11: r.x * s, m12: u.x * s, m13: f.x * a, m14: f.x * w, m21: r.y * s, m22: u.y * s, m23: f.y * a, m24: f.y * w,
			m31: r.z * s, m32: u.z * s, m33: f.z * a, m34: f.z * w, m41: -r.dot(eye) * s, m42: -u.dot(eye) * s,
			m43: (-f.dot(eye) - nearest) * a, m44: orthographic ? 1.0 : -f.dot(eye),
		};
	}

	const FLOOR: float32 = -0.6;
	const SCREEN: int32 = 512;

	// The depth a floor at FLOOR leaves in a buffer seen through `viewProj`.
	function floorDepth(viewProj: Mat4): SceneDepth {
		const back = viewProj.inverse();
		const topLeft = doorOriginTopLeft() == 1;
		const through = (x: float32, y: float32, z: float32): Vec3 => {
			const w = x * back.m14 + y * back.m24 + z * back.m34 + back.m44;
			return vec3(
				(x * back.m11 + y * back.m21 + z * back.m31 + back.m41) / w, (x * back.m12 + y * back.m22 + z * back.m32 + back.m42) / w,
				(x * back.m13 + y * back.m23 + z * back.m33 + back.m43) / w,
			);
		};
		let texels: Vec<float32> = [];
		texels.length = SCREEN * SCREEN * 4;
		for (let j = 0; j < SCREEN; j++) {
			for (let i = 0; i < SCREEN; i++) {
				const x: float32 = ((i as float32) + 0.5) / (SCREEN as float32) * 2.0 - 1.0;
				const y: float32 = (((j as float32) + 0.5) / (SCREEN as float32) * 2.0 - 1.0) * ((topLeft ? -1.0 : 1.0) as float32);
				const a = through(x, y, 0.0);
				const b = through(x, y, 1.0);
				const t = (FLOOR - a.y) / (b.y - a.y);
				let depth: float32 = 1.0;
				if (t > 0.0 && t < 1.0) {
					const p = vec3(a.x + (b.x - a.x) * t, FLOOR, a.z + (b.z - a.z) * t);
					depth = (p.x * viewProj.m13 + p.y * viewProj.m23 + p.z * viewProj.m33 + viewProj.m43)
						/ (p.x * viewProj.m14 + p.y * viewProj.m24 + p.z * viewProj.m34 + viewProj.m44);
				}
				texels[(j * SCREEN + i) * 4] = doorDepthZeroToOne() ? depth : depth * 0.5 + 0.5;
			}
		}
		const image = doorMakeDataImage(SCREEN, SCREEN, PixelFormat.Rgba32f as int32);
		if (doorUpdateDataFloats(image, texels) != 1) { throw new Error("particleParityCheck: the depth was refused"); }
		return {
			view: doorMakeTextureView(image), camera: depthCamera(viewProj, SCREEN, SCREEN, topLeft, doorDepthZeroToOne()),
		};
	}

	// The CPU target has the floor as a plane, the GPU's knows it from the depth buffer alone.
	test "particles land on what a camera's depth buffer shows, in either space and projection" {
		openDoor();
		for (const orthographic of [true, false]) {
			for (const space of [SimulationSpace.World, SimulationSpace.Local]) {
				const make = (target: SimTarget): ParticleSystemAsset => {
					let a = plainLooks(ShapeType.Sphere, target);
					a.main.simulationSpace = space;
					a.shape.radius = 0.3;
					a.emission.rateOverDistance = constantCurve(0.0);
					a.collision = { ...a.collision, enabled: true, bounce: constantCurve(0.3), radiusScale: 0.0 };
					if (target == SimTarget.Gpu) { a.collision.depth = true; }
					if (target == SimTarget.Cpu) {
						a.collision.planes = [{ point: vec3(0.0, FLOOR, 0.0), normal: vec3(0.0, 1.0, 0.0) }];
					}
					return a;
				};
				const seen = floorDepth(lookingAt(vec3(0.0, 5.0, -5.0), orthographic));
				const onCpu = ParticleSystem.create(make(SimTarget.Cpu), 77);
				const onGpu = ParticleSystem.create(make(SimTarget.Gpu), 77);
				if (!onCpu.ok || !onGpu.ok) { throw new Error("particleParityCheck: depth refused"); }
				let cpu = onCpu.value;
				let gpu = onGpu.value;
				gpu.sceneDepth = seen;
				playSystem(cpu, identity());
				playSystem(gpu, identity());
				for (let n = 0; n < 40; n++) {
					assert updateSystem(cpu, STEP, identity()).ok && updateSystem(gpu, STEP, identity()).ok;
				}
				// A texel is 0.016 to 0.026 of the floor wide, so a landing is that near.
				const what = differs(
					`depth ${orthographic ? "orthographic" : "perspective"} ${space}`, cpu, gpu,
					{ ...EXACT, strays: 0.05, least: 400, near: 0.05, velocity: false },
				);
				closeGpuTarget(gpu);
				assert what == "";
			}
		}
	}

	test "spawns on what a camera sees stand on the floor it saw and leave it upward" {
		openDoor();
		for (const orthographic of [true, false]) {
			for (const space of [SimulationSpace.World, SimulationSpace.Local]) {
				let a = plainLooks(ShapeType.SceneDepth, SimTarget.Gpu);
				a.main.simulationSpace = space;
				a.main.gravityModifier = constantCurve(0.0);
				a.main.startSpeed = constantCurve(0.0);
				a.shape.randomPositionAmount = 0.0;
				const refused = ParticleSystem.create({ ...a, simTarget: SimTarget.Cpu }, 5);
				assert !refused.ok && refused.error == ParticleSystemError.CpuTargetCannotRun;
				const made = ParticleSystem.create(a, 5);
				if (!made.ok) { throw new Error(`particleParityCheck: ${made.error}`); }
				let sys = made.value;
				const placed = translation(0.4, 0.2, 0.0);
				playSystem(sys, placed);
				assert updateSystem(sys, STEP, placed).ok;
				assert words(gpuTargetOf(sys).countersBuffer(), COUNTERS)[COUNT_ALIVE] == 0;
				sys.sceneDepth = floorDepth(lookingAt(vec3(0.0, 5.0, -5.0), orthographic));
				for (let n = 0; n < 20; n++) { assert updateSystem(sys, STEP, placed).ok; }
				const sim = gpuTargetOf(sys);
				const count = words(sim.countersBuffer(), COUNTERS)[COUNT_ALIVE] as int32;
				const list = words(sim.aliveList(), sim.capacity);
				const columns = words(sim.columnsBuffer(), PARTICLE_COLUMNS * sim.stride);
				const floor: float32 = space == SimulationSpace.Local ? FLOOR - 0.2 : FLOOR;
				let wrong: int32 = 0;
				let left: int32 = 0;
				for (let k = 0; k < count; k++) {
					const slot = list[k] as int32;
					const y = bitcastU32toF32(columns[POS_Y * sim.stride + slot]);
					const x = bitcastU32toF32(columns[POS_X * sim.stride + slot]);
					if (Math.abs(y - floor) > 0.01) { wrong++; }
					left += x < 0.0 ? 1 : 0;
				}
				console.log(`particleParityCheck seen: ${count} spawned, ${wrong} off the floor, ${left} on its left`);
				closeGpuTarget(sys);
				assert count > 100 && wrong == 0 && left > count / 5 && left < count * 4 / 5;
			}
		}
	}

	function givenByEmitter(target: SimTarget, mode: InheritVelocityMode): ParticleSystemAsset {
		let a = emitting(ShapeType.Donut, target);
		a.main.gravityModifier = twoCurves(1.0, { keys: [key(0.0, 0.2), key(1.0, 1.0)] }, { keys: [key(0.0, 1.0), key(1.0, 1.5)] });
		a.inheritVelocity = { enabled: true, mode, curve: twoConstants(0.2, 0.7) };
		a.lifetimeByEmitterSpeed = {
			enabled: true, curve: curveOf(1.0, { keys: [key(0.0, 1.2), key(1.0, 0.6)] }), range: { min: 0.0, max: 6.0 },
		};
		a.forceOverLifetime = {
			...a.forceOverLifetime, enabled: true, randomized: true, x: twoConstants(-3.0, 3.0), y: twoConstants(0.0, 2.0),
		};
		a.limitVelocityOverLifetime = {
			...a.limitVelocityOverLifetime, enabled: true, separateAxes: true, space: SimulationSpace.Local,
			limitX: constantCurve(1.0), limitY: constantCurve(1.5), limitZ: constantCurve(0.8), dampen: 0.3,
		};
		a.shape.arcSpeed = curveOf(1.3, { keys: [key(0.0, 0.5), key(1.0, 1.0)] });
		return a;
	}

	test "gravity over the cycle, randomized force, a limit in the other space and the emitter's velocity match" {
		openDoor();
		for (const mode of [InheritVelocityMode.Initial, InheritVelocityMode.Current]) {
			const make = (target: SimTarget): ParticleSystemAsset => givenByEmitter(target, mode);
			assert bothTargets(`emitter velocity ${mode}`, make, scaling(1.2, 1.0, 0.9)) == "";
		}
	}

	test "an app's module and a prewarmed cycle give the same particles on both targets" {
		openDoor();
		const turning = (target: SimTarget): ParticleSystemAsset => {
			let a = emitting(ShapeType.Cone, target);
			a.modules = [
				{ module: swirlModule, values: [vec4f(2.0, 0.0, 0.0, 0.0), vec4f(0.0, 4.0, 1.0, 0.0)] },
				{ module: swirlModule, values: [vec4f(-0.5, 0.0, 0.0, 0.0), vec4f(3.0, 0.0, 0.0, 0.0)] },
			];
			return a;
		};
		assert bothTargets("app modules", turning, identity()) == "";
		const warm = (target: SimTarget): ParticleSystemAsset => {
			let a = turning(target);
			a.main.startDelay = constantCurve(0.0);
			a.main.prewarm = true;
			return a;
		};
		let pair = played("prewarm", warm, identity(), nothingAround(), 0);
		assert differs("prewarm", pair.cpu, pair.gpu, EXACT) == "";
		closeGpuTarget(pair.gpu);
	}

	const EYE: Vec3 = vec3(0.5, 1.0, 5.0);
	const FORWARD: Vec3 = vec3(0.0, -0.2, -0.98);

	function sortValue(mode: ParticleSortMode, p: Vec3, age: float32): float32 {
		if (mode == ParticleSortMode.OldestInFront || mode == ParticleSortMode.YoungestInFront) { return age; }
		const away = p - EYE;
		return mode == ParticleSortMode.Distance || mode == ParticleSortMode.DistanceReverse ? away.length() : away.dot(FORWARD);
	}

	// How many places of the draw order hold a particle whose sort value is not the CPU order's there, and
	// how many slots the order holds twice.
	function sortsApart(mode: ParticleSortMode): int32 {
		const make = (target: SimTarget): ParticleSystemAsset => {
			let a = emitting(ShapeType.Sphere, target);
			a.renderer.sortMode = mode;
			return a;
		};
		let pair = played(`sort ${mode}`, make, identity(), nothingAround());
		const sim = gpuTargetOf(pair.gpu);
		let order = GpuOrder.none();
		const slots = orderGpu(order, sim, { sort: mode, eye: EYE, forward: FORWARD, toWorld: axisRows(identity()), seen: everything() });
		doorSubmitFrame();
		const count = words(sim.countersBuffer(), COUNTERS)[COUNT_ALIVE] as int32;
		const listed = words(slots, sim.capacity);
		const columns = words(sim.columnsBuffer(), sim.stride * PARTICLE_COLUMNS);
		let writer = ParticleWriter3D.create();
		const cpu = pair.cpu;
		const placedOnCpu = drawOrder(writer, cpu, EYE, FORWARD, 1, cpu.count);
		if (!placedOnCpu.ok) { throw new Error("particleParityCheck: drawOrder refused"); }
		let apart: int32 = count > cpu.count ? count - cpu.count : cpu.count - count;
		let seen: Vec<boolean> = [];
		seen.length = sim.capacity;
		for (let k = 0; k < count && k < cpu.count; k++) {
			const slot = listed[k] as int32;
			if (slot < 0 || slot >= sim.capacity || seen[slot]) {
				apart++;
				continue;
			}
			seen[slot] = true;
			const at = (c: int32): float32 => bitcastU32toF32(columns[c * sim.stride + slot]);
			const i = writer.order[k];
			const want = (c: int32): float32 => cpu.data[c * cpu.stride + i];
			const got = sortValue(mode, vec3(at(POS_X), at(POS_Y), at(POS_Z)), at(AGE));
			const wanted = sortValue(mode, vec3(want(POS_X), want(POS_Y), want(POS_Z)), want(AGE));
			if (Math.abs(got - wanted) > 1e-3) { apart++; }
		}
		console.log(`particleParityCheck sort ${mode}: ${count} drawn, ${apart} apart`);
		order.destroy();
		closeGpuTarget(pair.gpu);
		return count < 1100 ? count : apart;
	}

	test "every sort mode draws the GPU target's particles in the CPU target's order" {
		openDoor();
		for (const mode of [
			ParticleSortMode.Distance, ParticleSortMode.DistanceReverse, ParticleSortMode.Depth, ParticleSortMode.DepthReverse,
			ParticleSortMode.OldestInFront, ParticleSortMode.YoungestInFront,
		]) {
			assert sortsApart(mode) == 0;
		}
	}

	// The particles a narrow view of half the system draws: every one of them the CPU's sphere test shows,
	// give or take a border the width of the two targets' difference, and in the order of the sort.
	function seenRight(what: string, stretch: boolean, sortMode: ParticleSortMode, scale: Mat4 | null = null): boolean {
		const make = (target: SimTarget): ParticleSystemAsset => {
			let a = emitting(ShapeType.Sphere, target);
			if (scale !== null) { a.main.simulationSpace = SimulationSpace.Local; }
			a.renderer = { ...a.renderer, sortMode, renderMode: stretch ? RenderMode.Stretch : RenderMode.Billboard, lengthScale: 0.3, velocityScale: 0.2 };
			return a;
		};
		let pair = played(what, make, scale ?? identity(), nothingAround());
		const emitter = pair.cpu.world;
		const camera: Camera3D = {
			position: scale === null ? EYE : vec3(emitter.m41 + 0.7, emitter.m42, 5.0), yaw: 0.0, pitch: 0.0, nearPlane: 0.1, farPlane: 30.0, projection: { kind: ProjectionKind.Perspective, fovY: 0.3 },
		};
		const resolved = camera.resolve(64, 64);
		if (!resolved.ok) { throw new Error("particleParityCheck: the camera was refused"); }
		const view = Frustum3D.fromMatrix(resolved.value.viewProj);
		const sim = gpuTargetOf(pair.gpu);
		const written = writable(sim.capacity * PARTICLE_VISUAL_INSTANCE_STRIDE);
		const whole = vec4f(0.0, 0.0, 1.0, 1.0);
		const drawn = (planes: Vec<Vec4>): int32 => {
			writeGpuTargetVisuals(pair.gpu, EYE, FORWARD, whole, NO_BOX, { instances: written.instances, record: written.record }, planes);
			doorSubmitFrame();
			return words(written.record, 5)[1] as int32;
		};
		const all = drawn([]);
		const count = drawn(planesOf(view));
		const rows = words(written.instances, sim.capacity * PARTICLE_VISUAL_INSTANCE_STRIDE);
		const cpu = pair.cpu;
		let inside: int32 = 0;
		let near: int32 = 0;
		for (let i = 0; i < cpu.count; i++) {
			const at = (c: int32): float32 => cpu.data[c * cpu.stride + i];
			let reach: float32 = vec3(at(SIZE_X), at(SIZE_Y), at(SIZE_Z)).length() * 0.5;
			const went = vec3(at(MOVE_X), at(MOVE_Y), at(MOVE_Z));
			if (stretch) { reach += (Math.abs(at(SIZE_Y)) as float32) * 0.3 + (scale === null ? went : went.transformDirection(emitter)).length() * 0.2; }
			const p = placedAt(cpu, i);
			if (view.intersectsSphere(p, reach - 0.002)) { inside++; }
			if (view.intersectsSphere(p, reach + 0.002)) { near++; }
		}
		let unordered: int32 = 0;
		let before: float32 = 1e9;
		for (let k = 0; k < count; k++) {
			const at = (c: int32): float32 => bitcastU32toF32(rows[k * PARTICLE_VISUAL_INSTANCE_STRIDE + c]);
			const away = (vec3(at(0), at(1), at(2)) - EYE).length();
			if (sortMode == ParticleSortMode.Distance && away > before + 1e-4) { unordered++; }
			before = away;
		}
		console.log(`particleParityCheck view ${what}: ${cpu.count} live, ${all} drawn without a view, ${count} with it, the CPU shows ${inside} to ${near}, ${unordered} out of order`);
		dropped(written);
		closeGpuTarget(pair.gpu);
		return all == cpu.count && count >= inside && count <= near && count > 100 && count < cpu.count - 100 && unordered == 0;
	}

	test "a camera's view leaves out the particles it does not show and no other" {
		openDoor();
		assert seenRight("billboards", false, ParticleSortMode.None);
		assert seenRight("sorted billboards", false, ParticleSortMode.Distance);
		assert seenRight("stretched", true, ParticleSortMode.None);
		assert seenRight("stretched in a scaled local system", true, ParticleSortMode.None, scaling(1.5, 0.75, 2.0));
	}

	function meshes(target: SimTarget, alignment: RenderAlignment): ParticleSystemAsset {
		let a = emitting(ShapeType.Sphere, target);
		a.main.startRotation3D = true;
		a.main.startRotationX = twoConstants(-1.0, 1.0);
		a.main.startRotationY = constantCurve(0.4);
		a.main.startRotationZ = twoConstants(0.0, 2.0);
		a.renderer = {
			...a.renderer, renderMode: RenderMode.Mesh, alignment, meshCount: 3, meshWeights: [1.0, 0.5, 2.0, 0.0],
			meshDistribution: MeshDistribution.NonUniformRandom, pivot: vec3(0.1, -0.2, 0.3), flip: vec3(0.3, 0.0, 0.6),
		};
		return a;
	}

	test "systems of several assets stepped in one frame each keep to the CPU target" {
		openDoor();
		const makes: Vec<(target: SimTarget) => ParticleSystemAsset> = [
			(target: SimTarget): ParticleSystemAsset => plainLooks(ShapeType.Sphere, target),
			(target: SimTarget): ParticleSystemAsset => pushedBy(target),
			(target: SimTarget): ParticleSystemAsset => plainLooks(ShapeType.Box, target),
			(target: SimTarget): ParticleSystemAsset => struck(target),
		];
		let cpus: Vec<ParticleSystem> = [];
		let gpus: Vec<ParticleSystem> = [];
		for (const make of makes) {
			for (const target of [SimTarget.Cpu, SimTarget.Gpu]) {
				const made = ParticleSystem.create(make(target), 11);
				if (!made.ok) { throw new Error(`particleParityCheck: ${made.error}`); }
				let sys = made.value;
				playSystem(sys, worldAt(0, identity()));
				if (target == SimTarget.Cpu) { cpus.push(sys); } else { gpus.push(sys); }
			}
		}
		for (let n = 1; n <= 60; n++) {
			for (let i = 0; i < makes.length; i++) {
				let cpu = cpus[i];
				let gpu = gpus[i];
				assert updateSystem(cpu, STEP as float64, worldAt(n, identity())).ok;
				assert updateSystem(gpu, STEP as float64, worldAt(n, identity())).ok;
				cpus[i] = cpu;
				gpus[i] = gpu;
			}
			doorSubmitFrame();
		}
		for (let i = 0; i < makes.length; i++) {
			assert differs(`together ${i}`, cpus[i], gpus[i], { ...EXACT, strays: 0.02, least: 100, near: 0.01, velocity: false }) == "";
			let gpu = gpus[i];
			closeGpuTarget(gpu);
			gpus[i] = gpu;
		}
	}

	test "each mesh's stream holds the particles that draw it, placed as the CPU target places them" {
		openDoor();
		const sizes: Vec<Vec3> = [vec3(1.0, 1.0, 1.0), vec3(2.0, 1.0, 0.5), vec3(0.3, 0.6, 1.5)];
		const up = vec3(0.0, 1.0, 0.0);
		for (const alignment of [RenderAlignment.View, RenderAlignment.World, RenderAlignment.Velocity]) {
			const make = (target: SimTarget): ParticleSystemAsset => meshes(target, alignment);
			let pair = played(`meshes ${alignment}`, make, identity(), nothingAround());
			const sim = gpuTargetOf(pair.gpu);
			const stride = PARTICLE_MESH_INSTANCE_STRIDE;
			let written: Vec<Written> = [];
			let streams: Vec<MeshStream> = [];
			for (let m = 0; m < 3; m++) {
				const w = writable(sim.capacity * stride);
				written.push(w);
				streams.push({ bounds: sizes[m], indices: 36, stream: { instances: w.instances, record: w.record } });
			}
			writeGpuTargetMeshes(pair.gpu, EYE, FORWARD, up, streams);
			doorSubmitFrame();
			let rows: Vec<float32> = [];
			rows.length = pair.cpu.count * stride;
			let runs: Vec<MeshRun> = [];
			runs.length = pair.cpu.count;
			let writer = ParticleWriter3D.create();
			const wrote = writeMeshParticles(writer, pair.cpu, EYE, FORWARD, up, sizes, MeshDrawOrder.AsDrawn, rows, runs);
			if (!wrote.ok) { throw new Error(`particleParityCheck: writeMeshParticles refused ${wrote.error}`); }
			const count = words(sim.countersBuffer(), COUNTERS)[COUNT_ALIVE] as int32;
			const list = words(sim.aliveList(), sim.capacity);
			const seeds = words(sim.seedsBuffer(), sim.capacity);
			let bySeed = new Map<uint32, int32>();
			for (let i = 0; i < pair.cpu.count; i++) { bySeed.set(pair.cpu.seeds[i], i); }
			let drawn: int32[3] = [0, 0, 0];
			let wrong: int32 = 0;
			for (let m = 0; m < 3; m++) {
				const got = words(written[m].instances, sim.capacity * stride);
				const record = words(written[m].record, 5);
				if (record[0] != 36 || record[1] as int32 != count) { wrong++; }
				for (let k = 0; k < count; k++) {
					const seed = seeds[list[k] as int32];
					const i = bySeed.get(seed);
					if (i == null) { continue; }
					const at = (c: int32): float32 => bitcastU32toF32(got[k * stride + c]);
					let off = false;
					if (meshIndexOf(pair.cpu.asset.renderer, seed) == m) {
						drawn[m] = drawn[m] + 1;
						for (let c = 0; c < stride; c++) { off = off || Math.abs(at(c) - rows[i * stride + c]) > 2e-3; }
					} else {
						for (let c = 0; c < 12; c++) { off = off || at(c) != 0.0; }
					}
					if (off) { wrong++; }
				}
			}
			console.log(`particleParityCheck meshes ${alignment}: ${drawn[0]}, ${drawn[1]}, ${drawn[2]} drawn of ${count}, ${wrong} wrong`);
			for (const w of written) { dropped(w); }
			closeGpuTarget(pair.gpu);
			assert wrong == 0 && drawn[0] > 100 && drawn[1] > 50 && drawn[2] > 200;
		}
	}

	function childOf(target: SimTarget, rate: float32): ParticleSystemAsset {
		let a = plainLooks(ShapeType.Sphere, target);
		a.main.startDelay = constantCurve(0.0);
		a.main.duration = 1.0;
		a.main.startLifetime = twoConstants(0.3, 0.6);
		a.main.startSpeed = constantCurve(0.8);
		a.emission.rateOverTime = constantCurve(rate);
		a.emission.rateOverDistance = constantCurve(rate > 0.0 ? 2.0 : 0.0);
		a.emission.bursts = [];
		if (rate == 0.0) {
			a.emission.bursts = [{ time: 0.0, count: twoConstants(1.0, 4.0), cycleCount: 1, repeatInterval: 0.01, probability: 1.0 }];
		}
		return a;
	}

	// A parent whose birth, death and landing each bear children, all of them on `target`.
	function family(target: SimTarget): Vec<ParticleSystemAsset> {
		let parent = plainLooks(ShapeType.Cone, target);
		parent.emission.rateOverTime = constantCurve(400.0);
		parent.main.startLifetime = twoConstants(0.2, 0.6);
		parent.main.startSizeX = twoConstants(0.1, 0.3);
		parent.main.startColor = emitting(ShapeType.Cone, target).main.startColor;
		parent.collision = {
			...parent.collision, enabled: true, bounce: constantCurve(0.5),
			planes: [{ point: vec3(0.0, -0.3, 0.0), normal: vec3(0.0, 1.0, 0.0) }],
		};
		const inherits = SubEmitterProperty.InheritColor | SubEmitterProperty.InheritSize;
		parent.subEmitters = {
			enabled: true,
			subEmitters: [
				{ system: 1, subEmitterType: SubEmitterType.Birth, properties: inherits, emitProbability: 0.7 },
				{ system: 2, subEmitterType: SubEmitterType.Death, properties: inherits, emitProbability: 0.8 },
				{ system: 3, subEmitterType: SubEmitterType.Collision, properties: inherits, emitProbability: 1.0 },
			],
		};
		return [parent, childOf(target, 15.0), childOf(target, 0.0), childOf(target, 0.0)];
	}

	function sized(maxParticles: int32): ParticleSystemAsset {
		let a = emitting(ShapeType.Sphere, SimTarget.Auto);
		a.main.maxParticles = maxParticles;
		return a;
	}

	function targetOf(systems: Vec<ParticleSystemAsset>): SimTarget {
		const made = EffectInstance.create({ systems }, 5);
		if (!made.ok) { throw new Error(`particleParityCheck: effect ${made.error.kind} ${made.error.cause}`); }
		return made.value.simTarget;
	}

	test "an effect under Auto takes the GPU where its systems hold enough particles on average and none needs the CPU" {
		openDoor();
		const least = GPU_SIM_MIN_CAPACITY;
		const picked = autoGpu() ? SimTarget.Gpu : SimTarget.Cpu;
		assert targetOf([sized(least)]) == picked && targetOf([sized(least * 2 - 16), sized(16)]) == picked;
		assert targetOf([sized(least - 1)]) == SimTarget.Cpu && targetOf([sized(least * 2 - 17), sized(16)]) == SimTarget.Cpu;
		assert targetOf([sized(least), { ...sized(least), simTarget: SimTarget.Cpu }]) == SimTarget.Cpu;
		let read = sized(least);
		read.customData.enabled = true;
		assert targetOf([sized(least), read]) == SimTarget.Cpu;
	}

	test "an effect on the GPU steps only while it is played, and plays again after it is closed" {
		openDoor();
		const made = EffectInstance.create({ systems: family(SimTarget.Gpu) }, 5);
		if (!made.ok) { throw new Error(`particleParityCheck: effect ${made.error.kind} ${made.error.cause}`); }
		let effect = made.value;
		const alive = (): int32 => words(gpuTargetOf(effect.systems[1]).countersBuffer(), COUNTERS)[COUNT_ALIVE] as int32;
		assert updateEffect(effect, STEP, identity()).ok;
		for (let round = 0; round < 2; round++) {
			playEffect(effect, identity());
			for (let n = 0; n < 20; n++) { assert updateEffect(effect, STEP, identity()).ok; }
			assert alive() > 0;
			closeEffect(effect);
			assert updateEffect(effect, STEP, identity()).ok;
		}
	}

	test "a 2D scene keeps an effect on the CPU, whose particles it draws, however large" {
		openDoor();
		const made = Scene2D.create(rgba(0.0, 0.0, 0.0, 1.0)).particles({ systems: [sized(4096)] }, [whiteTile(1.0, 1.0)], 3);
		if (!made.ok) { throw new Error(`particleParityCheck: 2D effect ${made.error.kind}`); }
		let emitter = made.value;
		emitter.play(identity2d());
		for (let n = 0; n < 3; n++) { assert emitter.update(STEP as float64, identity2d(), 0.0).ok; }
		assert emitter.effect.simTarget == SimTarget.Cpu && emitter.cells.length > 0;
	}

	test "an effect's birth, death and collision sub-emitters bear the same children on both targets" {
		openDoor();
		const onCpu = EffectInstance.create({ systems: family(SimTarget.Cpu) }, 5);
		const onGpu = EffectInstance.create({ systems: family(SimTarget.Gpu) }, 5);
		if (!onCpu.ok) { throw new Error(`particleParityCheck: effect ${onCpu.error.kind} ${onCpu.error.cause}`); }
		if (!onGpu.ok) { throw new Error(`particleParityCheck: GPU effect ${onGpu.error.kind} ${onGpu.error.cause}`); }
		let cpu = onCpu.value;
		let gpu = onGpu.value;
		assert cpu.simTarget == SimTarget.Cpu && gpu.simTarget == SimTarget.Gpu;
		playEffect(cpu, identity());
		playEffect(gpu, identity());
		for (let n = 1; n <= 40; n++) {
			assert updateEffect(cpu, STEP, worldAt(n, identity())).ok && updateEffect(gpu, STEP, worldAt(n, identity())).ok;
		}
		const names: string[] = ["parent", "birth", "death", "collision"];
		let broke = "";
		for (let s = 0; s < 4; s++) {
			const what = differs(`effect ${names[s]}`, cpu.systems[s], gpu.systems[s], { ...EXACT, strays: 0.03, least: 60, quads: false });
			if (broke == "") { broke = what; }
		}
		closeEffect(gpu);
		assert broke == "";
	}

	test "one device served every test above and closes" {
		assert closeDoor() <= 1;
	}
}
