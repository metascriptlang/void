#include <emscripten.h>

#include "externalImage.h"

EM_JS_DEPS(voidExternalImage, "$GL");

EM_JS(int32_t, jsVoidExternalImageLive, (int32_t id), {
	const images = Module.voidExternalImages;
	return images && images.has(id) ? 1 : 0;
});
int32_t voidExternalImageLive(int32_t id) { return jsVoidExternalImageLive(id); }

EM_JS(int32_t, jsVoidExternalImageWidth, (int32_t id), {
	return Module.voidExternalImages.get(id).width;
});
int32_t voidExternalImageWidth(int32_t id) { return jsVoidExternalImageWidth(id); }

EM_JS(int32_t, jsVoidExternalImageHeight, (int32_t id), {
	return Module.voidExternalImages.get(id).height;
});
int32_t voidExternalImageHeight(int32_t id) { return jsVoidExternalImageHeight(id); }

EM_JS(void, jsVoidExternalImageClose, (int32_t id), {
	const images = Module.voidExternalImages;
	const image = images.get(id);
	images.delete(id);
	image.close();
});
void voidExternalImageClose(int32_t id) { jsVoidExternalImageClose(id); }

EM_JS(void, jsVoidExternalImageCopyGl, (int32_t id, int32_t target, int32_t mipLevel, int32_t x, int32_t y, int32_t z, int32_t width, int32_t height, int32_t format, int32_t type), {
	GLctx.pixelStorei(GLctx.UNPACK_FLIP_Y_WEBGL, false);
	GLctx.pixelStorei(GLctx.UNPACK_PREMULTIPLY_ALPHA_WEBGL, false);
	GLctx.pixelStorei(GLctx.UNPACK_COLORSPACE_CONVERSION_WEBGL, GLctx.NONE);
	const image = Module.voidExternalImages.get(id);
	if (target == GLctx.TEXTURE_2D) GLctx.texSubImage2D(target, mipLevel, x, y, width, height, format, type, image);
	else GLctx.texSubImage3D(target, mipLevel, x, y, z, width, height, 1, format, type, image);
});
void voidExternalImageCopyGl(int32_t id, int32_t target, int32_t mipLevel, int32_t x, int32_t y, int32_t z, int32_t width, int32_t height, int32_t format, int32_t type) { jsVoidExternalImageCopyGl(id, target, mipLevel, x, y, z, width, height, format, type); }
