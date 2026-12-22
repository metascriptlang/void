import { FilterMode, Wrap, RenderState, Face } from "../gpu/state";
import { linearToSrgb, vec3 } from "../math/math3d";
import {
	loadGltf,
	loadGltfDetailed,
	GltfMaterialImport,
	loadGlb,
	GltfData,
	GltfError,
	GltfMaterial,
	GltfAlphaMode,
	DEFAULT_MATERIAL,
	IDENTITY_TEXTURE_TRANSFORM,
} from "../void3d/gltf";
import {
	addGltfAssets,
	closeGltfAssets,
	GltfAssets,
	GltfMaterialSetup,
	GltfSceneError,
	gltfProgramOf,
	gltfBlockOf,
} from "../void3d/gltfScene";
import { DrawContext, reserveUniforms } from "../void3d/draw";
import { TextureMipFilter } from "../void3d/textureMip";
import {
	Program,
	MATERIAL_UNIFORM_SLOT,
	MATERIAL_UNIFORM_LENGTH,
	MATERIAL_DOUBLE_SIDED,
	MATERIAL_ALPHA_KILL,
	MATERIAL_SOLID,
	ProgramKey,
	Preset,
	EMISSIVE_LENGTH,
	MOVING_UV_MATRIX,
	MOVING_UV_OFFSET,
	drawnIn,
	declares,
	castIn,
	movingBase,
	uniformBlockLength,
	withUvTransform,
} from "../void3d/gpu3d";
import { Material, MaterialKind, Phase, UniformBlock } from "../void3d/material";
import {
	MeshData, stride, vertexCount, indexAt, indexCount, rayIntersection,
} from "../void3d/meshData";
import { Ray } from "../void3d/ray";
import { UniformError } from "../void3d/uniformPool";
import { rgbaPng, twoBlockJpeg } from "./imageBytes";
import { approx } from "./helpers";

const F32_ZERO: uint32 = 0x00000000;
const F32_QUARTER: uint32 = 0x3E800000;
const F32_HALF: uint32 = 0x3F000000;
const F32_ONE: uint32 = 0x3F800000;
const IMAGE_OFFSET: int32 = 188;
const RED: uint32 = 0xFF0000FF;
const YELLOW_HALF: uint32 = 0x8000FFFF;

function pushLe32(ref out: Vec<uint8>, bits: uint32): void {
	out.push((bits & (0xFF as uint32)) as uint8);
	out.push(((bits >> (8 as uint32)) & (0xFF as uint32)) as uint8);
	out.push(((bits >> (16 as uint32)) & (0xFF as uint32)) as uint8);
	out.push(((bits >> (24 as uint32)) & (0xFF as uint32)) as uint8);
}

function pushFloats(ref out: Vec<uint8>, bits: Readonly<Span<uint32>>): void {
	for (const b of bits) { pushLe32(out, b); }
}

// A unit quad facing +z: positions at 0, normals at 48, uvs at 96 (the texture's top row on
// the quad's top edge), colours at 128 (half grey), indices at 176, the PNG at 188 and the
// JPEG right after it, then four TANGENTs (1, 0, 0, 1).
function quadBuffer(): Vec<uint8> {
	let out: Vec<uint8> = [];
	pushFloats(out, [
		F32_ZERO, F32_ZERO, F32_ZERO, F32_ONE, F32_ZERO, F32_ZERO,
		F32_ONE, F32_ONE, F32_ZERO, F32_ZERO, F32_ONE, F32_ZERO,
	]);
	for (let i = 0; i < 4; i++) { pushFloats(out, [F32_ZERO, F32_ZERO, F32_ONE]); }
	pushFloats(out, [F32_ZERO, F32_ONE, F32_ONE, F32_ONE, F32_ONE, F32_ZERO, F32_ZERO, F32_ZERO]);
	for (let i = 0; i < 4; i++) { pushFloats(out, [F32_HALF, F32_HALF, F32_HALF]); }
	for (const index of [0, 1, 2, 0, 2, 3]) {
		out.push(index as uint8);
		out.push(0 as uint8);
	}
	for (const b of rgbaPng()) { out.push(b); }
	for (const b of twoBlockJpeg()) { out.push(b); }
	for (let i = 0; i < 4; i++) { pushFloats(out, [F32_ONE, F32_ZERO, F32_ZERO, F32_ONE]); }
	return out;
}

function tangentOffset(): int32 {
	return IMAGE_OFFSET + pngLength() + jpegLength();
}

function pngLength(): int32 {
	return rgbaPng().length as int32;
}

function jpegLength(): int32 {
	return twoBlockJpeg().length as int32;
}

const TEXTURED_MATERIAL: string =
	"{\"pbrMetallicRoughness\":{\"baseColorFactor\":[0.5,0.25,1.0,1.0],"
	+ "\"baseColorTexture\":{\"index\":0}}}";
const NEAREST_CLAMP: string =
	"{\"magFilter\":9728,\"minFilter\":9984,\"wrapS\":33071,\"wrapT\":33071}";
const PNG_IMAGE: string = "{\"bufferView\":5,\"mimeType\":\"image/png\"}";
const ALL_ATTRIBUTES: string = "\"POSITION\":0,\"NORMAL\":1,\"TEXCOORD_0\":2,\"COLOR_0\":3";

struct Parts {
	attributes: string;
	primitiveMaterial: string;
	materials: string;
	textures: string;
	samplers: string;
	images: string;
}

function texturedParts(): Parts {
	return {
		attributes: ALL_ATTRIBUTES,
		primitiveMaterial: ",\"material\":0",
		materials: TEXTURED_MATERIAL,
		textures: "{\"source\":0,\"sampler\":0}",
		samplers: NEAREST_CLAMP,
		images: PNG_IMAGE,
	};
}

function documentOf(parts: Parts, bufferExtra: string = ""): string {
	const imageEnd: int32 = IMAGE_OFFSET + pngLength();
	return "{\"asset\":{\"version\":\"2.0\"},\"scene\":0,"
		+ "\"scenes\":[{\"nodes\":[0]}],"
		+ "\"nodes\":[{\"name\":\"quad\",\"mesh\":0}],"
		+ "\"meshes\":[{\"primitives\":[{\"attributes\":{" + parts.attributes + "},"
		+ "\"indices\":4" + parts.primitiveMaterial + "}]}],"
		+ "\"materials\":[" + parts.materials + "],"
		+ "\"textures\":[" + parts.textures + "],"
		+ "\"samplers\":[" + parts.samplers + "],"
		+ "\"images\":[" + parts.images + "],"
		+ "\"accessors\":["
		+ "{\"bufferView\":0,\"componentType\":5126,\"count\":4,\"type\":\"VEC3\"},"
		+ "{\"bufferView\":1,\"componentType\":5126,\"count\":4,\"type\":\"VEC3\"},"
		+ "{\"bufferView\":2,\"componentType\":5126,\"count\":4,\"type\":\"VEC2\"},"
		+ "{\"bufferView\":3,\"componentType\":5126,\"count\":4,\"type\":\"VEC3\"},"
		+ "{\"bufferView\":4,\"componentType\":5123,\"count\":6,\"type\":\"SCALAR\"},"
		+ "{\"bufferView\":2,\"componentType\":5123,\"normalized\":false,\"count\":4,"
		+ "\"type\":\"VEC2\"},"
		+ "{\"bufferView\":7,\"componentType\":5126,\"count\":4,\"type\":\"VEC4\"}],"
		+ "\"bufferViews\":["
		+ "{\"buffer\":0,\"byteOffset\":0,\"byteLength\":48},"
		+ "{\"buffer\":0,\"byteOffset\":48,\"byteLength\":48},"
		+ "{\"buffer\":0,\"byteOffset\":96,\"byteLength\":32},"
		+ "{\"buffer\":0,\"byteOffset\":128,\"byteLength\":48},"
		+ "{\"buffer\":0,\"byteOffset\":176,\"byteLength\":12},"
		+ "{\"buffer\":0,\"byteOffset\":" + `${IMAGE_OFFSET}` + ",\"byteLength\":"
		+ `${pngLength()}` + "},"
		+ "{\"buffer\":0,\"byteOffset\":" + `${imageEnd}` + ",\"byteLength\":"
		+ `${jpegLength()}` + "},"
		+ "{\"buffer\":0,\"byteOffset\":" + `${tangentOffset()}` + ",\"byteLength\":64}],"
		+ "\"buffers\":[{\"byteLength\":" + `${tangentOffset() + 64}` + bufferExtra + "}]}";
}

function loaded(parts: Parts): Result<GltfData, GltfError> {
	return loadGltf(documentOf(parts), quadBuffer());
}

function refusedAs(parts: Parts, error: GltfError): boolean {
	const result: Result<GltfData, GltfError> = loaded(parts);
	if (result.ok) { return false; }
	return result.error == error;
}

function samplingOf(sampler: string): Result<GltfData, GltfError> {
	return loaded({ ...texturedParts(), samplers: sampler });
}

// glTF 2.0.1 section 4.4: a 12-byte header, then chunks of (length, type, data), each padded
// to four bytes, the JSON with spaces and the BIN with zeros.
function glbOf(
	json: string,
	bin: Readonly<Span<uint8>>,
	chunks: Readonly<Span<uint32>>,
): Vec<uint8> {
	let text: Vec<uint8> = [];
	for (let i = 0; i < json.byteLength(); i++) { text.push(json.byteAt(i) as uint8); }
	while ((text.length as int32) % 4 != 0) { text.push(0x20 as uint8); }
	let binary: Vec<uint8> = [];
	for (const b of bin) { binary.push(b); }
	while ((binary.length as int32) % 4 != 0) { binary.push(0 as uint8); }
	let body: Vec<uint8> = [];
	for (const kind of chunks) {
		const payload: Vec<uint8> = kind == (0x4E4F534A as uint32) ? text : binary;
		pushLe32(body, payload.length as uint32);
		pushLe32(body, kind);
		for (const b of payload) { body.push(b); }
	}
	let out: Vec<uint8> = [];
	pushLe32(out, 0x46546C67 as uint32);
	pushLe32(out, 2 as uint32);
	pushLe32(out, (12 + (body.length as int32)) as uint32);
	for (const b of body) { out.push(b); }
	return out;
}

function jsonThenBin(): Vec<uint32> {
	return [0x4E4F534A as uint32, 0x004E4942 as uint32];
}

test "a textured primitive decodes with uvs, its material and its texture, alpha kept" {
	const result: Result<GltfData, GltfError> = loaded(texturedParts());
	assert result.ok;
	if (!result.ok) { return; }
	const data: GltfData = result.value;
	assert (data.meshes.length as int32) == 1 && (data.meshMaterials.length as int32) == 1;
	assert data.meshMaterials[0] == 0;
	assert data.meshes[0].hasUvs && data.meshes[0].stride() == 12;
	assert data.meshes[0].vertexCount() == 4;
	assert data.meshes[0].vertices[6] == 0.0 && data.meshes[0].vertices[7] == 1.0;
	assert data.meshes[0].vertices[8] == linearToSrgb(0.25);
	assert data.meshes[0].vertices[9] == linearToSrgb(0.125);
	assert data.meshes[0].vertices[10] == linearToSrgb(0.5);
	assert data.meshes[0].vertices[11] == 1.0;
	assert data.meshes[0].vertices[12 + 6] == 1.0 && data.meshes[0].vertices[12 + 7] == 1.0;
	assert (data.materials.length as int32) == 1;
	assert data.materials[0].texture == 0 && !data.materials[0].doubleSided;
	assert data.materials[0].name == "";
	assert (data.textures.length as int32) == 1;
	assert data.textures[0].width == 2 && data.textures[0].height == 2;
	assert data.textures[0].pixels[0] == RED;
	assert data.textures[0].pixels[3] == YELLOW_HALF;
	assert data.textures[0].filter == FilterMode.Nearest;
	assert data.textures[0].wrap == Wrap.Clamp;
}

test "loadGlb reads the same document from a binary container" {
	const buffer: Vec<uint8> = quadBuffer();
	const glb: Vec<uint8> = glbOf(documentOf(texturedParts()), buffer, jsonThenBin());
	const result: Result<GltfData, GltfError> = loadGlb(glb);
	assert result.ok;
	if (!result.ok) { return; }
	assert result.value.meshes[0].vertices[9] == linearToSrgb(0.125);
	assert result.value.textures[0].pixels[3] == YELLOW_HALF;
	const trailing: Vec<uint32> =
		[0x4E4F534A as uint32, 0x004E4942 as uint32, 0x12345678 as uint32];
	assert loadGlb(glbOf(documentOf(texturedParts()), buffer, trailing)).ok;
}

