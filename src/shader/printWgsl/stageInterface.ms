import {
	Access,
	Builtin,
	Interpolation,
	IoDirection,
	ResourceKind,
	SamplerType,
	Sampling,
	ShaderIo,
	ShaderModule,
	ShaderStage,
	sameShaderType,
} from "../ir";
import { BindingSlot } from "../layout";
import { builtinType, ioLocation } from "../irWalk";
import { WgslPrinter } from "./wgslPrinter";

function builtinText(b: Builtin): string {
	return match (b) {
		Builtin.None => "",
		Builtin.VertexIndex => "vertex_index",
		Builtin.InstanceIndex => "instance_index",
		Builtin.Position => "position",
		Builtin.FrontFacing => "front_facing",
		Builtin.FragDepth => "frag_depth",
		Builtin.LocalInvocationId => "local_invocation_id",
		Builtin.LocalInvocationIndex => "local_invocation_index",
		Builtin.GlobalInvocationId => "global_invocation_id",
		Builtin.WorkgroupId => "workgroup_id",
		Builtin.NumWorkgroups => "num_workgroups",
		Builtin.SampleIndex => "sample_index",
		Builtin.SampleMask => "sample_mask",
		Builtin.PrimitiveIndex => "primitive_index",
	};
}

function interpolationText(io: ShaderIo): string {
	if (io.interpolation == Interpolation.Flat) { return " @interpolate(flat)"; }
	const linear = io.interpolation == Interpolation.Linear;
	if (!linear && io.sampling == Sampling.Center) { return ""; }
	const sampling = match (io.sampling) {
		Sampling.Center => "",
		Sampling.Centroid => ", centroid",
		Sampling.Sample => ", sample",
	};
	return " @interpolate(" + (linear ? "linear" : "perspective") + sampling + ")";
}

function interfaceText(this p: WgslPrinter, io: ShaderIo, ordinal: int32): string {
	if (io.builtin != Builtin.None) {
		const wanted = builtinType(io.builtin);
		if (!sameShaderType(io.type, wanted)) {
			return p.fail("io '" + io.name + "' is " + p.typeName(io.type) + "; @builtin(" +
				builtinText(io.builtin) + ") is " + p.typeName(wanted));
		}
		if (io.builtin == Builtin.PrimitiveIndex) { p.primitiveIndex = true; }
		return "@builtin(" + builtinText(io.builtin) + ")";
	}
	const location = "@location(" + String(ioLocation(io, ordinal)) + ")";
	const varying = io.stage == ShaderStage.Vertex && io.direction == IoDirection.Out ||
		io.stage == ShaderStage.Fragment && io.direction == IoDirection.In;
	return varying ? location + interpolationText(io) : location;
}

export function resourceText(this p: WgslPrinter, slot: BindingSlot): string {
	const r = p.module.resources[slot.resource];
	const head = "@binding(" + String(slot.binding) + ") @group(" + String(slot.group) + ") var";
	const name = p.resourceNames[slot.resource];
	return match (r.kind) {
		ResourceKind.UniformBlock => head + "<uniform> " + name + " : " + p.typeName(r.type) + ";",
		ResourceKind.StorageBuffer => head + "<storage, " +
			(r.access == Access.Read ? "read" : "read_write") + "> " + name + " : " +
			p.typeName(r.type) + ";",
		ResourceKind.Sampler => head + " " + name + " : " +
			(r.samplerType == SamplerType.Comparison ? "sampler_comparison" : "sampler") + ";",
		ResourceKind.Texture | ResourceKind.StorageTexture => head + " " + name + " : " +
			p.typeName(r.type) + ";",
	};
}

export function stageText(m: ShaderModule, entry: int32): string {
	const e = m.entries[entry];
	const size = e.workgroupSize.map((n) => String(n)).join(", ");
	return match (e.stage) {
		ShaderStage.Vertex => "@vertex",
		ShaderStage.Fragment => "@fragment",
		ShaderStage.Compute => "@compute @workgroup_size(" + size + ")",
	};
}

export struct StageInterface {
	globals: string[];
	params: string[];
	copies: string[];
	outputs: string[];
	results: string[];
}

export function stageInterface(this p: WgslPrinter): StageInterface {
	let stage: StageInterface = { globals: [], params: [], copies: [], outputs: [], results: [] };
	let ordinals = [0, 0];
	for (let i = 0; i < p.module.ios.length; i++) {
		const io = p.module.ios[i];
		if (io.stage != p.stage) { continue; }
		const name = p.ioNames[i];
		const type = p.typeName(io.type);
		stage.globals.push("var<private> " + name + " : " + type + ";");
		const side = io.direction == IoDirection.In ? 0 : 1;
		const attribute = p.interfaceText(io, ordinals[side]);
		if (io.builtin == Builtin.None) { ordinals[side] += 1; }
		if (io.direction == IoDirection.In) {
			const param = p.claim(p.globals, name + "_param");
			stage.params.push(attribute + " " + param + " : " + type);
			stage.copies.push("  " + name + " = " + param + ";\n");
		} else {
			stage.outputs.push(attribute + " " + name + " : " + type);
			stage.results.push(name);
		}
	}
	return stage;
}
