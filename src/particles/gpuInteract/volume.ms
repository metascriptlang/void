import { volumeWords } from "../collision";
import { Texture3d } from "../../shader/std";
import { PixelFormat } from "../../gpu/doorGpu";
import { destroyImage, destroyView, makeTextureView, makeVolumeImage } from "../../gpu/door";

// A volume's texture, or its texels until the step that uploads them.
export struct GpuVolume {
	image: uint32;
	view: uint32;
	words: Vec<uint32>;
	width: int32;
	height: int32;
	depth: int32;
}

export function noGpuVolume(): GpuVolume {
	return { image: 0, view: 0, words: [], width: 0, height: 0, depth: 0 };
}

export function freed(v: GpuVolume): GpuVolume {
	if (v.view != 0) { destroyView(v.view); }
	if (v.image != 0) { destroyImage(v.image); }
	return noGpuVolume();
}

// A volume's texels until updateOf uploads them: read once, at the system's first step and after a
// context loss took the textures.
export function waitingVolume(t: Texture3d): GpuVolume {
	return { image: 0, view: 0, words: volumeWords(t), width: t.width, height: t.height, depth: t.depth };
}

export function uploaded(v: GpuVolume): GpuVolume {
	if (v.words.length == 0) { return v; }
	const image = makeVolumeImage(v.width, v.height, v.depth, PixelFormat.Rgba16f, v.words);
	return { image, view: makeTextureView(image), words: [], width: v.width, height: v.height, depth: v.depth };
}
