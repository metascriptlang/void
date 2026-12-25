// Rows of one storage buffer handed out in stable runs: a caller writes into its run, and the
// frame uploads what changed once. Freed runs are first-fit reused and merged with their
// neighbours, where the reference's allocator bins free runs by size for constant-time search.

import { DOOR_BUFFER_STORAGE, doorMakeBuffer, doorUpdateBufferRangeOf } from "../gpu/doorGpu.ms";
import { contextGeneration } from "../gpu/door";
import { destroyBuffer } from "../gpu/draw";
import { stop } from "./stop";
import { BufferId, NO_BUFFER } from "../gpu/handles";

export struct RowRun {
	first: int32;
	count: int32;
}

export struct StoredRows<T> {
	name: string;
	width: int32;
	mostRows: int32;
	zero: T;
	values: Vec<T>;
	count: int32;
	free: Vec<RowRun>;
	buffer: BufferId;
	capacity: int32;
	generation: int32;
	changedFrom: int32;
	changedTo: int32;
}

// `width` values a row; the buffer starts at `firstRows` and doubles, never past `mostRows`.
export function storedRows<T>(
	name: string, width: int32, firstRows: int32, mostRows: int32, zero: T,
): StoredRows<T> {
	return {
		name, width, mostRows, zero, values: [], count: 0, free: [], buffer: NO_BUFFER,
		capacity: Math.min(firstRows, mostRows) as int32, generation: 0, changedFrom: 0, changedTo: 0,
	};
}

// Whether takeRun would find `count` rows.
export function hasRoom<T>(this rows: Readonly<StoredRows<T>>, count: int32): boolean {
	return rows.count <= rows.mostRows - count || rows.free.some((run) => run.count >= count);
}

export function releaseBuffer<T>(this ref rows: StoredRows<T>): void {
	if (rows.buffer != NO_BUFFER && rows.generation == contextGeneration()) {
		destroyBuffer(rows.buffer);
	}
	rows.buffer = NO_BUFFER;
}

export function takeRun<T>(this ref rows: StoredRows<T>, count: int32): int32 {
	if (count < 1) { stopOnRows(rows.name, `a run of ${count} rows was asked`); }
	for (let at = 0; at < rows.free.length; at++) {
		const run: RowRun = rows.free[at];
		if (run.count < count) { continue; }
		if (run.count == count) {
			rows.free.splice(at, 1);
		} else {
			rows.free[at] = { first: run.first + count, count: run.count - count };
		}
		return run.first;
	}
	if (rows.count > rows.mostRows - count) {
		stopOnRows(rows.name, `${count} more rows past the ${rows.count} stored exceed ${rows.mostRows}`);
	}
	const first: int32 = rows.count;
	rows.count = first + count;
	while (rows.values.length < rows.count * rows.width) { rows.values.push(rows.zero); }
	return first;
}

// A run at the end of the stored rows lowers `count` instead of waiting to be taken again.
export function giveRun<T>(this ref rows: StoredRows<T>, first: int32, count: int32): void {
	if (first < 0 || count < 1 || first + count > rows.count) {
		stopOnRows(rows.name, `a run of ${count} rows at ${first} was freed of ${rows.count} stored`);
	}
	let at: int32 = 0;
	while (at < rows.free.length && rows.free[at].first < first) { at++; }
	const before: int32 = at - 1;
	if ((at < rows.free.length && rows.free[at].first < first + count) ||
		(before >= 0 && rows.free[before].first + rows.free[before].count > first)) {
		stopOnRows(rows.name, `the run of ${count} rows at ${first} was freed twice`);
	}
	let run: RowRun = { first, count };
	if (at < rows.free.length && rows.free[at].first == first + count) {
		run.count += rows.free[at].count;
		rows.free.splice(at, 1);
	}
	if (before >= 0 && rows.free[before].first + rows.free[before].count == first) {
		run = { first: rows.free[before].first, count: rows.free[before].count + run.count };
		rows.free.splice(before, 1);
		at = before;
	}
	if (run.first + run.count == rows.count) {
		rows.count = run.first;
	} else {
		rows.free.splice(at, 0, run);
	}
}

export function markWritten<T>(this ref rows: StoredRows<T>, first: int32, count: int32): void {
	if (first < 0 || count < 1 || first + count > rows.count) {
		stopOnRows(rows.name, `${count} rows were written at ${first} of ${rows.count} stored`);
	}
	const clean: boolean = rows.changedFrom == rows.changedTo;
	rows.changedFrom = clean ? first : Math.min(rows.changedFrom, first) as int32;
	rows.changedTo = clean ? first + count : Math.max(rows.changedTo, first + count) as int32;
}

// Answers the bytes written: the span of rows written since the last upload, or every stored row
// into a buffer made again because it was too small or its context was lost.
export function upload<T>(this ref rows: StoredRows<T>): int64 {
	if (rows.count == 0) { return 0; }
	const rowBytes: int64 = (rows.width as int64) * (sizeof(T) as int64);
	if (rows.buffer == NO_BUFFER || rows.generation != contextGeneration() ||
		rows.capacity < rows.count) {
		rows.releaseBuffer();
		while (rows.capacity < rows.count) {
			rows.capacity = rows.capacity > rows.mostRows / 2 ? rows.mostRows : rows.capacity * 2;
		}
		rows.buffer = doorMakeBuffer(DOOR_BUFFER_STORAGE, [], (rows.capacity as int64) * rowBytes);
		if (rows.buffer == NO_BUFFER) {
			stopOnRows(rows.name, `no buffer of ${rows.capacity} rows was made`);
		}
		rows.generation = contextGeneration();
		rows.changedFrom = 0;
		rows.changedTo = rows.count;
	}
	const first: int32 = rows.changedFrom;
	const end: int32 = Math.min(rows.changedTo, rows.count) as int32;
	rows.changedFrom = 0;
	rows.changedTo = 0;
	if (end <= first) { return 0; }
	if (doorUpdateBufferRangeOf(
		rows.buffer, (first as int64) * rowBytes, rows.values[first * rows.width..end * rows.width],
	) != 1) {
		stopOnRows(rows.name, `the buffer refused rows ${first} to ${end}`);
	}
	return ((end - first) as int64) * rowBytes;
}

@noinline function stopOnRows(name: string, message: string): never {
	stop(`${name}: ${message}`);
}
