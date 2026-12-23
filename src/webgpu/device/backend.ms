when (voidDummy) {
	export * from "../dummy/backend.ms";
} else when (js && webgl2) {
	export * from "../gl/backend.ms";
} else when (js) {
	export * from "../js/backend";
} else when (voidVulkan) {
	export * from "../vulkan/backend.ms";
} else when (android && !voidGles3) {
	export * from "../vulkanOrGl/backend.ms";
} else when (webgpu) {
	export * from "../wgpu/backend.ms";
} else when (windows && !voidGlCore) {
	export * from "../d3d12/backend.ms";
} else when (voidGlCore || webgl2 || android || linux) {
	export * from "../gl/backend.ms";
} else when (macos || ios) {
	export * from "../metal/backend.ms";
}
