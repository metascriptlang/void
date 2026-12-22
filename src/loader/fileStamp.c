#include <emscripten.h>

#include "fileStamp.h"

EM_JS_DEPS(voidFileStamp, "$UTF8ToString,$stringToUTF8");

// The version of a file as its server names it, for a page built with -d:voidLiveAssets (live.ms).
EM_JS(int, jsVoidFileStamp, (const char *url, char *out, int capacity), {
	const at = UTF8ToString(Number(url));
	const whole = new URL(at, location.href);
	let stamp = "?";
	if (whole.origin === location.origin && whole.protocol.startsWith("http")) {
		const stamps = Module.voidStamps ??= new Map();
		let known = stamps.get(at);
		if (!known) stamps.set(at, known = { value: "?", asking: false });
		if (!known.asking) {
			known.asking = true;
			fetch(at, { method: 'HEAD', cache: 'no-store' }).then(
				(answer) => { known.value = answer.ok
					? [answer.headers.get('etag'), answer.headers.get('last-modified'), answer.headers.get('content-length')].join('|')
					: (answer.status === 404 ? "" : "?"); },
				() => {}).finally(() => { known.asking = false; });
		}
		stamp = known.value;
	}
	stringToUTF8(stamp, out, capacity);
	return 0;
});
const char *voidFileStamp(const char *url) {
	static char stamp[1024];
	jsVoidFileStamp(url, stamp, (int)sizeof stamp);
	return stamp;
}
