// A pipeline's two SceneKit snippets: the text src/shader/printSceneKit.ms made at build time, with
// the reads of this pipeline's vertex buffers and its blending written in.

import { GPURenderPipelineDescriptor, GPU_MAX_VERTEX_BUFFERS } from "../types.ms";
import { BLEND, BLENDED, VERTEX_ARGUMENTS, VERTEX_DECLARATIONS, VERTEX_READS } from "../../shader/printSceneKit";
import { stop, stopOnMember } from "../dummy/stop";

// A struct of 64 KB is the most a constant buffer holds on every Apple GPU.
export const STREAM_BYTES = 65536;

export struct Snippets {
	vertex: string;
	fragment: string;
}

struct Blending {
	pragma: string;
	// What the fragment does to its colour, so that "over" gives the pipeline's blend.
	colour: string;
}

// SceneKit blends premultiplied "over" alone: over a screen that stays opaque, a colour without alpha
// adds, and an alpha without colour erases.
function blendingOf(descriptor: GPURenderPipelineDescriptor): Blending {
	const target = descriptor.fragment.targets[0];
	if (!target.blendEnabled) { return { pragma: "#pragma opaque", colour: "" }; }
	const color = target.blend.color;
	const alpha = target.blend.alpha;
	const adds = (color.operation ?? "add") == "add" && (alpha.operation ?? "add") == "add";
	const factors = `${color.srcFactor ?? ""} ${color.dstFactor ?? ""} ` +
		`${alpha.srcFactor ?? ""} ${alpha.dstFactor ?? ""}`;
	const colour = match (adds ? factors : "") {
		"one one-minus-src-alpha one one-minus-src-alpha" => "",
		"one one one one" => "_output.color.a = 0.0;",
		"zero one-minus-src-alpha zero one-minus-src-alpha" => "_output.color.rgb = 0.0;",
		_ => stop(`a draw to the screen that blends by ${color.operation ?? "add"} with ${factors}, ` +
			"which SceneKit cannot"),
	};
	return { pragma: "#pragma transparent", colour };
}

function word(stream: int32, at: string, lane: int32): string {
	return `voidStream${stream}.w[${at} + ${lane}u]`;
}

export function snippetsOf(
	vertexCode: string, fragmentCode: string, descriptor: GPURenderPipelineDescriptor,
): Snippets {
	let args = "";
	let reads = "uint voidVertexIndex = uint(_geometry.position.x + 0.5);\n" +
		"uint voidRow = uint(_geometry.position.y + 0.5);\n";
	for (let b = 0; b < GPU_MAX_VERTEX_BUFFERS; b++) {
		const layout = descriptor.vertex.buffers[b];
		if (layout.arrayStride == 0) { continue; }
		args += `VoidStream voidStream${b};\n`;
		const row = layout.stepMode == "instance" ? "voidRow" : "voidVertexIndex";
		for (const attribute of layout.attributes) {
			const format = attribute.format;
			if (format == null) { continue; }
			if (layout.arrayStride % 4 != 0 || attribute.offset % 4 != 0) {
				stop(`a vertex attribute at byte ${attribute.offset} of ${layout.arrayStride}`);
			}
			const at = `${row} * ${layout.arrayStride / 4}u + ${attribute.offset / 4}u`;
			const stream = b as int32;
			const lanes = match (format) {
				"float32" => 1,
				"float32x2" => 2,
				"float32x3" => 3,
				"float32x4" => 4,
				"unorm8x4" => 0,
				_ => stopOnMember("vertex attribute format", format),
			};
			let value = `unpack_unorm4x8_to_float(${word(stream, at, 0)})`;
			if (lanes > 0) {
				const parts: string[] = [];
				for (let lane = 0; lane < 4; lane++) {
					parts.push(lane < lanes ? `as_type<float>(${word(stream, at, lane as int32)})` :
						lane == 3 ? "1.0" : "0.0");
				}
				value = "float4(" + parts.join(", ") + ")";
			}
			reads += `float4 voidAttribute${attribute.shaderLocation} = ${value};\n`;
		}
	}
	const blending = blendingOf(descriptor);
	return {
		vertex: vertexCode.replace(VERTEX_ARGUMENTS, args)
			.replace(VERTEX_DECLARATIONS, `struct VoidStream { uint w[${STREAM_BYTES / 4}]; };`)
			.replace(VERTEX_READS, reads),
		fragment: fragmentCode.replace(BLENDED, blending.colour).replace(BLEND, blending.pragma),
	};
}
