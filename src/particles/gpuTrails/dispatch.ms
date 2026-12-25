import { Vec4f, vec4f } from "../../shader/std";
import { shaderCompute } from "../../shader/program";
import { Mat4, Vec3, identity, position } from "../../math/math3d";
import {
	applyComputeUniformsOf, beginComputePass, computeDispatch, computeDispatchIndirect,
	endComputePass,
} from "../../gpu/doorCompute.ms";
import { ALIVE_ARGS_OFFSET, COUNT_ALIVE, GpuSimState } from "../gpuExecutor";
import { bindKernel } from "../gpuKernel";
import { SIM_TABLE_ROWS } from "../simTables";
import { axisRows } from "../spawnRun";
import { TrailParams } from "./bindings";
import { trailRecordCs } from "./record";
import { ribbonWalkCs, ribbonWriteCs } from "./ribbons";
import { trailBeginCs, trailWriteCs } from "./segments";
import {
	GpuTrails, SLOTS, SLOT_COLUMNS, SLOT_COUNTERS, SLOT_INSTANCES, SLOT_ORDER, SLOT_RECORD,
	SLOT_SEEDS, isRibbon,
} from "./state";
import { BufferId, NO_BUFFER } from "../../gpu/handles";

const TRAIL_WORKGROUP: int32 = 64;

shaderCompute(trailRecordProgram, trailRecordCs, [64, 1, 1]);
shaderCompute(trailBeginProgram, trailBeginCs, [1, 1, 1]);
shaderCompute(trailWriteProgram, trailWriteCs, [64, 1, 1]);
shaderCompute(ribbonWalkProgram, ribbonWalkCs, [1, 1, 1]);
shaderCompute(ribbonWriteProgram, ribbonWriteCs, [64, 1, 1]);

function apply(program: int32, params: TrailParams, resources: Readonly<Span<uint32>>): void {
	const block: TrailParams[1] = [params];
	bindKernel(program, resources);
	applyComputeUniformsOf(0, block[0..1]);
}

// The buffers every trail kernel may read of `sim`, beside the trails' own.
function bound(trails: GpuTrails, sim: GpuSimState): uint32[SLOTS] {
	let resources = trails.buffers;
	resources[SLOT_COLUMNS] = sim.columnsBuffer();
	resources[SLOT_SEEDS] = sim.seedsBuffer();
	resources[SLOT_COUNTERS] = sim.countersBuffer();
	return resources;
}

// Records the points of the step stepGpu just ran over `dt` seconds, moved by `place` into the
// space they are kept in, in a compute pass of its own; call it after every step. Ribbons keep no
// points.
export function recordTrailsGpu(
	trails: GpuTrails, sim: GpuSimState, dt: float32, place: Mat4,
): void {
	if (trails.isRibbon()) { return; }
	let params = trails.params;
	params.counts.x = sim.stride as float32;
	params.step.x = dt;
	const kept = axisRows(place);
	params.pointX = kept.x;
	params.pointY = kept.y;
	params.pointZ = kept.z;
	const resources = bound(trails, sim);
	beginComputePass();
	apply(trailRecordProgram, params, resources[0..SLOTS]);
	computeDispatch((trails.capacity + TRAIL_WORKGROUP - 1) / TRAIL_WORKGROUP, 1, 1);
	endComputePass();
}

// The camera's view plane and the texture region a frame's trails are drawn with.
export struct TrailView {
	world: Mat4;
	right: Vec3;
	up: Vec3;
	tile: Vec4f;
}

function row(v: Vec3): Vec4f {
	return vec4f(v.x, v.y, v.z, 0.0);
}

// Writes the segments of every trail into `instances`, segmentCapacity() of them, and the first
// four words of their draw into `record`, or drawRecord() when it is 0, in a compute pass of its
// own. `order` holds the live slots, youngest first, and is read by ribbons only.
export function writeTrailsGpu(
	trails: GpuTrails, sim: GpuSimState, view: TrailView, instances: BufferId,
	order: BufferId = NO_BUFFER, record: BufferId = NO_BUFFER,
): void {
	const placed = axisRows(view.world);
	const same = axisRows(identity());
	const head = trails.particlesInWorld ? same : placed;
	const point = trails.pointsInWorld ? same : placed;
	let params = trails.params;
	params.counts.x = sim.stride as float32;
	params.ribbon.z = COUNT_ALIVE as float32;
	params.emitter = row(view.world.position());
	params.headX = head.x;
	params.headY = head.y;
	params.headZ = head.z;
	params.pointX = point.x;
	params.pointY = point.y;
	params.pointZ = point.z;
	params.right = row(view.right);
	params.up = row(view.up);
	params.tile = view.tile;
	let resources = bound(trails, sim);
	resources[SLOT_INSTANCES] = instances;
	resources[SLOT_ORDER] = order;
	if (record != NO_BUFFER) { resources[SLOT_RECORD] = record; }
	beginComputePass();
	apply(trailBeginProgram, params, resources[0..SLOTS]);
	computeDispatch(1, 1, 1);
	if (trails.isRibbon()) {
		apply(ribbonWalkProgram, params, resources[0..SLOTS]);
		computeDispatch(trails.shape.ribbons, 1, 1);
		apply(ribbonWriteProgram, params, resources[0..SLOTS]);
		applyComputeUniformsOf(1, trails.tables.rows[0..SIM_TABLE_ROWS]);
		computeDispatchIndirect(sim.aliveArgs(), ALIVE_ARGS_OFFSET);
	} else {
		apply(trailWriteProgram, params, resources[0..SLOTS]);
		applyComputeUniformsOf(1, trails.tables.rows[0..SIM_TABLE_ROWS]);
		computeDispatch(
			(trails.capacity * trails.shape.ringsEach + TRAIL_WORKGROUP - 1) / TRAIL_WORKGROUP, 1,
			1,
		);
	}
	endComputePass();
}
