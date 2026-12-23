import { dx12Event } from "../d3d12.h";
import { GPUPassTimestampWrites, GPU_MAX_COLOR_ATTACHMENTS } from "../../types.ms";
import { GroupEvent } from "./debugGroup.ms";
import { commanded, descriptors, ring } from "./device.ms";
import { writeTimestamp } from "./query.ms";

struct PassState {
	colorViews: uint32[GPU_MAX_COLOR_ATTACHMENTS];
	resolveViews: uint32[GPU_MAX_COLOR_ATTACHMENTS];
	labeled: boolean;
	timestampSet: uint32;
	timestampEnd: int32;
	vertexDirty: boolean;
	indexDirty: boolean;
}

export let pass: PassState = { labeled: false };

@inline export function openPass(labeled: boolean, writes: GPUPassTimestampWrites): void {
	if (writes.querySet.id != 0 && writes.beginningOfPassWriteIndex >= 0) {
		writeTimestamp(writes.querySet.id, writes.beginningOfPassWriteIndex);
	}
	pass = {
		labeled: labeled,
		timestampSet: writes.querySet.id,
		timestampEnd: writes.endOfPassWriteIndex,
	};
}

@inline export function closePass(): void {
	if (pass.timestampSet != 0 && pass.timestampEnd >= 0) {
		writeTimestamp(pass.timestampSet, pass.timestampEnd);
	}
	if (pass.labeled) { commanded(dx12Event(ring.list, GroupEvent.End as int32, "")); }
	pass = { labeled: false };
}

@inline export function invalidateBindings(): void {
	descriptors.bound.signature = 0;
	pass.vertexDirty = true;
	pass.indexDirty = true;
}
