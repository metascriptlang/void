import { labelText } from "../types.ms";
import { currentFrame } from "../validate.ms";
import { queue } from "./device";
import { stop } from "./stop";
import {
	MtlCommandBufferImpl,
	MtlEncoderImpl,
	mtlBeginCommandBuffer,
	mtlBeginComputePass,
	mtlBeginPass,
	mtlBeginUploadCommandBuffer,
	mtlCommandBufferNative,
	mtlCommitUploads,
	mtlCommitFrame,
	mtlEndPass,
	mtlPendingReleases,
	mtlSetLabel,
} from "./metal.h";

export const FRAMES_IN_FLIGHT = 2;
const NO_COMMAND_BUFFER = null as unknown as Ptr<MtlCommandBufferImpl>;
const NO_ENCODER = null as unknown as Ptr<MtlEncoderImpl>;

export let commandBuffer: Ptr<MtlCommandBufferImpl> = NO_COMMAND_BUFFER;
export let uploads: Ptr<MtlCommandBufferImpl> = NO_COMMAND_BUFFER;
export let encoder: Ptr<MtlEncoderImpl> = NO_ENCODER;
export let computeEncoder: Ptr<MtlEncoderImpl> = NO_ENCODER;

// A CPU write waits for the oldest frame in flight as a pass does (sokol _sg_mtl_begin_pass):
// it lands in a copy the frame before last may still read.
@inline export function beginFrame(): void {
	if (commandBuffer != null) { return; }
	commandBuffer = mtlBeginCommandBuffer(queue);
}

@inline export function openUploads(): void {
	if (uploads == null) { uploads = mtlBeginUploadCommandBuffer(queue); }
}

@inline export function openRenderEncoder(label: string | null): void {
	encoder = mtlBeginPass(commandBuffer);
	if (encoder == null) { stop("renderCommandEncoderWithDescriptor returned nil"); }
	mtlSetLabel(encoder as Ptr<void>, labelText(label));
}

@inline export function closeRenderEncoder(): void {
	mtlEndPass(encoder);
	encoder = NO_ENCODER;
}

@inline export function openComputeEncoder(label: string | null): void {
	computeEncoder = mtlBeginComputePass(commandBuffer, labelText(label));
	if (computeEncoder == null) { stop("computeCommandEncoder returned nil"); }
}

@inline export function closeComputeEncoder(): void {
	mtlEndPass(computeEncoder);
	computeEncoder = NO_ENCODER;
}

export function commitFrame(): void {
	if (uploads != null) {
		mtlCommitUploads(uploads, currentFrame());
		uploads = NO_COMMAND_BUFFER;
	}
	if (commandBuffer != null) {
		mtlCommitFrame(commandBuffer, currentFrame());
		commandBuffer = NO_COMMAND_BUFFER;
	}
}

export function dropCommands(): void {
	commandBuffer = NO_COMMAND_BUFFER;
	uploads = NO_COMMAND_BUFFER;
	encoder = NO_ENCODER;
	computeEncoder = NO_ENCODER;
}

export function nativeCommandBuffer(): Ptr<void> { return mtlCommandBufferNative(commandBuffer); }

export function pendingReleases(): int64 { return mtlPendingReleases(); }
