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

export struct BufferWrite {
	id: uint64;
	stages: uint32;
	access: uint32;
	rest: BufferRest;
}

export struct TextureWrite {
	id: uint64;
	mip: int32;
	pass: int32;
	stages: uint32;
	access: uint32;
	layout: int32;
	rest: TextureRest;
}

export struct TextureCopy {
	id: uint64;
	mip: int32;
	rest: TextureRest;
}

// The shader stages a level's last write was made visible to, when they are not every stage.
export struct TextureSeen {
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

export function addImageBarrier(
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

export function textureDependency(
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
