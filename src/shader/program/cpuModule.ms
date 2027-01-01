import { Node, error, stringValue } from "std/meta";
import { ProgramSource } from "../descriptor";
import { ShaderModule } from "../ir";
import { ShaderTarget } from "../layout";
import { linkedProgram } from "../link";
import { ObjectFields, addField, arrayNode, integerNode, objectNode } from "../nodes";
import { inputGates, openedSegment, openedStage } from "../openFeatures";
import { cpuProgramNode } from "../printCpu";
import { reflectProgram } from "../reflect";
import { StageBytecode, descriptorNode } from "./descriptorNode";

// The descriptor of a linked program whose stages a CPU build runs as functions: its bindings are
// the ones WGSL would declare, and it carries no shader text.
export function cpuDescriptor(
	linked: ShaderModule,
	label: string,
	at: Node,
	withArea: boolean = true,
): Result<Node, string> {
	const reflection = try reflectProgram(linked, 0, 1, ShaderTarget.Wgsl);
	const program = try cpuProgramNode(linked, at, withArea);
	const source: ProgramSource = {
		reflection,
		vertexCode: "",
		fragmentCode: "",
		computeCode: "",
		vertexWords: [],
		fragmentWords: [],
		computeWords: [],
		entryPoint: "main",
		refusal: "",
	};
	return Result.ok(descriptorNode(label, source, new StageBytecode(), false, program, at));
}

// The same of two stages and the app segments linked into them.
export macro cpuShaderModule(name: Node, vertex: Node, fragment: Node, segments: Node): Node {
	const texts: string[] = [];
	for (const segment of segments.elements) {
		texts.push(stringValue(segment));
	}
	const linked = linkedProgram(stringValue(vertex), stringValue(fragment), [], texts);
	if (!linked.ok) {
		error(stringValue(name) + ": " + linked.error, name);
	}
	const module = cpuDescriptor(linked.value, stringValue(name), name);
	if (!module.ok) {
		error(stringValue(name) + ": " + module.error, name);
	}
	return module.value;
}

// A GPUCpuTable of the rows drawn with these stages, whose `features` are asked while the program
// runs. `effects` is a segment's IR and the feature that links it, pair after pair.
export macro cpuTable(
	name: Node,
	vertex: Node,
	fragment: Node,
	features: Node,
	effects: Node,
): Node {
	const label = stringValue(name);
	const failed = (message: string): never => error(label + ": " + message, name);
	const open: string[] = features.elements.map((feature) => stringValue(feature));
	const opened = (text: Node): string => {
		const stage = openedStage(stringValue(text), open);
		if (!stage.ok) {
			failed(stage.error);
		}
		return stage.value;
	};
	const segments: string[] = [];
	for (let i = 0; i + 1 < effects.elements.length; i += 2) {
		const feature = stringValue(effects.elements[i + 1]);
		const segment = openedSegment(stringValue(effects.elements[i]), open, feature);
		if (!segment.ok) {
			failed(segment.error);
		}
		segments.push(segment.value);
	}
	const linked = linkedProgram(opened(vertex), opened(fragment), [], segments);
	if (!linked.ok) {
		failed(linked.error);
	}
	const program = cpuProgramNode(linked.value, name, false);
	if (!program.ok) {
		failed(program.error);
	}
	const gates = inputGates(stringValue(vertex), open);
	if (!gates.ok) {
		failed(gates.error);
	}
	const table = new ObjectFields();
	addField(table, "program", program.value);
	addField(table, "features", features);
	addField(
		table,
		"gates",
		arrayNode(
			gates.value.map((gate) => integerNode(gate, name)),
			name,
		),
	);
	return objectNode(table, name);
}
