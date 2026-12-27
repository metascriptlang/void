// Port of h3d.impl.PipelineCache / PipelineBuilder: render state + program + vertex layout +
// target formats → one key → one GPU pipeline, created on first use and reused after.
//
// A program or layout here is a door registry id (door.ms), not a layer's enum: the door is
// what both render layers build pipelines through, and each adds its own base to its
// ordinals (void3d: gpu3d.ms doorProgram / doorLayout).

import { stop } from "./stop";
import { RenderState } from "./state";
import { TargetLayout } from "./target";
import { PipelineKey } from "./pipeline/key";
import { INDEX_TYPE_MAX, keyText } from "./pipeline/keyText";
import { doorLayoutCount } from "./doorGpu/layouts";
import { IndexType, PipelineDescriptor, stencilTargetRefusal } from "./doorGpu/pipelineDescriptor";
import {
	makeShader,
	uniformSlotMask,
	makePipeline,
	askPipeline,
	pipelineWaits,
	destroyShader,
	destroyPipeline,
	programCount,
	contextGeneration,
	passState,
	PassState,
} from "./door";
import { NO_PIPELINE, NO_SHADER, PipelineId, ShaderId } from "./handles";

export { IndexType } from "./doorGpu/pipelineDescriptor";
export { PipelineKey, targetLayout, renderState, toString } from "./pipeline/key";
export {
	keyText,
	parseKey,
	keyFromText,
	keysText,
	parseKeys,
	keysFromText,
} from "./pipeline/keyText";

export struct PipelineEntry {
	key: PipelineKey;
	pipeline: PipelineId;
	// The door's askPipeline answer, 0 when it was never asked for ahead of its draw.
	ticket: int32;
}

export interface PipelineCache {
	entries: Vec<PipelineEntry>;
	// Open addressing over `entries`, an entry's index plus one in the slot its key hashes to,
	// 0 when empty: at least twice as many slots as entries, so a lookup probes a few.
	slots: Vec<int32>;
	shaders: Vec<ShaderId>;
	blockSlots: Vec<uint32>;
	// The GPU context its handles belong to: renderers sharing a DrawContext forget them once.
	generation: int32;
	closed: boolean;
}

export function empty(this typeof PipelineCache): PipelineCache {
	return {
		entries: [],
		slots: [],
		shaders: [],
		blockSlots: [],
		generation: 0,
		closed: false,
	};
}

function selectedIndexType(indexed: boolean, format: IndexType): IndexType {
	if (!indexed) { return IndexType.None; }
	if (format != IndexType.Uint16 && format != IndexType.Uint32) {
		stop(`indexed pipeline with invalid index type ${format.toString()}`);
	}
	return format;
}

export function pipelineKey(
	program: int32,
	layout: int32,
	indexed: boolean,
	state: RenderState,
	targets: TargetLayout,
	format: IndexType = IndexType.Uint16,
): PipelineKey {
	return {
		program: program,
		layout: layout,
		indexType: selectedIndexType(indexed, format),
		state: state.bits(),
		targets: targets.formatBits(),
		stencilOps: state.stencilOps(),
		stencilMasks: state.stencilMasks(),
		depthBias: state.depthBias,
		depthSlope: state.depthSlope,
		depthClamp: state.depthClamp,
		wireframe: state.wireframe,
	};
}

export function contains(this cache: PipelineCache, key: PipelineKey): boolean {
	return !cache.closed && cache.indexOf(key) >= 0;
}

export function keyHash(key: PipelineKey): uint32 {
	let h: uint32 = (key.program as uint32) * 2654435761;
	h = (h ^ (key.layout as uint32)) * 16777619;
	h = (h ^ ((key.indexType as int32) as uint32)) * 16777619;
	h = (h ^ key.state) * 16777619;
	h = (h ^ key.targets) * 16777619;
	h = (h ^ key.stencilOps) * 16777619;
	h = (h ^ key.stencilMasks) * 16777619;
	h = (h ^ (key.depthBias as uint32)) * 16777619;
	h = (h ^ ((key.depthSlope * 1024.0) as int32 as uint32)) * 16777619;
	h = (h ^ ((key.depthClamp ? 1 : 0) as uint32)) * 16777619;
	h = (h ^ ((key.wireframe ? 1 : 0) as uint32)) * 16777619;
	return h ^ (h >> 15);
}

