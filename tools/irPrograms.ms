// Usage: msc run tools/irPrograms.ms -- <out dir> <dxbc cache dir> <metallib cache dir>
//   [--fxc <fxc path>] [--share <k>/<n>]

import { Buffer } from "std/core/buffer";
import { sha256 } from "std/crypto/sha256";
import { mkdir, readFile, readFileBytes, writeFile, writeFileBytes } from "std/fs";
import { argv, exit } from "std/process";
import { glslComputeIr, glslIr, glslLinkedIr } from "../src/shader/emit";
import {
	ProgramSource,
	TWO_BACKEND_CONDITION,
	armCondition,
	attributeSource,
	bindingFields,
	bindingSource,
	computeModule,
	descriptorSource,
	isComputeSource,
	programSourceOrAbsent,
	quotedSource,
	targetArms,
	wordsBase64,
} from "../src/shader/descriptor";
import { ROW_ABSENT, ROW_READS_INSTANCE_INDEX, ROW_READS_VERTEX_INDEX } from "../src/shader/moduleTable";
import { dxbcKey, dxbcStage } from "../src/shader/dxbcCache";
import { zstdDecode } from "../src/assets/zstd";
import { zstdStage } from "../src/shader/zstdCache";
import { metalFlags, metallibKey, metallibStage } from "../src/shader/metallibCache";
import { irFromText } from "../src/shader/irText";
import { linkedProgram } from "../src/shader/link";
import { specializedStage } from "../src/shader/openFeatures";
import { programEffects } from "../src/void3d/programEffects";
import { fullscreenVs } from "../src/void3d/post3d";
import { PROGRAM_STAGES } from "../src/void3d/programStages";
import { ResourceKind, ShaderModule, ShaderStage } from "../src/shader/ir";
import {
	ShaderTarget,
	blockMembers as blockMemberTable,
	uniformBlockLayout,
} from "../src/shader/layout";
import { printGlsl450 } from "../src/shader/printGlsl450";
import { timestampsToNanoseconds } from "../src/webgpu/timestampShader";
import {
	blurFs,
	blurVs,
	fs,
	plainFs,
	plainVs,
	projectiveFs,
	projectiveVs,
	spriteFs,
	spriteMultiFs,
	spriteMultiPlainFs,
	spriteMultiPlainVs,
	spriteMultiVs,
	spritePlainFs,
	spritePlainVs,
	spriteVs,
	uiFs,
	uiPlainFs,
	uiPlainVs,
	boxInsideFs,
	boxInsideVs,
	uiVs,
	vs,
} from "../src/void2d/shader2d";
import { gpuCopyFs } from "../tests/integration/gpuCopyShader";

const STAGES: string[][] = PROGRAM_STAGES.concat([
	["VOID2D", "vs", glslIr(vs)],
	["VOID2D", "fs", glslLinkedIr(fs, vs)],
	["VOID2D", "spriteVs", glslIr(spriteVs)],
	["VOID2D", "spriteFs", glslLinkedIr(spriteFs, spriteVs)],
	["VOID2D", "spriteMultiVs", glslIr(spriteMultiVs)],
	["VOID2D", "spriteMultiFs", glslLinkedIr(spriteMultiFs, spriteMultiVs)],
	["VOID2D", "uiVs", glslIr(uiVs)],
	["VOID2D", "uiFs", glslLinkedIr(uiFs, uiVs)],
	["VOID2D", "plainVs", glslIr(plainVs)],
	["VOID2D", "plainFs", glslLinkedIr(plainFs, plainVs)],
	["VOID2D", "spritePlainVs", glslIr(spritePlainVs)],
	["VOID2D", "spritePlainFs", glslLinkedIr(spritePlainFs, spritePlainVs)],
	["VOID2D", "spriteMultiPlainVs", glslIr(spriteMultiPlainVs)],
	["VOID2D", "spriteMultiPlainFs", glslLinkedIr(spriteMultiPlainFs, spriteMultiPlainVs)],
	["VOID2D", "uiPlainVs", glslIr(uiPlainVs)],
	["VOID2D", "uiPlainFs", glslLinkedIr(uiPlainFs, uiPlainVs)],
	["VOID2D", "projectiveVs", glslIr(projectiveVs)],
	["VOID2D", "projectiveFs", glslLinkedIr(projectiveFs, projectiveVs)],
	["VOID2D", "boxInsideVs", glslIr(boxInsideVs)],
	["VOID2D", "boxInsideFs", glslLinkedIr(boxInsideFs, boxInsideVs)],
	["VOID2D", "blurVs", glslIr(blurVs)],
	["VOID2D", "blurFs", glslLinkedIr(blurFs, blurVs)],
	["GPU_COPY", "gpuCopyVs", glslIr(fullscreenVs)],
	["GPU_COPY", "gpuCopyFs", glslIr(gpuCopyFs)],
]);

const ARMS = targetArms();

function stageFiles(language: string): string[] {
	return match (language) {
		"spirv" => [".vs.spv", ".fs.spv"],
		"wgsl" => [".vs.wgsl", ".fs.wgsl"],
		"glsl300es" => [".es.vert", ".es.frag"],
		"glsl430" => [".430.vert", ".430.frag"],
		"hlsl5" => [".vs.hlsl", ".ps.hlsl"],
		"metal_ios" | "metal_macos" => ["." + language + ".vs.metal", "." + language + ".fs.metal"],
		_ => { fail("no stage files for " + language); },
	};
}

function computeFile(language: string): string {
	return match (language) {
		"spirv" => ".cs.spv",
		"wgsl" => ".cs.wgsl",
		"glsl430" => ".430.comp",
		"hlsl5" => ".cs.hlsl",
		"metal_ios" | "metal_macos" => "." + language + ".cs.metal",
		_ => { fail("no compute stage file for " + language); },
	};
}

function fail(message: string): never {
	console.error("irPrograms: " + message);
	exit(1);
}

function stageText(source: string, name: string): string {
	for (const stage of STAGES) {
		if (stage[0] == source && stage[1] == name) { return stage[2]; }
	}
	fail("no " + source + " stage '" + name + "'");
}

class Program {
	name: string = "";
	source: string = "";
	vertex: string = "";
	fragment: string = "";
	features: string[] = [];
	layout: string = "";
	needsVertexStorage: boolean = false;
	compute: string = "";
	// A lit forward row, drawn without the light code a frame's lights do not need
	// (drawnKeys.ms forFrameLights).
	frameLit: boolean = false;
}

function lines(path: string): string[] {
	const text = readFile(path);
	if (!text.ok) { fail("cannot read " + path); }
	return text.value.replaceAll("\r", "").split("\n");
}

