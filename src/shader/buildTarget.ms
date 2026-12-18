import { ShaderTarget } from "./layout";
import { targetArms } from "./descriptor";
import { buildArm } from "./program";
import { runningVulkan } from "../webgpu/running.ms";

// The shader language this build's device compiles.
export function buildTarget(): ShaderTarget {
	when (android && !voidVulkan && !voidGles3) {
		return runningVulkan() ? ShaderTarget.Spirv : ShaderTarget.Glsl300es;
	} else {
		const arm = Number(buildArm("build")) as int32;
		if (arm < 0) { console.error("this build has no shader target"); unreachable; }
		return targetArms()[arm].target;
	}
}
