// The page's half of decoding glTF beside the frame: a document's files go to a Worker that runs
// gltfWorker.ms and come back as `Pooled` (three.js DRACOLoader.js:76,444 @61de141 and Babylon
// dracoCodec.ts:152-176 @dafb8b0 do so for Draco alone).

import { asset } from "../loader/asset";
import { FileEntry, resolvedUrl } from "../loader/file";
import { wireRead } from "../loader/wire";
import { addFile, addNumber, addText, answerOf, openJob } from "../loader/workers";
import { GltfMaterialImport } from "./gltf";
import { Pooled, codecs } from "./gltfPooled";

export function openGltfJob(url: string, materials: GltfMaterialImport, document: FileEntry): int32 {
	const job = openJob(resolvedUrl(asset("./gltfWorker.ms")), "glTF files", codecs());
	addNumber(job, (materials as int32) as float64);
	addText(job, url);
	addFile(job, document);
	return job;
}

export function addGltfBuffer(job: int32, name: string, buffer: FileEntry): void {
	addText(job, name);
	addFile(job, buffer);
}

export function gltfAnswer(job: int32): Pooled {
	const from = answerOf(job);
	return wireRead(from, null as Pooled | null);
}
