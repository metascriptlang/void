import {
	BindingKind,
	DUMMY_SAMPLER_BINDING,
	GPUBindGroupEntry,
	GPU_RESOURCE_GROUP,
	GPU_UNIFORM_GROUP,
} from "../types.ms";
import {
	ViewRecord,
	bindGroupRecords,
	bufferRecords,
	shaderRecords,
	slotIndex,
	slotOf,
	textureRecords,
	viewRecords,
} from "../pool.ms";
import { boundFacts, entryBytes, entryOf } from "../validate.ms";
import { BindGroupSlot, bindGroups } from "./bindGroup";
import { bound } from "./bound";
import { bufferName, buffers, growUniformShadowTo } from "./buffer";
import { cacheActiveTexture, cacheBindTextureSampler } from "./cache";
import { GL_SHADER_STORAGE_BUFFER, GL_TEXTURE_BASE_LEVEL, GL_TEXTURE_MAX_LEVEL } from "./constants";
import { pipelines } from "./pipeline";
import { dummySampler, samplerNameOf } from "./sampler";
import { ResourceBinding, ShaderSlot, TexturePair, UniformBinding } from "./shaderSlot";
import { textureName, textures } from "./texture";
import { ViewDimension, views } from "./view";
import {
	oglBindBufferRange,
	oglBindImageTexture,
	oglTexParameteri,
	oglUniform1i,
	oglUniform4fv,
} from "./glCalls";

@inline export function boundShader(): int32 {
	return shaderRecords.slotIndex(pipelines[slotOf(boundFacts.pipeline)].shader);
}

export function applyResources(shader: ShaderSlot): void {
	if (shader.pairCount == 0 && shader.storageCount == 0) { return; }
	bindResources(
		shader,
		bindGroups[bindGroupRecords.slotIndex(boundFacts.bindGroups[GPU_RESOURCE_GROUP])],
	);
}

function bindResources(shader: ShaderSlot, group: BindGroupSlot): void {
	for (let i = 0; i < shader.pairCount; i++) {
		const pair: Borrow<TexturePair> = shader.pairs[i];
		if (pair.unit < 0) { continue; }
		const view = group.entries[entryOf(group, pair.textureBinding)].textureView.id;
		bindSampledView(pair, viewRecords.slots[viewRecords.slotIndex(view)], group);
	}
	if (shader.storageCount == 0) { return; }
	for (let r = 0; r < shader.resourceCount; r++) {
		match (shader.resources[r].kind) {
			BindingKind.StorageBuffer => bindStorageBuffer(shader.resources[r], group),
			BindingKind.StorageTexture => bindStorageTexture(shader.resources[r], group),
			BindingKind.Uniform | BindingKind.Texture | BindingKind.Sampler => {},
		}
	}
}

function bindSampledView(pair: TexturePair, view: ViewRecord, group: BindGroupSlot): void {
	const t = textureRecords.slotIndex(view.texture);
	const sampler = pair.samplerBinding == DUMMY_SAMPLER_BINDING
		? dummySampler
		: samplerNameOf(group.entries[entryOf(group, pair.samplerBinding)].sampler.id);
	cacheBindTextureSampler(pair.unit, textures[t].target, textureName(t), sampler);
	if (pair.levels != -1) { oglUniform1i(pair.levels, view.mipCount); }
	if (pair.samples != -1) { oglUniform1i(pair.samples, textureRecords.slots[t].sampleCount); }
	const lastMip = view.baseMip + view.mipCount - 1;
	if (textures[t].baseLevel != view.baseMip || textures[t].maxLevel != lastMip) {
		cacheActiveTexture(pair.unit);
		oglTexParameteri(textures[t].target, GL_TEXTURE_BASE_LEVEL, view.baseMip);
		oglTexParameteri(textures[t].target, GL_TEXTURE_MAX_LEVEL, lastMip);
		textures[t].baseLevel = view.baseMip;
		textures[t].maxLevel = lastMip;
	}
}

function bindStorageBuffer(resource: ResourceBinding, group: BindGroupSlot): void {
	const entry: Borrow<GPUBindGroupEntry> = group.entries[entryOf(group, resource.binding)];
	const b = bufferRecords.slotIndex(entry.buffer.id);
	const bytes = entryBytes(entry, bufferRecords.slots[b].size);
	oglBindBufferRange(
		GL_SHADER_STORAGE_BUFFER,
		resource.nativeSlot as uint32,
		bufferName(b),
		entry.offset,
		bytes,
	);
}

function bindStorageTexture(resource: ResourceBinding, group: BindGroupSlot): void {
	const entry: Borrow<GPUBindGroupEntry> = group.entries[entryOf(group, resource.binding)];
	const v = viewRecords.slotIndex(entry.textureView.id);
	const t = textureRecords.slotIndex(viewRecords.slots[v].texture);
	const layered = views[v].dimension != ViewDimension.TwoD;
	oglBindImageTexture(
		resource.nativeSlot,
		textureName(t),
		viewRecords.slots[v].baseMip,
		layered ? 1 : 0,
		layered ? 0 : viewRecords.slots[v].baseLayer,
		resource.access,
		textures[t].info.internalFormat,
	);
}

export function applyUniforms(shader: ShaderSlot): void {
	bound.uniformsDirty = false;
	if (shader.uniformCount == 0) { return; }
	const g = bindGroupRecords.slotIndex(boundFacts.bindGroups[GPU_UNIFORM_GROUP]);
	for (let u = 0; u < shader.uniformCount; u++) {
		const uniform: Borrow<UniformBinding> = shader.uniforms[u];
		const e = entryOf(bindGroups[g], uniform.binding);
		const dynamic = boundFacts.dynamicOffsets[bindGroupRecords.slots[g].dynamicIndex[e]];
		const offset = (dynamic as int64) + bindGroups[g].entries[e].offset;
		const b = bufferRecords.slotIndex(bindGroups[g].entries[e].buffer.id);
		if (uniform.location == -1) { continue; }
		growUniformShadowTo(b, offset + (uniform.count as int64) * 16);
		oglUniform4fv(uniform.location, uniform.count, buffers[b].shadow[0], offset);
	}
}