function keyedPrograms(): Program[] {
	let out: Program[] = [];
	for (const line of lines("src/void3d/programKeys.txt")) {
		const columns = line.trim().split(" ").filter((c) => c != "");
		if (columns.length == 0 || columns[0].startsWith("#")) { continue; }
		if (columns.length != 7 && !(columns.length == 8 && columns[7] == "VERTEX_STORAGE")) {
			fail("programKeys.txt: row " + columns[0] + " is not seven columns and an optional " +
				"VERTEX_STORAGE");
		}
		let program = new Program();
		program.name = columns[0];
		program.source = columns[2] == "PIXEL_ART" ? "PIXEL_ART" : "CORE";
		program.features = columns[3] == "-" ? [] : columns[3].split(":");
		program.vertex = columns[4];
		program.fragment = columns[5];
		program.layout = columns[6];
		program.needsVertexStorage = columns.length == 8;
		program.frameLit = columns[2] == "CORE" &&
			(columns[1] == "LIT" || columns[1] == "LIT_TEXTURED" || columns[1] == "LIT_RESIDENT");
		out.push(program);
	}
	return out;
}

const VOID2D_PROGRAMS: string[][] = [
	["blur", "blurVs", "blurFs"],
	["sprite", "spriteVs", "spriteFs"],
	["spriteMulti", "spriteMultiVs", "spriteMultiFs"],
	["ui", "uiVs", "uiFs"],
	["void2d", "vs", "fs"],
	["void2dPlain", "plainVs", "plainFs"],
	["spritePlain", "spritePlainVs", "spritePlainFs"],
	["spriteMultiPlain", "spriteMultiPlainVs", "spriteMultiPlainFs"],
	["uiPlain", "uiPlainVs", "uiPlainFs"],
	["void2dProjective", "projectiveVs", "projectiveFs"],
	["boxInside", "boxInsideVs", "boxInsideFs"],
];
const GPU_COPY_PROGRAMS: string[][] = [["gpuCopy", "gpuCopyVs", "gpuCopyFs"]];

function timestampPrograms(): Program[] {
	let program = new Program();
	program.name = "timestampsToNanoseconds";
	program.source = "TIMESTAMP";
	program.compute = glslComputeIr(timestampsToNanoseconds, [8, 1, 1]);
	return [program];
}

function listedPrograms(rows: string[][], source: string): Program[] {
	return rows.map((row) => {
		let program = new Program();
		program.name = row[0];
		program.source = source;
		program.vertex = row[1];
		program.fragment = row[2];
		return program;
	});
}

function parsed(text: string, what: string): ShaderModule {
	const result = irFromText(text);
	if (!result.ok) { fail(what + ": " + result.error); }
	return result.value;
}

function shdcText(source: string, programs: Program[]): string {
	let out = "";
	for (const stage of STAGES) {
		if (stage[0] != source) { continue; }
		const shaderModule = parsed(stage[2], source + " " + stage[1]);
		const kind = shaderModule.entries[0].stage == ShaderStage.Vertex ? "@vs " : "@fs ";
		out += kind + stage[1] + "\n" + printGlsl450(shaderModule) + "@end\n\n";
	}
	for (const program of programs) {
		out += "@program " + program.name + " " + program.vertex + " " + program.fragment + "\n";
	}
	return out;
}

function effectsOf(program: Program): string[] {
	return programEffects(program.source, program.fragment, program.features);
}

function linkedModule(program: Program, specialized: boolean = false): ShaderModule {
	if (program.compute != "") {
		const kernel = computeModule(program.compute, []);
		if (!kernel.ok) { fail(program.name + ": " + kernel.error); }
		return kernel.value;
	}
	let texts: string[] = [
		stageText(program.source, program.vertex), stageText(program.source, program.fragment),
	];
	if (specialized) {
		texts = texts.map((text) => {
			const own = specializedStage(text, ["NO_RECORD_MAPS", "POINT_LIGHTS_ONLY"]);
			if (!own.ok) { fail(program.name + ": " + own.error); }
			return own.value;
		});
	}
	const result = linkedProgram(
		texts[0],
		texts[1],
		program.features,
		effectsOf(program),
	);
	if (!result.ok) { fail(program.name + ": " + result.error); }
	return result.value;
}

function blockMembers(program: Program, block: string): string[] {
	const shaderModule = linkedModule(program);
	const resources = shaderModule.resources;
	for (let resourceIndex = 0; resourceIndex < resources.length; resourceIndex++) {
		const resource = resources[resourceIndex];
		if (resource.kind != ResourceKind.UniformBlock || resource.name != block) { continue; }
		const members = blockMemberTable(shaderModule, resourceIndex);
		if (!members.ok) { fail(program.name + ": " + members.error); }
		return members.value.map((member) => member.name + "@" + String(member.offset * 4));
	}
	fail(program.name + " has no uniform block " + block);
}

function memberFunction(
	shaderModule: ShaderModule,
	resourceIndex: int32,
	program: Program,
): string {
	const block = shaderModule.resources[resourceIndex].name;
	const members = blockMemberTable(shaderModule, resourceIndex);
	if (!members.ok) { fail(program.name + ": " + members.error); }
	let rows = "";
	for (const member of members.value) {
		rows += "\t\t{ block: " + quotedSource(block) + ", name: " + quotedSource(member.name) +
			", offset: " + String(member.offset) + ", count: " + String(member.count) + " },\n";
	}
	return "export function " + block + "Members(): BlockMember[] {\n\treturn [\n" + rows +
		"\t];\n}\n";
}

// One function per uniform block, once however many programs hold it: the same block name must
// have the same members everywhere, or the table would say two things.
function collectMembers(tables: Map<string, string>, owners: Map<string, string>,
	shaderModule: ShaderModule, program: Program): void {
	for (let i = 0; i < shaderModule.resources.length; i++) {
		const resource = shaderModule.resources[i];
		if (resource.kind != ResourceKind.UniformBlock) { continue; }
		const text = memberFunction(shaderModule, i, program);
		const held = tables.get(resource.name);
		if (held === undefined) {
			tables.set(resource.name, text);
			owners.set(resource.name, program.name);
		} else if (held != text) {
			fail(program.name + " lays out " + resource.name + " differently from " +
				(owners.get(resource.name) ?? ""));
		}
	}
}

function checkFeaturesRead(program: Program): void {
	const vertexText = stageText(program.source, program.vertex);
	const fragmentText = stageText(program.source, program.fragment);
	const lines = (printGlsl450(parsed(vertexText, program.vertex)) +
		printGlsl450(parsed(fragmentText, program.fragment))).split("\n");
	const effects = effectsOf(program).map((text) => parsed(text, program.name + " effect"));
	for (const feature of program.features) {
		const read = lines.some((line) => line == "#ifdef " + feature ||
			(line.startsWith("#if ") && line.includes("defined(" + feature + ")"))) ||
			effects.some((effect) => effect.features.includes(feature));
		if (!read) {
			fail("programKeys.txt: row " + program.name + " asks for " + feature + ", which " +
				program.vertex + ", " + program.fragment + " and its effects never read");
		}
	}
}

function programNamed(programs: Program[], name: string): Program {
	for (const program of programs) {
		if (program.name == name) { return program; }
	}
	fail("programKeys.txt has no row " + name);
}

