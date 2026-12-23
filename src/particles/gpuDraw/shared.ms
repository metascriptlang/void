import { Vec3f, Vec4f, vec2i, vec2u, vec3f } from "../../shader/std";
import {
	applyComputePipeline, applyComputeResources, computePipelineFor,
} from "../../gpu/doorCompute.ms";

export const QUAD_INDICES: uint32 = 6;

export function asCount(v: float32): uint32 {
	return vec2u(vec2i(v as int32, 0)).x;
}

export function placed(p: Vec3f, x: Vec4f, y: Vec4f, z: Vec4f): Vec3f {
	return vec3f(
		p.x * x.x + p.y * x.y + p.z * x.z + x.w, p.x * y.x + p.y * y.y + p.z * y.z + y.w,
		p.x * z.x + p.y * z.y + p.z * z.z + z.w,
	);
}

export struct Instance {
	v: Vec4f;
}

export function apply(program: int32, resources: Readonly<Span<uint32>>): void {
	applyComputePipeline(computePipelineFor(program) as uint32);
	applyComputeResources(resources, [], [], []);
}

// The stream a pass fills: its instances and the indirect record whose instance count the pass sets.
export struct GpuStream {
	instances: uint32;
	record: uint32;
}
