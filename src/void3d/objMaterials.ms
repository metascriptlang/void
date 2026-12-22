// Wavefront MTL: the material each `newmtl` names (three.js examples/jsm/loaders/MTLLoader.js:229-560
// @61de141). Colours are sRGB, as three.js reads them; Godot and Blender take them as linear.

import { srgbToLinear } from "../math/math3d";
import { ModelMaterial, PLAIN_MATERIAL } from "./modelDocument";
import { UV_AS_WRITTEN, UvPlace } from "./modelMesh";
import { Real3, real3 } from "./modelMath";
import { folderOf, lineEnds, realAt, restOfLine, skipBlanks, skipLine, wordAt, writtenPath } from "./modelText";

// `path` is beside the model.
export struct MtlMap {
	path: string;
	place: UvPlace;
	clamp: boolean;
}

export interface MtlMaterial {
	look: ModelMaterial;
	map: MtlMap | null;
	emissiveMap: MtlMap | null;
	normalMap: MtlMap | null;
	alphaMap: MtlMap | null;
	emits: boolean;
	leftOut: string[];
}

function startsReal(bytes: Readonly<Span<uint8>>, at: int32): boolean {
	let after = at;
	const value = realAt(bytes, after);
	if (after == at || !Number.isFinite(value)) { return false; }
	// "2.png" is a name.
	return lineEnds(bytes, after) || bytes[after] == 32 || bytes[after] == 9;
}

function realOr(bytes: Readonly<Span<uint8>>, ref at: int32, missing: float64): float64 {
	skipBlanks(bytes, at);
	return startsReal(bytes, at) ? realAt(bytes, at) : missing;
}

export function linearColour(red: float64, green: float64, blue: float64): Real3 {
	return real3(
		srgbToLinear(red as float32) as float64, srgbToLinear(green as float32) as float64,
		srgbToLinear(blue as float32) as float64,
	);
}

// Kd r [g b]: one value stands for all three. "spectral" and "xyz" colours are left out.
function colourAt(bytes: Readonly<Span<uint8>>, ref at: int32, material: MtlMaterial, key: string): Real3 | null {
	skipBlanks(bytes, at);
	if (!startsReal(bytes, at)) {
		material.leftOut.push(`${key} ${restOfLine(bytes, at)}`);
		return null;
	}
	const red = realAt(bytes, at);
	const green = realOr(bytes, at, red);
	return linearColour(red, green, realOr(bytes, at, red));
}

// Options, then a file name that may hold spaces.
function mapAt(bytes: Readonly<Span<uint8>>, ref at: int32, folder: string): MtlMap {
	let place = UV_AS_WRITTEN;
	let clamp: boolean = false;
	while (true) {
		skipBlanks(bytes, at);
		if (at >= (bytes.length as int32) || bytes[at] != "-".code) { break; }
		let after = at;
		const option = wordAt(bytes, after);
		if (option == "-s") {
			place.xx = realOr(bytes, after, 1.0);
			place.yy = realOr(bytes, after, 1.0);
			realOr(bytes, after, 1.0);
		} else if (option == "-o") {
			place.x = realOr(bytes, after, 0.0);
			place.y = realOr(bytes, after, 0.0);
			realOr(bytes, after, 0.0);
		} else if (option == "-clamp") {
			clamp = wordAt(bytes, after) == "on";
		} else if (option == "-blendu" || option == "-blendv" || option == "-cc" || option == "-imfchan" || option == "-type") {
			wordAt(bytes, after);
		} else if (option == "-bm" || option == "-boost" || option == "-texres") {
			realOr(bytes, after, 1.0);
		} else if (option == "-mm" || option == "-t") {
			for (let i = 0; i < 3; i++) { realOr(bytes, after, 0.0); }
		} else {
			break;
		}
		at = after;
	}
	const path = writtenPath(restOfLine(bytes, at));
	return { path: path.indexOf("://") > 0 ? path : folder + path, place: place, clamp: clamp };
}

function newMaterial(name: string): MtlMaterial {
	let look = PLAIN_MATERIAL;
	look.name = name;
	return { look: look, map: null, emissiveMap: null, normalMap: null, alphaMap: null, emits: false, leftOut: [] };
}

function setOpacity(material: MtlMaterial, opacity: float64): void {
	if (opacity >= 1.0) { return; }
	material.look.alpha = Math.max(opacity, 0.0);
	material.look.blend = true;
}

function readProperty(bytes: Readonly<Span<uint8>>, ref at: int32, material: MtlMaterial, key: string, folder: string): void {
	const name = key.toLowerCase();
	if (name == "kd") {
		material.look.colour = colourAt(bytes, at, material, key) ?? material.look.colour;
	} else if (name == "ke") {
		const emissive = colourAt(bytes, at, material, key);
		if (emissive !== null) { material.look.emissive = emissive; }
		material.emits = true;
	} else if (name == "d") {
		setOpacity(material, realOr(bytes, at, 1.0));
	} else if (name == "tr") {
		setOpacity(material, 1.0 - realOr(bytes, at, 0.0));
	} else if (name == "ns") {
		// ufbx.c:19824: the exponent's own unit is unknown, and 100 is the smoothest.
		material.look.roughness = Math.max(1.0 - Math.sqrt(Math.max(realOr(bytes, at, 0.0), 0.0)) * 0.1, 0.0);
	} else if (name == "pr") {
		material.look.roughness = realOr(bytes, at, 1.0);
	} else if (name == "pm") {
		material.look.metallic = realOr(bytes, at, 0.0);
	} else if (name == "map_kd") {
		material.map = mapAt(bytes, at, folder);
	} else if (name == "map_ke") {
		material.emissiveMap = mapAt(bytes, at, folder);
	} else if (name == "norm") {
		material.normalMap = mapAt(bytes, at, folder);
	} else if (name == "map_d") {
		material.alphaMap = mapAt(bytes, at, folder);
	} else if (name.startsWith("map_") || name == "bump" || name == "disp" || name == "decal" || name == "refl") {
		material.leftOut.push(`${key} ${mapAt(bytes, at, folder).path}`);
	}
}

// Adds what the library at `path`, beside the model, holds; a name it repeats keeps the last.
export function readMtl(bytes: Readonly<Span<uint8>>, path: string, into: Map<string, MtlMaterial>): void {
	const folder = folderOf(path);
	let current: MtlMaterial | null = null;
	let at: int32 = 0;
	if (bytes.length >= 3 && bytes[0] == 239 && bytes[1] == 187 && bytes[2] == 191) { at = 3; }
	while (at < (bytes.length as int32)) {
		const key = wordAt(bytes, at);
		if (key == "newmtl") {
			const name = restOfLine(bytes, at);
			current = newMaterial(name);
			into.set(name, current);
		} else if (current !== null && !key.startsWith("#")) {
			readProperty(bytes, at, current, key, folder);
		}
		skipLine(bytes, at);
	}
}
