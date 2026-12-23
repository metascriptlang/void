import {
	ASPECT_COLOR,
	ASPECT_DEPTH,
	ASPECT_STENCIL,
	FORMAT_FEATURE_DEPTH_STENCIL_ATTACHMENT,
} from "../constants";
import { FORMAT_COUNT, GPUTextureFormat, nativeAt, textureFormatFacts } from "../../types.ms";
import { stopOnMember } from "../../types/stop.ms";

const FORMAT_D24_UNORM_S8_UINT: int32 = 129;
const FORMAT_D32_SFLOAT_S8_UINT: int32 = 130;

export struct FormatInfo {
	native: int32;
	texelBytes: int32;
	blockSide: int32;
	aspect: uint32;
	depth: boolean;
}

export function depthStencilNative(d24s8Features: uint32): int32 {
	return (d24s8Features & FORMAT_FEATURE_DEPTH_STENCIL_ATTACHMENT) != 0
		? FORMAT_D24_UNORM_S8_UINT
		: FORMAT_D32_SFLOAT_S8_UINT;
}

export function d24s8Format(): int32 { return FORMAT_D24_UNORM_S8_UINT; }

const FORMATS: int32[] = [
	9, 16, 37, 43, 44, 50, 41, 42, 76, 83, 97, 95, 100, 103, 109, 107, 98, 64, 122, 124, 126, 0,
	133, 137, 139, 141, 145, 147, 151, 153, 155, 157,
];

export function formatInfo(
	format: GPUTextureFormat,
	depthStencil: int32,
	member: string,
): FormatInfo {
	const facts = textureFormatFacts(format, member, "vulkan");
	if (facts.stencil) {
		return {
			native: depthStencil,
			texelBytes: 0,
			blockSide: 1,
			aspect: ASPECT_DEPTH | ASPECT_STENCIL,
			depth: true,
		};
	}
	const native = nativeAt(FORMATS, FORMAT_COUNT, facts.index, "vulkan", "VkFormat");
	return {
		native: native,
		texelBytes: facts.blockBytes,
		blockSide: facts.blockSide,
		aspect: facts.depth ? ASPECT_DEPTH : ASPECT_COLOR,
		depth: facts.depth,
	};
}

export function rowLength(bytesPerRow: int32, texelBytes: int32): uint32 {
	return (bytesPerRow / texelBytes) as uint32;
}

export function cubeCompatible(
	volume: boolean,
	width: int32,
	height: int32,
	layers: int32,
	samples: int32,
): boolean {
	return !volume && width == height && layers >= 6 && samples == 1;
}

export function viewType(dimension: string): int32 {
	return match (dimension) {
		"2d" => 1,
		"3d" => 2,
		"cube" => 3,
		"2d-array" => 5,
		"cube-array" => 6,
		_ => stopOnMember("vulkan", "GPUTextureViewDescriptor.dimension", dimension),
	};
}
