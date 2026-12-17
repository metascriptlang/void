#include <emscripten.h>

#include "imageLoad.h"

EM_JS_DEPS(voidImageLoadCheck, "$UTF8ToString");

EM_JS(void, voidCheckCountFetches, (void), {
	const counts = window.voidCheckFetches = new Map();
	const fetchOnce = window.fetch;
	window.fetch = function (url, options) {
		counts.set(String(url), (counts.get(String(url)) || 0) + 1);
		return fetchOnce.call(this, url, options);
	};
});

EM_JS(int32_t, voidCheckFetchCount, (const char *url), {
	return window.voidCheckFetches.get(UTF8ToString(Number(url))) || 0;
});
