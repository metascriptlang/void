when (voidCpu) {
	export * from "../cpu/backend.ms";
	export * from "../blockingMap.ms";
} else when (voidDummy) {
	export * from "../dummy/backend.ms";
	export * from "../blockingMap.ms";
} else when (js && webgl2) {
	export * from "../gl/backend.ms";
	export * from "../blockingMap.ms";
} else when (js) {
	export * from "../js/backend";
} else when (voidVulkan) {
	export * from "../vulkan/backend.ms";
	export * from "../blockingMap.ms";
} else when (android && !voidGles3) {
	export * from "../vulkanOrGl/backend.ms";
	export * from "../blockingMap.ms";
} else when (webgpu) {
	export * from "../wgpu/backend.ms";
} else when (windows && !voidGlCore) {
	export * from "../d3d12/backend.ms";
	export * from "../blockingMap.ms";
} else when (voidGlCore || webgl2 || android || linux) {
	export * from "../gl/backend.ms";
	export * from "../blockingMap.ms";
} else when (macos || ios) {
	export * from "../metal/backend.ms";
	export * from "../blockingMap.ms";
}
