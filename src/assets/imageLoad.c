#include <emscripten.h>

#include "imageLoad.h"

EM_JS_DEPS(voidImageLoad, "$UTF8ToString");

EM_JS(int32_t, voidImageLoadStart, (const char *url, int32_t queued, int32_t inFlight), {
	let loads = Module.voidImageLoads;
	if (!loads) {
		const images = Module.voidExternalImages || (Module.voidExternalImages = new Map());
		loads = Module.voidImageLoads = {
			running: 0, inFlight: 0, waiting: [], urls: new Map(), states: new Map(), statuses: new Map(),
			aborts: new Map(),
		};
		loads.run = (id) => {
			loads.running++;
			loads.statuses.set(id, 0);
			const abort = new AbortController();
			loads.aborts.set(id, abort);
			fetch(loads.urls.get(id), { mode: 'cors', credentials: 'same-origin', signal: abort.signal })
				.then((response) => {
					if (loads.urls.has(id)) loads.statuses.set(id, response.ok ? -1 : response.status);
					if (!response.ok) throw new Error('HTTP ' + response.status);
					return response.blob();
				})
				.then((blob) => createImageBitmap(blob, { premultiplyAlpha: 'none', colorSpaceConversion: 'none' }))
				.then((bitmap) => {
					if (loads.urls.has(id)) { images.set(id, bitmap); loads.states.set(id, 1); } else { bitmap.close(); }
				}, () => { if (loads.urls.has(id)) loads.states.set(id, 2); })
				.finally(() => { loads.aborts.delete(id); loads.running--; loads.pump(); });
		};
		loads.pump = () => {
			while (loads.waiting.length && loads.running < loads.inFlight) loads.run(loads.waiting.shift());
		};
	}
	const id = Module.voidExternalImageNext = (Module.voidExternalImageNext || 0) + 1;
	loads.urls.set(id, UTF8ToString(Number(url)));
	loads.states.set(id, 0);
	if (queued) {
		loads.inFlight = inFlight;
		loads.waiting.push(id);
		loads.pump();
	} else {
		loads.run(id);
	}
	return id;
});

EM_JS(void, voidImageLoadPromote, (int32_t id), {
	const loads = Module.voidImageLoads;
	const at = loads.waiting.indexOf(id);
	if (at < 0) return;
	loads.waiting.splice(at, 1);
	loads.run(id);
});

EM_JS(int32_t, voidImageLoadState, (int32_t id), {
	return Module.voidImageLoads.states.get(id);
});

EM_JS(int32_t, voidImageLoadHttpStatus, (int32_t id), {
	return Module.voidImageLoads.statuses.get(id);
});

EM_JS(void, voidImageLoadForget, (int32_t id), {
	const loads = Module.voidImageLoads;
	const at = loads.waiting.indexOf(id);
	if (at >= 0) loads.waiting.splice(at, 1);
	const abort = loads.aborts.get(id);
	if (abort) abort.abort();
	loads.urls.delete(id);
	loads.states.delete(id);
	loads.statuses.delete(id);
	const image = Module.voidExternalImages.get(id);
	if (image) { Module.voidExternalImages.delete(id); image.close(); }
});
