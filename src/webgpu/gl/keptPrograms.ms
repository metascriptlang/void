import { mkdir, readFileBytes } from "std/fs";
import { sha256 } from "std/crypto/sha256";
import { writeKeptOnPool } from "../keptFile";
import { oglProgramBinary, oglProgramBinaryLength, oglProgramFromBinary } from "./gl.h";

const FORMAT_BYTES: int32 = 4;

// A linked program's binary, one file a program named by its sources, as Filament keeps them
// (OpenGLBlobCache.cpp:41-140, BlobCacheKey.cpp @0c00399). A driver that refuses the file links the sources again.
export function keptProgramPath(folder: string, stages: Readonly<Span<string>>): string {
	let all = "";
	for (const stage of stages) { all += `${stage.length}:${stage}`; }
	return `${folder}/${sha256(all.asBytes()).toHex()}.bin`;
}

function linked(data: Readonly<Span<uint8>>): uint32 {
	if ((data.length as int32) <= FORMAT_BYTES) { return 0; }
	let format: uint32 = 0;
	for (let b = FORMAT_BYTES - 1; b >= 0; b--) { format = (format << 8) | (data[b] as uint32); }
	return oglProgramFromBinary(format, data[FORMAT_BYTES], data.length as int32 - FORMAT_BYTES);
}

export function keptProgram(path: string): uint32 {
	const file = readFileBytes(path);
	return file.ok ? linked(file.value) : 0;
}

export function programBytes(program: uint32): uint8[] {
	const size = oglProgramBinaryLength(program);
	if (size == 0) { return []; }
	const data: uint8[] = new Array<uint8>(size + FORMAT_BYTES);
	let format = oglProgramBinary(program, data[FORMAT_BYTES], size);
	if (format == 0) { return []; }
	for (let b = 0; b < FORMAT_BYTES; b++) {
		data[b] = (format & 0xff) as uint8;
		format = format >> 8;
	}
	return data;
}

export function keepProgram(folder: string, path: string, program: uint32): void {
	const _made = mkdir(folder);
	writeKeptOnPool(path, programBytes(program));
}
