// An app's shader segments linked into Void's own programs, one program per stock row the app
// names: Heaps' Pass.addShader, linked by hxsl's Linker, and Bevy's ExtendedMaterial, which keep
// the base program and add the extension. A ship build links here at build time, as
// materialProgram does (the person, 2026-12-11).

import { DeclKind, Node, NodeKind, bindSym, createNodeAt, stringValue } from "std/meta";
import { GPUShaderModuleDescriptor } from "../webgpu/types.ms";
import { doorRegisterPrograms } from "../gpu/doorGpu.ms";
import { uniformSlotMask } from "../gpu/door";
import { SegmentModule, runningModule, shaderBuild } from "../shader/program";
import { glslSegmentIr } from "../shader/emit";
import { stop } from "../gpu/stop";
import { PROGRAM_IR_ROWS } from "./programIrRows.ms";
import { ProgramRow, programRow, stageText } from "./programRow";
import { PROGRAM_LAYOUTS } from "./programTableData.ms";
import { programEffects } from "./programEffects";
import { VertexLayout, doorLayout, doorProgramOfRow } from "./gpu3d";

// For each stock row the family covers (an index into programKeys.txt's rows), the door program
// that row is drawn with under the app's segments, and the view and sampler slots that program
// reads the segments' own textures and samplers at, in the order the segments declare them.
export class AppMaterialFamily {
	// 1 and up, the family's place in `families`; a Material's appFamily 0 names none.
	id: int32;
	name: string;
	rows: Vec<int32>;
	programs: Vec<int32>;
	views: Vec<Vec<int32>>;
	samplers: Vec<Vec<int32>>;
}

export function rowIndexOf(name: string): int32 {
	return PROGRAM_IR_ROWS.findIndex((row) => row.startsWith(name + " ")) as int32;
}

// Registers one module per row on that row's stock vertex layout. `appMaterial` calls it.
export function appMaterialFamily(
	name: string,
	rowNames: string[],
	modules: SegmentModule[],
): AppMaterialFamily {
	let rows: Vec<int32> = [];
	let layouts: Vec<int32> = [];
	let views: Vec<Vec<int32>> = [];
	let samplers: Vec<Vec<int32>> = [];
	for (const rowName of rowNames) {
		const row = rowIndexOf(rowName);
		if (row < 0) { stop("appMaterial " + name + ": no program row '" + rowName + "'"); }
		rows.push(row);
		layouts.push(doorLayout(PROGRAM_LAYOUTS[row] as VertexLayout));
	}
	for (const m of modules) {
		if (m.views.length != modules[0].views.length ||
			m.samplers.length != modules[0].samplers.length) {
			stop("appMaterial " + name + ": a row's base declares a texture or sampler its " +
				"segments name, so its rows add different textures");
		}
		views.push(m.views);
		samplers.push(m.samplers);
	}
	const base = doorRegisterPrograms(
		(index: int32): GPUShaderModuleDescriptor => modules[index].runningModule(),
		layouts,
	);
	let programs: Vec<int32> = [];
	for (let k = 0; k < (rows.length as int32); k++) { programs.push(base + k); }
	const family: AppMaterialFamily = {
		id: (families.length as int32) + 1, name: name, rows: rows, programs: programs,
		views: views, samplers: samplers,
	};
	families.push(family);
	return family;
}

let families: Vec<AppMaterialFamily> = [];

export function familyOf(id: int32): AppMaterialFamily {
	if (id < 1 || id > (families.length as int32)) { stop("no appMaterial family " + String(id)); }
	return families[id - 1];
}

// The uniform slot the linker gave the app segments' block in row k's program: the one slot that
// program reads and its stock row leaves free, or -1 where no segment it keeps reads the block (a
// shadow row keeps only its VertexWorld segments, link.ms leftOut). A program whose segments add
// more than one block is stopped by name; one block per material is this mechanism's ceiling.
// Link numbers the block at the lowest slot free in each program (link.ms numberBindings), so
// the slot is the program's, as Heaps lays out each program's params apart.
function addedSlot(family: AppMaterialFamily, k: int32): int32 {
	const stock: uint32 = uniformSlotMask(doorProgramOfRow(family.rows[k]));
	const added: uint32 = uniformSlotMask(family.programs[k]) & ~stock;
	let slot: int32 = -1;
	for (let s = 0; s < 32; s++) {
		if ((added & ((1 as uint32) << (s as uint32))) == 0) { continue; }
		if (slot >= 0) {
			stop("appMaterial " + family.name + ": its segments add more than one uniform block");
		}
		slot = s;
	}
	return slot;
}

