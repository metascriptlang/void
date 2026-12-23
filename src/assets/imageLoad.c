#include <emscripten.h>

#include "imageLoad.h"

EM_JS_DEPS(voidImageLoad, "$UTF8ToString");

EM_JS(int32_t, jsVoidImageDecode, (int32_t file, int32_t offset, int32_t length, const char *mime, int32_t maxWidth, int32_t maxHeight, int32_t cover), {
	const images = Module.voidExternalImages || (Module.voidExternalImages = new Map());
	const decodes = Module.voidImageDecodes || (Module.voidImageDecodes = new Map());
	const id = Module.voidExternalImageNext = (Module.voidExternalImageNext || 0) + 1;
	const source = Module.voidFiles.byId.get(file);
	const named = UTF8ToString(Number(mime));
	const blocks = Module.voidImageBlocks || (Module.voidImageBlocks = new Map());
	const part = () => length < 0 ? new Uint8Array(source.bytes) : new Uint8Array(source.bytes, offset, length);
	const identifier = [0xAB, 0x4B, 0x54, 0x58, 0x20, 0x32, 0x30, 0xBB, 0x0D, 0x0A, 0x1A, 0x0A];
	const spelled = (text) => Array.from(text, (letter) => letter.charCodeAt(0));
	const floats = [spelled('#?RADIANCE'), spelled('#?RGBE'), [0x76, 0x2F, 0x31, 0x01]];
	const startsWith = (file, bytes) => bytes.every((byte, i) => file[i] == byte);
	const keepFile = (file) => { if (decodes.has(id)) { blocks.set(id, file.slice()); decodes.set(id, 4); } };
	const levelsUnpacked = async (file) => {
		const view = new DataView(file.buffer, file.byteOffset, file.byteLength);
		const count = file.length < 80 ? 0 : Math.max(1, view.getUint32(40, true));
		const head = 80 + 24 * count;
		if (count == 0 || count > 16 || head > file.length || view.getUint32(44, true) != 3) return file.slice();
		const levels = [];
		let size = head;
		for (let i = 0; i < count; i++) {
			const from = Number(view.getBigUint64(80 + 24 * i, true));
			const packed = file.subarray(from, from + Number(view.getBigUint64(88 + 24 * i, true)));
			const stream = new Blob([packed]).stream().pipeThrough(new DecompressionStream('deflate'));
			levels.push(new Uint8Array(await new Response(stream).arrayBuffer()));
			size += levels[i].length;
		}
		const out = new Uint8Array(size);
		const index = new DataView(out.buffer);
		out.set(file.subarray(0, head));
		index.setUint32(44, 0, true);
		let at = head;
		levels.forEach((level, i) => {
			index.setBigUint64(80 + 24 * i, BigInt(at), true);
			index.setBigUint64(88 + 24 * i, BigInt(level.length), true);
			out.set(level, at);
			at += level.length;
		});
		return out;
	};
	const readBlocks = (file) => levelsUnpacked(file).catch(() => file.slice()).then((unpacked) => {
		if (!decodes.has(id)) return;
		const view = new DataView(unpacked.buffer);
		const slow = unpacked.length >= 48 && (view.getUint32(12, true) == 0 || view.getUint32(44, true) == 2);
		blocks.set(id, unpacked);
		decodes.set(id, slow ? 4 : 3);
	});
	const asStored = { premultiplyAlpha: 'none', colorSpaceConversion: 'none' };
	const within = (whole) => {
		const wide = maxWidth > 0 ? Math.min(whole.width, maxWidth) : whole.width;
		const high = maxHeight > 0 ? Math.min(whole.height, maxHeight) : whole.height;
		if (wide == whole.width && high == whole.height) return whole;
		const across = whole.width * high;
		const down = whole.height * wide;
		const covers = cover && maxWidth > 0 && maxHeight > 0;
		const size = (across >= down) != covers ? [wide, Math.floor(down / whole.width)] : [Math.floor(across / whole.height), high];
		return createImageBitmap(whole, { ...asStored, resizeWidth: Math.max(1, size[0]), resizeHeight: Math.max(1, size[1]), resizeQuality: 'high' })
			.finally(() => whole.close());
	};
	const readPicture = (file) => createImageBitmap(new Blob([file], { type: named || source.type }), asStored)
		.then(within)
		.then((bitmap) => {
			if (decodes.has(id)) { images.set(id, bitmap); decodes.set(id, 1); } else { bitmap.close(); }
		});
	decodes.set(id, 0);
	source.body
		.then(() => {
			const file = part();
			if (startsWith(file, identifier)) return readBlocks(file);
			return floats.some((bytes) => startsWith(file, bytes)) ? keepFile(file) : readPicture(file);
		})
		.catch(() => { if (decodes.has(id)) decodes.set(id, 2); });
	return id;
});
int32_t voidImageDecode(int32_t file, int32_t offset, int32_t length, const char *mime, int32_t maxWidth, int32_t maxHeight, int32_t cover) { return jsVoidImageDecode(file, offset, length, mime, maxWidth, maxHeight, cover); }

EM_JS(int32_t, jsVoidImageDecodeState, (int32_t id), {
	return Module.voidImageDecodes.get(id);
});
int32_t voidImageDecodeState(int32_t id) { return jsVoidImageDecodeState(id); }

EM_JS(int32_t, jsVoidImageBlocksSize, (int32_t id), {
	return Module.voidImageBlocks.get(id).length;
});
int32_t voidImageBlocksSize(int32_t id) { return jsVoidImageBlocksSize(id); }

EM_JS(void, jsVoidImageBlocksTake, (int32_t id, uint8_t *bytes), {
	HEAPU8.set(Module.voidImageBlocks.get(id), Number(bytes));
	Module.voidImageBlocks.delete(id);
});
void voidImageBlocksTake(int32_t id, uint8_t *bytes) { jsVoidImageBlocksTake(id, bytes); }

EM_JS(void, jsVoidImageBlocksAdd, (int32_t id, int32_t job), {
	Module.voidJobs.get(job).parts.push(Module.voidImageBlocks.get(id).buffer);
});
void voidImageBlocksAdd(int32_t id, int32_t job) { jsVoidImageBlocksAdd(id, job); }

EM_JS(void, jsVoidImageBlocksForget, (int32_t id), { Module.voidImageBlocks.delete(id); });
void voidImageBlocksForget(int32_t id) { jsVoidImageBlocksForget(id); }

EM_JS(void, jsVoidImageDrop, (int32_t id), {
	Module.voidImageDecodes.delete(id);
	Module.voidImageBlocks.delete(id);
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