test "a sampler maps to its filters and one wrap, a mipmap min filter to its base" {
	const absent = loaded({ ...texturedParts(), textures: "{\"source\":0}" });
	assert absent.ok;
	if (absent.ok) {
		assert absent.value.textures[0].filter == FilterMode.Linear;
		assert absent.value.textures[0].wrap == Wrap.Repeat;
	}
	const trilinear = samplingOf("{\"magFilter\":9729,\"minFilter\":9987}");
	assert trilinear.ok;
	if (trilinear.ok) {
		assert trilinear.value.textures[0].filter == FilterMode.Linear && trilinear.value.textures[0].minFilter === null;
	}
	const duck = samplingOf("{\"magFilter\":9729,\"minFilter\":9986}");
	assert duck.ok;
	if (duck.ok) {
		assert duck.value.textures[0].filter == FilterMode.Linear;
		assert duck.value.textures[0].minFilter == FilterMode.Nearest;
		assert duck.value.textures[0].mipFilter == TextureMipFilter.Linear;
	}
	const minOnly = samplingOf("{\"minFilter\":9986,\"wrapS\":33648,\"wrapT\":33648}");
	assert minOnly.ok;
	if (minOnly.ok) {
		assert minOnly.value.textures[0].filter == FilterMode.Nearest;
		assert minOnly.value.textures[0].wrap == Wrap.Mirror;
	}
	const noFilters = samplingOf("{}");
	assert noFilters.ok;
	if (noFilters.ok) { assert noFilters.value.textures[0].filter == FilterMode.Linear; }
	const twoWraps = samplingOf("{\"wrapS\":33071,\"wrapT\":10497}");
	assert twoWraps.ok;
	if (twoWraps.ok) {
		const texture = twoWraps.value.textures[0];
		assert texture.wrap == Wrap.Clamp && (texture.wrapV ?? texture.wrap) == Wrap.Repeat;
	}
	for (const sampler of [
		"{\"magFilter\":9984}",
		"{\"minFilter\":1234}",
		"{\"wrapS\":1234,\"wrapT\":1234}",
	]) {
		const refused = samplingOf(sampler);
		assert !refused.ok;
		if (!refused.ok) { assert refused.error == GltfError.UnsupportedSampler; }
	}
}

test "a sampler keeps its mipmap filter, and one that names no minFilter reads trilinear mips" {
	for (const row of [
		{ sampler: "{\"minFilter\":9728}", mips: TextureMipFilter.None },
		{ sampler: "{\"minFilter\":9729}", mips: TextureMipFilter.None },
		{ sampler: "{\"minFilter\":9984}", mips: TextureMipFilter.Nearest },
		{ sampler: "{\"minFilter\":9985}", mips: TextureMipFilter.Nearest },
		{ sampler: "{\"minFilter\":9986}", mips: TextureMipFilter.Linear },
		{ sampler: "{\"minFilter\":9987}", mips: TextureMipFilter.Linear },
		{ sampler: "{\"magFilter\":9728}", mips: TextureMipFilter.Linear },
		{ sampler: "{}", mips: TextureMipFilter.Linear },
	]) {
		const read = samplingOf(row.sampler);
		assert read.ok;
		if (read.ok) { assert read.value.textures[0].mipFilter == row.mips; }
	}
	const absent = loaded({ ...texturedParts(), textures: "{\"source\":0}" });
	assert absent.ok;
	if (absent.ok) {
		assert absent.value.textures[0].mipFilter == TextureMipFilter.Linear;
		assert !absent.value.textures[0].dataTexels;
	}
}

test "an untextured factor, the default material and double sides" {
	const plain = loaded({
		...texturedParts(),
		materials: "{\"name\":\"Lava\",\"doubleSided\":true,"
			+ "\"pbrMetallicRoughness\":{\"baseColorFactor\":[0.5,1.0,0.25,1.0]}}",
	});
	assert plain.ok;
	if (plain.ok) {
		assert !plain.value.meshes[0].hasUvs && plain.value.meshes[0].stride() == 10;
		assert plain.value.meshes[0].vertices[6] == linearToSrgb(0.25);
		assert plain.value.meshes[0].vertices[7] == linearToSrgb(0.5);
		assert plain.value.meshes[0].vertices[8] == linearToSrgb(0.125);
		assert plain.value.materials[0].doubleSided && plain.value.materials[0].texture == -1;
		assert plain.value.materials[0].name == "Lava";
		assert (plain.value.textures.length as int32) == 1;
	}
	const unnamed = loaded({ ...texturedParts(), primitiveMaterial: "" });
	assert unnamed.ok;
	if (unnamed.ok) {
		assert unnamed.value.meshMaterials[0] == DEFAULT_MATERIAL;
		assert !unnamed.value.meshes[0].hasUvs;
		assert unnamed.value.meshes[0].vertices[6] == linearToSrgb(0.5);
	}
	const blackEmissive = loaded({
		...texturedParts(),
		materials: "{\"emissiveFactor\":[0.0,0.0,0.0]}",
	});
	assert blackEmissive.ok;
}

function kindOf(material: string): Result<GltfMaterial, GltfError> {
	const read = loaded({ ...texturedParts(), materials: material });
	if (!read.ok) { return Result.err(read.error); }
	return Result.ok(read.value.materials[0]);
}

test "alphaMode is the material's kind, MASK with its cutoff" {
	const opaque = kindOf("{\"alphaMode\":\"OPAQUE\",\"alphaCutoff\":0.25}");
	assert opaque.ok && opaque.value.alphaMode == GltfAlphaMode.Opaque;
	assert opaque.ok && opaque.value.alphaKill == 0.0;
	const mask = kindOf("{\"alphaMode\":\"MASK\"}");
	assert mask.ok && mask.value.alphaMode == GltfAlphaMode.Mask && mask.value.alphaKill == 0.5;
	const cut = kindOf("{\"alphaMode\":\"MASK\",\"alphaCutoff\":0.25}");
	assert cut.ok && cut.value.alphaMode == GltfAlphaMode.Mask && cut.value.alphaKill == 0.25;
	const blend = kindOf("{\"alphaMode\":\"BLEND\",\"alphaCutoff\":0.25}");
	assert blend.ok && blend.value.alphaMode == GltfAlphaMode.Blend && blend.value.alphaKill == 0.0;
	for (const material of ["{\"alphaMode\":\"CUTOUT\"}", "{\"alphaMode\":1}",
		"{\"alphaMode\":\"MASK\",\"alphaCutoff\":\"half\"}"]) {
		assert refusedAs({ ...texturedParts(), materials: material }, GltfError.Unsupported);
	}
	const negative = "{\"alphaMode\":\"MASK\",\"alphaCutoff\":-0.5}";
	assert refusedAs({ ...texturedParts(), materials: negative }, GltfError.OutOfRange);
}

function translucentMaterial(mode: string): string {
	return "{\"alphaMode\":\"" + mode + "\",\"pbrMetallicRoughness\":"
		+ "{\"baseColorFactor\":[0.5,0.25,1.0,0.5],\"baseColorTexture\":{\"index\":0}}}";
}

test "a texture keeps its alpha under every alphaMode, and OPAQUE ignores the factor's" {
	for (const mode of ["MASK", "BLEND"]) {
		const kept = loaded({ ...texturedParts(), materials: translucentMaterial(mode) });
		assert kept.ok;
		if (!kept.ok) { continue; }
		assert kept.value.textures[0].pixels[3] == YELLOW_HALF;
		assert kept.value.textures[0].pixels[0] == RED;
		assert kept.value.meshes[0].vertices[11] == 0.5;
	}
	const ignored = loaded(texturedParts());
	assert ignored.ok;
	if (ignored.ok) {
		assert ignored.value.textures[0].pixels[3] == YELLOW_HALF;
		assert ignored.value.meshes[0].vertices[11] == 1.0;
	}
	const zero = loaded({
		...texturedParts(),
		materials: "{\"alphaMode\":\"MASK\",\"alphaCutoff\":0,"
			+ "\"pbrMetallicRoughness\":{\"baseColorTexture\":{\"index\":0}}}",
	});
	assert zero.ok;
	if (zero.ok) {
		assert zero.value.materials[0].alphaMode == GltfAlphaMode.Opaque;
		assert zero.value.materials[0].alphaKill == 0.0;
		assert zero.value.textures[0].pixels[3] == YELLOW_HALF;
	}
	const shared: Parts = {
		...texturedParts(), materials: TEXTURED_MATERIAL + "," + translucentMaterial("BLEND"),
	};
	const both = loaded(shared);
	assert both.ok;
	if (both.ok) { assert both.value.materials[0].texture == both.value.materials[1].texture; }
}

test "a material this renderer cannot draw is refused by name" {
	for (const material of [
		"{\"occlusionTexture\":{\"index\":0}}",
		"{\"pbrMetallicRoughness\":{\"baseColorTexture\":{\"index\":0,\"texCoord\":1}}}",
	]) {
		const parts: Parts = { ...texturedParts(), materials: material };
		assert refusedAs(parts, GltfError.UnsupportedMaterial);
	}
	// glTF 2.0 §3.12: a file that does not require an extension opens without it.
	const extended = loaded({
		...texturedParts(), materials: baseWith(",\"extensions\":{\"EXT_texture_webp\":{\"source\":0}}"),
	});
	assert extended.ok;
	if (extended.ok) { assert extended.value.materials[0].undrawn.join(",") == "EXT_texture_webp"; }
	const factor = "{\"pbrMetallicRoughness\":{\"baseColorFactor\":[1.5,1.0,1.0,1.0]}}";
	assert refusedAs({ ...texturedParts(), materials: factor }, GltfError.OutOfRange);
	const sides = "{\"doubleSided\":\"yes\"}";
	assert refusedAs({ ...texturedParts(), materials: sides }, GltfError.Unsupported);
}

test "images, uvs and references that cannot be read are refused by name" {
	const withoutUvs = "\"POSITION\":0,\"NORMAL\":1,\"COLOR_0\":3";
	assert refusedAs({ ...texturedParts(), attributes: withoutUvs }, GltfError.MissingTexCoord);
	const byUri = "{\"uri\":\"texture.png\"}";
	assert refusedAs({ ...texturedParts(), images: byUri }, GltfError.ImageByUri);
	const gif = "{\"bufferView\":5,\"mimeType\":\"image/gif\"}";
	assert refusedAs({ ...texturedParts(), images: gif }, GltfError.BadImage);
	const mislabelled = "{\"bufferView\":6,\"mimeType\":\"image/png\"}";
	assert refusedAs({ ...texturedParts(), images: mislabelled }, GltfError.BadImage);
	const headers = "{\"bufferView\":0,\"mimeType\":\"image/png\"}";
	assert refusedAs({ ...texturedParts(), images: headers }, GltfError.BadImage);
	const noView = "{\"bufferView\":9,\"mimeType\":\"image/png\"}";
	assert refusedAs({ ...texturedParts(), images: noView }, GltfError.BadReference);
	const noSource = "{\"sampler\":0}";
	assert refusedAs({ ...texturedParts(), textures: noSource }, GltfError.Unsupported);
	const farSource = "{\"source\":3}";
	assert refusedAs({ ...texturedParts(), textures: farSource }, GltfError.BadReference);
	const farSampler = "{\"source\":0,\"sampler\":2}";
	assert refusedAs({ ...texturedParts(), textures: farSampler }, GltfError.BadReference);
	const farTexture = "{\"pbrMetallicRoughness\":{\"baseColorTexture\":{\"index\":4}}}";
	assert refusedAs({ ...texturedParts(), materials: farTexture }, GltfError.BadReference);
	const farMaterial = ",\"material\":7";
	const unnamed: Parts = { ...texturedParts(), primitiveMaterial: farMaterial };
	assert refusedAs(unnamed, GltfError.BadReference);
}

test "a binary container that is not one is refused as NotGlb" {
	const buffer: Vec<uint8> = quadBuffer();
	const json: string = documentOf(texturedParts());
	let wrongMagic: Vec<uint8> = glbOf(json, buffer, jsonThenBin());
	wrongMagic[0] = 0x66 as uint8;
	let wrongVersion: Vec<uint8> = glbOf(json, buffer, jsonThenBin());
	wrongVersion[4] = 1 as uint8;
	let wrongLength: Vec<uint8> = glbOf(json, buffer, jsonThenBin());
	wrongLength.push(0 as uint8);
	let misaligned: Vec<uint8> = glbOf(json, buffer, jsonThenBin());
	misaligned[12] = ((misaligned[12] as int32) + 1) as uint8;
	let overrun: Vec<uint8> = glbOf(json, buffer, jsonThenBin());
	overrun[15] = 0x10 as uint8;
	const binFirst: Vec<uint32> = [0x004E4942 as uint32, 0x4E4F534A as uint32];
	const binThird: Vec<uint32> =
		[0x4E4F534A as uint32, 0x12345678 as uint32, 0x004E4942 as uint32];
	for (const bytes of [
		wrongMagic,
		wrongVersion,
		wrongLength,
		misaligned,
		overrun,
		glbOf(json, buffer, binFirst),
		glbOf(json, buffer, binThird),
	]) {
		const result: Result<GltfData, GltfError> = loadGlb(bytes);
		assert !result.ok;
		if (!result.ok) { assert result.error == GltfError.NotGlb; }
	}
	const external = loadGlb(glbOf(documentOf(texturedParts(), ",\"uri\":\"quad.bin\""), buffer,
		jsonThenBin()));
	assert !external.ok;
	if (!external.ok) { assert external.error == GltfError.Unsupported; }
	const noBin = loadGlb(glbOf(json, buffer, [0x4E4F534A as uint32]));
	assert !noBin.ok;
	if (!noBin.ok) { assert noBin.error == GltfError.OutOfRange; }
}

