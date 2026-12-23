import { addressModeNative, compareNative } from "../../types.ms";
import { stopOnMember } from "../../types/stop.ms";

export function filter(mode: string, member: string): int32 {
	return match (mode) {
		"" | "nearest" => 0,
		"linear" => 1,
		_ => stopOnMember("vulkan", member, mode),
	};
}

const ADDRESS_MODES: int32[] = [2, 0, 1];

export function addressMode(mode: string, member: string): int32 {
	return addressModeNative(ADDRESS_MODES, mode, member, "vulkan");
}

export const COMPARE_OPS: int32[] = [0, 1, 2, 3, 4, 5, 6, 7];

export function compareOp(compare: string | null, member: string): int32 {
	if (compare == null) { return -1; }
	return compareNative(COMPARE_OPS, compare, member, "vulkan");
}
