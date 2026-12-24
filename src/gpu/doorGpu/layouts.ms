import {
	GPUVertexBufferLayout,
	GPUVertexFormat,
	GPUVertexStepMode,
	GPU_MAX_VERTEX_BUFFERS,
} from "../../webgpu/types.ms";
import { stop } from "../stop";

export struct DoorLayout { buffers: GPUVertexBufferLayout[GPU_MAX_VERTEX_BUFFERS]; }

export struct DoorAttribute {
	location: int32;
	format: GPUVertexFormat;
	buffer: int32;
}

let layouts: Vec<DoorLayout> = [];

function formatBytes(format: GPUVertexFormat): int32 {
	return match (format) {
		"float32" | "unorm8x4" | "uint32" => 4,
		"float32x2" => 8,
		"float32x3" => 12,
		"float32x4" => 16,
		_ => { stop(`vertex format ${format} has no size`); },
	};
}

// Attributes packed in order per buffer and each stride their sum, as sokol fills a layout whose
// offsets are all zero (_sg_pipeline_desc_defaults).
export function doorLayout(
	attributes: Readonly<Span<DoorAttribute>>,
	steps: Readonly<Span<GPUVertexStepMode>>,
): DoorLayout {
	let layout: DoorLayout = {};
	let counts: int32[GPU_MAX_VERTEX_BUFFERS] = [0, 0];
	for (const attribute of attributes) {
		if (attribute.buffer < 0 || attribute.buffer >= GPU_MAX_VERTEX_BUFFERS) {
			stop(`attribute ${attribute.location} names vertex buffer ${attribute.buffer}`);
		}
		const buffer = attribute.buffer;
		layout.buffers[buffer].attributes[counts[buffer]] = {
			format: attribute.format,
			offset: layout.buffers[buffer].arrayStride,
			shaderLocation: attribute.location,
		};
		layout.buffers[buffer].arrayStride += formatBytes(attribute.format);
		counts[buffer]++;
	}
	for (let b = 0; b < steps.length && b < GPU_MAX_VERTEX_BUFFERS; b++) {
		layout.buffers[b].stepMode = steps[b];
	}
	return layout;
}

export function doorRegisterLayouts(entries: Readonly<Span<DoorLayout>>): int32 {
	const base = layouts.length as int32;
	for (const entry of entries) { layouts.push(entry); }
	return base;
}

export function layoutAt(layout: int32): DoorLayout {
	if (layout < 0 || layout >= (layouts.length as int32)) {
		stop(`unregistered layout id ${layout}`);
	}
	return layouts[layout];
}

export function doorLayoutCount(): int32 { return layouts.length as int32; }

function formatFloats(format: GPUVertexFormat): int32 {
	return match (format) {
		"float32x2" => 2,
		"float32x3" => 3,
		"float32x4" => 4,
		_ => -1,
	};
}

// Floats per element of vertex buffer `buffer` of the registered layout `layout`, -1 when an
// attribute is no float.
export function doorLayoutFloats(layout: int32, buffer: int32): int32 {
	const state = layoutAt(layout).buffers[buffer];
	let floats = 0;
	for (const attribute of state.attributes) {
		if (attribute.format == null) { continue; }
		const size = formatFloats(attribute.format);
		if (size < 0) { return -1; }
		floats += size;
	}
	return floats;
}

export function doorLayoutPerInstance(layout: int32, buffer: int32): int32 {
	if (buffer < 0 || buffer >= GPU_MAX_VERTEX_BUFFERS) { return 0; }
	return layoutAt(layout).buffers[buffer].stepMode == "instance" ? 1 : 0;
}
