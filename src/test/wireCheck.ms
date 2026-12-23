import { readFileBytes } from "std/fs";
import { WireReader, WireWriter, wireRead, wireWrite } from "../loader/wire";
import { GltfImages, GltfMaterialImport, gltfInputs } from "../void3d/gltf";
import { shared } from "../void3d/gltfCrossing";
import { Pooled, codecs, pooled } from "../void3d/gltfPooled";
import { useMeshopt } from "../void3d/meshopt";

enum Mode { Still, Moving, Gone }

struct Point {
	x: float32;
	y: float64;
}

struct Part {
	name: string;
	mode: Mode;
	was: Mode | null;
	at: Point;
	aim: Point | null;
	count: int32 | null;
	owned: Vec<int16>;
	shared: uint32[];
}

struct Whole {
	first: uint8;
	names: string[];
	parts: Vec<Part>;
	some: Vec<Part | null>;
	ready: boolean;
	last: string | null;
}


// What a page and its Worker do, with the bytes in one array between them.
function bytesInto(bytes: uint8[]): WireWriter {
	return new WireWriter((from: Readonly<Ptr<uint8>>, size: int32): void => {
		for (let i: int32 = 0; i < size; i++) { bytes.push(from[i]); }
	});
}

function readerOf(numbers: Readonly<Span<float64>>, bytes: uint8[]): WireReader {
	let at: int32 = 0;
	return new WireReader([...numbers], (to: Ptr<uint8>, size: int32): void => {
		for (let i: int32 = 0; i < size; i++) { to[i] = bytes[at + i]; }
		at += size;
	});
}

test "a value arrives as it left: numbers of each width, texts, enums, arrays, and what is null" {
	const part: Part = {
		name: "đèn", mode: Mode.Moving, was: Mode.Gone, at: { x: -0.5, y: 1.0e300 }, aim: null, count: -3,
		owned: [-32768, 32767], shared: [4294967295, 0],
	};
	const other: Part = {
		name: "", mode: Mode.Still, was: null, at: { x: 0.0, y: 0.0 }, aim: { x: 1.5, y: 2.5 }, count: null,
		owned: [], shared: [],
	};
	const whole: Whole = {
		first: 255, names: ["a", "", "c"], parts: [part, other], some: [null, part, null], ready: true, last: "end",
	};
	const bytes: uint8[] = [];
	const out = bytesInto(bytes);
	wireWrite(out, whole);
	const back: Whole = wireRead(readerOf(out.numbers, bytes), null as Whole | null);
	assert back.first == 255 && back.ready && back.last == "end";
	assert back.names.join("|") == "a||c";
	assert back.parts.length == 2 && back.some.length == 3;
	assert back.some[0] === null && back.some[2] === null;
	assert back.some[1]?.name == "đèn";
	const near = back.parts[0];
	assert near.name == "đèn" && near.mode == Mode.Moving && near.was == Mode.Gone;
	assert near.at.x == -0.5 && near.at.y == 1.0e300 && near.aim === null && near.count == -3;
	assert near.owned.length == 2 && near.owned[0] == -32768 && near.owned[1] == 32767;
	assert near.shared.length == 2 && near.shared[0] == 4294967295 && near.shared[1] == 0;
	const far = back.parts[1];
	assert far.name == "" && far.mode == Mode.Still && far.was === null && far.count === null;
	assert far.aim?.x == 1.5 && far.aim?.y == 2.5 && far.owned.length == 0 && far.shared.length == 0;
}

function sameBytes(one: uint8[], other: uint8[]): boolean {
	return one.length == other.length && one.every((byte: uint8, i: number): boolean => byte == other[i as int32]);
}

struct Crossed {
	back: Pooled;
	// Written again it is the first row, number for number and byte for byte.
	same: boolean;
}

function crossed(name: string): Crossed {
	const file = readFileBytes("tests/fixtures/gltf/" + name);
	if (!file.ok) { console.log(`no fixture ${name}`); unreachable; }
	const done = pooled(file.value, name, GltfMaterialImport.Legacy, gltfInputs(null, GltfImages.Left));
	const bytes: uint8[] = [];
	const out = bytesInto(bytes);
	wireWrite(out, done);
	const back: Pooled = wireRead(readerOf(out.numbers, bytes), null as Pooled | null);
	const again: uint8[] = [];
	const second = bytesInto(again);
	wireWrite(second, back);
	const row: float64[] = [...out.numbers];
	const secondRow: float64[] = [...second.numbers];
	return { back: back, same: row.join(" ") == secondRow.join(" ") && sameBytes(bytes, again) };
}

test "a decoded document crosses whole, with its meshes, morphs, clips and the images left to the page" {
	useMeshopt();
	assert codecs().includes("gltfWorker.ms -d:voidGltfMeshopt\n");
	let whole = crossed("texturedScene.glb");
	assert whole.same;
	let scene = move whole.back.crossing;
	if (scene === null) { unreachable; }
	const read = shared(scene);
	assert read.data.meshes.length > 0 && read.data.meshes[0].vertices.length > 0;
	assert read.left.length > 0 && read.left[0] !== null && read.binaryStart > 0;
	let packed = crossed("meshopt/morphXor.glb");
	assert packed.same;
	let cube = move packed.back.crossing;
	if (cube === null) { unreachable; }
	const moving = shared(cube);
	assert moving.data.morphs.length == 1 && moving.data.animations.length == 1;
}

test "a document that cannot be read crosses as its reason, and one with buffers beside it as their names" {
	const cut = "glTF".asBytes();
	const broken = pooled(cut, "cut.glb", GltfMaterialImport.Legacy, gltfInputs(null, GltfImages.Left));
	assert broken.why.includes("cut.glb") && broken.crossing === null;
	const split = crossed("texturedSplit.gltf");
	assert split.same;
	const parts = split.back;
	assert parts.why == "" && parts.crossing === null && parts.buffers.join(" ") == "texturedSplit.bin";
}
