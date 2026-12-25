// A view of each level of a mipped target, held while the target keeps its image and its GPU
// context, so a pass that draws one level from another makes no view a frame.
import { contextGeneration, destroyView, makeLevelView, viewAlive } from "../gpu/door";
import { RenderTarget } from "../gpu/target";
import { mipLevelCount } from "../gpu/texture";
import { ImageId, ImageViewId, NO_IMAGE } from "../gpu/handles";

export interface LevelViews {
	views: Vec<ImageViewId>;
	image: ImageId;
	generation: int32;
}

export function none(this typeof LevelViews): LevelViews {
	return { views: [], image: NO_IMAGE, generation: 0 };
}

export function follow(this levels: LevelViews, target: RenderTarget): void {
	const generation: int32 = contextGeneration();
	if (levels.image == target.image && levels.generation == generation) {
		return;
	}
	levels.drop();
	const count: int32 = mipLevelCount(target.width, target.height);
	for (let level = 0; level < count; level++) {
		levels.views.push(makeLevelView(target.image, level));
	}
	levels.image = target.image;
	levels.generation = generation;
}

export function drop(this levels: LevelViews): void {
	if (levels.generation == contextGeneration()) {
		for (const view of levels.views) {
			if (viewAlive(view)) {
				destroyView(view);
			}
		}
	}
	levels.views = [];
	levels.image = NO_IMAGE;
}
