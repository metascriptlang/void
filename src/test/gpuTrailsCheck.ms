// Trails on both targets (ledger ~/metascript/.wt/traces/void-particles/trails.md): the formulas of
// trailBlock.ms at their edges and the assets the GPU target refuses, then on Metal and D3D12 one
// asset on T0 and on the GPU, whose rings are compared by particle seed and whose quads must be the
// ones writeTrails makes, segment by segment.

import { ColliderShape, ParticleSystemAsset, SimulationSpace, TrailMode, TriggerAction } from "../particles/asset";
import { CompiledCurves, compileCurves } from "../particles/compiled";
import {
	GradientKind, GradientMode, MinMaxGradient, ParticleColorSpace, constantCurve, curveOf, key, rgbaColor, twoConstants,
	twoCurves,
} from "../particles/curve";
import { trailGap } from "../particles/trailTables";
import { TrailEnd, pointTravel, trailQuad, trailShare, trailU } from "../particles/trailBlock";
import { vec3f, vec4f } from "../shader/std";
import { vec3 } from "../math/math3d";
import { BufferId } from "../gpu/handles";

const STEP: float32 = 1.0 / 60.0;

function compiled(a: ParticleSystemAsset): CompiledCurves {
	const c = compileCurves(a);
	if (!c.ok) { throw new Error(`gpuTrailsCheck: curves ${c.error}`); }
	return c.value;
}

function gapOf(a: ParticleSystemAsset, capacity: int32): string {
	return trailGap(a, compiled(a), capacity, STEP as float64);
}

test "a segment that runs straight at the camera is a quad of no length and no turn" {
	const a: TrailEnd = { place: vec3f(1.0, 2.0, 3.0), width: 0.5, color: vec4f(1.0, 0.0, 0.0, 1.0), u: 0.0 };
	const b: TrailEnd = { place: vec3f(1.0, 2.0, 5.0), width: 0.3, color: vec4f(0.0, 1.0, 0.0, 0.0), u: 1.0 };
	const q = trailQuad(a, b, vec3f(1.0, 0.0, 0.0), vec3f(0.0, 1.0, 0.0), vec4f(0.25, 0.5, 0.75, 1.0));
	assert q.length == 0.0 && q.turn == 0.0;
	assert q.middle.z == 4.0 && Math.abs(q.width - 0.4) < 1e-6;
	assert q.uv.x == 0.25 && q.uv.y == 0.5 && q.uv.z == 0.75 && q.uv.w == 1.0;
	assert q.color.x == 0.5 && q.color.w == 0.5;
}

test "a point nearer than the minimum distance is not recorded and a trail of no length has share 0" {
	assert pointTravel(2.0, 0.1, 0.2) < 0.0;
	assert pointTravel(2.0, 0.5, 0.2) == 2.5;
	assert trailShare(0.0, 0.0) == 0.0;
	assert trailU(2.0, 1.0, 0.0, 0.0, 0.0, 1.0, 0.0) == 0.0;
}

test "the assets the GPU target cannot hold trails for are named" {
	let a = ParticleSystemAsset.defaults();
	assert gapOf(a, 1000000) == "";
	a.trails.enabled = true;
	a.main.startLifetime = twoConstants(0.5, 1.0);
	assert gapOf(a, 1000) == "";
	assert gapOf(a, 100000).includes("one buffer holds");
	a.trails.dieWithParticles = false;
	assert gapOf(a, 1000) == "";
	a.main.startLifetime = twoConstants(0.0, 1.0);
	assert gapOf(a, 1000).includes("lifetime can be 0");
	a.trails.mode = TrailMode.Ribbon;
	assert gapOf(a, 100000) == "";
}