// The key's hash picks a bucket and the keys in it are compared. The entry's index, -1 when the
// cache holds none for `key`.
export function indexOf(this cache: PipelineCache, key: PipelineKey): int32 {
	if (cache.slots.length == 0) { return -1; }
	const mask: uint32 = ((cache.slots.length as int32) - 1) as uint32;
	let at: int32 = (keyHash(key) & mask) as int32;
	while (cache.slots[at] != 0) {
		const found: int32 = cache.slots[at] - 1;
		if (cache.entries[found].key == key) { return found; }
		at = (at + 1) & (mask as int32);
	}
	return -1;
}

function place(cache: PipelineCache, index: int32): void {
	const mask: uint32 = ((cache.slots.length as int32) - 1) as uint32;
	let at: int32 = (keyHash(cache.entries[index].key) & mask) as int32;
	while (cache.slots[at] != 0) { at = (at + 1) & (mask as int32); }
	cache.slots[at] = index + 1;
}

// Adds an entry for a key the cache holds none for, or sets the handle of the one it holds.
export function record(cache: PipelineCache, key: PipelineKey, pipeline: PipelineId): void {
	const found: int32 = cache.indexOf(key);
	if (found >= 0) {
		cache.entries[found].pipeline = pipeline;
		return;
	}
	if ((cache.slots.length as int32) < 2 * ((cache.entries.length as int32) + 1)) {
		let size: int32 = 16;
		while (size < 4 * ((cache.entries.length as int32) + 1)) { size = size * 2; }
		cache.slots = new Array(size);
		for (let i = 0; i < size; i++) { cache.slots[i] = 0; }
		for (let i = 0; i < (cache.entries.length as int32); i++) { place(cache, i); }
	}
	cache.entries.push({ key: key, pipeline: pipeline });
	place(cache, (cache.entries.length as int32) - 1);
}

@noinline function stopOnUnregisteredProgram(program: int32): never {
	stop(`program id ${program} was never registered`);
}

@noinline function stopOnRefusedShader(program: int32): never {
	stop(`the GPU device refused the shader of program ${program}; ` +
		"its pool is full or it did not compile");
}

// "" when the key's stencil, if it has one, has a depth attachment with stencil bits to test.
function stencilRefusal(key: PipelineKey): string {
	return stencilTargetRefusal(key.stencilOps != 0, key.targetLayout().depth);
}

@noinline function stopOnStencilTarget(refusal: string, key: PipelineKey): never {
	stop(`${refusal}; pipeline ${key.toString()}`);
}

@noinline function stopOnRefusedPipeline(key: PipelineKey): never {
	stop(`the GPU device refused pipeline ${key.toString()}; ` +
		"its pool is full or its description is invalid");
}

@noinline function stopOnClosed(call: string): never {
	stop(`${call} on a pipeline cache that was closed`);
}

@noinline function stopInsidePass(call: string): never {
	stop(`${call} with a pass already open; endPass ends it`);
}

function registered(program: int32): boolean {
	return program >= 0 && program < programCount();
}

function adoptContext(cache: PipelineCache): void {
	const generation: int32 = contextGeneration();
	if (cache.generation == generation) { return; }
	forgetPipelines(cache);
	cache.generation = generation;
}

export function shaderFor(cache: PipelineCache, program: int32): ShaderId {
	if (cache.closed) { stopOnClosed("shaderFor"); }
	if (!registered(program)) { stopOnUnregisteredProgram(program); }
	adoptContext(cache);
	for (let i = cache.shaders.length as int32; i <= program; i++) {
		cache.shaders.push(NO_SHADER);
		cache.blockSlots.push(0);
	}
	if (cache.shaders[program] == NO_SHADER) {
		const shader: ShaderId = makeShader(program);
		if (shader == NO_SHADER) { stopOnRefusedShader(program); }
		cache.shaders[program] = shader;
		cache.blockSlots[program] = uniformSlotMask(program);
	}
	return cache.shaders[program];
}

// Whether `program` declares a uniform block at `slot`; known once its shader has been made.
export function declaresBlock(this cache: PipelineCache, program: int32, slot: int32): boolean {
	if (cache.closed) { return false; }
	if (program < 0 || program >= (cache.blockSlots.length as int32)) { return false; }
	return (cache.blockSlots[program] & ((1 as uint32) << (slot as uint32))) != 0;
}

let devicePipelineCache: PipelineCache | null = null;

