// h3d.pass.Shadows' samplingKind without ESM, which reads a blurred float map this depth map
// is not. Pcf5 is Godot's gl_compatibility SHADOW_MODE_PCF_5 on a sun map: five hardware
// comparisons pcfScale texels apart (shader3d.ms cascadePcf5At), on a backend that binds a
// comparison sampler (Metal, GL); a pcfScale of 1 is Godot's one-texel step.
export enum ShadowSamplingKind {
	None,
	Pcf,
	Pcf5,
}
