import { ACCESS_TRANSFER_READ, ACCESS_TRANSFER_WRITE, STAGE_TRANSFER } from "../constants";
import { BufferRest, StateTracker } from "./state";

function writtenBuffer(this t: StateTracker, id: uint64): int32 {
	for (let i: int32 = 0; i < t.writtenBuffers.length; i++) {
		if (t.writtenBuffers[i].id == id) { return i; }
	}
	return -1;
}

function copiedBuffer(this t: StateTracker, id: uint64): int32 {
	return t.copyBuffers.indexOf(id) as int32;
}

function waitOnBufferWrite(ref t: StateTracker, written: int32): void {
	t.sourceStages |= t.writtenBuffers[written].stages;
	t.sourceAccess |= t.writtenBuffers[written].access;
	t.writtenBuffers.splice(written, 1);
}

export function writeToBuffer(
	ref t: StateTracker,
	id: uint64,
	rest: BufferRest,
	stages: uint32,
	access: uint32,
): void {
	const written = t.writtenBuffer(id);
	const copied = t.copiedBuffer(id);
	if (written >= 0) {
		waitOnBufferWrite(t, written);
	} else if (copied >= 0) {
		t.sourceStages |= STAGE_TRANSFER;
		t.copyBuffers.splice(copied, 1);
	} else {
		t.sourceStages |= rest.stages;
	}
	t.targetStages |= stages;
	t.targetAccess |= access;
	t.writtenBuffers.push({ id: id, stages: stages, access: access, rest: rest });
}

export function readFromBuffer(
	ref t: StateTracker,
	id: uint64,
	stages: uint32,
	access: uint32,
): void {
	const written = t.writtenBuffer(id);
	if (written >= 0) {
		waitOnBufferWrite(t, written);
		t.targetStages |= stages;
		t.targetAccess |= access;
		return;
	}
	const copied = t.copiedBuffer(id);
	if (copied >= 0) { t.copyBuffers.splice(copied, 1); }
}

export function copyFromBuffer(ref t: StateTracker, id: uint64): void {
	readFromBuffer(t, id, STAGE_TRANSFER, ACCESS_TRANSFER_READ);
	t.copyBuffers.push(id);
}

export function copyToBuffer(ref t: StateTracker, id: uint64, rest: BufferRest): void {
	writeToBuffer(t, id, rest, STAGE_TRANSFER, ACCESS_TRANSFER_WRITE);
}