function checkBlockHead(programs: Program[]): void {
	const caster = blockMembers(programNamed(programs, "shadowLitTexturedDissolve"),
		"movingMaterialParams");
	const emissive = blockMembers(programNamed(programs, "litTexturedDissolveEmissive"),
		"movingEmissiveMaterialParams");
	const head = caster.length > 0 ? Number(caster[caster.length - 1].split("@")[1]) + 16 : 0;
	const expected = caster.concat(["emissive@" + String(head)]);
	if (emissive.join(" ") != expected.join(" ")) {
		fail("movingEmissiveMaterialParams (" + emissive.join(" ") +
			") must be movingMaterialParams (" + caster.join(" ") + ") and then emissive");
	}
}

class Counts {
	programs: int32 = 0;
	printed: int32 = 0;
}

// One of `shares` processes that compile the missing blobs of a print side by side, each the keys of
// its own share and nothing else; the print that follows them finds the blobs and writes the modules.
let share: int32 = 0;
let shares: int32 = 1;

function inShare(key: string): boolean {
	if (shares == 1) { return true; }
	let sum: int32 = 0;
	for (let i = 0; i < 8; i++) { sum += key.charCodeAt(i) as int32; }
	return sum % shares == share;
}

function keep(path: string, text: string): void {
	if (shares > 1) { return; }
	if (!writeFile(path, text).ok) { fail("cannot write " + path); }
}

let stages: string = "out/irPrograms";

function keepStage(name: string, language: string, words: uint32[], code: string): void {
	if (shares > 1) { return; }
	const path = `${stages}/${name}`;
	if (language != "spirv") { keep(path, code); return; }
	if (!writeFileBytes(path, spirvFile(words)).ok) { fail("cannot write " + path); }
}

class Agreement {
	layoutSlots: Map<string, string> = new Map();
	layoutOwner: Map<string, string> = new Map();
	blockShape: Map<string, string> = new Map();
	blockOwner: Map<string, string> = new Map();
}

function agree(
	agreement: Agreement,
	program: Program,
	shaderModule: ShaderModule,
	glsl430: ProgramSource,
): void {
	let attributes: string[] = [];
	for (const attribute of glsl430.reflection.attributes) {
		attributes.push((attribute.nativeName ?? "") + "@" + String(attribute.location));
	}
	attributes.sort();
	const slots = attributes.join(" ");
	const layoutSlots = agreement.layoutSlots.get(program.layout);
	if (layoutSlots === undefined) {
		agreement.layoutSlots.set(program.layout, slots);
		agreement.layoutOwner.set(program.layout, program.name);
	} else if (layoutSlots != slots) {
		fail(program.name + " reads layout " + program.layout + " as " + slots + ", " +
			(agreement.layoutOwner.get(program.layout) ?? "") + " as " + layoutSlots);
	}
	for (let resourceIndex = 0; resourceIndex < shaderModule.resources.length; resourceIndex++) {
		const resource = shaderModule.resources[resourceIndex];
		if (resource.kind != ResourceKind.UniformBlock) { continue; }
		const layout = uniformBlockLayout(shaderModule, resourceIndex);
		if (!layout.ok) { fail(program.name + ": " + layout.error); }
		const shape = String(layout.value.size) + " bytes at slot " + String(resource.binding);
		const held = agreement.blockShape.get(resource.name);
		if (held === undefined) {
			agreement.blockShape.set(resource.name, shape);
			agreement.blockOwner.set(resource.name, program.name);
		} else if (held != shape) {
			fail(program.name + " declares " + resource.name + " as " + shape + ", " +
				(agreement.blockOwner.get(resource.name) ?? "") + " as " + held);
		}
	}
}

class Dxbc {
	cache: string = "";
	fresh: string = "";
	fxc: string = "";
	used: string[] = [];
	compiled: int32 = 0;
	missed: int32 = 0;
}

function blobReference(constants: Map<string, string>, prefix: string, key: string,
	path: string): string {
	if (!constants.has(key)) {
		const blob = readFileBytes(path);
		if (!blob.ok) { fail("cannot read " + path); }
		constants.set(key, blob.value.toBase64());
	}
	return "shaderBytecodeFromBase64(" + prefix + key + ")";
}

function bytecodeOf(
	dxbc: Dxbc,
	constants: Map<string, string>,
	code: string,
	profile: string,
	entry: string,
	what: string,
): string {
	if (!inShare(dxbcKey(profile, entry, code))) { return "[]"; }
	const stage = dxbcStage(dxbc.cache, dxbc.fresh, dxbc.fxc, profile, entry, code);
	if (stage.error != "") { fail(what + ": " + stage.error); }
	const key = stage.key;
	if (stage.path == "") {
		dxbc.missed++;
		console.log("dxbc miss " + what + " " + key + ": no fxc");
		return "[]";
	}
	if (stage.compiled) { dxbc.compiled++; }
	const path = stage.path;
	if (!dxbc.used.includes(key)) { dxbc.used.push(key); }
	return blobReference(constants, "DXBC_", key, path);
}

class Frames {
	cache: string = "src/shader/zstd";
	fresh: string = "";
	used: string[] = [];
}

class Metallib {
	cache: string = "";
	fresh: string = "";
	used: string[] = [];
	compiled: int32 = 0;
	missed: int32 = 0;
}

function metallibOf(
	m: Metallib,
	constants: Map<string, string>,
	language: string,
	code: string,
	entry: string,
	what: string,
): string {
	if (!inShare(metallibKey(language, entry, code))) { return "[]"; }
	const stage = metallibStage(m.cache, m.fresh, language, entry, code);
	if (stage.error != "") { fail(what + ": " + stage.error); }
	if (stage.path == "") {
		m.missed++;
		console.log("metallib miss " + what + " " + stage.key + ": no " + stage.missing);
		return "[]";
	}
	if (stage.compiled) { m.compiled++; }
	if (!m.used.includes(stage.key)) { m.used.push(stage.key); }
	return blobReference(constants, "METALLIB_", stage.key, stage.path);
}

function hlslProfile(stage: string): string {
	if (stage == "vertex") { return "vs_5_0"; }
	if (stage == "fragment") { return "ps_5_0"; }
	if (stage == "compute") { return "cs_5_0"; }
	fail("no HLSL profile for stage " + stage);
}

function stageBytecode(
	blobOf: (code: string, stage: string, entry: string, what: string) => string,
	source: ProgramSource,
	name: string,
): string[] {
	const entry = source.entryPoint;
	if (isComputeSource(source)) {
		return [blobOf(source.computeCode, "compute", entry, name + " compute")];
	}
	return [
		blobOf(source.vertexCode, "vertex", entry, name + " vertex"),
		blobOf(source.fragmentCode, "fragment", entry, name + " fragment"),
	];
}

function spirvReference(constants: Map<string, string>, words: uint32[]): string {
	const base64 = wordsBase64(words);
	const key = sha256(base64.asBytes()).toHex();
	constants.set(key, base64);
	return "shaderBytecodeFromBase64(SPIRV_" + key + ")";
}

