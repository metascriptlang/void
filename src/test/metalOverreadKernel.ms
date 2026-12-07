import { Texture2d, Vec3u, Vec4f, access, binding, builtin, textureLoad, vec2i, vec4i } from "../shader/std";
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

export struct TexelBindings {
	@binding(0) source: Texture2d;
	@binding(1) @access(read_write) out: IntCell[];
}
export function texelOverreadKernel(input: KernelInput, b: TexelBindings): void {
	const i = vec2i(input.id.xy).x;
	b.out[i].k = (textureLoad(b.source, vec2i(i, 0), i >> 2).x * 255.0 + 0.5) as int32;
}
