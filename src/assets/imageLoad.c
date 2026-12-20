#include <emscripten.h>

#include "imageLoad.h"

EM_JS(int32_t, voidImageDecode, (int32_t file), {
	const images = Module.voidExternalImages || (Module.voidExternalImages = new Map());
	const decodes = Module.voidImageDecodes || (Module.voidImageDecodes = new Map());
	const id = Module.voidExternalImageNext = (Module.voidExternalImageNext || 0) + 1;
	const source = Module.voidFiles.byId.get(file);
	decodes.set(id, 0);
	source.body
		.then(() => createImageBitmap(new Blob([source.bytes], { type: source.type }), { premultiplyAlpha: 'none', colorSpaceConversion: 'none' }))
		.then((bitmap) => {
			if (decodes.has(id)) { images.set(id, bitmap); decodes.set(id, 1); } else { bitmap.close(); }
		}, () => { if (decodes.has(id)) decodes.set(id, 2); });
	return id;
});

EM_JS(int32_t, voidImageDecodeState, (int32_t id), {
	return Module.voidImageDecodes.get(id);
});

EM_JS(void, voidImageDrop, (int32_t id), {
	Module.voidImageDecodes.delete(id);
	const image = Module.voidExternalImages.get(id);
	if (image) { Module.voidExternalImages.delete(id); image.close(); }
});
