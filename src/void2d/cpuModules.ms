// void2d's programs in a CPU build (-d:voidCpu): the stages shader2dModules.ms holds as text for a
// GPU, as functions.
import { glslIr, glslLinkedIr } from "../shader/emit";
import { cpuShaderModule } from "../shader/program/cpuModule";
import { GPUShaderModuleDescriptor } from "../webgpu/types.ms";
import {
	blurFs,
	blurVs,
	boxInsideFs,
	boxInsideVs,
	fs,
	plainFs,
	plainVs,
	projectiveFs,
	projectiveVs,
	spriteFs,
	spriteMultiFs,
	spriteMultiPlainFs,
	spriteMultiPlainVs,
	spriteMultiVs,
	spritePlainFs,
	spritePlainVs,
	spriteVs,
	uiFs,
	uiPlainFs,
	uiPlainVs,
	uiVs,
	vs,
} from "./shader2d";

export function blurShaderModule(): GPUShaderModuleDescriptor {
	return cpuShaderModule("blur", glslIr(blurVs), glslLinkedIr(blurFs, blurVs), []);
}

export function spriteShaderModule(): GPUShaderModuleDescriptor {
	return cpuShaderModule("sprite", glslIr(spriteVs), glslLinkedIr(spriteFs, spriteVs), []);
}

export function spriteMultiShaderModule(): GPUShaderModuleDescriptor {
	return cpuShaderModule(
		"spriteMulti",
		glslIr(spriteMultiVs),
		glslLinkedIr(spriteMultiFs, spriteMultiVs),
		[],
	);
}

export function uiShaderModule(): GPUShaderModuleDescriptor {
	return cpuShaderModule("ui", glslIr(uiVs), glslLinkedIr(uiFs, uiVs), []);
}

export function void2dShaderModule(): GPUShaderModuleDescriptor {
	return cpuShaderModule("void2d", glslIr(vs), glslLinkedIr(fs, vs), []);
}

export function void2dPlainShaderModule(): GPUShaderModuleDescriptor {
	return cpuShaderModule("void2dPlain", glslIr(plainVs), glslLinkedIr(plainFs, plainVs), []);
}

export function spritePlainShaderModule(): GPUShaderModuleDescriptor {
	return cpuShaderModule(
		"spritePlain",
		glslIr(spritePlainVs),
		glslLinkedIr(spritePlainFs, spritePlainVs),
		[],
	);
}

export function spriteMultiPlainShaderModule(): GPUShaderModuleDescriptor {
	return cpuShaderModule(
		"spriteMultiPlain",
		glslIr(spriteMultiPlainVs),
		glslLinkedIr(spriteMultiPlainFs, spriteMultiPlainVs),
		[],
	);
}

export function uiPlainShaderModule(): GPUShaderModuleDescriptor {
	return cpuShaderModule("uiPlain", glslIr(uiPlainVs), glslLinkedIr(uiPlainFs, uiPlainVs), []);
}

export function void2dProjectiveShaderModule(): GPUShaderModuleDescriptor {
	return cpuShaderModule(
		"void2dProjective",
		glslIr(projectiveVs),
		glslLinkedIr(projectiveFs, projectiveVs),
		[],
	);
}

export function boxInsideShaderModule(): GPUShaderModuleDescriptor {
	return cpuShaderModule(
		"boxInside",
		glslIr(boxInsideVs),
		glslLinkedIr(boxInsideFs, boxInsideVs),
		[],
	);
}
