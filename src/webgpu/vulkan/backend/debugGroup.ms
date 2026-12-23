import { vulkanCmdInsertLabel, vulkanCmdPopLabel, vulkanCmdPushLabel } from "../vulkan.h";
import { commanded } from "../status";

export function pushDebugGroup(label: string): void {
	commanded(vulkanCmdPushLabel(label));
}

export function popDebugGroup(): void {
	commanded(vulkanCmdPopLabel());
}

export function insertDebugMarker(label: string): void {
	commanded(vulkanCmdInsertLabel(label));
}
