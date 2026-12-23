import { computePassOpen, renderPassOpen } from "../validate.ms";
import { beginFrame, commandBuffer, computeEncoder, encoder } from "./frame";
import {
	mtlEncoderInsertSignpost,
	mtlEncoderPopDebugGroup,
	mtlEncoderPushDebugGroup,
	mtlPopDebugGroup,
	mtlPushDebugGroup,
} from "./metal.h";

// Outside a pass a group lives on the frame's command buffer, inside one on the pass's encoder,
// so a pass cannot pop a group it did not push.
export function pushDebugGroup(label: string): void {
	if (renderPassOpen()) {
		mtlEncoderPushDebugGroup(encoder, label);
	} else if (computePassOpen()) {
		mtlEncoderPushDebugGroup(computeEncoder, label);
	} else {
		beginFrame();
		mtlPushDebugGroup(commandBuffer, label);
	}
}

export function popDebugGroup(): void {
	if (renderPassOpen()) {
		mtlEncoderPopDebugGroup(encoder);
	} else if (computePassOpen()) {
		mtlEncoderPopDebugGroup(computeEncoder);
	} else {
		mtlPopDebugGroup(commandBuffer);
	}
}

// A command buffer has no signpost, so a marker outside a pass is an empty group.
export function insertDebugMarker(label: string): void {
	if (renderPassOpen()) {
		mtlEncoderInsertSignpost(encoder, label);
	} else if (computePassOpen()) {
		mtlEncoderInsertSignpost(computeEncoder, label);
	} else {
		beginFrame();
		mtlPushDebugGroup(commandBuffer, label);
		mtlPopDebugGroup(commandBuffer);
	}
}
