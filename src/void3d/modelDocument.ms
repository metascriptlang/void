// A model of another format on its way to GltfData: its reader writes the glTF document and the one
// buffer the glTF decoder reads, as Godot's FBXDocument fills the state of its GLTFDocument
// (modules/fbx/fbx_document.h @e7cfa294). What the decoder does with a document, the partition of
// skins, morphs, tangents, white textures and its checks, is then done once for every format.

import { Wrap } from "../gpu/state";
import { floatBits } from "../void2d/floatBits";
import { describe, GltfDocument, GltfImages, GltfMaterialImport, GltfRead, readDocument } from "./gltf";
import { jsonArray, jsonBool, jsonInt, jsonNumber, jsonObject, jsonString } from "std/serialize/json/builder";
import { JsonValue } from "std/serialize/json/types";
import { NO_TURN, ONE3, Real3, Real4, ZERO3 } from "./modelMath";

// An image inside the model's own file: `length` bytes from `offset`.
export struct EmbeddedImage {
	offset: int32;
	length: int32;
	mime: string;
}

// `read` with every image left to the caller: one whose uri is EMBEDDED and a number is that entry of
// `embedded`, any other uri is a path beside the model or a data: URI. `leftOut` names what the file
// holds and GltfData does not.
export struct ModelRead {
	read: GltfRead;
	embedded: Vec<EmbeddedImage>;
	leftOut: string[];
}

export const EMBEDDED = "embedded:";

export type ModelReader = Sendable<(
	bytes: Readonly<Span<uint8>>, source: string, materials: GltfMaterialImport, images: GltfImages,
) => Result<ModelRead, string>>;

// The readers a program turned on, as a decode takes them to another thread.
export struct ModelReaders {
	fbx: ModelReader | null;
}

let fbxReader: ModelReader | null = null;

export function readFbxWith(read: ModelReader): void { fbxReader = read; }

export function modelReaders(): ModelReaders { return { fbx: fbxReader }; }

const MOST_BYTES: int64 = 2147483647;
const MOST_LEFT_OUT: int32 = 64;
const COMPONENT_UNSIGNED_SHORT: int32 = 5123;
const COMPONENT_UNSIGNED_INT: int32 = 5125;
const COMPONENT_FLOAT: int32 = 5126;
// Tangents may give each corner a vertex of its own, and 65535 restarts a strip.
const MOST_SHORT_CORNERS: int32 = 65535;
const WRAP_CLAMP: int32 = 33071;
const WRAP_REPEAT: int32 = 10497;

export class Fields {
	private keys: string[] = [];
	private values: JsonValue[] = [];

	set(key: string, value: JsonValue): Fields {
		this.keys.push(key);
		this.values.push(value);
		return this;
	}

	count(): int32 { return this.keys.length as int32; }

	json(): JsonValue { return jsonObject(this.keys, this.values); }
}

export function jsonReals(values: Readonly<Span<float64>>): JsonValue {
	const items: JsonValue[] = [];
	for (const value of values) { items.push(jsonNumber(value)); }
	return jsonArray(items);
}

export function jsonInts(values: Readonly<Span<int32>>): JsonValue {
	const items: JsonValue[] = [];
	for (const value of values) { items.push(jsonInt(value as int64)); }
	return jsonArray(items);
}

// Colours are linear, 0 to 1; `emissive` may be brighter. A texture is ModelDocument.texture's, or -1.
export struct ModelMaterial {
	name: string;
	colour: Real3;
	alpha: float64;
	blend: boolean;
	doubleSided: boolean;
	texture: int32;
	normalTexture: int32;
	emissive: Real3;
	emissiveTexture: int32;
	occlusionTexture: int32;
	occlusionSet: int32;
	metallic: float64;
	roughness: float64;
}

export const PLAIN_MATERIAL: ModelMaterial = {
	name: "", colour: ONE3, alpha: 1.0, blend: false, doubleSided: false, texture: -1, normalTexture: -1,
	emissive: ZERO3, emissiveTexture: -1, occlusionTexture: -1, occlusionSet: 0, metallic: 0.0, roughness: 1.0,
};

