#include <emscripten.h>

#include "pageMemory.h"

EM_JS_DEPS(voidPageMemoryCheck, "$UTF8ToString");

EM_JS(void, voidPageWatch, (void), {
	const alive = window.voidAlive = new Map();
	window.voidGpuErrors = 0;
	window.voidSamplesStored = 0;
	const request = GPUAdapter.prototype.requestDevice;
	GPUAdapter.prototype.requestDevice = async function (descriptor) {
		const device = await request.call(this, descriptor);
		device.addEventListener('uncapturederror', (event) => {
			window.voidGpuErrors++;
			console.log('uncaptured ' + event.error.message);
		});
		return device;
	};
	const begin = GPUCommandEncoder.prototype.beginRenderPass;
	GPUCommandEncoder.prototype.beginRenderPass = function (descriptor) {
		for (const color of descriptor.colorAttachments) {
			if (color && color.resolveTarget && color.storeOp === 'store') window.voidSamplesStored++;
		}
		return begin.call(this, descriptor);
	};
	for (const [maker, made] of [['createTexture', GPUTexture], ['createBuffer', GPUBuffer], ['createQuerySet', GPUQuerySet]]) {
		const create = GPUDevice.prototype[maker];
		GPUDevice.prototype[maker] = function (descriptor) {
			const object = create.call(this, descriptor);
			alive.set(object, descriptor);
			return object;
		};
		const destroy = made.prototype.destroy;
		made.prototype.destroy = function () {
			alive.delete(this);
			destroy.call(this);
		};
	}
});

EM_JS(int32_t, voidPageAlive, (const char *label), {
	const wanted = UTF8ToString(Number(label));
	return Array.from(window.voidAlive.values()).filter((made) => made.label === wanted).length;
});

EM_JS(int32_t, voidPageAttachments, (void), {
	return Array.from(window.voidAlive.values()).filter((made) => made.format && !made.label).length;
});

#if defined(VOID_GLES3)
EM_JS(int32_t, voidPageDepths, (void), { return GLctx.getContextAttributes().depth ? 1 : 0; });
#else
EM_JS(int32_t, voidPageDepths, (void), {
	return Array.from(window.voidAlive.values()).filter((made) => made.format === 'depth32float' && !made.label).length;
});
#endif

EM_JS(int32_t, voidPageSamplesStored, (void), { return window.voidSamplesStored; });

EM_JS(int32_t, voidPageErrors, (void), { return window.voidGpuErrors; });

EM_JS(void, voidPageResize, (int32_t width, int32_t height), {
	Module.canvas.style.width = width + 'px';
	Module.canvas.style.height = height + 'px';
	window.dispatchEvent(new Event('resize'));
});
