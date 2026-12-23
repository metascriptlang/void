export function glslLegacyFunctions(): string[] {
	return [
		"texture1D", "texture2D", "texture3D", "textureCube", "texture2DLod", "texture2DProj",
		"shadow1D", "shadow2D",
	];
}

export function isTypeName(name: string): boolean {
	const bases = ["vec", "ivec", "uvec", "bvec", "dvec", "hvec", "fvec", "mat", "dmat"];
	for (const base of bases) {
		if (!name.startsWith(base)) { continue; }
		const rest = name.substring(base.length);
		const digit = (at: int32) =>
			rest.length > at && "234".includes(rest.substring(at, at + 1));
		if (rest.length == 1 && digit(0)) { return true; }
		if (rest.length == 3 && digit(0) && rest.substring(1, 2) == "x" && digit(2)) {
			return true;
		}
	}
	const shapes = [
		"1D", "2D", "3D", "Cube", "2DRect", "1DArray", "2DArray", "CubeArray", "Buffer", "2DMS",
		"2DMSArray",
	];
	for (const prefix of ["sampler", "isampler", "usampler", "image", "iimage", "uimage"]) {
		if (name.startsWith(prefix) && shapes.includes(name.substring(prefix.length))) {
			return true;
		}
	}
	return ["sampler1DShadow", "sampler2DShadow", "samplerCubeShadow", "sampler1DArrayShadow",
		"sampler2DArrayShadow", "samplerCubeArrayShadow", "sampler2DRectShadow", "sampler3DRect",
		"samplerExternalOES"].includes(name);
}
