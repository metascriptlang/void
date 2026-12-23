import {
	DUMMY_SAMPLER_BINDING,
	GPUShaderStage,
	GPU_MAX_BIND_GROUP_ENTRIES,
	GPU_MAX_SHADER_BINDINGS,
	GPU_MAX_UNIFORM_BLOCKS,
	GPU_RESOURCE_GROUP,
	GPU_UNIFORM_GROUP,
} from "../types/constants.ms";
import { GPUShaderBinding, GPUShaderModuleDescriptor } from "../types/descriptors.ms";
import { GPUSupportedLimits } from "../types/deviceInfo.ms";
import { hasFlag } from "../types/flags.ms";
import { refuse, stopOnUnported } from "../types/stop.ms";

export function entryPoint(name: string): string { return name == "" ? "main" : name; }

function visibilityRefusal(binding: GPUShaderBinding, compute: boolean): string {
	const render = (GPUShaderStage.VERTEX as int32) | (GPUShaderStage.FRAGMENT as int32);
	const allowed = compute ? GPUShaderStage.COMPUTE as int32 : render;
	if (binding.visibility == 0 || (binding.visibility & ~allowed) != 0) {
		return `shader binding ${binding.binding} has visibility ${binding.visibility}, but a ` +
			`${compute ? "compute" : "vertex and fragment"} module allows only ${allowed}`;
	}
	return "";
}

function vertexWriteRefusal(binding: GPUShaderBinding): string {
	if (!hasFlag(binding.visibility, GPUShaderStage.VERTEX as int32)) { return ""; }
	const kind = binding.kind;
	const bufferType: string = binding.bufferType ?? "";
	const access: string = binding.storageAccess ?? "";
	const writes = kind == "storage-buffer" && bufferType == "storage" ||
		kind == "storage-texture" && (access == "write-only" || access == "read-write");
	return writes
		? `shader binding ${binding.binding} is writable storage in the vertex stage, which ` +
			"WebGPU does not allow"
		: "";
}

export function stageStorageRefusal(
	binding: int32,
	stage: string,
	blocks: int32,
	context: string,
): string {
	if (blocks > 0) { return ""; }
	return `shader binding ${binding} is a storage buffer read in the ${stage} stage, and ` +
		`${context} has no shader storage blocks there`;
}

// A uint or sint texture cannot be filtered (WebGPU's bind group layout rule, sokol's
// VALIDATE_SHADERDESC_NONFILTERING_SAMPLER_REQUIRED), so a sampler paired with one must be
// non-filtering.
function integerTexturePairRefusal(bindings: Readonly<Span<GPUShaderBinding>>): string {
	for (let i = 0; i < bindings.length; i++) {
		const kind = bindings[i].kind;
		const samplerType = bindings[i].samplerType;
		if (kind != "sampler" || bindings[i].textureBinding < 0 || samplerType == "non-filtering") {
			continue;
		}
		for (let j = 0; j < bindings.length; j++) {
			const textureKind = bindings[j].kind;
			const sampleType: string = bindings[j].sampleType ?? "";
			if (
				textureKind == "texture" &&
				bindings[j].binding == bindings[i].textureBinding &&
				(sampleType == "uint" || sampleType == "sint")
			) {
				return `sampler binding ${bindings[i].binding} is ` +
					`'${samplerType ?? "filtering"}' but pairs with the ${sampleType} texture ` +
					`binding ${bindings[j].binding}; an integer texture needs a non-filtering ` +
					"sampler";
			}
		}
	}
	return "";
}

function boundBefore(bindings: Readonly<Span<GPUShaderBinding>>, i: int32): boolean {
	for (let j = 0; j < i; j++) {
		if (bindings[j].kind == bindings[i].kind && bindings[j].binding == bindings[i].binding) {
			return true;
		}
	}
	return false;
}

