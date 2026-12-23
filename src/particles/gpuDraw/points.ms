import { Column, Word } from "../simBlocks";
import { COLOR_A, COLOR_B, COLOR_G, COLOR_R, POS_X, POS_Y, POS_Z, SIZE_X } from "../columns";
import {
	ALIVE_ARGS_OFFSET, GpuSimState, SimInput, aliveArgs, cell, columnsBuffer,
} from "../gpuExecutor";
import { bindKernel } from "../gpuKernel";
import { Counter } from "../stepBindings";
import { shaderCompute } from "../../shader/program";
import { Vec4f, access, atomicLoad, binding, vec3f, vec4f } from "../../shader/std";
import {
	applyComputeUniformsOf, beginComputePass, computeDispatchIndirect, endComputePass,
} from "../../gpu/doorCompute.ms";
import { DrawView, GpuOrder, ordered } from "./order";
import { GpuStream, Instance, QUAD_INDICES, asCount, placed } from "./shared";

// Program.Particle: position, width, then rgba; particleWriter.ms writeParticlePoints writes the
// same.
export struct PointParams {
	// x the columns' stride, y the alive list's counter.
	shape: Vec4f;
	toX: Vec4f;
	toY: Vec4f;
	toZ: Vec4f;
}

export struct PointBindings {
	@binding(0) params: PointParams;
	@binding(0) @access(read) columns: Column[];
	@binding(1) @access(read) order: Word[];
	@binding(2) @access(read_write) counters: Counter[];
	@binding(3) @access(read_write) instances: Instance[];
	@binding(4) @access(read_write) record: Word[];
}

export function simPointsCs(input: SimInput, b: PointBindings): void {
	const k = input.id.x;
	const count = atomicLoad(b.counters[b.params.shape.y as int32].v);
	if (k == 0) {
		b.record[0].v = QUAD_INDICES;
		b.record[1].v = count;
	}
	if (k >= count) { return; }
	const slot = b.order[k].v;
	const stride = asCount(b.params.shape.x);
	const p = placed(vec3f(
		b.columns[cell(POS_X, stride, slot)].v, b.columns[cell(POS_Y, stride, slot)].v,
		b.columns[cell(POS_Z, stride, slot)].v,
	), b.params.toX, b.params.toY, b.params.toZ);
	b.instances[k * 2].v = vec4f(p.x, p.y, p.z, b.columns[cell(SIZE_X, stride, slot)].v);
	b.instances[k * 2 + 1].v = vec4f(
		b.columns[cell(COLOR_R, stride, slot)].v, b.columns[cell(COLOR_G, stride, slot)].v,
		b.columns[cell(COLOR_B, stride, slot)].v, b.columns[cell(COLOR_A, stride, slot)].v,
	);
}

shaderCompute(simPointsProgram, simPointsCs, [64, 1, 1]);

export function writePointsGpu(
	ref order: GpuOrder, sim: GpuSimState, view: DrawView, stream: GpuStream,
): void {
	beginComputePass();
	const listed = ordered(order, sim, view);
	const params: PointParams[1] = [{
		shape: vec4f(sim.stride as float32, listed.counter as float32, 0.0, 0.0),
		toX: view.toWorld.x, toY: view.toWorld.y, toZ: view.toWorld.z,
	}];
	const storage: uint32[5] = [
		sim.columnsBuffer(), listed.slots, listed.counters, stream.instances, stream.record,
	];
	bindKernel(simPointsProgram, storage[0..5]);
	applyComputeUniformsOf(0, params[0..1]);
	computeDispatchIndirect(sim.aliveArgs(), ALIVE_ARGS_OFFSET);
	endComputePass();
}
