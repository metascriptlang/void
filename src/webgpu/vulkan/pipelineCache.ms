import { readFileBytes } from "std/fs";
import {
	vulkanPipelineCacheCreate,
	vulkanPipelineCacheHeader,
	vulkanPipelineCacheRead,
	vulkanPipelineCacheSize,
} from "./vulkan.h";
import { ResourceError, checked } from "./resources";

@passC("-I../../../deps/vulkan-headers/include");

const HEADER_BYTES: int32 = 32;
export const QUIET_FRAMES: int32 = 120;

// The driver's compiled pipelines, kept in one file between runs as Filament keeps them
// (VulkanPipelineCache.cpp:50-77, 185-215, 801-822 @0c00399). An empty path keeps them for this run only.
export struct KeptPipelines {
	path: string;
	keptBytes: int32;
	quietFrames: int32;
	grew: boolean;
}

export function noKeptPipelines(): KeptPipelines {
	return { path: "", keptBytes: 0, quietFrames: 0, grew: false };
}

function ofThisDriver(data: Readonly<Span<uint8>>): boolean {
	if ((data.length as int32) <= HEADER_BYTES) { return false; }
	const wanted: uint8[] = new Array<uint8>(HEADER_BYTES);
	vulkanPipelineCacheHeader(wanted[0]);
	for (let i = 0; i < HEADER_BYTES; i++) {
		if (data[i] != wanted[i]) { return false; }
	}
	return true;
}

function adopt(ref kept: KeptPipelines, data: Readonly<Span<uint8>>): Result<void, ResourceError> {
	if (!ofThisDriver(data)) {
		const none: uint8 = 0;
		return checked(vulkanPipelineCacheCreate(none, 0));
	}
	kept.keptBytes = data.length as int32;
	return checked(vulkanPipelineCacheCreate(data[0], data.length as uint64));
}

export function openKeptPipelines(path: string): Result<KeptPipelines, ResourceError> {
	let kept = noKeptPipelines();
	kept.path = path;
	const file = readFileBytes(path);
	if (file.ok) {
		try adopt(kept, file.value);
	} else {
		try adopt(kept, []);
	}
	return Result.ok(kept);
}

export function pipelineMade(ref kept: KeptPipelines): void {
	kept.grew = true;
	kept.quietFrames = 0;
}

export function quietEnough(ref kept: KeptPipelines): boolean {
	if (!kept.grew || kept.path == "") { return false; }
	kept.quietFrames++;
	return kept.quietFrames >= QUIET_FRAMES;
}

export function takePipelines(ref kept: KeptPipelines): uint8[] {
	kept.grew = false;
	const size = vulkanPipelineCacheSize() as int32;
	if (size == 0 || size == kept.keptBytes) { return []; }
	const data: uint8[] = new Array<uint8>(size);
	if (vulkanPipelineCacheRead(data[0], size as uint64) != size as uint64) { return []; }
	kept.keptBytes = size;
	return data;
}