// The shaders and pipelines every void3d holder shares on this device, so a scene that closes
// leaves what it built to the next, as PlayCanvas keeps one ProgramLibrary per GraphicsDevice
// (src/scene/shader-lib/get-program-library.js:19-35 @e8346e7) and Babylon one compiled-effect
// cache per engine (Engines/abstractEngine.pure.ts:722 @dafb8b0). A new device generation forgets
// its handles (adoptContext).
export function devicePipelines(): PipelineCache {
	const held = devicePipelineCache;
	if (held !== null) { return held; }
	const made: PipelineCache = PipelineCache.empty();
	devicePipelineCache = made;
	return made;
}

export enum PipelineStanding {
	Made,
	// Being compiled on another thread.
	Waits,
	// pipelineFor makes it now, from the driver's cache when it was asked for, else by compiling.
	Missing,
}

// Where the pipeline pipelineFor would answer stands, asking for a missing one ahead of its draw
// where the device compiles on another thread, as PlayCanvas' createAsync does for its precompile
// (webgpu-render-pipeline.js:601-646 @e8346e7).
export function pipelineAhead(
	cache: PipelineCache,
	program: int32,
	layout: int32,
	indexed: boolean,
	state: RenderState,
	targets: TargetLayout,
	format: IndexType = IndexType.Uint16,
): PipelineStanding {
	if (cache.closed) { stopOnClosed("pipelineAhead"); }
	if (!registered(program)) { stopOnUnregisteredProgram(program); }
	adoptContext(cache);
	const concrete: TargetLayout = targets.resolved();
	const drawn: RenderState = targets.reversedDepth ? state.withReversedDepth() : state;
	const key: PipelineKey = pipelineKey(program, layout, indexed, drawn, concrete, format);
	const found: int32 = cache.indexOf(key);
	if (found >= 0 && cache.entries[found].pipeline != NO_PIPELINE) { return PipelineStanding.Made; }
	if (found >= 0 && cache.entries[found].ticket != 0) {
		const waits = pipelineWaits(cache.entries[found].ticket);
		return waits ? PipelineStanding.Waits : PipelineStanding.Missing;
	}
	const ticket: int32 = askPipeline(describe(cache, program, layout, drawn, concrete, key));
	if (ticket == 0) { return PipelineStanding.Missing; }
	record(cache, key, NO_PIPELINE);
	cache.entries[cache.indexOf(key)].ticket = ticket;
	return PipelineStanding.Waits;
}

// PipelineBuilder.lookup + the driver's makePipeline on a miss.
export function pipelineFor(
	cache: PipelineCache,
	program: int32,
	layout: int32,
	indexed: boolean,
	state: RenderState,
	targets: TargetLayout,
	format: IndexType = IndexType.Uint16,
): PipelineId {
	if (cache.closed) { stopOnClosed("pipelineFor"); }
	if (!registered(program)) { stopOnUnregisteredProgram(program); }
	adoptContext(cache);
	const concrete: TargetLayout = targets.resolved();
	const drawn: RenderState = targets.reversedDepth ? state.withReversedDepth() : state;
	const key: PipelineKey = pipelineKey(program, layout, indexed, drawn, concrete, format);
	const found: int32 = cache.indexOf(key);
	if (found >= 0 && cache.entries[found].pipeline != NO_PIPELINE) { return cache.entries[found].pipeline; }
	return buildPipeline(cache, program, layout, drawn, concrete, key);
}

function describe(
	cache: PipelineCache,
	program: int32,
	layout: int32,
	state: RenderState,
	concrete: TargetLayout,
	key: PipelineKey,
): PipelineDescriptor {
	const refusal: string = stencilRefusal(key);
	if (refusal != "") { stopOnStencilTarget(refusal, key); }
	return {
		shader: shaderFor(cache, program),
		layout: layout,
		state: state,
		targets: concrete,
		indexType: key.indexType,
	};
}

// The cache-miss path of pipelineFor, out of line so its pipeline description and refusal
// message are not copied into every caller.
@noinline function buildPipeline(
	cache: PipelineCache,
	program: int32,
	layout: int32,
	state: RenderState,
	concrete: TargetLayout,
	key: PipelineKey,
): PipelineId {
	let description = describe(cache, program, layout, state, concrete, key);
	const at: int32 = cache.indexOf(key);
	if (at >= 0) { description.asked = cache.entries[at].ticket; }
	const pipeline: PipelineId = makePipeline(description);
	if (pipeline == NO_PIPELINE) { stopOnRefusedPipeline(key); }
	record(cache, key, pipeline);
	return pipeline;
}

