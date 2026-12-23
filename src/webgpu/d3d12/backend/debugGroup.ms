import { dx12Event } from "../d3d12.h";
import { commanded, ring } from "./device.ms";

export const EVENT_BEGIN: int32 = 0;
export const EVENT_END: int32 = 1;
const EVENT_MARKER: int32 = 2;

export function pushDebugGroup(label: string): void {
	commanded(dx12Event(ring.list, EVENT_BEGIN, label));
}

export function popDebugGroup(): void {
	commanded(dx12Event(ring.list, EVENT_END, ""));
}

export function insertDebugMarker(label: string): void {
	commanded(dx12Event(ring.list, EVENT_MARKER, label));
}
