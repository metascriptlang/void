#include <emscripten.h>

#include "pictureOffFrame.h"

EM_JS_DEPS(voidPictureOffFrameCheck, "$UTF8ToString,$stringToUTF8");

EM_JS(void, jsVoidCheckMakePictures, (const char *uastc, const char *etc1s, int32_t side), {
	const made = window.voidCheckPictures = { large: "", cut: "" };
	const read = (name) => fetch(UTF8ToString(Number(name))).then((answer) => answer.arrayBuffer());
	const urlOf = (parts) => URL.createObjectURL(new Blob(parts));
	read(etc1s).then((file) => { made.cut = urlOf([file.slice(0, file.byteLength >> 1)]); });
	read(uastc).then((file) => {
		const from = new DataView(file);
		const first = Number(from.getBigUint64(80, true));
		const blocks = new Uint8Array(file, first, Number(from.getBigUint64(88, true)));
		const head = file.slice(0, first);
		const view = new DataView(head);
		const size = side * side;
		view.setUint32(20, side, true);
		view.setUint32(24, side, true);
		view.setBigUint64(88, BigInt(size), true);
		view.setBigUint64(96, BigInt(size), true);
		const all = new Uint8Array(size);
		for (let at = 0; at < size; at += blocks.length) all.set(blocks.subarray(0, size - at), at);
		made.large = urlOf([head, all]);
	});
});
void voidCheckMakePictures(const char *uastc, const char *etc1s, int32_t side) { jsVoidCheckMakePictures(uastc, etc1s, side); }

EM_JS(void, jsVoidCheckPicture, (int32_t cut, char *out, int32_t capacity), {
	stringToUTF8(cut ? window.voidCheckPictures.cut : window.voidCheckPictures.large, out, capacity);
});
const char *voidCheckLargePicture(void) {
	static char url[256];
	jsVoidCheckPicture(0, url, (int32_t)sizeof url);
	return url;
}
const char *voidCheckCutPicture(void) {
	static char url[256];
	jsVoidCheckPicture(1, url, (int32_t)sizeof url);
	return url;
}
