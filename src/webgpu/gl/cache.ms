import { GPU_MAX_COLOR_ATTACHMENTS, GPU_MAX_VERTEX_ATTRIBUTES } from "../types.ms";
import { BlendState, defaultBlend } from "./blend";
import {
	GL_ALWAYS,
	GL_ARRAY_BUFFER,
	GL_BACK,
	GL_BLEND,
	GL_CULL_FACE,
	GL_CURRENT_PROGRAM,
	GL_CW,
	GL_DEPTH_TEST,
	GL_DITHER,
	GL_ELEMENT_ARRAY_BUFFER,
	GL_FUNC_ADD,
	GL_KEEP,
	GL_ONE,
	GL_POLYGON_OFFSET_FILL,
	GL_SAMPLE_ALPHA_TO_COVERAGE,
	GL_SCISSOR_TEST,
	GL_STENCIL_TEST,
	GL_TEXTURE_2D,
	GL_TEXTURE_2D_ARRAY,
	GL_TEXTURE_3D,
	GL_TEXTURE_CUBE_MAP,
	GL_UNPACK_IMAGE_HEIGHT,
	GL_UNPACK_ROW_LENGTH,
	GL_ZERO,
} from "./constants";
import { MAX_TEXTURE_UNITS, maxTextureUnits, maxVertexAttributes } from "./context";
import { resetDesktopState, setPrimitiveRestart, unbindMultisampleTexture } from "./profile";
import {
	oglActiveTexture,
	oglBindBuffer,
	oglBindSampler,
	oglBindTexture,
	oglBindVertexArray,
	oglBlendColor,
	oglBlendEquationSeparate,
	oglBlendFuncSeparate,
	oglColorMask,
	oglCreateVertexArray,
	oglCullFace,
	oglDeleteVertexArray,
	oglDepthFunc,
	oglDepthMask,
	oglDepthRange,
	oglDisable,
	oglDisableVertexAttribArray,
	oglEnable,
	oglFrontFace,
	oglGetInteger,
	oglPixelStore,
	oglPolygonOffset,
	oglStencilFunc,
	oglStencilMask,
	oglStencilOp,
	oglUseProgram,
} from "./glCalls";

const COLOR_WRITE_ALL = 0xF;

struct CachedAttribute {
	enabled: boolean;
	buffer: uint32;
	size: int32;
	attributeType: int32;
	normalized: int32;
	integer: boolean;
	stride: int32;
	offset: int64;
	divisor: int32;
}

struct CachedUnit {
	target: int32;
	texture: uint32;
	sampler: uint32;
}

struct StateCache {
	program: uint32;
	vertexBuffer: uint32;
	indexBuffer: uint32;
	storedVertexBuffer: uint32;
	storedIndexBuffer: uint32;
	activeTexture: int32;
	storedUnit: CachedUnit;
	depthCompare: int32;
	depthWrite: boolean;
	stencilMask: int32;
	stencilEnabled: boolean;
	blends: BlendState[4];
	blendConstantSet: boolean;
	depthRangeSet: boolean;
	primitiveRestart: boolean;
	polygonOffset: boolean;
	depthClamp: boolean;
	wireframe: boolean;
	offsetFactor: float64;
	offsetUnits: float64;
	writeMasks: int32[4];
	cullFace: int32;
	frontFace: int32;
	sampleCount: int32;
	unpackRowLength: int32;
	unpackImageHeight: int32;
}

export struct BindStats {
	vertexBuffers: int64;
	indexBuffers: int64;
	shaderResources: int64;
	samplers: int64;
}

export let cache: StateCache = { program: 0 };
export let cachedAttributes: Vec<CachedAttribute> = [];
let cachedUnits: Vec<CachedUnit> = [];
export let stats: BindStats = { vertexBuffers: 0 };

export function bindStats(): BindStats { return stats; }

let vertexArray: uint32 = 0;

export function openVertexArray(): void {
	vertexArray = oglCreateVertexArray();
	oglBindVertexArray(vertexArray);
}

export function closeVertexArray(): void {
	oglDeleteVertexArray(vertexArray);
	vertexArray = 0;
}

export function cacheBindBuffer(target: int32, name: uint32): void {
	if (target == GL_ARRAY_BUFFER) {
		if (cache.vertexBuffer != name) {
			cache.vertexBuffer = name;
			oglBindBuffer(target, name);
		}
	} else if (cache.indexBuffer != name) {
		cache.indexBuffer = name;
		oglBindBuffer(target, name);
		stats.indexBuffers += 1;
	}
}

export function cacheStoreBuffer(target: int32): void {
	if (target == GL_ARRAY_BUFFER) {
		cache.storedVertexBuffer = cache.vertexBuffer;
	} else {
		cache.storedIndexBuffer = cache.indexBuffer;
	}
}