function spirvBytecode(constants: Map<string, string>, source: ProgramSource): string[] {
	if (isComputeSource(source)) { return [spirvReference(constants, source.computeWords)]; }
	return [
		spirvReference(constants, source.vertexWords),
		spirvReference(constants, source.fragmentWords),
	];
}

function blobPrefix(language: string): string {
	if (language == "hlsl5") { return "DXBC_"; }
	if (language == "spirv") { return "SPIRV_"; }
	if (language == "metal_ios" || language == "metal_macos") { return "METALLIB_"; }
	fail("no blob prefix for " + language);
}

function spirvFile(words: uint32[]): Buffer {
	return Buffer.fromString(wordsBase64(words), "base64");
}

function textShared(texts: Map<string, string>, code: string, bytecode: string,
	keepSource: boolean): string {
	if (bytecode != "[]" && !keepSource) { return quotedSource(""); }
	const key = sha256(code.asBytes()).toHex();
	texts.set(key, quotedSource(code));
	return "TEXT_" + key;
}

function sourceOrAbsent(program: Program, language: string, m: ShaderModule, target: ShaderTarget):
	ProgramSource {
	const fresh = programSourceOrAbsent(m, target, program.needsVertexStorage);
	if (!fresh.ok && program.compute != "" && target == ShaderTarget.Glsl300es) {
		const bindings = programSourceOrAbsent(m, ShaderTarget.Glsl430, false);
		if (!bindings.ok) { fail(program.name + " glsl430: " + bindings.error); }
		return { ...bindings.value, computeCode: "", computeWords: [], refusal: fresh.error };
	}
	if (!fresh.ok) { fail(program.name + " " + language + ": " + fresh.error); }
	return fresh.value;
}

// A target's arm lives in `<stem>/<armFile>.ms` beside the module, so no generated file holds
// every target's blobs at once and a build parses only its own target's arm.
function armFile(language: string): string {
	return match (language) {
		"metal_ios" => "metalIos",
		"metal_macos" => "metalMacos",
		_ => language,
	};
}

function dedented(text: string): string {
	return text.split("\n").map((line) => line.startsWith("\t") ? line.slice(1) : line).join("\n");
}

// The languages whose backend compiles while running, so a lit row can leave light code out per
// frame (gpu3d/programs.ms).
function linksWhileRunning(language: string): boolean {
	return language == "spirv" || language == "glsl300es" || language == "glsl430";
}

