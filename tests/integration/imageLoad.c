#include <emscripten.h>

#include "imageLoad.h"

EM_JS_DEPS(voidImageLoadCheck, "$UTF8ToString");

EM_JS(void, voidCheckCountFetches, (void), {
	const counts = window.voidCheckFetches = new Map();
	const fetchOnce = window.fetch;
	window.voidCheckHeld = new Map();
	window.fetch = function (url, options) {
		counts.set(String(url), (counts.get(String(url)) || 0) + 1);
		const held = window.voidCheckHeld.get(String(url));
		if (held) return held.then(() => fetchOnce.call(this, url, options));
		return fetchOnce.call(this, url, options);
	};
});

EM_JS(void, voidCheckHoldFetch, (const char *url), {
	window.voidCheckHeld.set(UTF8ToString(Number(url)), new Promise((letGo) => { window.voidCheckLetGo = letGo; }));
});

EM_JS(void, voidCheckLetFetchGo, (void), {
	window.voidCheckLetGo();
});

EM_JS(int32_t, voidCheckLoseWebGl, (void), {
	const gl = document.querySelector('canvas').getContext('webgl2');
	if (!gl) return 0;
	const lose = gl.getExtension('WEBGL_lose_context');
	lose.loseContext();
	setTimeout(() => lose.restoreContext(), 50);
	return 1;
});

EM_JS(int32_t, voidCheckFetchCount, (const char *url), {
	return window.voidCheckFetches.get(UTF8ToString(Number(url))) || 0;
});
