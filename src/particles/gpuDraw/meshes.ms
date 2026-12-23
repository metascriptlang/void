import { Column, Word } from "../simBlocks";
import {
	COLOR_A, COLOR_B, COLOR_G, COLOR_R, MOVE_X, MOVE_Y, MOVE_Z, POS_X, POS_Y, POS_Z, ROT_X, ROT_Y,
	ROT_Z, SIZE_X, SIZE_Y, SIZE_Z,
} from "../columns";
import { Vec3 } from "../../math/math3d";
import { MeshPlace, MeshRows, meshOf, meshPlace } from "../meshBlock";
import {
	ALIVE_ARGS_OFFSET, GpuSimState, SimInput, aliveArgs, cell, columnsBuffer, seedsBuffer,
} from "../gpuExecutor";
import { bindKernel } from "../gpuKernel";
import { Counter } from "../stepBindings";
import { shaderCompute } from "../../shader/program";
import { Vec4f, access, atomicLoad, binding, dot, vec3f, vec4f } from "../../shader/std";
import {
	applyComputeUniformsOf, beginComputePass, computeDispatchIndirect, endComputePass,
} from "../../gpu/doorCompute.ms";
import { DrawView, GpuOrder, ordered } from "./order";
import { GpuStream, Instance, asCount, placed } from "./shared";

// A mesh stream's instance (draw.ms MeshInstances): the affine's three rows, then rgba. Each of a
// system's meshes is a stream of its own that keeps every particle's place in the order, one of
// another mesh as an affine of zeros, so blended meshes stay sorted; Unity draws each mesh from its
// own indirect buffer too (VFXOutputUpdate.template:219-237 @09e812d).
export struct MeshParams {
	// x the columns' stride, y the alive list's counter, z the mesh this stream draws, w its
	// indices.
	shape: Vec4f;
	toX: Vec4f;
	toY: Vec4f;
	toZ: Vec4f;
	bounds: Vec4f;
	// MeshRows, field for field: a uniform block holds no struct.
	choice: Vec4f;
	weights: Vec4f;
	eye: Vec4f;
	cameraX: Vec4f;
	cameraY: Vec4f;
	cameraZ: Vec4f;
	emitterX: Vec4f;
	emitterY: Vec4f;
	emitterZ: Vec4f;
	flip: Vec4f;
	pivot: Vec4f;
}

export struct MeshBindings {
	@binding(0) params: MeshParams;
	@binding(0) @access(read) columns: Column[];
	@binding(1) @access(read) order: Word[];
	@binding(2) @access(read_write) counters: Counter[];
	@binding(3) @access(read_write) instances: Instance[];
	@binding(4) @access(read_write) record: Word[];
	@binding(5) @access(read) seeds: Word[];
}

export function simMeshesCs(input: SimInput, b: MeshBindings): void {
	const k = input.id.x;
	const count = atomicLoad(b.counters[b.params.shape.y as int32].v);
	if (k == 0) {
		b.record[0].v = asCount(b.params.shape.w);
		b.record[1].v = count;
	}
	if (k >= count) { return; }
	const slot = b.order[k].v;
	const stride = asCount(b.params.shape.x);
	const seed = b.seeds[slot].v;
	const rows: MeshRows = {
		choice: b.params.choice, weights: b.params.weights, eye: b.params.eye,
		cameraX: b.params.cameraX, cameraY: b.params.cameraY, cameraZ: b.params.cameraZ,
		emitterX: b.params.emitterX, emitterY: b.params.emitterY, emitterZ: b.params.emitterZ,
		flip: b.params.flip, pivot: b.params.pivot,
	};
	const none = vec4f(0.0, 0.0, 0.0, 0.0);
	let place: MeshPlace = { x: none, y: none, z: none };
	if (meshOf(rows, seed) == (b.params.shape.z as int32)) {
		const toX = b.params.toX;
		const toY = b.params.toY;
		const toZ = b.params.toZ;
		const p = placed(vec3f(
			b.columns[cell(POS_X, stride, slot)].v, b.columns[cell(POS_Y, stride, slot)].v,
			b.columns[cell(POS_Z, stride, slot)].v,
		), toX, toY, toZ);
		const move = vec3f(
			b.columns[cell(MOVE_X, stride, slot)].v, b.columns[cell(MOVE_Y, stride, slot)].v,
			b.columns[cell(MOVE_Z, stride, slot)].v,
		);
		place = meshPlace(
			rows, p, vec3f(dot(move, toX.xyz), dot(move, toY.xyz), dot(move, toZ.xyz)),
			vec3f(
				b.columns[cell(ROT_X, stride, slot)].v, b.columns[cell(ROT_Y, stride, slot)].v,
				b.columns[cell(ROT_Z, stride, slot)].v,
			),
			vec3f(
				b.columns[cell(SIZE_X, stride, slot)].v, b.columns[cell(SIZE_Y, stride, slot)].v,
				b.columns[cell(SIZE_Z, stride, slot)].v,
			),
			b.params.bounds.xyz, seed,
		);
	}
	b.instances[k * 4].v = place.x;
	b.instances[k * 4 + 1].v = place.y;
	b.instances[k * 4 + 2].v = place.z;
	b.instances[k * 4 + 3].v = vec4f(
		b.columns[cell(COLOR_R, stride, slot)].v, b.columns[cell(COLOR_G, stride, slot)].v,
		b.columns[cell(COLOR_B, stride, slot)].v, b.columns[cell(COLOR_A, stride, slot)].v,
	);
}

shaderCompute(simMeshesProgram, simMeshesCs, [64, 1, 1]);

// A mesh of a Mesh-mode renderer as the kernel needs it: the extent of its vertices, its indices,
// and the stream its instances fill.
export struct MeshStream {
	bounds: Vec3;
	indices: int32;
	stream: GpuStream;
}

// One stream per mesh, all in the one order.
export function writeMeshesGpu(
	ref order: GpuOrder, sim: GpuSimState, view: DrawView, rows: MeshRows,
	streams: Readonly<Span<MeshStream>>,
): void {
	beginComputePass();
	const listed = ordered(order, sim, view);
	for (let m = 0; m < (streams.length as int32); m++) {
		const params: MeshParams[1] = [{
			shape: vec4f(
				sim.stride as float32, listed.counter as float32, m as float32,
				streams[m].indices as float32,
			),
			toX: view.toWorld.x, toY: view.toWorld.y, toZ: view.toWorld.z,
			bounds: vec4f(streams[m].bounds.x, streams[m].bounds.y, streams[m].bounds.z, 0.0),
			...rows,
		}];
		const storage: uint32[6] = [
			sim.columnsBuffer(), listed.slots, listed.counters, streams[m].stream.instances,
			streams[m].stream.record, sim.seedsBuffer(),
		];
		bindKernel(simMeshesProgram, storage[0..6]);
		applyComputeUniformsOf(0, params[0..1]);
		computeDispatchIndirect(sim.aliveArgs(), ALIVE_ARGS_OFFSET);
	}
	endComputePass();
}
