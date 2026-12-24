export function channel(pixel: int64, shift: int64): int32 {
	return ((pixel >> shift) & 255) as int32;
}

export function red(pixel: int64): int64 { return (pixel >> 24) & 255; }
export function green(pixel: int64): int64 { return (pixel >> 16) & 255; }

export function rgbOf(pixel: int64): uint32 { return ((pixel >> 8) & 0xFFFFFF) as uint32; }

export function channelOf(rgb: uint32, shift: uint32): int32 {
	return ((rgb >> shift) & 0xFF) as int32;
}

export function apart(a: int64, b: int64): int64 { return a > b ? a - b : b - a; }

export function channelsWithin(
	rgb: int64, red: int64, green: int64, blue: int64, by: int64,
): boolean {
	return apart((rgb >> 16) & 0xFF, red) <= by && apart((rgb >> 8) & 0xFF, green) <= by &&
		apart(rgb & 0xFF, blue) <= by;
}
