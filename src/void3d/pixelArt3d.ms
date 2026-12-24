// The pixel-art preset's programs as MetaScript shader functions. tools/irPrograms.ms
// prints them into programModules.ms for scripts/regen-shaders.sh. Every scene stage also
// writes the normal target, its alpha the clip depth the post pass outlines and fogs by.

export { PixelArtOutput } from "./pixelArt3d/output";
export { toonPointLightAt, toonShade } from "./pixelArt3d/toon";
export {
	PixelArtLitVaryings,
	PixelArtLitFragmentInput,
	pixelArtLitVs,
	pixelArtLitFs,
} from "./pixelArt3d/lit";
export {
	PixelArtLitTexturedVaryings,
	PixelArtLitTexturedFragmentInput,
	pixelArtLitTexturedVs,
	pixelArtLitTexturedFs,
} from "./pixelArt3d/litTextured";
export {
	PixelArtUnlitTexturedVaryings,
	PixelArtUnlitTexturedFragmentInput,
	pixelArtUnlitTexturedVs,
	pixelArtUnlitTexturedFs,
} from "./pixelArt3d/unlitTextured";
export {
	PixelArtBillboardFragmentInput,
	pixelArtBillboardVs,
	pixelArtBillboardFs,
} from "./pixelArt3d/billboard";
export {
	PixelArtParticleVaryings,
	PixelArtParticleFragmentInput,
	pixelArtParticleVs,
	pixelArtParticleFs,
} from "./pixelArt3d/particle";
export {
	PostParams,
	PostBindings,
	BlitParams,
	BlitBindings,
	PixelArtPostOutput,
	postFs,
	blitFs,
} from "./pixelArt3d/post";
