import { GPUShaderModuleDescriptor } from "../webgpu/types.ms";
import { ShaderTarget } from "../shader/layout";
import { Program } from "../void3d/program";
import { Preset, ProgramKey, doorProgram, linksWhileRunning, programRow, forFrameLights } from "../void3d/gpu3d";
import { LIGHT_KIND_SPOT, LIGHT_RECORD_LENGTH, LIGHT_RECORD_SHAPE, LIGHT_UNIFORM_LENGTH } from "../void3d/gpu3d";
import { holdsShapedLight } from "../void3d/clusterFrame";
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

// The stored module keeps every binding, as Metal and D3D12 draw it: the constant folds the reads.
test "a Core lit key fixes its record maps off, once, and no other key changes" {
	const cut: ProgramKey = forFrameLights(RECEIVER, false, true);
	assert cut.noRecordMaps == linksWhileRunning();
	if (cut.noRecordMaps) {
		const whole: int32 = doorProgram(RECEIVER);
		const linked: int32 = doorProgram(cut);
		assert linked != whole && doorProgram(cut) == linked;
		assert textureSlotMask(linked) == textureSlotMask(whole);
		assert uniformSlotMask(linked) == uniformSlotMask(whole);
	}
	assert !forFrameLights(ProgramKey.of(Program.UnlitTextured), false, false).noRecordMaps;
	assert !forFrameLights(RECEIVER.withPreset(Preset.PixelArt), false, false).noRecordMaps;
}

test "the program of a frame lit by points alone reads no light shape, and only such a frame draws it" {
	const row: int32 = programRow(RECEIVER);
	const whole: GPUShaderModuleDescriptor = programModuleFor(row, ShaderTarget.Glsl300es);
	const cut: GPUShaderModuleDescriptor =
		programModuleFor(row, ShaderTarget.Glsl300es, ["POINT_LIGHTS_ONLY"]);
	assert cut.vertexCode == whole.vertexCode;
	assert shapeBody(whole.fragmentCode).includes("litTexelOf(");
	assert !shapeBody(cut.fragmentCode).includes("litTexelOf(");
	const key: ProgramKey = forFrameLights(RECEIVER, true, false);
	assert key.pointLightsOnly == linksWhileRunning() && !key.noRecordMaps;
	const both: ProgramKey = forFrameLights(RECEIVER, false, false);
	if (linksWhileRunning()) {
		assert doorProgram(key) != doorProgram(both) && doorProgram(both) == doorProgram(both);
		assert doorProgram(both) != doorProgram(forFrameLights(RECEIVER, false, true));
	}
	assert doorProgram(forFrameLights(RECEIVER, true, true)) == doorProgram(RECEIVER);
	let lights: Vec<float32> = [];
	for (let i = 0; i < LIGHT_UNIFORM_LENGTH + 2 * LIGHT_RECORD_LENGTH; i++) { lights.push(0.0); }
	assert !holdsShapedLight(lights);
	lights[LIGHT_UNIFORM_LENGTH + LIGHT_RECORD_LENGTH + LIGHT_RECORD_SHAPE + 3] = LIGHT_KIND_SPOT;
	assert holdsShapedLight(lights);
}

function shapeBody(code: string): string {
	const from = code.indexOf("{", code.indexOf(" litShapeOf("));
	return code.slice(from, code.indexOf("\n}", from));
}
