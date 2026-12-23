// What one frame has done so far, and the scale it draws at.
class BatchFrame {
	open: boolean = false;
	serial: int32 = 0;
	dpiScale: float32 = 1.0;
	vertexBytes: int32 = 0;
	draws: int32 = 0;
	uploads: int32 = 0;
	uploadBytes: int32 = 0;
	dropped: int32 = 0;
}

export const frame: BatchFrame = new BatchFrame();

export function void2dDrawCallCount(): int32 { return frame.draws; }
export function void2dUploadCount(): int32 { return frame.uploads; }
export function void2dUploadBytes(): int32 { return frame.uploadBytes; }

export function void2dDroppedFrames(): int32 { return frame.dropped; }

export function void2dFrameSerial(): int32 { return frame.serial; }

export function void2dSetDpiScale(scale: float32): void {
	if (scale > 0.0) { frame.dpiScale = scale; }
}
