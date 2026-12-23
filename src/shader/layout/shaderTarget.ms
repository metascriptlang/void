export enum ShaderTarget {
	Wgsl,
	Glsl300es,
	Glsl430,
	Hlsl5,
	Msl,
	Spirv,
}

export function isGl(target: ShaderTarget): boolean {
	return target == ShaderTarget.Glsl430 || target == ShaderTarget.Glsl300es;
}
