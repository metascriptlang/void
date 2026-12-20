#include <emscripten.h>

#include "imageLoad.h"

EM_JS_DEPS(voidImageLoad, "$UTF8ToString");

EM_JS(int32_t, voidImageDecode, (int32_t file, int32_t offset, int32_t length, const char *mime), {
	const images = Module.voidExternalImages || (Module.voidExternalImages = new Map());
	const decodes = Module.voidImageDecodes || (Module.voidImageDecodes = new Map());
	const id = Module.voidExternalImageNext = (Module.voidExternalImageNext || 0) + 1;
	const source = Module.voidFiles.byId.get(file);
	const named = UTF8ToString(Number(mime));
	const part = () => length < 0 ? source.bytes : new Uint8Array(source.bytes, offset, length);
	decodes.set(id, 0);
	source.body
		.then(() => createImageBitmap(new Blob([part()], { type: named || source.type }), { premultiplyAlpha: 'none', colorSpaceConversion: 'none' }))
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
