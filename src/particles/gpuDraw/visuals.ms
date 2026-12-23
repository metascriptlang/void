import { Column, Word } from "../simBlocks";
import {
	COLOR_A, COLOR_B, COLOR_G, COLOR_R, FRAME, MOVE_X, MOVE_Y, MOVE_Z, POS_X, POS_Y, POS_Z, ROT_Z,
	SIZE_X, SIZE_Y,
} from "../columns";
import { VisualRows, visualUv } from "../visual";
import {
	ALIVE_ARGS_OFFSET, GpuSimState, SimInput, aliveArgs, cell, columnsBuffer, seedsBuffer,
} from "../gpuExecutor";
import { bindKernel } from "../gpuKernel";
import { Counter } from "../stepBindings";
import { shaderCompute } from "../../shader/program";
import { access, atomicLoad, binding, vec3f, vec4f } from "../../shader/std";
import {
	applyComputeUniformsOf, beginComputePass, computeDispatchIndirect, endComputePass,
} from "../../gpu/doorCompute.ms";
import { DrawView, GpuOrder, ordered } from "./order";
import { GpuStream, Instance, QUAD_INDICES, asCount, placed } from "./shared";

// Program.ParticleVisual, float for float what particleWriter.ms writeParticles writes, in nine
// vec4.
export struct VisualBindings {
	@binding(0) params: VisualRows;
	@binding(0) @access(read) columns: Column[];
	@binding(1) @access(read) order: Word[];
	@binding(2) @access(read_write) counters: Counter[];
	@binding(3) @access(read_write) instances: Instance[];
	@binding(4) @access(read_write) record: Word[];
	@binding(5) @access(read) seeds: Word[];
}

export function simVisualsCs(input: SimInput, b: VisualBindings): void {
	const k = input.id.x;
	const count = atomicLoad(b.counters[b.params.shape.y as int32].v);
	if (k == 0) {
		b.record[0].v = QUAD_INDICES;
		b.record[1].v = count;
	}
	if (k >= count) { return; }
	const slot = b.order[k].v;
	const stride = asCount(b.params.shape.x);
	const at = k * 9;
	const toX = b.params.toX;
	const toY = b.params.toY;
	const toZ = b.params.toZ;
	const p = placed(vec3f(
		b.columns[cell(POS_X, stride, slot)].v, b.columns[cell(POS_Y, stride, slot)].v,
		b.columns[cell(POS_Z, stride, slot)].v,
	), toX, toY, toZ);
	let move = vec3f(0.0, 0.0, 0.0);
	if (b.params.sheet.w == 1.0) {
		move = vec3f(
			b.columns[cell(MOVE_X, stride, slot)].v, b.columns[cell(MOVE_Y, stride, slot)].v,
			b.columns[cell(MOVE_Z, stride, slot)].v,
		);
	}
	let frame: float32 = 0.0;
	if (b.params.sheet.z == 1.0) { frame = b.columns[cell(FRAME, stride, slot)].v; }
	const uv = visualUv(b.params.shape, b.params.tile, b.params.sheet, b.seeds[slot].v, frame);
	const look = b.params.look;
	const scale = b.params.scale;
	const pull = b.params.pull;
	const right = b.params.right;
	const up = b.params.up;
	b.instances[at].v = vec4f(p.x, p.y, p.z, b.columns[cell(SIZE_X, stride, slot)].v);
	b.instances[at + 1].v = vec4f(
		b.columns[cell(SIZE_Y, stride, slot)].v, b.params.anchor.x, b.params.anchor.y,
		b.columns[cell(ROT_Z, stride, slot)].v,
	);
	b.instances[at + 2].v = uv;
	b.instances[at + 3].v = vec4f(
		b.columns[cell(COLOR_R, stride, slot)].v, b.columns[cell(COLOR_G, stride, slot)].v,
		b.columns[cell(COLOR_B, stride, slot)].v, b.columns[cell(COLOR_A, stride, slot)].v,
	);
	b.instances[at + 4].v = vec4f(
		move.x * toX.x + move.y * toX.y + move.z * toX.z,
		move.x * toY.x + move.y * toY.y + move.z * toY.z,
		move.x * toZ.x + move.y * toZ.y + move.z * toZ.z, look.x,
	);
	b.instances[at + 5].v = vec4f(look.y, look.z, look.w, scale.x);
	b.instances[at + 6].v = vec4f(scale.y, scale.z, scale.w, pull.x);
	b.instances[at + 7].v = vec4f(pull.y, pull.z, right.x, right.y);
	b.instances[at + 8].v = vec4f(right.z, up.x, up.y, up.z);
}

shaderCompute(simVisualsProgram, simVisualsCs, [64, 1, 1]);

// `rows` is the renderer's part of the instances.
export function writeVisualsGpu(
	ref order: GpuOrder, sim: GpuSimState, view: DrawView, rows: VisualRows, stream: GpuStream,
): void {
	beginComputePass();
	const listed = ordered(order, sim, view);
	const params: VisualRows[1] = [{
		...rows,
		shape: vec4f(sim.stride as float32, listed.counter as float32, rows.shape.z, rows.shape.w),
	}];
	const storage: uint32[6] = [
		sim.columnsBuffer(), listed.slots, listed.counters, stream.instances, stream.record,
		sim.seedsBuffer(),
	];
	bindKernel(simVisualsProgram, storage[0..6]);
	applyComputeUniformsOf(0, params[0..1]);
	computeDispatchIndirect(sim.aliveArgs(), ALIVE_ARGS_OFFSET);
	endComputePass();
}