export interface ModelNode {
	name: string;
	position: Real3;
	turn: Real4;
	scale: Real3;
	mesh: int32;
	skin: int32;
	weights: Vec<float64>;
	children: int32[];
	// The nodes of the lower levels of detail, and MSFT_screencoverage's share of the screen by level.
	levels: int32[];
	coverage: Vec<float64>;
}

export function modelNode(name: string): ModelNode {
	return { name: name, position: ZERO3, turn: NO_TURN, scale: ONE3, mesh: -1, skin: -1, weights: [], children: [], levels: [], coverage: [] };
}

interface Clip {
	name: string;
	channels: JsonValue[];
	samplers: JsonValue[];
}

function inRange(value: float64): float64 { return Math.min(Math.max(value, 0.0), 1.0); }

function textureInfo(texture: int32, set: int32 = 0): JsonValue {
	return new Fields().set("index", jsonInt(texture as int64)).set("texCoord", jsonInt(set as int64)).json();
}

export class ModelDocument {
	nodes: ModelNode[] = [];
	roots: int32[] = [];
	embedded: Vec<EmbeddedImage> = [];
	leftOut: string[] = [];
	private pbr: boolean;
	private why: string = "";
	private bytes: Vec<uint8> = [];
	private accessors: JsonValue[] = [];
	private views: JsonValue[] = [];
	private images: JsonValue[] = [];
	private imageOf: Map<string, int32> = new Map<string, int32>();
	private samplers: JsonValue[] = [];
	private textures: JsonValue[] = [];
	private textureOf: Map<string, int32> = new Map<string, int32>();
	private materials: JsonValue[] = [];
	private meshes: JsonValue[] = [];
	private skins: JsonValue[] = [];
	private clips: Clip[] = [];

	constructor(materials: GltfMaterialImport) { this.pbr = materials == GltfMaterialImport.Pbr; }

	// Keeps the first reason; read then answers with it.
	fail(why: string): void {
		if (this.why == "") { this.why = why; }
	}

	ok(): boolean { return this.why == ""; }

	leaveOut(what: string): void {
		if (this.leftOut.length < MOST_LEFT_OUT && !this.leftOut.includes(what)) { this.leftOut.push(what); }
	}

	floats(values: Readonly<Span<float32>>, shape: string, width: int32): int32 {
		const from = this.opened(values.length as int32, 4);
		if (from >= 0) {
			for (const value of values) {
				if (!Number.isFinite(value)) { this.fail("it holds a coordinate or a key that is no finite number"); }
				this.word(floatBits(value), 4);
			}
		}
		return this.accessor(from, COMPONENT_FLOAT, shape, (values.length as int32) / width);
	}

	indices(values: Readonly<Span<int32>>): int32 {
		const width: int32 = values.length <= MOST_SHORT_CORNERS ? 2 : 4;
		const from = this.opened(values.length as int32, width);
		if (from >= 0) {
			for (const value of values) { this.word(value as uint32, width); }
		}
		return this.accessor(from, width == 2 ? COMPONENT_UNSIGNED_SHORT : COMPONENT_UNSIGNED_INT, "SCALAR", values.length as int32);
	}

	// Four per vertex.
	joints(values: Readonly<Span<int32>>): int32 {
		const from = this.opened(values.length as int32, 2);
		if (from >= 0) {
			for (const value of values) { this.word(value as uint32, 2); }
		}
		return this.accessor(from, COMPONENT_UNSIGNED_SHORT, "VEC4", (values.length as int32) / 4);
	}

	// The texture that draws the image at `uri` (ModelRead says which), made once however often asked for.
	// The decoder wants one wrap for both axes and for every texture of a material.
	texture(uri: string, wrap: Wrap): int32 {
		const key = `${wrap as int32} ${uri}`;
		const known = this.textureOf.get(key);
		if (known !== null) { return known; }
		const code = jsonInt((wrap == Wrap.Clamp ? WRAP_CLAMP : WRAP_REPEAT) as int64);
		this.samplers.push(new Fields().set("wrapS", code).set("wrapT", code).json());
		const texture = this.textures.length as int32;
		this.textures.push(new Fields()
			.set("source", jsonInt(this.image(uri) as int64))
			.set("sampler", jsonInt(texture as int64)).json());
		this.textureOf.set(key, texture);
		return texture;
	}

