import {
	ACCESS_SHADER_READ,
	ACCESS_TRANSFER_READ,
	ACCESS_TRANSFER_WRITE,
	LAYOUT_GENERAL,
	LAYOUT_SHADER_READ_ONLY,
	LAYOUT_TRANSFER_DST,
	LAYOUT_TRANSFER_SRC,
	LAYOUT_UNDEFINED,
	STAGE_TRANSFER,
} from "./constants";

export {
	ACCESS_TRANSFER_READ,
	LAYOUT_TRANSFER_SRC,
	LAYOUT_UNDEFINED,
	STAGE_TRANSFER,
} from "./constants";

export const ALL_MIPS: int32 = -1;

export struct BufferRest {
	stages: uint32;
	access: uint32;
}

export struct TextureRest {
	stages: uint32;
	access: uint32;
	layout: int32;
	aspect: uint32;
}

export struct ImageBarrier {
	image: uint64;
	mip: int32;
	aspect: uint32;
	sourceAccess: uint32;
	targetAccess: uint32;
	oldLayout: int32;
	newLayout: int32;
}

struct BufferWrite {
	id: uint64;
	stages: uint32;
	access: uint32;
	rest: BufferRest;
}

struct TextureWrite {
	id: uint64;
	mip: int32;
	pass: int32;
	stages: uint32;
	access: uint32;
	layout: int32;
	rest: TextureRest;
}

struct TextureCopy {
	id: uint64;
	mip: int32;
	rest: TextureRest;
}

// The shader stages a level's last write was made visible to, when they are not every stage.
struct TextureSeen {
	id: uint64;
	mip: int32;
	stages: uint32;
}

export struct StateTracker {
	writtenBuffers: Vec<BufferWrite>;
	copyBuffers: Vec<uint64>;
	writtenTextures: Vec<TextureWrite>;
	settledTextures: Vec<TextureWrite>;
	seenTextures: Vec<TextureSeen>;
	pass: int32;
	copyTextures: Vec<TextureCopy>;
	images: Vec<ImageBarrier>;
	sourceStages: uint32;
	targetStages: uint32;
	sourceAccess: uint32;
	targetAccess: uint32;
}

export function newTracker(): StateTracker {
	return {
		writtenBuffers: [],
		copyBuffers: [],
		writtenTextures: [],
		settledTextures: [],
		seenTextures: [],
		pass: 0,
		copyTextures: [],
		images: [],
		sourceStages: 0,
		targetStages: 0,
		sourceAccess: 0,
		targetAccess: 0,
	};
}

function writtenBuffer(this t: StateTracker, id: uint64): int32 {
	for (let i: int32 = 0; i < t.writtenBuffers.length; i++) {
		if (t.writtenBuffers[i].id == id) { return i; }
	}
	return -1;
}

function copiedBuffer(this t: StateTracker, id: uint64): int32 {
	return t.copyBuffers.indexOf(id) as int32;
}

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

function waitOnBufferWrite(ref t: StateTracker, written: int32): void {
	t.sourceStages |= t.writtenBuffers[written].stages;
	t.sourceAccess |= t.writtenBuffers[written].access;
	t.writtenBuffers.splice(written, 1);
}

function waitOnTextureWrite(ref t: StateTracker, written: int32): TextureWrite {
	const write = t.writtenTextures[written];
	t.sourceStages |= write.stages;
	t.writtenTextures.splice(written, 1);
	return write;
}

function addImageBarrier(
	ref t: StateTracker,
	image: uint64,
	mip: int32,
	aspect: uint32,
	sourceAccess: uint32,
	targetAccess: uint32,
	oldLayout: int32,
	newLayout: int32,
): void {
	t.images.push({
		image: image,
		mip: mip,
		aspect: aspect,
		sourceAccess: sourceAccess,
		targetAccess: targetAccess,
		oldLayout: oldLayout,
		newLayout: newLayout,
	});
}

function textureDependency(
	ref t: StateTracker,
	image: uint64,
	mip: int32,
	aspect: uint32,
	sourceAccess: uint32,
	targetAccess: uint32,
	oldLayout: int32,
	newLayout: int32,
): void {
	if (oldLayout != newLayout) {
		addImageBarrier(t, image, mip, aspect, sourceAccess, targetAccess, oldLayout, newLayout);
		return;
	}
	t.sourceAccess |= sourceAccess;
	t.targetAccess |= targetAccess;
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

export function pending(this t: StateTracker): boolean {
	return (t.sourceStages | t.targetStages) != 0 || t.images.length > 0;
}

export function cleared(ref t: StateTracker): void {
	t.sourceStages = 0;
	t.targetStages = 0;
	t.sourceAccess = 0;
	t.targetAccess = 0;
	t.images.length = 0;
	t.settledTextures.length = 0;
}

export function endPassKeepingSampled(ref t: StateTracker): void {
	let kept: Vec<TextureWrite> = [];
	let settling: Vec<TextureWrite> = [];
	for (const write of t.writtenTextures) {
		if (write.rest.layout == LAYOUT_SHADER_READ_ONLY) {
			kept.push(write);
		} else {
			settling.push(write);
		}
	}
	t.writtenTextures = settling;
	endPass(t);
	t.writtenTextures = kept;
	t.pass += 1;
}

export function endPass(ref t: StateTracker): void {
	for (const write of t.writtenBuffers) {
		t.sourceStages |= write.stages;
		t.targetStages |= write.rest.stages;
		t.sourceAccess |= write.access;
		t.targetAccess |= write.rest.access;
	}
	t.writtenBuffers.length = 0;
	t.copyBuffers.length = 0;
	for (const write of t.writtenTextures) {
		t.sourceStages |= write.stages;
		t.targetStages |= write.rest.stages;
		textureDependency(
			t,
			write.id,
			write.mip,
			write.rest.aspect,
			write.access,
			write.rest.access,
			write.layout,
			write.rest.layout,
		);
		if (write.layout == write.rest.layout) { t.settledTextures.push(write); }
	}
	t.writtenTextures.length = 0;
	for (const copy of t.copyTextures) {
		if (copy.rest.layout != LAYOUT_TRANSFER_SRC) {
			t.sourceStages |= STAGE_TRANSFER;
			t.targetStages |= copy.rest.stages;
			addImageBarrier(
				t,
				copy.id,
				copy.mip,
				copy.rest.aspect,
				0,
				copy.rest.access,
				LAYOUT_TRANSFER_SRC,
				copy.rest.layout,
			);
		}
	}
	t.copyTextures.length = 0;
}
