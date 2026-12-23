import { GPUBufferUsage, GPUMapMode } from "../types/constants.ms";
import { refuse, stop } from "../types/stop.ms";

// A size of 0 means the rest of the buffer, as WebGPU's omitted size does.
@noinline export function checkedMapRange(
	member: string,
	id: uint32,
	bufferSize: int64,
	offset: int64,
	size: int64,
): int64 {
	if (offset < 0 || offset % 8 != 0) {
		stop(`${member} offset ${offset} of GPUBuffer ${id} is not a non-negative multiple of 8`);
	}
	const length = size == 0 ? bufferSize - offset : size;
	if (length <= 0 || length % 4 != 0) {
		stop(`${member} size ${length} of GPUBuffer ${id} is not a positive multiple of 4`);
	}
	if (offset + length > bufferSize) {
		stop(`${member} of ${length} bytes at ${offset} overruns GPUBuffer ${id} of ${bufferSize}`);
	}
	return length;
}

// `mapMode` is the buffer's current map (0 when unmapped); returns the byte length mapped.
@noinline export function checkedMapAsync(
	id: uint32,
	usage: int32,
	mapMode: int32,
	bufferSize: int64,
	mode: int32,
	offset: int64,
	size: int64,
): int64 {
	const read = mode == (GPUMapMode.READ as int32);
	if (!read && mode != (GPUMapMode.WRITE as int32)) {
		stop(`mapAsync mode ${mode} is not GPUMapMode READ or WRITE`);
	}
	const need = read ? GPUBufferUsage.MAP_READ as int32 : GPUBufferUsage.MAP_WRITE as int32;
	if ((usage & need) == 0) {
		stop(
			`mapAsync ${read ? "READ" : "WRITE"} on GPUBuffer ${id}, created without ` +
				`${read ? "MAP_READ" : "MAP_WRITE"}`,
		);
	}
	if (mapMode != 0) { stop(`mapAsync on GPUBuffer ${id}, which is already mapped`); }
	return checkedMapRange("mapAsync", id, bufferSize, offset, size);
}

// A size of 0 means the rest of the mapped range; returns the byte length.
@noinline export function checkedMappedRange(
	member: string,
	id: uint32,
	bufferSize: int64,
	currentMode: int32,
	mapOffset: int64,
	mapSize: int64,
	mode: int32,
	offset: int64,
	size: int64,
): int64 {
	if (currentMode != mode) {
		stop(
			`${member} on GPUBuffer ${id}, which is not mapped for ${mode == 1 ? "READ" : "WRITE"}`,
		);
	}
	const length = checkedMapRange(
		member,
		id,
		bufferSize,
		offset,
		size == 0 ? mapOffset + mapSize - offset : size,
	);
	if (offset < mapOffset || offset + length > mapOffset + mapSize) {
		stop(
			`${member} of ${length} bytes at ${offset} leaves the mapped range ` +
				`${mapOffset}..${mapOffset + mapSize} of GPUBuffer ${id}`,
		);
	}
	return length;
}

@noinline export function checkedUnmap(id: uint32, mapMode: int32): void {
	if (mapMode == 0) { stop(`unmap on GPUBuffer ${id}, which is not mapped`); }
}

// WebGPU lets a mappable buffer carry only the one copy usage that matches its map direction.
export function bufferRefusal(size: int64, usage: int32): string {
	const mapRead = GPUBufferUsage.MAP_READ as int32;
	const mapWrite = GPUBufferUsage.MAP_WRITE as int32;
	if (size <= 0) { return "GPUBufferDescriptor.size must be positive"; }
	if ((usage & mapRead) != 0 && usage != (mapRead | (GPUBufferUsage.COPY_DST as int32))) {
		return "GPUBufferUsage MAP_READ combines only with COPY_DST";
	}
	if ((usage & mapWrite) != 0 && usage != (mapWrite | (GPUBufferUsage.COPY_SRC as int32))) {
		return "GPUBufferUsage MAP_WRITE combines only with COPY_SRC";
	}
	return "";
}

export function checkedBuffer(size: int64, usage: int32): void {
	refuse(bufferRefusal(size, usage));
}
