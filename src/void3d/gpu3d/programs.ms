import {
	uniformBlockBytes as doorUniformBlockBytes,
	textureSlotMask as doorTextureSlotMask,
	samplerSlotMask as doorSamplerSlotMask,
	layoutFloats as doorLayoutFloats,
	layoutPerInstance as doorLayoutPerInstance,
	programLayout as doorProgramLayout,
} from "../../gpu/door";
import { PipelineCache, IndexType, pipelineFor as pipelineForIds } from "../../gpu/pipeline";
import { RenderState } from "../../gpu/state";
import { TargetLayout } from "../../gpu/target";
import { stop } from "../stop";
import { ShaderTarget } from "../../shader/layout";
import { buildTarget } from "../../shader/buildTarget";
import { GPUShaderModuleDescriptor } from "../../webgpu/types.ms";
import { GPU3D_PROGRAM_TABLE_LENGTH, PROGRAM_KEYS, PROGRAM_LAYOUTS } from "../programTableData.ms";
import { PROGRAM_IR_ROWS } from "../programIrRows.ms";
import { LAYOUT_COUNT, gpu3dVertexLayout } from "../vertexLayouts.ms";
import {
	DoorLayout,
	doorRegisterLayouts,
	doorRegisterPrograms,
	doorRegisterReflectedPrograms,
} from "../../gpu/doorGpu.ms";
import { ProgramKey, bits, describe, VertexLayout } from "../gpu3d";
import { PipelineId } from "../../gpu/handles";

when (voidCpu) {
	import { gpu3dShaderModule } from "../cpuPrograms.ms";
} else {
	import { gpu3dShaderModuleReflection } from "../programReflection.ms";
}

when (webgpu || webgl2) {
	import { gpu3dShaderModule } from "../programModules.ms";
}

// Only a web build links a program while running; a native one holds what is registered.
when (webgpu || webgl2) {
	import { programModuleFor } from "../programIr.ms";
}
when (!voidCpu && !webgpu && !webgl2) {
	import { specialized } from "../specialized";
}

function registerLayouts(): int32 {
	let entries: Vec<DoorLayout> = [];
	for (let i = 0; i < LAYOUT_COUNT; i++) { entries.push({ buffers: gpu3dVertexLayout(i) }); }
	return doorRegisterLayouts(entries);
}

let layoutBase: int32 = registerLayouts();

when (voidCpu || webgpu || webgl2) {
	function rowModule(row: int32): GPUShaderModuleDescriptor { return gpu3dShaderModule(row); }
} else {
	const rowSources: Map<int32, () => GPUShaderModuleDescriptor> = new Map();

	// A native build carries the shaders of the rows registered here and of no other.
	export function registerProgramRow(row: int32, source: () => GPUShaderModuleDescriptor): void {
		rowSources.set(row, source);
	}

	function rowModule(row: int32): GPUShaderModuleDescriptor {
		const source = rowSources.get(row);
		if (source === undefined) {
			const named: string = `programKeys.txt row ${row} (${PROGRAM_IR_ROWS[row]})`;
			stop(`${named} was not registered; for a model you loaded ` +
				"yourself, pass it through Neon's gltfData(), or call registerGltfStock()");
		}
		return source();
	}
}

function registerPrograms(): int32 {
	let layouts: Vec<int32> = [];
	for (let i = 0; i < GPU3D_PROGRAM_TABLE_LENGTH; i++) {
		layouts.push(layoutBase + PROGRAM_LAYOUTS[i]);
	}
	when (voidCpu) {
		return doorRegisterPrograms(rowModule, layouts);
	} else {
		return doorRegisterReflectedPrograms(
			rowModule, gpu3dShaderModuleReflection, layouts,
		);
	}
}

let programBase: int32 = registerPrograms();

// The table's keys in ascending order beside the row each names, so a key finds its row by
// binary search. A key is an int32 of ProgramKey.bits; a negative one has run past its width.
export struct ProgramRows {
	keys: Vec<int32>;
	rows: Vec<int32>;
}

export struct ProgramTableFault {
	key: int32;
	twice: boolean;
}

