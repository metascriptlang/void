import {
	Builtin,
	Interpolation,
	IoDirection,
	ResourceKind,
	Sampling,
	ShaderIo,
	ShaderStage,
	sameShaderType,
} from "../ir";
import { builtinType, ioLocation } from "../irWalk";
import { MslPrinter } from "./mslPrinter";

function builtinAttribute(b: Builtin): string {
	return match (b) {
		Builtin.None => "",
		Builtin.VertexIndex => "vertex_id",
		Builtin.InstanceIndex => "instance_id",
		Builtin.Position => "position",
		Builtin.FrontFacing => "front_facing",
		Builtin.FragDepth => "depth(any)",
		Builtin.LocalInvocationId => "thread_position_in_threadgroup",
		Builtin.LocalInvocationIndex => "thread_index_in_threadgroup",
		Builtin.GlobalInvocationId => "thread_position_in_grid",
		Builtin.WorkgroupId => "threadgroup_position_in_grid",
		Builtin.NumWorkgroups => "threadgroups_per_grid",
		Builtin.SampleIndex => "sample_id",
		Builtin.SampleMask => "sample_mask",
		Builtin.PrimitiveIndex => "primitive_id",
	};
}

function interpolationText(io: ShaderIo): string {
	if (io.interpolation == Interpolation.Flat) { return ", flat"; }
	const linear = io.interpolation == Interpolation.Linear;
	const where = match (io.sampling) {
		Sampling.Center => "center",
		Sampling.Centroid => "centroid",
		Sampling.Sample => "sample",
	};
	if (!linear && io.sampling == Sampling.Center) { return ""; }
	return ", " + where + (linear ? "_no_perspective" : "_perspective");
}

function interfaceAttribute(this p: MslPrinter, io: ShaderIo, ordinal: int32): string {
	if (io.builtin != Builtin.None) {
		const wanted = builtinType(io.builtin);
		if (!sameShaderType(io.type, wanted)) {
			return p.fail("io '" + io.name + "' is " + p.typeName(io.type) + "; [[" +
				builtinAttribute(io.builtin) + "]] is " + p.typeName(wanted));
		}
		return "[[" + builtinAttribute(io.builtin) + "]]";
	}
	const location = String(ioLocation(io, ordinal));
	if (io.stage == ShaderStage.Vertex && io.direction == IoDirection.In) {
		return "[[attribute(" + location + ")]]";
	}
	if (io.stage == ShaderStage.Fragment && io.direction == IoDirection.Out) {
		return "[[color(" + location + ")]]";
	}
	if (io.stage == ShaderStage.Compute) {
		return p.fail("io '" + io.name + "' of a compute entry");
	}
	const varying = io.direction == IoDirection.In ? interpolationText(io) : "";
	return "[[user(locn" + location + ")" + varying + "]]";
}

export function bindingAttribute(kind: ResourceKind, slot: int32): string {
	return match (kind) {
		ResourceKind.UniformBlock | ResourceKind.StorageBuffer =>
			"[[buffer(" + String(slot) + ")]]",
		ResourceKind.Texture | ResourceKind.StorageTexture => "[[texture(" + String(slot) + ")]]",
		ResourceKind.Sampler => "[[sampler(" + String(slot) + ")]]",
	};
}

export function stageKeyword(stage: ShaderStage): string {
	return match (stage) {
		ShaderStage.Vertex => "vertex",
		ShaderStage.Fragment => "fragment",
		ShaderStage.Compute => "kernel",
	};
}

export struct StageInterface {
	inputs: string[];
	outputs: string[];
	params: string[];
}

export function stageInterface(this p: MslPrinter): StageInterface {
	let stage: StageInterface = { inputs: [], outputs: [], params: [] };
	let ordinals = [0, 0];
	for (let i = 0; i < p.module.ios.length; i++) {
		const io = p.module.ios[i];
		if (io.stage != p.stage) { continue; }
		const side = io.direction == IoDirection.In ? 0 : 1;
		const attribute = p.interfaceAttribute(io, ordinals[side]);
		if (io.builtin == Builtin.None) { ordinals[side] += 1; }
		const declared = p.declaration(io.type, p.ioNames[i]) + " " + attribute;
		if (io.direction == IoDirection.Out) {
			stage.outputs.push(declared);
		} else if (io.builtin == Builtin.None) {
			stage.inputs.push(declared);
		} else {
			stage.params.push(declared);
		}
	}
	return stage;
}
