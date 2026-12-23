import { openDebugGroups } from "../validate.ms";
import { debugSupported } from "./context";
import { stop } from "./stop";
import { oglDebugMarker, oglObjectLabel, oglPopDebugGroup, oglPushDebugGroup } from "./glCalls";

const MAX_DEBUG_GROUPS = 63;

export function pushDebugGroup(label: string): void {
	if (openDebugGroups() > MAX_DEBUG_GROUPS) {
		stop(
			`pushDebugGroup nested over ${MAX_DEBUG_GROUPS} deep, the minimum ` +
				"GL_MAX_DEBUG_GROUP_STACK_DEPTH leaves",
		);
	}
	if (debugSupported) { oglPushDebugGroup(label); }
}

export function popDebugGroup(): void {
	if (debugSupported) { oglPopDebugGroup(); }
}

export function insertDebugMarker(label: string): void {
	if (debugSupported) { oglDebugMarker(label); }
}

export function labelPass(label: string | null): boolean {
	if (label === null) { return false; }
	if (debugSupported) { oglPushDebugGroup(label); }
	return true;
}

export function endLabel(): void {
	if (debugSupported) { oglPopDebugGroup(); }
}

export function nameObject(identifier: int32, name: uint32, label: string | null): void {
	if (label === null || !debugSupported) { return; }
	oglObjectLabel(identifier, name, label);
}
