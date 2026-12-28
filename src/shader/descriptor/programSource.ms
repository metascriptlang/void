import { ShaderModule } from "../ir";
import { robust } from "../robust";
import { BindingSlot, ShaderTarget, bindingSlots } from "../layout";
import { GlslTarget, printGlsl } from "../printGlsl";
import { printHlsl } from "../printHlsl";
import { printMsl } from "../printMsl";
import { printSpirv } from "../printSpirv";
import { printWgsl } from "../printWgsl";
import { Reflection, reflectCompute, reflectProgram } from "../reflect";

function entryPointOf(target: ShaderTarget): string {
	return target == ShaderTarget.Msl ? "main0" : "main";
}

function programEntries(m: ShaderModule): int32[] {
	let out: int32[] = [];
	for (let i = 0; i < m.entries.length; i++) { out.push(i); }
	return out;
}

function stageText(m: ShaderModule, entry: int32, target: ShaderTarget, slots: BindingSlot[]):
	Result<string, string> {
	return match (target) {
		ShaderTarget.Hlsl5 => printHlsl(m, entry, slots),
		ShaderTarget.Wgsl => printWgsl(m, entry, slots),
		ShaderTarget.Glsl430 => printGlsl(m, entry, slots, GlslTarget.Glsl430),
		ShaderTarget.Glsl300es => printGlsl(m, entry, slots, GlslTarget.Glsl300es),
		ShaderTarget.Msl => printMsl(m, entry, slots),
		ShaderTarget.Spirv => Result.err("a SPIR-V stage is words, not text; use stageWords"),
	};
}

export function stageSource(m: ShaderModule, entry: int32, target: ShaderTarget):
	Result<string, string> {
	const slots = try bindingSlots(m, programEntries(m), target);
	return stageText(robust(m), entry, target, slots);
}

export function stageWords(m: ShaderModule, entry: int32): Result<uint32[], string> {
	const slots = try bindingSlots(m, programEntries(m), ShaderTarget.Spirv);
	return printSpirv(robust(m), entry, slots);
}

export struct ProgramSource {
	reflection: Reflection;
	vertexCode: string;
	fragmentCode: string;
	computeCode: string;
	vertexWords: uint32[];
	fragmentWords: uint32[];
	computeWords: uint32[];
	entryPoint: string;
	refusal: string;
}

struct ProgramStage {
	code: string;
	words: uint32[];
}

function programStage(m: ShaderModule, entry: int32, target: ShaderTarget, slots: BindingSlot[]):
	Result<ProgramStage, string> {
	if (target == ShaderTarget.Spirv) {
		return Result.ok({ code: "", words: try printSpirv(m, entry, slots) });
	}
	return Result.ok({ code: try stageText(m, entry, target, slots), words: [] });
}

function stageAt(stages: ProgramStage[], i: int32): ProgramStage {
	return i < stages.length ? stages[i] : { code: "", words: [] };
}

export function programSource(m: ShaderModule, target: ShaderTarget):
	Result<ProgramSource, string> {
	const compute = m.entries.length == 1;
	const reflection = compute ? try reflectCompute(m, 0, target) :
		try reflectProgram(m, 0, 1, target);
	const slots = try bindingSlots(m, programEntries(m), target);
	const clamped = robust(m);
	let stages: ProgramStage[] = [];
	let refusal = "";
	for (let i = 0; i < (compute ? 1 : 2) && refusal == ""; i++) {
		const stage = programStage(clamped, i, target, slots);
		if (stage.ok) { stages.push(stage.value); } else { refusal = stage.error; }
	}
	if (refusal != "") { stages = []; }
	const first = stageAt(stages, 0);
	const second = stageAt(stages, 1);
	const out: ProgramSource = {
		reflection: reflection,
		vertexCode: compute ? "" : first.code,
		fragmentCode: second.code,
		computeCode: compute ? first.code : "",
		vertexWords: compute ? [] : first.words,
		fragmentWords: second.words,
		computeWords: compute ? first.words : [],
		entryPoint: entryPointOf(target),
		refusal: refusal,
	};
	return Result.ok(out);
}

// A program that needs vertex storage has no GLSL ES 3.00 print: its bindings come from the GLSL
// 4.30 print and the refusal stays in `refusal`, with no code.
export function programSourceOrAbsent(m: ShaderModule, target: ShaderTarget,
	needsVertexStorage: boolean): Result<ProgramSource, string> {
	const fresh = programSource(m, target);
	if (fresh.ok) { return fresh; }
	if (!needsVertexStorage || target != ShaderTarget.Glsl300es ||
		!fresh.error.includes("no storage")) {
		return fresh;
	}
	const bindings = try programSource(m, ShaderTarget.Glsl430);
	return Result.ok({
		...bindings, vertexCode: "", fragmentCode: "", computeCode: "", vertexWords: [],
		fragmentWords: [], computeWords: [], refusal: fresh.error,
	});
}

export function isComputeSource(s: ProgramSource): boolean {
	return s.computeCode != "" || s.computeWords.length > 0 || s.reflection.workgroupSize[0] > 0;
}