// The slot the block takes in `program`, one of the family's programs, or -1.
export function slotIn(this family: AppMaterialFamily, program: int32): int32 {
	for (let k = 0; k < (family.rows.length as int32); k++) {
		if (family.programs[k] == program) { return addedSlot(family, k); }
	}
	return -1;
}

// The slot the app reserves the block at: the first row's that reads it.
export function blockSlot(this family: AppMaterialFamily): int32 {
	for (let k = 0; k < (family.rows.length as int32); k++) {
		const slot: int32 = addedSlot(family, k);
		if (slot >= 0) { return slot; }
	}
	stop("appMaterial " + family.name + ": its segments add no uniform block");
}

// The view slots `program`, one of the family's programs, reads the segments' textures at, by
// declaration order; -1 for a texture it does not read.
export function viewsIn(this family: AppMaterialFamily, program: int32): Vec<int32> {
	return family.views[family.placeOf(program)];
}

export function samplersIn(this family: AppMaterialFamily, program: int32): Vec<int32> {
	return family.samplers[family.placeOf(program)];
}

function placeOf(this family: AppMaterialFamily, program: int32): int32 {
	for (let k = 0; k < (family.programs.length as int32); k++) {
		if (family.programs[k] == program) { return k; }
	}
	stop("appMaterial " + family.name + " has no program " + String(program));
}

// How many textures the segments add, the count a material names with withSegmentTextures.
export function textureCount(this family: AppMaterialFamily): int32 {
	return family.views.length == 0 ? 0 : family.views[0].length as int32;
}

export function samplerCount(this family: AppMaterialFamily): int32 {
	return family.samplers.length == 0 ? 0 : family.samplers[0].length as int32;
}

// The door program the family draws stock row `row` with, or -1 when the family did not name it.
export function programFor(this family: AppMaterialFamily, row: int32): int32 {
	for (let k = 0; k < (family.rows.length as int32); k++) {
		if (family.rows[k] == row) { return family.programs[k]; }
	}
	return -1;
}

const SHADOW_FEATURES: string[] = ["SHADOWED", "SHADOW_PCF5"];

function apartFromShadow(row: ProgramRow): string {
	return [row.source, row.vertex, row.fragment, String(row.needsVertexStorage)]
		.concat(row.features.filter((f) => !SHADOW_FEATURES.includes(f))).join(" ");
}

// `rowNames` and the rows a frame may draw them as. The frame, not the material, says whether the
// sun has a map and how it is sampled (drawnIn), as Heaps' DirShadow sets SAMPLING_MODE and
// Godot's scene its shadow specializations, so a receiving row brings its shadow siblings.
export function rowsDrawnFor(rowNames: string[]): Result<string[], string> {
	const drawn = rowNames.slice(0);
	const kinds: string[] = [];
	for (const rowName of rowNames) {
		const at = rowIndexOf(rowName);
		if (at < 0) { return Result.err("programKeys.txt has no row '" + rowName + "'"); }
		const row = try programRow(at);
		if (row.features.includes("SHADOWED")) { kinds.push(apartFromShadow(row)); }
	}
	if (kinds.length == 0) { return Result.ok(drawn); }
	for (let k = 0; k < PROGRAM_IR_ROWS.length; k++) {
		const row = try programRow(k as int32);
		if (!drawn.includes(row.name) && kinds.includes(apartFromShadow(row))) { drawn.push(row.name); }
	}
	return Result.ok(drawn);
}

// What a row links before the app's segments: its stages, its features and Void's own segments.
export struct RowStages {
	vertexText: string;
	fragmentText: string;
	features: string[];
	effects: string[];
	needsVertexStorage: boolean;
}

