// Transform feedback, what the WebGL2 build has in place of compute: a vertex stage runs over
// points and its outputs are captured into a buffer. It has no counterpart in WebGPU, so it is no
// part of the device, and every other build leaves this file empty.

when (webgl2 && !js) {
	import {
		oglActiveTexture,
		oglBindBuffer,
		oglBindTexture,
		oglBindVertexArray,
		oglBufferData,
		oglCapturePoints,
		oglCompileShader,
		oglCreateBuffer,
		oglCreateTexture,
		oglCreateVertexArray,
		oglDeleteBuffer,
		oglDeleteTexture,
		oglDeleteVertexArray,
		oglEnableVertexAttribArray,
		oglGetBufferDataUncached,
		oglLinkFeedbackProgram,
		oglLog,
		oglTexParameteri,
		oglTexStorage,
		oglTexSubImage,
		oglUniform1i,
		oglUniform4fv,
		oglUniformLocation,
		oglUseProgram,
		oglVertexAttribPointer,
	} from "./gl.h";
	import {
		GL_ARRAY_BUFFER,
		GL_DYNAMIC_COPY,
		GL_FLOAT,
		GL_FRAGMENT_SHADER,
		GL_NEAREST,
		GL_RGBA,
		GL_RGBA32F,
		GL_TEXTURE_2D,
		GL_TEXTURE_MAG_FILTER,
		GL_TEXTURE_MIN_FILTER,
		GL_VERTEX_SHADER,
	} from "./constants";
	import { bufferNameOf } from "./buffer";
	import { restoreAfterCapture, unpackTightly } from "./cache";
	import { GPUBuffer, GPUShaderModuleDescriptor, labelText, stop } from "../types.ms";
	import { Vec4f } from "../../shader/std";

	const CAPTURE_BLOCKS: int32 = 2;

	export struct CaptureProgram {
		program: uint32;
		// Each uniform block's location, -1 for one the stage does not read.
		blocks: int32[CAPTURE_BLOCKS];
	}

	// `varyings` names what the vertex stage of `m` captures, in the order it lies in the buffer.
	export function captureProgram(m: GPUShaderModuleDescriptor, varyings: string): CaptureProgram {
		const vertex = oglCompileShader(GL_VERTEX_SHADER, m.vertexCode);
		const fragment = vertex == 0 ? 0 : oglCompileShader(GL_FRAGMENT_SHADER, m.fragmentCode);
		const program = fragment == 0 ? 0 : oglLinkFeedbackProgram(vertex, fragment, varyings);
		if (program == 0) {
			stop(`the capture program ${labelText(m.label)} failed:\n${oglLog() as string}`);
		}
		let made: CaptureProgram = { program, blocks: [-1, -1] };
		oglUseProgram(program);
		for (const b of m.bindings) {
			const name: string = b.nativeName ?? "";
			const at = oglUniformLocation(program, name);
			if (b.kind == "uniform") { made.blocks[b.binding] = at; }
			if (b.kind == "sampler" && at != -1) { oglUniform1i(at, 0); }
		}
		restoreAfterCapture();
		return made;
	}

	// A buffer of `bytes` zeros, `vec4s` attributes a point.
	export struct PointBuffer {
		name: uint32;
		vertexArray: uint32;
	}

	export function pointBuffer(bytes: int64, vec4s: int32): PointBuffer {
		const made: PointBuffer = { name: oglCreateBuffer(), vertexArray: oglCreateVertexArray() };
		oglBindVertexArray(made.vertexArray);
		oglBindBuffer(GL_ARRAY_BUFFER, made.name);
		oglBufferData(GL_ARRAY_BUFFER, bytes, GL_DYNAMIC_COPY);
		for (let i = 0; i < vec4s; i++) {
			oglEnableVertexAttribArray(i);
			oglVertexAttribPointer(i, 4, GL_FLOAT, 0, vec4s * 16, (i as int64) * 16);
		}
		restoreAfterCapture();
		return made;
	}

	export function destroy(this b: PointBuffer): void {
		oglDeleteVertexArray(b.vertexArray);
		oglDeleteBuffer(b.name);
	}

	// `rows` as a texture one texel high.
	export function rowTexture(rows: Readonly<Span<Vec4f>>): uint32 {
		const name = oglCreateTexture();
		unpackTightly();
		oglActiveTexture(0);
		oglBindTexture(GL_TEXTURE_2D, name);
		oglTexStorage(GL_TEXTURE_2D, 1, GL_RGBA32F, rows.length as int32, 1, 1);
		oglTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_MIN_FILTER, GL_NEAREST);
		oglTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_MAG_FILTER, GL_NEAREST);
		oglTexSubImage(
			GL_TEXTURE_2D,
			0,
			0,
			0,
			0,
			rows.length as int32,
			1,
			1,
			GL_RGBA,
			GL_FLOAT,
			rows[0],
			0,
		);
		restoreAfterCapture();
		return name;
	}

	export function dropRowTexture(name: uint32): void { oglDeleteTexture(name); }

	// Binds `p`, the buffer its points come from and the texture of its rows, 0 for none. Between
	// this and endCaptures the backend's cached state does not hold.
	export function beginCaptures(p: CaptureProgram, from: PointBuffer, rows: uint32): void {
		oglUseProgram(p.program);
		oglBindVertexArray(from.vertexArray);
		oglBindBuffer(GL_ARRAY_BUFFER, 0);
		oglActiveTexture(0);
		oglBindTexture(GL_TEXTURE_2D, rows);
	}

	export function captureBlock<T>(
		p: CaptureProgram,
		block: int32,
		data: Readonly<Span<T>>,
	): void {
		if (p.blocks[block] != -1) {
			oglUniform4fv(p.blocks[block], (sizeof(T) as int32) / 16, data[0], 0);
		}
	}

	// Captures points `first` to `first + count`, `stride` bytes each, from byte `offset` of
	// `into` on.
	export function capture(
		into: uint32,
		offset: int64,
		stride: int32,
		first: int32,
		count: int32,
	): void {
		if (count > 0) { oglCapturePoints(into, offset, (count as int64) * stride, first, count); }
	}

	export function endCaptures(): void { restoreAfterCapture(); }

	// Waits for the captures and reads `floats` of `b` back: for checks.
	export function readPoints(b: PointBuffer, floats: int32): Vec<float32> {
		let out: Vec<float32> = [];
		out.length = floats;
		if (oglGetBufferDataUncached(b.name, 0, out[0], (floats as int64) * 4) != 1) {
			stop("readPoints: the buffer was not read");
		}
		return out;
	}

	export function capturedName(buffer: GPUBuffer): uint32 { return bufferNameOf(buffer); }
}
