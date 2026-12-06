import { Vec3u, Vec4f, access, binding, builtin, vec4i } from "../shader/std";
export struct KernelInput {
	@builtin(globalInvocationId) id: Vec3u;
}
export struct IntCell {
	k: int32;
}
export struct Bindings {
	@binding(0) @access(read) small: IntCell[];
	@binding(1) @access(read_write) out: IntCell[];
}
export function lengthKernel(input: KernelInput, b: Bindings): void {
	if (input.id.x == 0) { b.out[0].k = b.small.length; }
}

export function overreadKernel(input: KernelInput, b: Bindings): void {
	const i = input.id.x;
	b.out[i].k = b.small[i].k;
}

export struct UniformCells {
	cells: Vec4f[4];
}
export struct UniformBindings {
	@binding(0) params: UniformCells;
	@binding(0) @access(read_write) out: IntCell[];
}
export function uniformOverreadKernel(input: KernelInput, b: UniformBindings): void {
	const i = input.id.x;
	b.out[i].k = vec4i(b.params.cells[i]).x;
}
