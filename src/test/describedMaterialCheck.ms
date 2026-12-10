import { RenderState } from "../gpu/state";
import { Program, MATERIAL_COLOR } from "../void3d/gpu3d";
import { MaterialKind } from "../void3d/materialKind";
import { Material, Phase, NO_UNIFORMS } from "../void3d/material";
import { MaterialDescription, ShadowCasting, ShadowCulling, onlyUniformsDiffer } from "../void3d/materialDescription";
import { addDescribedMaterial, writeDescribedUniforms, releaseDescribedMaterial } from "../void3d/describedMaterial";
import { DrawContext } from "../void3d/draw";
import { NO_TEXTURE } from "../void3d/texture";

function white(length: int32): Vec<float32> {
	let values: Vec<float32> = new Array(length);
	for (let i: int32 = 0; i < 4; i += 1) { values[MATERIAL_COLOR + i] = 1.0; }
	return values;
}

function cardShadow(): MaterialDescription {
	return {
		...MaterialDescription.of(Program.Lit, MaterialKind.Opaque),
		uniforms: white(8),
		castShadows: ShadowCasting.Only,
		receiveShadows: false,
		shadowCulling: ShadowCulling.None,
	};
}

test "a description makes the material the host code builds by hand" {
	const made: Material = Material.described(cardShadow(), NO_TEXTURE, NO_UNIFORMS);
	const hand: Material = Material.plain(Program.Lit, RenderState.defaults(), Phase.Opaque)
		.withShadows(ShadowCasting.Only, false)
		.withShadowCulling(ShadowCulling.None);
	assert made.program.program == hand.program.program && made.program.shadowed == hand.program.shadowed;
	assert made.program.cutout == hand.program.cutout;
	assert made.pass.depthWrite == hand.pass.depthWrite && made.pass.culling == hand.pass.culling;
	assert made.pass.blendSource == hand.pass.blendSource && made.pass.blendDestination == hand.pass.blendDestination;
	assert made.phase == hand.phase && made.castShadows == hand.castShadows;
	assert made.shadowCulling == hand.shadowCulling && made.staticShadows == hand.staticShadows;
}

test "a described material takes its block at the program's slot, and its release frees the block" {
	const context: DrawContext = DrawContext.withUniformCapacity(64);
	const shadow = addDescribedMaterial(context, cardShadow(), NO_TEXTURE);
	assert shadow.ok && shadow.value.uniforms.length == 8;
	const dust = addDescribedMaterial(context, {
		...MaterialDescription.of(Program.ParticleVisual, MaterialKind.Add), uniforms: [1, 1, 1, 1, 1, 0, 1, 0],
	}, NO_TEXTURE);
	assert dust.ok && dust.value.uniforms.slot != shadow.value.uniforms.slot;
	let half: Vec<float32> = white(8);
	for (let i: int32 = 0; i < 4; i += 1) { half[MATERIAL_COLOR + i] = 0.5; }
	const dimmer: MaterialDescription = { ...cardShadow(), uniforms: half };
	assert onlyUniformsDiffer(cardShadow(), dimmer);
	assert writeDescribedUniforms(context, shadow.value, dimmer).ok;
	assert context.uniforms.values[shadow.value.uniforms.offset + MATERIAL_COLOR] == 0.5;
	assert releaseDescribedMaterial(context, shadow.value).ok;
	assert !context.hasMaterial(shadow.value.material);
	assert !writeDescribedUniforms(context, shadow.value, dimmer).ok;
	assert releaseDescribedMaterial(context, dust.value).ok;
}

test "a description whose values miss the program's block is refused by name" {
	const context: DrawContext = DrawContext.withUniformCapacity(64);
	const short = addDescribedMaterial(context, { ...cardShadow(), uniforms: [1, 1, 1] }, NO_TEXTURE);
	assert !short.ok && short.error == "Lit's material block holds 8 floats, not 3";
	assert !onlyUniformsDiffer(cardShadow(), { ...cardShadow(), texture: "dust.png" });
	assert !onlyUniformsDiffer(cardShadow(), { ...cardShadow(), uniforms: [1, 1, 1] });
}
