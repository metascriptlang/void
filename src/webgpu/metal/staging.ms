import { currentFrame } from "../validate.ms";
import { device } from "./device";
import { FRAMES_IN_FLIGHT } from "./frame";
import {
	MtlBufferImpl,
	mtlFramesDone,
	mtlNewMappableBuffer,
	mtlReleaseBuffer,
	mtlWriteStaging,
} from "./metal.h";

const PAGE_BYTES: int64 = 64 * 1024;
const ALIGNMENT: int64 = 16;

struct StagingPage {
	native: Ptr<MtlBufferImpl>;
	capacity: int64;
	offset: int64;
	frame: int64;
}

export struct Staged {
	native: Ptr<MtlBufferImpl>;
	offset: int64;
}

let pages: Vec<StagingPage> = [];

export function stagingPages(): int32 { return pages.length as int32; }

function newestFrameDone(): int64 {
	let frame = currentFrame() - 1;
	while (frame >= 0 && mtlFramesDone(frame) == 0) { frame--; }
	return frame;
}

function smallestPageFor(bytes: int64): int32 {
	const widest = Math.max(PAGE_BYTES, 2 * bytes);
	const done = newestFrameDone();
	let best: int32 = -1;
	for (let i: int32 = 0; i < pages.length; i++) {
		const page = pages[i];
		const room = page.frame <= done
			? page.capacity
			: page.frame == currentFrame()
			? page.capacity - page.offset
			: 0;
		if (room < bytes || page.capacity > widest) { continue; }
		if (best < 0 || page.capacity < pages[best].capacity) { best = i; }
	}
	return best;
}

// The D3D12 backend's upload pages (d3d12/resources/upload.ms), taken by the frame they were last
// written in: a new shared buffer for each write costs the pages the system clears for it.
export function stage<T>(data: Readonly<Span<T>>, from: int64, bytes: int64): Staged | null {
	let at = smallestPageFor(bytes);
	if (at < 0) {
		const capacity = Math.max(PAGE_BYTES, bytes);
		const native = mtlNewMappableBuffer(device, capacity, 1);
		if (native == null) { return null; }
		at = pages.length as int32;
		pages.push({ native: native, capacity: capacity, offset: 0, frame: currentFrame() });
	} else if (pages[at].frame != currentFrame()) {
		pages[at].frame = currentFrame();
		pages[at].offset = 0;
	}
	const offset = pages[at].offset;
	mtlWriteStaging(pages[at].native, offset, data[0], from, bytes);
	pages[at].offset = (offset + bytes + ALIGNMENT - 1) / ALIGNMENT * ALIGNMENT;
	return { native: pages[at].native, offset: offset };
}

export function dropIdleStaging(): void {
	for (let i = (pages.length as int32) - 1; i >= 0; i--) {
		if (pages[i].frame + FRAMES_IN_FLIGHT >= currentFrame()) { continue; }
		mtlReleaseBuffer(pages[i].native);
		pages[i] = pages[pages.length - 1];
		pages.pop();
	}
}

export function releaseStaging(): void {
	for (const page of pages) { mtlReleaseBuffer(page.native); }
	pages = [];
}
