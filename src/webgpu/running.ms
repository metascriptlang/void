when (android && !voidVulkan && !voidGles3) {
	let vulkan: boolean = false;
	export function runningVulkan(): boolean { return vulkan; }
	export function runOnVulkan(on: boolean): void { vulkan = on; }
} else when (voidVulkan) {
	export function runningVulkan(): boolean { return true; }
} else {
	export function runningVulkan(): boolean { return false; }
}