function moduleText(
	programs: Program[],
	stem: string,
	typesPath: string,
	dispatcher: string,
	counts: Counts,
	dxbc: Dxbc,
	metallib: Metallib,
	arms: Map<string, string>,
	stockDir: string,
	reflected: boolean,
	frames: Frames,
): string {
	let sources: ProgramSource[][] = [];
	let agreement = new Agreement();
	let memberTables: Map<string, string> = new Map();
	let memberOwners: Map<string, string> = new Map();
	for (const program of programs) {
		const shaderModule = linkedModule(program);
		collectMembers(memberTables, memberOwners, shaderModule, program);
		counts.programs++;
		let row: ProgramSource[] = [];
		for (let a = 0; a < ARMS.length; a++) {
			const language = ARMS[a].language;
			const earlier = ARMS.findIndex((other) => other.target == ARMS[a].target);
			const printed = earlier < a ? row[earlier] :
				sourceOrAbsent(program, language, shaderModule, ARMS[a].target);
			const withoutStorage: boolean = (program.needsVertexStorage || program.compute != "") &&
				ARMS[a].target == ShaderTarget.Glsl300es && printed.refusal != "";
			if (printed.refusal != "" && !withoutStorage) {
				fail(program.name + " " + language + ": " + printed.refusal);
			}
			if (!withoutStorage && program.compute != "") {
				keepStage(program.name + computeFile(language), language, printed.computeWords, printed.computeCode);
				counts.printed += 1;
			} else if (!withoutStorage) {
				const files = stageFiles(language);
				keepStage(program.name + files[0], language, printed.vertexWords, printed.vertexCode);
				keepStage(program.name + files[1], language, printed.fragmentWords, printed.fragmentCode);
				counts.printed += 2;
			}
			row.push(printed);
		}
		if (program.layout != "") {
			const glsl430 = ARMS.findIndex((a) => a.language == "glsl430");
			agree(agreement, program, shaderModule, row[glsl430]);
		}
		sources.push(row);
	}
	// The lit rows as the arms that compile while running hold them: the light code a frame may
	// not need stands behind specialization constants.
	let specialized: Map<string, ShaderModule> = new Map();
	if (dispatcher != "") {
		for (const program of programs) {
			if (program.frameLit) { specialized.set(program.name, linkedModule(program, true)); }
		}
	}
	let text = "// Generated by tools/irPrograms.ms from the shader IR; do not edit.\n\n";
	if (dispatcher != "") {
		text += "import { GPUShaderModuleDescriptor } from \"" + typesPath + "\";\n" +
			"import { irProgramModule } from \"./programIr.ms\";\n";
	}
	let memberText = "";
	for (const [_block, table] of memberTables) { memberText += "\n" + table; }
	if (memberText != "") {
		text += "import { BlockMember } from \"" +
			typesPath.replace("webgpu/types.ms", "shader/blockMember.ms") + "\";\n" + memberText;
	}
	const keyed = dispatcher != "";
	if (keyed) {
		const reflections = ARMS.filter((a) => webArm(a.anyOfAll) != "").map((a) =>
			"when (" + webArm(a.anyOfAll) + ") {\n\t\texport {\n\t\t\t" + dispatcher + "Reflection,\n\t\t} from \"./" +
			stem + "/" + armFile(a.language) + "Reflection.ms\";\n\t}");
		text += "\nwhen (webgpu || webgl2) {\n" +
			"\texport function " + dispatcher + "(index: int32): GPUShaderModuleDescriptor {\n" +
			"\t\treturn irProgramModule(index);\n\t}\n\t" + reflections.join(" else ") +
			"\n}\n";
	}
	// A keyed program reaches a native build through the row that is registered (stockRows.ms),
	// from its stage files, so no module holds the keyed table.
	if (!keyed) {
		const chosen = programs.map((program) => "\n\texport function " + program.name +
			"ShaderModule(): GPUShaderModuleDescriptor {\n\t\treturn runningVulkan() ? vulkanArm." +
			program.name + "ShaderModule() : glesArm." + program.name + "ShaderModule();\n\t}\n" +
			(reflected ? "\n\texport function " + program.name +
				"ShaderReflection(): GPUShaderModuleDescriptor {\n\t\treturn runningVulkan() ? vulkanArm." +
				program.name + "ShaderReflection() : glesArm." + program.name +
				"ShaderReflection();\n\t}\n" : ""));
		function backends(suffix: string): string {
			return "\timport * as vulkanArm from \"./" + stem + "/" + armFile("spirv") + suffix + ".ms\";\n" +
				"\timport * as glesArm from \"./" + stem + "/" + armFile("glsl300es") + suffix + ".ms\";\n";
		}
		const armImports = !reflected ? backends("") :
			"\twhen (voidRawShaders) {\n\t" + backends("").replace("\n\t", "\n\t\t") + "\t} else {\n\t" +
			backends("Packed").replace("\n\t", "\n\t\t") + "\t}\n";
		text += "\nwhen (" + TWO_BACKEND_CONDITION + ") {\n" +
			"\timport { GPUShaderModuleDescriptor } from \"" + typesPath + "\";\n" +
			"\timport { runningVulkan } from \"" + typesPath.replace("types.ms", "running.ms") + "\";\n" +
			armImports + chosen.join("") + "}";
	}
	let armsWritten = 1;
	for (let targetIndex = 0; targetIndex < ARMS.length; targetIndex++) {
		const language = ARMS[targetIndex].language;
		const anyOfAll = keyed ?
			ARMS[targetIndex].anyOfAll.filter((all) => !(all.length == 1 &&
				(all[0] == "webgpu" || all[0] == "webgl2"))) :
			ARMS[targetIndex].anyOfAll;
		if (keyed && webArm(ARMS[targetIndex].anyOfAll) != "") {
			arms.set(armFile(language) + "Reflection.ms", reflectionArm(dispatcher, stem, typesPath,
				programs, sources.map((row) => row[targetIndex]), webArm(ARMS[targetIndex].anyOfAll)));
		}
		if (anyOfAll.length == 0) { continue; }
		if (keyed) {
			arms.set(armFile(language) + "Slots.ms", slotsArm(dispatcher, typesPath, programs,
				sources.map((row) => row[targetIndex])));
		}
		const keepSource = language == "metal_ios";
		let texts: Map<string, string> = new Map();
		let constants: Map<string, string> = new Map();
		let functions: string[] = [];
		let plainTexts: Map<string, string> = new Map();
		let stock = new StockStages();
		for (let i = 0; i < programs.length; i++) {
			const stageSource = sources[i][targetIndex];
			const name = programs[i].name;
			const bytecode = language == "spirv" ?
				spirvBytecode(constants, stageSource) :
				language == "hlsl5" ?
				stageBytecode((code, stage, entry, what) =>
					bytecodeOf(dxbc, constants, code, hlslProfile(stage), entry, what),
					stageSource, name) :
				metalFlags(language).length > 0 ?
				stageBytecode((code, stage, entry, what) =>
					metallibOf(metallib, constants, language, code, entry, what),
					stageSource, name) :
				isComputeSource(stageSource) ? ["[]"] : ["[]", "[]"];
			const code = isComputeSource(stageSource) ?
				[textShared(texts, stageSource.computeCode, bytecode[0], keepSource)] :
				[
					textShared(texts, stageSource.vertexCode, bytecode[0], keepSource),
					textShared(texts, stageSource.fragmentCode, bytecode[1], keepSource),
				];
			if (keyed) {
				const own = specialized.get(name);
				if (own !== undefined && linksWhileRunning(language)) {
					const printed = sourceOrAbsent(programs[i], language, own, ARMS[targetIndex].target);
					const code = language == "spirv" ?
						spirvBytecode(constants, printed) : ["[]", "[]"];
					stock.add(name, printed, code, keepSource, constants, blobPrefixOrNone(language));
				} else {
					stock.add(name, stageSource, bytecode, keepSource, constants,
						blobPrefixOrNone(language));
				}
			}
			if (!keyed) {
				for (const printed of [stageSource.vertexCode, stageSource.fragmentCode]) {
					const plain = printed.replaceAll("\r", "");
					plainTexts.set("TEXT_" + sha256(printed.asBytes()).toHex(), plain);
				}
				functions.push(descriptorSource(programs[i].name, stageSource, code, bytecode, reflected));
			}
		}
		if (keyed) {
			stock.keepIn(stockDir, armFile(language));
			continue;
		}
		let blobs = "";
		for (const [key, quoted] of texts) {
			blobs += "const TEXT_" + key + " = " + quoted + ";\n";
		}
		for (const [key, base64] of constants) {
			blobs += "const " + blobPrefix(language) + key + " = \"" + base64 + "\";\n";
		}
		const file = armFile(language);
		const armTypes = typesPath.startsWith("./") ? "." + typesPath : "../" + typesPath;
		let names = programs.map((program) => program.name + "ShaderModule");
		if (reflected) {
			for (const program of programs) { names.push(program.name + "ShaderReflection"); }
		}
		const body = (blobs != "" ? blobs + "\n" : "") + dedented(functions.join("\n"));
		arms.set(file + ".ms",
			"// Generated by tools/irPrograms.ms from the shader IR; do not edit.\n// The " +
			armCondition({ ...ARMS[targetIndex], anyOfAll }) + " arm of ../" + stem + ".ms.\n\n" +
			"import { " + (reflected ? "GPUShaderBinding, " : "") + "GPUShaderModuleDescriptor } from \"" +
			armTypes + "\";\n" +
			(body.includes("shaderBytecodeFromBase64(") ? "import { shaderBytecodeFromBase64 } from \"" +
				armTypes.replace("webgpu/types.ms", "shader/dxbc.ms") + "\";\n" : "") +
			"\n" + body);
		let packedSelection: string = "";
		if (reflected && (language == "spirv" || language == "glsl300es")) {
			arms.set(file + "Packed.ms", packedArm(dedented(functions.join("\n")), constants, plainTexts,
				armCondition({ ...ARMS[targetIndex], anyOfAll }), stem, armTypes, frames));
			packedSelection = "android && !voidRawShaders && (" +
				armCondition({ ...ARMS[targetIndex], anyOfAll }) + ")) {\n\texport {\n\t\t" +
				names.join(",\n\t\t") + ",\n\t} from \"./" + stem + "/" + file + "Packed.ms\";\n} else when (";
		}
		text += (armsWritten == 0 ? "\nwhen (" : " else when (") + packedSelection +
			armCondition({ ...ARMS[targetIndex], anyOfAll }) + ") {\n" +
			"\texport {\n\t\t" + names.join(",\n\t\t") + ",\n\t} from \"./" + stem + "/" + file +
			".ms\";\n}";
		armsWritten++;
	}
	return text + "\n";
}

