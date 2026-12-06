import { Vec3u, access, binding, builtin } from "../shader/std";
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
