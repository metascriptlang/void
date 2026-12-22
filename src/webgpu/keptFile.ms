import { rename, writeFileBytes } from "std/fs";
import { IoError } from "std/io/errors";

function placed(path: string, data: Readonly<Span<uint8>>): Result<void, IoError> {
	try writeFileBytes(path + ".part", data);
	return rename(path + ".part", path);
}

export function writeKept(path: string, data: Readonly<Span<uint8>>): void {
	if (data.length == 0) { return; }
	const written = placed(path, data);
	if (!written.ok) { console.warn(`void: compiled shaders were not kept in ${path}: ${written.error.message}`); }
}

export async function writeKeptOnPool(path: string, data: uint8[]): Promise<void> {
	if (data.length == 0) { return; }
	await spawn((): void => writeKept(path, data));
}
