import { FilterMode, Wrap } from "../gpu/state";
import { TextureData, isWellFormed } from "./texture";
import { validSize } from "./textureGen";

export enum Channel {
	Red,
	Green,
	Blue,
	Alpha,
}

export enum TextureChannelsError {
	BadSize,
	SizeMismatch,
}

function shift(channel: Channel): uint32 {
	return match (channel) {
		Channel.Red => 0,
		Channel.Green => 8,
		Channel.Blue => 16,
		Channel.Alpha => 24,
	};
}

export function forChannels(
	this typeof TextureData,
	width: int32,
	height: int32,
): Result<TextureData, TextureChannelsError> {
	if (!validSize(width, height)) {
		return Result.err(TextureChannelsError.BadSize);
	}
	let pixels: Vec<uint32> = [];
	for (let i = 0; i < width * height; i++) { pixels.push(0); }
	return Result.ok({
		pixels: move pixels,
		width: width,
		height: height,
		filter: FilterMode.Linear,
		wrap: Wrap.Clamp,
	});
}

export function setChannel(
	this ref target: TextureData,
	channel: Channel,
	source: TextureData,
	sourceChannel: Channel,
): Result<void, TextureChannelsError> {
	if (source.width != target.width || source.height != target.height ||
		!source.isWellFormed()) {
		return Result.err(TextureChannelsError.SizeMismatch);
	}
	const into: uint32 = shift(channel);
	const from: uint32 = shift(sourceChannel);
	const keep: uint32 = ~((0xFF as uint32) << into);
	for (let i = 0; i < target.pixels.length; i++) {
		const byte: uint32 = (source.pixels[i] >> from) & 0xFF;
		target.pixels[i] = (target.pixels[i] & keep) | (byte << into);
	}
	return Result.ok(null);
}