// The arm an Android build takes in place of `functions`' own: the same modules, each stage stored
// as its zstd frame and unpacked when its module is built.
function packedArm(
	functions: string,
	constants: Map<string, string>,
	texts: Map<string, string>,
	condition: string,
	stem: string,
	armTypes: string,
	frames: Frames,
): string {
	let body = functions;
	let blobs = "";
	for (const [key, base64] of constants) {
		const name = "SPIRV_" + key;
		const plain: uint8[] = [...Buffer.fromString(base64, "base64")];
		blobs += "const " + name + " = \"" + frameOf(frames, plain, name) + "\";\n";
		body = body.replaceAll("shaderBytecodeFromBase64(" + name + ")",
			"unpackedStage(" + name + ", " + String(plain.length) + ", \"" + name + "\")");
	}
	for (const [name, text] of texts) {
		if (!body.includes(name)) { continue; }
		const plain: uint8[] = [...text.asBytes()];
		blobs += "const " + name + " = \"" + frameOf(frames, plain, name) + "\";\n";
		body = body.replaceAll("Code: " + name + ",",
			"Code: unpackedText(" + name + ", " + String(plain.length) + ", \"" + name + "\"),");
	}
	const unpacker: string = body.includes("unpackedText(") ? "unpackedText" : "unpackedStage";
	return "// Generated by tools/irPrograms.ms from the shader IR; do not edit.\n// The " +
		condition + " arm of ../" + stem + ".ms as an Android build holds it.\n\n" +
		"import { GPUShaderBinding, GPUShaderModuleDescriptor } from \"" + armTypes + "\";\n" +
		"import { " + unpacker + " } from \"" +
		armTypes.replace("webgpu/types.ms", "shader/packedStage.ms") + "\";\n\n" + blobs + "\n" + body;
}

function frameOf(frames: Frames, plain: uint8[], what: string): string {
	const stage = zstdStage(frames.cache, frames.fresh, plain);
	if (stage.error != "") { fail(what + ": " + stage.error); }
	if (stage.path == "") { fail(what + ": no " + stage.missing + " on this host to pack it"); }
	if (!frames.used.includes(stage.key)) { frames.used.push(stage.key); }
	const frame = readFileBytes(stage.path);
	if (!frame.ok) { fail("cannot read " + stage.path); }
	const held = zstdDecode([...frame.value], plain.length as int32);
	if (held === null || sha256(held!).toHex() != stage.key) {
		fail(what + ": " + stage.path + " does not unpack to its stage");
	}
	return frame.value.toBase64();
}

// The web build flag of an arm the web links while running, "" for an arm it does not.
function webArm(anyOfAll: string[][]): string {
	const web = anyOfAll.filter((all) => all.length == 1 && (all[0] == "webgpu" || all[0] == "webgl2"));
	return web.length == 0 ? "" : web[0][0];
}

// `<dispatcher>Reflection` of the build's target and no stage: what the door is asked about a row,
// whether or not the build holds its shaders. A web build reflects attributes too; a native one
// holds only the fields the door reads.
function reflectionModule(stem: string, dispatcher: string): string {
	const name = dispatcher + "Reflection";
	let text = "// Generated by tools/irPrograms.ms from the shader IR; do not edit.\n";
	function from(condition: string, file: string): string {
		return "when (" + condition + ") {\n\texport {\n\t\t" + name + ",\n\t} from \"./" + stem + "/" +
			file + ".ms\";\n}";
	}
	text += "\n";
	for (const arm of ARMS) {
		const web = webArm(arm.anyOfAll);
		if (web != "") { text += from(web, armFile(arm.language) + "Reflection") + " else "; }
	}
	text += "when (" + TWO_BACKEND_CONDITION + ") {\n" +
		"\timport { GPUShaderModuleDescriptor } from \"../webgpu/types.ms\";\n" +
		"\timport { runningVulkan } from \"../webgpu/running.ms\";\n" +
		"\timport * as vulkanArm from \"./" + stem + "/" + armFile("spirv") + "Slots.ms\";\n" +
		"\timport * as glesArm from \"./" + stem + "/" + armFile("glsl300es") + "Slots.ms\";\n\n" +
		"\texport function " + name + "(index: int32): GPUShaderModuleDescriptor {\n" +
		"\t\treturn runningVulkan() ? vulkanArm." + name + "(index) : glesArm." + name + "(index);\n\t}\n}";
	for (const arm of ARMS) {
		const native = arm.anyOfAll.filter((all) => !(all.length == 1 &&
			(all[0] == "webgpu" || all[0] == "webgl2")));
		if (native.length == 0) { continue; }
		text += " else " + from(armCondition({ ...arm, anyOfAll: native }), armFile(arm.language) + "Slots");
	}
	return text + "\n";
}

// The bindings of each row of one target, as the door reads them: kind, binding and a uniform
// block's size, each distinct binding and each distinct set of them held once.
function slotsArm(
	dispatcher: string,
	typesPath: string,
	programs: Program[],
	sources: ProgramSource[],
): string {
	let bindings: Map<string, int32> = new Map();
	let sets: Map<string, int32> = new Map();
	let members: string[] = [];
	let starts: string[] = ["0"];
	let rows: string[] = [];
	for (let i = 0; i < programs.length; i++) {
		let places: string[] = [];
		for (const b of sources[i].reflection.bindings) {
			const kind: string = b.kind ?? "";
			places.push(String(positionOf(bindings, "{ group: " + String(b.group) + ", binding: " +
				String(b.binding) + ", kind: \"" + kind + "\", visibility: 0, size: " +
				String(kind == "uniform" ? b.size : 0) + ", nativeSlot: -1, textureBinding: -1 }")));
		}
		const key = places.join(", ");
		const held = sets.size as int32;
		const at = positionOf(sets, key);
		if (at == held) {
			for (const place of places) { members.push(place); }
			starts.push(String(members.length));
		}
		rows.push(String(at));
	}
	let bindingRows: string[] = [];
	for (const [row, _at] of bindings) { bindingRows.push(row); }
	const armTypes = "../" + typesPath;
	const name = dispatcher + "Reflection";
	return "// Generated by tools/irPrograms.ms from the shader IR; do not edit.\n" +
		"// Each program's bindings as the door reads them, no stage.\n\n" +
		"import { GPUShaderBinding, GPUShaderModuleDescriptor } from \"" + armTypes + "\";\n" +
		"import { slotDescriptor } from \"" +
		armTypes.replace("webgpu/types.ms", "shader/moduleTable.ms") + "\";\n\n" +
		dedented(arraySource("BINDINGS", "GPUShaderBinding[]", bindingRows) +
			arraySource("SETS", "uint8[" + String(members.length) + "]", members) +
			arraySource("STARTS", "uint16[" + String(starts.length) + "]", starts) +
			arraySource("ROWS", "uint16[" + String(rows.length) + "]", rows) +
			"\texport function " + name + "(index: int32): GPUShaderModuleDescriptor {\n" +
			"\t\treturn slotDescriptor(index, BINDINGS, SETS, STARTS, ROWS);\n\t}\n");
}

// The bindings and attributes a program would reflect, with no stage, so the door reads a
// program's masks without linking and printing it (doorRegisterReflectedPrograms).
function reflectionArm(
	dispatcher: string,
	stem: string,
	typesPath: string,
	programs: Program[],
	sources: ProgramSource[],
	flag: string,
): string {
	const absent = programs.map((_program) => [quotedSource(""), quotedSource("")]);
	const none = programs.map((_program) => ["[]", "[]"]);
	const armTypes = "../" + typesPath;
	return "// Generated by tools/irPrograms.ms from the shader IR; do not edit.\n// The " + flag +
		" reflection of ../" + stem + ".ms: each program's bindings and attributes, no stage.\n\n" +
		"import { GPUShaderAttribute, GPUShaderBinding, GPUShaderModuleDescriptor } from \"" +
		armTypes + "\";\nimport { tableDescriptor } from \"" +
		armTypes.replace("webgpu/types.ms", "shader/moduleTable.ms") + "\";\n\n" +
		dedented(tableSource(dispatcher + "Reflection", programs, sources, absent, none, new Map(),
			new Map(), ""));
}

