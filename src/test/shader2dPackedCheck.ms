// The arms an Android build takes hold each stage compressed; each unpacks to the stage of the arm
// as printed, so a stale or damaged constant fails here, not at a draw.

import * as spirv from "../void2d/shader2dModules/spirv";
import * as spirvPacked from "../void2d/shader2dModules/spirvPacked";
import * as gles from "../void2d/shader2dModules/glsl300es";
import * as glesPacked from "../void2d/shader2dModules/glsl300esPacked";
import { encodeBase64 } from "std/crypto/encoding";
import { GPUShaderModuleDescriptor } from "../webgpu/types.ms";

function same(a: GPUShaderModuleDescriptor, b: GPUShaderModuleDescriptor): boolean {
	return (a.vertexCode ?? "") == (b.vertexCode ?? "") && (a.fragmentCode ?? "") == (b.fragmentCode ?? "") &&
		[...a.vertexBytecode].encodeBase64() == [...b.vertexBytecode].encodeBase64() &&
		[...a.fragmentBytecode].encodeBase64() == [...b.fragmentBytecode].encodeBase64();
}

test "each packed 2D stage unpacks to the stage as printed" {
	assert same(spirv.void2dShaderModule(), spirvPacked.void2dShaderModule());
	assert same(gles.void2dShaderModule(), glesPacked.void2dShaderModule());
	assert same(spirv.spriteShaderModule(), spirvPacked.spriteShaderModule());
	assert same(gles.spriteShaderModule(), glesPacked.spriteShaderModule());
	assert same(spirv.uiShaderModule(), spirvPacked.uiShaderModule());
	assert same(gles.uiShaderModule(), glesPacked.uiShaderModule());
	assert same(spirv.blurShaderModule(), spirvPacked.blurShaderModule());
	assert same(gles.blurShaderModule(), glesPacked.blurShaderModule());
	assert same(spirv.spriteMultiShaderModule(), spirvPacked.spriteMultiShaderModule());
	assert same(gles.spriteMultiShaderModule(), glesPacked.spriteMultiShaderModule());
	assert same(spirv.void2dPlainShaderModule(), spirvPacked.void2dPlainShaderModule());
	assert same(gles.void2dPlainShaderModule(), glesPacked.void2dPlainShaderModule());
	assert same(spirv.spritePlainShaderModule(), spirvPacked.spritePlainShaderModule());
	assert same(gles.spritePlainShaderModule(), glesPacked.spritePlainShaderModule());
	assert same(spirv.uiPlainShaderModule(), spirvPacked.uiPlainShaderModule());
	assert same(gles.uiPlainShaderModule(), glesPacked.uiPlainShaderModule());
	assert same(spirv.spriteMultiPlainShaderModule(), spirvPacked.spriteMultiPlainShaderModule());
	assert same(gles.spriteMultiPlainShaderModule(), glesPacked.spriteMultiPlainShaderModule());
	assert same(spirv.void2dProjectiveShaderModule(), spirvPacked.void2dProjectiveShaderModule());
	assert same(gles.void2dProjectiveShaderModule(), glesPacked.void2dProjectiveShaderModule());
	assert same(spirv.boxInsideShaderModule(), spirvPacked.boxInsideShaderModule());
	assert same(gles.boxInsideShaderModule(), glesPacked.boxInsideShaderModule());
}
