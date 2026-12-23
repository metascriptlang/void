import { dx12Event } from "../d3d12.h";
import { commanded, ring } from "./device.ms";

export enum GroupEvent {
	Begin,
	End,
	Marker,
}

export function pushDebugGroup(label: string): void {
	commanded(dx12Event(ring.list, GroupEvent.Begin as int32, label));
}

export function popDebugGroup(): void {
	commanded(dx12Event(ring.list, GroupEvent.End as int32, ""));
}

export function insertDebugMarker(label: string): void {
	commanded(dx12Event(ring.list, GroupEvent.Marker as int32, label));
}