export function cacheRestoreBuffer(target: int32): void {
	if (target == GL_ARRAY_BUFFER) {
		if (cache.storedVertexBuffer != 0) {
			cacheBindBuffer(target, cache.storedVertexBuffer);
			cache.storedVertexBuffer = 0;
		}
	} else if (cache.storedIndexBuffer != 0) {
		cacheBindBuffer(target, cache.storedIndexBuffer);
		cache.storedIndexBuffer = 0;
	}
}

export function cacheClearBuffers(force: boolean): void {
	if (force || cache.vertexBuffer != 0) {
		oglBindBuffer(GL_ARRAY_BUFFER, 0);
		cache.vertexBuffer = 0;
	}
	if (force || cache.indexBuffer != 0) {
		oglBindBuffer(GL_ELEMENT_ARRAY_BUFFER, 0);
		cache.indexBuffer = 0;
	}
}

export function cacheInvalidateBuffer(name: uint32): void {
	if (name == cache.vertexBuffer) {
		cache.vertexBuffer = 0;
		oglBindBuffer(GL_ARRAY_BUFFER, 0);
	}
	if (name == cache.indexBuffer) {
		cache.indexBuffer = 0;
		oglBindBuffer(GL_ELEMENT_ARRAY_BUFFER, 0);
	}
	if (name == cache.storedVertexBuffer) { cache.storedVertexBuffer = 0; }
	if (name == cache.storedIndexBuffer) { cache.storedIndexBuffer = 0; }
	for (let i = 0; i < cachedAttributes.length; i++) {
		if (cachedAttributes[i].buffer == name) { cachedAttributes[i].buffer = 0; }
	}
}

export function cacheUnpack(target: int32, rowLength: int32, imageHeight: int32): void {
	if (cache.unpackRowLength != rowLength) {
		cache.unpackRowLength = rowLength;
		oglPixelStore(GL_UNPACK_ROW_LENGTH, rowLength);
	}
	if (
		(target == GL_TEXTURE_3D || target == GL_TEXTURE_2D_ARRAY) &&
		cache.unpackImageHeight != imageHeight
	) {
		cache.unpackImageHeight = imageHeight;
		oglPixelStore(GL_UNPACK_IMAGE_HEIGHT, imageHeight);
	}
}

export function cacheActiveTexture(unit: int32): void {
	if (cache.activeTexture != unit) {
		cache.activeTexture = unit;
		oglActiveTexture(unit);
	}
}

export function cacheClearUnits(force: boolean): void {
	for (let i = 0; i < maxTextureUnits; i++) {
		if (force || cachedUnits[i].texture != 0) {
			oglActiveTexture(i);
			oglBindTexture(GL_TEXTURE_2D, 0);
			oglBindTexture(GL_TEXTURE_CUBE_MAP, 0);
			oglBindTexture(GL_TEXTURE_2D_ARRAY, 0);
			oglBindTexture(GL_TEXTURE_3D, 0);
			unbindMultisampleTexture();
			oglBindSampler(i, 0);
			cachedUnits[i] = { target: 0, texture: 0, sampler: 0 };
			cache.activeTexture = i;
		}
	}
}

export function cacheBindTextureSampler(
	unit: int32,
	target: int32,
	texture: uint32,
	sampler: uint32,
): void {
	if (unit >= maxTextureUnits) { return; }
	const slot = cachedUnits[unit];
	if (slot.target != target || slot.texture != texture || slot.sampler != sampler) {
		cacheActiveTexture(unit);
		if (target != slot.target && slot.target != 0) { oglBindTexture(slot.target, 0); }
		if (target != 0) {
			oglBindTexture(target, texture);
			stats.shaderResources += 1;
		}
		oglBindSampler(unit, sampler);
		stats.samplers += 1;
		cachedUnits[unit] = { target: target, texture: texture, sampler: sampler };
	}
}

export function cacheStoreUnit0(): void { cache.storedUnit = cachedUnits[0]; }

export function cacheRestoreUnit0(): void {
	const stored = cache.storedUnit;
	if (stored.texture != 0) {
		cacheBindTextureSampler(0, stored.target, stored.texture, stored.sampler);
		cache.storedUnit = { target: 0, texture: 0, sampler: 0 };
	}
}

export function cacheInvalidateTextureSampler(texture: uint32, sampler: uint32): void {
	for (let i = 0; i < maxTextureUnits; i++) {
		const slot = cachedUnits[i];
		const matches = (texture != 0 && slot.texture == texture) ||
			(sampler != 0 && slot.sampler == sampler);
		if (slot.target != 0 && matches) {
			cacheActiveTexture(i);
			oglBindTexture(slot.target, 0);
			oglBindSampler(i, 0);
			cachedUnits[i] = { target: 0, texture: 0, sampler: 0 };
		}
	}
	const stored = cache.storedUnit;
	if (
		(texture != 0 && stored.texture == texture) ||
		(sampler != 0 && stored.sampler == sampler)
	) {
		cache.storedUnit = { target: 0, texture: 0, sampler: 0 };
	}
}

