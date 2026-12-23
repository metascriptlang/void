import { stop } from "../gpu/stop";
import { glslIr, glslLinkedIr } from "../shader/emit";
import {
	billboardFs,
	billboardVs,
	copyFs,
	decalFs,
	decalVs,
	lineFs,
	lineVs,
	litFs,
	litTexturedFs,
	litTexturedVs,
	litVs,
	litResidentVs,
	outlineFs,
	outlineVs,
	particleFs,
	particleVs,
	particleVisualPixelArtVs,
	particleVisualVs,
	shadowLitFs,
	shadowLitTexturedFs,
	shadowUnlitTexturedFs,
	softParticleFs,
	softParticleVs,
	unlitTexturedFs,
	unlitTexturedVs,
} from "./shader3d";
import {
	bloomDownsampleFirstFs,
	bloomDownsampleFs,
	bloomUpsampleFs,
	blurFs as postBlurFs,
	colorMatrixFs,
	fullscreenVs,
	fxaaFs,
	outlineMaskFs,
	outlineMixFs,
	outlineWidthFs,
	saoFs,
	saoVs,
	toneMapFs,
} from "./post3d";
import {
	blitFs,
	pixelArtBillboardFs,
	pixelArtBillboardVs,
	pixelArtLitFs,
	pixelArtLitTexturedFs,
	pixelArtLitTexturedVs,
	pixelArtLitVs,
	pixelArtParticleFs,
	pixelArtParticleVs,
	pixelArtUnlitTexturedFs,
	pixelArtUnlitTexturedVs,
	postFs,
} from "./pixelArt3d";

// Every stage of the keyed programs as IR text: the generator and the web arms' first use read it.
export const PROGRAM_STAGES: string[][] = [
	["CORE", "fullscreenVs", glslIr(fullscreenVs)],
	["CORE", "copyFs", glslIr(copyFs)],
	["CORE", "toneMapFs", glslIr(toneMapFs)],
	["CORE", "bloomDownsampleFirstFs", glslIr(bloomDownsampleFirstFs)],
	["CORE", "bloomDownsampleFs", glslIr(bloomDownsampleFs)],
	["CORE", "bloomUpsampleFs", glslIr(bloomUpsampleFs)],
	["CORE", "outlineMaskFs", glslIr(outlineMaskFs)],
	["CORE", "outlineMixFs", glslIr(outlineMixFs)],
	["CORE", "outlineWidthFs", glslIr(outlineWidthFs)],
	["CORE", "particleVisualVs", glslIr(particleVisualVs)],
	["CORE", "particleVs", glslIr(particleVs)],
	["CORE", "particleFs", glslLinkedIr(particleFs, particleVs)],
	["CORE", "billboardVs", glslIr(billboardVs)],
	["CORE", "billboardFs", glslLinkedIr(billboardFs, billboardVs)],
	["CORE", "softParticleVs", glslIr(softParticleVs)],
	["CORE", "softParticleFs", glslLinkedIr(softParticleFs, softParticleVs)],
	["CORE", "litVs", glslIr(litVs)],
	["CORE", "litFs", glslLinkedIr(litFs, litVs)],
	["CORE", "shadowLitFs", glslLinkedIr(shadowLitFs, litVs)],
	["CORE", "litResidentVs", glslIr(litResidentVs)],
	["CORE", "litResidentFs", glslLinkedIr(litFs, litResidentVs)],
	["CORE", "litTexturedVs", glslIr(litTexturedVs)],
	["CORE", "litTexturedFs", glslLinkedIr(litTexturedFs, litTexturedVs)],
	["CORE", "shadowLitTexturedFs", glslLinkedIr(shadowLitTexturedFs, litTexturedVs)],
	["CORE", "unlitTexturedVs", glslIr(unlitTexturedVs)],
	["CORE", "unlitTexturedFs", glslLinkedIr(unlitTexturedFs, unlitTexturedVs)],
	["CORE", "shadowUnlitTexturedFs", glslLinkedIr(shadowUnlitTexturedFs, unlitTexturedVs)],
	["CORE", "saoVs", glslIr(saoVs)],
	["CORE", "saoFs", glslLinkedIr(saoFs, saoVs)],
	["CORE", "blurFs", glslIr(postBlurFs)],
	["CORE", "fxaaFs", glslIr(fxaaFs)],
	["CORE", "colorMatrixFs", glslIr(colorMatrixFs)],
	["CORE", "decalVs", glslIr(decalVs)],
	["CORE", "decalFs", glslLinkedIr(decalFs, decalVs)],
	["CORE", "lineVs", glslIr(lineVs)],
	["CORE", "lineFs", glslLinkedIr(lineFs, lineVs)],
	["CORE", "outlineVs", glslIr(outlineVs)],
	["CORE", "outlineFs", glslLinkedIr(outlineFs, outlineVs)],
	["PIXEL_ART", "fullscreenVs", glslIr(fullscreenVs)],
	["PIXEL_ART", "postFs", glslIr(postFs)],
	["PIXEL_ART", "blitFs", glslIr(blitFs)],
	["PIXEL_ART", "particleVisualPixelArtVs", glslIr(particleVisualPixelArtVs)],
	["PIXEL_ART", "billboardVs", glslIr(pixelArtBillboardVs)],
	["PIXEL_ART", "billboardFs", glslLinkedIr(pixelArtBillboardFs, pixelArtBillboardVs)],
	["PIXEL_ART", "particleVs", glslIr(pixelArtParticleVs)],
	["PIXEL_ART", "particleFs", glslLinkedIr(pixelArtParticleFs, pixelArtParticleVs)],
	["PIXEL_ART", "litVs", glslIr(pixelArtLitVs)],
	["PIXEL_ART", "litFs", glslLinkedIr(pixelArtLitFs, pixelArtLitVs)],
	["PIXEL_ART", "litTexturedVs", glslIr(pixelArtLitTexturedVs)],
	["PIXEL_ART", "litTexturedFs", glslLinkedIr(pixelArtLitTexturedFs, pixelArtLitTexturedVs)],
	["PIXEL_ART", "unlitTexturedVs", glslIr(pixelArtUnlitTexturedVs)],
	["PIXEL_ART", "unlitTexturedFs", glslLinkedIr(pixelArtUnlitTexturedFs,
		pixelArtUnlitTexturedVs)],
];

export function stageText(source: string, name: string): string | null {
	for (const stage of PROGRAM_STAGES) {
		if (stage[0] == source && stage[1] == name) { return stage[2]; }
	}
	return null;
}

export function programStageText(source: string, name: string): string {
	const text = stageText(source, name);
	if (text === null) { stop("no " + source + " stage '" + name + "'"); }
	return text;
}