const PLAIN: Vec<float32> = [0.0, 0.0, 0.0, 0.0, 1.0, 1.0, 1.0, 1.0];
const GREY: Vec<float32> = [3.0, -1.0, 0.0, 0.0, 1.0, 1.0, 1.0, 1.0];

function setupOf(values: Readonly<Span<float32>>): GltfMaterialSetup {
	let block: Vec<float32> = [];
	for (const value of values) { block.push(value); }
	return { pass: RenderState.defaults(), block: block };
}

function sourceOf(
	texture: int32,
	doubleSided: boolean,
	alphaMode: GltfAlphaMode,
	alphaKill: float32,
): GltfMaterial {
	return {
		texture: texture, doubleSided: doubleSided, alphaMode: alphaMode, alphaKill: alphaKill,
		emissiveTexture: -1, emissive: vec3(0.0, 0.0, 0.0), emissiveStrength: 1.0,
		normalTexture: -1, uvTransform: IDENTITY_TEXTURE_TRANSFORM,
	};
}

function materialsOnly(materials: Readonly<Span<GltfMaterial>>): GltfData {
	let list: Vec<GltfMaterial> = [];
	for (const material of materials) { list.push(material); }
	return {
		meshes: [],
		meshMaterials: [],
		materials: list,
		textures: [],
		nodes: [],
		sceneRoots: [],
	};
}

function twoMaterials(): GltfData {
	return materialsOnly([
		sourceOf(-1, false, GltfAlphaMode.Opaque, 0.0),
		sourceOf(-1, true, GltfAlphaMode.Opaque, 0.0),
	]);
}

function kinds(): GltfData {
	return materialsOnly([
		sourceOf(-1, false, GltfAlphaMode.Mask, 0.25),
		sourceOf(-1, true, GltfAlphaMode.Blend, 0.0),
	]);
}

test "addGltfAssets refuses a setup or data it cannot use before it makes anything" {
	let context: DrawContext = DrawContext.withUniformCapacity(64);
	const short: Result<GltfAssets, GltfSceneError> =
		addGltfAssets(context, twoMaterials(), setupOf([0.0, 0.0, 0.0]));
	assert !short.ok;
	if (!short.ok) { assert short.error == GltfSceneError.BadSetup; }
	const flagged: Result<GltfAssets, GltfSceneError> =
		addGltfAssets(context, twoMaterials(), setupOf([0.0, 0.0, 1.0, 0.0, 1.0, 1.0, 1.0, 1.0]));
	assert !flagged.ok;
	if (!flagged.ok) { assert flagged.error == GltfSceneError.BadSetup; }
	const killing: Result<GltfAssets, GltfSceneError> =
		addGltfAssets(context, twoMaterials(), setupOf([0.0, 0.0, 0.0, 0.5, 1.0, 1.0, 1.0, 1.0]));
	assert !killing.ok;
	if (!killing.ok) { assert killing.error == GltfSceneError.BadSetup; }
	let texturedWithoutUvs: GltfData = materialsOnly([
		sourceOf(0, false, GltfAlphaMode.Opaque, 0.0),
	]);
	texturedWithoutUvs.meshes.push(MeshData.empty());
	texturedWithoutUvs.meshMaterials.push(0);
	const farTexture: GltfData = materialsOnly([
		sourceOf(3, false, GltfAlphaMode.Opaque, 0.0),
	]);
	let unmatched: GltfData = twoMaterials();
	unmatched.meshes.push(MeshData.empty());
	let uvsUntextured: GltfData = twoMaterials();
	uvsUntextured.meshes.push(MeshData.withUvs());
	uvsUntextured.meshMaterials.push(0);
	for (const data of [texturedWithoutUvs, farTexture, unmatched, uvsUntextured]) {
		const refused = addGltfAssets(context, data, setupOf(PLAIN));
		assert !refused.ok;
		if (!refused.ok) { assert refused.error == GltfSceneError.InvalidData; }
	}
	assert context.liveMaterials() == 0 && context.liveTextures() == 0;
}

test "a glTF material is the setup's block and culling, double sides unculled and flagged" {
	let context: DrawContext = DrawContext.withUniformCapacity(64);
	const made: Result<GltfAssets, GltfSceneError> =
		addGltfAssets(context, twoMaterials(), setupOf(GREY));
	assert made.ok;
	if (!made.ok) { return; }
	assert (made.value.materials.length as int32) == 2 && context.liveMaterials() == 2;
	const single: Material = context.materials[made.value.materials[0].index];
	const double: Material = context.materials[made.value.materials[1].index];
	const lit: ProgramKey = ProgramKey.of(Program.Lit).withShadowed();
	assert single.program == lit && double.program == lit;
	assert single.pass.culling == Face.Back && double.pass.culling == Face.None;
	assert !single.namesTexture();
	const values: Vec<float32> = context.uniforms.values;
	assert values[single.uniforms.offset] == 3.0 && values[single.uniforms.offset + 1] == -1.0;
	assert values[single.uniforms.offset + MATERIAL_DOUBLE_SIDED] == MATERIAL_SOLID;
	assert values[double.uniforms.offset + MATERIAL_DOUBLE_SIDED] == 1.0 + MATERIAL_SOLID;
	assert values[double.uniforms.offset + MATERIAL_ALPHA_KILL] == 0.0;
	const alias: GltfAssets = made.value;
	closeGltfAssets(alias);
	assert made.value.isClosed() && context.liveMaterials() == 0;
}

test "a glTF material's kind sets its phase, blend and alpha kill over the setup's pass" {
	let context: DrawContext = DrawContext.withUniformCapacity(64);
	const made: Result<GltfAssets, GltfSceneError> =
		addGltfAssets(context, kinds(), setupOf(GREY));
	assert made.ok;
	if (!made.ok) { return; }
	const cut: Material = context.materials[made.value.materials[0].index];
	const blended: Material = context.materials[made.value.materials[1].index];
	assert cut.phase == Phase.Opaque && !cut.pass.blends() && cut.pass.depthWrite;
	const lit: ProgramKey = ProgramKey.of(Program.Lit).withShadowed();
	assert cut.program == lit.withCutout() && blended.program == lit;
	assert blended.phase == Phase.Alpha && blended.pass.blends() && !blended.pass.depthWrite;
	assert blended.pass.culling == Face.None;
	const values: Vec<float32> = context.uniforms.values;
	assert values[cut.uniforms.offset + MATERIAL_ALPHA_KILL] == 0.25;
	assert values[cut.uniforms.offset + MATERIAL_DOUBLE_SIDED] >= MATERIAL_SOLID;
	assert values[blended.uniforms.offset + MATERIAL_DOUBLE_SIDED] < MATERIAL_SOLID;
	assert values[blended.uniforms.offset + MATERIAL_ALPHA_KILL] == 0.0;
	const alias: GltfAssets = made.value;
	closeGltfAssets(alias);
}

test "a full uniform pool is named and gives back the materials already made" {
	let context: DrawContext = DrawContext.withUniformCapacity(MATERIAL_UNIFORM_LENGTH);
	const full: Result<GltfAssets, GltfSceneError> =
		addGltfAssets(context, twoMaterials(), setupOf(PLAIN));
	assert !full.ok;
	if (!full.ok) { assert full.error == GltfSceneError.UniformsFull; }
	assert context.liveMaterials() == 0;
	const reserved: Result<UniformBlock, UniformError> =
		reserveUniforms(context, MATERIAL_UNIFORM_SLOT, MATERIAL_UNIFORM_LENGTH);
	assert reserved.ok;
}

const WITHOUT_UVS: string = "\"POSITION\":0,\"NORMAL\":1,\"COLOR_0\":3";
const WHITE: uint32 = 0xFFFFFFFF;

function emitting(factor: string, extra: string = "", base: string = ""): string {
	return "{\"emissiveFactor\":" + factor + extra + base + "}";
}

const TEXTURED_BASE: string =
	",\"pbrMetallicRoughness\":{\"baseColorTexture\":{\"index\":0}}";
const EMISSIVE_MAP: string = ",\"emissiveTexture\":{\"index\":0}";
const STRENGTH_THREE: string =
	",\"extensions\":{\"KHR_materials_emissive_strength\":{\"emissiveStrength\":3.0}}";

test "an emissive factor with no map takes a 1x1 white map and the textured layout" {
	const read = loaded({
		...texturedParts(), materials: emitting("[1.0,0.25,0.0]", STRENGTH_THREE, TEXTURED_BASE),
	});
	assert read.ok;
	if (!read.ok) { return; }
	const data: GltfData = read.value;
	assert (data.textures.length as int32) == 2;
	assert data.textures[1].width == 1 && data.textures[1].height == 1;
	assert data.textures[1].pixels[0] == WHITE;
	assert data.textures[1].filter == FilterMode.Nearest && data.textures[1].wrap == Wrap.Clamp;
	const material: GltfMaterial = data.materials[0];
	assert material.texture == 0 && material.emissiveTexture == 1;
	assert material.emissive.x == 1.0 && material.emissive.y == 0.25 && material.emissive.z == 0.0;
	assert material.emissiveStrength == 3.0;
	const bare = loaded({
		...texturedParts(), attributes: WITHOUT_UVS, materials: emitting("[0.0,1.0,0.0]"),
	});
	assert bare.ok;
	if (!bare.ok) { return; }
	assert bare.value.materials[0].texture == 1 && bare.value.materials[0].emissiveTexture == 1;
	assert bare.value.materials[0].emissiveStrength == 1.0;
	assert bare.value.meshes[0].hasUvs && bare.value.meshes[0].vertices[6] == 0.0;
	assert bare.value.meshes[0].vertices[7] == 0.0;
}

test "an emissive map is the glTF texture it names, read at TEXCOORD_0" {
	const read = loaded({
		...texturedParts(), materials: emitting("[1.0,1.0,1.0]", EMISSIVE_MAP + STRENGTH_THREE),
	});
	assert read.ok;
	if (!read.ok) { return; }
	const material: GltfMaterial = read.value.materials[0];
	assert material.emissiveTexture == 0 && material.texture == 1;
	assert material.emissiveStrength == 3.0;
	assert read.value.meshes[0].hasUvs && read.value.meshes[0].vertices[7] == 1.0;
	assert read.value.textures[0].pixels[3] == YELLOW_HALF;
	const uvless = loaded({
		...texturedParts(), attributes: WITHOUT_UVS,
		materials: emitting("[1.0,1.0,1.0]", EMISSIVE_MAP),
	});
	assert !uvless.ok;
	if (!uvless.ok) { assert uvless.error == GltfError.MissingTexCoord; }
}

test "a material that emits nothing keeps no emissive map and stays untextured" {
	for (const material of [
		"{\"emissiveFactor\":[0.0,0.0,0.0]" + EMISSIVE_MAP + "}",
		"{\"emissiveTexture\":{\"index\":0}}",
		emitting("[1.0,1.0,1.0]", EMISSIVE_MAP + ",\"extensions\":"
			+ "{\"KHR_materials_emissive_strength\":{\"emissiveStrength\":0.0}}"),
	]) {
		const read = loaded({ ...texturedParts(), materials: material });
		assert read.ok;
		if (!read.ok) { continue; }
		assert read.value.materials[0].emissiveTexture == -1;
		assert read.value.materials[0].texture == -1;
		assert !read.value.meshes[0].hasUvs && (read.value.textures.length as int32) == 1;
	}
}

test "an emissive material the file spells wrongly is refused by name" {
	const parts: Parts = texturedParts();
	assert refusedAs({ ...parts, materials: emitting("[2.0,0.0,0.0]") }, GltfError.OutOfRange);
	assert refusedAs({ ...parts, materials: emitting("[1.0,0.0]") }, GltfError.Unsupported);
	assert refusedAs({ ...parts, materials: emitting("[1.0,0.0,0.0]", ",\"emissiveTexture\":"
		+ "{\"index\":0,\"texCoord\":1}") }, GltfError.UnsupportedMaterial);
	assert refusedAs({ ...parts, materials: emitting("[1.0,0.0,0.0]", ",\"emissiveTexture\":"
		+ "{\"index\":4}") }, GltfError.BadReference);
	const negative = ",\"extensions\":"
		+ "{\"KHR_materials_emissive_strength\":{\"emissiveStrength\":-1.0}}";
	assert refusedAs({ ...parts, materials: emitting("[1.0,0.0,0.0]", negative) },
		GltfError.OutOfRange);
}

function emittingData(material: string): GltfData {
	const read = loaded({ ...texturedParts(), materials: material });
	if (!read.ok) { unreachable; }
	return read.value;
}

