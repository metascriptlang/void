import { vulkanMappedWrite } from "../vulkan.h";
import { MemoryAllocation, MemoryKind, mappedRange } from "../memory";
import { streamOpen } from "../queue";
import { ResourceError, checked } from "../status";
import { GPUBufferUsage } from "../../types.ms";
import { newBuffer } from "./placement";
import { retire } from "./retire";
import { NO_PAGE, RetiredKind, UploadPage, VulkanResources } from "./state";

const UPLOAD_PAGE_SIZE: uint64 = 4 * 1024 * 1024;
export const UPLOAD_ALIGNMENT: uint64 = 256;

struct Staged {
	native: uint64;
	memory: MemoryAllocation;
	offset: uint64;
}

@inline export function alignUp(value: uint64, alignment: uint64): uint64 {
	return (value + alignment - 1) / alignment * alignment;
}

function uploadPage(ref r: VulkanResources, bytes: uint64): Result<UploadPage, ResourceError> {
	const usage = (GPUBufferUsage.MAP_WRITE as int32) | (GPUBufferUsage.COPY_SRC as int32);
	const buffer = try newBuffer(r, bytes, usage, MemoryKind.WriteMappable);
	return Result.ok({ native: buffer.native, memory: buffer.memory, next: 0 });
}

// The recording opens first, so what is retired here lives until the copy the caller records ends. A page takes
// the uploads of many submits, and one empty page is kept, as Dawn's rings (DynamicUploader.cpp:43-143, 170-190 @da6952f30).
export function upload(ref r: VulkanResources, bytes: uint64): Result<Staged, ResourceError> {
	try streamOpen(r.commandQueue);
	if (bytes > UPLOAD_PAGE_SIZE) {
		const own = try uploadPage(r, bytes);
		retire(r, RetiredKind.Buffer, own.native, own.memory);
		return Result.ok({ native: own.native, memory: own.memory, offset: 0 });
	}
	if (r.page.native == 0 || r.page.next + bytes > UPLOAD_PAGE_SIZE) {
		if (r.page.native != 0) { retire(r, RetiredKind.Page, r.page.native, r.page.memory); }
		r.page = NO_PAGE;
		r.page = r.freePages.length > 0 ? r.freePages.pop() : try uploadPage(r, UPLOAD_PAGE_SIZE);
	}
	const offset = r.page.next;
	r.page.next = alignUp(offset + bytes, UPLOAD_ALIGNMENT);
	return Result.ok({ native: r.page.native, memory: r.page.memory, offset: offset });
}

export function mappedWrite<T>(
	ref r: VulkanResources,
	memory: MemoryAllocation,
	offset: uint64,
	data: Readonly<Span<T>>,
	dataOffset: uint64,
	rowBytes: uint64,
	sourcePitch: uint64,
	rows: uint32,
): Result<void, ResourceError> {
	const range = r.memory.mappedRange(memory, offset, rowBytes * (rows as uint64));
	return checked(vulkanMappedWrite(
		memory.memory,
		memory.mapped,
		memory.offset + offset,
		data[0],
		dataOffset,
		rowBytes,
		sourcePitch,
		rowBytes,
		rows,
		range.offset,
		range.size,
	));
}

@inline export function byteLength<T>(data: Readonly<Span<T>>): uint64 {
	return (data.length as uint64) * (sizeof T as uint64);
}

export function writeBytes<T>(
	ref r: VulkanResources,
	memory: MemoryAllocation,
	offset: uint64,
	data: Readonly<Span<T>>,
): Result<void, ResourceError> {
	const bytes = byteLength(data);
	return mappedWrite(r, memory, offset, data, 0, bytes, bytes, 1);
}