// Trails with every look the module has: a width between two curves, two gradients over the trail,
// a gradient over the lifetime times the particle's own, and points that live by the particle's size.
function trailed(space: SimulationSpace): ParticleSystemAsset {
	let a = ParticleSystemAsset.defaults();
	a.main.maxParticles = 512;
	a.main.startLifetime = twoConstants(0.3, 0.6);
	a.main.startSpeed = twoConstants(0.8, 4.0);
	a.main.startSizeX = twoConstants(0.6, 1.1);
	a.main.simulationSpace = space;
	a.main.gravityModifier = constantCurve(1.0);
	a.emission.rateOverTime = constantCurve(700.0);
	a.shape.enabled = true;
	a.shape.radius = 1.5;
	a.sizeOverLifetime.enabled = true;
	a.sizeOverLifetime.x = curveOf(1.0, { keys: [key(0.0, 0.4), key(0.5, 1.0), key(1.0, 0.8)] });
	let over: MinMaxGradient = a.colorOverLifetime.color;
	over.mode = GradientKind.TwoGradients;
	over.maxGradient = {
		colorKeys: [{ color: rgbaColor(1.0, 0.8, 0.1, 1.0), time: 0.0 }, { color: rgbaColor(0.6, 0.1, 0.0, 1.0), time: 0.7 }],
		alphaKeys: [{ alpha: 1.0, time: 0.2 }, { alpha: 0.0, time: 1.0 }],
		mode: GradientMode.Blend, colorSpace: ParticleColorSpace.Linear,
	};
	over.minGradient = {
		colorKeys: [{ color: rgbaColor(0.1, 0.2, 0.9, 1.0), time: 0.1 }, { color: rgbaColor(0.9, 0.9, 0.2, 1.0), time: 0.5 }],
		alphaKeys: [{ alpha: 0.5, time: 0.0 }, { alpha: 1.0, time: 0.6 }],
		mode: GradientMode.Blend, colorSpace: ParticleColorSpace.Gamma,
	};
	a.colorOverLifetime.enabled = true;
	a.colorOverLifetime.color = over;
	a.trails.enabled = true;
	a.trails.ratio = 0.7;
	a.trails.lifetime = twoConstants(0.5, 1.0);
	a.trails.minVertexDistance = 0.0237;
	a.trails.textureScale.x = 1.7;
	a.trails.sizeAffectsWidth = true;
	a.trails.sizeAffectsLifetime = true;
	a.trails.inheritParticleColor = true;
	a.trails.widthOverTrail = twoCurves(0.8, { keys: [key(0.0, 0.5), key(1.0, 0.0)] }, { keys: [key(0.0, 1.0), key(0.4, 1.2), key(1.0, 0.3)] });
	a.trails.colorOverTrail = over;
	let fading = over;
	fading.mode = GradientKind.Gradient;
	a.trails.colorOverLifetime = fading;
	return a;
}

function outliving(space: SimulationSpace): ParticleSystemAsset {
	let a = trailed(space);
	a.trails.dieWithParticles = false;
	return a;
}

// Particles that outlive the check and fall onto a floor that kills them, from an emitter that stops: no
// trail ends here but by the trigger, and no newborn takes the slot it leaves.
function killed(outlive: boolean): ParticleSystemAsset {
	let a = outlive ? outliving(SimulationSpace.Local) : trailed(SimulationSpace.Local);
	a.main.loop = false;
	a.main.duration = 0.6;
	a.main.startLifetime = constantCurve(1.2);
	a.trigger = {
		...a.trigger, enabled: true, inside: TriggerAction.Ignore, enter: TriggerAction.Kill,
		colliders: [{
			shape: ColliderShape.Box, center: vec3(0.0, -5.2, 0.0), extents: vec3(20.0, 2.0, 20.0), end: vec3(0.0, 0.0, 0.0),
			radius: 0.0, layer: 0,
		}],
	};
	return a;
}

function ribboned(attached: boolean): ParticleSystemAsset {
	let a = trailed(SimulationSpace.Local);
	a.trails.mode = TrailMode.Ribbon;
	a.trails.ribbonCount = 3;
	a.trails.attachRibbonsToTransform = attached;
	return a;
}

