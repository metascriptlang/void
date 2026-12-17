import { GPUShaderModuleDescriptor } from "../webgpu/types.ms";
import { ShaderTarget } from "../shader/layout";
import { Program } from "../void3d/program";
import { Preset, ProgramKey, doorProgram, linksWhileRunning, programRow, withoutRecordMaps } from "../void3d/gpu3d";
import { programModuleFor } from "../void3d/programIr.ms";
import { textureSlotMask, uniformSlotMask } from "../gpu/door";

const RECEIVER: ProgramKey = {
	...ProgramKey.of(Program.LitTextured), pbr: true, shadowed: true, shadowPcf5: true,
};

test "the program of a frame with no spot map, cube map or cookie reads none of them" {
	for (const target of [ShaderTarget.Glsl300es, ShaderTarget.Glsl430, ShaderTarget.Wgsl]) {
		const row: int32 = programRow(RECEIVER);
		const whole: GPUShaderModuleDescriptor = programModuleFor(row, target);
		const cut: GPUShaderModuleDescriptor = programModuleFor(row, target, ["NO_RECORD_MAPS"]);
		assert cut.vertexCode == whole.vertexCode;
		for (const map of ["spotShadowMap", "cubeShadowMap", "cookieTexture"]) {
			assert whole.fragmentCode.includes(map) && !cut.fragmentCode.includes(map);
		}
		assert cut.fragmentCode.includes("shadowDepthMap") && cut.fragmentCode.includes("lightRecords");
	}
}

test "a Core lit key drops its record maps, linked once, and no other key changes" {
	const cut: ProgramKey = withoutRecordMaps(RECEIVER);
	assert cut.noRecordMaps == linksWhileRunning();
	if (cut.noRecordMaps) {
		const whole: int32 = doorProgram(RECEIVER);
		const linked: int32 = doorProgram(cut);
		assert linked != whole && doorProgram(cut) == linked;
		assert (textureSlotMask(linked) & ~textureSlotMask(whole)) == 0;
		assert textureSlotMask(linked) != textureSlotMask(whole);
		assert uniformSlotMask(linked) == uniformSlotMask(whole);
	}
	assert !withoutRecordMaps(ProgramKey.of(Program.UnlitTextured)).noRecordMaps;
	assert !withoutRecordMaps(RECEIVER.withPreset(Preset.PixelArt)).noRecordMaps;
}
