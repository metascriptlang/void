import { Builtin } from "../ir";

export function computeInput(name: string): Builtin {
	return match (name) {
		"globalInvocationId" => Builtin.GlobalInvocationId,
		"localInvocationId" => Builtin.LocalInvocationId,
		"localInvocationIndex" => Builtin.LocalInvocationIndex,
		"workgroupId" => Builtin.WorkgroupId,
		"numWorkgroups" => Builtin.NumWorkgroups,
		_ => Builtin.None,
	};
}

export function vertexInput(name: string): Builtin {
	return match (name) {
		"vertexIndex" => Builtin.VertexIndex,
		"instanceIndex" => Builtin.InstanceIndex,
		_ => Builtin.None,
	};
}

export function fragmentInput(name: string): Builtin {
	return match (name) {
		"position" => Builtin.Position,
		"frontFacing" => Builtin.FrontFacing,
		"primitiveIndex" => Builtin.PrimitiveIndex,
		_ => Builtin.None,
	};
}
