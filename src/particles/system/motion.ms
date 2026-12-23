import { Vec3, vec3, Mat4, inverseAffine, transformDirection, position } from "../../math/math3d";
import {
	SimulationSpace, InheritVelocityMode, ParticleCollider, CollisionType, NoiseModule,
} from "../asset";
import {
	DRAW_FORCE, DRAW_LIMIT, DRAW_TURBULENCE, DRAW_VELOCITY, DRAW_NOISE, DRAW_GRAVITY, DRAW_INHERIT,
	NoisePush, dragBySize, dragged, limited, noisePush, orbitVelocity,
} from "../simBlocks";
import { BATCH, CompiledMinMaxCurve, CurveMode, evaluateBatch, unitDraw } from "../curve";
import { CompiledCurves } from "../compiled";
import { noiseDrift, shaderNoiseScale, turbulenceDrift } from "../noise";
import { NOISE_RANGE, noiseRanges } from "../noiseFanOut";
import { NoiseRead, noiseBatch } from "../noiseRange";
import { Vec3f, Vec4f, vec3f, vec4f } from "../../shader/std";
import {
	colliderRows, conformSphere, forceFieldRows, readsDistanceField, sampleVolume, sdfPull, sdfRows,
	sdfSide, sdfTexels, spherePull, surfaceRows, vectorFieldRows,
} from "../collision";
import {
	DRAW_LINEAR_ACCELERATION, DRAW_RADIAL_ACCELERATION, DRAW_TANGENTIAL_ACCELERATION,
	ForceFieldRows, SdfRows, VectorFieldRows, accelerations, conformToSdf, conformToSphere,
	forceDraw, throughForceField, throughVectorField, vectorFieldPoint,
} from "../fieldBlock";
import {
	POS_X, POS_Y, POS_Z, VEL_X, VEL_Y, VEL_Z, MOVE_X, MOVE_Y, MOVE_Z, AGE, LIFETIME, SIZE_X,
	PENDING,
} from "../columns";
import { ParticleSystem } from "./state";
import { saturate, forBlock, ofBlock } from "./values";
import { normalizedTime } from "./clock";
import { requireVolumes } from "./placed";
import {
	KEPT_X, KEPT_Y, KEPT_Z, KEPT_SCALE, KEPT_SPIN, KEPT_SIZE, KEPT_LIFE, KEPT_COLUMNS, batchSize,
} from "./batch";
import { ageParticles } from "./age";
import { visitParticles } from "./visit";
import { writeLooks } from "./looks";
import { allBits } from "./events";

// The matrices that carry a direction between the module's space and the simulation's.
struct Spaces {
	toWorld: Mat4;
	toLocal: Mat4;
	local: boolean;
}

function intoSimulation(spaces: Spaces, moduleSpace: SimulationSpace, v: Vec3): Vec3 {
	if (spaces.local && moduleSpace == SimulationSpace.World) { return v.transformDirection(spaces.toLocal); }
	if (!spaces.local && moduleSpace == SimulationSpace.Local) { return v.transformDirection(spaces.toWorld); }
	return v;
}

function outOfSimulation(spaces: Spaces, moduleSpace: SimulationSpace, v: Vec3): Vec3 {
	if (spaces.local && moduleSpace == SimulationSpace.World) { return v.transformDirection(spaces.toWorld); }
	if (!spaces.local && moduleSpace == SimulationSpace.Local) { return v.transformDirection(spaces.toLocal); }
	return v;
}

