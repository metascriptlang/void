import { ShaderTarget } from "../layout";

export function targetName(target: ShaderTarget): string {
	return match (target) {
		ShaderTarget.Wgsl => "wgsl",
		ShaderTarget.Glsl300es => "glsl300es",
		ShaderTarget.Glsl430 => "glsl430",
		ShaderTarget.Hlsl5 => "hlsl5",
		ShaderTarget.Msl => "msl",
		ShaderTarget.Spirv => "spirv",
	};
}

struct TargetArm {
	language: string;
	target: ShaderTarget;
	anyOfAll: string[][];
}

// Android with no backend define carries Vulkan and GLES: each module holds the spirv and
// glsl300es arms and the backend the process chose reads its own.
export const TWO_BACKEND_CONDITION = "android && !voidVulkan && !voidGles3";

export function targetArms(): TargetArm[] {
	return [
		{ language: "spirv", target: ShaderTarget.Spirv, anyOfAll: [["voidVulkan"]] },
		{ language: "wgsl", target: ShaderTarget.Wgsl, anyOfAll: [["webgpu"]] },
		{
			language: "glsl300es",
			target: ShaderTarget.Glsl300es,
			anyOfAll: [["webgl2"], ["android"], ["linux", "voidGles3"]],
		},
		{ language: "metal_ios", target: ShaderTarget.Msl, anyOfAll: [["ios"]] },
		{ language: "metal_macos", target: ShaderTarget.Msl, anyOfAll: [["macos"]] },
		{
			language: "glsl430",
			target: ShaderTarget.Glsl430,
			anyOfAll: [["voidGlCore"], ["linux"]],
		},
		{ language: "hlsl5", target: ShaderTarget.Hlsl5, anyOfAll: [["windows"]] },
	];
}

export function armCondition(a: TargetArm): string {
	return a.anyOfAll.map((all) => all.length == 1 ? all[0] : "(" + all.join(" && ") + ")")
		.join(" || ");
}
