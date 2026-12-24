// The binary parts of the glTF documents the checks write by hand.

const F32_ONE: uint32 = 0x3F800000;

export function pushLe32(ref out: Vec<uint8>, bits: uint32): void {
	out.push((bits & 0xFF) as uint8);
	out.push(((bits >> 8) & 0xFF) as uint8);
	out.push(((bits >> 16) & 0xFF) as uint8);
	out.push(((bits >> 24) & 0xFF) as uint8);
}

// The positions and the normals of the triangle (0, 0, 0), (1, 0, 0), (0, 1, 0).
export function pushTriangle(ref out: Vec<uint8>): void {
	for (const lane of [0, 0, 0, 1, 0, 0, 0, 1, 0, 0, 0, 1, 0, 0, 1, 0, 0, 1]) {
		pushLe32(out, lane == 1 ? F32_ONE : 0);
	}
}

// pushTriangle, its indices, joints, weights and two inverse bind matrices.
export function skinPayload(
	wide: boolean = false, asymmetric: boolean = false, index32: boolean = false,
): Vec<uint8> {
	let bytes: Vec<uint8> = [];
	pushTriangle(bytes);
	if (index32) {
		for (const index of [0, 1, 2]) { pushLe32(bytes, index as uint32); }
	} else {
		for (const value of [0, 0, 1, 0, 2, 0, 0, 0]) { bytes.push(value as uint8); }
	}
	for (const joint of [0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, 0]) {
		bytes.push(joint as uint8);
		if (wide) { bytes.push(0); }
	}
	for (const bits of [
		0x3f800000 as uint32, 0 as uint32, 0 as uint32, 0 as uint32,
		0x3f800000 as uint32, 0 as uint32, 0 as uint32, 0 as uint32,
		0x3e800000 as uint32, 0x3f400000 as uint32, 0 as uint32, 0 as uint32,
	]) { pushLe32(bytes, bits); }
	for (let joint = 0; joint < 2; joint++) {
		for (let cell = 0; cell < 16; cell++) {
			let bits: uint32 = cell % 5 == 0 ? 0x3f800000 as uint32 : 0 as uint32;
			if (asymmetric && cell == 12) { bits = 0xbf800000 as uint32; }
			if (asymmetric && joint == 1 && cell == 13) { bits = 0xc0000000 as uint32; }
			pushLe32(bytes, bits);
		}
	}
	return move bytes;
}

// A GLB of `chunks`, each the JSON or the binary chunk by its kind. glTF 2.0.1 section 4.4: a
// 12-byte header, then chunks of (length, type, data), each padded to four bytes, the JSON with
// spaces and the BIN with zeros.
export function glbOf(
	json: string,
	bin: Readonly<Span<uint8>>,
	chunks: Readonly<Span<uint32>>,
): Vec<uint8> {
	let text: Vec<uint8> = [];
	for (let i = 0; i < json.byteLength(); i++) { text.push(json.byteAt(i) as uint8); }
	while ((text.length as int32) % 4 != 0) { text.push(0x20 as uint8); }
	let binary: Vec<uint8> = [];
	for (const b of bin) { binary.push(b); }
	while ((binary.length as int32) % 4 != 0) { binary.push(0 as uint8); }
	let body: Vec<uint8> = [];
	for (const kind of chunks) {
		const payload: Vec<uint8> = kind == (0x4E4F534A as uint32) ? text : binary;
		pushLe32(body, payload.length as uint32);
		pushLe32(body, kind);
		for (const b of payload) { body.push(b); }
	}
	let out: Vec<uint8> = [];
	pushLe32(out, 0x46546C67 as uint32);
	pushLe32(out, 2 as uint32);
	pushLe32(out, (12 + (body.length as int32)) as uint32);
	for (const b of body) { out.push(b); }
	return out;
}

export function jsonThenBin(): Vec<uint32> {
	return [0x4E4F534A as uint32, 0x004E4942 as uint32];
}