export function cacheUseProgram(program: uint32): void {
	if (program == cache.program) { return; }
	cache.program = program;
	oglUseProgram(program);
}

export function cacheInvalidateProgram(program: uint32): void {
	if (program == cache.program) {
		cache.program = 0;
		oglUseProgram(0);
	}
}

export function cacheUnmaskColors(): void {
	let masked = false;
	for (let i = 0; i < GPU_MAX_COLOR_ATTACHMENTS; i++) {
		masked = masked || cache.writeMasks[i] != COLOR_WRITE_ALL;
		cache.writeMasks[i] = COLOR_WRITE_ALL;
	}
	if (masked) { oglColorMask(COLOR_WRITE_ALL); }
}

export function cacheUnmaskDepth(): void {
	if (!cache.depthWrite) {
		cache.depthWrite = true;
		oglDepthMask(1);
	}
	if (cache.depthCompare != GL_ALWAYS) {
		cache.depthCompare = GL_ALWAYS;
		oglDepthFunc(GL_ALWAYS);
	}
}

export function cacheUnmaskStencil(): void {
	if (cache.stencilMask == 0xFF) { return; }
	cache.stencilMask = 0xFF;
	oglStencilMask(0xFF);
}

export function resetStateCache(): void {
	oglBindVertexArray(vertexArray);
	cache = { program: 0 };
	cachedAttributes = [];
	cachedUnits = [];
	for (let i = 0; i < GPU_MAX_VERTEX_ATTRIBUTES; i++) {
		cachedAttributes.push({ enabled: false, divisor: -1 });
	}
	for (let i = 0; i < MAX_TEXTURE_UNITS; i++) { cachedUnits.push({ target: 0 }); }
	cacheClearBuffers(true);
	cacheClearUnits(true);
	for (let i = 0; i < maxVertexAttributes; i++) { oglDisableVertexAttribArray(i); }
	cache.program = oglGetInteger(GL_CURRENT_PROGRAM) as uint32;
	cache.depthCompare = GL_ALWAYS;
	cache.depthWrite = false;
	oglEnable(GL_DEPTH_TEST);
	oglDepthFunc(GL_ALWAYS);
	oglDepthMask(0);
	oglDisable(GL_STENCIL_TEST);
	oglStencilFunc(GL_ALWAYS, 0, 0);
	oglStencilOp(GL_KEEP, GL_KEEP, GL_KEEP);
	oglStencilMask(0);
	cache.stencilMask = 0;
	for (let i = 0; i < GPU_MAX_COLOR_ATTACHMENTS; i++) { cache.blends[i] = defaultBlend(); }
	oglDisable(GL_BLEND);
	oglBlendFuncSeparate(GL_ONE, GL_ZERO, GL_ONE, GL_ZERO);
	oglBlendEquationSeparate(GL_FUNC_ADD, GL_FUNC_ADD);
	oglBlendColor(0, 0, 0, 0);
	for (let i = 0; i < GPU_MAX_COLOR_ATTACHMENTS; i++) { cache.writeMasks[i] = COLOR_WRITE_ALL; }
	cache.cullFace = 0;
	cache.frontFace = GL_CW;
	cache.sampleCount = 1;
	oglPixelStore(GL_UNPACK_ROW_LENGTH, 0);
	oglPixelStore(GL_UNPACK_IMAGE_HEIGHT, 0);
	oglColorMask(COLOR_WRITE_ALL);
	oglPolygonOffset(0, 0);
	oglDisable(GL_POLYGON_OFFSET_FILL);
	setPrimitiveRestart(false);
	oglDepthRange(0, 1);
	oglDisable(GL_CULL_FACE);
	oglFrontFace(GL_CW);
	oglCullFace(GL_BACK);
	oglEnable(GL_SCISSOR_TEST);
	oglDisable(GL_SAMPLE_ALPHA_TO_COVERAGE);
	oglEnable(GL_DITHER);
	resetDesktopState();
}

when (webgl2 && !js) {
	// An upload past the cache reads its rows one after the other.
	export function unpackTightly(): void { cacheUnpack(GL_TEXTURE_2D, 0, 0); }

	// The state feedback.ms binds past the cache, put back.
	export function restoreAfterCapture(): void {
		oglBindVertexArray(vertexArray);
		oglUseProgram(cache.program);
		cacheClearBuffers(true);
		oglActiveTexture(0);
		oglBindTexture(GL_TEXTURE_2D, 0);
		cachedUnits[0] = { target: 0, texture: 0, sampler: cachedUnits[0].sampler };
		cache.activeTexture = 0;
	}
}