when (!voidDummy && (voidVulkan || windows || (macos && !voidGlCore))) {
	import { SimTarget, TrailTextureMode } from "../particles/asset";
	import { AGE, PARTICLE_COLUMNS, RIBBON } from "../particles/columns";
	import {
		ParticleSystem, closeGpuTarget, gpuTargetOf, hasTrail, playSystem, updateSystem,
	} from "../particles/system";
	import {
		GpuTrails, RING_LIVE, RING_ORPHAN, RING_WORDS, TrailView, recordTrailsGpu, writeTrailsGpu,
	} from "../particles/gpuTrails";
	import { TRAIL_POINT_FLOATS } from "../particles/trailBlock";
	import { ageOf, distanceOf, pointCount, pointOf } from "../particles/trailRing";
	import { COUNTERS, COUNT_ALIVE, aliveList, columnsBuffer, countersBuffer, seedsBuffer } from "../particles/gpuExecutor";
	import { TrailChains, buildTrails } from "../particles/trail";
	import { AtlasTile } from "../void3d/billboard";
	import { PARTICLE_VISUAL_INSTANCE_STRIDE, writeTrails } from "../void3d/particleWriter";
	import {
		DOOR_BUFFER_STORAGE, doorDestroyBuffer, doorMakeBuffer, doorMakeBufferOf, doorSubmitFrame, doorUpdateBufferOf,
	} from "../gpu/doorGpu";
	import { Mat4, identity, rotationY, scaling, translation } from "../math/math3d";
	import { bitcastU32toF32 } from "../shader/std";

	import { closeDoor, openDoor, words } from "./particlePairs";

	const STEPS: int32 = 60;
	const QUAD: int32 = PARTICLE_VISUAL_INSTANCE_STRIDE;
	const TILE: AtlasTile = { u: 0.25, v: 0.5, u2: 0.75, v2: 1.0 };

	function worldAt(n: int32): Mat4 {
		const t = (n as float32) * STEP;
		return scaling(1.0, 1.2, 0.9) * rotationY(t) * translation(t * 3.0, t, 0.0);
	}

	function viewAt(world: Mat4): TrailView {
		return {
			world, right: vec3(0.8, 0.0, -0.6), up: vec3(0.0, 1.0, 0.0), tile: vec4f(TILE.u, TILE.v, TILE.u2, TILE.v2),
		};
	}

	function near(got: float32, want: float32): boolean {
		return Math.abs(got - want) <= 2e-3 * Math.max(1.0, Math.abs(want));
	}

	// The quad at `g` of `got` against the one at `w` of `want`. A turn counts by how far it moves the
	// quad's end, so a segment seen end on, whose turn is rounding, compares equal.
	function sameQuad(got: Vec<float32>, g: int32, want: Vec<float32>, w: int32): boolean {
		for (let c = 0; c < QUAD; c++) {
			const a = got[g * QUAD + c];
			const b = want[w * QUAD + c];
			if (c == 7) {
				if (!(Math.abs(Math.sin((a - b) * 0.5)) * want[w * QUAD + 3] <= 2e-3)) { return false; }
			} else if (!near(a, b)) { return false; }
		}
		return true;
	}

	struct Pair {
		cpu: ParticleSystem;
		gpu: ParticleSystem;
		trails: GpuTrails;
		instances: BufferId;
	}

	// T0 with its trails and the GPU target with the kernels' beside it, after STEPS steps.
	function played(asset: ParticleSystemAsset): Pair {
		let bare = asset;
		bare.trails.enabled = false;
		bare.simTarget = SimTarget.Gpu;
		let full = asset;
		full.simTarget = SimTarget.Cpu;
		const onCpu = ParticleSystem.create(full, 77);
		const onGpu = ParticleSystem.create(bare, 77);
		if (!onCpu.ok || !onGpu.ok) { throw new Error("gpuTrailsCheck: an asset was refused"); }
		let cpu = onCpu.value;
		let gpu = onGpu.value;
		cpu.clock.fixedStep = STEP as float64;
		gpu.clock.fixedStep = STEP as float64;
		playSystem(cpu, worldAt(0));
		playSystem(gpu, worldAt(0));
		const trails = GpuTrails.create(asset, cpu.curves, gpuTargetOf(gpu).capacity, STEP as float64);
		const moved: boolean = asset.trails.worldSpace && asset.main.simulationSpace == SimulationSpace.Local;
		for (let n = 1; n <= STEPS; n++) {
			const a = updateSystem(cpu, STEP as float64, worldAt(n));
			const b = updateSystem(gpu, STEP as float64, worldAt(n));
			if (!a.ok || !b.ok) { throw new Error("gpuTrailsCheck: update refused"); }
			recordTrailsGpu(trails, gpuTargetOf(gpu), STEP, moved ? worldAt(n) : identity());
		}
		const instances = doorMakeBuffer(DOOR_BUFFER_STORAGE, [], (trails.segmentCapacity() as int64) * QUAD * 4);
		return { cpu, gpu, trails, instances };
	}

	function closed(ref pair: Pair): void {
		doorDestroyBuffer(pair.instances);
		pair.trails.destroy();
		closeGpuTarget(pair.gpu);
	}

	struct Quads {
		count: int32;
		floats: Vec<float32>;
	}

	function quadsOnCpu(sys: ParticleSystem, ref chains: TrailChains): Quads {
		buildTrails(sys, chains);
		const count: int32 = (chains.vertices.length as int32) - chains.chainCount();
		let floats: Vec<float32> = [];
		floats.length = count * QUAD;
		const view = viewAt(worldAt(STEPS));
		const wrote = writeTrails(chains, TILE, view.right, view.up, floats);
		if (!wrote.ok) { throw new Error(`gpuTrailsCheck: writeTrails refused: ${wrote.error}`); }
		return { count, floats };
	}

	function quadsOnGpu(pair: Pair, order: uint32): Quads {
		writeTrailsGpu(
			pair.trails, gpuTargetOf(pair.gpu), viewAt(worldAt(STEPS)), pair.instances,
			order as BufferId,
		);
		doorSubmitFrame();
		const record = words(pair.trails.drawRecord(), 4);
		const count = record[1] as int32;
		if (record[0] != 6 || record[2] != 0 || record[3] != 0 || count > pair.trails.segmentCapacity()) {
			throw new Error(`gpuTrailsCheck: the draw record holds ${record[0]}, ${count}, ${record[2]}, ${record[3]}`);
		}
		let floats: Vec<float32> = [];
		const all = words(pair.instances, pair.trails.segmentCapacity() * QUAD);
		for (let i = 0; i < count * QUAD; i++) { floats.push(bitcastU32toF32(all[i])); }
		return { count, floats };
	}

	// How many of T0's chains the GPU did not write as one run of the same quads, or wrote beside them.
	function chainsMissed(chains: TrailChains, want: Quads, got: Quads): int32 {
		let taken: Vec<boolean> = [];
		taken.length = got.count;
		let missed: int32 = 0;
		let first: int32 = 0;
		for (let c = 0; c < chains.chainCount(); c++) {
			const n: int32 = chains.chainEnd(c) - chains.starts[c] - 1;
			let found: boolean = n == 0;
			for (let g = 0; g + n <= got.count && !found; g++) {
				if (taken[g]) { continue; }
				let k: int32 = 0;
				while (k < n && sameQuad(got.floats, g + k, want.floats, first + k)) { k = k + 1; }
				if (k == n) {
					found = true;
					for (let q = 0; q < n; q++) { taken[g + q] = true; }
				}
			}
			if (!found) { missed = missed + 1; }
			first = first + n;
		}
		return missed;
	}

	function apart(a: int32, b: int32): int32 {
		return a > b ? a - b : b - a;
	}

	struct RingCheck {
		live: int32;
		orphans: int32;
		wrong: int32;
	}

	// Each T0 trail against the GPU ring that holds its particle's seed, point by point.
	function ringsAgree(pair: Pair): RingCheck {
		const sim = gpuTargetOf(pair.gpu);
		const each = pair.trails.segmentCapacity() / sim.capacity;
		const pointsEach = pair.trails.params.counts.w as int32;
		const rings = sim.capacity * (each / pointsEach);
		const heads = words(pair.trails.ringsBuffer(), rings * RING_WORDS);
		const points = words(pair.trails.pointsBuffer(), rings * pointsEach * TRAIL_POINT_FLOATS);
		let live = new Map<uint32, int32>();
		let orphans = new Map<uint32, int32>();
		for (let r = 0; r < rings; r++) {
			if (heads[r * RING_WORDS + 14] == 0) { continue; }
			const state = heads[r * RING_WORDS + 15];
			if (state == RING_LIVE) { live.set(heads[r * RING_WORDS + 12], r); }
			if (state == RING_ORPHAN) { orphans.set(heads[r * RING_WORDS + 12], r); }
		}
		const pointOn = (ring: int32, k: int32, f: int32): float32 => {
			const first = heads[ring * RING_WORDS + 13] as int32;
			return bitcastU32toF32(points[(ring * pointsEach + (first + k) % pointsEach) * TRAIL_POINT_FLOATS + f]);
		};
		let out: RingCheck = { live: 0, orphans: 0, wrong: 0 };
		const cpu = pair.cpu;
		for (let i = 0; i < cpu.count; i++) {
			const n = cpu.trails.pointCount(i);
			if (n == 0 || !hasTrail(cpu, i)) { continue; }
			out.live = out.live + 1;
			const ring = live.get(cpu.seeds[i]);
			let same: boolean = ring != null && heads[ring * RING_WORDS + 14] == (n as uint32);
			for (let k = 0; k < n && same && ring != null; k++) {
				const p = cpu.trails.pointOf(i, k);
				same = near(pointOn(ring, k, 0), p.x) && near(pointOn(ring, k, 1), p.y) && near(pointOn(ring, k, 2), p.z) &&
					near(pointOn(ring, k, 3), cpu.trails.ageOf(i, k)) && near(pointOn(ring, k, 4), cpu.trails.distanceOf(i, k));
			}
			if (!same) { out.wrong = out.wrong + 1; }
		}
		for (const o of cpu.trails.orphans) {
			out.orphans = out.orphans + 1;
			const ring = orphans.get(o.seed);
			let same: boolean = ring != null && heads[ring * RING_WORDS + 14] == (o.count as uint32);
			for (let k = 0; k < o.count * TRAIL_POINT_FLOATS && same && ring != null; k++) {
				same = near(pointOn(ring, k / TRAIL_POINT_FLOATS, k % TRAIL_POINT_FLOATS), o.points[k]);
			}
			if (!same) { out.wrong = out.wrong + 1; }
		}
		out.wrong = out.wrong + apart(live.size as int32, out.live) + apart(orphans.size as int32, out.orphans);
		return out;
	}

	// An age or a distance an ulp apart at a threshold gives a trail one point more on one target.
	function few(wrong: int32, of: int32): boolean {
		return wrong * 100 <= of;
	}

	// What broke, or "" when every trail held.
	function trailsBroke(what: string, asset: ParticleSystemAsset, orphaned: boolean): string {
		let pair = played(asset);
		doorSubmitFrame();
		const rings = ringsAgree(pair);
		console.log(`gpuTrailsCheck ${what}: ${rings.live} trails, ${rings.orphans} outliving, ${rings.wrong} rings differ`);
		let broke: string = rings.live <= 150 || (rings.orphans > 20) != orphaned ? "the trails the check needs" :
			few(rings.wrong, rings.live + rings.orphans) ? "" : "the rings";
		let chains = TrailChains.create();
		for (const mode of [
			TrailTextureMode.Stretch, TrailTextureMode.Tile, TrailTextureMode.DistributePerSegment,
			TrailTextureMode.RepeatPerSegment, TrailTextureMode.Static,
		]) {
			pair.cpu.asset.trails.textureMode = mode;
			pair.trails.params.modes.x = (mode as int32) as float32;
			const want = quadsOnCpu(pair.cpu, chains);
			const got = quadsOnGpu(pair, 0);
			const missed = chainsMissed(chains, want, got);
			console.log(`gpuTrailsCheck ${what} mode ${mode as int32}: T0 ${want.count} quads, GPU ${got.count}, ${missed} of ${chains.chainCount()} trails differ`);
			if (want.count <= 1000 || !few(missed, chains.chainCount()) || !few(apart(want.count, got.count), want.count)) {
				broke = `the quads of texture mode ${mode as int32}`;
			}
		}
		closed(pair);
		return broke;
	}

	test "trails that die with their particles are T0's on the GPU, in the world and with a moving emitter" {
		openDoor();
		assert trailsBroke("world", trailed(SimulationSpace.World), false) == "";
		assert trailsBroke("local", trailed(SimulationSpace.Local), false) == "";
	}

	test "trails that outlive their particles drain on the GPU as T0's do" {
		openDoor();
		assert trailsBroke("outliving", outliving(SimulationSpace.World), true) == "";
		let kept = outliving(SimulationSpace.Local);
		kept.trails.worldSpace = true;
		assert trailsBroke("outliving, points in the world", kept, true) == "";
	}

	test "a trail whose particle a trigger kills goes or drains on the GPU as T0's does" {
		openDoor();
		assert trailsBroke("killed", killed(false), false) == "";
		assert trailsBroke("killed, outliving", killed(true), true) == "";
	}

	struct Aged {
		slot: int32;
		age: float32;
	}

	function youngestFirst(ref list: Vec<Aged>): void {
		list.sort((a, b) => a.age < b.age ? -1 : a.age > b.age ? 1 : a.slot - b.slot);
	}

	// The core sorts live slots by age and gives a newborn its ribbon; here the check does both.
	function ribbonsBroke(what: string, asset: ParticleSystemAsset): string {
		let pair = played(asset);
		doorSubmitFrame();
		const sim = gpuTargetOf(pair.gpu);
		const cpu = pair.cpu;
		const attached: boolean = asset.trails.attachRibbonsToTransform;
		let chains = TrailChains.create();
		const want = quadsOnCpu(cpu, chains);
		let onCpu: Vec<Aged> = [];
		let ribbonOf = new Map<uint32, float32>();
		for (let i = 0; i < cpu.count; i++) {
			onCpu.push({ slot: i, age: cpu.data[AGE * cpu.stride + i] });
			ribbonOf.set(cpu.seeds[i], cpu.data[RIBBON * cpu.stride + i]);
		}
		youngestFirst(onCpu);
		// T0's quad that ends at each particle, by its seed; -1 at the first vertex of a chain.
		let quadOf = new Map<uint32, int32>();
		let quad: int32 = 0;
		for (let c = 0; c < asset.trails.ribbonCount; c++) {
			let first: boolean = !attached;
			for (const p of onCpu) {
				if (cpu.data[RIBBON * cpu.stride + p.slot] != (c as float32)) { continue; }
				quadOf.set(cpu.seeds[p.slot], first ? -1 : quad);
				if (!first) { quad = quad + 1; }
				first = false;
			}
		}
		if (quad != want.count) { throw new Error(`gpuTrailsCheck: T0 wrote ${want.count} quads for ${quad} links`); }
		const alive = words(sim.countersBuffer(), COUNTERS)[COUNT_ALIVE] as int32;
		const list = words(sim.aliveList(), sim.capacity);
		const seeds = words(sim.seedsBuffer(), sim.capacity);
		let columns: Vec<float32> = [];
		for (const w of words(sim.columnsBuffer(), PARTICLE_COLUMNS * sim.stride)) { columns.push(bitcastU32toF32(w)); }
		let onGpu: Vec<Aged> = [];
		for (let k = 0; k < alive; k++) {
			const slot: int32 = list[k] as int32;
			onGpu.push({ slot: slot, age: columns[AGE * sim.stride + slot] });
			columns[RIBBON * sim.stride + slot] = ribbonOf.get(seeds[slot]) ?? 0.0;
		}
		youngestFirst(onGpu);
		doorUpdateBufferOf(sim.columnsBuffer(), columns[0..columns.length]);
		let slots: Vec<uint32> = [];
		for (const p of onGpu) { slots.push(p.slot as uint32); }
		const order = doorMakeBufferOf(DOOR_BUFFER_STORAGE, slots[0..slots.length]);
		const got = quadsOnGpu(pair, order);
		let wrong: int32 = 0;
		for (let i = 0; i < alive; i++) {
			const q = quadOf.get(seeds[onGpu[i].slot]) ?? -2;
			if (q == -1) {
				if (got.floats[i * QUAD + 3] != 0.0 || got.floats[i * QUAD + 4] != 0.0) { wrong = wrong + 1; }
			} else if (q == -2 || !sameQuad(got.floats, i, want.floats, q)) { wrong = wrong + 1; }
		}
		console.log(`gpuTrailsCheck ${what}: T0 ${want.count} quads over ${cpu.count} particles, GPU ${got.count}, ${wrong} differ`);
		doorDestroyBuffer(order);
		closed(pair);
		return cpu.count <= 200 || apart(alive, cpu.count) > 1 ? "the live particles" :
			got.count != alive ? "the instance count" : few(wrong, alive) ? "" : "the quads";
	}

	test "ribbons link the live particles on the GPU as T0 does, from the emitter or the newest" {
		openDoor();
		assert ribbonsBroke("ribbons", ribboned(false)) == "";
		assert ribbonsBroke("ribbons from the emitter", ribboned(true)) == "";
	}

	test "one device served every test above and closes" {
		assert closeDoor() <= 1;
	}
}
