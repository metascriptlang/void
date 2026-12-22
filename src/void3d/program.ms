// A program's base: what a material names. Its preset and features complete its key.
export enum Program {
	Lit,
	Particle,
	Billboard,
	Copy,
	Post,
	Blit,
	LitTextured,
	UnlitTextured,
	BloomDownsampleFirst,
	BloomDownsample,
	BloomUpsample,
	OutlineMask,
	OutlineMix,
	OutlineWidth,
	ParticleVisual,
	// Heaps' DecalOverlay: a box's Lit-layout mesh, drawn in the Decal phase only (DECAL_*).
	Decal,
	// Heaps' ScalableAO over a caller's depth and normal targets (SAO_*).
	Sao,
	// Heaps' Blur, one direction per draw (blur.ms BLUR_*).
	Blur,
	// h3d.scene.Graphics' screen-space lines over graphics3d.ms' roots (LINE_*).
	Line,
	// Heaps' FXAA over a texture the target's size (fxaa.ms).
	Fxaa,
	// Heaps' ColorMatrix pass over a texture the target's size (colorMatrixPass.ms).
	ColorMatrix,
	Outline,
	LitResident,
	// ParticleVisual faded by the scene depth behind it (softParticle.ms), in Alpha and Additive only.
	SoftParticle,
}
