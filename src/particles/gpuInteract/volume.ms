import { volumeWords } from "../collision";
import { Texture3d } from "../../shader/std";
import { PixelFormat } from "../../gpu/doorGpu";
import { destroyImage, destroyView, makeTextureView, makeVolumeImage } from "../../gpu/door";
import { ImageId, ImageViewId, NO_IMAGE, NO_VIEW } from "../../gpu/handles";

// A volume's texture, or its texels until the step that uploads them.
export struct GpuVolume {
	image: ImageId;
	view: ImageViewId;
	words: Vec<uint32>;
	width: int32;
	height: int32;
	depth: int32;
}

export function noGpuVolume(): GpuVolume {
	return { image: NO_IMAGE, view: NO_VIEW, words: [], width: 0, height: 0, depth: 0 };
}

export function destroy(this ref v: GpuVolume): void {
	if (v.view != NO_VIEW) { destroyView(v.view); }
	if (v.image != NO_IMAGE) { destroyImage(v.image); }
	v = noGpuVolume();
}

// A volume's texels until updateOf uploads them: read once, at the system's first step and after a
// context loss took the textures.
export function waitingVolume(t: Borrow<Texture3d>): GpuVolume {
	return {
		image: NO_IMAGE, view: NO_VIEW, words: volumeWords(t), width: t.width, height: t.height,
		depth: t.depth,
	};
}

export function upload(this ref v: GpuVolume): void {
	if (v.words.length == 0) { return; }
	v.image = makeVolumeImage(v.width, v.height, v.depth, PixelFormat.Rgba16f, v.words);
	v.view = makeTextureView(v.image);
	v.words = [];
}
