// The depth texels of a pass and the test a pixel takes against them (D3D11.3 functional
// specification, 17.10 and 15.10). Depth is held as floats, rounded as the texture's format rounds it.
import {
	GPUCompareFunction,
	GPUDepthStencilState,
	GPURenderPassDepthStencilAttachment,
	GPUTextureFormat,
} from "../types.ms";
import { slotIndex, textureRecords, viewRecords } from "../pool.ms";
import { stopOnMember } from "../dummy/stop";
import { levelSide, textures } from "./texture";

export enum Comparison {
	Never,
	Less,
	Equal,
	LessEqual,
	Greater,
	NotEqual,
	GreaterEqual,
	Always,
}

export struct DepthTest {
	used: boolean;
	comparison: Comparison;
	writes: boolean;
	slot: int32;
	level: int32;
	first: int32;
	width: int32;
	// How many steps the format has from 0 to 1, 0 for a float.
	steps: float32;
	bias: float32;
	slopeScale: float32;
	biasClamp: float32;
}

let view: uint32 = 0;
// A clear waits for the first draw that tests depth, since most 2D passes hold a depth texture they never read.
let waits = false;
let clearValue: float32 = 1.0;

export function openDepth(attachment: GPURenderPassDepthStencilAttachment): void {
	view = attachment.view.id;
	waits = view != 0 && attachment.depthLoadOp == "clear";
	clearValue = attachment.depthClearValue;
}

export function closeDepth(attachment: GPURenderPassDepthStencilAttachment): void {
	if (waits && attachment.depthStoreOp == "store") {
		fillDepth();
	}
	waits = false;
}

function fillDepth(): void {
	const seen = viewRecords.slots[viewRecords.slotIndex(view)];
	const slot = textureRecords.slotIndex(seen.texture);
	const texture = textureRecords.slots[slot];
	while (textures[slot].depths.length < texture.mipLevels) {
		textures[slot].depths.push([]);
	}
	const texels = levelSide(texture.width, seen.baseMip) * levelSide(texture.height, seen.baseMip);
	const whole = texels * texture.layers;
	if (textures[slot].depths[seen.baseMip].length != whole) {
		textures[slot].depths[seen.baseMip] = new Array(whole);
	}
	if (waits) {
		setAll(
			textures[slot].depths[seen.baseMip][texels * seen.baseLayer ..
				texels * (seen.baseLayer + 1)],
			stepped(clearValue, stepsOf(texture.format)),
		);
	}
	waits = false;
}

function setAll(depths: Span<float32>, value: float32): void {
	for (let i = 0; i < depths.length; i++) {
		depths[i] = value;
	}
}

function comparisonOf(compare: GPUCompareFunction): Comparison {
	return match (compare) {
		"never" => Comparison.Never,
		"less" => Comparison.Less,
		"equal" => Comparison.Equal,
		"less-equal" => Comparison.LessEqual,
		"greater" => Comparison.Greater,
		"not-equal" => Comparison.NotEqual,
		"greater-equal" => Comparison.GreaterEqual,
		"always" => Comparison.Always,
	};
}

function stepsOf(format: GPUTextureFormat): float32 {
	return match (format) {
		"depth16unorm" => 65535.0,"depth24plus-stencil8" => 16777215.0,_ => 0.0,
	};
}

export function depthTestOf(state: GPUDepthStencilState): DepthTest {
	const comparison = comparisonOf(state.depthCompare ?? "always");
	if (view == 0 || (comparison == Comparison.Always && !state.depthWriteEnabled)) {
		return { used: false };
	}
	const stencil = state.stencilFront.compare ?? "always";
	if (stencil != "always" || (state.stencilFront.passOp ?? "keep") != "keep") {
		stopOnMember("depthStencil.stencilFront", stencil);
	}
	const seen = viewRecords.slots[viewRecords.slotIndex(view)];
	const slot = textureRecords.slotIndex(seen.texture);
	const texture = textureRecords.slots[slot];
	const width = levelSide(texture.width, seen.baseMip);
	if (waits || textures[slot].depths.length <= seen.baseMip) {
		fillDepth();
	}
	return {
		used: true,
		comparison,
		writes: state.depthWriteEnabled,
		slot,
		level: seen.baseMip,
		first: width * levelSide(texture.height, seen.baseMip) * seen.baseLayer,
		width,
		steps: stepsOf(texture.format),
		bias: state.depthBias as float32,
		slopeScale: state.depthBiasSlopeScale,
		biasClamp: state.depthBiasClamp,
	};
}

// What a triangle's depth is moved by (15.10): the constant counts the format's smallest step, for a
// float the last bit of the furthest corner's exponent.
export function biasOf(test: DepthTest, furthest: float32, slope: float32): float32 {
	if (test.bias == 0.0 && test.slopeScale == 0.0) {
		return 0.0;
	}
	const step =
		test.steps > 0.0
			? 1.0 / test.steps
			: furthest > 0.0
				? Math.pow(2.0, Math.floor(Math.log2(furthest)) - 23.0)
				: 0.0;
	const moved = (test.bias * step + test.slopeScale * slope) as float32;
	return test.biasClamp > 0.0
		? Math.min(moved, test.biasClamp) as float32
		: test.biasClamp < 0.0
			? Math.max(moved, test.biasClamp) as float32
			: moved;
}

// Rounds a depth to one the format can hold.
function stepped(depth: float32, steps: float32): float32 {
	return steps == 0.0 ? depth : (Math.floor(depth * steps + 0.5) / steps) as float32;
}

export function held(test: DepthTest, depth: float32): float32 {
	const kept: float32 = depth > 0.0 ? depth < 1.0 ? depth : 1.0 : 0.0;
	return stepped(kept, test.steps);
}

export function passes(test: DepthTest, x: int32, y: int32, depth: float32): boolean {
	const other = textures[test.slot].depths[test.level][test.first + y * test.width + x];
	return match (test.comparison) {
		Comparison.Never => false,
		Comparison.Less => depth < other,
		Comparison.Equal => depth == other,
		Comparison.LessEqual => depth <= other,
		Comparison.Greater => depth > other,
		Comparison.NotEqual => depth != other,
		Comparison.GreaterEqual => depth >= other,
		Comparison.Always => true,
	};
}

export function putDepth(test: DepthTest, x: int32, y: int32, depth: float32): void {
	if (test.writes) {
		textures[test.slot].depths[test.level][test.first + y * test.width + x] = depth;
	}
}
