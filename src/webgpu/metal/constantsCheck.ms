import {
	GPUBlendFactor,
	GPUBlendOperation,
	GPUCompareFunction,
	GPUPrimitiveTopology,
	GPUStencilOperation,
	GPUTextureFormat,
	GPUVertexFormat,
} from "../types.ms";
import {
	MTLColorWriteMask,
	MTLCompareFunction,
	MTLLoadAction,
	MTLPixelFormat,
	MTLStoreAction,
	MTLTextureType,
} from "./constants";
import {
	addressMode,
	blendFactor,
	blendOperation,
	compareFunction,
	cullMode,
	filterMode,
	formatInfo,
	indexType,
	mipFilterMode,
	primitiveType,
	stencilOperation,
	vertexFormat,
	winding,
} from "./conv";
import { stop } from "./stop";
import { mtlConstantsDisagreement } from "./metal.h";

// In the order of metal.m's driverConstants.
const CHECKED_PIXEL_FORMATS: GPUTextureFormat[] = [
	"r8unorm", "rg8unorm", "rgba8unorm", "rgba8unorm-srgb", "bgra8unorm", "bgra8unorm-srgb",
	"rgba8uint", "rgba8sint", "r16float", "rg16float", "rgba16float", "rgba16uint", "r32float",
	"rg32float", "rgba32float", "rgba32uint", "r32uint", "rgb10a2unorm", "rg11b10ufloat",
	"depth16unorm", "depth32float", "depth24plus-stencil8", "bc1-rgba-unorm", "bc3-rgba-unorm",
	"bc4-r-unorm", "bc5-rg-unorm", "bc7-rgba-unorm", "etc2-rgb8unorm", "etc2-rgba8unorm",
	"eac-r11unorm", "eac-rg11unorm", "astc-4x4-unorm",
];

const CHECKED_VERTEX_FORMATS: GPUVertexFormat[] = [
	"uint8x2", "uint8x4", "sint8x2", "sint8x4", "unorm8x2", "unorm8x4", "snorm8x2", "snorm8x4",
	"uint16x2", "uint16x4", "sint16x2", "sint16x4", "unorm16x2", "unorm16x4", "snorm16x2",
	"snorm16x4", "float16x2", "float16x4", "float32", "float32x2", "float32x3", "float32x4",
	"sint32", "sint32x2", "sint32x3", "sint32x4", "uint32", "uint32x2", "uint32x3", "uint32x4",
];

const CHECKED_BLEND_FACTORS: GPUBlendFactor[] = [
	"zero", "one", "src", "one-minus-src", "src-alpha", "one-minus-src-alpha", "dst",
	"one-minus-dst", "dst-alpha", "one-minus-dst-alpha", "src-alpha-saturated", "constant",
	"one-minus-constant",
];

const CHECKED_BLEND_OPERATIONS: GPUBlendOperation[] = [
	"add", "subtract", "reverse-subtract", "min", "max",
];

const CHECKED_STENCIL_OPERATIONS: GPUStencilOperation[] = [
	"keep", "zero", "replace", "increment-clamp", "decrement-clamp", "invert", "increment-wrap",
	"decrement-wrap",
];

const CHECKED_COMPARE_FUNCTIONS: GPUCompareFunction[] = [
	"never", "less", "equal", "less-equal", "greater", "not-equal", "greater-equal", "always",
];

const CHECKED_TOPOLOGIES: GPUPrimitiveTopology[] = [
	"point-list", "line-list", "line-strip", "triangle-list", "triangle-strip",
];

export function checkMirroredConstants(): void {
	let values: Vec<int32> = [MTLPixelFormat.Invalid as int32];
	for (const name of CHECKED_PIXEL_FORMATS) { values.push(formatInfo(name).pixel as int32); }
	for (const name of CHECKED_VERTEX_FORMATS) { values.push(vertexFormat(name) as int32); }
	for (const name of CHECKED_BLEND_FACTORS) { values.push(blendFactor(name) as int32); }
	for (const name of CHECKED_BLEND_OPERATIONS) { values.push(blendOperation(name) as int32); }
	for (const name of CHECKED_STENCIL_OPERATIONS) {
		values.push(stencilOperation(name) as int32);
	}
	values.push(MTLCompareFunction.Never as int32);
	for (const name of CHECKED_COMPARE_FUNCTIONS) { values.push(compareFunction(name) as int32); }
	values.push(cullMode("none") as int32);
	values.push(cullMode("front") as int32);
	values.push(cullMode("back") as int32);
	values.push(winding("cw") as int32);
	values.push(winding("ccw") as int32);
	values.push(MTLColorWriteMask.Red as int32);
	values.push(MTLColorWriteMask.Green as int32);
	values.push(MTLColorWriteMask.Blue as int32);
	values.push(MTLColorWriteMask.Alpha as int32);
	values.push(filterMode("nearest") as int32);
	values.push(filterMode("linear") as int32);
	values.push(mipFilterMode("nearest") as int32);
	values.push(mipFilterMode("linear") as int32);
	values.push(addressMode("clamp-to-edge") as int32);
	values.push(addressMode("repeat") as int32);
	values.push(addressMode("mirror-repeat") as int32);
	for (const name of CHECKED_TOPOLOGIES) { values.push(primitiveType(name) as int32); }
	values.push(indexType("uint16") as int32);
	values.push(indexType("uint32") as int32);
	values.push(MTLTextureType.TwoD as int32);
	values.push(MTLTextureType.TwoDArray as int32);
	values.push(MTLTextureType.TwoDMultisample as int32);
	values.push(MTLTextureType.Cube as int32);
	values.push(MTLTextureType.CubeArray as int32);
	values.push(MTLTextureType.ThreeD as int32);
	values.push(MTLLoadAction.Load as int32);
	values.push(MTLLoadAction.Clear as int32);
	values.push(MTLStoreAction.DontCare as int32);
	values.push(MTLStoreAction.Store as int32);
	values.push(MTLStoreAction.MultisampleResolve as int32);
	values.push(MTLStoreAction.StoreAndMultisampleResolve as int32);
	const count = values.length as int32;
	const disagreement: string = mtlConstantsDisagreement(values[0], count) as string;
	if (disagreement != "") {
		stop(`a constant of constants.ms disagrees with metal.m, ${disagreement}`);
	}
}
