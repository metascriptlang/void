import { Node, error, stringValue } from "std/meta";
import { ProgramSource } from "../descriptor";
import { ShaderTarget } from "../layout";
import { linkedProgram } from "../link";
import { addField } from "../nodes";
import { cpuProgramNode } from "../printCpu";
import { reflectProgram } from "../reflect";
import { StageBytecode, descriptorNode } from "./descriptorNode";

// The descriptor of a program and the app segments linked into it, whose stages a CPU build runs as functions: its bindings are the ones
// WGSL would declare, and it carries no shader text.
export macro cpuShaderModule(name: Node, vertex: Node, fragment: Node, segments: Node): Node {
	const texts: string[] = [];
	for (const segment of segments.elements) {
		texts.push(stringValue(segment));
	}
	const linked = linkedProgram(stringValue(vertex), stringValue(fragment), [], texts);
	if (!linked.ok) {
		error(stringValue(name) + ": " + linked.error, name);
	}
	const reflection = reflectProgram(linked.value, 0, 1, ShaderTarget.Wgsl);
	if (!reflection.ok) {
		error(stringValue(name) + ": " + reflection.error, name);
	}
	const program = cpuProgramNode(linked.value, name);
	if (!program.ok) {
		error(stringValue(name) + ": " + program.error, name);
	}
	const source: ProgramSource = {
		reflection: reflection.value,
		vertexCode: "",
		fragmentCode: "",
		computeCode: "",
		vertexWords: [],
		fragmentWords: [],
		computeWords: [],
		entryPoint: "main",
		refusal: "",
	};
	return descriptorNode(
		stringValue(name),
		source,
		new StageBytecode(),
		false,
		program.value,
		name,
	);
}
