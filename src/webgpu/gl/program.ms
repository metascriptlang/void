import {
	GL_LEVELS_SUFFIX,
	GL_SAMPLES_SUFFIX,
	GL_TARGET_ROWS,
	GPUShaderModuleDescriptor,
	labelOf,
} from "../types.ms";
import { cache } from "./cache";
import { GL_COMPUTE_SHADER, GL_FRAGMENT_SHADER, GL_PROGRAM, GL_VERTEX_SHADER } from "./constants";
import { maxTextureUnits } from "./context";
import { nameObject } from "./debugGroup";
import { deferGlErrorCheck } from "./errors";
import { ShaderSlot } from "./shaderSlot";
import { stop } from "./stop";
import {
	oglCompileShader,
	oglLinkComputeProgram,
	oglLinkProgram,
	oglLog,
	oglUniform1i,
	oglUniformLocation,
	oglUseProgram,
} from "./glCalls";

export function checkEntryPoint(entryPoint: string, label: string | null): void {
	if (entryPoint != "" && entryPoint != "main") {
		stop(`GLSL enters at main, not '${entryPoint}', in ${labelOf(label)}`);
	}
}

function compileStage(
	stage: int32,
	code: string,
	entryPoint: string,
	label: string | null,
): uint32 {
	checkEntryPoint(entryPoint, label);
	const shader = oglCompileShader(stage, code);
	if (shader == 0) {
		const log: string = oglLog() as string;
		const stageName = stage == GL_VERTEX_SHADER
			? "vertex"
			: (stage == GL_COMPUTE_SHADER ? "compute" : "fragment");
		stop(`compiling the ${stageName} shader of ${labelOf(label)} failed:\n${log}`);
	}
	return shader;
}

export function link(ref slot: ShaderSlot, descriptor: GPUShaderModuleDescriptor): void {
	if (slot.compute) {
		const shader = compileStage(
			GL_COMPUTE_SHADER,
			descriptor.computeCode,
			descriptor.computeEntryPoint,
			descriptor.label,
		);
		slot.program = oglLinkComputeProgram(shader);
	} else {
		const vertex = compileStage(
			GL_VERTEX_SHADER,
			descriptor.vertexCode,
			descriptor.vertexEntryPoint,
			descriptor.label,
		);
		const fragment = compileStage(
			GL_FRAGMENT_SHADER,
			descriptor.fragmentCode,
			descriptor.fragmentEntryPoint,
			descriptor.label,
		);
		slot.program = oglLinkProgram(vertex, fragment);
	}
	if (slot.program == 0) {
		const log: string = oglLog() as string;
		stop(`linking the program of ${labelOf(descriptor.label)} failed:\n${log}`);
	}
}

export function resolveProgram(ref slot: ShaderSlot, descriptor: GPUShaderModuleDescriptor): void {
	resolveUniforms(slot, descriptor);
	resolveTextureUnits(slot, descriptor);
	slot.rows = oglUniformLocation(slot.program, GL_TARGET_ROWS);
	slot.rowsHeight = -1;
	nameObject(GL_PROGRAM, slot.program, descriptor.label);
	deferGlErrorCheck("createShaderModule", descriptor.label);
}

function resolveUniforms(ref slot: ShaderSlot, descriptor: GPUShaderModuleDescriptor): void {
	for (let u = 0; u < slot.uniformCount; u++) {
		const name = nativeNameOf(
			uniformNameOf(descriptor, slot.uniforms[u].binding),
			`uniform binding ${slot.uniforms[u].binding}`,
		);
		slot.uniforms[u].location = oglUniformLocation(slot.program, name);
	}
}

function uniformNameOf(descriptor: GPUShaderModuleDescriptor, binding: int32): string | null {
	for (let i = 0; i < descriptor.bindings.length; i++) {
		const kindName = descriptor.bindings[i].kind;
		if (kindName == "uniform" && descriptor.bindings[i].binding == binding) {
			return descriptor.bindings[i].nativeName;
		}
	}
	return null;
}

function resolveTextureUnits(ref slot: ShaderSlot, descriptor: GPUShaderModuleDescriptor): void {
	oglUseProgram(slot.program);
	let unit = 0;
	let p = 0;
	for (let i = 0; i < descriptor.bindings.length; i++) {
		const kindName = descriptor.bindings[i].kind;
		if (kindName != "sampler") { continue; }
		const name = nativeNameOf(
			descriptor.bindings[i].nativeName,
			`sampler binding ${descriptor.bindings[i].binding}`,
		);
		const location = oglUniformLocation(slot.program, name);
		slot.pairs[p].levels = oglUniformLocation(slot.program, name + GL_LEVELS_SUFFIX);
		slot.pairs[p].samples = oglUniformLocation(slot.program, name + GL_SAMPLES_SUFFIX);
		if (location != -1) {
			if (unit == maxTextureUnits) {
				stop(`a shader module samples over ${maxTextureUnits} textures`);
			}
			oglUniform1i(location, unit);
			slot.pairs[p].unit = unit;
			unit += 1;
		}
		p += 1;
	}
	oglUseProgram(cache.program);
}

function nativeNameOf(name: string | null, what: string): string {
	if (name !== null) { return name; }
	stop(`${what} needs its GLSL name in nativeName`);
}