test "an emitting material is M37's emissive key, with its block floats after the setup's" {
	const data: GltfData = emittingData(
		emitting("[1.0,0.25,0.0]", STRENGTH_THREE, TEXTURED_BASE),
	);
	const key: ProgramKey = gltfProgramOf(data.materials[0]);
	assert key == ProgramKey.of(Program.LitTextured).withShadowed().withEmissive();
	const block: Vec<float32> = gltfBlockOf(setupOf(GREY), data.materials[0], key);
	assert (block.length as int32) == MATERIAL_UNIFORM_LENGTH + EMISSIVE_LENGTH;
	assert block[0] == 3.0 && block[1] == -1.0 && block[3] == 0.0;
	assert block[MATERIAL_DOUBLE_SIDED] == MATERIAL_SOLID;
	assert block[8] == linearToSrgb(1.0) && block[9] == linearToSrgb(0.25);
	assert block[10] == 0.0 && block[11] == 3.0;
	assert drawnIn(key, Preset.PixelArt, true).ok && drawnIn(key, Preset.Core, false).ok;
	const plain: GltfData = emittingData("{}");
	assert gltfProgramOf(plain.materials[0]) == ProgramKey.of(Program.Lit).withShadowed();
	assert (gltfBlockOf(setupOf(GREY), plain.materials[0],
		gltfProgramOf(plain.materials[0])).length as int32) == MATERIAL_UNIFORM_LENGTH;
}

test "an emissive material under BLEND has a program, under MASK it is refused before any upload" {
	const blended: GltfData = emittingData(
		emitting("[1.0,1.0,1.0]", ",\"alphaMode\":\"BLEND\"", TEXTURED_BASE),
	);
	assert declares(gltfProgramOf(blended.materials[0]));
	let context: DrawContext = DrawContext.withUniformCapacity(64);
	const cut: GltfData = emittingData(
		emitting("[1.0,1.0,1.0]", ",\"alphaMode\":\"MASK\"", TEXTURED_BASE),
	);
	const refused: Result<GltfAssets, GltfSceneError> =
		addGltfAssets(context, cut, setupOf(GREY));
	assert !refused.ok;
	if (!refused.ok) { assert refused.error == GltfSceneError.UndeclaredProgram; }
	assert context.liveMaterials() == 0 && context.liveTextures() == 0;
}

const NORMAL_MAP: string = "\"normalTexture\":{\"index\":0}";
const NORMAL_BASE: string = "{" + NORMAL_MAP + TEXTURED_BASE + "}";
const WITH_TANGENTS: string = ALL_ATTRIBUTES + ",\"TANGENT\":6";

function mappedAttributeBuffer(sparse: boolean): Vec<uint8> {
	let out = quadBuffer();
	if (sparse) {
		for (let i = 0; i < 4; i++) { out.push(i as uint8); }
	} else {
		const source = quadBuffer();
		for (let i = 0; i < 4; i++) {
			for (let j = 0; j < 8; j++) { out.push(source[96 + i * 8 + j]); }
			for (let j = 0; j < 16; j++) { out.push(source[tangentOffset() + i * 16 + j]); }
		}
	}
	return out;
}

function mappedAttributeDocument(sparse: boolean): string {
	const end = tangentOffset() + 64;
	const extra = sparse ? 4 : 96;
	const view = `{"buffer":0,"byteOffset":${end},"byteLength":${extra}` +
		(sparse ? "}" : `,"byteStride":24}`);
	const uv = sparse
		? `{"componentType":5126,"count":4,"type":"VEC2","sparse":{"count":4,` +
			`"indices":{"bufferView":8,"componentType":5121},"values":{"bufferView":2}}}`
		: `{"bufferView":8,"componentType":5126,"count":4,"type":"VEC2"}`;
	const tangent = sparse
		? `{"componentType":5126,"count":4,"type":"VEC4","sparse":{"count":4,` +
			`"indices":{"bufferView":8,"componentType":5121},"values":{"bufferView":7}}}`
		: `{"bufferView":8,"byteOffset":8,"componentType":5126,"count":4,"type":"VEC4"}`;
	return documentOf({ ...texturedParts(), attributes: WITH_TANGENTS, materials: NORMAL_BASE })
		.replace(`{"bufferView":2,"componentType":5126,"count":4,"type":"VEC2"}`, uv)
		.replace(`{"bufferView":7,"componentType":5126,"count":4,"type":"VEC4"}`, tangent)
		.replace(`"byteLength":64}]`, `"byteLength":64},${view}]`)
		.replace(`"buffers":[{"byteLength":${end}}]`,
			`"buffers":[{"byteLength":${end + extra}}]`);
}

test "nonindexed normal-mapped triangles preserve Mikk corners and supplied tangents" {
	for (const supplied of [false, true]) {
		const json = documentOf({ ...texturedParts(), materials: NORMAL_BASE,
			attributes: supplied ? WITH_TANGENTS : ALL_ATTRIBUTES })
			.replaceAll(`"count":4`, `"count":3`)
			.replace(`"count":6,"type":"SCALAR"`, `"count":3,"type":"SCALAR"`);
		const indexed = loadGltf(json, quadBuffer());
		const unindexed = loadGltf(json.replace(`"indices":4,`, ""), quadBuffer());
		assert indexed.ok && unindexed.ok;
		if (!indexed.ok || !unindexed.ok) { continue; }
		const expected = indexed.value.meshes[0];
		const mesh = unindexed.value.meshes[0];
		assert mesh.hasUvs && mesh.hasTangents && mesh.vertexCount() == 3;
		assert expected.indexCount() == 3 && mesh.indexCount() == 0;
		assert mesh.vertices.length == expected.vertices.length;
		for (let i = 0; i < mesh.vertices.length; i++) {
			assert mesh.vertices[i] == expected.vertices[i];
		}
		assert unindexed.value.materials[0] == indexed.value.materials[0];
		assert gltfProgramOf(unindexed.value.materials[0]).normalMap;
	}
}

test "glTF strips preserve materials Mikk tangents and picked UVs against triangle lists" {
	const corners: Vec<uint32> = [0, 1, 2, 2, 1, 3];
	for (const supplied of [false, true]) {
		const document = documentOf({ ...texturedParts(), materials: NORMAL_BASE,
			attributes: supplied ? WITH_TANGENTS : ALL_ATTRIBUTES });
		let listBytes = quadBuffer();
		for (let i = 0; i < corners.length; i++) {
			listBytes[176 + i * 2] = corners[i] as uint8;
		}
		const control = loadGltf(document, listBytes);
		assert control.ok;
		if (!control.ok) { continue; }
		let stripBytes = quadBuffer();
		for (let i = 0; i < 4; i++) { stripBytes[176 + i * 2] = i as uint8; }
		const stripDocument = document.replace(`"attributes":`, `"mode":5,"attributes":`)
			.replace(`"count":6,"type":"SCALAR"`, `"count":4,"type":"SCALAR"`);
		for (const indexed of [false, true]) {
			const json = indexed ? stripDocument : stripDocument.replace(`"indices":4,`, "");
			const loaded = loadGltf(json, stripBytes);
			assert loaded.ok;
			if (!loaded.ok) { continue; }
			const expected = control.value.meshes[0];
			const mesh = loaded.value.meshes[0];
			assert mesh.hasUvs && mesh.hasTangents && mesh.indexCount() == 6;
			assert mesh.vertices.length == expected.vertices.length;
			for (let i = 0; i < mesh.vertices.length; i++) {
				assert mesh.vertices[i] == expected.vertices[i];
			}
			for (let i = 0; i < 6; i++) { assert mesh.indexAt(i) == expected.indexAt(i); }
			assert loaded.value.materials[0] == control.value.materials[0];
			assert gltfProgramOf(loaded.value.materials[0]).normalMap;
			const ray: Ray = { origin: vec3(0.25, 0.875, 1), direction: vec3(0, 0, -1) };
			const hit = mesh.rayIntersection(ray, Face.None);
			const reference = expected.rayIntersection(ray, Face.None);
			assert hit.distance == 1 && hit.uv !== null && reference.uv !== null;
			if (hit.uv !== null && reference.uv !== null) {
				assert hit.uv.u == reference.uv.u && hit.uv.v == reference.uv.v;
			}
		}
	}
}

test "glTF fans preserve materials Mikk tangents and picked UVs against triangle lists" {
	const corners: Vec<uint32> = [1, 2, 0, 2, 3, 0];
	for (const supplied of [false, true]) {
		const document = documentOf({ ...texturedParts(), materials: NORMAL_BASE,
			attributes: supplied ? WITH_TANGENTS : ALL_ATTRIBUTES });
		let listBytes = quadBuffer();
		for (let i = 0; i < corners.length; i++) {
			listBytes[176 + i * 2] = corners[i] as uint8;
		}
		const control = loadGltf(document, listBytes);
		assert control.ok;
		if (!control.ok) { continue; }
		let fanBytes = quadBuffer();
		for (let i = 0; i < 4; i++) { fanBytes[176 + i * 2] = i as uint8; }
		const fanDocument = document.replace(`"attributes":`, `"mode":6,"attributes":`)
			.replace(`"count":6,"type":"SCALAR"`, `"count":4,"type":"SCALAR"`);
		for (const indexed of [false, true]) {
			const json = indexed ? fanDocument : fanDocument.replace(`"indices":4,`, "");
			const loaded = loadGltf(json, fanBytes);
			assert loaded.ok;
			if (!loaded.ok) { continue; }
			const expected = control.value.meshes[0];
			const mesh = loaded.value.meshes[0];
			assert mesh.hasUvs && mesh.hasTangents && mesh.indexCount() == 6;
			assert mesh.vertices.length == expected.vertices.length;
			for (let i = 0; i < mesh.vertices.length; i++) {
				assert mesh.vertices[i] == expected.vertices[i];
			}
			for (let i = 0; i < 6; i++) { assert mesh.indexAt(i) == expected.indexAt(i); }
			assert loaded.value.materials[0] == control.value.materials[0];
			assert gltfProgramOf(loaded.value.materials[0]).normalMap;
			const ray: Ray = { origin: vec3(0.25, 0.875, 1), direction: vec3(0, 0, -1) };
			const hit = mesh.rayIntersection(ray, Face.None);
			const reference = expected.rayIntersection(ray, Face.None);
			assert hit.distance == 1 && hit.uv !== null && reference.uv !== null;
			if (hit.uv !== null && reference.uv !== null) {
				assert hit.uv.u == reference.uv.u && hit.uv.v == reference.uv.v;
			}
		}
	}
}

test "glTF interleaved and sparse UVs preserve supplied and Mikk-generated tangent meshes" {
	for (const supplied of [false, true]) {
		const dense = loaded({ ...texturedParts(),
			attributes: supplied ? WITH_TANGENTS : ALL_ATTRIBUTES, materials: NORMAL_BASE });
		assert dense.ok;
		if (!dense.ok) { continue; }
		for (const sparse of [false, true]) {
			const document = mappedAttributeDocument(sparse);
			const json = supplied ? document : document.replace(`,"TANGENT":6`, "");
			const read = loadGltf(json, mappedAttributeBuffer(sparse));
			assert read.ok;
			if (!read.ok) { continue; }
			const actual = read.value.meshes[0];
			const expected = dense.value.meshes[0];
			assert actual.hasUvs && actual.hasTangents && actual.stride() == expected.stride();
			assert actual.vertices.length == expected.vertices.length;
			assert actual.indexCount() == expected.indexCount();
			for (let i = 0; i < actual.vertices.length; i++) {
				assert actual.vertices[i] == expected.vertices[i];
			}
			for (let i = 0; i < actual.indexCount(); i++) {
				assert actual.indexAt(i) == expected.indexAt(i);
			}
			assert read.value.materials[0].normalTexture == dense.value.materials[0].normalTexture;
		}
	}
}

function normalizedUvBuffer(wide: boolean, layout: string): Vec<uint8> {
	let bytes = quadBuffer();
	const size = wide ? 2 : 1;
	const stride = layout == "sparse" ? size * 2 : (layout == "strided" ? 8 : 4);
	const values: Vec<int32> = [0, 1, 1, 1, 1, 0, 0, 0];
	for (let i = 0; i < 8; i++) {
		const offset = 96 + (i / 2) * stride + (i % 2) * size;
		for (let j = 0; j < size; j++) {
			bytes[offset + j] = (values[i] * 255) as uint8;
		}
	}
	if (layout == "sparse") {
		for (let i = 0; i < 4; i++) { bytes.push(i as uint8); }
	}
	return bytes;
}

