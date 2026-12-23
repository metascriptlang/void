import { mkdir, readFileBytes, writeFileBytes } from "std/fs";
import { readKept, writeKept } from "../webgpu/keptFile";

const PATH = "out/keptFileCheck.bin";

function readAfter(file: uint8[]): uint8[] {
	const _written = writeFileBytes(PATH, file);
	return readKept(PATH, 7);
}

test "a kept file is read whole, and not at all once a byte changed, a part is gone or the driver is another" {
	const _out = mkdir("out");
	let data: uint8[] = [];
	for (let i = 0; i < 300; i++) { data.push((i % 251) as uint8); }
	writeKept(PATH, data, 7);
	const read = readKept(PATH, 7);
	assert read.length == data.length;
	for (let i = 0; i < data.length; i++) { assert read[i] == data[i]; }
	assert readKept(PATH, 8).length == 0;
	const raw = readFileBytes(PATH);
	assert raw.ok;
	let file: uint8[] = [...raw.value];
	for (const at of [0, 150, file.length - 1]) {
		file[at] = file[at] ^ 1;
		assert readAfter(file).length == 0;
		file[at] = file[at] ^ 1;
	}
	assert readAfter(file).length == data.length;
	assert readAfter(file.slice(0, 200)).length == 0;
	assert readAfter(new Array<uint8>(file.length)).length == 0;
	assert readAfter([]).length == 0;
	assert readKept("out/keptFileAbsent.bin", 7).length == 0;
}