export function rowStages(rowName: string): Result<RowStages, string> {
	const at = rowIndexOf(rowName);
	if (at < 0) { return Result.err("programKeys.txt has no row '" + rowName + "'"); }
	const row = try programRow(at);
	const vertexText = stageText(row.source, row.vertex);
	const fragmentText = stageText(row.source, row.fragment);
	if (vertexText === null || fragmentText === null) {
		return Result.err("row '" + rowName + "' has no stage text");
	}
	return Result.ok({
		vertexText: vertexText, fragmentText: fragmentText, features: row.features,
		effects: programEffects(row.source, row.fragment, row.features),
		needsVertexStorage: row.needsVertexStorage,
	});
}

function textNode(value: string, at: Node): Node {
	return createNodeAt(NodeKind.StringLiteral, { value: value }, at.location);
}

// appMaterial(name, ["lit", "skinLit", ...], [segment, ...]) declares `name`, an
// AppMaterialFamily: each named row of programKeys.txt linked with Void's own segments for that
// row and then the app's, printed and compiled for this build's target as materialProgram is.
export macro appMaterial(name: Node, rows: Node, effects: Node): Node {
	if (name.kind != NodeKind.Identifier) {
		error("appMaterial: the first argument names the family it declares", name);
	}
	if (rows.kind != NodeKind.ArrayLiteral || rows.elements.length == 0) {
		error("appMaterial: the second argument lists the program rows it draws in", rows);
	}
	if (effects.kind != NodeKind.ArrayLiteral) {
		error("appMaterial: the third argument is an array of segments", effects);
	}
	const build = bindSym("shaderBuild");
	const segment = bindSym("glslSegmentIr");
	const family = bindSym("appMaterialFamily");
	if (build == null || segment == null || family == null) {
		error("appMaterial: a function it expands to is not in scope", name);
	}
	const drawn = rowsDrawnFor(rows.elements.map((row) => stringValue(row)));
	if (!drawn.ok) { error("appMaterial '" + name.name + "': " + drawn.error, rows); }
	const declarations: Node[] = [];
	const rowNames: Node[] = [];
	const modules: Node[] = [];
	for (let k = 0; k < drawn.value.length; k++) {
		const rowName = drawn.value[k];
		const at = k < rows.elements.length ? rows.elements[k] : rows;
		const stages = rowStages(rowName);
		if (!stages.ok) {
			error("appMaterial '" + name.name + "': " + stages.error, at);
		}
		const row = stages.value;
		if (row.needsVertexStorage) {
			error("appMaterial '" + name.name + "': row '" + rowName + "' needs VERTEX_STORAGE, " +
				"which an app family does not draw yet", at);
		}
		const segments: Node[] = [];
		for (const own of row.effects) { segments.push(textNode(own, at)); }
		for (const e of effects.elements) {
			segments.push(createNodeAt(NodeKind.CallExpr,
				{ callee: segment, arguments: [e] }, e.location));
		}
		const moduleName = name.name + "Row" + String(k);
		declarations.push(createNodeAt(NodeKind.VariableDecl, {
			declName: moduleName,
			declType: "",
			initializer: createNodeAt(NodeKind.CallExpr, {
				callee: build,
				arguments: [
					textNode(name.name + "." + rowName, name),
					textNode(row.vertexText, name),
					textNode(row.fragmentText, name),
					textNode("", name),
					textNode("segmentModule", name),
					createNodeAt(NodeKind.ArrayLiteral, { elements: segments }, effects.location),
					textNode(row.features.join(":"), name),
				],
			}, name.location),
			declKind: DeclKind.Const,
			nameLocation: name.location,
		}, name.location));
		rowNames.push(textNode(rowName, at));
		modules.push(createNodeAt(NodeKind.Identifier, { name: moduleName }, name.location));
	}
	declarations.push(createNodeAt(NodeKind.VariableDecl, {
		declName: name.name,
		declType: "",
		initializer: createNodeAt(NodeKind.CallExpr, {
			callee: family,
			arguments: [
				textNode(name.name, name),
				createNodeAt(NodeKind.ArrayLiteral, { elements: rowNames }, rows.location),
				createNodeAt(NodeKind.ArrayLiteral, { elements: modules }, rows.location),
			],
		}, name.location),
		declKind: DeclKind.Const,
		nameLocation: name.location,
	}, name.location));
	return createNodeAt(NodeKind.SpliceMany, { spliceNodes: declarations }, name.location);
}
