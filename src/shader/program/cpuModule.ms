import { Node, define, error, stringValue } from "std/meta";
import { ProgramSource } from "../descriptor";
import { ShaderTarget } from "../layout";
import { linkedProgram } from "../link";
import { addField } from "../nodes";
import { cpuProgramNode } from "../printCpu";
import { printSceneKit } from "../printSceneKit";
import { reflectProgram } from "../reflect";
import { StageBytecode, descriptorNode } from "./descriptorNode";

// The descriptor of a program whose stages a CPU build runs as functions: its bindings are the ones
// WGSL would declare, and its text is only what a SceneKit build
// (-d:voidSceneKit) draws the screen with.
export macro cpuShaderModule(name: Node, vertex: Node, fragment: Node): Node {
	const linked = linkedProgram(stringValue(vertex), stringValue(fragment), [], []);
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
	let vertexCode = "";
	let fragmentCode = "";
	if (define("voidSceneKit") != "") {
		// A program SceneKit cannot hold keeps no text, and a draw of it to the screen stops by name.
		const kit = printSceneKit(linked.value, 0, 1);
		if (kit.ok) {
			vertexCode = kit.value.vertex;
			fragmentCode = kit.value.fragment;
		}
	}
	const source: ProgramSource = {
		reflection: reflection.value,
		vertexCode,
		fragmentCode,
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
