// Prints one entry of a lowered module for a target and writes the text where the validators read:
// out/<target>Probe/ for scripts/validateWgsl.sh, scripts/validateHlsl.sh, naga and spirv-val.

import { Buffer } from "std/core/buffer";
import { byteAt, byteLength } from "std/core/string/bytes";
import { mkdir, readFileBytes, writeFile, writeFileBytes } from "std/fs";
import {
	programModule,
	programSource,
	stageSource,
	stageWords,
	wordsBase64,
} from "../shader/descriptor";
import { ShaderModule } from "../shader/ir";
import { ShaderTarget } from "../shader/layout";
import { stageBlob } from "../shader/program";
import { GPUShaderModuleDescriptor } from "../webgpu/types.ms";

function probePath(target: ShaderTarget, name: string, stage: string): string {
	const hlsl = stage == "comp" ? "cs" : stage == "frag" ? "ps" : "vs";
	return match (target) {
		ShaderTarget.Wgsl => "out/wgslProbe/" + name + ".wgsl",
		ShaderTarget.Hlsl5 => "out/hlslProbe/" + name + "." + hlsl + ".hlsl",
		ShaderTarget.Glsl430 => "out/glslProbe/" + name + ".430." + stage,
		ShaderTarget.Glsl300es => "out/glslProbe/" + name + ".es." + stage,
		ShaderTarget.Msl => "out/mslProbe/" + name + ".metal",
		ShaderTarget.Spirv => { throw new Error("probePath: SPIR-V is words, see printedSpirv"); },
	};
}

// The text of entry `entry` for `target`, or the printer's refusal; `stage` is comp, frag or vert.
export function printedProbe(
	m: ShaderModule,
	entry: int32,
	target: ShaderTarget,
	name: string,
	stage: string,
): string {
	const text = stageSource(m, entry, target);
	if (!text.ok) { return text.error; }
	const path = probePath(target, name, stage);
	const _out = mkdir("out");
	const _folder = mkdir(path.slice(0, path.lastIndexOf("/")));
	const _written = writeFile(path, text.value);
	return text.value;
}

// Entry 0 as the vertex stage, entry 1 as the fragment stage of one program: their files differ in
// name where the target's suffix is the same for both.
export function printedFor(
	m: ShaderModule,
	entry: int32,
	target: ShaderTarget,
	name: string,
): string {
	const vertex = entry == 0;
	const file = match (target) {
		ShaderTarget.Wgsl | ShaderTarget.Msl | ShaderTarget.Spirv => name + (vertex ? "Vs" : "Fs"),
		ShaderTarget.Hlsl5 | ShaderTarget.Glsl430 | ShaderTarget.Glsl300es => name,
	};
	return printedProbe(m, entry, target, file, vertex ? "vert" : "frag");
}

// The words of entry `entry` as SPIR-V, written to out/spirvProbe/<name>.spv, or the printer's
// refusal as a message.
export function printedSpirv(m: ShaderModule, entry: int32, name: string): string {
	const words = stageWords(m, entry);
	if (!words.ok) { return words.error; }
	const _out = mkdir("out");
	const _folder = mkdir("out/spirvProbe");
	const _written = writeFileBytes("out/spirvProbe/" + name + ".spv",
		Buffer.fromString(wordsBase64(words.value), "base64"));
	return "";
}

// On a host with fxc or xcrun the descriptor carries DXBC or a metallib and no text: the text is then
// the one this binary prints, and "" unless the descriptor's blob is the cache file that text keys.
export function fragmentText(module: GPUShaderModuleDescriptor, vs: string, fs: string): string {
	if (module.fragmentCode != "") { return module.fragmentCode; }
	const m = programModule(vs, fs, []);
	if (!m.ok) { return ""; }
	let language = "hlsl5";
	let target = ShaderTarget.Hlsl5;
	when (macos) {
		language = "metal_macos";
		target = ShaderTarget.Msl;
	}
	const source = programSource(m.value, target);
	if (!source.ok) { return ""; }
	const s = source.value;
	const file = readFileBytes(stageBlob(language, "fragment", s.fragmentCode, s.entryPoint, "").path);
	if (!file.ok || file.value.length != module.fragmentBytecode.length) { return ""; }
	for (let i = 0; i < module.fragmentBytecode.length; i++) {
		if (module.fragmentBytecode[i] != file.value[i]) { return ""; }
	}
	return s.fragmentCode;
}
