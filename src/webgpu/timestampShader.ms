// The compute pass that turns resolved timestamp ticks into nanoseconds on a device whose tick is
// not one nanosecond: Dawn's sConvertTimestampsToNanoseconds (src/dawn/native/QueryHelper.cpp
// @da6952f30). The bound range is the resolved queries, so its length is Dawn's params.count and
// its offset Dawn's params.offset. tools/irPrograms.ms prints it into timestampModules.ms.

import { Vec3u, access, binding, builtin, vec2i } from "../shader/std";

export struct TimestampInput {
	@builtin(globalInvocationId) id: Vec3u;
}

export struct Timestamp {
	low: uint32;
	high: uint32;
}

export struct TimestampScale {
	multiplier: uint32;
	rightShift: uint32;
}

export struct TimestampBindings {
	@binding(0) @access(read_write) timestamps: Timestamp[];
	@binding(1) @access(read) scale: TimestampScale[];
}

export function timestampsToNanoseconds(input: TimestampInput, b: TimestampBindings): void {
	const index = vec2i(input.id.xy).x;
	if (index >= b.timestamps.length) { return; }
	const low = b.timestamps[index].low;
	const high = b.timestamps[index].high;
	const m = b.scale[0].multiplier;
	const s = b.scale[0].rightShift;
	let wide: uint32 = (low & 0xFFFF) * m;
	const c0 = wide & 0xFFFF;
	wide = (low >> 16) * m + (wide >> 16);
	const c1 = wide & 0xFFFF;
	wide = (high & 0xFFFF) * m + (wide >> 16);
	const c2 = wide & 0xFFFF;
	wide = (high >> 16) * m + (wide >> 16);
	const c3 = wide & 0xFFFF;
	const c4 = wide >> 16;
	const d0 = (c0 >> s) | ((c1 << (16 - s)) & 0xFFFF);
	const d1 = (c1 >> s) | ((c2 << (16 - s)) & 0xFFFF);
	const d2 = (c2 >> s) | ((c3 << (16 - s)) & 0xFFFF);
	const d3 = (c3 >> s) | ((c4 << (16 - s)) & 0xFFFF);
	b.timestamps[index].low = d0 | (d1 << 16);
	b.timestamps[index].high = d2 | (d3 << 16);
}