function blobPrefixOrNone(language: string): string {
	return language.startsWith("glsl") || language == "wgsl" ? "" : blobPrefix(language);
}

// The position of `row` in `rows`, added when it is new.
function positionOf(rows: Map<string, int32>, row: string): int32 {
	const held = rows.get(row);
	if (held !== undefined) { return held; }
	const at = rows.size as int32;
	rows.set(row, at);
	return at;
}

function keyPositions(rows: Map<string, string>): Map<string, int32> {
	let out: Map<string, int32> = new Map();
	for (const [key, _row] of rows) { const _at = positionOf(out, key); }
	return out;
}

function tablePosition(keys: Map<string, int32>, reference: string, prefix: string): int32 {
	if (reference == "[]" || reference == quotedSource("")) { return ROW_ABSENT; }
	const from = reference.indexOf(prefix);
	const key = reference.slice(from + prefix.length).replace(")", "");
	const at = keys.get(key);
	if (from < 0 || at === undefined) { fail("no table row for " + reference); }
	return at;
}

function arraySource(name: string, type: string, rows: string[]): string {
	return "\tconst " + name + ": " + type + " = [\n" +
		rows.map((row) => "\t\t" + row + ",\n").join("") + "\t];\n\n";
}

// The keyed programs of one target as data that src/shader/moduleTable.ms tableDescriptor reads.
function tableSource(
	dispatcher: string,
	programs: Program[],
	sources: ProgramSource[],
	codes: string[][],
	bytecodes: string[][],
	texts: Map<string, string>,
	constants: Map<string, string>,
	prefix: string,
): string {
	const textKeys = keyPositions(texts);
	const blobKeys = keyPositions(constants);
	let bindings: Map<string, int32> = new Map();
	let attributes: Map<string, int32> = new Map();
	let starts: string[] = [];
	let rows: string[] = [];
	let length = 0;
	for (let i = 0; i < programs.length; i++) {
		const source = sources[i];
		if (isComputeSource(source)) { fail(programs[i].name + " is a compute program, which no table row holds"); }
		if (source.entryPoint != sources[0].entryPoint) { fail(programs[i].name + " has an entry point of its own"); }
		const reads = (source.reflection.readsVertexIndex ? ROW_READS_VERTEX_INDEX : 0) +
			(source.reflection.readsInstanceIndex ? ROW_READS_INSTANCE_INDEX : 0);
		const bound = bindingSource(source.reflection).map((row) => positionOf(bindings, row));
		const read = attributeSource(source.reflection).map((row) => positionOf(attributes, row));
		const row = [
			tablePosition(textKeys, codes[i][0], "TEXT_"),
			tablePosition(textKeys, codes[i][1], "TEXT_"),
			tablePosition(blobKeys, bytecodes[i][0], prefix),
			tablePosition(blobKeys, bytecodes[i][1], prefix),
			reads,
			bound.length as int32,
		].concat(bound).concat([read.length as int32]).concat(read);
		starts.push(String(length));
		length += row.length as int32;
		rows.push(row.map((n) => String(n)).join(", "));
	}
	let textRows: string[] = [];
	for (const [_key, quoted] of texts) { textRows.push(quoted); }
	let blobRows: string[] = [];
	for (const [_key, base64] of constants) { blobRows.push(quotedSource(base64)); }
	let bindingRows: string[] = [];
	for (const [row, _at] of bindings) { bindingRows.push(row); }
	let attributeRows: string[] = [];
	for (const [row, _at] of attributes) { attributeRows.push(row); }
	return arraySource("LABELS", "string[]", programs.map((program) => quotedSource(program.name))) +
		arraySource("TEXTS", "string[]", textRows) +
		arraySource("BLOBS", "string[]", blobRows) +
		arraySource("BINDINGS", "GPUShaderBinding[]", bindingRows) +
		arraySource("ATTRIBUTES", "GPUShaderAttribute[]", attributeRows) +
		arraySource("STARTS", "int32[" + String(starts.length) + "]", starts) +
		arraySource("ROWS", "int32[" + String(length) + "]", rows) +
		"\texport function " + dispatcher + "(index: int32): GPUShaderModuleDescriptor {\n" +
		"\t\treturn tableDescriptor(index, " + quotedSource(sources[0].entryPoint) + ", LABELS, " +
		"TEXTS, BLOBS, BINDINGS, ATTRIBUTES,\n\t\t\tSTARTS, ROWS);\n\t}\n";
}

// The stock rows of one target as files src/void3d/stockRows.ms reads at compile time, so an app
// holds the stages of the rows it registers and no other is read: a file a distinct stage, named by
// its hash, and `rows`, the index. A field is `key:n|t|f:value`, as bindingFields writes it.
class StockStages {
	files: Map<string, string> = new Map();
	bindings: Map<string, int32> = new Map();
	attributes: Map<string, int32> = new Map();
	rows: string[] = [];
	entry: string = "";

	stored(content: string): string {
		if (content == "") { return "-"; }
		const key = sha256(content.asBytes()).toHex();
		this.files.set(key, content);
		return key;
	}

	add(name: string, s: ProgramSource, bytecode: string[], keepSource: boolean,
		constants: Map<string, string>, prefix: string): void {
		if (isComputeSource(s)) { fail(name + " is a compute program, which no stock row holds"); }
		this.entry = s.entryPoint;
		function blob(reference: string): string {
			if (reference == "[]") { return ""; }
			const from = reference.indexOf(prefix);
			const held = constants.get(reference.slice(from + prefix.length).replace(")", ""));
			if (from < 0 || held === undefined) { fail("no blob for " + reference); }
			return held;
		}
		function code(text: string, reference: string): string {
			return reference != "[]" && !keepSource ? "" : text;
		}
		const bound: int32[] = [];
		for (const b of s.reflection.bindings) {
			bound.push(positionOf(this.bindings, bindingFields(b).map((f) =>
				f.key + ":" + f.form.slice(0, 1) + ":" + (f.form == "number" ? String(f.number) : f.text))
				.join("\t")));
		}
		const read: int32[] = [];
		for (const a of s.reflection.attributes) {
			let fields: string[] = ["location:n:" + String(a.location)];
			const nativeName = a.nativeName;
			if (nativeName !== null) { fields.push("nativeName:t:" + nativeName); }
			fields.push("semanticIndex:n:" + String(a.semanticIndex));
			const baseType = a.baseType;
			if (baseType !== null) { fields.push("baseType:t:" + baseType); }
			read.push(positionOf(this.attributes, fields.join("\t")));
		}
		this.rows.push([
			name,
			this.stored(code(s.vertexCode, bytecode[0])),
			this.stored(code(s.fragmentCode, bytecode[1])),
			this.stored(blob(bytecode[0])),
			this.stored(blob(bytecode[1])),
			String((s.reflection.readsVertexIndex ? ROW_READS_VERTEX_INDEX : 0) +
				(s.reflection.readsInstanceIndex ? ROW_READS_INSTANCE_INDEX : 0)),
			bound.map((n) => String(n)).join(","),
			read.map((n) => String(n)).join(","),
		].join("\t"));
	}

