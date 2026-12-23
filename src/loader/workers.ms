// The page's half of a job done beside the frame: numbers and files go to a Worker that runs a program of
// its own, which workerServe.ms answers from, and what it made of them is taken into the program's memory
// once. A program is named with asset(), and the packaging step builds and ships it (shipAssets.ms).

import { FileEntry } from "./file";
import { WireReader } from "./wire";
import {
	voidJob, voidJobCount, voidJobDrop, voidJobFile, voidJobNumber, voidJobNumbers, voidJobSend, voidJobState, voidJobTake,
	voidJobText, voidJobWhy,
} from "./workers.h";

export enum JobState {
	OnItsWay,
	Answered,
	// Its Worker stopped on it, as on a file larger than its memory.
	Stopped,
	// No Worker takes it: the page's policy allows none, or the page was not packaged with it.
	OnFrame,
}

// `files` says in the page's console what is decoded on the frame when no Worker starts; `codecs` names
// what the page turned on, a line each, which its Worker must have too.
export function openJob(program: string, files: string, codecs: string): int32 { return voidJob(program, files, codecs); }

export function addNumber(job: int32, number: float64): void { voidJobNumber(job, number); }

export function addText(job: int32, text: string): void { voidJobText(job, text); }

export function addFile(job: int32, file: FileEntry): void { voidJobFile(job, file.source); }

export function sendJob(job: int32): void { voidJobSend(job); }

export function jobState(job: int32): JobState { return voidJobState(job) as JobState; }

export function jobError(job: int32): string { return voidJobWhy(job) as string; }

export function answerOf(job: int32): WireReader {
	let numbers: Vec<float64> = new Array(voidJobCount(job));
	voidJobNumbers(job, numbers[0]);
	return new WireReader(move numbers, (to: Ptr<uint8>, size: int32): void => { voidJobTake(job, to, size); });
}

export function dropJob(job: int32): void { voidJobDrop(job); }