// What the Noise module gives a batch where its field reads (x, y, z), remapped by its curves when they
// are on: the velocity in place of the field, the spin and the factor of the size.
function noisePushes(
	ref sys: ParticleSystem, seeds: uint32[BATCH], tNs: float32[BATCH], m: int32,
	ref x: float32[BATCH], ref y: float32[BATCH], ref z: float32[BATCH], ref spins: float32[BATCH], ref swells: float32[BATCH],
): void {
	const n: Borrow<NoiseModule> = sys.asset.noise;
	const c: Borrow<CompiledCurves> = sys.curves;
	let rs: float32[BATCH] = [0.0]; let at: float32[BATCH] = [0.0]; let places: float32[BATCH] = [0.0];
	let sx: float32[BATCH] = [0.0]; let sy: float32[BATCH] = [0.0]; let sz: float32[BATCH] = [0.0];
	for (let k = 0; k < m; k++) { rs[k] = unitDraw(seeds[k], DRAW_NOISE); }
	if (n.remapEnabled) {
		for (let k = 0; k < m; k++) { at[k] = (x[k] + 1.0) * 0.5; }
		evaluateBatch(c.noiseRemapX, at, rs, m, x);
		for (let k = 0; k < m; k++) { at[k] = (y[k] + 1.0) * 0.5; }
		evaluateBatch(c.noiseRemapY, at, rs, m, y);
		for (let k = 0; k < m; k++) { at[k] = (z[k] + 1.0) * 0.5; }
		evaluateBatch(c.noiseRemapZ, at, rs, m, z);
	}
	evaluateBatch(c.noiseStrengthX, tNs, rs, m, sx);
	evaluateBatch(n.separateAxes ? c.noiseStrengthY : c.noiseStrengthX, tNs, rs, m, sy);
	evaluateBatch(n.separateAxes ? c.noiseStrengthZ : c.noiseStrengthX, tNs, rs, m, sz);
	evaluateBatch(c.noisePosition, tNs, rs, m, places);
	evaluateBatch(c.noiseRotation, tNs, rs, m, spins);
	evaluateBatch(c.noiseSize, tNs, rs, m, swells);
	// Damping keeps the displacement of the field the same at any frequency (measured 2x the undamped
	// amplitude at frequency 0.5, tests/unity/goldens/noise_*).
	const damp: float32 = n.damping ? 1.0 / n.frequency : 1.0;
	for (let k = 0; k < m; k++) {
		const push: NoisePush = noisePush(vec3f(x[k], y[k], z[k]), vec3f(sx[k], sy[k], sz[k]), places[k] * damp, spins[k], swells[k]);
		x[k] = push.velocity.x;
		y[k] = push.velocity.y;
		z[k] = push.velocity.z;
		spins[k] = push.spin;
		swells[k] = push.size;
	}
}

// Godot's linear, radial and tangential accelerations of a particle `diff` from the emitter's origin,
// read from the velocity before this step's gravity (cpp:965-985).
function accelerationAt(sys: ParticleSystem, seed: uint32, tN: float32, vel: Vec3, diff: Vec3, gravity: Vec3): Vec3 {
	const c: Borrow<CompiledCurves> = sys.curves;
	const values: Vec3f = vec3f(
		c.linearAcceleration.evaluate(tN, unitDraw(seed, DRAW_LINEAR_ACCELERATION)),
		c.radialAcceleration.evaluate(tN, unitDraw(seed, DRAW_RADIAL_ACCELERATION)),
		c.tangentialAcceleration.evaluate(tN, unitDraw(seed, DRAW_TANGENTIAL_ACCELERATION)),
	);
	return ofBlock(accelerations(forBlock(vel), forBlock(diff), forBlock(gravity), values, sys.asset.space2D));
}

// Godot's turbulence mix: `v` turned toward the unit `toward` by `k`, its speed kept and raised by
// up to a fifth as `k` falls (cpp:1050-1052).
function steered(v: Vec3, toward: Vec3, k: float32): Vec3 {
	const speed: float32 = v.length() * (1.0 + (1.0 - k) * 0.2);
	return v.scaled(1.0 - k) + toward.scaled(speed * k);
}

function varies(c: CompiledMinMaxCurve): boolean {
	return c.mode == CurveMode.TwoConstants || c.mode == CurveMode.TwoCurves;
}