function stageRefusal(
	bindings: Readonly<Span<GPUShaderBinding>>,
	stage: GPUShaderStage,
	stageName: string,
	limits: GPUSupportedLimits,
): string {
	let textures = 0;
	let samplers = 0;
	let storageBuffers = 0;
	let storageTextures = 0;
	for (let i = 0; i < bindings.length; i++) {
		const kind = bindings[i].kind;
		if (kind == null || (bindings[i].visibility & (stage as int32)) == 0) { continue; }
		if (bindings[i].binding == DUMMY_SAMPLER_BINDING || boundBefore(bindings, i)) { continue; }
		if (kind == "texture") { textures += 1; }
		if (kind == "sampler") { samplers += 1; }
		if (kind == "storage-buffer") { storageBuffers += 1; }
		if (kind == "storage-texture") { storageTextures += 1; }
	}
	const storageBufferLimit = stage == GPUShaderStage.VERTEX
		? limits.maxStorageBuffersInVertexStage
		: limits.maxStorageBuffersPerShaderStage;
	const storageBufferName = stage == GPUShaderStage.VERTEX
		? "maxStorageBuffersInVertexStage"
		: "maxStorageBuffersPerShaderStage";
	if (textures > limits.maxSampledTexturesPerShaderStage) {
		return `the ${stageName} stage binds ${textures} sampled textures, over ` +
			`maxSampledTexturesPerShaderStage ${limits.maxSampledTexturesPerShaderStage}`;
	}
	if (samplers > limits.maxSamplersPerShaderStage) {
		return `the ${stageName} stage binds ${samplers} samplers, over ` +
			`maxSamplersPerShaderStage ${limits.maxSamplersPerShaderStage}`;
	}
	if (storageBuffers > storageBufferLimit) {
		return `the ${stageName} stage binds ${storageBuffers} storage buffers, over ` +
			`${storageBufferName} ${storageBufferLimit}`;
	}
	if (storageTextures > limits.maxStorageTexturesPerShaderStage) {
		return `the ${stageName} stage binds ${storageTextures} storage textures, over ` +
			`maxStorageTexturesPerShaderStage ${limits.maxStorageTexturesPerShaderStage}`;
	}
	return "";
}

export function shaderStageRefusal(
	bindings: Readonly<Span<GPUShaderBinding>>,
	compute: boolean,
	limits: GPUSupportedLimits,
): string {
	const stages: GPUShaderStage[] = compute
		? [GPUShaderStage.COMPUTE]
		: [GPUShaderStage.VERTEX, GPUShaderStage.FRAGMENT];
	for (const stage of stages) {
		const stageName = stage == GPUShaderStage.COMPUTE
			? "compute"
			: stage == GPUShaderStage.VERTEX ? "vertex" : "fragment";
		const refusal = stageRefusal(bindings, stage, stageName, limits);
		if (refusal != "") { return refusal; }
	}
	return "";
}

export function shaderBindingsRefusal(
	bindings: Readonly<Span<GPUShaderBinding>>,
	compute: boolean,
	maxUniformBytes: int64,
): string {
	let uniforms = 0;
	let resources = 0;
	for (let i = 0; i < bindings.length; i++) {
		const kind = bindings[i].kind;
		if (kind == null) { continue; }
		const visibility = visibilityRefusal(bindings[i], compute);
		if (visibility != "") { return visibility; }
		const vertexWrite = vertexWriteRefusal(bindings[i]);
		if (vertexWrite != "") { return vertexWrite; }
		const binding = bindings[i].binding;
		const group = bindings[i].group;
		const expected = kind == "uniform" ? GPU_UNIFORM_GROUP : GPU_RESOURCE_GROUP;
		if (group != expected) {
			return `shader binding ${binding} (${kind}) belongs in group ${expected}, not ${group}`;
		}
		if (kind == "uniform") {
			const size = bindings[i].size;
			if (size <= 0) { return `uniform binding ${binding} needs its block size`; }
			if ((size as int64) > maxUniformBytes) {
				return `uniform binding ${binding} of ${size} bytes is over the limit of ` +
					`${maxUniformBytes}`;
			}
			uniforms += 1;
			if (uniforms > GPU_MAX_UNIFORM_BLOCKS) {
				return `a shader module has over ${GPU_MAX_UNIFORM_BLOCKS} uniform blocks`;
			}
		} else if (binding != DUMMY_SAMPLER_BINDING && !boundBefore(bindings, i)) {
			resources += 1;
			if (resources > GPU_MAX_BIND_GROUP_ENTRIES) {
				return `a shader module has over ${GPU_MAX_BIND_GROUP_ENTRIES} resources, the ` +
					"entries one bind group holds";
			}
		}
	}
	return integerTexturePairRefusal(bindings);
}

