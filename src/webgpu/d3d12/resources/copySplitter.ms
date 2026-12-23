import { TEXTURE_DATA_PLACEMENT_ALIGNMENT } from "./texture.ms";

export struct CopySplit {
	alignedOffset: uint64;
	bufferX: int32;
	bufferY: int32;
	textureX: int32;
	width: int32;
	bufferWidth: int32;
	bufferHeight: int32;
}

function alignDownForPlacement(offset: uint64): uint64 {
	return offset / TEXTURE_DATA_PLACEMENT_ALIGNMENT * TEXTURE_DATA_PLACEMENT_ALIGNMENT;
}

export function splitTextureCopy(
	offset: uint64,
	blockBytes: int32,
	bytesPerRow: int32,
	originX: int32,
	width: int32,
	height: int32,
): Vec<CopySplit> {
	const alignedOffset = alignDownForPlacement(offset);
	if (offset == alignedOffset) {
		return [{
			alignedOffset: alignedOffset,
			bufferX: 0,
			bufferY: 0,
			textureX: originX,
			width: width,
			bufferWidth: width,
			bufferHeight: height,
		}];
	}
	const texelsPerRow = bytesPerRow / blockBytes;
	const skipped = ((offset - alignedOffset) as int32) / blockBytes;
	const bufferX = skipped % texelsPerRow;
	const bufferY = skipped / texelsPerRow;
	if (width + bufferX <= texelsPerRow) {
		return [{
			alignedOffset: alignedOffset,
			bufferX: bufferX,
			bufferY: bufferY,
			textureX: originX,
			width: width,
			bufferWidth: width + bufferX,
			bufferHeight: height + bufferY,
		}];
	}
	const firstWidth = texelsPerRow - bufferX;
	const secondOffset = offset + ((firstWidth * blockBytes) as uint64);
	const secondAligned = alignDownForPlacement(secondOffset);
	const secondSkipped = ((secondOffset - secondAligned) as int32) / blockBytes;
	const secondX = secondSkipped % texelsPerRow;
	const secondY = secondSkipped / texelsPerRow;
	return [
		{
			alignedOffset: alignedOffset,
			bufferX: bufferX,
			bufferY: bufferY,
			textureX: originX,
			width: firstWidth,
			bufferWidth: texelsPerRow,
			bufferHeight: height + bufferY,
		},
		{
			alignedOffset: secondAligned,
			bufferX: secondX,
			bufferY: secondY,
			textureX: originX + firstWidth,
			width: width - firstWidth,
			bufferWidth: width - firstWidth + secondX,
			bufferHeight: height + secondY,
		},
	];
}
