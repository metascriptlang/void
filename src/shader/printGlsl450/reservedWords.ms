import { glslFunctions, glslKeywords } from "../spelling";

export function glslReservedWords(): string[] {
	let words = glslKeywords().concat(glslFunctions());
	for (const word of ["sampler", "sampler3DRect", "subpassLoad"]) { words.push(word); }
	for (const prefix of ["h", "f"]) {
		for (let n = 2; n <= 4; n++) { words.push(prefix + "vec" + String(n)); }
	}
	for (const prefix of ["", "b", "i", "u", "d"]) {
		for (let n = 2; n <= 4; n++) { words.push(prefix + "vec" + String(n)); }
	}
	for (const prefix of ["", "d"]) {
		for (let n = 2; n <= 4; n++) {
			words.push(prefix + "mat" + String(n));
			for (let m = 2; m <= 4; m++) {
				words.push(prefix + "mat" + String(n) + "x" + String(m));
			}
		}
	}
	const shapes = [
		"1D", "2D", "3D", "Cube", "2DRect", "1DArray", "2DArray", "CubeArray", "Buffer", "2DMS",
		"2DMSArray",
	];
	for (const prefix of ["", "i", "u"]) {
		for (const opaque of ["sampler", "texture", "image"]) {
			for (const shape of shapes) { words.push(prefix + opaque + shape); }
		}
		words.push(prefix + "subpassInput");
		words.push(prefix + "subpassInputMS");
	}
	for (const shape of ["", "1D", "2D", "Cube", "2DRect", "1DArray", "2DArray", "CubeArray"]) {
		words.push("sampler" + shape + "Shadow");
	}
	return words;
}
