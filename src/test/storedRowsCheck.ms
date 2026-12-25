import { StoredRows, storedRows, giveRun, hasRoom, takeRun } from "../void3d/storedRows";
import { BufferId } from "../gpu/handles";

test "freed rows are reused first-fit and merge with their neighbours" {
	let rows: StoredRows<float32> = storedRows("test rows", 1, 4, 1024, 0.0 as float32);
	const a = rows.takeRun(4);
	const b = rows.takeRun(3);
	const c = rows.takeRun(5);
	const d = rows.takeRun(2);
	assert a == 0 && b == 4 && c == 7 && d == 12 && rows.count == 14;
	rows.giveRun(b, 3);
	rows.giveRun(a, 4);
	assert rows.free.length == 1 && rows.free[0].first == 0 && rows.free[0].count == 7;
	assert rows.takeRun(5) == 0 && rows.takeRun(2) == 5;
	assert rows.free.length == 0 && rows.count == 14;
	rows.giveRun(c, 5);
	rows.giveRun(d, 2);
	assert rows.free.length == 0 && rows.count == 7;
}

when (voidDummy) {
	import { openTestDevice, closeTestDevice } from "./drawHelpers";
	import { markWritten, upload } from "../void3d/storedRows";
	import { DOOR_BUFFER_STORAGE, doorMakeBufferOf, doorReadBuffer } from "../gpu/doorGpu.ms";
	import { destroyBuffer } from "../gpu/draw";

	function wave(seed: int32): float32 {
		return Math.sin((seed as float64) * 1.7) as float32;
	}

	function uploadedMatches(rows: StoredRows<float32>): boolean {
		const bytes: int32 = rows.count * rows.width * 4;
		const wanted: BufferId = doorMakeBufferOf(
			DOOR_BUFFER_STORAGE, rows.values[0..rows.count * rows.width]);
		let expected: Vec<uint8> = new Array(bytes);
		let kept: Vec<uint8> = new Array(rows.capacity * rows.width * 4);
		const read: boolean = doorReadBuffer(wanted, expected) == 1 &&
			doorReadBuffer(rows.buffer, kept) == 1;
		destroyBuffer(wanted);
		if (!read) { return false; }
		for (let i = 0; i < bytes; i++) {
			if (kept[i] != expected[i]) { return false; }
		}
		return true;
	}

	function writeRun(ref rows: StoredRows<float32>, first: int32, count: int32, seed: int32): void {
		for (let i = first * rows.width; i < (first + count) * rows.width; i++) {
			rows.values[i] = wave(seed + i);
		}
		rows.markWritten(first, count);
	}

	test "an upload writes the rows changed since the last, and all of them once outgrown" {
		openTestDevice();
		defer closeTestDevice();
		let rows: StoredRows<float32> = storedRows("test rows", 3, 4, 1024, 0.0 as float32);
		assert rows.upload() == 0;
		const a = rows.takeRun(4);
		writeRun(rows, a, 4, 1);
		assert rows.upload() == 4 * 12 && rows.capacity == 4 && uploadedMatches(rows);
		assert rows.upload() == 0;
		writeRun(rows, 1, 1, 70);
		writeRun(rows, 2, 1, 90);
		assert rows.upload() == 2 * 12 && uploadedMatches(rows);
		const b = rows.takeRun(6);
		writeRun(rows, b, 6, 200);
		assert rows.upload() == 10 * 12 && rows.capacity == 16 && uploadedMatches(rows);
		writeRun(rows, b, 6, 300);
		rows.giveRun(b, 6);
		assert rows.upload() == 0 && uploadedMatches(rows);
	}

	test "a buffer grows to the most rows it may hold and no further" {
		openTestDevice();
		defer closeTestDevice();
		let rows: StoredRows<float32> = storedRows("test rows", 3, 4, 7, 0.0 as float32);
		writeRun(rows, rows.takeRun(5), 5, 1);
		assert rows.upload() == 5 * 12 && rows.capacity == 7 && uploadedMatches(rows);
		assert rows.hasRoom(2) && !rows.hasRoom(3);
		rows.giveRun(0, 3);
		assert rows.hasRoom(3) && !rows.hasRoom(4);
	}
}
