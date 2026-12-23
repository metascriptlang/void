import { dx12ResourceMap } from "../d3d12.h";
import { NativeError, checked } from "../frame.ms";
import { HeapType, alignUp, allocateBuffer, releaseNow } from "../memory.ms";
import { STATE_GENERIC_READ } from "../tracker.ms";
import { Resources, UploadPage } from "./state.ms";

export const UPLOAD_ALIGNMENT: uint64 = 256;
const UPLOAD_FIRST_PAGE: uint64 = 2 * 1024 * 1024;
const UPLOAD_KEEP_UNUSED_FRAMES: int32 = 3600;
const UPLOAD_DISPOSE_ALL_BYTES: uint64 = 512 * 1024 * 1024;

struct Staged {
	native: uint64;
	offset: uint64;
	pointer: uint64;
}

function uploadPage(ref r: Resources, capacity: uint64): Result<UploadPage, NativeError> {
	const made = try allocateBuffer(
		r.memory,
		capacity,
		HeapType.Upload,
		STATE_GENERIC_READ,
		false,
		true,
	);
	let pointer: uint64 = 0;
	const mapped = checked(dx12ResourceMap(made.native, 0, 0, pointer));
	if (!mapped.ok) {
		releaseNow(r.memory, made.native, made.placement);
		return Result.err(mapped.error);
	}
	return Result.ok({
		native: made.native,
		placement: made.placement,
		pointer: pointer,
		capacity: capacity,
		offset: 0,
		unusedFrames: 0,
	});
}

export function upload(
	ref r: Resources,
	frame: int32,
	bytes: uint64,
	alignment: uint64,
): Result<Staged, NativeError> {
	const size = alignUp(bytes, UPLOAD_ALIGNMENT);
	const count = r.uploads[frame].pages.length as int32;
	for (let i: int32 = 0; i < count; i++) {
		const page = r.uploads[frame].pages[i];
		const offset = alignUp(page.offset, alignment);
		if (offset + size <= page.capacity) {
			r.uploads[frame].pages[i].offset = offset + size;
			return Result.ok({
				native: page.native,
				offset: offset,
				pointer: page.pointer + offset,
			});
		}
	}
	const capacity = count == 0
		? Math.max(UPLOAD_FIRST_PAGE, size)
		: Math.max(r.uploads[frame].pages[count - 1].capacity / 2 * 3, size);
	let page = try uploadPage(r, capacity);
	page.offset = size;
	r.uploads[frame].pages.push(page);
	return Result.ok({ native: page.native, offset: 0, pointer: page.pointer });
}

export function resetUploads(ref r: Resources, frame: int32): void {
	let total: uint64 = 0;
	for (const page of r.uploads[frame].pages) { total += page.capacity; }
	const disposeAll = total >= UPLOAD_DISPOSE_ALL_BYTES;
	let kept: Vec<UploadPage> = [];
	for (const page of r.uploads[frame].pages) {
		const unusedFrames = page.offset == 0 ? page.unusedFrames + 1 : 0;
		if (kept.length > 0 && (unusedFrames > UPLOAD_KEEP_UNUSED_FRAMES || disposeAll)) {
			releaseNow(r.memory, page.native, page.placement);
		} else {
			kept.push({
				native: page.native,
				placement: page.placement,
				pointer: page.pointer,
				capacity: page.capacity,
				offset: 0,
				unusedFrames: unusedFrames,
			});
		}
	}
	r.uploads[frame].pages = kept;
}
