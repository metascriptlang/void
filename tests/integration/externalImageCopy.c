#include <emscripten.h>

#include "externalImageCopy.h"

EM_JS_DEPS(voidExternalImageCopyCheck, "$UTF8ToString");

EM_JS(void, voidCheckWatchTextures, (void), {
	if (typeof GPUDevice === 'undefined') return;
	window.voidCheckTextures = new Map();
	const create = GPUDevice.prototype.createTexture;
	GPUDevice.prototype.createTexture = function (descriptor) {
		const texture = create.call(this, descriptor);
		window.voidCheckTextures.set(descriptor.label, { device: this, texture: texture });
		return texture;
	};
});

EM_JS(void, voidCheckMakeBitmap, (int32_t id), {
	const images = Module.voidExternalImages || (Module.voidExternalImages = new Map());
	const states = window.voidCheckBitmapStates || (window.voidCheckBitmapStates = new Map());
	states.set(id, 0);
	const rgba = new Uint8ClampedArray([255, 0, 0, 255, 0, 255, 0, 128, 200, 100, 50, 64, 10, 20, 30, 0]);
	createImageBitmap(new ImageData(rgba, 2, 2), { premultiplyAlpha: 'none', colorSpaceConversion: 'none' })
		.then((bitmap) => { images.set(id, bitmap); states.set(id, 1); })
		.catch((error) => { console.log('FAIL external image copy: createImageBitmap ' + error); states.set(id, 2); });
});

EM_JS(int32_t, voidCheckBitmapState, (int32_t id), {
	return window.voidCheckBitmapStates.get(id);
});

EM_JS(void, voidCheckReadWgpu, (const char *label), {
	const found = window.voidCheckTextures.get(UTF8ToString(Number(label)));
	const device = found.device;
	const buffer = device.createBuffer({ size: 512, usage: GPUBufferUsage.COPY_DST | GPUBufferUsage.MAP_READ });
	const encoder = device.createCommandEncoder();
	encoder.copyTextureToBuffer({ texture: found.texture }, { buffer: buffer, bytesPerRow: 256, rowsPerImage: 2 }, { width: 2, height: 2 });
	device.queue.submit([encoder.finish()]);
	buffer.mapAsync(GPUMapMode.READ).then(() => {
		const bytes = new Uint8Array(buffer.getMappedRange());
		const got = Array.from(bytes.slice(0, 8)).concat(Array.from(bytes.slice(256, 264)));
		const want = [255, 0, 0, 255, 0, 255, 0, 128, 200, 100, 50, 64, 10, 20, 30, 0];
		const same = got.every((value, i) => value === want[i]);
		console.log((same ? 'PASS' : 'FAIL') + ' external image copy: webgpu texels ' + got.join(','));
		window.voidDone = same ? 0 : 1;
	}, (error) => { console.log('FAIL external image copy: mapAsync ' + error); window.voidDone = 1; });
});

EM_JS(void, voidCheckExit, (int32_t code), { window.voidDone = code; });
