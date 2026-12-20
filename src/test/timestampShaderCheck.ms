import { computeModule } from "../shader/descriptor";
import { glslComputeIr } from "../shader/emit";
import { ShaderTarget } from "../shader/layout";
import { printedProbe, printedSpirv } from "./shaderProbePrint";
import { TimestampBindings, timestampsToNanoseconds } from "../webgpu/timestampShader.ms";
import { timestampScaleOf } from "../webgpu/types.ms";

const MALI_G715_PERIOD: float32 = 76.92308;

function converted(ticks: uint64, period: float32): uint64 {
	const scale = timestampScaleOf(period);
	let b: TimestampBindings = {
		timestamps: [
			{ low: 0, high: 0 },
			{ low: (ticks & 0xFFFFFFFF) as uint32, high: (ticks >> 32) as uint32 },
		],
		scale: [{ multiplier: scale.multiplier, rightShift: scale.rightShift }],
	};
	timestampsToNanoseconds({ id: { x: 1, y: 0, z: 0 } }, b);
	timestampsToNanoseconds({ id: { x: 2, y: 0, z: 0 } }, b);
	if (b.timestamps.length != 2 || b.timestamps[0].low != 0 || b.timestamps[0].high != 0) { return 0xDEAD; }
	return ((b.timestamps[1].high as uint64) << 32) | (b.timestamps[1].low as uint64);
}

test "the scale keeps the multiplier under 2^16 and as many fraction bits as fit, as Dawn's TimestampParams" {
	const mali = timestampScaleOf(MALI_G715_PERIOD);
	assert mali.rightShift == 9 && mali.multiplier == 39384;
	const intel = timestampScaleOf(83.333);
	assert intel.rightShift == 9 && intel.multiplier == 42666;
	const amd = timestampScaleOf(10.0);
	assert amd.rightShift == 12 && amd.multiplier == 40960;
}

test "a tick count becomes (ticks * multiplier) >> rightShift, carried across the 16-bit chunks" {
	const scale = timestampScaleOf(MALI_G715_PERIOD);
	for (const ticks of [0 as uint64, 1, 0xFFFF, 0x10000, 0xFFFFFFFF, 0x123456789AB, 0xFFFFFFFFFFFF]) {
		assert converted(ticks, MALI_G715_PERIOD) == (ticks * (scale.multiplier as uint64)) >> (scale.rightShift as uint64);
	}
	assert converted(13000000, MALI_G715_PERIOD) == 999984375;
	assert converted(0xFFFFFFFFFFFF, 10.0) == 0xFFFFFFFFFFFF * 10;
}

test "the kernel prints for SPIR-V and HLSL, the targets whose ticks are not nanoseconds" {
	const module = computeModule(glslComputeIr(timestampsToNanoseconds, [8, 1, 1]), []);
	assert module.ok;
	const spirv = printedSpirv(module.value, 0, "timestampsToNanoseconds");
	if (spirv != "") { console.log(spirv); }
	assert spirv == "";
	const hlsl = printedProbe(module.value, 0, ShaderTarget.Hlsl5, "timestampsToNanoseconds", "comp");
	if (!hlsl.includes("RWStructuredBuffer")) { console.log(hlsl); }
	assert hlsl.includes("RWStructuredBuffer") || hlsl.includes("RWByteAddressBuffer");
}
