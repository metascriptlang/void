import { readFile, readFileBytes } from "std/fs";
import { zstdDecode } from "../assets/zstd";

// Streams of the zstd command 1.5.7, and one written by hand and read back by it, of the forms it does
// not choose; in expected.txt the length and hash of what each holds. Between them: raw, repeated and
// packed blocks; literals raw, repeated and in a Huffman code, of one stream and four, its weights plain
// and packed, and the last block's code again; every kind of table; and frames one after another.
const FOLDER: string = "tests/fixtures/zstd/";

function fixture(name: string): uint8[] {
	const read = readFileBytes(FOLDER + name);
	if (!read.ok) { console.log(`no fixture ${name}`); unreachable; }
	return [...read.value];
}

function digest(bytes: readonly uint8[]): uint32 {
	let sum: uint32 = 0;
	for (const byte of bytes) { sum = (sum ^ (byte as uint32)) * 16777619; }
	return sum;
}

test "each stream unpacks to the bytes the zstd command packed" {
	const found = readFile(FOLDER + "expected.txt");
	assert found.ok;
	if (!found.ok) { return; }
	const lines = found.value.trim().split("\n");
	assert lines.length == 13;
	for (const line of lines) {
		const words = line.split(" ");
		const bytes = zstdDecode(fixture(words[0]), parseInt(words[1]) as int32);
		if (bytes === null) { console.log(`${words[0]} was refused`); }
		assert bytes !== null && `${digest(bytes)}` == words[2];
	}
}

test "a stream of another length than asked, cut short, or made with a dictionary is refused" {
	const whole = fixture("frames.zst");
	assert zstdDecode(whole, 1000) !== null;
	assert zstdDecode(whole, 999) === null && zstdDecode(whole, 1001) === null;
	assert zstdDecode([], 1) === null && zstdDecode([...whole, 0], 1000) === null;
	assert zstdDecode(fixture("dictionary.zst"), 600) === null;
	for (const name of ["frames.zst", "fewLetters.zst"]) {
		const stream = fixture(name);
		const length: int32 = name == "frames.zst" ? 1000 : 180;
		for (let kept: int32 = 0; kept < (stream.length as int32); kept++) {
			assert zstdDecode(stream.slice(0, kept), length) === null;
		}
	}
}

// The checksum is passed over, so a flipped bit may give other bytes; it must not read or write outside.
test "a stream with a byte changed ends, refused or with as many bytes as asked" {
	for (const name of ["fewLetters.zst", "byHand.zst", "frames.zst"]) {
		const length: int32 = name == "frames.zst" ? 1000 : (name == "byHand.zst" ? 97767 : 180);
		const whole = fixture(name);
		for (let at: int32 = 0; at < (whole.length as int32); at++) {
			const changed: uint8[] = [...whole];
			changed[at] = changed[at] ^ ((1 << (at % 8)) as uint8);
			const bytes = zstdDecode(changed, length);
			assert bytes === null || bytes.length == length;
		}
	}
}