// A backend that has not ported a descriptor member calls the helper for its descriptor: a member
// at WebGPU's default passes, any other value stops naming the member, the value and the backend.
// PENDING3D: pcf5-comparison-sampler
@noinline export function stopOnUnportedShaderBindings(
	backend: string,
	descriptor: GPUShaderModuleDescriptor,
): void {
	for (const b of descriptor.bindings) {
		const sampleType: string = b.sampleType ?? "";
		if (
			sampleType != "" &&
			sampleType != "float" &&
			sampleType != "unfilterable-float" &&
			sampleType != "uint" &&
			sampleType != "sint"
		) {
			stopOnUnported(backend, `GPUShaderBinding.sampleType '${sampleType}'`);
		}
		const samplerType = b.samplerType;
		if (samplerType == "comparison") {
			stopOnUnported(backend, `GPUShaderBinding.samplerType 'comparison'`);
		}
	}
	stopOnUnportedMultisampledBindings(backend, descriptor);
}

// A backend that samples depth bindings and comparison samplers, as GL does through its
// sampler objects' compare mode, refuses only a multisampled binding.
@noinline export function stopOnUnportedMultisampledBindings(
	backend: string,
	descriptor: GPUShaderModuleDescriptor,
): void {
	for (const b of descriptor.bindings) {
		if (b.multisampled) { stopOnUnported(backend, `GPUShaderBinding.multisampled`); }
	}
}

@noinline export function stopOnUnportedShaderBytecode(
	backend: string,
	descriptor: GPUShaderModuleDescriptor,
): void {
	if (descriptor.vertexBytecode.length > 0) {
		stopOnUnported(backend, `GPUShaderModuleDescriptor.vertexBytecode`);
	}
	if (descriptor.fragmentBytecode.length > 0) {
		stopOnUnported(backend, `GPUShaderModuleDescriptor.fragmentBytecode`);
	}
	if (descriptor.computeBytecode.length > 0) {
		stopOnUnported(backend, `GPUShaderModuleDescriptor.computeBytecode`);
	}
}

// The descriptor-only rules of a shader module: one kind of code, each binding's stages and group,
// the binding counts a bind group holds, a uniform block's size against the uniform limit, the
// integer textures' samplers, and the workgroup against the compute limits.
export function shaderModuleRefusal(
	descriptor: GPUShaderModuleDescriptor,
	limits: GPUSupportedLimits,
): string {
	const compute = descriptor.computeCode != "" || descriptor.computeBytecode.length > 0;
	if (
		compute &&
		(
			descriptor.vertexCode != "" ||
				descriptor.fragmentCode != "" ||
				descriptor.vertexBytecode.length > 0 ||
				descriptor.fragmentBytecode.length > 0
		)
	) {
		return "a GPUShaderModule is either a compute module or a vertex and fragment module";
	}
	if (descriptor.bindings.length > GPU_MAX_SHADER_BINDINGS) {
		return `a shader module declares ${descriptor.bindings.length} bindings, over the limit ` +
			`of ${GPU_MAX_SHADER_BINDINGS}`;
	}
	const bindings = shaderBindingsRefusal(
		descriptor.bindings,
		compute,
		limits.maxUniformBufferBindingSize,
	);
	if (bindings != "") { return bindings; }
	const stages = shaderStageRefusal(descriptor.bindings, compute, limits);
	if (stages != "") { return stages; }
	const x = descriptor.workgroupSize[0];
	const y = descriptor.workgroupSize[1];
	const z = descriptor.workgroupSize[2];
	if (
		compute &&
		(x > limits.maxComputeWorkgroupSizeX ||
			y > limits.maxComputeWorkgroupSizeY ||
			z > limits.maxComputeWorkgroupSizeZ ||
			x * y * z > limits.maxComputeInvocationsPerWorkgroup)
	) {
		return `workgroupSize ${x}x${y}x${z} is over the limits ` +
			`${limits.maxComputeWorkgroupSizeX}x${limits.maxComputeWorkgroupSizeY}x` +
			`${limits.maxComputeWorkgroupSizeZ} ` +
			`and ${limits.maxComputeInvocationsPerWorkgroup} invocations`;
	}
	return "";
}

export function checkedShaderModule(
	descriptor: GPUShaderModuleDescriptor,
	limits: GPUSupportedLimits,
): void {
	refuse(shaderModuleRefusal(descriptor, limits));
}
