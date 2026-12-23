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
import {
	gpuSims, gpuSimCurves, gpuSimOrders, gpuSimTrails, gpuTrails, recordWaiting,
} from "./computeTarget";

// The executor holding a GPU-target system's particles.
export function gpuTargetOf(sys: ParticleSystem): GpuSimState {
	recordWaiting();
	return gpuSims[sys.gpuSim];
}

function drawViewOf(sys: ParticleSystem, eye: Vec3, forward: Vec3, seen: Seen = everything()): DrawView {
	const local: boolean = sys.asset.main.simulationSpace == SimulationSpace.Local;
	return {
		sort: sys.asset.renderer.sortMode, eye, forward, toWorld: axisRows(local ? sys.world : identity()), seen,
	};
}

// How far a particle's quad reaches: the pivot moves it by its sizes, a stretch draws it out behind the
// particle. A least size on screen reaches as far as the camera is away, so nothing is left out then.
function seenBy(sys: ParticleSystem, planes: Vec<Vec4>, cameraVelocity: Vec3): Seen {
	const renderer: Borrow<RendererModule> = sys.asset.renderer;
	if (planes.length == 0 || renderer.minParticleSize > 0.0) { return everything(); }
	const stretch: boolean = renderer.renderMode == RenderMode.Stretch;
	return {
		planes,
		reach: vec4f(
			1.0 + 2.0 * renderer.pivot.length(), stretch ? Math.abs(renderer.lengthScale) as float32 : 0.0,
			stretch ? Math.abs(renderer.velocityScale) as float32 : 0.0,
			stretch ? cameraVelocity.scaled(renderer.cameraVelocityScale).length() : 0.0,
		),
	};
}

// Writes the GPU target's particles into `stream` as Program.Particle instances, in the order
// sortMode draws them seen from `eye` along `forward`; a view's six `planes`, facing in, leave out what
// none of it shows.
export function writeGpuTargetPoints(
	sys: ParticleSystem, eye: Vec3, forward: Vec3, stream: GpuStream, planes: Vec<Vec4> = [],
): void {
	if (sys.gpuSim < 0) { return; }
	recordWaiting();
	let order = gpuSimOrders[sys.gpuSim];
	const seen: Seen = planes.length == 0 ? everything() : { planes, reach: vec4f(1.0, 0.0, 0.0, 0.0) };
	writePointsGpu(order, gpuSims[sys.gpuSim], drawViewOf(sys, eye, forward, seen), stream);
	gpuSimOrders[sys.gpuSim] = order;
}

// The same as Program.ParticleVisual instances, the sheet's frames laid over `tile`.
export function writeGpuTargetVisuals(
	sys: ParticleSystem, eye: Vec3, forward: Vec3, tile: Vec4f, cameraVelocity: Vec3, stream: GpuStream,
	planes: Vec<Vec4> = [],
): void {
	if (sys.gpuSim < 0) { return; }
	recordWaiting();
	const readsMove: boolean = gpuSimCurves[sys.gpuSim].speedLooks.z == 1.0;
	const rows = visualRows(sys.asset, sys.world, readsMove, tile, cameraVelocity);
	let order = gpuSimOrders[sys.gpuSim];
	writeVisualsGpu(order, gpuSims[sys.gpuSim], drawViewOf(sys, eye, forward, seenBy(sys, planes, cameraVelocity)), rows, stream);
	gpuSimOrders[sys.gpuSim] = order;
}

// The segments the system's trails can draw, 0 without trails.
export function gpuTrailSegments(sys: ParticleSystem): int32 {
	return sys.gpuSim < 0 || gpuSimTrails[sys.gpuSim] < 0 ? 0 : gpuTrails[gpuSimTrails[sys.gpuSim]].segmentCapacity();
}

// Writes the trails into `stream`, which holds gpuTrailSegments ParticleVisual instances, a quad per
// segment as particleWriter.ms writeTrails writes them; a ribbon joins its particles oldest first.
export function writeGpuTargetTrails(sys: ParticleSystem, right: Vec3, up: Vec3, tile: Vec4f, stream: GpuStream): void {
	if (sys.gpuSim < 0 || gpuSimTrails[sys.gpuSim] < 0) { return; }
	recordWaiting();
	const trails = gpuTrails[gpuSimTrails[sys.gpuSim]];
	let slots: uint32 = 0;
	if (trails.isRibbon()) {
		const zero = vec3(0.0, 0.0, 0.0);
		let order = gpuSimOrders[sys.gpuSim];
		slots = orderGpu(order, gpuSims[sys.gpuSim], {
			...drawViewOf(sys, zero, zero), sort: ParticleSortMode.OldestInFront,
		});
		gpuSimOrders[sys.gpuSim] = order;
	}
	const view: TrailView = { world: sys.world, right, up, tile };
	writeTrailsGpu(trails, gpuSims[sys.gpuSim], view, stream.instances, slots, stream.record);
}

// The same as instances of the renderer's meshes, one stream each; `farthest` is the greatest distance of a
// vertex from its mesh's origin.
export function writeGpuTargetMeshes(
	sys: ParticleSystem, eye: Vec3, forward: Vec3, up: Vec3, streams: Readonly<Span<MeshStream>>,
	planes: Vec<Vec4> = [], farthest: float32 = 0.0,
): void {
	if (sys.gpuSim < 0) { return; }
	recordWaiting();
	const renderer: Borrow<RendererModule> = sys.asset.renderer;
	const rows = meshRows(renderer, sys.world, eye, forward, up);
	let order = gpuSimOrders[sys.gpuSim];
	let widest: float32 = 0.0;
	for (const mesh of streams) { widest = Math.max(widest, mesh.bounds.length()); }
	const reach: float32 = 2.0 * (farthest + renderer.pivot.length() * widest);
	const seen: Seen = planes.length == 0 ? everything() : { planes, reach: vec4f(reach, 0.0, 0.0, 0.0) };
	writeMeshesGpu(order, gpuSims[sys.gpuSim], drawViewOf(sys, eye, forward, seen), rows, streams);
	gpuSimOrders[sys.gpuSim] = order;
}
