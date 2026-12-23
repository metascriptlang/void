import { crc32Update } from "std/compress/crc32";
import { readFileBytes, rename, writeFileBytes } from "std/fs";
import { IoError } from "std/io/errors";

// The checksum that ends the file, because a driver trusts what it is given and a power cut can leave part of a file
// behind. It starts from the driver's version, as Godot checks both (rendering_device_driver_vulkan.cpp:5354-5370 @cafc17a).
const SEAL_BYTES: int32 = 4;

function placed(path: string, data: Readonly<Span<uint8>>): Result<void, IoError> {
	try writeFileBytes(path + ".part", data);
	return rename(path + ".part", path);
}

function writeSealed(path: string, data: Readonly<Span<uint8>>, checksum: uint32): void {
	const size = data.length as int32;
	const file: uint8[] = new Array<uint8>(size + SEAL_BYTES);
	for (let i = 0; i < size; i++) { file[i] = data[i]; }
	for (let b = 0; b < SEAL_BYTES; b++) { file[size + b] = ((checksum >> ((8 * b) as uint32)) & 0xff) as uint8; }
	const written = placed(path, file);
	if (!written.ok) { console.warn(`void: compiled shaders were not kept in ${path}: ${written.error.message}`); }
}

export function writeKept(path: string, data: Readonly<Span<uint8>>, driver: uint32 = 0): void {
	if (data.length == 0) { return; }
	writeSealed(path, data, crc32Update(driver, data));
}

export async function writeKeptOnPool(path: string, data: uint8[], driver: uint32 = 0): Promise<void> {
	if (data.length == 0) { return; }
	const checksum = crc32Update(driver, data);
	await spawn((): void => writeSealed(path, data, checksum));
}

// Empty when the file is absent, damaged or another driver version's.
export function readKept(path: string, driver: uint32 = 0): uint8[] {
	const file = readFileBytes(path);
	if (!file.ok || (file.value.length as int32) <= SEAL_BYTES) { return []; }
	const data: uint8[] = [...file.value];
	let sum: uint32 = 0;
	for (let b = 0; b < SEAL_BYTES; b++) { sum = (sum << 8) | (data.pop()! as uint32); }
	return sum == crc32Update(driver, data) ? data : [];
}
