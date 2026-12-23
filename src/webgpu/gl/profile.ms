when (webgl2 || android || (linux && voidGles3)) {
	export * from "./profile/gles";
} else {
	export * from "./profile/core";
}
