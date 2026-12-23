import { vulkanRenderPassCreate, vulkanRenderPassDestroy } from "../vulkan.h";
import { LOAD_OP_DONT_CARE, STORE_OP_DONT_CARE } from "../constants";
import { ResourceError, checked } from "../status";

export const COLOR_KEY_WORDS: int32 = 5;
export const DEPTH_KEY_WORDS: int32 = 8;

struct CachedPass {
	start: int32;
	words: int32;
	native: uint64;
}

export struct RenderPassCache {
	keys: Vec<uint32>;
	passes: Vec<CachedPass>;
	resolves: boolean;
	work: uint64;
	workSpent: boolean;
}

export function newRenderPassCache(): RenderPassCache {
	return { keys: [], passes: [], resolves: false, work: 0, workSpent: false };
}

export function newPassKey(): Vec<uint32> {
	return [0];
}

export function colorKeyWords(
	ref key: Vec<uint32>,
	format: int32,
	samples: int32,
	load: uint32,
	store: uint32,
	resolveFormat: int32,
): void {
	key[0] += 1;
	key.push(format as uint32);
	key.push(samples as uint32);
	key.push(load);
	key.push(store);
	key.push(resolveFormat as uint32);
}

export function unusedColorKeyWords(ref key: Vec<uint32>): void {
	colorKeyWords(key, 0, 1, LOAD_OP_DONT_CARE, STORE_OP_DONT_CARE, 0);
}

export function depthKeyWords(
	ref key: Vec<uint32>,
	format: int32,
	samples: int32,
	load: uint32,
	store: uint32,
	stencilLoad: uint32,
	stencilStore: uint32,
	readOnly: boolean,
): void {
	key.push(1);
	key.push(format as uint32);
	key.push(samples as uint32);
	key.push(load);
	key.push(store);
	key.push(stencilLoad);
	key.push(stencilStore);
	key.push(readOnly ? 1 : 0);
}

export function noDepthKeyWords(ref key: Vec<uint32>): void {
	for (let i: int32 = 0; i < DEPTH_KEY_WORDS; i++) { key.push(0); }
}

export function cachedPass(this cache: RenderPassCache, key: Readonly<Span<uint32>>): uint64 {
	for (const pass of cache.passes) {
		if (pass.words != key.length) { continue; }
		let same = true;
		for (let i: int32 = 0; i < pass.words && same; i++) {
			same = cache.keys[pass.start + i] == key[i];
		}
		if (same) { return pass.native; }
	}
	return 0;
}

export function rememberPass(
	ref cache: RenderPassCache,
	key: Readonly<Span<uint32>>,
	native: uint64,
): void {
	cache.passes.push({ start: cache.keys.length, words: key.length, native: native });
	for (const word of key) { cache.keys.push(word); }
}

export function renderPassFor(
	ref cache: RenderPassCache,
	key: Readonly<Span<uint32>>,
): Result<uint64, ResourceError> {
	let native = cache.cachedPass(key);
	if (native == 0) {
		try checked(vulkanRenderPassCreate(key[0], key.length as uint32, native));
		rememberPass(cache, key, native);
	}
	return Result.ok(native);
}

export function closeRenderPasses(ref cache: RenderPassCache): void {
	for (const pass of cache.passes) { vulkanRenderPassDestroy(pass.native); }
	cache.passes.length = 0;
	cache.keys.length = 0;
}
