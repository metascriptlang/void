// h3d.pass.Shadows' samplingKind without ESM, which reads a blurred float map this depth map
// is not. Pcf5 is Godot's gl_compatibility SHADOW_MODE_PCF_5 on a sun map: five hardware
// comparisons pcfScale texels apart (shader3d.ms cascadePcf5At), on a backend that binds a
// comparison sampler (Metal, GL); a pcfScale of 1 is Godot's one-texel step.
export enum ShadowSamplingKind {
	None,
	Pcf,
	Pcf5,
}

// The filters a UI layer gives a light whose author names none. A phone gets the cheap ones, as
// Godot's soft_shadow_filter_quality.mobile does (rendering_server.cpp:3696-3705 @e7cfa29).
when ((ios || android) && !voidVulkan) {
	export const DEFAULT_SUN_SHADOW_FILTER = ShadowSamplingKind.Pcf5;
	export const DEFAULT_LAMP_SHADOW_FILTER = ShadowSamplingKind.None;
} else when (ios || android) {
	export const DEFAULT_SUN_SHADOW_FILTER = ShadowSamplingKind.None;
	export const DEFAULT_LAMP_SHADOW_FILTER = ShadowSamplingKind.None;
} else {
	export const DEFAULT_SUN_SHADOW_FILTER = ShadowSamplingKind.Pcf;
	export const DEFAULT_LAMP_SHADOW_FILTER = ShadowSamplingKind.Pcf;
}
