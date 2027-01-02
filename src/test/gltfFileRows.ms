// What a glTF file is drawn with while running, beside what the build read of it, with no registry
// between them: another model of the program cannot hide a row the build missed.

import { readDir, readFileBytes } from "std/fs";
import { dirname, join } from "std/fs/path";
import {
	GltfData, GltfDiagnostic, GltfFile, GltfMaterialImport, loadGlbDetailed, loadGltfDetailed,
} from "../void3d/gltf";
import { sourceAt } from "../void3d/gltfScene/meshMaterials";
import { gltfProgramOf } from "../void3d/gltfScene/programs";
import { ProgramKey } from "../void3d/gpu3d";
import { casterKey, jointsStoredOf, residentOf } from "../void3d/gpu3d/drawnKeys";
import { programRow } from "../void3d/gpu3d/programs";

export struct FileRows {
	file: string;
	rows: int32[];
}

function addDrawn(ref keys: ProgramKey[], key: ProgramKey): void {
	keys.push({ ...key, shadowed: false });
	keys.push(key);
	keys.push({ ...key, shadowPcf5: key.shadowed });
	keys.push(casterKey(key));
}

// Every key a frame can draw `data`'s meshes with.
export function drawnKeys(data: GltfData): ProgramKey[] {
	let keys: ProgramKey[] = [];
	for (let mesh: int32 = 0; mesh < (data.meshes.length as int32); mesh++) {
		const own: ProgramKey = gltfProgramOf(sourceAt(data, data.meshMaterials[mesh]));
		const forms: ProgramKey[] = [own];
		const skinned = mesh < (data.skinMeshes.length as int32) && data.skinMeshes[mesh] !== null;
		if (skinned) {
			forms.push(own.withSkin());
			const stored = own.withSkin().jointsStoredOf();
			if (stored !== null) { forms.push(stored); }
		}
		for (const morph of data.morphs) {
			if (mesh != morph.firstPrimitive) { continue; }
			for (const form of [...forms]) { forms.push({ ...form, morphed: true }); }
		}
		for (const form of forms) {
			addDrawn(keys, form);
			const resident = form.residentOf();
			if (resident !== null) { addDrawn(keys, resident); }
		}
	}
	return keys;
}

// The keys `data` draws with whose rows are not in `built`, described, each once.
export function missingRows(data: GltfData, built: int32[]): string[] {
	const missing: string[] = [];
	for (const key of drawnKeys(data)) {
		const row = programRow(key);
		if (row < 0 || built.includes(row)) { continue; }
		const line = key.describe();
		if (!missing.includes(line)) { missing.push(line); }
	}
	return missing;
}

// The file as the app loads it, its neighbours handed in, or why that import refuses it.
export function loadedFile(
	file: string, materials: GltfMaterialImport,
): Result<GltfData, GltfDiagnostic> {
	const bytes = bytesOf(file);
	if (file.endsWith(".glb")) { return loadGlbDetailed(bytes, file, materials); }
	let beside: Vec<GltfFile> = [];
	for (const name of readDir(dirname(file))) {
		if (!name.includes(".")) { continue; }
		beside.push({ name: name, bytes: bytesOf(join(dirname(file), name)) });
	}
	return loadGltfDetailed(Buffer.from(bytes).toString(), [], file, materials, beside);
}

function bytesOf(file: string): Vec<uint8> {
	const read = readFileBytes(file);
	return read.ok ? [...read.value] : [];
}