function normalizedUvDocument(wide: boolean, layout: string): string {
	const component = wide ? 5123 : 5121;
	const end = tangentOffset() + 64;
	const source = layout == "sparse"
		? `"sparse":{"count":4,"indices":{"bufferView":8,"componentType":5121},` +
			`"values":{"bufferView":2}},`
		: `"bufferView":2,`;
	let json = documentOf({ ...texturedParts(), attributes: WITH_TANGENTS, materials: NORMAL_BASE })
		.replace(`{"bufferView":2,"componentType":5126,"count":4,"type":"VEC2"}`,
			`{${source}"componentType":${component},"normalized":true,"count":4,"type":"VEC2"}`);
	if (layout == "sparse") {
		json = json.replace(`"byteLength":64}]`,
			`"byteLength":64},{"buffer":0,"byteOffset":${end},"byteLength":4}]`)
			.replace(`"buffers":[{"byteLength":${end}}]`,
				`"buffers":[{"byteLength":${end + 4}}]`);
	} else if (!wide || layout == "strided") {
		const stride = layout == "strided" ? 8 : 4;
		json = json.replace(`"byteOffset":96,"byteLength":32`,
			`"byteOffset":96,"byteLength":32,"byteStride":${stride}`);
	}
	return json;
}

test "normalized byte and short UVs preserve dense strided and sparse tangent meshes" {
	for (const supplied of [false, true]) {
		const dense = loaded({ ...texturedParts(),
			attributes: supplied ? WITH_TANGENTS : ALL_ATTRIBUTES, materials: NORMAL_BASE });
		assert dense.ok;
		if (!dense.ok) { continue; }
		for (const wide of [false, true]) {
			for (const layout of ["dense", "strided", "sparse"]) {
				const document = normalizedUvDocument(wide, layout);
				const json = supplied ? document : document.replace(`,"TANGENT":6`, "");
				const read = loadGltf(json, normalizedUvBuffer(wide, layout));
				assert read.ok;
				if (!read.ok) { continue; }
				const actual = read.value.meshes[0];
				const expected = dense.value.meshes[0];
				assert actual.vertices.length == expected.vertices.length;
				for (let i = 0; i < actual.vertices.length; i++) {
					assert actual.vertices[i] == expected.vertices[i];
				}
				assert actual.indexCount() == expected.indexCount();
				for (let i = 0; i < actual.indexCount(); i++) {
					assert actual.indexAt(i) == expected.indexAt(i);
				}
				assert read.value.materials[0] == dense.value.materials[0];
			}
		}
	}
}

test "integer UVs divide by their component maximum when normalized and stay whole when not" {
	for (const wide of [false, true]) {
		const json = normalizedUvDocument(wide, "dense");
		let bytes = normalizedUvBuffer(wide, "dense");
		bytes[96] = 85 as uint8;
		if (wide) { bytes[97] = 85 as uint8; }
		const read = loadGltf(json, bytes);
		assert read.ok;
		if (read.ok) { assert approx(read.value.meshes[0].vertices[6], 1.0 / 3.0); }
		const component = wide ? 5123 : 5121;
		// These load whether or not the file names KHR_mesh_quantization, as in three.js and Bevy.
		const whole: { kind: string; value: float32 }[] = [
			{ kind: `"componentType":${component},"normalized":false`, value: wide ? 21845.0 : 85.0 },
			{ kind: `"componentType":5122,"normalized":true`, value: ((wide ? 21845.0 : -171.0) / 32767.0) as float32 },
		];
		const signedByte = `"componentType":5120,"normalized":true`;
		if (!wide) { whole.push({ kind: signedByte, value: 85.0 / 127.0 }); }
		for (const one of whole) {
			const quantized = loadGltf(json.replace(`"componentType":${component},"normalized":true`, one.kind), bytes);
			assert quantized.ok, one.kind;
			if (quantized.ok) { assert approx(quantized.value.meshes[0].vertices[6], one.value), one.kind; }
		}
		if (wide) {
			const rowsOfTwoBytes = loadGltf(json.replace(`"componentType":5123,"normalized":true`, signedByte), bytes);
			assert !rowsOfTwoBytes.ok;
		}
		for (const invalid of [
			json.replace(`"componentType":${component},"normalized":true`,
				`"componentType":5125,"normalized":true`),
			json.replace(`"componentType":${component},"normalized":true`,
				`"componentType":5126,"normalized":true`),
			json.replace(`"count":4,"type":"VEC2"`, `"count":4,"type":"VEC3"`),
		]) {
			const bad = loadGltf(invalid, bytes);
			assert !bad.ok;
			if (!bad.ok) { assert bad.error == GltfError.Unsupported; }
		}
		const short = loadGltf(json.replace(`"count":4,"type":"VEC2"`,
			`"count":3,"type":"VEC2"`), bytes);
		assert !short.ok;
		if (!short.ok) { assert short.error == GltfError.CountMismatch; }
	}
}

test "glTF non-dense tangent attributes retain their sign and encoding validation" {
	const json = mappedAttributeDocument(false);
	let bytes = mappedAttributeBuffer(false);
	const sign = tangentOffset() + 64 + 20;
	for (let i = 0; i < 4; i++) { bytes[sign + i] = 0 as uint8; }
	const badSign = loadGltf(json, bytes);
	assert !badSign.ok;
	if (!badSign.ok) { assert badSign.error == GltfError.Unsupported; }
	const integer = json.replace(`"byteOffset":8,"componentType":5126`,
		`"byteOffset":8,"componentType":5123`);
	const badEncoding = loadGltf(integer, mappedAttributeBuffer(false));
	assert !badEncoding.ok;
	if (!badEncoding.ok) { assert badEncoding.error == GltfError.Unsupported; }
	const short = json.replace(`"byteOffset":8,"componentType":5126,"count":4`,
		`"byteOffset":8,"componentType":5126,"count":3`);
	const badCount = loadGltf(short, mappedAttributeBuffer(false));
	assert !badCount.ok;
	if (!badCount.ok) { assert badCount.error == GltfError.CountMismatch; }
}

test "a normal map takes the file's TANGENT as it comes, with its sign" {
	const read = loaded({ ...texturedParts(), attributes: WITH_TANGENTS, materials: NORMAL_BASE });
	assert read.ok;
	if (!read.ok) { return; }
	const mesh: MeshData = read.value.meshes[0];
	assert mesh.hasUvs && mesh.hasTangents && mesh.stride() == 16 && mesh.vertexCount() == 4;
	assert mesh.vertices[12] == 1.0 && mesh.vertices[13] == 0.0 && mesh.vertices[15] == 1.0;
	assert mesh.vertices[16 + 12] == 1.0 && mesh.vertices[16 + 6] == 1.0;
	assert read.value.materials[0].normalTexture == 0 && read.value.materials[0].texture == 0;
	let flipped: Vec<uint8> = quadBuffer();
	const sign: int32 = tangentOffset() + 16 * 2 + 12;
	flipped[sign + 3] = 0xBF as uint8;
	const mirrored = loadGltf(
		documentOf({ ...texturedParts(), attributes: WITH_TANGENTS, materials: NORMAL_BASE }),
		flipped,
	);
	assert mirrored.ok;
	if (mirrored.ok) {
		assert mirrored.value.meshes[0].vertices[32 + 15] == -1.0;
		assert mirrored.value.meshes[0].vertices[15] == 1.0;
	}
}

test "a normal map without TANGENT gets the tangents addTangents derives from the uvs" {
	const read = loaded({ ...texturedParts(), materials: NORMAL_BASE });
	assert read.ok;
	if (!read.ok) { return; }
	const mesh: MeshData = read.value.meshes[0];
	assert mesh.hasTangents && mesh.stride() == 16;
	for (let i = 0; i < 4; i++) {
		assert approx(mesh.vertices[i * 16 + 12], 1.0) && approx(mesh.vertices[i * 16 + 13], 0.0);
		assert approx(mesh.vertices[i * 16 + 14], 0.0) && approx(mesh.vertices[i * 16 + 15], 1.0);
	}
}

test "a TANGENT with no normal map is left out, and a normal map alone takes the white base" {
	const ignored = loaded({ ...texturedParts(), attributes: WITH_TANGENTS });
	assert ignored.ok;
	if (ignored.ok) { assert !ignored.value.meshes[0].hasTangents; }
	const bare = loaded({
		...texturedParts(), materials: "{" + NORMAL_MAP + "}",
	});
	assert bare.ok;
	if (!bare.ok) { return; }
	const material: GltfMaterial = bare.value.materials[0];
	assert material.normalTexture == 0 && material.texture == 1 && material.emissiveTexture == -1;
	assert bare.value.textures[1].pixels[0] == WHITE;
	assert bare.value.textures[1].filter == FilterMode.Nearest;
	assert bare.value.textures[1].wrap == Wrap.Clamp;
	assert bare.value.textures[1].mipFilter == bare.value.textures[0].mipFilter;
	assert bare.value.textures[0].dataTexels && !bare.value.textures[1].dataTexels;
	assert bare.value.meshes[0].hasUvs && bare.value.meshes[0].hasTangents;
}

test "a normal map the renderer cannot read as the file means it is refused by name" {
	const parts: Parts = texturedParts();
	const scaled = "{\"normalTexture\":{\"index\":0,\"scale\":2.0}}";
	assert refusedAs({ ...parts, materials: scaled }, GltfError.UnsupportedMaterial);
	const unit = "{\"normalTexture\":{\"index\":0,\"scale\":1.0}}";
	assert loaded({ ...parts, materials: unit }).ok;
	const second = "{\"normalTexture\":{\"index\":0,\"texCoord\":1}}";
	assert refusedAs({ ...parts, materials: second }, GltfError.UnsupportedMaterial);
	const far = "{\"normalTexture\":{\"index\":3}}";
	assert refusedAs({ ...parts, materials: far }, GltfError.BadReference);
	const uvless = { ...parts, attributes: WITHOUT_UVS, materials: "{" + NORMAL_MAP + "}" };
	assert refusedAs(uvless, GltfError.MissingTexCoord);
	const withoutW = ALL_ATTRIBUTES + ",\"TANGENT\":2";
	const wrongType = { ...parts, attributes: withoutW, materials: NORMAL_BASE };
	assert refusedAs(wrongType, GltfError.Unsupported);
	let badSign: Vec<uint8> = quadBuffer();
	badSign[tangentOffset() + 15] = 0x3F as uint8;
	badSign[tangentOffset() + 14] = 0x00 as uint8;
	badSign[tangentOffset() + 13] = 0x00 as uint8;
	badSign[tangentOffset() + 12] = 0x00 as uint8;
	const odd = loadGltf(
		documentOf({ ...parts, attributes: WITH_TANGENTS, materials: NORMAL_BASE }), badSign,
	);
	assert !odd.ok;
	if (!odd.ok) { assert odd.error == GltfError.Unsupported; }
}

test "the maps of one material share one sampler, because the renderer reads them with one" {
	const two: Parts = {
		...texturedParts(), textures: "{\"source\":0,\"sampler\":0},{\"source\":0}",
	};
	const emissive = emitting("[1.0,1.0,1.0]", ",\"emissiveTexture\":{\"index\":1}", TEXTURED_BASE);
	assert refusedAs({ ...two, materials: emissive }, GltfError.UnsupportedSampler);
	const normal = "{\"normalTexture\":{\"index\":1}" + TEXTURED_BASE + "}";
	assert refusedAs({ ...two, materials: normal }, GltfError.UnsupportedSampler);
	const agreeing = emitting("[1.0,1.0,1.0]", ",\"emissiveTexture\":{\"index\":0}", TEXTURED_BASE);
	assert loaded({ ...two, materials: agreeing }).ok;
	const linear = emitting("[1.0,1.0,1.0]", ",\"emissiveTexture\":{\"index\":1}");
	const white = loaded({ ...two, materials: linear });
	assert white.ok;
	if (white.ok) {
		const base: GltfMaterial = white.value.materials[0];
		assert white.value.textures[base.texture].filter == FilterMode.Linear;
		assert white.value.textures[base.texture].wrap == Wrap.Repeat;
	}
}

test "a normal-mapped material is M37's normal-map key, with or without emission" {
	const mapped =
		loaded({ ...texturedParts(), attributes: WITH_TANGENTS, materials: NORMAL_BASE });
	assert mapped.ok;
	if (!mapped.ok) { return; }
	const plain: ProgramKey = ProgramKey.of(Program.LitTextured).withShadowed();
	const key: ProgramKey = gltfProgramOf(mapped.value.materials[0]);
	assert key == plain.withNormalMap() && declares(key);
	assert drawnIn(key, Preset.PixelArt, true).ok;
	const block: Vec<float32> =
		gltfBlockOf(setupOf(GREY), mapped.value.materials[0], key);
	assert (block.length as int32) == MATERIAL_UNIFORM_LENGTH;
	const both = loaded({
		...texturedParts(), attributes: WITH_TANGENTS,
		materials: "{" + NORMAL_MAP + ",\"emissiveFactor\":[1.0,0.0,0.0]" + TEXTURED_BASE + "}",
	});
	assert both.ok;
	if (!both.ok) { return; }
	const lit: ProgramKey = gltfProgramOf(both.value.materials[0]);
	assert lit == plain.withEmissive().withNormalMap() && declares(lit);
	let context: DrawContext = DrawContext.withUniformCapacity(64);
	const cut = loaded({
		...texturedParts(), attributes: WITH_TANGENTS,
		materials: "{" + NORMAL_MAP + ",\"alphaMode\":\"MASK\"" + TEXTURED_BASE + "}",
	});
	assert cut.ok;
	if (!cut.ok) { return; }
	const refused: Result<GltfAssets, GltfSceneError> =
		addGltfAssets(context, cut.value, setupOf(GREY));
	assert !refused.ok;
	if (!refused.ok) { assert refused.error == GltfSceneError.UndeclaredProgram; }
	assert context.liveMaterials() == 0 && context.liveTextures() == 0;
}

