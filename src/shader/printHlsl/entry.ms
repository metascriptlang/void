import { Builtin, Interpolation, IoDirection, Sampling, ShaderIo, ShaderStage } from "../ir";
import { ioLocation } from "../irWalk";
import { recordText } from "../print/allmanPrinter";
import { HlslPrinter, arraySuffix } from "./hlslPrinter";

struct Port {
	io: int32;
	type: string;
	semantic: string;
	order: int32;
}

function semanticOf(this p: HlslPrinter, io: ShaderIo): [string, string] {
	const wrong = (what: string): [string, string] =>
		[p.fail(io.builtin.toString() + " " + what), ""];
	return match (io.builtin) {
		Builtin.VertexIndex => ["uint", "SV_VertexID"],
		Builtin.InstanceIndex => ["uint", "SV_InstanceID"],
		Builtin.Position => ["float4", "SV_Position"],
		Builtin.FrontFacing => ["bool", "SV_IsFrontFace"],
		Builtin.FragDepth => ["float", "SV_Depth"],
		Builtin.LocalInvocationId => ["uint3", "SV_GroupThreadID"],
		Builtin.LocalInvocationIndex => ["uint", "SV_GroupIndex"],
		Builtin.GlobalInvocationId => ["uint3", "SV_DispatchThreadID"],
		Builtin.WorkgroupId => ["uint3", "SV_GroupID"],
		Builtin.NumWorkgroups => wrong("has no HLSL system value"),
		Builtin.SampleIndex => ["uint", "SV_SampleIndex"],
		Builtin.SampleMask => ["uint", "SV_Coverage"],
		Builtin.PrimitiveIndex => ["uint", "SV_PrimitiveID"],
		Builtin.None => wrong("is no builtin"),
	};
}

function builtinRank(builtin: Builtin): int32 {
	return match (builtin) {
		Builtin.PrimitiveIndex => 0,
		Builtin.Position => 1,
		Builtin.InstanceIndex => 2,
		Builtin.VertexIndex => 3,
		Builtin.FragDepth => 4,
		Builtin.FrontFacing => 5,
		Builtin.SampleIndex => 6,
		Builtin.SampleMask => 7,
		Builtin.GlobalInvocationId => 8,
		Builtin.LocalInvocationId => 9,
		Builtin.LocalInvocationIndex => 10,
		Builtin.WorkgroupId => 11,
		Builtin.NumWorkgroups => 12,
		Builtin.None => 13,
	};
}

function qualifiers(io: ShaderIo): string {
	const interpolation = match (io.interpolation) {
		Interpolation.Perspective => "",
		Interpolation.Linear => "noperspective ",
		Interpolation.Flat => "nointerpolation ",
	};
	const sampling = match (io.sampling) {
		Sampling.Center => "",
		Sampling.Centroid => "centroid ",
		Sampling.Sample => "sample ",
	};
	return interpolation + sampling;
}

function ports(this p: HlslPrinter, direction: IoDirection): Port[] {
	const m = p.module;
	let out: Port[] = [];
	let ordinal = 0;
	for (let i = 0; i < m.ios.length; i++) {
		const io = m.ios[i];
		if (io.stage != p.stage || io.direction != direction) { continue; }
		let port: Port = { io: i as int32, type: "", semantic: "", order: 0 };
		if (io.builtin == Builtin.None) {
			const location = ioLocation(io, ordinal);
			ordinal++;
			if (p.stage == ShaderStage.Compute) {
				p.fail("compute io '" + io.name + "' is no builtin");
			}
			const target = p.stage == ShaderStage.Fragment && direction == IoDirection.Out;
			port.semantic = (target ? "SV_Target" : "TEXCOORD") + String(location);
			port.order = location;
			const varying = !target && !(p.stage == ShaderStage.Vertex &&
				direction == IoDirection.In);
			port.type = (varying ? qualifiers(io) : "") + p.typeName(io.type);
		} else {
			const [type, semantic] = p.semanticOf(io);
			port.type = type;
			port.semantic = semantic;
			port.order = 1000 + builtinRank(io.builtin);
		}
		out.push(port);
	}
	out.sort((a, b) => a.order - b.order);
	return out;
}

function portStruct(this p: HlslPrinter, name: string, list: Port[]): string {
	return recordText(name, list.map((port) => port.type + " " + p.ioNames[port.io] +
		arraySuffix(p.module.ios[port.io].type) + " : " + port.semantic)) + "\n";
}

function inputReads(this p: HlslPrinter, inputs: Port[]): string {
	let text = "";
	for (const port of inputs) {
		const io = p.module.ios[port.io];
		const name = p.ioNames[port.io];
		const declared = p.typeName(io.type);
		const read = port.type.endsWith(declared) ? "stage_input." + name :
			declared + "(stage_input." + name + ")";
		text += "    " + name + " = " + read + ";\n";
		if (io.builtin == Builtin.Position) {
			text += "    " + name + ".w = 1.0 / " + name + ".w;\n";
		}
	}
	return text;
}

function outputWrites(this p: HlslPrinter, outputs: Port[]): string {
	if (outputs.length == 0) { return ""; }
	let text = "    StageOutput stage_output;\n";
	for (const port of outputs) {
		const name = p.ioNames[port.io];
		const declared = p.typeName(p.module.ios[port.io].type);
		const value = port.type.endsWith(declared) ? name : port.type + "(" + name + ")";
		text += "    stage_output." + name + " = " + value + ";\n";
	}
	return text + "    return stage_output;\n";
}

export function mainText(this p: HlslPrinter, entryIndex: int32): string {
	const entry = p.module.entries[entryIndex];
	const inputs = p.ports(IoDirection.In);
	const outputs = p.ports(IoDirection.Out);
	const [reads, writes] = [inputs.length > 0, outputs.length > 0];
	return (reads ? p.portStruct("StageInput", inputs) : "") +
		(writes ? p.portStruct("StageOutput", outputs) : "") +
		(entry.stage == ShaderStage.Compute ? "[numthreads(" +
			entry.workgroupSize.map((n) => String(n)).join(", ") + ")]\n" : "") +
		(writes ? "StageOutput" : "void") + " main(" + (reads ? "StageInput stage_input" : "") +
		")\n{\n" + p.inputReads(inputs) + "    " + p.functionNames[entry.functionIndex] +
		"();\n" + p.outputWrites(outputs) + "}\n";
}
