#include <emscripten.h>

#include "gltfOffFrame.h"

EM_JS_DEPS(voidGltfOffFrameCheck, "$stringToUTF8");

EM_JS(void, voidCheckMakeLargeGlb, (int32_t meshes, int32_t side, char *out, int32_t capacity), {
	const vertices = side * side;
	const corners = 6 * (side - 1) * (side - 1);
	const each = vertices * 32 + corners * 2;
	const binary = new ArrayBuffer(meshes * each);
	const accessors = [];
	const bufferViews = [];
	const add = (offset, length, count, componentType, type, bounds) => {
		bufferViews.push({ buffer: 0, byteOffset: offset, byteLength: length });
		accessors.push(Object.assign({ bufferView: bufferViews.length - 1, count, componentType, type }, bounds));
	};
	for (let mesh = 0; mesh < meshes; mesh++) {
		const at = mesh * each;
		const values = new Float32Array(binary, at, vertices * 8);
		for (let i = 0; i < vertices; i++) {
			const x = i % side / (side - 1);
			const y = Math.floor(i / side) / (side - 1);
			values.set([x + mesh, y, Math.sin(9 * x) * y], 3 * i);
			values.set([0, 0, 1], 3 * (vertices + i));
			values.set([x, y], 6 * vertices + 2 * i);
		}
		const indices = new Uint16Array(binary, at + vertices * 32, corners);
		let corner = 0;
		for (let i = 0; i < vertices - side; i++) {
			if (i % side === side - 1) continue;
			indices.set([i, i + 1, i + side, i + side, i + 1, i + side + 1], corner);
			corner += 6;
		}
		add(at, vertices * 12, vertices, 5126, 'VEC3', { min: [mesh, 0, -1], max: [mesh + 1, 1, 1] });
		add(at + vertices * 12, vertices * 12, vertices, 5126, 'VEC3', {});
		add(at + vertices * 24, vertices * 8, vertices, 5126, 'VEC2', {});
		add(at + vertices * 32, corners * 2, corners, 5123, 'SCALAR', {});
	}
	const numbered = Array.from({ length: meshes }, (_, mesh) => mesh);
	let text = JSON.stringify({
		asset: { version: '2.0' }, buffers: [{ byteLength: binary.byteLength }], bufferViews, accessors,
		meshes: numbered.map((mesh) => ({ primitives: [{
			indices: 4 * mesh + 3, attributes: { POSITION: 4 * mesh, NORMAL: 4 * mesh + 1, TEXCOORD_0: 4 * mesh + 2 },
		}] })),
		nodes: numbered.map((mesh) => ({ mesh })), scenes: [{ nodes: numbered }], scene: 0,
	});
	text = text.padEnd(Math.ceil(text.length / 4) * 4);
	const head = new Uint32Array([0x46546c67, 2, 28 + text.length + binary.byteLength, text.length, 0x4e4f534a]);
	const url = URL.createObjectURL(new Blob([head, text, new Uint32Array([binary.byteLength, 0x004e4942]), binary]));
	stringToUTF8(url, out, capacity);
});
const char *voidCheckLargeGlb(int32_t meshes, int32_t side) {
	static char url[256];
	voidCheckMakeLargeGlb(meshes, side, url, (int32_t)sizeof url);
	return url;
}

EM_JS(void, voidCheckMakeCutGlb, (char *out, int32_t capacity), {
	const head = new Uint32Array([0x46546c67, 2, 32, 12, 0x4e4f534a]);
	stringToUTF8(URL.createObjectURL(new Blob([head, '{"asset":{  '])), out, capacity);
});
const char *voidCheckCutGlb(void) {
	static char url[256];
	voidCheckMakeCutGlb(url, (int32_t)sizeof url);
	return url;
}

EM_JS(void, voidCheckWatchWarnings, (void), {
	const warn = console.warn;
	window.voidCheckFrameWarnings = 0;
	console.warn = (...said) => {
		if (String(said[0]).startsWith('void: glTF files are decoded on the frame')) window.voidCheckFrameWarnings++;
		warn.apply(console, said);
	};
});

EM_JS(int32_t, voidCheckFrameWarnings, (void), { return window.voidCheckFrameWarnings; });

EM_JS(int32_t, voidCheckGltfWorkers, (void), {
	return Array.from(Module.voidPools ? Module.voidPools.values() : []).reduce((sum, pool) => sum + pool.workers.length, 0);
});

EM_JS(int32_t, voidCheckStopGltfWorker, (void), {
	const workers = Array.from(Module.voidPools ? Module.voidPools.values() : []).flatMap((pool) => pool.workers);
	const worker = workers.find((one) => one.started && one.job);
	if (!worker) return 0;
	worker.thread.onerror(new ErrorEvent('error', { message: 'stopped by the check' }));
	return 1;
});

EM_JS(void, voidCheckBlockWorkers, (void), {
	window.Worker = function () { throw new Error('blocked by the check'); };
});
