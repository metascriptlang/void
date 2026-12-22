import { ShaderTarget } from "./layout";
import { targetArms } from "./descriptor";
import { buildArm } from "./program";
import { runningVulkan } from "../webgpu/running.ms";

when (android && !voidVulkan && !voidGles3) {
	// The shader language this build's device compiles.
	export function buildTarget(): ShaderTarget {
		return runningVulkan() ? ShaderTarget.Spirv : ShaderTarget.Glsl300es;
	}
} else {
	const arm: int32 = Number(buildArm("build")) as int32;
	const target: ShaderTarget | null = arm < 0 ? null : targetArms()[arm].target;

	export function buildTarget(): ShaderTarget {
		if (target === null) { console.error("this build has no shader target"); unreachable; }
		return target;
	}
}
