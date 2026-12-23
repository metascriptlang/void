import {
	GPUIndexFormat,
	GPUTextureFormat,
	TextureFormatFacts,
	addressModeIndex,
	blendFactorIndex,
	blendOperationIndex,
	compareIndex,
	stencilOperationIndex,
	textureFormatFacts,
	topologyNative,
	vertexFormatIndex,
} from "../types.ms";
import { stopOnMember } from "./stop";

const PRIMITIVE_LINE_STRIP = 2;
const PRIMITIVE_TRIANGLE_STRIP = 4;

enum ViewDimension {
	TwoD,
	TwoDArray,
	Cube,
	CubeArray,
	ThreeD,
}

export function formatInfo(format: GPUTextureFormat, member: string): TextureFormatFacts {
	return textureFormatFacts(format, member, "dummy");
}

export function compareFunction(compare: string | null, member: string): int32 { return compareIndex(compare, member, "dummy"); }

export function blendFactor(factor: string | null, member: string): int32 { return blendFactorIndex(factor, member, "dummy"); }

export function blendOperation(operation: string, member: string): int32 { return blendOperationIndex(operation, member, "dummy"); }

export function stencilOperation(operation: string, member: string): int32 { return stencilOperationIndex(operation, member, "dummy"); }

export function vertexFormat(format: string): int32 { return vertexFormatIndex(format, "vertex attribute format", "dummy"); }

export function addressMode(mode: string, member: string): int32 { return addressModeIndex(mode, member, "dummy"); }

const PRIMITIVE_TYPES: int32[] = [0, 1, PRIMITIVE_LINE_STRIP, 3, PRIMITIVE_TRIANGLE_STRIP];

export function primitiveType(topology: string | null): int32 { return topologyNative(PRIMITIVE_TYPES, topology, "primitive.topology", "dummy"); }

export function indexSize(format: GPUIndexFormat): int32 {
	const value: string = format;
	return match (value) {
		"uint16" => 2,
		"uint32" => 4,
		_ => stopOnMember("setIndexBuffer indexFormat", value),
	};
}

export function loadOp(value: string | null, member: string): int32 {
	const name = value ?? "";
	return match (name) {
		"clear" | "load" => 0,
		_ => stopOnMember(member, name),
	};
}

export function storeOp(value: string | null, member: string): int32 {
	const name = value ?? "";
	return match (name) {
		"store" | "discard" => 0,
		_ => stopOnMember(member, name),
	};
}

export function viewDimensionOf(name: string): ViewDimension {
	return match (name) {
		"2d" => ViewDimension.TwoD,
		"2d-array" => ViewDimension.TwoDArray,
		"cube" => ViewDimension.Cube,
		"cube-array" => ViewDimension.CubeArray,
		"3d" => ViewDimension.ThreeD,
		_ => stopOnMember("GPUTextureViewDescriptor.dimension", name) as ViewDimension,
	};
}
