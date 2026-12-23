import { Node, sameType } from "std/meta";
import { SampleType, ScalarKind, TexelFormat, TextureShape, isDepthShape } from "../ir";

export struct TextureNode {
	node: Node;
	shape: TextureShape;
	texel: ScalarKind;
}

export function textureNode(
	node: Node | null,
	shape: TextureShape,
	texel: ScalarKind,
): TextureNode {
	return { node: node!, shape: shape, texel: texel };
}

// The ./std types a bindings field holds besides a uniform struct and a storage buffer.
export class BindingNodes {
	texture2d: Node;
	sampler: Node;
	comparison: Node;
	textures: TextureNode[] = [];
	storageTextures: TextureNode[] = [];

	constructor(texture2d: Node, sampler: Node, comparison: Node) {
		this.texture2d = texture2d;
		this.sampler = sampler;
		this.comparison = comparison;
	}
}

export function rowOf(rows: TextureNode[], t: Node): TextureNode | null {
	return rows.find((row) => sameType(t, row.node));
}

// What a texture binding samples as when its field names no @sampleType.
export function defaultSample(row: TextureNode): SampleType {
	if (row.texel == ScalarKind.U32) { return SampleType.Uint; }
	if (row.texel == ScalarKind.I32) { return SampleType.Sint; }
	if (row.shape == TextureShape.Multisampled2d) { return SampleType.UnfilterableFloat; }
	return isDepthShape(row.shape) ? SampleType.Depth : SampleType.Float;
}

export struct StorageFormat {
	name: string;
	format: TexelFormat;
}

// WGSL's core storage texel formats, in the order the refusal of another one lists them.
export function storageFormats(): StorageFormat[] {
	return [
		{ name: "rgba8unorm", format: TexelFormat.Rgba8unorm },
		{ name: "rgba8snorm", format: TexelFormat.Rgba8snorm },
		{ name: "rgba8uint", format: TexelFormat.Rgba8uint },
		{ name: "rgba8sint", format: TexelFormat.Rgba8sint },
		{ name: "rgba16uint", format: TexelFormat.Rgba16uint },
		{ name: "rgba16sint", format: TexelFormat.Rgba16sint },
		{ name: "rgba16float", format: TexelFormat.Rgba16float },
		{ name: "r32uint", format: TexelFormat.R32uint },
		{ name: "r32sint", format: TexelFormat.R32sint },
		{ name: "r32float", format: TexelFormat.R32float },
		{ name: "rg32uint", format: TexelFormat.Rg32uint },
		{ name: "rg32sint", format: TexelFormat.Rg32sint },
		{ name: "rg32float", format: TexelFormat.Rg32float },
		{ name: "rgba32uint", format: TexelFormat.Rgba32uint },
		{ name: "rgba32sint", format: TexelFormat.Rgba32sint },
		{ name: "rgba32float", format: TexelFormat.Rgba32float },
		{ name: "bgra8unorm", format: TexelFormat.Bgra8unorm },
	];
}