function withTangentX(bits: uint32): Result<GltfData, GltfError> {
	let bytes: Vec<uint8> = quadBuffer();
	for (let k = 0; k < 4; k++) {
		bytes[tangentOffset() + k] = ((bits >> ((8 * k) as uint32)) & (0xFF as uint32)) as uint8;
	}
	const parts: Parts = { ...texturedParts(), attributes: WITH_TANGENTS, materials: NORMAL_BASE };
	return loadGltf(documentOf(parts), bytes);
}

test "a TANGENT is held to unit length within the normals' tolerance" {
	const short = withTangentX(0x3F666666 as uint32);
	assert !short.ok;
	if (!short.ok) { assert short.error == GltfError.Unsupported; }
	const inside = withTangentX(0x3F800D1B as uint32);
	assert inside.ok;
	if (inside.ok) { assert inside.value.meshes[0].vertices[12] > 1.0; }
	assert withTangentX(0x3F80DB8B as uint32).ok && !withTangentX(0x3F80E560 as uint32).ok;
}

test "an emissive material with a zero factor loads under MASK, its map dropped" {
	for (const extra of ["", EMISSIVE_MAP]) {
		const read = loaded({
			...texturedParts(),
			materials: "{\"alphaMode\":\"MASK\",\"emissiveFactor\":[0.0,0.0,0.0]" + extra
				+ TEXTURED_BASE + "}",
		});
		assert read.ok;
		if (!read.ok) { continue; }
		const key: ProgramKey = gltfProgramOf(read.value.materials[0]);
		assert key == ProgramKey.of(Program.LitTextured).withCutout().withShadowed();
		assert declares(key) && read.value.materials[0].emissiveTexture == -1;
	}
}


function transformed(transform: string): string {
	return ",\"extensions\":{\"KHR_texture_transform\":" + transform + "}";
}

function baseWith(transform: string): string {
	return "{\"pbrMetallicRoughness\":{\"baseColorTexture\":{\"index\":0"
		+ transform + "}}}";
}

const SCALED_SHIFTED: string = "{\"offset\":[0.5,0.25],\"scale\":[2.0,3.0]}";

test "KHR_texture_transform on the base colour is the material's UV transform key and block" {
	const read = loaded({ ...texturedParts(), materials: baseWith(transformed(SCALED_SHIFTED)) });
	assert read.ok;
	if (!read.ok) { return; }
	const material: GltfMaterial = read.value.materials[0];
	assert material.uvTransform.offsetU == 0.5 && material.uvTransform.offsetV == 0.25;
	assert material.uvTransform.scaleU == 2.0 && material.uvTransform.scaleV == 3.0;
	assert material.uvTransform.rotation == 0.0;
	const key: ProgramKey = gltfProgramOf(material);
	assert key == ProgramKey.of(Program.LitTextured).withShadowed().withUvTransform();
	assert drawnIn(key, Preset.Core, false).ok && drawnIn(key, Preset.PixelArt, true).ok;
	const block: Vec<float32> = gltfBlockOf(setupOf(GREY), material, key);
	assert (block.length as int32) == uniformBlockLength(key, MATERIAL_UNIFORM_SLOT);
	const at: int32 = movingBase(key);
	assert block[at + MOVING_UV_MATRIX] == 2.0 && block[at + MOVING_UV_MATRIX + 1] == 0.0;
	assert block[at + MOVING_UV_MATRIX + 2] == 0.0 && block[at + MOVING_UV_MATRIX + 3] == 3.0;
	assert block[at + MOVING_UV_OFFSET] == 0.5 && block[at + MOVING_UV_OFFSET + 1] == 0.25;
	const plain = loaded({ ...texturedParts(), materials: baseWith(transformed("{}")) });
	assert plain.ok;
	if (plain.ok) {
		assert plain.value.materials[0].uvTransform == IDENTITY_TEXTURE_TRANSFORM;
		assert !gltfProgramOf(plain.value.materials[0]).uvTransform;
	}
}

test "a texture transform's rotation turns u toward -v, as Bevy and three.js read the spec" {
	const quarter = "{\"rotation\":1.5707963,\"scale\":[2.0,1.0],\"offset\":[0.5,0.25]}";
	const read = loaded({ ...texturedParts(), materials: baseWith(transformed(quarter)) });
	assert read.ok;
	if (!read.ok) { return; }
	const key: ProgramKey = gltfProgramOf(read.value.materials[0]);
	const block: Vec<float32> =
		gltfBlockOf(setupOf(GREY), read.value.materials[0], key);
	const at: int32 = movingBase(key) + MOVING_UV_MATRIX;
	const u: float32 = block[at] + block[movingBase(key) + MOVING_UV_OFFSET];
	const v: float32 = block[at + 1] + block[movingBase(key) + MOVING_UV_OFFSET + 1];
	assert approx(u, 0.5) && approx(v, -1.75);
	assert approx(block[at + 2], 1.0) && approx(block[at + 3], 0.0);
}

test "maps under different transforms are drawn unmoved and named, and refused when the file requires them" {
	const shared: string = transformed(SCALED_SHIFTED);
	const both: string = "{\"normalTexture\":{\"index\":0" + shared + "},"
		+ "\"pbrMetallicRoughness\":{\"baseColorTexture\":{\"index\":0" + shared + "}}}";
	const agreed = loaded({ ...texturedParts(), attributes: WITH_TANGENTS, materials: both });
	assert agreed.ok;
	if (agreed.ok) {
		const key: ProgramKey = gltfProgramOf(agreed.value.materials[0]);
		assert key.uvTransform && key.normalMap;
	}
	const differ: string = "{\"normalTexture\":{\"index\":0},"
		+ "\"pbrMetallicRoughness\":{\"baseColorTexture\":{\"index\":0" + shared + "}}}";
	const parts: Parts = { ...texturedParts(), attributes: WITH_TANGENTS, materials: differ };
	const still = loaded(parts);
	assert still.ok;
	if (still.ok) {
		const material: GltfMaterial = still.value.materials[0];
		assert material.uvTransform == IDENTITY_TEXTURE_TRANSFORM;
		assert material.undrawn.includes("KHR_texture_transform");
	}
	const required = loadGltf(requiringExtensions(documentOf(parts), "\"KHR_texture_transform\""), quadBuffer());
	assert !required.ok;
	if (!required.ok) { assert required.error == GltfError.UnsupportedMaterial; }
}

test "extensionsRequired accepts texture transforms and rejects unknown names" {
	const parts: Parts = { ...texturedParts(), materials: baseWith(transformed(SCALED_SHIFTED)) };
	const document: string = documentOf(parts);
	const tail: string = document.slice(1);
	const required = loadGltf(
		"{\"extensionsRequired\":[\"KHR_texture_transform\"]," + tail, quadBuffer(),
	);
	assert required.ok;
	const unknown = loadGltf(
		"{\"extensionsRequired\":[\"VOID_no_such_extension\"]," + tail, quadBuffer(),
	);
	assert !unknown.ok;
	if (!unknown.ok) { assert unknown.error == GltfError.Unsupported; }
	const unlit = loadGltf(
		"{\"extensionsRequired\":[\"KHR_materials_unlit\"]," + tail, quadBuffer(),
	);
	assert unlit.ok;
}

function requiringExtensions(document: string, names: string): string {
	return "{\"extensionsUsed\":[" + names + "],\"extensionsRequired\":[" + names + "],"
		+ document.slice(1);
}

test "required emissive strength keeps optional material and block semantics" {
	for (const map of ["", EMISSIVE_MAP]) {
		for (const payload of ["{}", "{\"emissiveStrength\":0.0}", "{\"emissiveStrength\":3.0}"]) {
			const parts: Parts = {
				...texturedParts(),
				materials: emitting("[1.0,0.25,0.0]", map + ",\"extensions\":{"
					+ "\"KHR_materials_emissive_strength\":" + payload + "}", TEXTURED_BASE),
			};
			const optional = loaded(parts);
			assert optional.ok;
			if (!optional.ok) { continue; }
			const required = loadGltf(requiringExtensions(documentOf(parts),
				"\"KHR_materials_emissive_strength\""), quadBuffer());
			assert required.ok;
			if (!required.ok) { continue; }
			const expected: GltfMaterial = optional.value.materials[0];
			const actual: GltfMaterial = required.value.materials[0];
			assert actual.texture == expected.texture;
			assert actual.emissiveTexture == expected.emissiveTexture;
			assert actual.emissiveStrength == expected.emissiveStrength;
			assert required.value.textures.length == optional.value.textures.length;
			const key = gltfProgramOf(actual);
			assert key == gltfProgramOf(expected);
			const wanted = gltfBlockOf(setupOf(GREY), expected, key);
			const block = gltfBlockOf(setupOf(GREY), actual, key);
			assert block.length == wanted.length;
			for (let i = 0; i < block.length; i++) { assert block[i] == wanted[i]; }
		}
	}
}

test "required emissive strength composes with required texture transforms in either order" {
	const base: string = ",\"pbrMetallicRoughness\":{\"baseColorTexture\":{\"index\":0"
		+ transformed(SCALED_SHIFTED) + "}}";
	const parts: Parts = {
		...texturedParts(), materials: emitting("[1.0,0.25,0.0]", STRENGTH_THREE, base),
	};
	const optional = loaded(parts);
	assert optional.ok;
	if (!optional.ok) { return; }
	const wanted = gltfProgramOf(optional.value.materials[0]);
	assert wanted.emissive && wanted.uvTransform;
	for (const names of [
		"\"KHR_texture_transform\",\"KHR_materials_emissive_strength\"",
		"\"KHR_materials_emissive_strength\",\"KHR_texture_transform\"",
	]) {
		const required = loadGltf(requiringExtensions(documentOf(parts), names), quadBuffer());
		assert required.ok;
		if (required.ok) { assert gltfProgramOf(required.value.materials[0]) == wanted; }
	}
}

test "required emissive strength preserves payload and unknown-extension refusals" {
	const parts: Parts = texturedParts();
	const negative: Parts = {
		...parts, materials: emitting("[1.0,0.0,0.0]", STRENGTH_THREE.replace("3.0", "-1.0")),
	};
	assert refusedAs(negative, GltfError.OutOfRange);
	for (const unknown of ["\"VOID_no_such_extension\"", "\"\"", "7", "null", "{}"]) {
		const refused = loadGltf(requiringExtensions(documentOf(parts),
			"\"KHR_materials_emissive_strength\"," + unknown), quadBuffer());
		assert !refused.ok;
		if (!refused.ok) { assert refused.error == GltfError.Unsupported; }
	}
	const invalid = loadGltf(requiringExtensions(documentOf(negative),
		"\"KHR_materials_emissive_strength\""), quadBuffer());
	assert !invalid.ok;
	if (!invalid.ok) { assert invalid.error == GltfError.OutOfRange; }
}

test "material factor and map descriptors reject explicit null instead of disappearing" {
	for (const material of [
		"{\"pbrMetallicRoughness\":null}",
		"{\"pbrMetallicRoughness\":{\"baseColorFactor\":null}}",
		"{\"pbrMetallicRoughness\":{\"baseColorTexture\":null}}",
		"{\"emissiveFactor\":null}",
		"{\"emissiveTexture\":null}",
		"{\"normalTexture\":null}",
		"{\"normalTexture\":{\"index\":0,\"scale\":null}}",
	]) {
		const read = loaded({ ...texturedParts(), materials: material });
		assert !read.ok;
		if (!read.ok) { assert read.error == GltfError.Unsupported; }
	}
}

test "map and factor omissions retain defaults and unsupported occlusion stays refused" {
	for (const material of ["{}", "{\"pbrMetallicRoughness\":{}}",
		"{\"emissiveFactor\":[0.0,0.0,0.0]}",
	]) {
		const read = loaded({ ...texturedParts(), materials: material });
		assert read.ok;
		if (read.ok) {
			const actual = read.value.materials[0];
			assert actual.texture == -1 && actual.normalTexture == -1;
			assert actual.emissiveTexture == -1;
		}
	}
	const occlusion = loaded({ ...texturedParts(), materials: "{\"occlusionTexture\":null}" });
	assert !occlusion.ok;
	if (!occlusion.ok) { assert occlusion.error == GltfError.UnsupportedMaterial; }
}

