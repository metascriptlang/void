// The depth and stencil texels of a pass and the tests a pixel takes against them (D3D11.3
// functional specification, 15.10 and 17.10 to 17.12). Depth is held as floats, rounded as the
// texture's format rounds it.
import {
	GPUCompareFunction,
	GPUDepthStencilState,
	GPURenderPassDepthStencilAttachment,
	GPUStencilFaceState,
	GPUStencilOperation,
	GPUTextureFormat,
} from "../types.ms";
import { slotIndex, textureRecords, viewRecords } from "../pool.ms";
import { isStencilFormat } from "../types/formats.ms";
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

struct StencilFace {
	comparison: Comparison;
	fail: GPUStencilOperation;
	depthFail: GPUStencilOperation;
	pass: GPUStencilOperation;
}

struct StencilTest {
	used: boolean;
	front: StencilFace;
	back: StencilFace;
	readMask: int32;
	writeMask: int32;
	reference: int32;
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
	stencil: StencilTest;
	bias: float32;
	slopeScale: float32;
	biasClamp: float32;
}

let view: uint32 = 0;
// A clear waits for the first draw that tests depth, since most 2D passes hold a depth texture they never read.
let waits = false;
let stencilWaits = false;
let clearValue: float32 = 1.0;
let stencilClearValue = 0;
let reference = 0;
const NO_STENCIL: StencilTest = stencilTestOf({});

export function openDepth(attachment: GPURenderPassDepthStencilAttachment): void {
	view = attachment.view.id;
	waits = view != 0 && attachment.depthLoadOp == "clear";
	stencilWaits = view != 0 && attachment.stencilLoadOp == "clear";
	clearValue = attachment.depthClearValue;
	stencilClearValue = attachment.stencilClearValue as int32;
	reference = 0;
}

export function setStencilReference(value: uint32): void {
	reference = value as int32;
}

export function closeDepth(attachment: GPURenderPassDepthStencilAttachment): void {
	const kept = waits && attachment.depthStoreOp == "store";
	if (kept || (stencilWaits && attachment.stencilStoreOp == "store")) {
		fillDepth();
	}
	waits = false;
	stencilWaits = false;
}

// Makes the depths a level of a texture holds, 0 where nothing was drawn or cleared.
export function depthsOf(slot: int32, level: int32): void {
	const texture = textureRecords.slots[slot];
	while (textures[slot].depths.length < texture.mipLevels) {
		textures[slot].depths.push([]);
	}
	const whole =
		levelSide(texture.width, level) * levelSide(texture.height, level) * texture.layers;
	if (textures[slot].depths[level].length != whole) {
		textures[slot].depths[level] = new Array(whole);
	}
}

function stencilsOf(slot: int32, level: int32): void {
	const texture = textureRecords.slots[slot];
	while (textures[slot].stencils.length < texture.mipLevels) {
		textures[slot].stencils.push([]);
	}
	const whole =
		levelSide(texture.width, level) * levelSide(texture.height, level) * texture.layers;
	if (textures[slot].stencils[level].length != whole) {
		textures[slot].stencils[level] = new Array(whole);
	}
}