	// A line a row after the entry point, then each distinct binding and attribute, each count first.
	keepIn(dir: string, arm: string): void {
		const _root = mkdir(dir);
		const _arm = mkdir(dir + "/" + arm);
		for (const [key, content] of this.files) { keep(dir + "/" + arm + "/" + key, content); }
		let lines: string[] = [this.entry, String(this.rows.length)];
		for (const row of this.rows) { lines.push(row); }
		lines.push(String(this.bindings.size));
		for (const [line, _at] of this.bindings) { lines.push(line); }
		lines.push(String(this.attributes.size));
		for (const [line, _at] of this.attributes) { lines.push(line); }
		keep(dir + "/" + arm + "/rows", lines.join("\n") + "\n");
	}
}

function keepModule(
	out: string,
	stem: string,
	programs: Program[],
	typesPath: string,
	dispatcher: string,
	counts: Counts,
	dxbc: Dxbc,
	metallib: Metallib,
	frames: Frames,
): void {
	let arms: Map<string, string> = new Map();
	const text = moduleText(programs, stem, typesPath, dispatcher, counts, dxbc, metallib, arms,
		out + "/stockStages", stem == "shader2dModules", frames);
	keep(out + "/" + stem + ".ms", text);
	const _dir = mkdir(out + "/" + stem);
	for (const [file, armText] of arms) { keep(out + "/" + stem + "/" + file, armText); }
	if (dispatcher != "") { keep(out + "/programReflection.ms", reflectionModule(stem, dispatcher)); }
}

function irRowsText(programs: Program[]): string {
	let rows = "";
	for (const program of programs) {
		rows += "\t" + quotedSource([
			program.name,
			program.source,
			program.vertex,
			program.fragment,
			program.features.length == 0 ? "-" : program.features.join(":"),
			program.needsVertexStorage ? "VERTEX_STORAGE" : "-",
		].join(" ")) + ",\n";
	}
	return "// Generated by tools/irPrograms.ms from programKeys.txt; do not edit.\n// One row per " +
		"keyed program, in door order: name, preset, vertex, fragment, features, need.\n\n" +
		"export const PROGRAM_IR_ROWS: string[] = [\n" + rows + "];\n";
}

function stageTexts(): string {
	let rows = "";
	for (const [source, name, text] of PROGRAM_STAGES) {
		rows += "\t\t[\"" + source + "\", \"" + name + "\", " + quotedSource(text) + "],\n";
	}
	return "// Generated by tools/irPrograms.ms from programStages.ms; do not edit.\n" +
		"// One row per stage of the keyed programs: preset, name, IR text. A function, so a build that\n" +
		"// links no program while running holds none of them.\n\n" +
		"export function programStageTexts(): string[][] {\n\treturn [\n" + rows + "];\n}\n";
}

function main(): void {
	let dirs: string[] = [];
	let dxbc = new Dxbc();
	let metallib = new Metallib();
	let frames = new Frames();
	const args = argv.slice(1);
	for (let i = 0; i < args.length; i++) {
		if (args[i] == "--fxc" && i + 1 < args.length) {
			i++;
			dxbc.fxc = args[i];
		} else if (args[i] == "--stages" && i + 1 < args.length) {
			i++;
			stages = args[i];
		} else if (args[i] == "--share" && i + 1 < args.length) {
			i++;
			const parts = args[i].split("/");
			share = parseInt(parts[0]) as int32;
			shares = parts.length == 2 ? parseInt(parts[1]) as int32 : 0;
			if (shares < 1 || share < 0 || share >= shares) { fail("--share takes <k>/<n>, k from 0 to n - 1"); }
		} else if (args[i] != "--") {
			dirs.push(args[i]);
		}
	}
	if (dirs.length != 3) {
		fail("usage: irPrograms <out dir> <dxbc cache dir> <metallib cache dir> " +
			"[--fxc <fxc path>] [--stages <dir for each printed stage>] [--share <k>/<n>]");
	}
	const out = dirs[0];
	dxbc.cache = dirs[1];
	dxbc.fresh = out + "/dxbc";
	metallib.cache = dirs[2];
	metallib.fresh = out + "/metallib";
	frames.fresh = out + "/zst";
	const _out = mkdir("out");
	const _stages = mkdir(stages);
	const _dir = mkdir(out);
	const _fresh = mkdir(dxbc.fresh);
	const _metalFresh = mkdir(metallib.fresh);
	let counts = new Counts();
	const keyed = keyedPrograms();
	const void2d = listedPrograms(VOID2D_PROGRAMS, "VOID2D");
	const gpuCopy = listedPrograms(GPU_COPY_PROGRAMS, "GPU_COPY");
	const timestamp = timestampPrograms();
	for (const program of keyed) { checkFeaturesRead(program); }
	checkBlockHead(keyed);
	keepModule(out, "programModules", keyed, "../webgpu/types.ms", "gpu3dShaderModule", counts,
		dxbc, metallib, frames);
	keep(out + "/programIrRows.ms", irRowsText(keyed));
	keep(out + "/programStageTexts.ms", stageTexts());
	keepModule(out, "shader2dModules", void2d, "../webgpu/types.ms", "", counts, dxbc, metallib, frames);
	keepModule(out, "gpuCopyModules", gpuCopy, "../../src/webgpu/types.ms", "", counts, dxbc,
		metallib, frames);
	keepModule(out, "timestampModules", timestamp, "../webgpu/types.ms", "", counts, dxbc, metallib, frames);
	keep(out + "/void3d.glsl", shdcText("CORE", []));
	keep(out + "/pixelArt3d.glsl", shdcText("PIXEL_ART", []));
	keep(out + "/shader2d.glsl", shdcText("VOID2D", void2d));
	keep(out + "/gpuCopy.glsl", shdcText("GPU_COPY", gpuCopy));
	keep(out + "/dxbc.used", dxbc.used.join("\n") + "\n");
	keep(out + "/zst.used", frames.used.join("\n") + "\n");
	keep(out + "/metallib.used", metallib.used.join("\n") + "\n");
	console.log("irPrograms: " + String(counts.programs) + " programs, " + String(counts.printed) +
		" stages printed, " + String(dxbc.used.length) + " DXBC blobs used, " +
		String(dxbc.compiled) + " compiled by fxc, " + String(dxbc.missed) + " missed, " +
		String(metallib.used.length) +
		" metallib blobs used, " + String(metallib.compiled) + " compiled by xcrun, " +
		String(metallib.missed) + " missed");
}

main();
