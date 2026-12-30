// A program for SceneKit, which owns both stage functions and takes snippets for them ("shader
// modifiers", SCNShadable.h): the program's own MSL goes in a namespace a stage, and the snippets
// feed it. A vertex buffer reaches the snippet as words, so the pipeline that knows its layout
// writes the reads at VERTEX_READS (src/webgpu/scenekit/program.ms).

import { Builtin, ResourceKind, ShaderModule } from "./ir";
import { ShaderTarget, bindingSlots } from "./layout";
import { MslBody, MslValue, printMslBody } from "./printMsl";

export const VERTEX_ARGUMENTS = "// void: vertex arguments";
export const VERTEX_DECLARATIONS = "// void: vertex declarations";
export const VERTEX_READS = "// void: vertex reads";
export const BLEND = "// void: blend";
export const BLENDED = "// void: colour";
// A material names its own textures; a custom one draws nothing (macOS 26, 2026-12-31).
const TEXTURES = ["u_diffuseTexture", "u_emissionTexture"];

export struct SceneKitStages {
	vertex: string;
	fragment: string;
}

const SWIZZLES = [".x", ".xy", ".xyz", ""];

function varyingName(location: int32): string { return "voidVarying" + String(location); }

// SceneKit sets no scissor: the vertex snippet hands on its position, and the fragment snippet drops
// what lies outside voidClip (left, bottom, right, top, in clip space).
const PLACE = "voidPlace";

function varyings(values: MslValue[]): string {
	return "#pragma varyings\nfloat3 " + PLACE + ";\n" + values.filter((v) => v.builtin == Builtin.None)
		.map((v) => v.type + " " + varyingName(v.location) + ";\n").join("");
}

function uniformArguments(body: MslBody, stage: string): string {
	return body.resources.filter((r) => r.kind == ResourceKind.UniformBlock)
		.map((r) => stage + "Block" + String(r.binding) + " void" + stage + String(r.binding) + ";\n")
		.join("");
}

function declarations(body: MslBody, stage: string): string {
	return "#pragma declaration\nnamespace void" + stage + " {\n" + body.declarations + "\n}\n" +
		body.resources.filter((r) => r.kind == ResourceKind.UniformBlock)
			.map((r) => "typedef void" + stage + "::" + r.type + " " + stage + "Block" +
				String(r.binding) + ";\n")
			.join("");
}

function localsOf(body: MslBody, stage: string): Result<string, string> {
	let lines = "";
	let textures = 0;
	let samplers = 0;
	for (const r of body.resources) {
		if (r.kind == ResourceKind.UniformBlock) {
			lines += "constant auto& " + r.name + " = void" + stage + String(r.binding) + ";\n";
		} else if (r.kind == ResourceKind.Texture || r.kind == ResourceKind.Sampler) {
			const at = r.kind == ResourceKind.Texture ? textures : samplers;
			if (stage == "Vertex" || at >= TEXTURES.length) {
				return Result.err("SceneKit has no slot for '" + r.name + "'");
			}
			lines += "auto " + r.name + " = " + TEXTURES[at] +
				(r.kind == ResourceKind.Sampler ? "Sampler" : "") + ";\n";
			if (r.kind == ResourceKind.Texture) { textures += 1; } else { samplers += 1; }
		} else {
			return Result.err("SceneKit binds no storage, which '" + r.name + "' is");
		}
	}
	return Result.ok(lines);
}

function vertexText(body: MslBody): Result<string, string> {
	const locals = try localsOf(body, "Vertex");
	let text = "#pragma arguments\n" + VERTEX_ARGUMENTS + "\n" +
		uniformArguments(body, "Vertex") + varyings(body.outputs) + declarations(body, "Vertex") +
		VERTEX_DECLARATIONS + "\n#pragma body\n" + VERTEX_READS + "\nvoidVertex::main0_out vout = {};\n";
	if (body.inputs.some((v) => v.builtin == Builtin.None)) {
		text += "voidVertex::main0_in vin;\n";
	}
	let place = "";
	for (const v of body.inputs) {
		if (v.builtin == Builtin.None) {
			text += "vin." + v.name + " = voidAttribute" + String(v.location) + SWIZZLES[v.rows - 1] +
				";\n";
		} else if (v.builtin == Builtin.VertexIndex) {
			text += "uint " + v.name + " = voidVertexIndex;\n";
		} else {
			return Result.err("SceneKit's vertex snippet has no '" + v.name + "'");
		}
	}
	let out = "";
	for (const v of body.outputs) {
		if (v.builtin == Builtin.Position) {
			place = v.name;
		} else if (v.builtin == Builtin.None) {
			out += "out." + varyingName(v.location) + " = vout." + v.name + ";\n";
		} else {
			return Result.err("SceneKit's vertex snippet cannot set '" + v.name + "'");
		}
	}
	if (place == "") { return Result.err("the vertex stage sets no position"); }
	// SceneKit multiplies by its camera after the snippet, so the snippet undoes that camera.
	return Result.ok(text + "{\nthread auto& in = vin;\nthread auto& out = vout;\n" + locals +
		"voidVertex::" + body.call + "\n}\n" + out + "out." + PLACE + " = vout." + place + ".xyw;\n" +
		"_geometry.position = scn_node.inverseModelViewProjectionTransform * float4(vout." + place +
		".xy, 0.5 * vout." + place + ".w, vout." + place + ".w);\n");
}

function fragmentText(body: MslBody): Result<string, string> {
	const locals = try localsOf(body, "Fragment");
	let text = "#pragma arguments\nfloat4 voidClip;\n" + uniformArguments(body, "Fragment") + varyings(body.inputs) +
		declarations(body, "Fragment") + BLEND + "\n#pragma body\nfloat2 voidAt = in." + PLACE + ".xy / in." + PLACE + ".z;\n" +
		"if (any(voidAt < voidClip.xy) || any(voidAt > voidClip.zw)) { discard_fragment(); }\n" +
		"voidFragment::main0_out fout = {};\n" +
		"voidFragment::main0_in fin;\n";
	for (const v of body.inputs) {
		if (v.builtin != Builtin.None) {
			return Result.err("SceneKit's fragment snippet has no '" + v.name + "'");
		}
		text += "fin." + v.name + " = in." + varyingName(v.location) + ";\n";
	}
	if (body.outputs.length != 1 || body.outputs[0].rows != 4) {
		return Result.err("a SceneKit fragment gives one colour of four lanes");
	}
	return Result.ok(text + "{\nthread auto& in = fin;\nthread auto& out = fout;\n" + locals +
		"voidFragment::" + body.call + "\n}\n_output.color = fout." + body.outputs[0].name + ";\n" + BLENDED + "\n");
}

export function printSceneKit(m: ShaderModule, vertex: int32, fragment: int32):
	Result<SceneKitStages, string> {
	const slots = bindingSlots(m, [vertex, fragment], ShaderTarget.Msl);
	if (!slots.ok) { return Result.err(slots.error); }
	const v = printMslBody(m, vertex, slots.value);
	if (!v.ok) { return Result.err(v.error); }
	const f = printMslBody(m, fragment, slots.value);
	if (!f.ok) { return Result.err(f.error); }
	const vertexSnippet = vertexText(v.value);
	if (!vertexSnippet.ok) { return Result.err(vertexSnippet.error); }
	const fragmentSnippet = fragmentText(f.value);
	if (!fragmentSnippet.ok) { return Result.err(fragmentSnippet.error); }
	return Result.ok({ vertex: vertexSnippet.value, fragment: fragmentSnippet.value });
}