// ---- prewarm ----
//
// The keys a run built are its record: `keysOf` reads them, `keysText` keeps them, `prewarm` makes
// the missing ones through `pipelineFor`. The recorded set is replayed per shader at compile time
// by the same makePipeline a miss uses
// (h3d/impl/DX12Driver.hx PSOConfigCache :22-145, :76-91, :3427).

// The keys the cache holds, in the order they were first built. A key stays after a context loss
// took its handle, so the list is what the run needed, not what is live.
export function keysOf(this cache: PipelineCache): PipelineKey[] {
	if (cache.closed) { stopOnClosed("keysOf"); }
	const keys: PipelineKey[] = [];
	for (const entry of cache.entries) { keys.push(entry.key); }
	return keys;
}

// "" when `key` can be built now, else why not, naming the key.
export function prewarmRefusal(key: PipelineKey): string {
	if (!registered(key.program)) {
		return `prewarm of ${keyText(key)}: program ${key.program} was never registered`;
	}
	if (key.layout < 0 || key.layout >= doorLayoutCount()) {
		return `prewarm of ${keyText(key)}: layout ${key.layout} was never registered`;
	}
	if ((key.indexType as int32) < 0 || (key.indexType as int32) > INDEX_TYPE_MAX) {
		return `prewarm of ${keyText(key)}: index type ${key.indexType as int32} is not 0, 1 or 2`;
	}
	if (key.targetLayout().namesEnvironment()) {
		return `prewarm of ${keyText(key)}: its targets name the environment; ` +
			"key a prewarm with resolved targets";
	}
	const refusal: string = stencilRefusal(key);
	if (refusal != "") { return `prewarm of ${keyText(key)}: ${refusal}`; }
	return "";
}

// Makes each key the cache holds no live pipeline for, through `pipelineFor`, so a prewarmed
// pipeline is the one a miss would have made; the number made. Every key is checked first, so a
// refused set makes none. A new context drops the handles first (adoptContext), so the keys a
// cache kept across a loss are made again.
export function prewarm(cache: PipelineCache, keys: Readonly<Span<PipelineKey>>): int32 {
	if (cache.closed) { stopOnClosed("prewarm"); }
	for (const key of keys) {
		const refusal: string = prewarmRefusal(key);
		if (refusal != "") { stop(refusal); }
	}
	adoptContext(cache);
	let made: int32 = 0;
	for (const key of keys) {
		const found: int32 = cache.indexOf(key);
		if (found >= 0 && cache.entries[found].pipeline != NO_PIPELINE) { continue; }
		pipelineFor(
			cache,
			key.program,
			key.layout,
			key.indexType != IndexType.None,
			key.renderState(),
			key.targetLayout(),
			key.indexType,
		);
		made++;
	}
	return made;
}

// After a context loss: the GPU objects are gone, so only the handles are dropped. Keys stay,
// and each pipeline is rebuilt on its next pipelineFor.
function forgetPipelines(cache: PipelineCache): void {
	for (let i = 0; i < (cache.entries.length as int32); i++) {
		cache.entries[i].pipeline = NO_PIPELINE;
		cache.entries[i].ticket = 0;
	}
	for (let i = 0; i < (cache.shaders.length as int32); i++) {
		cache.shaders[i] = NO_SHADER;
	}
}

// Destroys every pipeline and shader, then forgets them.
export function releasePipelines(cache: PipelineCache): void {
	if (cache.closed) { stopOnClosed("releasePipelines"); }
	if (passState() != PassState.None) { stopInsidePass("releasePipelines"); }
	if (cache.generation == contextGeneration()) {
		for (const entry of cache.entries) {
			if (entry.pipeline != NO_PIPELINE) { destroyPipeline(entry.pipeline); }
		}
		for (const shader of cache.shaders) {
			if (shader != NO_SHADER) { destroyShader(shader); }
		}
	}
	forgetPipelines(cache);
}

export function closePipelines(cache: PipelineCache): void {
	if (cache.closed) { stopOnClosed("closePipelines"); }
	if (passState() != PassState.None) { stopInsidePass("closePipelines"); }
	releasePipelines(cache);
	cache.entries = [];
	cache.slots = [];
	cache.shaders = [];
	cache.blockSlots = [];
	cache.closed = true;
}

export function isClosed(this cache: PipelineCache): boolean {
	return cache.closed;
}
