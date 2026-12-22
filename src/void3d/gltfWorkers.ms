// The page's half of decoding glTF beside the frame: a document's files go to a Worker that runs
// gltfWorker.ms and come back as `Pooled`, taken into the program's memory once (three.js
// DRACOLoader.js:76,444 @61de141 and Babylon dracoCodec.ts:152-176 @dafb8b0 do so for Draco alone).

import { asset } from "../loader/asset";
import { FileEntry, resolvedUrl } from "../loader/file";
import { WireReader, wireRead } from "../loader/wire";
import { GltfMaterialImport } from "./gltf";
import { Pooled, codecs } from "./gltfPooled";
import {
	voidGltfJob, voidGltfJobCount, voidGltfJobDrop, voidGltfJobFile, voidGltfJobNumbers, voidGltfJobSend,
	voidGltfJobState, voidGltfJobTake, voidGltfJobText, voidGltfJobWhy,
} from "./gltfWorkers.h";

export enum GltfJobState {
	OnItsWay,
	Answered,
	// Its Worker stopped on it, as on a document larger than its memory.
	Stopped,
	// No Worker takes it: the page's policy allows none, or the page was not packaged with it.
	OnFrame,
}

export function openGltfJob(url: string, materials: GltfMaterialImport, document: FileEntry): int32 {
	const job = voidGltfJob(resolvedUrl(asset("./gltfWorker.ms")), codecs(), materials as int32);
	voidGltfJobText(job, url);
	voidGltfJobFile(job, document.source);
	return job;
}

export function addGltfBuffer(job: int32, name: string, buffer: FileEntry): void {
	voidGltfJobText(job, name);
	voidGltfJobFile(job, buffer.source);
}

export function sendGltfJob(job: int32): void { voidGltfJobSend(job); }

export function gltfJobState(job: int32): GltfJobState { return voidGltfJobState(job) as GltfJobState; }

export function gltfJobError(job: int32): string { return voidGltfJobWhy(job) as string; }

export function gltfAnswer(job: int32): Pooled {
	let numbers: Vec<float64> = new Array(voidGltfJobCount(job));
	voidGltfJobNumbers(job, numbers[0]);
	const from = new WireReader(move numbers, (to: Ptr<uint8>, size: int32): void => { voidGltfJobTake(job, to, size); });
	return wireRead(from, null as Pooled | null);
}

export function dropGltfJob(job: int32): void { voidGltfJobDrop(job); }