// The position `key` has, or would take, in the ascending `keys`.
function rankOf(keys: Readonly<Span<int32>>, key: int32): int32 {
	let low: int32 = 0;
	let high: int32 = keys.length as int32;
	while (low < high) {
		const middle: int32 = low + (high - low) / 2;
		if (keys[middle] < key) { low = middle + 1; } else { high = middle; }
	}
	return low;
}

export function programRowsOf(
	declared: Readonly<Span<int32>>,
): Result<ProgramRows, ProgramTableFault> {
	let sorted: ProgramRows = { keys: [], rows: [] };
	for (let row = 0; row < (declared.length as int32); row++) {
		const key: int32 = declared[row];
		if (key < 0) { return Result.err({ key: key, twice: false }); }
		const at: int32 = rankOf(sorted.keys, key);
		if (at < (sorted.keys.length as int32) && sorted.keys[at] == key) {
			return Result.err({ key: key, twice: true });
		}
		sorted.keys.push(key);
		sorted.rows.push(row);
		for (let i = (sorted.keys.length as int32) - 1; i > at; i--) {
			sorted.keys[i] = sorted.keys[i - 1];
			sorted.rows[i] = sorted.rows[i - 1];
		}
		sorted.keys[at] = key;
		sorted.rows[at] = row;
	}
	return Result.ok(sorted);
}

// The row `key` names in `table`, -1 when it names none.
export function rowOf(table: ProgramRows, key: int32): int32 {
	const at: int32 = rankOf(table.keys, key);
	if (at < (table.keys.length as int32) && table.keys[at] == key) { return table.rows[at]; }
	return -1;
}

function indexPrograms(): ProgramRows {
	const sorted: Result<ProgramRows, ProgramTableFault> = programRowsOf(PROGRAM_KEYS);
	if (sorted.ok) { return sorted.value; }
	const twice: string = sorted.error.twice ? " twice" : "";
	stop(`programTableData.ms declares key ${sorted.error.key}${twice}`);
}

const programRows: ProgramRows = indexPrograms();

export function declares(key: ProgramKey): boolean {
	return programRow(key) >= 0;
}

function stopOnUndeclared(this key: ProgramKey): int32 {
	stop(`no program declared for ${key.describe()} (src/void3d/programKeys.txt)`);
}

let askedKey: int32 = -1;
let askedRow: int32 = -1;

// The row of programKeys.txt a declared key is drawn with, -1 when none declares it. A frame asks
// for the materials of one program in a row, so the last answer is kept.
export function programRow(key: ProgramKey): int32 {
	const asked: int32 = key.bits();
	if (asked != askedKey) {
		askedRow = rowOf(programRows, asked);
		askedKey = asked;
	}
	return askedRow;
}

// The door id of programKeys.txt row `row`.
export function doorProgramOfRow(row: int32): int32 {
	return programBase + row;
}

// The door id of one of void3d's programs / layouts.
export function doorProgram(key: ProgramKey): int32 {
	const row: int32 = programRow(key);
	if (row < 0) { return key.stopOnUndeclared(); }
	return key.noRecordMaps || key.pointLightsOnly ? frameProgram(key, row) : programBase + row;
}

// Metal and D3D12 ship compiled bytecode, so a program linked at run time would compile its text
// on the frame that first draws it, and a CPU build compiles none; they keep the whole program.
export function linksWhileRunning(): boolean {
	when (voidCpu) {
		return false;
	} else {
		const target: ShaderTarget = buildTarget();
		return target != ShaderTarget.Msl && target != ShaderTarget.Hlsl5;
	}
}

const NOT_LINKED: int32 = -1;

function noneLinked(): Vec<int32> {
	let ids: Vec<int32> = [];
	for (let i = 0; i < GPU3D_PROGRAM_TABLE_LENGTH * 4; i++) { ids.push(NOT_LINKED); }
	return ids;
}

// By frameSlot, the door id. Read at every draw of a lit material, so an array and not a Map.
let framePrograms: Vec<int32> = noneLinked();

function frameSlot(key: ProgramKey, row: int32): int32 {
	return row * 4 + (key.noRecordMaps ? 1 : 0) + (key.pointLightsOnly ? 2 : 0);
}