test "material alpha and sidedness defaults distinguish absence from explicit null" {
	const absent = kindOf("{}");
	assert absent.ok;
	if (absent.ok) {
		assert absent.value.alphaMode == GltfAlphaMode.Opaque;
		assert !absent.value.doubleSided;
	}
	for (const malformed of ["null", "false", "1", "[]", "{}"]) {
		const read = kindOf("{\"alphaMode\":" + malformed + "}");
		assert !read.ok;
		if (!read.ok) { assert read.error == GltfError.Unsupported; }
	}
	for (const malformed of ["null", "\"false\"", "1", "[]", "{}"]) {
		const read = kindOf("{\"doubleSided\":" + malformed + "}");
		assert !read.ok;
		if (!read.ok) { assert read.error == GltfError.Unsupported; }
	}
}

test "MASK cutoff defaults only when absent while other alpha modes ignore it" {
	const absent = kindOf("{\"alphaMode\":\"MASK\"}");
	assert absent.ok;
	if (absent.ok) { assert absent.value.alphaKill == 0.5; }
	for (const invalid of ["null", "false", "\"0.5\"", "[]", "{}", "-1", "1e100"]) {
		const read = kindOf("{\"alphaMode\":\"MASK\",\"alphaCutoff\":" + invalid + "}");
		assert !read.ok;
	}
	for (const mode of ["OPAQUE", "BLEND"]) {
		const read = kindOf(`{"alphaMode":"${mode}","alphaCutoff":null}`);
		assert read.ok;
		if (read.ok) { assert read.value.alphaKill == 0.0; }
	}
}

test "emissive strength defaults only when its object or scalar is absent" {
	for (const suffix of ["", ",\"extensions\":{}",
		",\"extensions\":{\"KHR_materials_emissive_strength\":{}}",
	]) {
		const read = loaded({
			...texturedParts(), materials: emitting("[1.0,0.25,0.0]", suffix),
		});
		assert read.ok;
		if (read.ok) { assert read.value.materials[0].emissiveStrength == 1.0; }
	}
	for (const factor of ["[0.0,0.0,0.0]", "[1.0,0.25,0.0]"]) {
		for (const malformed of ["null", "false", "1", "\"bad\"", "[]"]) {
			for (const suffix of [
				",\"extensions\":" + malformed,
				",\"extensions\":{\"KHR_materials_emissive_strength\":" + malformed + "}",
			]) {
				const read = loaded({
					...texturedParts(), materials: emitting(factor, suffix),
				});
				assert !read.ok;
				if (!read.ok) { assert read.error == GltfError.Unsupported; }
			}
		}
	}
}

test "emissive strength rejects explicit null and malformed scalars even without emission" {
	for (const factor of ["[0.0,0.0,0.0]", "[1.0,0.25,0.0]"]) {
		for (const invalid of ["null", "false", "\"3\"", "[]", "{}", "-1.0", "1e100"]) {
			const suffix = ",\"extensions\":{\"KHR_materials_emissive_strength\":"
				+ "{\"emissiveStrength\":" + invalid + "}}";
			const read = loaded({ ...texturedParts(), materials: emitting(factor, suffix) });
			assert !read.ok;
		}
	}
}

test "texture coordinate override selects UV0 before rejecting a fallback set" {
	const transform = transformed(SCALED_SHIFTED.replace("{", "{\"texCoord\":0,"));
	for (const attributes of [ALL_ATTRIBUTES, WITH_TANGENTS]) {
		for (const material of [
			baseWith(transform),
			"{\"normalTexture\":{\"index\":0" + transform + "}}",
			emitting("[1.0,0.25,0.0]", ",\"emissiveTexture\":{\"index\":0" + transform + "}"),
		]) {
			const parts: Parts = {
				...texturedParts(), attributes: attributes, materials: material,
			};
			const baseline = loaded(parts);
			assert baseline.ok;
			if (!baseline.ok) { continue; }
			for (const fallback of [1, 2]) {
				const redirected: Parts = {
					...parts, materials: material.replace("\"index\":0",
						`"index":0,"texCoord":${fallback}`),
				};
				const read = loadGltf(requiringExtensions(documentOf(redirected),
					"\"KHR_texture_transform\""), quadBuffer());
				assert read.ok;
				if (!read.ok) { continue; }
				const expected = baseline.value.materials[0];
				const actual = read.value.materials[0];
				assert actual.uvTransform == expected.uvTransform;
				const key = gltfProgramOf(actual);
				assert key == gltfProgramOf(expected);
				const wanted = gltfBlockOf(setupOf(GREY), expected, key);
				const block = gltfBlockOf(setupOf(GREY), actual, key);
				assert block.length == wanted.length;
				for (let i = 0; i < block.length; i++) { assert block[i] == wanted[i]; }
				const mesh = read.value.meshes[0];
				const before = baseline.value.meshes[0];
				assert mesh.vertices.length == before.vertices.length;
				for (let i = 0; i < mesh.vertices.length; i++) {
					assert mesh.vertices[i] == before.vertices[i];
				}
				assert mesh.indexCount() == before.indexCount();
				for (let i = 0; i < mesh.indexCount(); i++) {
					assert mesh.indexAt(i) == before.indexAt(i);
				}
			}
		}
	}
}

test "texture coordinate selectors reject malformed values and active nonzero sets" {
	for (const extra of [
		",\"texCoord\":1" + transformed("{}"),
		",\"texCoord\":1" + transformed("{\"texCoord\":2}"),
	]) {
		assert refusedAs({ ...texturedParts(), materials: baseWith(extra) },
			GltfError.UnsupportedMaterial);
	}
	// The extension's own set goes with the extension, and the core one is read.
	const redirected: Parts = { ...texturedParts(), materials: baseWith(transformed("{\"texCoord\":1}")) };
	const own = loaded(redirected);
	assert own.ok;
	if (own.ok) { assert own.value.materials[0].undrawn.includes("KHR_texture_transform"); }
	const needed = loadGltf(requiringExtensions(documentOf(redirected), "\"KHR_texture_transform\""), quadBuffer());
	assert !needed.ok;
	if (!needed.ok) { assert needed.error == GltfError.UnsupportedMaterial; }
	for (const invalid of ["null", "true", "\"0\"", "0.5", "-1", "2147483648"]) {
		for (const extra of [
			",\"texCoord\":" + invalid + transformed("{\"texCoord\":0}"),
			transformed("{\"texCoord\":" + invalid + "}"),
		]) {
			assert refusedAs({ ...texturedParts(), materials: baseWith(extra) }, GltfError.Unsupported);
		}
	}
}

test "a texture coordinate override still requires its selected UV0 attribute" {
	const parts: Parts = {
		...texturedParts(), attributes: WITHOUT_UVS,
		materials: baseWith(",\"texCoord\":2" + transformed("{\"texCoord\":0}")),
	};
	const read = loadGltf(requiringExtensions(documentOf(parts),
		"\"KHR_texture_transform\""), quadBuffer());
	assert !read.ok;
	if (!read.ok) { assert read.error == GltfError.MissingTexCoord; }
}

test "tangent splits preserve skin source ids across UV encodings and connected topologies" {
	for (const variant of [0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16, 17]) {
		const index32 = variant % 2 == 1;
		const interleaved = variant == 2 || variant == 3;
		const normalized = variant >= 4 && (variant < 12 || variant >= 14);
		const wide = variant >= 6 && (variant < 12 || variant >= 16);
		const strip = variant >= 8 && variant < 12;
		const fan = variant >= 12;
		const wideJoints = variant >= 10 && (variant < 12 || variant >= 16);
		const sourceIndices: Vec<uint32> = strip ? [1, 2, 0, 3] :
			(fan ? [0, 1, 2, 3] : [0, 1, 2, 0, 2, 3]);
		let bytes = quadBuffer();
		for (let i = 0; i < sourceIndices.length; i++) {
			bytes[176 + i * 2] = sourceIndices[i] as uint8;
		}
		bytes[123] = 0x40 as uint8;
		if (normalized) {
			const size = wide ? 2 : 1;
			const values: Vec<uint8> = [0, 127, 127, 127, 127, 0, 255, 255];
			for (let i = 0; i < 8; i++) {
				for (let j = 0; j < size; j++) {
					bytes[96 + (i / 2) * 4 + (i % 2) * size + j] = values[i];
				}
			}
		}
		const uvOffset = bytes.length as int32;
		if (interleaved) {
			for (let vertex = 0; vertex < 4; vertex++) {
				for (let j = 0; j < 8; j++) { bytes.push(bytes[96 + vertex * 8 + j]); }
				pushLe32(bytes, 0x7fc00000 as uint32);
			}
		}
		while (bytes.length % 4 != 0) { bytes.push(0); }
		const joints: int32 = bytes.length as int32;
		for (let vertex = 0; vertex < 4; vertex++) {
			for (let slot = 0; slot < 4; slot++) {
				bytes.push((slot == 0 ? vertex : 0) as uint8);
				if (wideJoints) { bytes.push(0); }
			}
		}
		const weights: int32 = bytes.length as int32;
		for (let vertex = 0; vertex < 4; vertex++) {
			pushFloats(bytes, [F32_ONE, F32_ZERO, F32_ZERO, F32_ZERO]);
		}
		const indices: int32 = bytes.length as int32;
		for (const vertex of sourceIndices) { pushLe32(bytes, vertex); }
		let document = documentOf({
			...texturedParts(), materials: NORMAL_BASE,
			attributes: ALL_ATTRIBUTES + ",\"JOINTS_0\":7,\"WEIGHTS_0\":8",
		});
		if (interleaved) {
			document = document.replace(`"byteOffset":96,"byteLength":32`,
				`"byteOffset":${uvOffset},"byteLength":48,"byteStride":12`);
		}
		if (normalized) {
			const component = wide ? 5123 : 5121;
			document = document.replace(`"bufferView":2,"componentType":5126`,
				`"bufferView":2,"componentType":${component},"normalized":true`);
			if (!wide) {
				document = document.replace(`"byteOffset":96,"byteLength":32`,
					`"byteOffset":96,"byteLength":32,"byteStride":4`);
			}
		}
		document = document.replaceAll("\"nodes\":[{\"name\":\"quad\",\"mesh\":0}],",
			"\"nodes\":[{\"name\":\"quad\",\"mesh\":0,\"skin\":0,\"children\":[1,2,3,4]}," +
			"{},{},{},{}],\"skins\":[{\"joints\":[1,2,3,4]}],");
		document = document.replaceAll("],\"bufferViews\":[",
			",{\"bufferView\":8,\"componentType\":5121,\"count\":4,\"type\":\"VEC4\"}," +
			"{\"bufferView\":9,\"componentType\":5126,\"count\":4,\"type\":\"VEC4\"}]," +
			"\"bufferViews\":[");
		document = document.replaceAll("],\"buffers\":[",
			`,{"buffer":0,"byteOffset":${joints},"byteLength":${wideJoints ? 32 : 16}},` +
			`{"buffer":0,"byteOffset":${weights},"byteLength":64},` +
			`{"buffer":0,"byteOffset":${indices},` +
			`"byteLength":${sourceIndices.length * 4}}],"buffers":[`);
		document = document.replaceAll(
			`"buffers":[{"byteLength":${tangentOffset() + 64}}]`,
			`"buffers":[{"byteLength":${bytes.length}}]`,
		);
		if (index32) {
			document = document.replaceAll(
				"\"bufferView\":4,\"componentType\":5123,\"count\":6",
				"\"bufferView\":10,\"componentType\":5125,\"count\":6",
			);
		}
		if (strip || fan) {
			document = document.replace(`"attributes":`, `"mode":${fan ? 6 : 5},"attributes":`)
				.replace(`"count":6,"type":"SCALAR"`, `"count":4,"type":"SCALAR"`);
		}
		if (wideJoints) {
			document = document.replace(`"bufferView":8,"componentType":5121`,
				`"bufferView":8,"componentType":5123`);
		}
		assert document.includes("\"skin\":0") && document.includes("\"bufferView\":8");
		const loaded = loadGltf(document, bytes);
		assert loaded.ok;
		if (!loaded.ok) { return; }
		const source = loaded.value.skinMeshes[0];
		assert source !== null;
		if (source === null) { return; }
		assert source.mesh.hasSkin && source.mesh.hasTangents && source.mesh.stride() == 24;
		assert source.mesh.vertexCount() == 6 && source.mesh.indexCount() == 6;
		assert source.vertexSources.length == 6 && source.partition.parts.length == 1;
		assert (source.mesh.wideIndices !== null) == index32;
		let positive: boolean = false;
		let negative: boolean = false;
		for (let vertex = 0; vertex < 6; vertex++) {
			const original: int32 = source.vertexSources[vertex];
			assert original >= 0 && original < 4;
			assert source.influences.joints[vertex * 4] == original;
			assert source.influences.weights[vertex * 4] == 1.0;
			const palette: int32 = source.mesh.vertices[vertex * 24 + 16] as int32;
			assert source.partition.parts[0].palette.joints[palette] == original;
			assert source.mesh.vertices[vertex * 24 + 20] == 1.0;
			positive = positive || source.mesh.vertices[vertex * 24 + 15] == 1.0;
			negative = negative || source.mesh.vertices[vertex * 24 + 15] == -1.0;
		}
		assert positive && negative;
		const corners: Vec<int32> = strip ? [1, 2, 0, 0, 2, 3] :
			(fan ? [1, 2, 0, 2, 3, 0] : [0, 1, 2, 0, 2, 3]);
		const triangles = source.partition.parts[0].triangles;
		assert triangles.length == 2 && triangles[0] != triangles[1];
		for (let corner = 0; corner < 6; corner++) {
			const triangle: int32 = triangles[corner < 3 ? 0 : 1];
			assert triangle >= 0 && triangle < 2;
			const original: int32 = triangle * 3 + corner % 3;
			assert source.vertexSources[source.mesh.indexAt(corner) as int32] == corners[original];
		}
	}
}

