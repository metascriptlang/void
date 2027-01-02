// Every packed stage unpacks to the stage its name is the hash of, so a damaged or hand-edited file
// fails here, not at a draw.

import { readDir, readFile } from "std/fs";
import { sha256 } from "std/crypto/sha256";
import { encodeBase64 } from "std/crypto/encoding";
import { unpackedStage } from "../shader/packedStage";
import { stockModuleOf } from "../void3d/stockRows";
import { GPUShaderModuleDescriptor } from "../webgpu/types.ms";
import { stockModule } from "./stockModule";
import { rowIndexOf } from "../void3d/appMaterialFamily";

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

function tables(made: GPUShaderModuleDescriptor): string {
	let out = "";
	for (const b of made.bindings) {
		out += `${b.group} ${b.binding} ${b.kind} ${b.visibility} ${b.size} ${b.nativeSlot} ` +
			`${b.textureBinding} ${b.nativeName} ${b.sampleType} ${b.samplerType} ${b.viewDimension};`;
	}
	for (const a of made.attributes) {
		out += `${a.location} ${a.semanticIndex} ${a.nativeName} ${a.baseType};`;
	}
	return out;
}

test "a row compiled in has the bindings and attributes stockStages/ lists for it" {
	const lit: GPUShaderModuleDescriptor = stockModuleOf<"lit">(0);
	const line: GPUShaderModuleDescriptor = stockModuleOf<"line">(0);
	const skinned: GPUShaderModuleDescriptor = stockModuleOf<"skinOutlineJointStorageMorphed">(0);
	assert lit.bindings.length > 0;
	assert tables(lit) == tables(stockModule(rowIndexOf("lit")));
	assert tables(line) == tables(stockModule(rowIndexOf("line")));
	assert tables(skinned) ==
		tables(stockModule(rowIndexOf("skinOutlineJointStorageMorphed")));
}
