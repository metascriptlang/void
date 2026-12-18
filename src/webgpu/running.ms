when (android && !voidVulkan && !voidGles3) {
	let chosen: boolean = false;
	let vulkan: boolean = false;

	@noinline function stopBeforeChoice(): never {
		console.log("void: the running backend was read before the process chose Vulkan or GLES; read it once the first view exists");
		unreachable;
	}

	export function runningVulkan(): boolean {
		if (!chosen) { stopBeforeChoice(); }
		return vulkan;
	}

	export function runOnVulkan(on: boolean): void {
		vulkan = on;
		chosen = true;
	}
} else when (voidVulkan) {
	export function runningVulkan(): boolean { return true; }
} else {
	export function runningVulkan(): boolean { return false; }
}
