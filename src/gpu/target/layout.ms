// The formats and sample count a pass draws into, as the value a pipeline is keyed on.

import {
	PixelFormat,
	environmentColorFormat,
	environmentDepthFormat,
	environmentSampleCount,
	MAX_COLOR_ATTACHMENTS,
} from "../door";
import { ColorAttachment, DepthAttachment } from "../doorGpu/passes";
import { TargetLayout } from "../doorGpu/pipelineDescriptor";
import { stop } from "../stop";

// The swapchain: formats and MSAA sample count are whatever the host set up.
export const SWAPCHAIN_LAYOUT: TargetLayout = {
	color0: PixelFormat.Default,
	color1: PixelFormat.None,
	color2: PixelFormat.None,
	color3: PixelFormat.None,
	depth: PixelFormat.Default,
	sampleCount: 0,
};

const FORMAT_BITS: int32 = 4;

function formatAt(colors: Readonly<Span<ColorAttachment>>, index: int32): PixelFormat {
	return index < (colors.length as int32) ? colors[index].format : PixelFormat.None;
}

export function stopOnTooManyColors(call: string, colors: Readonly<Span<ColorAttachment>>): void {
	if ((colors.length as int32) <= MAX_COLOR_ATTACHMENTS) { return; }
	stop(`${call} takes at most ${MAX_COLOR_ATTACHMENTS} color ` +
		`attachments, given ${colors.length}`);
}

// Offscreen targets are single-sampled (doorGpu.ms makes them with sampleCount 1).
export function layoutOf(
	colors: Readonly<Span<ColorAttachment>>, depth: DepthAttachment,
): TargetLayout {
	stopOnTooManyColors("layoutOf", colors);
	return {
		color0: formatAt(colors, 0),
		color1: formatAt(colors, 1),
		color2: formatAt(colors, 2),
		color3: formatAt(colors, 3),
		depth: depth.format,
		sampleCount: 1,
		reversedDepth: depth.reversed,
	};
}

export function environment(this typeof TargetLayout): TargetLayout {
	return {
		color0: environmentColorFormat(),
		color1: PixelFormat.None,
		color2: PixelFormat.None,
		color3: PixelFormat.None,
		depth: environmentDepthFormat(),
		sampleCount: environmentSampleCount(),
	};
}

function resolvedFormat(format: PixelFormat, environment: PixelFormat): PixelFormat {
	return format == PixelFormat.Default ? environment : format;
}

export function resolvedIn(this layout: TargetLayout, environment: TargetLayout): TargetLayout {
	return {
		color0: resolvedFormat(layout.color0, environment.color0),
		color1: resolvedFormat(layout.color1, environment.color0),
		color2: resolvedFormat(layout.color2, environment.color0),
		color3: resolvedFormat(layout.color3, environment.color0),
		depth: resolvedFormat(layout.depth, environment.depth),
		sampleCount: layout.sampleCount == 0 ? environment.sampleCount : layout.sampleCount,
		reversedDepth: layout.reversedDepth,
	};
}

export function namesEnvironment(this layout: TargetLayout): boolean {
	return layout.color0 == PixelFormat.Default ||
		layout.color1 == PixelFormat.Default ||
		layout.color2 == PixelFormat.Default ||
		layout.color3 == PixelFormat.Default ||
		layout.depth == PixelFormat.Default ||
		layout.sampleCount == 0;
}

export function resolved(this layout: TargetLayout): TargetLayout {
	return layout.namesEnvironment() ? layout.resolvedIn(TargetLayout.environment()) : layout;
}

function formatField(format: PixelFormat, index: int32): uint32 {
	return ((format as int32) as uint32) << ((index * FORMAT_BITS) as uint32);
}

export function formatBits(this layout: TargetLayout): uint32 {
	return formatField(layout.color0, 0) |
		formatField(layout.color1, 1) |
		formatField(layout.color2, 2) |
		formatField(layout.color3, 3) |
		formatField(layout.depth, 4) |
		((layout.sampleCount as uint32) << ((5 * FORMAT_BITS) as uint32));
}

function formatAtBits(bits: uint32, index: int32): PixelFormat {
	const mask: uint32 = ((1 as uint32) << (FORMAT_BITS as uint32)) - 1;
	const ordinal: int32 = ((bits >> ((index * FORMAT_BITS) as uint32)) & mask) as int32;
	return ordinal as PixelFormat;
}

// Reads back formatBits(), for decoding a pipeline key.
export function fromFormatBits(this typeof TargetLayout, bits: uint32): TargetLayout {
	return {
		color0: formatAtBits(bits, 0),
		color1: formatAtBits(bits, 1),
		color2: formatAtBits(bits, 2),
		color3: formatAtBits(bits, 3),
		depth: formatAtBits(bits, 4),
		sampleCount: (bits >> ((5 * FORMAT_BITS) as uint32)) as int32,
	};
}

// `colors=Rgba8,Rgba8 depth=Depth sampleCount=1`; unused color slots are left out.
export function toString(this layout: TargetLayout): string {
	let colors: string = layout.color0.toString();
	if (layout.color1 != PixelFormat.None) { colors += "," + layout.color1.toString(); }
	if (layout.color2 != PixelFormat.None) { colors += "," + layout.color2.toString(); }
	if (layout.color3 != PixelFormat.None) { colors += "," + layout.color3.toString(); }
	return `colors=${colors} depth=${layout.depth.toString()} sampleCount=${layout.sampleCount}`;
}