// The door id doorProgram(key) answers, without building: -1 for a frame-light variant not yet
// linked, which doorProgram would build first.
export function builtDoorProgram(key: ProgramKey): int32 {
	const row: int32 = programRow(key);
	if (row < 0) { return key.stopOnUndeclared(); }
	if (!key.noRecordMaps && !key.pointLightsOnly) { return programBase + row; }
	return framePrograms[frameSlot(key, row)];
}

// Row `row` linked without what `key` says the frame's lights lack, registered at its first draw
// on the row's own layout.
function frameProgram(key: ProgramKey, row: int32): int32 {
	const slot: int32 = frameSlot(key, row);
	const held: int32 = framePrograms[slot];
	return held != NOT_LINKED ? held : linkFrameProgram(key, row, slot);
}

// The door id of the form of row `row` that `slot` names, registered at its first draw on the
// row's own layout.
function registerFrameProgram(made: GPUShaderModuleDescriptor, row: int32, slot: int32): int32 {
	const id: int32 = doorRegisterPrograms((index: int32): GPUShaderModuleDescriptor => made,
		[layoutBase + PROGRAM_LAYOUTS[row]]);
	framePrograms[slot] = id;
	return id;
}

when (voidCpu) {
	function linkFrameProgram(key: ProgramKey, row: int32, slot: int32): int32 {
		stop(`a CPU build draws the whole program: ${key.describe()}`);
	}
} else when (webgpu || webgl2) {
	function linkFrameProgram(key: ProgramKey, row: int32, slot: int32): int32 {
		let features: string[] = [];
		if (key.noRecordMaps) { features.push("NO_RECORD_MAPS"); }
		if (key.pointLightsOnly) { features.push("POINT_LIGHTS_ONLY"); }
		return registerFrameProgram(programModuleFor(row, buildTarget(), features), row, slot);
	}
} else {
	function linkFrameProgram(key: ProgramKey, row: int32, slot: int32): int32 {
		return registerFrameProgram(
			specialized(rowModule(row), key.noRecordMaps, key.pointLightsOnly), row, slot);
	}
}

export function doorLayout(layout: VertexLayout): int32 {
	return layoutBase + (layout as int32);
}

export function vertexLayoutOf(program: ProgramKey): VertexLayout {
	return (doorProgramLayout(doorProgram(program)) - layoutBase) as VertexLayout;
}

// Floats of the block `program` declares at `slot`, 0 for none, read off its shader desc.
export function uniformBlockLength(program: ProgramKey, slot: int32): int32 {
	return doorUniformBlockBytes(doorProgram(program), slot) / 4;
}

// Bit n set when `program` samples a texture at view slot n (textureSlotMask) or declares
// sampler slot n (samplerSlotMask), read off its shader desc.
export function textureSlotMask(program: ProgramKey): uint32 {
	return doorTextureSlotMask(doorProgram(program));
}

export function samplerSlotMask(program: ProgramKey): uint32 {
	return doorSamplerSlotMask(doorProgram(program));
}

// Floats per element of vertex buffer `buffer` of `layout`, as vertexLayouts.ms describes it.
export function layoutFloats(layout: VertexLayout, buffer: int32): int32 {
	return doorLayoutFloats(doorLayout(layout), buffer);
}

export function layoutPerInstance(layout: VertexLayout, buffer: int32): boolean {
	return doorLayoutPerInstance(doorLayout(layout), buffer);
}

// PipelineBuilder.lookup, on void3d's own enums: the key and the cache are the door's.
export function pipelineFor(
	cache: PipelineCache,
	program: ProgramKey,
	layout: VertexLayout,
	indexed: boolean,
	state: RenderState,
	targets: TargetLayout,
	format: IndexType = IndexType.Uint16,
): PipelineId {
	return pipelineForIds(
		cache,
		doorProgram(program),
		doorLayout(layout),
		indexed,
		state,
		targets,
		format,
	);
}

// Whether this build can make `key`'s program, without making it.
export function stockRowRegistered(key: ProgramKey): boolean {
	const row: int32 = programRow(key);
	if (row < 0) { return false; }
	when (voidCpu || webgpu || webgl2) {
		return true;
	} else {
		return rowSources.has(row);
	}
}
