#include <emscripten.h>

#include "externalImage.h"

EM_JS_DEPS(voidExternalImage, "$WebGPU,$GL");

EM_JS(int32_t, voidExternalImageLive, (int32_t id), {
	const images = Module.voidExternalImages;
	return images && images.has(id) ? 1 : 0;
});

EM_JS(int32_t, voidExternalImageWidth, (int32_t id), {
	return Module.voidExternalImages.get(id).width;
});

EM_JS(int32_t, voidExternalImageHeight, (int32_t id), {
	return Module.voidExternalImages.get(id).height;
});

EM_JS(void, voidExternalImageClose, (int32_t id), {
	const images = Module.voidExternalImages;
	const image = images.get(id);
	images.delete(id);
	image.close();
});

EM_JS(void, voidExternalImageCopyWgpu, (int32_t id, void *queue, void *texture, int32_t mipLevel, int32_t x, int32_t y, int32_t z, int32_t width, int32_t height), {
	WebGPU.getJsObject(queue).copyExternalImageToTexture(
		{ source: Module.voidExternalImages.get(id) },
		{ texture: WebGPU.getJsObject(texture), mipLevel: mipLevel, origin: { x: x, y: y, z: z }, premultipliedAlpha: false },
		{ width: width, height: height });
});

EM_JS(void, voidExternalImageCopyGl, (int32_t id, int32_t target, int32_t mipLevel, int32_t x, int32_t y, int32_t z, int32_t width, int32_t height, int32_t format, int32_t type), {
	GLctx.pixelStorei(GLctx.UNPACK_FLIP_Y_WEBGL, false);
	GLctx.pixelStorei(GLctx.UNPACK_PREMULTIPLY_ALPHA_WEBGL, false);
	GLctx.pixelStorei(GLctx.UNPACK_COLORSPACE_CONVERSION_WEBGL, GLctx.NONE);
	const image = Module.voidExternalImages.get(id);
	if (target == GLctx.TEXTURE_2D) GLctx.texSubImage2D(target, mipLevel, x, y, width, height, format, type, image);
	else GLctx.texSubImage3D(target, mipLevel, x, y, z, width, height, 1, format, type, image);
});
