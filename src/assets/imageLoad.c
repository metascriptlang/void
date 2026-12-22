#include <emscripten.h>

#include "imageLoad.h"

EM_JS_DEPS(voidImageLoad, "$UTF8ToString");

EM_JS(int32_t, jsVoidImageDecode, (int32_t file, int32_t offset, int32_t length, const char *mime), {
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
int32_t voidImageDecode(int32_t file, int32_t offset, int32_t length, const char *mime) { return jsVoidImageDecode(file, offset, length, mime); }

EM_JS(int32_t, jsVoidImageDecodeState, (int32_t id), {
	return Module.voidImageDecodes.get(id);
});
int32_t voidImageDecodeState(int32_t id) { return jsVoidImageDecodeState(id); }

EM_JS(void, jsVoidImageDrop, (int32_t id), {
	Module.voidImageDecodes.delete(id);
	const image = Module.voidExternalImages.get(id);
	if (image) { Module.voidExternalImages.delete(id); image.close(); }
});
void voidImageDrop(int32_t id) { jsVoidImageDrop(id); }

EM_JS(int32_t, jsVoidImageShrunk, (int32_t id, int32_t width, int32_t height), {
	const canvas = typeof OffscreenCanvas !== 'undefined' ? new OffscreenCanvas(width, height)
		: Object.assign(document.createElement('canvas'), { width, height });
	const context = canvas.getContext('2d');
	context.imageSmoothingQuality = 'high';
	context.drawImage(Module.voidExternalImages.get(id), 0, 0, width, height);
	canvas.close = () => {};
	const smaller = Module.voidExternalImageNext = Module.voidExternalImageNext + 1;
	Module.voidExternalImages.set(smaller, canvas);
	return smaller;
});
int32_t voidImageShrunk(int32_t id, int32_t width, int32_t height) { return jsVoidImageShrunk(id, width, height); }