function pbrLoaded(material: string, textures: string): Result<GltfData, GltfError> {
	const result = loadGltfDetailed(
		documentOf({ ...texturedParts(), materials: material, textures: textures }),
		quadBuffer(), "maps.gltf", GltfMaterialImport.Pbr);
	if (result.ok) { return Result.ok(result.value); }
	return Result.err(result.error.code);
}

const TWO_TEXTURES: string = "{\"source\":0,\"sampler\":0},{\"source\":0,\"sampler\":0}";

test "a Pbr import reads the metallic-roughness and occlusion maps into a pbr-maps key" {
	const result = pbrLoaded(
		"{\"pbrMetallicRoughness\":{\"baseColorTexture\":{\"index\":0},"
		+ "\"metallicRoughnessTexture\":{\"index\":1}},"
		+ "\"occlusionTexture\":{\"index\":0,\"strength\":0.5}}", TWO_TEXTURES);
	assert result.ok;
	if (!result.ok) { return; }
	const maps = result.value.materials[0].pbrMaps;
	assert maps !== null;
	if (maps === null) { return; }
	assert maps.metalRough == 1 && maps.occlusion == 0 && maps.occlusionStrength == 0.5;
	const key = gltfProgramOf(result.value.materials[0]);
	assert key.pbr && key.pbrMaps && declares(key);
	assert declares({ ...key, shadowed: true }) && declares({ ...key, cutout: true });
}

test "one map alone gets white for the other, and white for a missing base texture" {
	const result = pbrLoaded(
		"{\"occlusionTexture\":{\"index\":0}}", "{\"source\":0,\"sampler\":0}");
	assert result.ok;
	if (!result.ok) { return; }
	const material = result.value.materials[0];
	const maps = material.pbrMaps;
	assert maps !== null;
	if (maps === null) { return; }
	assert maps.occlusion == 0 && maps.occlusionStrength == 1.0;
	assert maps.metalRough >= 1 && material.texture >= 1;
	assert result.value.textures[maps.metalRough].pixels[0] == 0xFFFFFFFF;
}

test "an occlusion strength outside 0..1 or a missing texture is refused; Legacy refuses the map" {
	const source = "{\"source\":0,\"sampler\":0}";
	for (const strength of ["1.5", "-0.1"]) {
		const refused = pbrLoaded(
			"{\"occlusionTexture\":{\"index\":0,\"strength\":" + strength + "}}", source);
		assert !refused.ok;
		if (!refused.ok) { assert refused.error == GltfError.OutOfRange; }
	}
	const missing = pbrLoaded("{\"occlusionTexture\":{\"index\":3}}", source);
	assert !missing.ok;
	if (!missing.ok) { assert missing.error == GltfError.BadReference; }
	const legacy = loaded({
		...texturedParts(),
		materials: "{\"occlusionTexture\":{\"index\":0}}",
	});
	assert !legacy.ok;
	if (!legacy.ok) { assert legacy.error == GltfError.UnsupportedMaterial; }
}

// TEXCOORD_1 as accessor 7 on its own view of the half-grey colours, so every second uv is 0.5.
function secondSetLoaded(material: string, attributes: string): Result<GltfData, GltfError> {
	const document: string = documentOf({ ...texturedParts(), attributes: attributes,
		materials: material })
		.replace("\"type\":\"VEC4\"}],", "\"type\":\"VEC4\"},"
			+ "{\"bufferView\":8,\"componentType\":5126,\"count\":4,\"type\":\"VEC2\"}],")
		.replace("\"byteLength\":64}],",
			"\"byteLength\":64},{\"buffer\":0,\"byteOffset\":128,\"byteLength\":32}],");
	const result = loadGltfDetailed(document, quadBuffer(), "uvb.gltf", GltfMaterialImport.Pbr);
	if (result.ok) { return Result.ok(result.value); }
	return Result.err(result.error.code);
}

const SECOND_SET_OCCLUSION: string =
	"{\"pbrMetallicRoughness\":{\"baseColorTexture\":{\"index\":0}},"
	+ "\"occlusionTexture\":{\"index\":0,\"texCoord\":1}}";

test "an occlusion map at texCoord 1 reads TEXCOORD_1 into the mesh's second uv set" {
	const result = secondSetLoaded(SECOND_SET_OCCLUSION, ALL_ATTRIBUTES + ",\"TEXCOORD_1\":7");
	assert result.ok;
	if (!result.ok) { return; }
	const material = result.value.materials[0];
	const maps = material.pbrMaps;
	assert maps !== null && maps.occlusionUvB;
	const mesh = result.value.meshes[0];
	assert mesh.hasUvB && mesh.stride() == 14 && mesh.vertexCount() == 4;
	for (let vertex = 0; vertex < 4; vertex++) {
		assert mesh.vertices[vertex * 14 + 12] == 0.5 && mesh.vertices[vertex * 14 + 13] == 0.5;
	}
	const key = gltfProgramOf(material);
	assert key.pbrMaps && key.occlusionUvB && declares(key);
	const first = secondSetLoaded(SECOND_SET_OCCLUSION.replace("\"texCoord\":1", "\"texCoord\":0"),
		ALL_ATTRIBUTES + ",\"TEXCOORD_1\":7");
	assert first.ok;
	if (!first.ok) { return; }
	assert !first.value.meshes[0].hasUvB && !gltfProgramOf(first.value.materials[0]).occlusionUvB;
}

test "an occlusion map at texCoord 1 without TEXCOORD_1, or at texCoord 2, is refused by name" {
	const missing = secondSetLoaded(SECOND_SET_OCCLUSION, ALL_ATTRIBUTES);
	assert !missing.ok && missing.error == GltfError.MissingTexCoord;
	const third = secondSetLoaded(SECOND_SET_OCCLUSION.replace("\"texCoord\":1", "\"texCoord\":2"),
		ALL_ATTRIBUTES + ",\"TEXCOORD_1\":7");
	assert !third.ok && third.error == GltfError.UnsupportedMaterial;
}

const UNLIT: string = "\"extensions\":{\"KHR_materials_unlit\":{}}";

test "KHR_materials_unlit keeps the base colour and texture, drops the rest, and draws unlit" {
	const read = loaded({ ...texturedParts(), materials: "{" + UNLIT
		+ ",\"emissiveFactor\":[1.0,0.0,0.0]" + EMISSIVE_MAP + ",\"normalTexture\":{\"index\":0}"
		+ ",\"pbrMetallicRoughness\":{\"baseColorFactor\":[0.5,0.25,1.0,1.0],"
		+ "\"baseColorTexture\":{\"index\":0}}}" });
	assert read.ok;
	if (!read.ok) { return; }
	const material: GltfMaterial = read.value.materials[0];
	assert material.unlit && material.texture == 0;
	assert material.emissiveTexture == -1 && material.normalTexture == -1 && material.pbr === null;
	const key: ProgramKey = gltfProgramOf(material);
	assert key == Material.ofKind(Program.UnlitTextured, MaterialKind.Opaque).program.withShadowed();
	assert drawnIn(key, Preset.Core, false).ok && drawnIn(key, Preset.PixelArt, true).ok;
	assert (gltfBlockOf(setupOf(GREY), material, key).length as int32)
		== uniformBlockLength(key, MATERIAL_UNIFORM_SLOT);
}

test "an unlit material without a base texture reads the loader's 1x1 white" {
	const read = loaded({ ...texturedParts(), materials: "{" + UNLIT + "}" });
	assert read.ok;
	if (!read.ok) { return; }
	const texture: int32 = read.value.materials[0].texture;
	assert texture == 1 && read.value.textures[1].pixels[0] == WHITE;
	assert gltfProgramOf(read.value.materials[0]).program == Program.UnlitTextured;
}

test "an unlit MASK material draws with the unlit cutout key and its cutoff" {
	const read = loaded({ ...texturedParts(), materials: "{" + UNLIT
		+ ",\"alphaMode\":\"MASK\",\"alphaCutoff\":0.25" + TEXTURED_BASE + "}" });
	assert read.ok;
	if (!read.ok) { return; }
	const key: ProgramKey = gltfProgramOf(read.value.materials[0]);
	assert key == Material.ofKind(Program.UnlitTextured, MaterialKind.AlphaKill).program.withShadowed();
	assert key.cutout && drawnIn(key, Preset.Core, false).ok;
	assert gltfBlockOf(setupOf(GREY), read.value.materials[0], key)[MATERIAL_ALPHA_KILL] == 0.25;
}

function unlitShaped(mode: string, transform: string): string {
	const cutoff: string = mode == "MASK" ? ",\"alphaCutoff\":0.05" : "";
	return "{" + UNLIT + ",\"alphaMode\":\"" + mode + "\"" + cutoff
		+ ",\"pbrMetallicRoughness\":{\"baseColorFactor\":[1.0,1.0,1.0,1.0],"
		+ "\"baseColorTexture\":{\"index\":0" + transform + "}}}";
}

test "every unlit material shape UnderRealm's board.glb carries is declared, drawn and cast" {
	for (const mode of ["OPAQUE", "MASK", "BLEND"]) {
		for (const transform of ["", transformed(SCALED_SHIFTED)]) {
			const read = loaded({ ...texturedParts(), materials: unlitShaped(mode, transform) });
			assert read.ok;
			if (!read.ok) { continue; }
			for (const receive of [true, false]) {
				const key: ProgramKey = gltfProgramOf(read.value.materials[0], receive);
				assert key.program == Program.UnlitTextured;
				assert key.shadowed == receive;
				assert declares(key);
				assert drawnIn(key, Preset.Core, false).ok && drawnIn(key, Preset.Core, true).ok;
				assert drawnIn(key, Preset.Core, true, false, true).ok;
				assert drawnIn(key, Preset.PixelArt, true, false, true).ok;
				assert drawnIn(key, Preset.PixelArt, false).ok;
				assert castIn(key).ok;
			}
		}
	}
}

when (voidDummy) {
	import { doorSetup, doorShutdown } from "../gpu/doorGpu.ms";
	import { VERTEX_UNIFORM_LENGTH, LIGHT_UNIFORM_LENGTH } from "../void3d/gpu3d";
	import { DrawItem } from "../void3d/draw";
	import { identity } from "../math/math3d";
	import { DirShadowMap, ShadowError } from "../void3d/dirShadowMap";
	import { attachShadow } from "../void3d/renderer";
	import {
		ForwardRenderer, ForwardError, FORWARD_UNIFORM_LENGTH, prepareFrame, endPrepared,
	} from "../void3d/forwardRenderer";

	test "an unlit MASK chain with a texture transform draws and casts through the door" {
		doorSetup(null, null, 2, 0, 1);
		const read = loaded({ ...texturedParts(),
			materials: unlitShaped("MASK", transformed(SCALED_SHIFTED)) });
		assert read.ok;
		if (!read.ok) { doorShutdown(); return; }
		const context: DrawContext = DrawContext.withGrowingUniforms(FORWARD_UNIFORM_LENGTH);
		const made: Result<GltfAssets, GltfSceneError> =
			addGltfAssets(context, read.value, setupOf(PLAIN));
		assert made.ok;
		const renderer: Result<ForwardRenderer, ForwardError> =
			ForwardRenderer.create(context, { x: 0.0, y: 0.0, z: 0.0, w: 1.0 }, false);
		const map: Result<DirShadowMap, ShadowError> = DirShadowMap.create(context, 64);
		assert renderer.ok && map.ok;
		if (!made.ok || !renderer.ok || !map.ok) { doorShutdown(); return; }
		attachShadow(renderer.value.core, map.value);
		let items: Vec<DrawItem> = [{
			mesh: made.value.meshes[0], material: made.value.materials[0], world: identity(),
		}];
		let camera: Vec<float32> = new Array(VERTEX_UNIFORM_LENGTH);
		for (const k of [0, 5, 10, 15]) { camera[k] = 1.0; }
		camera[26] = 5.0;
		let lights: Vec<float32> = new Array(LIGHT_UNIFORM_LENGTH);
		lights[5] = 1.0;
		const drawn: Result<int32, ForwardError> =
			prepareFrame(renderer.value, items, camera, lights, 64, 64);
		assert drawn.ok;
		endPrepared(renderer.value);
		doorShutdown();
	}
}
