import { vec2f, vec3f, vec4f } from "../shader/std";
import { SampleUv } from "../void3d/shader3d";
import { appMaterial, blockSlot, programFor, rowIndexOf, slotIn, textureCount, viewsIn } from "../void3d/appMaterial";
import {
	SurfaceEffectBindings, SurfaceEffects, colorDissolveEdge, dissolveSurface, fadeWithDistance, keyOutColor,
	noSurfaceEffects, playFlipbook,
} from "../void3d/surfaceEffects";

appMaterial(dissolvingPbr, [
	"litTexturedPbr", "litTexturedPbrShadowed", "litTexturedPbrMapsNormalMapShadowed", "skinLitTexturedPbrShadowed",
	"shadowLitTextured",
], [dissolveSurface, colorDissolveEdge]);
appMaterial(playingPbr, ["litTexturedPbrMaps", "litTexturedPbrEmissiveMapsCutout"],
	[playFlipbook, keyOutColor, fadeWithDistance]);

function under(effects: SurfaceEffects, time: float32): SurfaceEffectBindings {
	return {
		surfaceEffects: effects,
		frameParams: { frame: vec4f(time, 0.0, 0.0, 0.0), cameraPosition: vec4f(0.0, 0.0, 4.0, 1.0) },
	};
}

function near(a: float32, b: float32): boolean {
	return Math.abs(a - b) < 0.0001;
}

test "a flipbook reads the cell its frame names, and the whole sheet with no frames" {
	const sample: SampleUv = { baseUv: vec2f(0.5, 0.5), nextUv: vec2f(0.5, 0.5), blend: 0.0 };
	const sheet: SurfaceEffects = {
		...noSurfaceEffects(), flipbookGrid: vec4f(2.0, 2.0, 4.0, 2.0), flipbookPlay: vec4f(0.0, 0.0, 1.0, 1.0),
	};
	const shown = playFlipbook(sample, under(sheet, 1.75));
	assert near(shown.baseUv.x, 0.75) && near(shown.baseUv.y, 0.75);
	assert near(shown.nextUv.x, 0.25) && near(shown.nextUv.y, 0.25) && near(shown.blend, 0.5);
	const whole = playFlipbook(sample, under(noSurfaceEffects(), 1.75));
	assert near(whole.baseUv.x, 0.5) && whole.blend == 0.0;
}

test "a surface half way through its fade is half as opaque, and keeps its alpha with no fade" {
	const lit = { color: vec4f(0.2, 0.4, 0.6, 0.8), worldPosition: vec3f(0.0) };
	const range: SurfaceEffects = { ...noSurfaceEffects(), distanceFade: vec4f(2.0, 6.0, 0.0, 0.0) };
	assert near(fadeWithDistance(lit, under(range, 0.0)).color.a, 0.4);
	assert near(fadeWithDistance(lit, under(noSurfaceEffects(), 0.0)).color.a, 0.8);
}

test "a family of effects adds one block and one texture to a pbr row and to the row that casts it" {
	assert dissolvingPbr.textureCount() == 1;
	for (const program of dissolvingPbr.programs) {
		assert dissolvingPbr.slotIn(program) >= 0 && dissolvingPbr.viewsIn(program)[0] >= 0;
	}
	assert dissolvingPbr.programFor(rowIndexOf("shadowLitTextured")) >= 0;
	assert playingPbr.textureCount() == 0 && playingPbr.blockSlot() >= 0;
}