	private image(uri: string): int32 {
		const known = this.imageOf.get(uri);
		if (known !== null) { return known; }
		const image = this.images.length as int32;
		this.images.push(new Fields().set("uri", jsonString(uri)).json());
		this.imageOf.set(uri, image);
		return image;
	}

	material(from: ModelMaterial): int32 {
		const brightest = Math.max(from.emissive.x, Math.max(from.emissive.y, from.emissive.z));
		const strength = Math.max(brightest, 1.0);
		const surface = new Fields()
			.set("baseColorFactor", jsonReals([
				inRange(from.colour.x), inRange(from.colour.y), inRange(from.colour.z), inRange(from.alpha),
			]))
			.set("metallicFactor", jsonNumber(inRange(from.metallic)))
			.set("roughnessFactor", jsonNumber(inRange(from.roughness)));
		if (from.texture >= 0) { surface.set("baseColorTexture", textureInfo(from.texture)); }
		const fields = new Fields()
			.set("name", jsonString(from.name))
			.set("pbrMetallicRoughness", surface.json())
			.set("alphaMode", jsonString(from.blend ? "BLEND" : "OPAQUE"))
			.set("doubleSided", jsonBool(from.doubleSided));
		if (from.normalTexture >= 0) { fields.set("normalTexture", textureInfo(from.normalTexture)); }
		if (this.pbr && from.occlusionTexture >= 0) {
			fields.set("occlusionTexture", textureInfo(from.occlusionTexture, from.occlusionSet));
		}
		if (brightest > 0.0) {
			fields.set("emissiveFactor", jsonReals([
				inRange(from.emissive.x / strength), inRange(from.emissive.y / strength), inRange(from.emissive.z / strength),
			]));
			if (from.emissiveTexture >= 0) { fields.set("emissiveTexture", textureInfo(from.emissiveTexture)); }
			fields.set("extensions", new Fields().set("KHR_materials_emissive_strength",
				new Fields().set("emissiveStrength", jsonNumber(strength)).json()).json());
		}
		this.materials.push(fields.json());
		return (this.materials.length as int32) - 1;
	}

	mesh(name: string, primitives: JsonValue[]): int32 {
		this.meshes.push(new Fields().set("name", jsonString(name)).set("primitives", jsonArray(primitives)).json());
		return (this.meshes.length as int32) - 1;
	}

	// `undoing` holds sixteen floats per joint, by columns.
	skin(joints: Readonly<Span<int32>>, undoing: Readonly<Span<float32>>): int32 {
		this.skins.push(new Fields()
			.set("joints", jsonInts(joints))
			.set("inverseBindMatrices", jsonInt(this.floats(undoing, "MAT4", 16) as int64)).json());
		return (this.skins.length as int32) - 1;
	}

	node(node: ModelNode): int32 {
		this.nodes.push(node);
		return (this.nodes.length as int32) - 1;
	}

	clip(name: string): int32 {
		this.clips.push({ name: name, channels: [], samplers: [] });
		return (this.clips.length as int32) - 1;
	}

	// `path` is a glTF channel's; `values` holds what it takes at each of `times`, joined by lines.
	track(clip: int32, node: int32, path: string, times: Readonly<Span<float32>>, values: Readonly<Span<float32>>): void {
		const into = this.clips[clip];
		const width: int32 = path == "rotation" ? 4 : (path == "weights" ? 1 : 3);
		const shape = width == 4 ? "VEC4" : (width == 3 ? "VEC3" : "SCALAR");
		into.samplers.push(new Fields()
			.set("input", jsonInt(this.floats(times, "SCALAR", 1) as int64))
			.set("output", jsonInt(this.floats(values, shape, width) as int64))
			.set("interpolation", jsonString("LINEAR")).json());
		into.channels.push(new Fields()
			.set("sampler", jsonInt((into.samplers.length as int64) - 1))
			.set("target", new Fields().set("node", jsonInt(node as int64)).set("path", jsonString(path)).json()).json());
	}

