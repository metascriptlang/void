import {
	ACCESS_SHADER_READ,
	ACCESS_TRANSFER_READ,
	ACCESS_TRANSFER_WRITE,
	LAYOUT_GENERAL,
	LAYOUT_TRANSFER_DST,
	LAYOUT_TRANSFER_SRC,
	LAYOUT_UNDEFINED,
	STAGE_TRANSFER,
} from "../constants";
import {
	ALL_MIPS,
	StateTracker,
	TextureRest,
	TextureWrite,
	addImageBarrier,
	textureDependency,
} from "./state";

function levelIndex<T extends { id: uint64; mip: int32 }>(
	levels: Readonly<Span<T>>,
	id: uint64,
	mip: int32,
): int32 {
	for (let i: int32 = 0; i < levels.length; i++) {
		if (levels[i].id == id && levels[i].mip == mip) { return i; }
	}
	return -1;
}

function writtenTexture(this t: StateTracker, id: uint64, mip: int32): int32 {
	return levelIndex(t.writtenTextures, id, mip);
}

function settledTexture(this t: StateTracker, id: uint64, mip: int32): int32 {
	return levelIndex(t.settledTextures, id, mip);
}

function copiedTexture(this t: StateTracker, id: uint64, mip: int32): int32 {
	return levelIndex(t.copyTextures, id, mip);
}

function restingAccess(ref t: StateTracker, id: uint64, mip: int32): uint32 {
	const settled = t.settledTexture(id, mip);
	if (settled < 0) { return 0; }
	t.sourceStages |= t.settledTextures[settled].stages;
	return t.settledTextures[settled].access;
}

function waitOnTextureWrite(ref t: StateTracker, written: int32): TextureWrite {
	const write = t.writtenTextures[written];
	t.sourceStages |= write.stages;
	t.writtenTextures.splice(written, 1);
	return write;
}

@inline function noteTextureWrite(
	ref t: StateTracker,
	id: uint64,
	mip: int32,
	rest: TextureRest,
	stages: uint32,
	access: uint32,
	layout: int32,
): void {
	t.writtenTextures.push({
		id: id,
		mip: mip,
		pass: t.pass,
		stages: stages,
		access: access,
		layout: layout,
		rest: rest,
	});
}

export function writeToTexture(
	ref t: StateTracker,
	id: uint64,
	mip: int32,
	rest: TextureRest,
	stages: uint32,
	access: uint32,
	layout: int32,
): void {
	const written = t.writtenTexture(id, mip);
	const copied = t.copiedTexture(id, mip);
	let sourceAccess: uint32 = 0;
	let oldLayout = rest.layout;
	if (written >= 0) {
		const write = waitOnTextureWrite(t, written);
		sourceAccess = write.access;
		oldLayout = write.layout;
	} else if (copied >= 0) {
		t.sourceStages |= STAGE_TRANSFER;
		oldLayout = LAYOUT_TRANSFER_SRC;
		t.copyTextures.splice(copied, 1);
	} else {
		t.sourceStages |= rest.stages;
		if (oldLayout != layout) { sourceAccess = restingAccess(t, id, mip); }
	}
	t.targetStages |= stages;
	textureDependency(t, id, mip, rest.aspect, sourceAccess, access, oldLayout, layout);
	noteTextureWrite(t, id, mip, rest, stages, access, layout);
	for (let i: int32 = t.seenTextures.length - 1; i >= 0; i--) {
		if (t.seenTextures[i].id == id && t.seenTextures[i].mip == mip) {
			t.seenTextures.splice(i, 1);
		}
	}
}

