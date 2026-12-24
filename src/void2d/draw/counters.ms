import {
	void2dGlyphUploadCount, void2dGlyphUploadBytes, void2dDrawCallCount, void2dUploadCount,
	void2dUploadBytes, void2dBuffersAlive, void2dVertexBufferBytes, void2dDroppedFrames,
	void2dAtlasImagesAlive,
} from "../batcher";
import { scissorMin, scissorMax, growthTarget as growthTargetOf } from "../coverage";
import { void2dGlyphPageCount } from "../glyph";
import {
	spriteInstanceCount, uiInstanceCount, commandCount, vertexCount, drawCommandCount,
} from "../displayList";

export function drawCallCount(): int32 { return void2dDrawCallCount(); }
export function uploadCount(): int32 { return void2dUploadCount(); }
export function uploadBytes(): int32 { return void2dUploadBytes(); }
export function buffersAlive(): int32 { return void2dBuffersAlive(); }
export function vertexBufferBytes(): int32 { return void2dVertexBufferBytes(); }
export function droppedFrames(): int32 { return void2dDroppedFrames(); }

export function scissorMinDevice(edge: float32, scale: float32): int32 {
	return scissorMin(edge, scale);
}
export function scissorMaxDevice(edge: float32, scale: float32): int32 {
	return scissorMax(edge, scale);
}

export function atlasImagesAlive(): int32 { return void2dAtlasImagesAlive(); }
export function glyphUploadCount(): int32 { return void2dGlyphUploadCount(); }
export function glyphUploadBytes(): int32 { return void2dGlyphUploadBytes(); }

export function glyphPageCount(): int32 { return void2dGlyphPageCount(); }

export function growthTarget(have: int32, need: int32): int32 {
	return growthTargetOf(have, need);
}

// Counted from the stream rather than from the GPU, so T1 can read them with no GPU at all.
export function recordedDrawCount(): int32 { return drawCommandCount(); }
export function recordedCommandCount(): int32 { return commandCount(); }
export function recordedVertexCount(): int32 { return vertexCount(); }

// Counted from the stream rather than from the GPU, so T1 reads them with no GPU at all.
export function recordedUiInstanceCount(): int32 { return uiInstanceCount(); }
export function recordedSpriteInstanceCount(): int32 { return spriteInstanceCount(); }
