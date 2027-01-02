// The door and registerShader2d read a 2D program's reflection in place of its module, so the two
// must declare the same bindings.

import * as modules from "../void2d/shader2dModules";
import { GPUShaderBinding, GPUShaderModuleDescriptor } from "../webgpu/types.ms";

function read(module: GPUShaderModuleDescriptor): string {
	let out: string = module.label ?? "";
	for (const b of module.bindings) {
		const kind: string = b.kind ?? "";
		out += ` ${b.group}:${b.binding}:${kind}:${b.size}`;
	}
	return out;
}

test "each 2D program's reflection declares its module's bindings and holds no stage" {
	assert read(modules.void2dShaderReflection()) == read(modules.void2dShaderModule());
	assert modules.void2dShaderReflection().vertexCode == "" && modules.void2dShaderReflection().vertexBytecode.length == 0;
	assert read(modules.spriteShaderReflection()) == read(modules.spriteShaderModule());
	assert modules.spriteShaderReflection().vertexCode == "" && modules.spriteShaderReflection().vertexBytecode.length == 0;
	assert read(modules.uiShaderReflection()) == read(modules.uiShaderModule());
	assert modules.uiShaderReflection().vertexCode == "" && modules.uiShaderReflection().vertexBytecode.length == 0;
	assert read(modules.blurShaderReflection()) == read(modules.blurShaderModule());
	assert modules.blurShaderReflection().vertexCode == "" && modules.blurShaderReflection().vertexBytecode.length == 0;
	assert read(modules.spriteMultiShaderReflection()) == read(modules.spriteMultiShaderModule());
	assert modules.spriteMultiShaderReflection().vertexCode == "" && modules.spriteMultiShaderReflection().vertexBytecode.length == 0;
	assert read(modules.void2dPlainShaderReflection()) == read(modules.void2dPlainShaderModule());
	assert modules.void2dPlainShaderReflection().vertexCode == "" && modules.void2dPlainShaderReflection().vertexBytecode.length == 0;
	assert read(modules.spritePlainShaderReflection()) == read(modules.spritePlainShaderModule());
	assert modules.spritePlainShaderReflection().vertexCode == "" && modules.spritePlainShaderReflection().vertexBytecode.length == 0;
	assert read(modules.uiPlainShaderReflection()) == read(modules.uiPlainShaderModule());
	assert modules.uiPlainShaderReflection().vertexCode == "" && modules.uiPlainShaderReflection().vertexBytecode.length == 0;
	assert read(modules.spriteMultiPlainShaderReflection()) == read(modules.spriteMultiPlainShaderModule());
	assert modules.spriteMultiPlainShaderReflection().vertexCode == "" && modules.spriteMultiPlainShaderReflection().vertexBytecode.length == 0;
	assert read(modules.void2dProjectiveShaderReflection()) == read(modules.void2dProjectiveShaderModule());
	assert modules.void2dProjectiveShaderReflection().vertexCode == "" && modules.void2dProjectiveShaderReflection().vertexBytecode.length == 0;
	assert read(modules.boxInsideShaderReflection()) == read(modules.boxInsideShaderModule());
	assert modules.boxInsideShaderReflection().vertexCode == "" && modules.boxInsideShaderReflection().vertexBytecode.length == 0;
}
