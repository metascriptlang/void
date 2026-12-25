import { Vec3, Vec4, vec3, identity } from "../../math/math3d";
import { SimulationSpace, RenderMode, RendererModule, ParticleSortMode } from "../asset";
import { axisRows } from "../spawnRun";
import { Vec4f, vec4f } from "../../shader/std";
import { GpuSimState } from "../gpuExecutor";
import {
	DrawView, GpuStream, MeshStream, orderGpu, writeMeshesGpu, writePointsGpu, writeVisualsGpu,
} from "../gpuDraw";
import { Seen, everything } from "../gpuCull";
import { TrailView, writeTrailsGpu } from "../gpuTrails";
import { meshRows } from "../meshBlock";
import { visualRows } from "../visual";
import { ParticleSystem } from "./state";
import { gpuTrails, targets } from "./computeTarget";
import { recordWaiting } from "./computeTurns";
import { BufferId, NO_BUFFER } from "../../gpu/handles";

// The executor holding a GPU-target system's particles.
export function gpuTargetOf(sys: ParticleSystem): GpuSimState {
	recordWaiting();
	return targets[sys.gpuSim].sim;
}

function drawViewOf(
	sys: ParticleSystem, eye: Vec3, forward: Vec3, sink seen: Seen = everything(),
): DrawView {
	const local: boolean = sys.asset.main.simulationSpace == SimulationSpace.Local;
	return {
		sort: sys.asset.renderer.sortMode, eye, forward,
		toWorld: axisRows(local ? sys.world : identity()), seen,
	};
}

// What a view whose six planes face in shows of particles that reach `reach` around their place,
// all of them when it gives none.
function seenWithin(sink planes: Vec<Vec4>, reach: Vec4f): Seen {
	return planes.length == 0 ? everything() : { planes, reach };
}

// How far a particle's quad reaches: the pivot moves it by its sizes, a stretch draws it out behind
// the particle. A least size on screen reaches as far as the camera is away, so nothing is left out
// then.
function seenBy(sys: ParticleSystem, sink planes: Vec<Vec4>, cameraVelocity: Vec3): Seen {
	const renderer: Borrow<RendererModule> = sys.asset.renderer;
	if (planes.length == 0 || renderer.minParticleSize > 0.0) { return everything(); }
	const stretch: boolean = renderer.renderMode == RenderMode.Stretch;
	return {
		planes,
		reach: vec4f(
			1.0 + 2.0 * renderer.pivot.length(),
			stretch ? Math.abs(renderer.lengthScale) as float32 : 0.0,
			stretch ? Math.abs(renderer.velocityScale) as float32 : 0.0,
			stretch ? cameraVelocity.scaled(renderer.cameraVelocityScale).length() : 0.0,
		),
	};
}

// Writes the GPU target's particles into `stream` as Program.Particle instances, in the order
// sortMode draws them seen from `eye` along `forward`; a view's six `planes`, facing in, leave out
// what none of it shows.
export function writeGpuTargetPoints(
	sys: ParticleSystem, eye: Vec3, forward: Vec3, stream: GpuStream, sink planes: Vec<Vec4> = [],
): void {
	if (sys.gpuSim < 0) { return; }
	recordWaiting();
	let order = targets[sys.gpuSim].order;
	const seen: Seen = seenWithin(planes, vec4f(1.0, 0.0, 0.0, 0.0));
	writePointsGpu(order, targets[sys.gpuSim].sim, drawViewOf(sys, eye, forward, seen), stream);
	targets[sys.gpuSim].order = order;
}

// The same as Program.ParticleVisual instances, the sheet's frames laid over `tile`.
export function writeGpuTargetVisuals(
	sys: ParticleSystem, eye: Vec3, forward: Vec3, tile: Vec4f, cameraVelocity: Vec3,
	stream: GpuStream, sink planes: Vec<Vec4> = [],
): void {
	if (sys.gpuSim < 0) { return; }
	recordWaiting();
	const readsMove: boolean = targets[sys.gpuSim].curves.speedLooks.z == 1.0;
	const rows = visualRows(sys.asset, sys.world, readsMove, tile, cameraVelocity);
	let order = targets[sys.gpuSim].order;
	const view = drawViewOf(sys, eye, forward, seenBy(sys, planes, cameraVelocity));
	writeVisualsGpu(order, targets[sys.gpuSim].sim, view, rows, stream);
	targets[sys.gpuSim].order = order;
}

// The segments the system's trails can draw, 0 without trails.
export function gpuTrailSegments(sys: ParticleSystem): int32 {
	if (sys.gpuSim < 0 || targets[sys.gpuSim].trails < 0) { return 0; }
	return gpuTrails[targets[sys.gpuSim].trails].segmentCapacity();
}

// Writes the trails into `stream`, which holds gpuTrailSegments ParticleVisual instances, a quad
// per segment as particleWriter.ms writeTrails writes them; a ribbon joins its particles oldest
// first.
export function writeGpuTargetTrails(
	sys: ParticleSystem, right: Vec3, up: Vec3, tile: Vec4f, stream: GpuStream,
): void {
	if (sys.gpuSim < 0 || targets[sys.gpuSim].trails < 0) { return; }
	recordWaiting();
	const trails = gpuTrails[targets[sys.gpuSim].trails];
	let slots: BufferId = NO_BUFFER;
	if (trails.isRibbon()) {
		const zero = vec3(0.0, 0.0, 0.0);
		let order = targets[sys.gpuSim].order;
		slots = orderGpu(order, targets[sys.gpuSim].sim, {
			...drawViewOf(sys, zero, zero), sort: ParticleSortMode.OldestInFront,
		});
		targets[sys.gpuSim].order = order;
	}
	const view: TrailView = { world: sys.world, right, up, tile };
	writeTrailsGpu(trails, targets[sys.gpuSim].sim, view, stream.instances, slots, stream.record);
}

// The same as instances of the renderer's meshes, one stream each; `farthest` is the greatest
// distance of a vertex from its mesh's origin.
export function writeGpuTargetMeshes(
	sys: ParticleSystem, eye: Vec3, forward: Vec3, up: Vec3, streams: Readonly<Span<MeshStream>>,
	sink planes: Vec<Vec4> = [], farthest: float32 = 0.0,
): void {
	if (sys.gpuSim < 0) { return; }
	recordWaiting();
	const renderer: Borrow<RendererModule> = sys.asset.renderer;
	const rows = meshRows(renderer, sys.world, eye, forward, up);
	let order = targets[sys.gpuSim].order;
	let widest: float32 = 0.0;
	for (const mesh of streams) { widest = Math.max(widest, mesh.bounds.length()); }
	const reach: float32 = 2.0 * (farthest + renderer.pivot.length() * widest);
	const view = drawViewOf(sys, eye, forward, seenWithin(planes, vec4f(reach, 0.0, 0.0, 0.0)));
	writeMeshesGpu(order, targets[sys.gpuSim].sim, view, rows, streams);
	targets[sys.gpuSim].order = order;
}