	// `images` is Left or LeftUnlessInline: an image beside the model is the caller's to open.
	read(source: string, materials: GltfMaterialImport, images: GltfImages): Result<ModelRead, string> {
		if (this.why != "") { return Result.err(`${source}: ${this.why}`); }
		const document: GltfDocument = {
			root: this.root(), fromGlb: false, binaryStart: 0, binaryEnd: this.bytes.length as int32,
		};
		let read = readDocument(document, this.bytes, source, materials, {
			files: null, images: images, draco: null, meshopt: null, basis: false,
		});
		if (!read.ok) { return Result.err(read.error.describe()); }
		return Result.ok({ read: move read.value, embedded: this.embedded, leftOut: this.leftOut });
	}

	// Where the next view starts, or -1 when it would not fit.
	private opened(count: int32, width: int32): int32 {
		while ((this.bytes.length as int32) % 4 != 0) { this.bytes.push(0); }
		if ((this.bytes.length as int64) + (count as int64) * width > MOST_BYTES - 4) { this.fail("it holds more than 2 GiB of vertices and keys"); }
		return this.why == "" ? this.bytes.length as int32 : -1;
	}

	private word(bits: uint32, width: int32): void {
		for (let i: int32 = 0; i < width; i++) { this.bytes.push((bits >> ((8 * i) as uint32)) as uint8); }
	}

	private accessor(from: int32, componentType: int32, shape: string, count: int32): int32 {
		if (from < 0) { return 0; }
		this.views.push(new Fields()
			.set("buffer", jsonInt(0))
			.set("byteOffset", jsonInt(from as int64))
			.set("byteLength", jsonInt((this.bytes.length as int64) - from)).json());
		this.accessors.push(new Fields()
			.set("bufferView", jsonInt((this.views.length as int64) - 1))
			.set("componentType", jsonInt(componentType as int64))
			.set("type", jsonString(shape))
			.set("count", jsonInt(count as int64)).json());
		return (this.accessors.length as int32) - 1;
	}

	private nodeJson(node: ModelNode): JsonValue {
		const fields = new Fields()
			.set("name", jsonString(node.name))
			.set("translation", jsonReals([node.position.x, node.position.y, node.position.z]))
			.set("rotation", jsonReals([node.turn.x, node.turn.y, node.turn.z, node.turn.w]))
			.set("scale", jsonReals([node.scale.x, node.scale.y, node.scale.z]))
			.set("children", jsonInts(node.children));
		if (node.mesh >= 0) { fields.set("mesh", jsonInt(node.mesh as int64)); }
		if (node.skin >= 0) { fields.set("skin", jsonInt(node.skin as int64)); }
		if (node.weights.length > 0) { fields.set("weights", jsonReals(node.weights)); }
		if (node.levels.length > 0) {
			const ids = new Fields().set("ids", jsonInts(node.levels)).json();
			fields.set("extensions", new Fields().set("MSFT_lod", ids).json());
			fields.set("extras", new Fields().set("MSFT_screencoverage", jsonReals(node.coverage)).json());
		}
		return fields.json();
	}

	private root(): JsonValue {
		const nodes: JsonValue[] = [];
		for (const node of this.nodes) { nodes.push(this.nodeJson(node)); }
		const animations: JsonValue[] = [];
		for (const clip of this.clips) {
			if (clip.channels.length == 0) { continue; }
			animations.push(new Fields()
				.set("name", jsonString(clip.name))
				.set("channels", jsonArray(clip.channels))
				.set("samplers", jsonArray(clip.samplers)).json());
		}
		return new Fields()
			.set("asset", new Fields().set("version", jsonString("2.0")).json())
			.set("buffers", jsonArray([new Fields().set("byteLength", jsonInt(this.bytes.length as int64)).json()]))
			.set("bufferViews", jsonArray(this.views))
			.set("accessors", jsonArray(this.accessors))
			.set("images", jsonArray(this.images))
			.set("samplers", jsonArray(this.samplers))
			.set("textures", jsonArray(this.textures))
			.set("materials", jsonArray(this.materials))
			.set("meshes", jsonArray(this.meshes))
			.set("skins", jsonArray(this.skins))
			.set("nodes", jsonArray(nodes))
			.set("animations", jsonArray(animations))
			.set("scenes", jsonArray([new Fields().set("nodes", jsonInts(this.roots)).json()])).json();
	}
}