function fillDepth(): void {
	const seen = viewRecords.slots[viewRecords.slotIndex(view)];
	const slot = textureRecords.slotIndex(seen.texture);
	const texture = textureRecords.slots[slot];
	const texels = levelSide(texture.width, seen.baseMip) * levelSide(texture.height, seen.baseMip);
	depthsOf(slot, seen.baseMip);
	if (isStencilFormat(texture.format)) {
		stencilsOf(slot, seen.baseMip);
		if (stencilWaits) {
			const from = texels * seen.baseLayer;
			for (let i = from; i < from + texels; i++) {
				textures[slot].stencils[seen.baseMip][i] = stencilClearValue as uint8;
			}
		}
	}
	stencilWaits = false;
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

export function comparisonOf(compare: GPUCompareFunction): Comparison {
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

function stencilFace(face: GPUStencilFaceState): StencilFace {
	return {
		comparison: comparisonOf(face.compare ?? "always"),
		fail: face.failOp ?? "keep",
		depthFail: face.depthFailOp ?? "keep",
		pass: face.passOp ?? "keep",
	};
}

function isIdle(face: StencilFace): boolean {
	return face.comparison == Comparison.Always && face.depthFail == "keep" && face.pass == "keep";
}

function stencilTestOf(state: GPUDepthStencilState): StencilTest {
	const front = stencilFace(state.stencilFront);
	const back = stencilFace(state.stencilBack);
	return {
		used: !isIdle(front) || !isIdle(back),
		front,
		back,
		readMask: ((state.stencilReadMask ?? 255) & 255) as int32,
		writeMask: ((state.stencilWriteMask ?? 255) & 255) as int32,
		reference: reference & 255,
	};
}

export function depthTestOf(state: GPUDepthStencilState): DepthTest {
	const comparison = comparisonOf(state.depthCompare ?? "always");
	const stencil = stencilTestOf(state);
	const tested = comparison != Comparison.Always || state.depthWriteEnabled || stencil.used;
	if (view == 0 || !tested) {
		return { used: false, stencil: NO_STENCIL };
	}
	const seen = viewRecords.slots[viewRecords.slotIndex(view)];
	const slot = textureRecords.slotIndex(seen.texture);
	const texture = textureRecords.slots[slot];
	const width = levelSide(texture.width, seen.baseMip);
	fillDepth();
	return {
		used: true,
		comparison,
		writes: state.depthWriteEnabled,
		slot,
		level: seen.baseMip,
		first: width * levelSide(texture.height, seen.baseMip) * seen.baseLayer,
		width,
		steps: stepsOf(texture.format),
		stencil: isStencilFormat(texture.format) ? stencil : NO_STENCIL,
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

export function compares(comparison: Comparison, value: float32, other: float32): boolean {
	return match (comparison) {
		Comparison.Never => false,
		Comparison.Less => value < other,
		Comparison.Equal => value == other,
		Comparison.LessEqual => value <= other,
		Comparison.Greater => value > other,
		Comparison.NotEqual => value != other,
		Comparison.GreaterEqual => value >= other,
		Comparison.Always => true,
	};
}

export function passesDepth(test: DepthTest, x: int32, y: int32, depth: float32): boolean {
	const other = textures[test.slot].depths[test.level][test.first + y * test.width + x];
	return compares(test.comparison, depth, other);
}

export function putDepth(test: DepthTest, x: int32, y: int32, depth: float32): void {
	if (test.writes) {
		textures[test.slot].depths[test.level][test.first + y * test.width + x] = depth;
	}
}

export function passesStencil(test: DepthTest, front: boolean, x: int32, y: int32): boolean {
	const held = textures[test.slot].stencils[test.level][test.first + y * test.width + x] as int32;
	const face = front ? test.stencil.front : test.stencil.back;
	const mask = test.stencil.readMask;
	const asked = (test.stencil.reference & mask) as float32;
	return compares(face.comparison, asked, (held & mask) as float32);
}

// Changes the stencil under a pixel by what its tests said.
export function putStencil(
	test: DepthTest,
	front: boolean,
	x: int32,
	y: int32,
	stencilPassed: boolean,
	depthPassed: boolean,
): void {
	const face = front ? test.stencil.front : test.stencil.back;
	const operation = !stencilPassed ? face.fail : depthPassed ? face.pass : face.depthFail;
	const at = test.first + y * test.width + x;
	const held = textures[test.slot].stencils[test.level][at] as int32;
	const made: int32 = match (operation) {
		"keep" => held,
		"zero" => 0,
		"replace" => test.stencil.reference,
		"invert" => ~held,
		"increment-clamp" => Math.min(held + 1, 255),
		"decrement-clamp" => Math.max(held - 1, 0),
		"increment-wrap" => held + 1,
		"decrement-wrap" => held - 1,
	};
	const mask = test.stencil.writeMask;
	const kept = (held & ~mask) | (made & mask & 255);
	textures[test.slot].stencils[test.level][at] = (kept & 255) as uint8;
}