export function readFromTexture(
	ref t: StateTracker,
	id: uint64,
	mip: int32,
	rest: TextureRest,
	stages: uint32,
	access: uint32,
	layout: int32,
): void {
	const written = t.writtenTexture(id, mip);
	const copied = t.copiedTexture(id, mip);
	let sourceAccess: uint32 = 0;
	let oldLayout = rest.layout;
	if (written >= 0) {
		const write = waitOnTextureWrite(t, written);
		sourceAccess = write.access;
		oldLayout = write.layout;
	} else if (copied >= 0) {
		oldLayout = LAYOUT_TRANSFER_SRC;
		if (oldLayout != layout) { t.sourceStages |= STAGE_TRANSFER; }
		t.copyTextures.splice(copied, 1);
	} else if (oldLayout != layout) {
		t.sourceStages |= rest.stages;
		sourceAccess = restingAccess(t, id, mip);
	}
	t.targetStages |= stages;
	textureDependency(t, id, mip, rest.aspect, sourceAccess, access, oldLayout, layout);
}

// Dawn's rule (TextureVk.cpp:957-1070 @da6952f30): a sampled level's barrier waits only in the
// shader stages that read it, and a later read in another stage extends the last one's. False when
// the open pass draws into one of the levels.
export function sampleTexture(
	ref t: StateTracker,
	id: uint64,
	firstMip: int32,
	mipCount: int32,
	rest: TextureRest,
	stages: uint32,
): boolean {
	const endMip = firstMip + mipCount;
	for (let i: int32 = t.writtenTextures.length - 1; i >= 0; i--) {
		const write = t.writtenTextures[i];
		if (write.id != id || write.mip < firstMip || write.mip >= endMip) { continue; }
		if (write.pass == t.pass && write.layout != LAYOUT_GENERAL) { return false; }
		readFromTexture(t, id, write.mip, rest, stages, ACCESS_SHADER_READ, rest.layout);
		t.seenTextures.push({ id: id, mip: write.mip, stages: stages });
	}
	for (let i: int32 = 0; i < t.seenTextures.length; i++) {
		const seen = t.seenTextures[i];
		if (seen.id != id || seen.mip < firstMip || seen.mip >= endMip) { continue; }
		if ((stages & ~seen.stages) == 0) { continue; }
		t.sourceStages |= seen.stages;
		t.targetStages |= stages;
		t.sourceAccess |= ACCESS_SHADER_READ;
		t.targetAccess |= ACCESS_SHADER_READ;
		t.seenTextures[i].stages |= stages;
	}
	return true;
}

export function holdsWrite(this t: StateTracker, id: uint64): boolean {
	for (const write of t.writtenTextures) {
		if (write.id == id) { return true; }
	}
	return false;
}

export function forgetTexture(ref t: StateTracker, id: uint64): void {
	for (let i: int32 = t.writtenTextures.length - 1; i >= 0; i--) {
		if (t.writtenTextures[i].id == id) { t.writtenTextures.splice(i, 1); }
	}
	for (let i: int32 = t.seenTextures.length - 1; i >= 0; i--) {
		if (t.seenTextures[i].id == id) { t.seenTextures.splice(i, 1); }
	}
}

export function copyFromTexture(
	ref t: StateTracker,
	id: uint64,
	mip: int32,
	rest: TextureRest,
): void {
	readFromTexture(t, id, mip, rest, STAGE_TRANSFER, ACCESS_TRANSFER_READ, LAYOUT_TRANSFER_SRC);
	t.copyTextures.push({ id: id, mip: mip, rest: rest });
}

export function copyToTexture(
	ref t: StateTracker,
	id: uint64,
	mip: int32,
	rest: TextureRest,
): void {
	writeToTexture(t, id, mip, rest, STAGE_TRANSFER, ACCESS_TRANSFER_WRITE, LAYOUT_TRANSFER_DST);
}

export function acquireTexture(ref t: StateTracker, id: uint64, rest: TextureRest): void {
	noteTextureWrite(t, id, 0, rest, rest.stages, 0, LAYOUT_UNDEFINED);
}

export function initTexture(
	ref t: StateTracker,
	id: uint64,
	rest: TextureRest,
	stages: uint32,
	access: uint32,
	layout: int32,
): void {
	t.targetStages |= stages;
	addImageBarrier(t, id, ALL_MIPS, rest.aspect, 0, access, LAYOUT_UNDEFINED, layout);
	noteTextureWrite(t, id, ALL_MIPS, rest, stages, access, layout);
}