export function updateParticles(ref sys: ParticleSystem, h: float32): void {
	const local: boolean = sys.asset.main.simulationSpace == SimulationSpace.Local;
	const spaces: Spaces = { toWorld: sys.world, toLocal: sys.world.inverseAffine(), local: local };
	const emitterN: float32 = normalizedTime(sys);
	const gravityWorld: Vec3 = sys.gravity;
	const gravity: Vec3 = local ? gravityWorld.transformDirection(spaces.toLocal) : gravityWorld;
	const origin: Vec3 = local ? vec3(0.0, 0.0, 0.0) : sys.world.position();
	const stride: int32 = sys.stride;
	const flows: boolean = sys.asset.velocityOverLifetime.enabled;
	const limits: boolean = sys.asset.limitVelocityOverLifetime.enabled;
	const noises: boolean = sys.asset.noise.enabled;
	const forced: boolean = sys.asset.forceOverLifetime.enabled;
	const accelerates: boolean = sys.asset.accelerations.enabled;
	const steers: boolean = sys.asset.turbulence.enabled;
	const collides: boolean = sys.asset.collision.enabled;
	const triggered: boolean = sys.asset.trigger.enabled;
	const turbulence: NoiseRead = {
		directions: true, strength: sys.asset.turbulence.noiseStrength, scale: shaderNoiseScale(sys.asset.turbulence.noiseScale),
		octaves: vec4f(0.0, 0.0, 0.0, 0.0), quality: 0.0,
		drift: turbulenceDrift(sys.turbulenceTime, sys.asset.turbulence.noiseSpeed, sys.asset.turbulence.noiseSpeedRandom),
	};
	const field: NoiseRead = {
		directions: false, strength: 0.0, scale: 0.0,
		octaves: vec4f(
			sys.asset.noise.frequency, sys.asset.noise.octaveCount as float32, sys.asset.noise.octaveMultiplier, sys.asset.noise.octaveScale,
		),
		quality: (sys.asset.noise.quality as int32) as float32, drift: noiseDrift(sys.noiseOffset as float64, 0.0, 0.0, sys.noiseScroll),
	};
	const inheritCurrent: boolean = sys.asset.inheritVelocity.enabled && !local
		&& sys.asset.inheritVelocity.mode == InheritVelocityMode.Current;
	const triggerAll: uint32 = triggered ? allBits(sys.asset.trigger.colliders.length as int32) : 0;
	const triggers: Vec<Vec4f> = triggered ? colliderRows(sys.asset.trigger.colliders) : [];
	const noColliders: Vec<ParticleCollider> = [];
	const surfaces: Vec<Vec4f> = !collides ? [] : surfaceRows(
		sys.asset.collision.planes, sys.asset.collision.collisionType == CollisionType.World ? sys.colliders : noColliders,
		sys.asset.collision.collidesWith,
	);
	const response: Vec4f = vec4f(
		sys.asset.collision.minKillSpeed, sys.asset.collision.maxKillSpeed, sys.asset.space2D ? 1.0 as float32 : 0.0, 0.0,
	);
	const forces: Vec<ForceFieldRows> = sys.asset.externalForces.enabled
		? forceFieldRows(sys.forceFields, sys.asset.externalForces.influenceMask) : [];
	requireVolumes(sys.asset, sys.vectorField, sys.distanceField);
	const flow: VectorFieldRows = vectorFieldRows(sys.asset.vectorField, sys.vectorField);
	const sphere: Vec4f = conformSphere(sys.asset.conformToSphere);
	const toSphere: Vec4f = spherePull(sys.asset.conformToSphere);
	const sdf: SdfRows = sdfRows(readsDistanceField(sys.asset), sys.distanceField);
	const toSdf: Vec4f = sdfPull(sys.asset.conformToSdf);
	const side: float32 = sdfSide(sys.asset.collision.sdf);
	const live0: int32 = ageParticles(sys, h);
	// Collisions, triggers, events and trails see one particle at a time, in the order removal leaves them.
	const visits: boolean = collides || triggered || sys.wantDeath || sys.births.length > 0 ||
		sys.trails.perSlot > 0 && sys.asset.modules.length == 0;
	const keeps: boolean = visits || noises;
	if (keeps && sys.kept.length == 0) { sys.kept = new Array(KEPT_COLUMNS * stride); }
	const noRanges: Vec<float32>[] = [];
	const fields: Vec<float32>[] = noises ? noiseRanges(sys.data, stride, live0, field) : noRanges;
	const directions: Vec<float32>[] = steers ? noiseRanges(sys.data, stride, live0, turbulence) : noRanges;
	const drawsGravity: boolean = varies(sys.curves.gravityModifier);
	const steady: float32 = sys.curves.gravityModifier.evaluate(emitterN, 0.0);
	const multiplies: boolean = forces.length > 0;
	let seeds: uint32[BATCH] = [0];
	let px: float32[BATCH] = [0.0]; let py: float32[BATCH] = [0.0]; let pz: float32[BATCH] = [0.0];
	let vx: float32[BATCH] = [0.0]; let vy: float32[BATCH] = [0.0]; let vz: float32[BATCH] = [0.0];
	let ax: float32[BATCH] = [0.0]; let ay: float32[BATCH] = [0.0]; let az: float32[BATCH] = [0.0];
	let dts: float32[BATCH] = [0.0]; let life: float32[BATCH] = [0.0]; let tNs: float32[BATCH] = [0.0];
	let scales: float32[BATCH] = [0.0]; let gs: float32[BATCH] = [0.0]; let sizes: float32[BATCH] = [0.0];
	let spins: float32[BATCH] = [0.0]; let swells: float32[BATCH] = [0.0];
	let tx: float32[BATCH] = [0.0]; let ty: float32[BATCH] = [0.0]; let tz: float32[BATCH] = [0.0];
	for (let at = 0; at < live0; at += BATCH) {
		const m: int32 = batchSize(live0, at);
		{ const from = sys.seeds[at..at + m]; for (let k = 0; k < m; k++) { seeds[k] = from[k]; } }
		{ const from = sys.data[POS_X * stride + at..POS_X * stride + at + m]; for (let k = 0; k < m; k++) { px[k] = from[k]; } }
		{ const from = sys.data[POS_Y * stride + at..POS_Y * stride + at + m]; for (let k = 0; k < m; k++) { py[k] = from[k]; } }
		{ const from = sys.data[POS_Z * stride + at..POS_Z * stride + at + m]; for (let k = 0; k < m; k++) { pz[k] = from[k]; } }
		{ const from = sys.data[VEL_X * stride + at..VEL_X * stride + at + m]; for (let k = 0; k < m; k++) { vx[k] = from[k]; } }
		{ const from = sys.data[VEL_Y * stride + at..VEL_Y * stride + at + m]; for (let k = 0; k < m; k++) { vy[k] = from[k]; } }
		{ const from = sys.data[VEL_Z * stride + at..VEL_Z * stride + at + m]; for (let k = 0; k < m; k++) { vz[k] = from[k]; } }
		{ const from = sys.data[LIFETIME * stride + at..LIFETIME * stride + at + m]; for (let k = 0; k < m; k++) { life[k] = from[k]; } }
		{ const from = sys.data[PENDING * stride + at..PENDING * stride + at + m]; for (let k = 0; k < m; k++) { dts[k] = from[k]; } }
		{ const from = sys.data[AGE * stride + at..AGE * stride + at + m]; for (let k = 0; k < m; k++) { tNs[k] = from[k]; } }
		{ const from = sys.data[SIZE_X * stride + at..SIZE_X * stride + at + m]; for (let k = 0; k < m; k++) { sizes[k] = from[k]; } }
		for (let k = 0; k < m; k++) {
			dts[k] = dts[k] >= 0.0 ? dts[k] : h;
			tNs[k] = saturate(tNs[k] / life[k]);
			ax[k] = 0.0;
			ay[k] = 0.0;
			az[k] = 0.0;
			scales[k] = 1.0;
			gs[k] = steady;
		}
		// Animated velocity: recomputed from zero each step, never integrated into the velocity.
		for (let k = 0; flows && k < m; k++) {
			const tN: float32 = tNs[k];
			const r: float32 = unitDraw(seeds[k], DRAW_VELOCITY);
			const linear: Vec3 = vec3(sys.curves.velocityX.evaluate(tN, r), sys.curves.velocityY.evaluate(tN, r), sys.curves.velocityZ.evaluate(tN, r));
			let animated: Vec3 = intoSimulation(spaces, sys.asset.velocityOverLifetime.space, linear);
			const centre: Vec3 = origin + vec3(
				sys.curves.orbitalOffsetX.evaluate(tN, r), sys.curves.orbitalOffsetY.evaluate(tN, r), sys.curves.orbitalOffsetZ.evaluate(tN, r),
			);
			const orbital: Vec3f = vec3f(sys.curves.orbitalX.evaluate(tN, r), sys.curves.orbitalY.evaluate(tN, r), sys.curves.orbitalZ.evaluate(tN, r));
			const pos: Vec3 = vec3(px[k], py[k], pz[k]);
			animated = animated + ofBlock(orbitVelocity(forBlock(pos - centre), orbital, sys.curves.radial.evaluate(tN, r), dts[k]));
			ax[k] = animated.x;
			ay[k] = animated.y;
			az[k] = animated.z;
			scales[k] = sys.curves.speedModifier.evaluate(tN, r);
		}
		for (let k = 0; inheritCurrent && k < m; k++) {
			const carried: Vec3 = sys.emitterVelocity.scaled(sys.curves.inheritVelocity.evaluate(tNs[k], unitDraw(seeds[k], DRAW_INHERIT)));
			ax[k] = ax[k] + carried.x;
			ay[k] = ay[k] + carried.y;
			az[k] = az[k] + carried.z;
		}
		for (let k = 0; forced && k < m; k++) {
			const r: float32 = forceDraw(seeds[k], sys.stepIndex, sys.asset.forceOverLifetime.randomized, DRAW_FORCE);
			const f: Vec3 = vec3(sys.curves.forceX.evaluate(tNs[k], r), sys.curves.forceY.evaluate(tNs[k], r), sys.curves.forceZ.evaluate(tNs[k], r));
			const pushed: Vec3 = intoSimulation(spaces, sys.asset.forceOverLifetime.space, f).scaled(dts[k]);
			vx[k] = vx[k] + pushed.x;
			vy[k] = vy[k] + pushed.y;
			vz[k] = vz[k] + pushed.z;
		}
		for (let k = 0; drawsGravity && k < m; k++) {
			gs[k] = sys.curves.gravityModifier.evaluate(emitterN, unitDraw(seeds[k], DRAW_GRAVITY));
		}
		for (let k = 0; accelerates && k < m; k++) {
			const vel: Vec3 = vec3(vx[k], vy[k], vz[k]);
			const gained: Vec3 = accelerationAt(
				sys, seeds[k], tNs[k], vel, vec3(px[k], py[k], pz[k]) - origin, gravity.scaled(gs[k]),
			).scaled(dts[k]);
			vx[k] = vx[k] + gained.x;
			vy[k] = vy[k] + gained.y;
			vz[k] = vz[k] + gained.z;
		}
		if (drawsGravity || steady != 0.0) {
			for (let k = 0; k < m; k++) {
				const g: float32 = gs[k] * dts[k];
				vx[k] = vx[k] + gravity.x * g;
				vy[k] = vy[k] + gravity.y * g;
				vz[k] = vz[k] + gravity.z * g;
			}
		}
		for (let k = 0; multiplies && k < m; k++) {
			const multiplier: float32 = sys.curves.externalMultiplier.evaluate(tNs[k], unitDraw(seeds[k], DRAW_GRAVITY));
			let through: Vec3f = vec3f(vx[k], vy[k], vz[k]);
			for (const field of forces) {
				through = throughForceField(through, vec3f(px[k], py[k], pz[k]), sizes[k], field, multiplier, dts[k]);
			}
			vx[k] = through.x;
			vy[k] = through.y;
			vz[k] = through.z;
		}
		for (let k = 0; sys.asset.vectorField.enabled && k < m; k++) {
			const inside: Vec4f = vectorFieldPoint(vec3f(px[k], py[k], pz[k]), flow);
			if (!(inside.w > 0.0)) { continue; }
			const drawn: Vec3f = throughVectorField(
				vec3f(vx[k], vy[k], vz[k]), sampleVolume(sys.vectorField.texture, inside.xyz, true).xyz, flow, dts[k],
			);
			vx[k] = drawn.x;
			vy[k] = drawn.y;
			vz[k] = drawn.z;
		}
		for (let k = 0; sys.asset.conformToSphere.enabled && k < m; k++) {
			const drawn: Vec3f = conformToSphere(vec3f(vx[k], vy[k], vz[k]), vec3f(px[k], py[k], pz[k]), sphere, toSphere, dts[k]);
			vx[k] = drawn.x;
			vy[k] = drawn.y;
			vz[k] = drawn.z;
		}
		for (let k = 0; sys.asset.conformToSdf.enabled && k < m; k++) {
			const place: Vec3f = vec3f(px[k], py[k], pz[k]);
			const drawn: Vec3f = conformToSdf(
				vec3f(vx[k], vy[k], vz[k]), place, sdfTexels(place, sys.distanceField.texture, sdf), sdf, toSdf, dts[k],
			);
			vx[k] = drawn.x;
			vy[k] = drawn.y;
			vz[k] = drawn.z;
		}
		if (noises && fields.length > 0) {
			const range: Borrow<Vec<float32>> = fields[at / NOISE_RANGE];
			const n: int32 = (range.length as int32) / 3;
			const first: int32 = at % NOISE_RANGE;
			{ const from = range[first..first + m]; for (let k = 0; k < m; k++) { tx[k] = from[k]; } }
			{ const from = range[n + first..n + first + m]; for (let k = 0; k < m; k++) { ty[k] = from[k]; } }
			{ const from = range[2 * n + first..2 * n + first + m]; for (let k = 0; k < m; k++) { tz[k] = from[k]; } }
		} else if (noises) {
			noiseBatch(field, px, py, pz, m, tx, ty, tz);
		}
		if (noises) {
			noisePushes(sys, seeds, tNs, m, tx, ty, tz, spins, swells);
			for (let k = 0; k < m; k++) {
				ax[k] = ax[k] + tx[k];
				ay[k] = ay[k] + ty[k];
				az[k] = az[k] + tz[k];
			}
		}
		for (let k = 0; limits && k < m; k++) {
			let drag: float32 = sys.curves.drag.evaluate(tNs[k], unitDraw(seeds[k], DRAW_LIMIT));
			if (sys.asset.limitVelocityOverLifetime.multiplyDragByParticleSize) { drag = dragBySize(drag, sizes[k]); }
			const slowed: Vec3f = dragged(
				vec3f(vx[k], vy[k], vz[k]), drag, sys.asset.limitVelocityOverLifetime.multiplyDragByParticleVelocity ? 1.0 : 0.0, dts[k],
			);
			vx[k] = slowed.x;
			vy[k] = slowed.y;
			vz[k] = slowed.z;
		}
		// Godot steers after its forces and damping, before the velocity limit (cpp:1039-1062).
		if (steers && directions.length > 0) {
			const range: Borrow<Vec<float32>> = directions[at / NOISE_RANGE];
			const n: int32 = (range.length as int32) / 3;
			const first: int32 = at % NOISE_RANGE;
			{ const from = range[first..first + m]; for (let k = 0; k < m; k++) { tx[k] = from[k]; } }
			{ const from = range[n + first..n + first + m]; for (let k = 0; k < m; k++) { ty[k] = from[k]; } }
			{ const from = range[2 * n + first..2 * n + first + m]; for (let k = 0; k < m; k++) { tz[k] = from[k]; } }
		} else if (steers) {
			noiseBatch(turbulence, px, py, pz, m, tx, ty, tz);
		}
		for (let k = 0; steers && k < m; k++) {
			const share: float32 = saturate(sys.curves.turbulenceInfluence.evaluate(tNs[k], unitDraw(seeds[k], DRAW_TURBULENCE)));
			const toward: Vec3 = vec3(tx[k], ty[k], tz[k]);
			const vel: Vec3 = steered(vec3(vx[k], vy[k], vz[k]), toward, share);
			const animated: Vec3 = steered(vec3(ax[k], ay[k], az[k]), toward, share);
			vx[k] = vel.x;
			vy[k] = vel.y;
			vz[k] = vel.z;
			ax[k] = animated.x;
			ay[k] = animated.y;
			az[k] = animated.z;
		}
		for (let k = 0; limits && k < m; k++) {
			const r: float32 = unitDraw(seeds[k], DRAW_LIMIT);
			const vel: Vec3 = vec3(vx[k], vy[k], vz[k]);
			const animated: Vec3 = vec3(ax[k], ay[k], az[k]);
			let held: Vec3 = vel;
			if (sys.asset.limitVelocityOverLifetime.separateAxes) {
				const cap: Vec4f = vec4f(sys.curves.limitX.evaluate(tNs[k], r), sys.curves.limitY.evaluate(tNs[k], r), sys.curves.limitZ.evaluate(tNs[k], r), 1.0);
				held = intoSimulation(spaces, sys.asset.limitVelocityOverLifetime.space, ofBlock(limited(
					forBlock(outOfSimulation(spaces, sys.asset.limitVelocityOverLifetime.space, vel)),
					forBlock(outOfSimulation(spaces, sys.asset.limitVelocityOverLifetime.space, animated)), cap, sys.asset.limitVelocityOverLifetime.dampen, dts[k],
				)));
			} else {
				const cap: Vec4f = vec4f(sys.curves.limit.evaluate(tNs[k], r), 0.0, 0.0, 0.0);
				held = ofBlock(limited(forBlock(vel), forBlock(animated), cap, sys.asset.limitVelocityOverLifetime.dampen, dts[k]));
			}
			vx[k] = held.x;
			vy[k] = held.y;
			vz[k] = held.z;
		}
		if (keeps) {
			let to = sys.kept[KEPT_X * stride + at..KEPT_X * stride + at + m];
			for (let k = 0; k < m; k++) { to[k] = ax[k]; }
			to = sys.kept[KEPT_Y * stride + at..KEPT_Y * stride + at + m];
			for (let k = 0; k < m; k++) { to[k] = ay[k]; }
			to = sys.kept[KEPT_Z * stride + at..KEPT_Z * stride + at + m];
			for (let k = 0; k < m; k++) { to[k] = az[k]; }
			to = sys.kept[KEPT_SCALE * stride + at..KEPT_SCALE * stride + at + m];
			for (let k = 0; k < m; k++) { to[k] = scales[k]; }
			to = sys.kept[KEPT_SPIN * stride + at..KEPT_SPIN * stride + at + m];
			for (let k = 0; k < m; k++) { to[k] = noises ? spins[k] : 0.0; }
			to = sys.kept[KEPT_SIZE * stride + at..KEPT_SIZE * stride + at + m];
			for (let k = 0; k < m; k++) { to[k] = noises ? swells[k] : 1.0; }
			to = sys.kept[KEPT_LIFE * stride + at..KEPT_LIFE * stride + at + m];
			for (let k = 0; k < m; k++) { to[k] = tNs[k]; }
		}
		// speedModifier scales the displacement only; the stored velocity keeps its full value.
		for (let k = 0; k < m; k++) {
			ax[k] = vx[k] + ax[k];
			ay[k] = vy[k] + ay[k];
			az[k] = vz[k] + az[k];
		}
		for (let k = 0; sys.asset.space2D && k < m; k++) {
			az[k] = 0.0;
			vz[k] = 0.0;
		}
		{ let to = sys.data[VEL_X * stride + at..VEL_X * stride + at + m]; for (let k = 0; k < m; k++) { to[k] = vx[k]; } }
		{ let to = sys.data[VEL_Y * stride + at..VEL_Y * stride + at + m]; for (let k = 0; k < m; k++) { to[k] = vy[k]; } }
		{ let to = sys.data[VEL_Z * stride + at..VEL_Z * stride + at + m]; for (let k = 0; k < m; k++) { to[k] = vz[k]; } }
		{ let to = sys.data[MOVE_X * stride + at..MOVE_X * stride + at + m]; for (let k = 0; k < m; k++) { to[k] = ax[k]; } }
		{ let to = sys.data[MOVE_Y * stride + at..MOVE_Y * stride + at + m]; for (let k = 0; k < m; k++) { to[k] = ay[k]; } }
		{ let to = sys.data[MOVE_Z * stride + at..MOVE_Z * stride + at + m]; for (let k = 0; k < m; k++) { to[k] = az[k]; } }
		if (visits) { continue; }
		for (let k = 0; k < m; k++) {
			const reach: float32 = scales[k] * dts[k];
			px[k] = px[k] + ax[k] * reach;
			py[k] = py[k] + ay[k] * reach;
			pz[k] = pz[k] + az[k] * reach;
		}
		{ let to = sys.data[POS_X * stride + at..POS_X * stride + at + m]; for (let k = 0; k < m; k++) { to[k] = px[k]; } }
		{ let to = sys.data[POS_Y * stride + at..POS_Y * stride + at + m]; for (let k = 0; k < m; k++) { to[k] = py[k]; } }
		{ let to = sys.data[POS_Z * stride + at..POS_Z * stride + at + m]; for (let k = 0; k < m; k++) { to[k] = pz[k]; } }
	}
	sys.count = visits ? visitParticles(sys, h, live0, surfaces, response, sdf, side, triggers, triggerAll) : live0;
	writeLooks(sys, h);
}
