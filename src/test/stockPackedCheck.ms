// Every packed stage unpacks to the stage its name is the hash of, so a damaged or hand-edited file
// fails here, not at a draw.

import { readDir, readFile } from "std/fs";
import { sha256 } from "std/crypto/sha256";
import { encodeBase64 } from "std/crypto/encoding";
import { unpackedStage } from "../void3d/stockPacked";

const ARMS: readonly string[] = ["spirv", "glsl300es", "hlsl5"];

test "each packed stock stage unpacks to the stage it is named for" {
	for (const arm of ARMS) {
		const names = readDir(`src/void3d/stockStages/${arm}`);
		let packed = 0;
		for (const name of names) {
			if (!name.endsWith(".zst")) { continue; }
			packed++;
			const parts = name.split(".");
			const read = readFile(`src/void3d/stockStages/${arm}/${name}`);
			assert read.ok;
			if (!read.ok) { return; }
			const bytes = unpackedStage(read.value, Number(parts[1]) as int32, name);
			// SPIR-V and DXBC are named for their base64, GLSL for its text.
			const plain: uint8[] = [...bytes];
			const printed = arm == "glsl300es" ? Buffer.from(plain).toString() : plain.encodeBase64();
			assert sha256(printed.asBytes()).toHex() == parts[0];
		}
		assert packed > 0;
	}
}
