// A mesh with several primitives decodes into one drawable `MeshData` per primitive, and its
// node into a group whose children are one mesh node per primitive: three.js d4ea9b9
// GLTFLoader.js:4035-4053 returns the mesh itself for one primitive and a Group of them otherwise.
//
// The caller owns the bytes: `json` is the .gltf document and `buffer` is buffer #0's
// content, already read from wherever it lives, or `loadGlb` splits a .glb into the two.
// There is no on-disk path here — nothing has verified one against a real exported file, and
// a loader that reads files it has never seen is a claim this port does not make.
// PENDING3D: gltf-real-export-not-exercised

import {
	MeshoptDecoder, PackedView, meshoptDecoder, meshoptFilter, meshoptMode, problem,
} from "./gltfPackedView";
import { DracoDecoder, DracoMesh, dracoDecoder } from "./gltfPackedMesh";
import { Buffer } from "std/core/buffer";
import { parseJson } from "std/serialize/json/parser";
import { jsonArray, jsonInt, jsonNull, jsonObject } from "std/serialize/json/builder";
import { asString, at } from "std/serialize/json/accessors";
import { JsonKind, JsonValue } from "std/serialize/json/types";
import {
	vec3, Vec3, Quat, Mat4, Transform, identity, identityQuat, linearToSrgb,
	decomposed, toMatrix, writeTo,
} from "../math/math3d";
import {
	GltfError, INVALID_INT, arrayOf, checkedIntField, countOf, fieldOf, hasField, intField, intValue,
	isArrayOrAbsent, isNull, numberAt, numberOf, optionalIntField, stringField, unitNumberAt,
} from "./gltfJson";
import { GltfLight, LIGHTS, lightAt } from "./gltfLight";
import { LineMeshError, LineMode, lineMesh } from "./gltfLines";
import {
	GltfPhysical, GltfTextureTransform, IDENTITY_TEXTURE_TRANSFORM, MapRole, NO_MAP, PHYSICAL_CAUSE, PhysicalField,
	holdsColour, readsPhysical, readsUvSet,
} from "./gltfPhysical";
import {
	MIN_ROUGHNESS, MovedMaterial, PHYSICAL_EXTENSIONS, PhysicalSource, fitsStock, readPhysical, textureSetOf,
	textureTransformOf, undrawnOf,
} from "./gltfPhysicalRead";
import {
	GltfPointer, GltfPointerKind, GltfPointerTrack, NodePointer, componentsOf, nodePointerOf, pointerOf,
} from "./gltfPointer";
import { percentDecoded } from "../loader/file";
import { ImageEntry } from "../assets/imageLoad";
import { ktx2Codec } from "../assets/ktx2";
import { decodeImage, imageFormatOf, ImageError, ImageFormat, Pixels } from "../assets/image";
import { FilterMode, Wrap } from "../gpu/state";
import {
	GltfAccessorBuffer,
	GltfAccessorError,
	GltfAccessorView,
	GltfAccessorSource,
	GltfAccessorShape,
	GltfAccessorRole,
	GltfSparseSource,
	GltfAccessorValues,
	GltfAccessorIndices,
	fromAccessor as readIndices,
	decode,
} from "./gltfAccessor";
import { GltfColour, GltfColourError, GltfLinearRgba, fromAccessor } from "./gltfColour";
import {
	GltfCurve, GltfCurvePath, GltfCurveMode, GltfPoseTrack, GltfWeightCurve, GltfWeightTrack,
	forValues, forWeightValues,
} from "./gltfCurve";
import {
	MorphData, MorphGeometryError, MorphPrimitiveInput, MorphTarget, rebased,
} from "./morphGeometry";
import { SkinInfluences, fromAccessor as readSkinInfluences } from "./skinInfluences";
import { SkinPartition, fromTriangles } from "./skinPartition";
import { TextureData } from "./texture";
import { TextureMipFilter } from "./textureMip";
import {
	MeshData,
	MeshError,
	Rgba,
	Uv,
	addVertex,
	addTexturedVertex,
	addTriangle,
	addTangentsWithSources,
	addGivenTangents,
	addUvB,
	duplicateVertices,
	recomputeNormals,
	addSkinAttributes,
	vertexCount,
	indexAt,
	indexCount,
	hasRoomFor,
	copy,
} from "./meshData";

export { GltfError } from "./gltfJson";
export { GltfTextureTransform, IDENTITY_TEXTURE_TRANSFORM } from "./gltfPhysical";

export struct GltfDiagnostic {
	code: GltfError;
	source: string;
	location: string;
	name: string;
	cause: string;
}

export function describe(this error: Readonly<GltfDiagnostic>): string {
	const named: string = error.name == "" ? "" : ` (${error.name})`;
	return `${error.source}: ${error.code.toString()} at ${error.location}${named}: ${error.cause}`;
}

function gltfCause(code: GltfError): string {
	return match (code) {
		GltfError.BadJson => "JSON could not be parsed",
		GltfError.NotGltf => "glTF 2.0 asset or selected scene is missing or invalid",
		GltfError.Unsupported => "feature, accessor component, shape, or layout is unsupported",
		GltfError.OutOfRange => "buffer range or accessor count exceeds available bytes",
		GltfError.CountMismatch => "attribute counts differ or vertex/index count is incomplete",
		GltfError.MeshTooLarge => "mesh exceeds vertex storage or index draw capacity",
		GltfError.BadIndex => "index >= vertex count or equals component maximum restart value",
		GltfError.BadNode => "node transform is invalid or not representable",
		GltfError.NotGlb => "GLB header or aligned JSON/BIN chunk layout is invalid",
		GltfError.BadReference => "node, mesh, material, texture, or graph reference is invalid",
		GltfError.ImageByUri => "an image named by an external URI needs its GltfFile; " +
			"pass one, or embed the image",
		GltfError.BufferByUri => "a buffer named by an external URI needs its GltfFile; " +
			"pass one, embed it, or pass the first buffer's bytes to the loader",
		GltfError.FileNotFound => "no GltfFile has this URI's name",
		GltfError.BadImage => "embedded PNG, JPEG or WebP bytes or image dimensions are invalid",
		GltfError.UnsupportedSampler => "sampler filter or wrap is unsupported or incompatible",
		GltfError.UnsupportedMaterial => "material property or texture combination is unsupported",
		GltfError.MissingTexCoord =>
			"textured material requires a valid attribute for each TEXCOORD_n it samples",
	};
}

function gltfFailure(
	code: GltfError, source: string, location: string, name: string = "", cause: string = "",
): GltfDiagnostic {
	return {
		code: code, source: source, location: location, name: name,
		cause: cause == "" ? gltfCause(code) : cause,
	};
}

function sourceName(value: JsonValue): string {
	const name = fieldOf(value, "name");
	return name.kind == JsonKind.String ? name.strVal : "";
}

const COMPONENT_FLOAT: int32 = 5126;
const COMPONENT_UNSIGNED_BYTE: int32 = 5121;
const COMPONENT_UNSIGNED_SHORT: int32 = 5123;
const COMPONENT_UNSIGNED_INT: int32 = 5125;
const NO_MESH: int32 = -1;
const FILTER_NEAREST: int32 = 9728;
const FILTER_LINEAR: int32 = 9729;
const FILTER_NEAREST_MIPMAP_NEAREST: int32 = 9984;
const FILTER_LINEAR_MIPMAP_NEAREST: int32 = 9985;
const FILTER_NEAREST_MIPMAP_LINEAR: int32 = 9986;
const FILTER_LINEAR_MIPMAP_LINEAR: int32 = 9987;
const WRAP_CLAMP_TO_EDGE: int32 = 33071;
const WRAP_MIRRORED_REPEAT: int32 = 33648;
const WRAP_REPEAT: int32 = 10497;
const GLB_MAGIC: uint32 = 0x46546C67;
const GLB_VERSION: uint32 = 2;
const GLB_CHUNK_JSON: uint32 = 0x4E4F534A;
const GLB_CHUNK_BIN: uint32 = 0x004E4942;
const GLB_HEADER_LENGTH: int32 = 12;
const GLB_CHUNK_HEADER_LENGTH: int32 = 8;
const WHITE_TEXEL: uint32 = 0xFFFFFFFF;

export const DEFAULT_MATERIAL: int32 = -1;
export const NO_TEXTURE_INDEX: int32 = -1;

export struct GltfTransform {
	position: Vec3;
	rotation: Quat;
	scale: Vec3;
}

// A primitive as KHR_materials_variants' `variant` shows it: `mesh` in place of its node's own, a mesh
// of its own because a material decides how its vertices are laid out.
export struct GltfVariantMesh {
	variant: string;
	mesh: int32;
}

export struct GltfNode {
	name: string;
	// KHR_node_visibility: it starts invisible, and all under it.
	hidden: boolean;
	light: GltfLight | null;
	variants: Vec<GltfVariantMesh>;
	mesh: int32;
	skin: int32 | null;
	skinMeshes: Vec<int32>;
	morph: int32 | null;
	weights: Vec<float32>;
	local: GltfTransform;
	children: Vec<int32>;
}

// The base colour factor is already in the vertex colours of every mesh that names this
// material: a glTF primitive has one material, and the lit block carries no colour.
// glTF 2.0 §3.9.4 alphaMode; the decoder stays free of the renderer, gltfScene.ms maps it.
export enum GltfAlphaMode {
	Opaque,
	Mask,
	Blend,
}

export const GLTF_DEFAULT_CUTOFF: float32 = 0.5;

// `alphaKill` is `alphaCutoff` under MASK, 0 otherwise. `emissiveTexture` names a texture exactly
// when the material emits (a non-zero `emissive` and `emissiveStrength`); one with no emissive
// map of its own names the loader's 1x1 white texture, as M37's emissive key requires a map. The
// same white stands in for a base colour texture when an emitting or normal-mapped material has
// none, so `texture` is a texture whenever either role is. A material's textures share one filter
// and wrap, because the renderer reads its emissive and normal maps with the base texture's
// sampler (draw.ms textureFits); a white is made with the sampler its material's textures use.
// `emissive` is glTF's linear `emissiveFactor`; `emissiveStrength` is
// KHR_materials_emissive_strength's, default 1.
// Which material model an import produces. Legacy keeps the forward looks (the base colour and
// the emissive and normal maps); Pbr also reads pbrMetallicRoughness' factors into
// GltfMaterial.pbr, so the scene can light the material with the direct BRDF. Physical reads the
// KHR_materials extensions too: what Pbr means once usePhysicalMaterials ran (importOf).
export enum GltfMaterialImport {
	Legacy,
	Pbr,
	Physical,
}

export function importOf(materials: GltfMaterialImport): GltfMaterialImport {
	return materials == GltfMaterialImport.Pbr && readsPhysical() ? GltfMaterialImport.Physical : materials;
}

// pbrMetallicRoughness' factors, each in 0..1 and the glTF default 1 when the file names none;
// roughness is above 0, the endpoint the BRDF has no response for (material.ms pbrBlock).
export struct GltfPbr {
	metallic: float32;
	roughness: float32;
}

const GLTF_DEFAULT_PBR: GltfPbr = { metallic: 1.0, roughness: 1.0 };

export struct GltfPbrMaps {
	metalRough: int32;
	occlusion: int32;
	occlusionStrength: float32;
	occlusionUvB: boolean;
}

export struct GltfMaterial {
	name: string;
	texture: int32;
	doubleSided: boolean;
	alphaMode: GltfAlphaMode;
	alphaKill: float32;
	emissiveTexture: int32;
	emissive: Vec3;
	emissiveStrength: float32;
	normalTexture: int32;
	uvTransform: GltfTextureTransform;
	pbr: GltfPbr | null;
	pbrMaps: GltfPbrMaps | null;
	unlit: boolean;
	// What a stock key cannot draw, read under the Physical import: the scene draws the material from
	// it alone, and the texture and pbr fields above name nothing.
	physical: GltfPhysical | null;
	// A POINTS or LINES primitive's: unlit, one pixel wide, coloured by its vertices.
	lines: boolean;
	// The extensions the file names here and the material is not drawn with.
	undrawn: Vec<string>;
}

export struct GltfAnimation {
	name: string;
	tracks: Vec<GltfPoseTrack>;
	weightTracks: Vec<GltfWeightTrack>;
	// KHR_animation_pointer's, which gltfPointerPose.ms plays.
	pointerTracks: Vec<GltfPointerTrack>;
	// The pointers it names and is played without.
	leftOut: Vec<string>;
}

export struct GltfMorph {
	meshIndex: int32;
	firstPrimitive: int32;
	targetCount: int32;
	data: Readonly<MorphData>;
	meshWeights: Vec<float32>;
}

export struct GltfSkin {
	joints: Vec<int32>;
	inverseBindMatrices: Vec<Mat4>;
	skeleton: int32 | null;
}

export struct GltfSkinMesh {
	vertexSources: Vec<int32>;
	mesh: MeshData;
	influences: SkinInfluences;
	partition: SkinPartition;
}

export struct GltfData {
	skins: Vec<GltfSkin>;
	skinMeshes: Vec<GltfSkinMesh | null>;
	morphs: Vec<GltfMorph>;
	meshes: Vec<MeshData>;
	meshMaterials: Vec<int32>;
	materials: Vec<GltfMaterial>;
	textures: Vec<TextureData>;
	// The entry holding texture i's image when the decode left it to its caller (GltfImages); its
	// TextureData then has the sampling and no pixels. Shorter than `textures`, or null, past the
	// last texture the document itself names. Whoever opened the entries keeps them held.
	textureImages: Vec<ImageEntry | null> | null;
	nodes: Vec<GltfNode>;
	sceneRoots: Vec<int32>;
	animations: Vec<GltfAnimation>;
}

// `realUvs`: some role names an image, so its primitives need their TEXCOORD_0; a material that
// only emits through the white texture reads no UV.
struct MaterialRead {
	material: GltfMaterial;
	factor: Rgba;
	realUvs: boolean;
	// The TEXCOORD the mesh's first uv set is read from: an unlit material has one image, at any set.
	uvSet: int32;
	emits: boolean;
	transformRead: boolean;
	// KHR_texture_transform is optional here and its maps differ, so none of them moves its UVs.
	stillUvs: boolean;
}

// A file a .gltf names by URI, handed in by the caller as Heaps' hxd.res.Loader takes an
// hxd.fs.FileSystem (Loader.hx:14,31-36): Void reads no disk or network itself. `name` is the URI
// percent-decoded, relative to the .gltf (Bevy loader/mod.rs).
export struct GltfFile {
	name: string;
	bytes: Vec<uint8>;
}

// Which images a decode leaves for its caller to open.
export enum GltfImages {
	Decoded,
	LeftUnlessInline,
	Left,
}

// What a decode is handed beside its document: all of it data, so a pool thread can run it.
export struct GltfInputs {
	files: Vec<GltfFile> | null;
	images: GltfImages;
	draco: DracoDecoder | null;
	meshopt: MeshoptDecoder | null;
	// Whether a texture's KTX2 image is drawn before its others, once the app called useBasis().
	basis: boolean;
}

export function gltfInputs(files: Vec<GltfFile> | null, images: GltfImages = GltfImages.Decoded): GltfInputs {
	return { files: files, images: images, draco: dracoDecoder(), meshopt: meshoptDecoder(), basis: ktx2Codec() !== null };
}

// A decoded document, and by texture the image it left to the caller. One in the .glb itself lies
// `binaryStart` further into the file than its `offset`.
export struct GltfRead {
	data: GltfData;
	left: Vec<GltfImageSource | null>;
	binaryStart: int32;
}

// Where image `index` of the document lies: at `uri`, or when that is "" in `length` bytes of
// buffer `buffer` from `offset`. `mime` is "" when the document names none.
export struct GltfImageSource {
	index: int32;
	uri: string;
	buffer: int32;
	offset: int32;
	length: int32;
	mime: string;
}

function fileBytes(files: Readonly<Span<GltfFile>>, uri: string): Result<Vec<uint8>, GltfError> {
	const path: string = percentDecoded(uri);
	for (let i = 0; i < files.length; i++) {
		if (files[i].name == path) { return Result.ok([...files[i].bytes]); }
	}
	return Result.err(GltfError.FileNotFound);
}

struct ImageView {
	buffer: int32;
	offset: int32;
	length: int32;
	format: ImageFormat;
	inlineBytes: Vec<uint8>;
	uri: string;
}

// What an image became the first time a texture named it; textures sharing an image share this.
struct ImageRead {
	left: GltfImageSource | null;
	pixels: Pixels;
}

struct TextureRead {
	image: int32;
	sampling: Sampling;
}

// A parsed file: its JSON, and where a .glb's binary chunk lies in it.
export struct GltfDocument {
	root: JsonValue;
	fromGlb: boolean;
	binaryStart: int32;
	binaryEnd: int32;
}

struct Sampling {
	filter: FilterMode;
	minFilter: FilterMode | null;
	wrap: Wrap;
	wrapV: Wrap | null;
	mipFilter: TextureMipFilter;
}

function defaultRead(): MaterialRead {
	return {
		material: {
			texture: NO_TEXTURE_INDEX, doubleSided: false,
			alphaMode: GltfAlphaMode.Opaque, alphaKill: 0.0,
			emissiveTexture: NO_TEXTURE_INDEX, emissive: { x: 0.0, y: 0.0, z: 0.0 },
			emissiveStrength: 1.0, normalTexture: NO_TEXTURE_INDEX,
			uvTransform: IDENTITY_TEXTURE_TRANSFORM, pbr: null, pbrMaps: null, unlit: false,
		},
		factor: { red: 1.0, green: 1.0, blue: 1.0, alpha: 1.0 },
		realUvs: false,
		uvSet: 0,
		emits: false,
		transformRead: false,
		stillUvs: false,
	};
}

function animationPath(value: string): Result<GltfCurvePath, GltfError> {
	return match (value) {
		"translation" => Result.ok(GltfCurvePath.Translation),
		"rotation" => Result.ok(GltfCurvePath.Rotation),
		"scale" => Result.ok(GltfCurvePath.Scale),
		_ => Result.err(GltfError.Unsupported),
	};
}

function animationMode(value: JsonValue): Result<GltfCurveMode, GltfError> {
	if (isNull(value)) { return Result.ok(GltfCurveMode.Linear); }
	if (value.kind != JsonKind.String) { return Result.err(GltfError.Unsupported); }
	return match (value.strVal) {
		"STEP" => Result.ok(GltfCurveMode.Step),
		"LINEAR" => Result.ok(GltfCurveMode.Linear),
		"CUBICSPLINE" => Result.ok(GltfCurveMode.CubicSpline),
		_ => Result.err(GltfError.Unsupported),
	};
}

function animationValues(
	accessors: JsonValue, index: int32, components: int32,
	ref buffers: Vec<GltfAccessorBuffer>, ref accessorViews: Vec<GltfAccessorView>,
	sparseOk: boolean = false,
	normalizedOk: boolean = false,
	flags: boolean = false,
): Result<Vec<float32>, GltfError> {
	const source = try accessorSource(accessors, index, GltfAccessorRole.Other);
	const shape: GltfAccessorShape = match (components) {
		1 => GltfAccessorShape.Scalar,
		2 => GltfAccessorShape.Vec2,
		3 => GltfAccessorShape.Vec3,
		_ => GltfAccessorShape.Vec4,
	};
	const numbers: boolean = source.componentType == COMPONENT_FLOAT ? !source.normalized :
		normalizedOk && source.normalized;
	const encoded: boolean =
		flags ? source.componentType == COMPONENT_UNSIGNED_BYTE && !source.normalized : numbers;
	if (!encoded || source.shape != shape ||
		(components == 1 && !sparseOk && source.sparse !== null)) {
		return Result.err(GltfError.Unsupported);
	}
	const decoded = GltfAccessorValues.decode(source, buffers, accessorViews);
	if (!decoded.ok) {
		return Result.err(match (decoded.error) {
			GltfAccessorError.Bounds | GltfAccessorError.Count => GltfError.OutOfRange,
			_ => GltfError.Unsupported,
		});
	}
	let values: Vec<float32> = [];
	for (const value of decoded.value.values) { values.push(value as float32); }
	return Result.ok(move values);
}

function weightTrack(
	sampler: JsonValue, node: int32, targetCount: int32,
	accessors: JsonValue,
	ref buffers: Vec<GltfAccessorBuffer>, ref accessorViews: Vec<GltfAccessorView>,
	ref cause: string,
): Result<GltfWeightTrack, GltfError> {
	if (targetCount < 1) {
		cause = "a weights channel targets a node whose mesh has no morph targets";
		return Result.err(GltfError.BadReference);
	}
	const mode = try animationMode(fieldOf(sampler, "interpolation"));
	const times = try animationValues(accessors,
		intField(sampler, "input", -1), 1, buffers, accessorViews);
	const values = try animationValues(accessors,
		intField(sampler, "output", -1), 1, buffers, accessorViews, true, true);
	const curve = GltfWeightCurve.forWeightValues(mode, targetCount, times, values);
	if (!curve.ok) {
		cause = `weights output must hold ${targetCount} scalars per keyframe ` +
			`(three times that for CUBICSPLINE) at strictly increasing times: ` +
			`${curve.error.toString()}`;
		return Result.err(GltfError.CountMismatch);
	}
	return Result.ok({ sourceNode: node, curve: curve.value });
}

// Why the document cannot move what `pointer` names, "" when it can.
function pointerCause(
	root: JsonValue, named: string, pointer: GltfPointer | null, materials: Readonly<Span<GltfMaterial>>,
): string {
	if (pointer === null) { return `${named} names nothing that is animated here`; }
	return match (pointer.kind) {
		GltfPointerKind.Material | GltfPointerKind.Map =>
			pointer.index < materials.length && materials[pointer.index].physical !== null ? "" :
				`${named} moves a material: ${PHYSICAL_CAUSE}`,
		GltfPointerKind.Light =>
			pointer.index < countOf(fieldOf(fieldOf(fieldOf(root, "extensions"), LIGHTS), "lights")) ? "" :
				`${named} names no light of the document`,
		GltfPointerKind.NodeVisible =>
			pointer.index < countOf(arrayOf(root, "nodes")) ? "" : `${named} names no node of the document`,
	};
}

function pointerTrack(
	sampler: JsonValue, pointer: Readonly<GltfPointer>, accessors: JsonValue,
	ref buffers: Vec<GltfAccessorBuffer>, ref accessorViews: Vec<GltfAccessorView>,
): Result<GltfPointerTrack, GltfError> {
	const mode = try animationMode(fieldOf(sampler, "interpolation"));
	const visible: boolean = pointer.kind == GltfPointerKind.NodeVisible;
	if (visible && mode != GltfCurveMode.Step) { return Result.err(GltfError.Unsupported); }
	const components: int32 = pointer.componentsOf();
	const times = try animationValues(accessors, intField(sampler, "input", -1), 1, buffers, accessorViews);
	const values = try animationValues(accessors, intField(sampler, "output", -1), components,
		buffers, accessorViews, true, true, visible);
	const curve = GltfWeightCurve.forWeightValues(mode, components, times, values);
	if (!curve.ok) { return Result.err(GltfError.CountMismatch); }
	return Result.ok({ pointer: pointer, curve: curve.value });
}

function loadAnimations(
	root: JsonValue, accessors: JsonValue, nodeCount: int32,
	nodeTargets: Readonly<Span<int32>>,
	materials: Readonly<Span<GltfMaterial>>,
	pointersRequired: boolean,
	ref buffers: Vec<GltfAccessorBuffer>, ref accessorViews: Vec<GltfAccessorView>,
	ref cause: string,
): Result<Vec<GltfAnimation>, GltfError> {
	let clips: Vec<GltfAnimation> = [];
	const animations = arrayOf(root, "animations");
	for (let index = 0; index < countOf(animations); index++) {
		const animation = animations.at(index);
		const channels = arrayOf(animation, "channels");
		const samplers = arrayOf(animation, "samplers");
		const name = fieldOf(animation, "name");
		if (countOf(channels) < 1 || countOf(samplers) < 1 ||
			(!isNull(name) && name.kind != JsonKind.String)) {
			return Result.err(GltfError.Unsupported);
		}
		let clip: GltfAnimation = {
			name: isNull(name) ? "" : name.asString(), tracks: [], weightTracks: [],
			pointerTracks: [], leftOut: [],
		};
		for (let channelIndex = 0; channelIndex < countOf(channels); channelIndex++) {
			const channel = channels.at(channelIndex);
			const target = fieldOf(channel, "target");
			const samplerIndex: int32 = intField(channel, "sampler", -1);
			if (samplerIndex < 0 || samplerIndex >= countOf(samplers)) {
				return Result.err(GltfError.BadReference);
			}
			let node: int32 = intField(target, "node", -1);
			let pathName: string = stringField(target, "path");
			if (pathName == "pointer") {
				const named: string = pointerNameOf(target);
				const own = nodePointerOf(named);
				if (own === null) {
					const pointer = pointerOf(named);
					const why: string = clip.pointerTracks.some((each: GltfPointerTrack): boolean => each.pointer == pointer)
						? `two channels of one animation move ${named}` : pointerCause(root, named, pointer, materials);
					if (pointer === null || why != "") {
						if (pointersRequired) { cause = why; return Result.err(GltfError.Unsupported); }
						clip.leftOut.push(named);
						continue;
					}
					clip.pointerTracks.push(try pointerTrack(
						samplers.at(samplerIndex), pointer, accessors, buffers, accessorViews,
					));
					continue;
				}
				node = own.node;
				pathName = own.path;
			} else if (!hasField(target, "node")) {
				continue;
			}
			if (node < 0 || node >= nodeCount) { return Result.err(GltfError.BadReference); }
			if (pathName == "weights") {
				for (const previous of clip.weightTracks) {
					if (previous.sourceNode == node) {
						cause = "two weights channels of one animation target the same node";
						return Result.err(GltfError.Unsupported);
					}
				}
				const track = try weightTrack(samplers.at(samplerIndex), node, nodeTargets[node],
					accessors, buffers, accessorViews, cause);
				clip.weightTracks.push(track);
				continue;
			}
			const path = try animationPath(pathName);
			if (hasField(arrayOf(root, "nodes").at(node), "matrix")) {
				return Result.err(GltfError.Unsupported);
			}
			for (const previous of clip.tracks) {
				if (previous.sourceNode == node && previous.curve.path == path) {
					return Result.err(GltfError.Unsupported);
				}
			}
			const sampler = samplers.at(samplerIndex);
			const mode = try animationMode(fieldOf(sampler, "interpolation"));
			const times = try animationValues(accessors,
				intField(sampler, "input", -1), 1, buffers, accessorViews);
			const values = try animationValues(accessors,
				intField(sampler, "output", -1), path == GltfCurvePath.Rotation ? 4 : 3,
				buffers, accessorViews, false, path == GltfCurvePath.Rotation);
			const curve = GltfCurve.forValues(path, mode, times, values);
			if (!curve.ok) { return Result.err(GltfError.Unsupported); }
			clip.tracks.push({ sourceNode: node, curve: curve.value });
		}
		clips.push(move clip);
	}
	return Result.ok(move clips);
}

function vec3At(values: Readonly<Span<float64>>, i: int32): Vec3 {
	const at: int32 = i * 3;
	return vec3(values[at] as float32, values[at + 1] as float32, values[at + 2] as float32);
}

function isFiniteVec3(value: Vec3): boolean {
	return Number.isFinite(value.x) && Number.isFinite(value.y) && Number.isFinite(value.z);
}

function uvAt(values: Readonly<Span<float64>>, i: int32): Uv {
	const at: int32 = i * 2;
	return { u: values[at] as float32, v: values[at + 1] as float32 };
}

function primitivesOf(mesh: JsonValue): Result<JsonValue, GltfError> {
	const primitives: JsonValue = arrayOf(mesh, "primitives");
	if (isNull(primitives) || countOf(primitives) < 1) {
		return Result.err(GltfError.Unsupported);
	}
	return Result.ok(primitives);
}

// Where one glTF mesh's primitives sit in `GltfData.meshes`.
struct PrimitiveRun {
	names: Vec<string>;
	first: int32;
	count: int32;
	morph: int32;
}

// three.js createUniqueName (GLTFLoader.js:3810-3819): a name's first use is itself, later uses
// add `_1`, `_2`, counted over the whole file. Only mesh names take part here; three.js counts
// node names in the same table.
function uniqueName(repeats: Map<string, int32>, base: string): string {
	const previous = repeats.get(base);
	if (previous === null) {
		repeats.set(base, 0);
		return base;
	}
	const repeat: int32 = previous + 1;
	repeats.set(base, repeat);
	return `${base}_${repeat}`;
}

function identityTransform(): GltfTransform {
	return { position: vec3(0.0, 0.0, 0.0), rotation: identityQuat(), scale: vec3(1.0, 1.0, 1.0) };
}

// A node of a mesh with several primitives keeps its transform and children and gains one child
// per primitive ahead of them, named as three.js names a mesh's primitives (createUniqueName,
// GLTFLoader.js:3817): the mesh's name, then `_1`, `_2`. A mesh index with no run is left past
// the end of `meshes`, where validateGltfGraph refuses it as BadNode.
function placePrimitives(
	ref data: GltfData,
	runs: Readonly<Span<PrimitiveRun>>,
	first: int32,
): void {
	const meshCount: int32 = data.meshes.length as int32;
	for (let i = 0; i < first; i++) {
		const mesh: int32 = data.nodes[i].mesh;
		if (mesh < 0) { continue; }
		if (mesh >= (runs.length as int32)) {
			data.nodes[i].mesh = meshCount;
			continue;
		}
		const run: Readonly<PrimitiveRun> = runs[mesh];
		if (data.nodes[i].skin !== null) {
			for (let primitive = 0; primitive < run.count; primitive++) {
				data.nodes[i].skinMeshes.push(run.first + primitive);
			}
			data.nodes[i].mesh = NO_MESH;
			continue;
		}
		data.nodes[i].mesh = run.first;
		if (run.count == 1) { continue; }
		let children: Vec<int32> = [];
		for (let k = 0; k < run.count; k++) {
			children.push(data.nodes.length as int32);
			data.nodes.push({
				name: run.names[k],
				mesh: run.first + k,
				local: identityTransform(),
				children: [],
			});
		}
		for (const child of data.nodes[i].children) { children.push(child); }
		data.nodes[i].mesh = NO_MESH;
		data.nodes[i].children = children;
	}
}

const INSTANCING = "EXT_mesh_gpu_instancing";
const VARIANTS = "KHR_materials_variants";

// EXT_mesh_gpu_instancing: a node of its own per instance under the one that names them, which the
// renderer draws as the instances of one mesh (three.js 61de141 GLTFLoader.js:1801-1870 fills an
// InstancedMesh). A skinned or morphing mesh is drawn once, where its node stands.
function placeInstances(
	ref data: GltfData, nodes: JsonValue, accessors: JsonValue,
	ref buffers: Vec<GltfAccessorBuffer>, ref accessorViews: Vec<GltfAccessorView>, source: string,
): Result<void, GltfDiagnostic> {
	const written: int32 = data.nodes.length as int32;
	for (let i = 0; i < written; i++) {
		const extension: JsonValue = fieldOf(fieldOf(nodes.at(i), "extensions"), INSTANCING);
		const mesh: int32 = data.nodes[i].mesh;
		if (isNull(extension) || mesh < 0 || data.nodes[i].skin !== null || data.nodes[i].morph !== null) { continue; }
		const location: string = `$.nodes[${i}].extensions.${INSTANCING}`;
		let cause: string = "";
		let placed = instancesOf(fieldOf(extension, "attributes"), accessors, buffers, accessorViews, cause);
		if (!placed.ok) { return Result.err(gltfFailure(placed.error, source, location, data.nodes[i].name, cause)); }
		if (placed.value.length == 0) { continue; }
		data.nodes[i].mesh = NO_MESH;
		for (const local of placed.value) {
			if (local.scale.x * local.scale.y * local.scale.z == 0.0) { continue; }
			data.nodes[i].children.push(data.nodes.length as int32);
			data.nodes.push({ name: data.nodes[i].name, mesh: mesh, local: local, children: [] });
		}
	}
	return Result.ok(null);
}

function instancesOf(
	attributes: JsonValue, accessors: JsonValue,
	ref buffers: Vec<GltfAccessorBuffer>, ref accessorViews: Vec<GltfAccessorView>, ref cause: string,
): Result<Vec<GltfTransform>, GltfError> {
	const moves: Vec<float32> = try instanceValues(attributes, "TRANSLATION", 3, accessors, buffers, accessorViews);
	const turns: Vec<float32> = try instanceValues(attributes, "ROTATION", 4, accessors, buffers, accessorViews);
	const scales: Vec<float32> = try instanceValues(attributes, "SCALE", 3, accessors, buffers, accessorViews);
	const count: int32 = Math.max(Math.max(moves.length / 3, turns.length / 4), scales.length / 3) as int32;
	if ((moves.length != 0 && moves.length != count * 3) || (turns.length != 0 && turns.length != count * 4) ||
		(scales.length != 0 && scales.length != count * 3)) {
		cause = "TRANSLATION, ROTATION and SCALE hold different counts";
		return Result.err(GltfError.CountMismatch);
	}
	let placed: Vec<GltfTransform> = [];
	for (let i = 0; i < count; i++) {
		let local: GltfTransform = identityTransform();
		if (moves.length > 0) { local.position = vec3(moves[i * 3], moves[i * 3 + 1], moves[i * 3 + 2]); }
		if (scales.length > 0) { local.scale = vec3(scales[i * 3], scales[i * 3 + 1], scales[i * 3 + 2]); }
		if (turns.length > 0) {
			const turn = restTurn(turns[i * 4..i * 4 + 4]);
			if (turn === null) { cause = `ROTATION ${i} is not a unit quaternion`; return Result.err(GltfError.BadNode); }
			local.rotation = turn;
		}
		if (!isFiniteVec3(local.position) || !isFiniteVec3(local.scale)) { return Result.err(GltfError.OutOfRange); }
		placed.push(local);
	}
	return Result.ok(move placed);
}

function instanceValues(
	attributes: JsonValue, name: string, components: int32, accessors: JsonValue,
	ref buffers: Vec<GltfAccessorBuffer>, ref accessorViews: Vec<GltfAccessorView>,
): Result<Vec<float32>, GltfError> {
	if (!hasField(attributes, name)) { return Result.ok([]); }
	return animationValues(accessors, intField(attributes, name, -1), components, buffers, accessorViews, true, true);
}

// The front of a triangle under a mirroring node is its back, so such a node draws a copy whose
// triangles run the other way (PlayCanvas e8346e7 flips the cull mode per node instead,
// src/scene/mesh-instance.js flipFacesFactor). What an animation or the app mirrors later is not
// turned, nor a skin whose joints mirror.
function turnMirrored(ref data: GltfData): Result<void, GltfError> {
	let mirrors: Vec<boolean> = new Array(data.nodes.length as int32);
	let turned: Vec<int32> = [];
	for (const _mesh of data.meshes) { turned.push(-1); }
	let morphs: Vec<int32> = [];
	for (const _morph of data.morphs) { morphs.push(-1); }
	let done: Vec<boolean> = new Array(data.nodes.length as int32);
	let stack: Vec<int32> = [...data.sceneRoots];
	while (stack.length > 0) {
		const node: int32 = stack.pop() ?? -1;
		const scale: Vec3 = data.nodes[node].local.scale;
		if (scale.x * scale.y * scale.z < 0.0) { mirrors[node] = !mirrors[node]; }
		for (const child of data.nodes[node].children) {
			mirrors[child] = mirrors[node];
			stack.push(child);
		}
		if (!mirrors[node] || done[node]) { continue; }
		const morph = data.nodes[node].morph;
		if (morph !== null) {
			if (data.nodes[node].skin === null) { const _turned = try turnMorphNode(data, node, morph, morphs, done); }
			continue;
		}
		if (data.nodes[node].mesh >= 0) { data.nodes[node].mesh = try turnedMesh(data, turned, data.nodes[node].mesh); }
		for (let i = 0; i < data.nodes[node].variants.length; i++) {
			data.nodes[node].variants[i].mesh = try turnedMesh(data, turned, data.nodes[node].variants[i].mesh);
		}
	}
	return Result.ok(null);
}

function turnedMesh(ref data: GltfData, ref turned: Vec<int32>, mesh: int32): Result<int32, GltfError> {
	const material: int32 = data.meshMaterials[mesh];
	if (material != DEFAULT_MATERIAL && data.materials[material].lines) { return Result.ok(mesh); }
	if (mesh >= turned.length || turned[mesh] >= 0) { return Result.ok(mesh >= turned.length ? mesh : turned[mesh]); }
	turned[mesh] = data.meshes.length as int32;
	data.meshes.push(try turnedOver(data.meshes[mesh]));
	data.skinMeshes.push(null);
	data.meshMaterials.push(material);
	return Result.ok(turned[mesh]);
}

function turnedOver(mesh: Readonly<MeshData>): Result<MeshData, GltfError> {
	const corners: int32 = mesh.indexCount();
	let copy: MeshData = mesh.copy();
	copy.indices = [];
	copy.wideIndices = mesh.wideIndices !== null || mesh.vertexCount() > 65535 ? [] : null;
	for (let at = 0; at < (corners == 0 ? mesh.vertexCount() : corners); at += 3) {
		const a: int32 = corners == 0 ? at : mesh.indexAt(at) as int32;
		const b: int32 = corners == 0 ? at + 1 : mesh.indexAt(at + 1) as int32;
		const c: int32 = corners == 0 ? at + 2 : mesh.indexAt(at + 2) as int32;
		if (!addTriangle(copy, a, c, b).ok) { return Result.err(GltfError.MeshTooLarge); }
	}
	return Result.ok(move copy);
}

// The node's primitives are its own mesh or its children's (placePrimitives), and lie together.
function turnMorphNode(
	ref data: GltfData, node: int32, morph: int32, ref morphs: Vec<int32>, ref done: Vec<boolean>,
): Result<void, GltfError> {
	const first: int32 = data.morphs[morph].firstPrimitive;
	const count: int32 = data.morphs[morph].data.primitives.length as int32;
	if (morphs[morph] < 0) {
		const start: int32 = data.meshes.length as int32;
		let bases: Vec<MeshData> = [];
		for (let i = 0; i < count; i++) {
			bases.push(try turnedOver(data.meshes[first + i]));
			data.meshes.push(bases[i]);
			data.skinMeshes.push(null);
			data.meshMaterials.push(data.meshMaterials[first + i]);
		}
		const rebuilt = data.morphs[morph].data.rebased(bases);
		if (!rebuilt.ok) { return Result.err(GltfError.Unsupported); }
		morphs[morph] = data.morphs.length as int32;
		data.morphs.push({
			meshIndex: data.morphs[morph].meshIndex, firstPrimitive: start,
			targetCount: data.morphs[morph].targetCount, data: rebuilt.value,
			meshWeights: [...data.morphs[morph].meshWeights],
		});
	}
	const start: int32 = data.morphs[morphs[morph]].firstPrimitive;
	data.nodes[node].morph = morphs[morph] as (int32 | null);
	if (data.nodes[node].mesh >= 0) { data.nodes[node].mesh += start - first; }
	for (const child of data.nodes[node].children) {
		const mesh: int32 = data.nodes[child].mesh;
		if (data.nodes[child].morph !== null || mesh < first || mesh >= first + count) { continue; }
		data.nodes[child].mesh += start - first;
		done[child] = true;
	}
	return Result.ok(null);
}

function materialIndexOf(primitive: JsonValue, materialCount: int32): Result<int32, GltfError> {
	if (isNull(fieldOf(primitive, "material"))) { return Result.ok(DEFAULT_MATERIAL); }
	const index: int32 = intField(primitive, "material", INVALID_INT);
	if (index < 0 || index >= materialCount) { return Result.err(GltfError.BadReference); }
	return Result.ok(index);
}

// A normal or tangent stored as integers is a unit vector only to their precision, so it is
// normalized once decoded (KHR_mesh_quantization, "Encoding Quantized Data").
function unit(v: Vec3): Vec3 {
	const length: float32 = Math.sqrt(v.x * v.x + v.y * v.y + v.z * v.z) as float32;
	return length > 0.0 ? vec3(v.x / length, v.y / length, v.z / length) : v;
}

// As far from unit length as Khronos's validator lets a normal or a tangent be (glTF-Validator
// lib/src/errors.dart:35 @40a561dad).
const UNIT_TOLERANCE: float32 = 0.00674;

function isUnit(v: Vec3): boolean {
	return Math.abs(Math.sqrt(v.x * v.x + v.y * v.y + v.z * v.z) - 1.0) <= UNIT_TOLERANCE;
}

// glTF 2.0 §3.7.2.1 TANGENT: xyz a unit vector, w the bitangent's sign, +1 or -1.
function pushTangent(
	ref tangents: Vec<float32>,
	values: Readonly<Span<float64>>,
	i: int32,
	quantized: boolean,
): Result<void, GltfError> {
	const at: int32 = i * 4;
	const stored: Vec3 = vec3(
		values[at] as float32, values[at + 1] as float32, values[at + 2] as float32,
	);
	const direction: Vec3 = quantized ? unit(stored) : stored;
	const sign: float32 = values[at + 3] as float32;
	if (!isFiniteVec3(direction)) { return Result.err(GltfError.OutOfRange); }
	if (!isUnit(direction) || (sign != 1.0 && sign != -1.0)) {
		return Result.err(GltfError.Unsupported);
	}
	tangents.push(direction.x);
	tangents.push(direction.y);
	tangents.push(direction.z);
	tangents.push(sign);
	return Result.ok(null);
}

const MESHOPT_KHRONOS = "KHR_meshopt_compression";
const MESHOPT_VENDOR = "EXT_meshopt_compression";
const MESHOPT_CAUSE = "call useMeshopt() from src/void3d/meshopt before loading this file";

function isMeshopt(name: string): boolean { return name == MESHOPT_KHRONOS || name == MESHOPT_VENDOR; }

// What a view or a buffer says under either name, the Khronos one first; null when neither.
function meshoptOf(value: JsonValue): JsonValue {
	const extensions = fieldOf(value, "extensions");
	const khronos = fieldOf(extensions, MESHOPT_KHRONOS);
	return isNull(khronos) ? fieldOf(extensions, MESHOPT_VENDOR) : khronos;
}

function packedView(view: JsonValue, packed: JsonValue): Result<PackedView, string> {
	const mode = meshoptMode(stringField(packed, "mode"));
	if (mode === null) { return Result.err(`mode "${stringField(packed, "mode")}" is not known`); }
	const khronos = !isNull(fieldOf(fieldOf(view, "extensions"), MESHOPT_KHRONOS));
	const filter = meshoptFilter(stringField(packed, "filter"), khronos);
	if (filter === null) { return Result.err(`filter "${stringField(packed, "filter")}" is not known`); }
	return Result.ok({
		buffer: intField(packed, "buffer", -1), byteOffset: intField(packed, "byteOffset", 0),
		byteLength: intField(packed, "byteLength", -1), byteStride: intField(packed, "byteStride", -1),
		count: intField(packed, "count", -1), mode: mode, filter: filter,
	});
}

// Gives each packed view a buffer of its own that holds it decoded, as three.js and Babylon do per
// view (GLTFLoader.js:1660 @61de141, EXT_meshopt_compression.pure.ts:52-69 @dafb8b0), so the
// fallback buffer beside it is never read.
function unpackViews(
	views: JsonValue,
	source: string,
	ref buffers: Vec<GltfAccessorBuffer>,
	ref accessorViews: Vec<GltfAccessorView>,
	decode: MeshoptDecoder | null,
): Result<void, GltfDiagnostic> {
	if (decode === null) { return Result.ok(null); }
	const written: int32 = buffers.length as int32;
	let total: int64 = 0;
	for (let i = 0; i < countOf(views); i++) {
		const at: string = `$.bufferViews[${i}]`;
		const packed = meshoptOf(views.at(i));
		if (isNull(packed)) {
			if (accessorViews[i].byteOffset + accessorViews[i].byteLength > (buffers[accessorViews[i].buffer].bytes.length as int32)) {
				return Result.err(gltfFailure(GltfError.OutOfRange, source, at));
			}
			continue;
		}
		const read = packedView(views.at(i), packed);
		if (!read.ok) { return Result.err(gltfFailure(GltfError.Unsupported, source, at, "", read.error)); }
		const view: PackedView = read.value;
		if (view.buffer < 0 || view.buffer >= written) {
			return Result.err(gltfFailure(GltfError.BadReference, source, at));
		}
		const target: int32 = accessorViews[i].byteLength;
		const why = view.problem(buffers[view.buffer].bytes.length as int32, target, accessorViews[i].byteStride);
		if (why != "") { return Result.err(gltfFailure(GltfError.OutOfRange, source, at, "", why)); }
		total += target;
		if (total > MAX_UNPACKED_BYTES) {
			return Result.err(gltfFailure(GltfError.OutOfRange, source, at, "", "the document unpacks to more than 2 GiB"));
		}
		let decoded: Vec<uint8> = new Array(target);
		const bytes: Readonly<Span<uint8>> = buffers[view.buffer].bytes[view.byteOffset..view.byteOffset + view.byteLength];
		const done = decode(bytes, decoded, view.count, view.byteStride, view.mode, view.filter);
		if (!done.ok) {
			return Result.err(gltfFailure(GltfError.OutOfRange, source, at, "", `its meshopt stream is broken (${done.error.toString()})`));
		}
		buffers.push({ bytes: move decoded, byteLength: target });
		accessorViews[i].buffer = (buffers.length as int32) - 1;
		accessorViews[i].byteOffset = 0;
	}
	return Result.ok(null);
}

const MAX_UNPACKED_BYTES: int64 = 2147483647;

const DRACO = "KHR_draco_mesh_compression";
const DRACO_CAUSE = "call useDraco() from src/void3d/draco before loading this file";

function itemsOf(list: JsonValue): JsonValue[] { return list.kind == JsonKind.Array ? [...list.items] : []; }

// The document's accessors and views, with those of Draco primitives in place of what it says.
class Sources {
	accessors: JsonValue[];
	views: JsonValue[];
	total: int64 = 0;

	constructor(accessors: JsonValue, views: JsonValue) {
		this.accessors = itemsOf(accessors);
		this.views = itemsOf(views);
	}

	// Has accessor `index` read `bytes`.
	give(
		index: int32, sink bytes: Vec<uint8>, stride: int32 | null,
		ref buffers: Vec<GltfAccessorBuffer>, ref accessorViews: Vec<GltfAccessorView>,
	): void {
		const length: int32 = bytes.length as int32;
		const buffer: int32 = buffers.length as int32;
		this.total += length;
		this.accessors[index] = movedTo(this.accessors[index], this.views.length as int32);
		this.views.push(jsonObject(["buffer"], [jsonInt(buffer)]));
		accessorViews.push({ buffer: buffer, byteOffset: 0, byteLength: length, byteStride: stride, target: null });
		buffers.push({ bytes: move bytes, byteLength: length });
	}
}

function componentsOf(accessor: JsonValue): int32 {
	return match (stringField(accessor, "type")) {
		"SCALAR" => 1,
		"VEC2" => 2,
		"VEC3" => 3,
		"VEC4" => 4,
		_ => 0,
	};
}

// `accessor` reading the whole of view `view`.
function movedTo(accessor: JsonValue, view: int32): JsonValue {
	const keys: string[] = ["bufferView"];
	const values: JsonValue[] = [jsonInt(view)];
	if (accessor.kind != JsonKind.Object) { return accessor; }
	for (let i = 0; i < (accessor.keys.length as int32); i++) {
		if (accessor.keys[i] == "bufferView" || accessor.keys[i] == "byteOffset") { continue; }
		keys.push(accessor.keys[i]);
		values.push(accessor.values[i]);
	}
	return jsonObject(keys, values);
}

// The corners as an index accessor of `componentType` holds them; empty when one does not fit.
function indexBytes(indices: readonly int32[], componentType: int32): Vec<uint8> {
	const width: int32 = match (componentType) {
		COMPONENT_UNSIGNED_BYTE => 1,
		COMPONENT_UNSIGNED_SHORT => 2,
		COMPONENT_UNSIGNED_INT => 4,
		_ => 0,
	};
	let bytes: Vec<uint8> = [];
	for (const index of indices) {
		if (width < 4 && index >= 1 << (8 * width)) { return []; }
		for (let i: int32 = 0; i < width; i++) { bytes.push((index >> (8 * i)) as uint8); }
	}
	return bytes;
}

// Gives each accessor of a Draco primitive a view of its own that holds it unpacked, as three.js and
// Babylon hand the attributes of the stream to the primitive (GLTFLoader.js:1941-1996 @61de141,
// KHR_draco_mesh_compression.pure.ts:65-126 @dafb8b0). The document itself stays as it was read.
function unpackMeshes(
	meshes: JsonValue,
	accessors: JsonValue,
	views: JsonValue,
	source: string,
	ref buffers: Vec<GltfAccessorBuffer>,
	ref accessorViews: Vec<GltfAccessorView>,
	decode: DracoDecoder | null,
): Result<Sources, GltfDiagnostic> {
	const sources = new Sources(accessors, views);
	const read: Map<int32, DracoMesh> = new Map<int32, DracoMesh>();
	for (let m = 0; m < countOf(meshes); m++) {
		const primitives = arrayOf(meshes.at(m), "primitives");
		for (let p = 0; p < countOf(primitives); p++) {
			const primitive = primitives.at(p);
			const packed = fieldOf(fieldOf(primitive, "extensions"), DRACO);
			if (isNull(packed)) { continue; }
			const at: string = `$.meshes[${m}].primitives[${p}].extensions.${DRACO}`;
			const attributes = fieldOf(primitive, "attributes");
			const corners: int32 = intField(primitive, "indices", -1);
			const position: int32 = intField(attributes, "POSITION", -1);
			if (corners < 0 || corners >= countOf(accessors) || position < 0 || position >= countOf(accessors)) {
				return Result.err(gltfFailure(GltfError.BadReference, source, at, "", "the primitive names no POSITION or no indices"));
			}
			if (decode === null) {
				if (hasField(accessors.at(position), "bufferView")) { continue; }
				return Result.err(gltfFailure(GltfError.Unsupported, source, at, "", DRACO_CAUSE));
			}
			if (intField(primitive, "mode", 4) != 4) {
				return Result.err(gltfFailure(GltfError.Unsupported, source, at, "", "only a list of triangles is unpacked"));
			}
			const view: int32 = intField(packed, "bufferView", -1);
			if (view < 0 || view >= countOf(views)) { return Result.err(gltfFailure(GltfError.BadReference, source, at)); }
			const points: int32 = intField(accessors.at(position), "count", -1);
			const held = read.get(view);
			let mesh: DracoMesh;
			if (held !== null) {
				mesh = held;
			} else {
				const from: GltfAccessorView = accessorViews[view];
				const bytes: Readonly<Span<uint8>> = buffers[from.buffer].bytes[from.byteOffset..from.byteOffset + from.byteLength];
				const done = decode(bytes, intField(accessors.at(corners), "count", -1), points);
				if (!done.ok) {
					return Result.err(gltfFailure(GltfError.OutOfRange, source, at, "", `its Draco stream does not unpack: ${done.error}`));
				}
				mesh = done.value;
				read.set(view, mesh);
			}
			let indices = indexBytes(mesh.indices, intField(accessors.at(corners), "componentType", -1));
			if (indices.length == 0) {
				return Result.err(gltfFailure(GltfError.BadIndex, source, at, "", "its indices do not fit their accessor's componentType"));
			}
			sources.give(corners, move indices, null, buffers, accessorViews);
			const named = fieldOf(packed, "attributes");
			for (const name of (named.kind == JsonKind.Object ? named.keys : [])) {
				const accessor: int32 = intField(attributes, name, -1);
				const id: int32 = intField(named, name, -1);
				const values = mesh.attributes.find((each): boolean => each.id == id);
				if (accessor < 0 || accessor >= countOf(accessors) || values === undefined) {
					return Result.err(gltfFailure(GltfError.BadReference, source, at, "", `${name} is not in the stream and the primitive`));
				}
				const said = accessors.at(accessor);
				if (intField(said, "count", -1) != points || componentsOf(said) != values.components ||
					intField(said, "componentType", -1) != values.componentType) {
					return Result.err(gltfFailure(GltfError.CountMismatch, source, at, "",
						`${name} holds ${points} of ${values.components} components of type ${values.componentType}, and its accessor says otherwise`));
				}
				sources.give(accessor, [...values.bytes], (values.bytes.length as int32) / points, buffers, accessorViews);
			}
			if (sources.total > MAX_UNPACKED_BYTES) {
				return Result.err(gltfFailure(GltfError.OutOfRange, source, at, "", "the document unpacks to more than 2 GiB"));
			}
		}
	}
	return Result.ok(sources);
}

function readAccessorViews(
	views: JsonValue,
	buffers: Readonly<Span<GltfAccessorBuffer>>,
): Result<Vec<GltfAccessorView>, GltfError> {
	let result: Vec<GltfAccessorView> = [];
	for (let i = 0; i < countOf(views); i++) {
		const view: JsonValue = views.at(i);
		if (view === null || view.kind != JsonKind.Object) {
			return Result.err(GltfError.Unsupported);
		}
		const buffer: int32 = try checkedIntField(view, "buffer", -1);
		if (buffer < 0 || buffer >= (buffers.length as int32)) {
			return Result.err(GltfError.BadReference);
		}
		const bufferLength: int32 = buffers[buffer].byteLength;
		const offset: int32 = try checkedIntField(view, "byteOffset", 0);
		const length: int32 = try checkedIntField(view, "byteLength", -1);
		if (offset < 0 || length < 0 || offset > bufferLength || length > bufferLength - offset) {
			return Result.err(GltfError.OutOfRange);
		}
		result.push({
			buffer: buffer, byteOffset: offset, byteLength: length,
			byteStride: try optionalIntField(view, "byteStride"),
			target: try optionalIntField(view, "target"),
		});
	}
	return Result.ok(move result);
}

function accessorSource(
	accessors: JsonValue,
	index: int32,
	role: GltfAccessorRole = GltfAccessorRole.Attribute,
): Result<GltfAccessorSource, GltfError> {
	if (index < 0 || index >= countOf(accessors)) { return Result.err(GltfError.Unsupported); }
	const accessor: JsonValue = accessors.at(index);
	if (accessor === null || accessor.kind != JsonKind.Object) {
		return Result.err(GltfError.Unsupported);
	}
	const shape: JsonValue = fieldOf(accessor, "type");
	if (shape === null || shape.kind != JsonKind.String
		|| (shape.strVal != "SCALAR" && shape.strVal != "VEC2" && shape.strVal != "VEC3" &&
			shape.strVal != "VEC4" && shape.strVal != "MAT4")) {
		return Result.err(GltfError.Unsupported);
	}
	let normalized: boolean = false;
	if (hasField(accessor, "normalized")) {
		const value: JsonValue = fieldOf(accessor, "normalized");
		if (value === null || value.kind != JsonKind.Bool) {
			return Result.err(GltfError.Unsupported);
		}
		normalized = value.boolVal;
	}
	let sparse: GltfSparseSource | null = null;
	if (hasField(accessor, "sparse")) {
		const value: JsonValue = fieldOf(accessor, "sparse");
		if (value === null || value.kind != JsonKind.Object) {
			return Result.err(GltfError.Unsupported);
		}
		const indices: JsonValue = fieldOf(value, "indices");
		const replacements: JsonValue = fieldOf(value, "values");
		if (indices === null || indices.kind != JsonKind.Object
			|| replacements === null || replacements.kind != JsonKind.Object) {
			return Result.err(GltfError.Unsupported);
		}
		sparse = {
			count: try checkedIntField(value, "count", -1),
			indicesView: try checkedIntField(indices, "bufferView", -1),
			indicesByteOffset: try checkedIntField(indices, "byteOffset", 0),
			indicesComponentType: try checkedIntField(indices, "componentType", -1),
			valuesView: try checkedIntField(replacements, "bufferView", -1),
			valuesByteOffset: try checkedIntField(replacements, "byteOffset", 0),
		};
	}
	return Result.ok({
		bufferView: try optionalIntField(accessor, "bufferView"),
		byteOffset: try optionalIntField(accessor, "byteOffset"),
		componentType: try checkedIntField(accessor, "componentType", -1),
		shape: match (shape.strVal) {
			"SCALAR" => GltfAccessorShape.Scalar,
			"VEC2" => GltfAccessorShape.Vec2,
			"VEC3" => GltfAccessorShape.Vec3,
			"VEC4" => GltfAccessorShape.Vec4,
			_ => GltfAccessorShape.Mat4,
		},
		normalized: normalized, count: try checkedIntField(accessor, "count", -1),
		role: role, sparse: sparse,
	});
}

function loadSkins(
	root: JsonValue,
	accessors: JsonValue,
	nodeCount: int32,
	ref buffers: Vec<GltfAccessorBuffer>,
	ref accessorViews: Vec<GltfAccessorView>,
	source: string,
): Result<Vec<GltfSkin>, GltfDiagnostic> {
	const skins = arrayOf(root, "skins");
	let result: Vec<GltfSkin> = [];
	if (countOf(skins) == 0) { return Result.ok(move result); }
	let seen: Vec<int32> = [];
	for (let node = 0; node < nodeCount; node++) { seen.push(-1); }
	for (let index = 0; index < countOf(skins); index++) {
		const value = skins.at(index);
		const location: string = `$.skins[${index}]`;
		const name: string = sourceName(value);
		const joints = arrayOf(value, "joints");
		if (countOf(joints) < 1) {
			return Result.err(gltfFailure(GltfError.Unsupported, source, location + ".joints",
				name, "skin requires a nonempty joints array"));
		}
		const skeletonRead = optionalIntField(value, "skeleton");
		if (!skeletonRead.ok) {
			return Result.err(gltfFailure(skeletonRead.error, source, location + ".skeleton",
				name, "skeleton must be a node index"));
		}
		let skin: GltfSkin = {
			joints: [], inverseBindMatrices: [], skeleton: skeletonRead.value,
		};
		const skeleton = skin.skeleton;
		if (skeleton !== null && (skeleton < 0 || skeleton >= nodeCount)) {
			return Result.err(gltfFailure(GltfError.BadNode, source, location + ".skeleton",
				name, "skeleton references a missing node"));
		}
		for (let slot = 0; slot < countOf(joints); slot++) {
			const node: int32 = intValue(joints.at(slot));
			if (node < 0 || node >= nodeCount || seen[node] == index) {
				return Result.err(gltfFailure(GltfError.BadNode, source,
					location + `.joints[${slot}]`, name, "joint node is missing or duplicated"));
			}
			seen[node] = index;
			skin.joints.push(node);
		}
		if (!hasField(value, "inverseBindMatrices")) {
			for (let joint = 0; joint < skin.joints.length; joint++) {
				skin.inverseBindMatrices.push(identity());
			}
		} else {
			const matrixLocation: string = location + ".inverseBindMatrices";
			const indexRead = checkedIntField(value, "inverseBindMatrices", -1);
			if (!indexRead.ok) {
				return Result.err(gltfFailure(indexRead.error, source, matrixLocation, name));
			}
			const matrixRead = accessorSource(accessors, indexRead.value, GltfAccessorRole.Other);
			if (!matrixRead.ok) {
				return Result.err(gltfFailure(matrixRead.error, source, matrixLocation, name,
					"inverse bind matrices reference an invalid accessor"));
			}
			const matrices = matrixRead.value;
			if (matrices.shape != GltfAccessorShape.Mat4
				|| matrices.componentType != COMPONENT_FLOAT || matrices.normalized
				|| matrices.count < skin.joints.length) {
				return Result.err(gltfFailure(GltfError.Unsupported, source, matrixLocation, name,
					"inverse bind accessor must be float MAT4 with at least one row per joint"));
			}
			const decoded = GltfAccessorValues.decode(matrices, buffers, accessorViews);
			if (!decoded.ok) {
				return Result.err(gltfFailure(GltfError.Unsupported, source, matrixLocation,
					name, "inverse bind accessor: " + decoded.error.toString()));
			}
			const values = decoded.value.values;
			for (let joint = 0; joint < matrices.count; joint++) {
				const at: int32 = joint * 16;
				if (values[at + 3] != 0 || values[at + 7] != 0 || values[at + 11] != 0
					|| values[at + 15] != 1) {
					return Result.err(gltfFailure(GltfError.Unsupported, source, matrixLocation,
						name, `inverse bind matrix ${joint} must have affine row [0,0,0,1]`));
				}
				if (joint >= skin.joints.length) { continue; }
				skin.inverseBindMatrices.push({
					m11: values[at] as float32, m12: values[at + 1] as float32,
					m13: values[at + 2] as float32, m14: values[at + 3] as float32,
					m21: values[at + 4] as float32, m22: values[at + 5] as float32,
					m23: values[at + 6] as float32, m24: values[at + 7] as float32,
					m31: values[at + 8] as float32, m32: values[at + 9] as float32,
					m33: values[at + 10] as float32, m34: values[at + 11] as float32,
					m41: values[at + 12] as float32, m42: values[at + 13] as float32,
					m43: values[at + 14] as float32, m44: values[at + 15] as float32,
				});
			}
		}
		result.push(move skin);
	}
	return Result.ok(move result);
}

function loadSkinMesh(
	primitive: JsonValue,
	source: MeshData,
	vertexSources: Readonly<Span<int32>>,
	sourceCount: int32,
	accessors: JsonValue,
	ref buffers: Vec<GltfAccessorBuffer>,
	ref accessorViews: Vec<GltfAccessorView>,
): Result<GltfSkinMesh | null, GltfError> {
	const attributes = fieldOf(primitive, "attributes");
	if (attributes === null || attributes.kind != JsonKind.Object) {
		return Result.err(GltfError.Unsupported);
	}
	const hasJoints: boolean = hasField(attributes, "JOINTS_0");
	const hasWeights: boolean = hasField(attributes, "WEIGHTS_0");
	if (!hasJoints && !hasWeights) { return Result.ok(null); }
	if (!hasJoints || !hasWeights) { return Result.err(GltfError.Unsupported); }
	for (const name of attributes.keys) {
		if ((name.startsWith("JOINTS_") && name != "JOINTS_0")
			|| (name.startsWith("WEIGHTS_") && name != "WEIGHTS_0")) {
			return Result.err(GltfError.Unsupported);
		}
	}
	const joints = try accessorSource(accessors, try checkedIntField(attributes, "JOINTS_0", -1));
	const weights = try accessorSource(accessors, try checkedIntField(attributes, "WEIGHTS_0", -1));
	if (joints.count != sourceCount || weights.count != sourceCount) {
		return Result.err(GltfError.CountMismatch);
	}
	const read = SkinInfluences.readSkinInfluences(joints, weights, buffers, accessorViews, 65536);
	if (!read.ok) { return Result.err(GltfError.Unsupported); }
	let canonical: SkinInfluences = { joints: [], weights: [] };
	let sources: Vec<int32> = [];
	for (const vertex of vertexSources) {
		if (vertex < 0 || vertex >= sourceCount) { return Result.err(GltfError.OutOfRange); }
		sources.push(vertex);
		for (let slot = 0; slot < 4; slot++) {
			canonical.joints.push(read.value.joints[vertex * 4 + slot]);
			canonical.weights.push(read.value.weights[vertex * 4 + slot]);
		}
	}
	let jointCount: int32 = 1;
	for (const joint of canonical.joints) {
		if (joint >= jointCount) { jointCount = joint + 1; }
	}
	let topology: MeshData = source;
	if (topology.indexCount() == 0) {
		for (let corner = 0; corner < topology.vertexCount(); corner += 3) {
			const added = addTriangle(topology, corner, corner + 1, corner + 2);
			if (!added.ok) { return Result.err(GltfError.BadIndex); }
		}
	}
	const split = topology.wideIndices === null
		? SkinPartition.fromTriangles(canonical.joints, canonical.weights,
			topology.indices, jointCount)
		: SkinPartition.fromTriangles(canonical.joints, canonical.weights,
			topology.indices, jointCount, [], topology.wideIndices);
	if (!split.ok) { return Result.err(GltfError.Unsupported); }
	let mesh: MeshData = topology;
	mesh.indices = [];
	if (mesh.wideIndices !== null) { mesh.wideIndices = []; }
	for (const part of split.value.parts) {
		for (const triangle of part.triangles) {
			const corner: int32 = triangle * 3;
			const added = addTriangle(mesh, topology.indexAt(corner) as int32,
				topology.indexAt(corner + 1) as int32, topology.indexAt(corner + 2) as int32);
			if (!added.ok) { return Result.err(GltfError.BadIndex); }
		}
	}
	const added = addSkinAttributes(mesh, split.value.remappedJoints, canonical.weights);
	if (!added.ok) { return Result.err(GltfError.Unsupported); }
	const skin: GltfSkinMesh = {
		vertexSources: move sources,
		mesh: mesh, influences: canonical, partition: split.value,
	};
	return Result.ok(skin as (GltfSkinMesh | null));
}

// The component types KHR_mesh_quantization adds to a mesh's attributes; core glTF has the unsigned
// two for texture coordinates.
function isQuantized(this source: GltfAccessorSource): boolean {
	return source.componentType != COMPONENT_FLOAT && source.componentType != COMPONENT_UNSIGNED_INT;
}

function geometryAttribute(
	this source: GltfAccessorSource,
	shape: GltfAccessorShape,
	count: int32,
	views: JsonValue,
	ref buffers: Vec<GltfAccessorBuffer>,
	ref accessorViews: Vec<GltfAccessorView>,
): Result<GltfAccessorValues, GltfError> {
	const floats = source.componentType == COMPONENT_FLOAT && !source.normalized;
	if (source.shape != shape || (!floats && !source.isQuantized())) {
		return Result.err(GltfError.Unsupported);
	}
	if (source.count < 1) { return Result.err(GltfError.OutOfRange); }
	if (source.count != count) { return Result.err(GltfError.CountMismatch); }
	const dense = source.bufferView;
	if (dense !== null && (dense < 0 || dense >= countOf(views))) {
		return Result.err(GltfError.Unsupported);
	}
	let decoded = GltfAccessorValues.decode(source, buffers, accessorViews);
	if (!decoded.ok) {
		return Result.err(match (decoded.error) {
			GltfAccessorError.Bounds | GltfAccessorError.NonFinite | GltfAccessorError.Count =>
				GltfError.OutOfRange,
			_ => GltfError.Unsupported,
		});
	}
	return Result.ok(move decoded.value);
}

function loadMorphTargets(
	primitive: JsonValue,
	base: Readonly<MeshData>,
	original: int32,
	accessors: JsonValue,
	views: JsonValue,
	ref accessorBuffers: Vec<GltfAccessorBuffer>,
	ref accessorViews: Vec<GltfAccessorView>,
	generatesTangents: boolean,
	ref cause: string,
): Result<Vec<MorphTarget>, GltfError> {
	let result: Vec<MorphTarget> = [];
	const targets: JsonValue = fieldOf(primitive, "targets");
	if (isNull(targets)) { return Result.ok(move result); }
	if (targets.kind != JsonKind.Array || countOf(targets) < 1) {
		cause = "targets must be a nonempty array";
		return Result.err(GltfError.Unsupported);
	}
	const attributes: JsonValue = fieldOf(primitive, "attributes");
	if (generatesTangents && !hasField(attributes, "TANGENT")) {
		cause = "morph targets on a primitive whose tangents are generated need tangents " +
			"recomputed from each morphed position; supply a TANGENT attribute";
		return Result.err(GltfError.Unsupported);
	}
	for (let index = 0; index < countOf(targets); index++) {
		const target: JsonValue = targets.at(index);
		if (target === null || target.kind != JsonKind.Object || target.keys.length < 1) {
			cause = `morph target ${index} must be a nonempty object of accessors`;
			return Result.err(GltfError.Unsupported);
		}
		let morph: MorphTarget = { positions: [], normals: [], tangents: [] };
		for (const key of target.keys) {
			if (key != "POSITION" && key != "NORMAL" && key != "TANGENT") {
				cause = `morph target ${index} carries ${key}; only POSITION, NORMAL and TANGENT ` +
					"displacements are supported";
				return Result.err(GltfError.Unsupported);
			}
			if (!hasField(attributes, key)) {
				cause =
					`morph target ${index} displaces ${key}, which the primitive does not carry`;
				return Result.err(GltfError.BadReference);
			}
			const source = try accessorSource(accessors, try checkedIntField(target, key, -1));
			const decoded = try source.geometryAttribute(GltfAccessorShape.Vec3, original,
				views, accessorBuffers, accessorViews);
			let values: Vec<float32> = [];
			for (const value of decoded.values) { values.push(value as float32); }
			if (key == "POSITION") { morph.positions = move values; }
			else if (key == "NORMAL") { morph.normals = move values; }
			else if (base.hasTangents) { morph.tangents = move values; }
		}
		if (morph.positions.length == 0 && morph.normals.length == 0 &&
			morph.tangents.length == 0) {
			for (let at = 0; at < original * 3; at++) { morph.positions.push(0.0); }
		}
		result.push(move morph);
	}
	return Result.ok(move result);
}

function resolveMorphNodes(
	ref data: GltfData, runs: Readonly<Span<PrimitiveRun>>, source: string,
): Result<void, GltfDiagnostic> {
	for (let i = 0; i < data.nodes.length; i++) {
		const mesh: int32 = data.nodes[i].mesh;
		const morph: int32 = mesh >= 0 && mesh < (runs.length as int32) ? runs[mesh].morph : -1;
		const location: string = `$.nodes[${i}].weights`;
		if (morph < 0) {
			if (data.nodes[i].weights.length > 0) {
				return Result.err(gltfFailure(GltfError.BadNode, source, location,
					data.nodes[i].name, "node weights need a mesh with morph targets"));
			}
			continue;
		}
		const count: int32 = data.morphs[morph].targetCount;
		if (data.nodes[i].weights.length == 0) {
			for (const weight of data.morphs[morph].meshWeights) {
				data.nodes[i].weights.push(weight);
			}
		} else if (data.nodes[i].weights.length != count) {
			return Result.err(gltfFailure(GltfError.CountMismatch, source, location,
				data.nodes[i].name, `node weights hold ${data.nodes[i].weights.length} values ` +
				`for ${count} morph targets`));
		}
		data.nodes[i].morph = morph as (int32 | null);
	}
	return Result.ok(null);
}

// COLOR_0, or none.
function loadColours(
	attributes: JsonValue,
	count: int32,
	accessors: JsonValue,
	views: JsonValue,
	ref accessorBuffers: Vec<GltfAccessorBuffer>,
	ref accessorViews: Vec<GltfAccessorView>,
): Result<Vec<GltfLinearRgba>, GltfError> {
	if (!hasField(attributes, "COLOR_0")) { return Result.ok([]); }
	const source: GltfAccessorSource = try accessorSource(accessors,
		try checkedIntField(attributes, "COLOR_0", -1));
	if (source.count < 1) { return Result.err(GltfError.OutOfRange); }
	const denseView = source.bufferView;
	if (denseView !== null && (denseView < 0 || denseView >= countOf(views))) {
		return Result.err(GltfError.Unsupported);
	}
	const decoded = GltfColour.fromAccessor(source, accessorBuffers, accessorViews, count);
	if (!decoded.ok) {
		return Result.err(match (decoded.error) {
			GltfColourError.Count => GltfError.CountMismatch,
			GltfColourError.Bounds | GltfColourError.NonFinite => GltfError.OutOfRange,
			_ => GltfError.Unsupported,
		});
	}
	return Result.ok(decoded.value.values);
}

function lineModeOf(primitive: JsonValue): LineMode | null {
	return match (intField(primitive, "mode", 4)) {
		0 => LineMode.Points,
		1 => LineMode.Lines,
		2 => LineMode.Loop,
		3 => LineMode.Strip,
		_ => null,
	};
}

function loadLines(
	primitive: JsonValue,
	mode: LineMode,
	read: Readonly<MaterialRead>,
	accessors: JsonValue,
	views: JsonValue,
	ref accessorBuffers: Vec<GltfAccessorBuffer>,
	ref accessorViews: Vec<GltfAccessorView>,
	ref cause: string,
): Result<MeshData, GltfError> {
	const attributes: JsonValue = fieldOf(primitive, "attributes");
	if (hasField(primitive, "targets") || hasField(attributes, "JOINTS_0")) {
		cause = "a POINTS or LINES primitive is drawn without morph targets and without a skin";
		return Result.err(GltfError.Unsupported);
	}
	const source = try accessorSource(accessors, try checkedIntField(attributes, "POSITION", -1));
	const count: int32 = source.count;
	if (count < 1) { return Result.err(GltfError.OutOfRange); }
	const decoded = try source.geometryAttribute(GltfAccessorShape.Vec3, count, views, accessorBuffers, accessorViews);
	const colours: Vec<GltfLinearRgba> =
		try loadColours(attributes, count, accessors, views, accessorBuffers, accessorViews);
	let positions: Vec<Vec3> = [];
	let shown: Vec<Rgba> = [];
	for (let i = 0; i < count; i++) {
		positions.push(vec3At(decoded.values, i));
		if (!isFiniteVec3(positions[i])) { return Result.err(GltfError.OutOfRange); }
		const rgba: GltfLinearRgba = colours.length > 0
			? colours[i] : { red: 1.0, green: 1.0, blue: 1.0, alpha: 1.0 };
		shown.push({
			red: linearToSrgb(rgba.red * read.factor.red), green: linearToSrgb(rgba.green * read.factor.green),
			blue: linearToSrgb(rgba.blue * read.factor.blue),
			alpha: read.material.alphaMode == GltfAlphaMode.Blend ? rgba.alpha * read.factor.alpha : 1.0,
		});
	}
	let order: Vec<int32> = [];
	if (hasField(primitive, "indices")) {
		const named = try accessorSource(accessors,
			try checkedIntField(primitive, "indices", -1), GltfAccessorRole.Indices);
		const indices = GltfAccessorIndices.readIndices(named, accessorBuffers, accessorViews, count as uint32);
		if (!indices.ok) { return Result.err(indexError(indices.error)); }
		for (const index of indices.value.values) { order.push(index as int32); }
	} else {
		for (let i = 0; i < count; i++) { order.push(i); }
	}
	const mesh = lineMesh(mode, order, positions, shown);
	if (!mesh.ok) {
		return Result.err(mesh.error == LineMeshError.Count ? GltfError.CountMismatch : GltfError.MeshTooLarge);
	}
	return Result.ok(mesh.value);
}

function indexError(error: GltfAccessorError): GltfError {
	return match (error) {
		GltfAccessorError.Index => GltfError.BadIndex,
		GltfAccessorError.Bounds | GltfAccessorError.Count | GltfAccessorError.NonFinite => GltfError.OutOfRange,
		_ => GltfError.Unsupported,
	};
}

function loadMesh(
	primitive: JsonValue,
	read: Readonly<MaterialRead>,
	accessors: JsonValue,
	views: JsonValue,
	ref accessorBuffers: Vec<GltfAccessorBuffer>,
	ref accessorViews: Vec<GltfAccessorView>,
	ref vertexSources: Vec<int32>,
	ref sourceCount: int32,
): Result<MeshData, GltfError> {
	const mode: int32 = try checkedIntField(primitive, "mode", 4);
	const strip: boolean = mode == 5;
	const fan: boolean = mode == 6;
	const connected: boolean = strip || fan;
	if (mode != 4 && !connected) {
		return Result.err(GltfError.Unsupported);
	}
	const attributes: JsonValue = fieldOf(primitive, "attributes");
	if (isNull(attributes)) { return Result.err(GltfError.Unsupported); }
	const positionSource = try accessorSource(accessors,
		try checkedIntField(attributes, "POSITION", -1));
	const count = positionSource.count;
	if (count < 1) { return Result.err(GltfError.OutOfRange); }
	sourceCount = count;
	const physical = read.material.physical;
	const textured: boolean = physical !== null || read.material.texture != NO_TEXTURE_INDEX;
	let data: MeshData = textured ? MeshData.withUvs() : MeshData.empty();
	if (!data.hasRoomFor(count)) { return Result.err(GltfError.MeshTooLarge); }
	const positions = try positionSource.geometryAttribute(GltfAccessorShape.Vec3, count,
		views, accessorBuffers, accessorViews);
	const flat: boolean = !hasField(attributes, "NORMAL");
	let normalValues: Vec<float64> = [];
	let quantizedNormals: boolean = false;
	if (!flat) {
		const source = try accessorSource(accessors,
			try checkedIntField(attributes, "NORMAL", -1));
		let decoded = try source.geometryAttribute(GltfAccessorShape.Vec3, count,
			views, accessorBuffers, accessorViews);
		normalValues = move decoded.values;
		quantizedNormals = source.isQuantized();
	}
	const colors: Vec<GltfLinearRgba> =
		try loadColours(attributes, count, accessors, views, accessorBuffers, accessorViews);
	let uvValues: Vec<float64> = [];
	if (read.realUvs) {
		const set: string = `TEXCOORD_${read.uvSet}`;
		if (isNull(fieldOf(attributes, set))) {
			return Result.err(GltfError.MissingTexCoord);
		}
		const source = try accessorSource(accessors, try checkedIntField(attributes, set, -1));
		let decoded = try source.geometryAttribute(GltfAccessorShape.Vec2, count,
			views, accessorBuffers, accessorViews);
		uvValues = move decoded.values;
	}
	const maps = read.material.pbrMaps;
	const secondSet: boolean = physical !== null || (maps !== null && maps.occlusionUvB);
	const readsSecond: boolean = physical === null ? secondSet : physical.readsUvSet(1);
	let uvBValues: Vec<float64> = [];
	if (readsSecond) {
		if (isNull(fieldOf(attributes, "TEXCOORD_1"))) {
			return Result.err(GltfError.MissingTexCoord);
		}
		const source = try accessorSource(accessors,
			try checkedIntField(attributes, "TEXCOORD_1", -1));
		let decoded = try source.geometryAttribute(GltfAccessorShape.Vec2, count,
			views, accessorBuffers, accessorViews);
		uvBValues = move decoded.values;
	}
	const tangented: boolean = physical !== null || read.material.normalTexture != NO_TEXTURE_INDEX;
	// physicalShader.ms keeps the factor in its block, where a clip can move it.
	const factor: Rgba = physical === null ? read.factor : { red: 1.0, green: 1.0, blue: 1.0, alpha: 1.0 };
	let tangentValues: Vec<float64> = [];
	let quantizedTangents: boolean = false;
	if (tangented && !flat && !isNull(fieldOf(attributes, "TANGENT"))) {
		const source = try accessorSource(accessors,
			try checkedIntField(attributes, "TANGENT", -1));
		let decoded = try source.geometryAttribute(GltfAccessorShape.Vec4, count,
			views, accessorBuffers, accessorViews);
		tangentValues = move decoded.values;
		quantizedTangents = source.isQuantized();
	}
	let tangents: Vec<float32> = [];
	for (let i = 0; i < count; i++) {
		const position: Vec3 = vec3At(positions.values, i);
		const storedNormal: Vec3 = flat ? vec3(0.0, 0.0, 0.0) : vec3At(normalValues, i);
		const normal: Vec3 = quantizedNormals ? unit(storedNormal) : storedNormal;
		const rgba: GltfLinearRgba = colors.length > 0
			? colors[i] : { red: 1.0, green: 1.0, blue: 1.0, alpha: 1.0 };
		if (!isFiniteVec3(position) || !isFiniteVec3(normal)) {
			return Result.err(GltfError.OutOfRange);
		}
		const uv: Uv = read.realUvs ? uvAt(uvValues, i) : { u: 0.0, v: 0.0 };
		if (!Number.isFinite(uv.u) || !Number.isFinite(uv.v)) {
			return Result.err(GltfError.OutOfRange);
		}
		if (!flat && !isUnit(normal)) {
			return Result.err(GltfError.Unsupported);
		}
		// glTF's COLOR_0 and baseColorFactor are linear; the API's colours are gamma-encoded.
		const color: Rgba = {
			red: linearToSrgb(rgba.red * factor.red),
			green: linearToSrgb(rgba.green * factor.green),
			blue: linearToSrgb(rgba.blue * factor.blue),
			alpha: read.material.alphaMode == GltfAlphaMode.Opaque
				? 1.0
				: rgba.alpha * factor.alpha,
		};
		const added: Result<int32, MeshError> = textured
			? addTexturedVertex(data, position, normal, uv, color)
			: addVertex(data, position, normal, color);
		if (!added.ok) { return Result.err(GltfError.MeshTooLarge); }
		if (tangentValues.length > 0) {
			const _tangent = try pushTangent(tangents, tangentValues, i, quantizedTangents);
		}
	}
	if (!hasField(primitive, "indices")) {
		if (connected ? count < 3 : count % 3 != 0) { return Result.err(GltfError.CountMismatch); }
		if (connected) {
			for (let t = 0; t < count - 2; t++) {
				const odd: int32 = strip ? t % 2 : 0;
				const tri = addTriangle(data, fan ? t + 1 : t + odd,
					fan ? t + 2 : t + 1 - odd, fan ? 0 : t + 2);
				if (!tri.ok) { return Result.err(GltfError.BadIndex); }
			}
		}
	} else {
		const source = try accessorSource(accessors,
			try checkedIntField(primitive, "indices", -1), GltfAccessorRole.Indices);
		if (connected && source.count > 0x7fffffff / 3 + 2) {
			return Result.err(GltfError.MeshTooLarge);
		}
		const indices = GltfAccessorIndices.readIndices(source, accessorBuffers, accessorViews,
			count as uint32);
		if (!indices.ok) { return Result.err(indexError(indices.error)); }
		const corners: int32 = indices.value.values.length as int32;
		if (connected ? corners < 3 : corners % 3 != 0) {
			return Result.err(GltfError.CountMismatch);
		}
		if (source.componentType == COMPONENT_UNSIGNED_INT) { data.wideIndices = []; }
		const step: int32 = connected ? 1 : 3;
		for (let t = 0; t < corners - 2; t += step) {
			const odd: int32 = strip ? t % 2 : 0;
			const a: int32 = fan ? t + 1 : t + odd;
			const b: int32 = fan ? t + 2 : t + 1 - odd;
			const c: int32 = fan ? 0 : t + 2;
			const tri = addTriangle(data, indices.value.values[a] as int32,
				indices.value.values[b] as int32, indices.value.values[c] as int32);
			if (!tri.ok) { return Result.err(GltfError.BadIndex); }
		}
	}
	if (flat) {
		if (!duplicateVertices(data, vertexSources).ok || !recomputeNormals(data).ok) {
			return Result.err(GltfError.MeshTooLarge);
		}
	} else {
		for (let i = 0; i < count; i++) { vertexSources.push(i); }
	}
	if (physical !== null && tangentValues.length == 0) {
		// A tangent of 0 has physicalShader.ms take the frame from the uvs' derivatives, as three.js does.
		for (let i = 0; i < data.vertexCount() * 4; i++) { tangents.push(0.0); }
		if (!addGivenTangents(data, tangents).ok) { return Result.err(GltfError.Unsupported); }
	} else if (tangented) {
		let appended: Vec<int32> = [];
		const closed: Result<int32, MeshError> =
			tangentValues.length > 0 ? addGivenTangents(data, tangents) :
				addTangentsWithSources(data, appended);
		if (!closed.ok) { return Result.err(GltfError.Unsupported); }
		for (const vertex of appended) { vertexSources.push(vertexSources[vertex]); }
	}
	if (secondSet) {
		let uvB: Vec<float32> = [];
		for (const source of vertexSources) {
			const uv: Uv = readsSecond ? uvAt(uvBValues, source) : { u: 0.0, v: 0.0 };
			uvB.push(uv.u);
			uvB.push(uv.v);
		}
		const carried: Result<int32, MeshError> = addUvB(data, uvB);
		if (!carried.ok) {
			return Result.err(carried.error == MeshError.UvRange
				? GltfError.OutOfRange : GltfError.MeshTooLarge);
		}
	}
	return Result.ok(data);
}

const MATRIX_ROUNDTRIP_TOLERANCE: float32 = 0.00001;

function matrixTransform(value: JsonValue): Result<GltfTransform, GltfError> {
	if (value === null || value.kind != JsonKind.Array || countOf(value) != 16) {
		return Result.err(GltfError.Unsupported);
	}
	let values: Vec<float32> = [];
	for (let i = 0; i < 16; i++) { values.push(try numberAt(value, i)); }
	const matrix: Mat4 = {
		m11: values[0], m12: values[1], m13: values[2], m14: values[3],
		m21: values[4], m22: values[5], m23: values[6], m24: values[7],
		m31: values[8], m32: values[9], m33: values[10], m34: values[11],
		m41: values[12], m42: values[13], m43: values[14], m44: values[15],
	};
	const parts = matrix.decomposed();
	if (!parts.ok) { return Result.err(GltfError.Unsupported); }
	const local: Transform = parts.value;
	const scales: Vec3 = local.scale;
	let rebuilt: Vec<float32> = new Array(16);
	local.rotation.toMatrix().writeTo(rebuilt, 0);
	const axisScales: float32[] = [scales.x, scales.y, scales.z];
	for (let axis = 0; axis < 3; axis++) {
		const scale: float32 = axisScales[axis];
		for (let component = 0; component < 3; component++) {
			const at: int32 = axis * 4 + component;
			if (!Number.isFinite(rebuilt[at]) ||
				Math.abs(rebuilt[at] - values[at] / scale) > MATRIX_ROUNDTRIP_TOLERANCE) {
				return Result.err(GltfError.Unsupported);
			}
		}
	}
	return Result.ok({
		position: local.position, rotation: local.rotation, scale: scales,
	});
}

function weightsField(owner: JsonValue): Result<Vec<float32>, GltfError> {
	let weights: Vec<float32> = [];
	const field: JsonValue = fieldOf(owner, "weights");
	if (isNull(field)) { return Result.ok(move weights); }
	if (field.kind != JsonKind.Array || countOf(field) < 1) {
		return Result.err(GltfError.Unsupported);
	}
	for (let i = 0; i < countOf(field); i++) { weights.push(try numberAt(field, i)); }
	return Result.ok(move weights);
}

// A rotation under a key's rule, so a pose blends with the node's rest: one that rounding moved is
// normalised, and one further off is null.
function restTurn(turn: Readonly<Span<float32>>): Quat | null {
	const curve = GltfCurve.forValues(GltfCurvePath.Rotation, GltfCurveMode.Step, [0.0], turn);
	if (!curve.ok) { return null; }
	const unitTurn: Readonly<Span<float32>> = curve.value.values;
	return { x: unitTurn[0], y: unitTurn[1], z: unitTurn[2], w: unitTurn[3] };
}

// KHR_node_visibility's flag, true when the node does not carry it.
function visibleOf(node: JsonValue): Result<boolean, GltfError> {
	const extension: JsonValue = fieldOf(fieldOf(node, "extensions"), "KHR_node_visibility");
	if (!hasField(extension, "visible")) { return Result.ok(true); }
	const visible: JsonValue = fieldOf(extension, "visible");
	if (visible.kind != JsonKind.Bool) { return Result.err(GltfError.Unsupported); }
	return Result.ok(visible.boolVal);
}

function lightOf(
	node: JsonValue, lights: Readonly<Span<GltfLight>>, ref cause: string,
): Result<GltfLight | null, GltfError> {
	const extension: JsonValue = fieldOf(fieldOf(node, "extensions"), LIGHTS);
	if (!hasField(extension, "light")) { return Result.ok(null); }
	const index: int32 = intValue(fieldOf(extension, "light"));
	if (index < 0 || index >= lights.length) {
		cause = `light ${index} is not one of the document's ${lights.length}`;
		return Result.err(GltfError.BadReference);
	}
	return Result.ok(lights[index] as (GltfLight | null));
}

function loadNode(
	node: JsonValue, lights: Readonly<Span<GltfLight>>, ref cause: string,
): Result<GltfNode, GltfError> {
	if (node === null || node.kind != JsonKind.Object) {
		return Result.err(GltfError.Unsupported);
	}
	const nodeWeights = try weightsField(node);
	const hasMatrix: boolean = hasField(node, "matrix");
	if (hasMatrix && (hasField(node, "translation") || hasField(node, "rotation") ||
		hasField(node, "scale"))) {
		return Result.err(GltfError.Unsupported);
	}
	let local: GltfTransform = identityTransform();
	if (hasMatrix) { local = try matrixTransform(fieldOf(node, "matrix")); }
	const translation: JsonValue = fieldOf(node, "translation");
	if (!isNull(translation)) {
		if (translation.kind != JsonKind.Array || countOf(translation) != 3) {
			return Result.err(GltfError.Unsupported);
		}
		const x: float32 = try numberAt(translation, 0);
		const y: float32 = try numberAt(translation, 1);
		const z: float32 = try numberAt(translation, 2);
		local.position = vec3(x, y, z);
	}
	const rotation: JsonValue = fieldOf(node, "rotation");
	if (!isNull(rotation)) {
		if (rotation.kind != JsonKind.Array || countOf(rotation) != 4) {
			return Result.err(GltfError.Unsupported);
		}
		const x: float32 = try numberAt(rotation, 0);
		const y: float32 = try numberAt(rotation, 1);
		const z: float32 = try numberAt(rotation, 2);
		const w: float32 = try numberAt(rotation, 3);
		const rest = restTurn([x, y, z, w]);
		if (rest === null) {
			cause = `rotation [${x}, ${y}, ${z}, ${w}] is not a unit quaternion`;
			return Result.err(GltfError.BadNode);
		}
		local.rotation = rest;
	}
	const scale: JsonValue = fieldOf(node, "scale");
	if (!isNull(scale)) {
		if (scale.kind != JsonKind.Array || countOf(scale) != 3) {
			return Result.err(GltfError.Unsupported);
		}
		const x: float32 = try numberAt(scale, 0);
		const y: float32 = try numberAt(scale, 1);
		const z: float32 = try numberAt(scale, 2);
		const determinant: float32 = x * y * z;
		if (!Number.isFinite(determinant) || determinant == 0.0) {
			cause = `scale [${x}, ${y}, ${z}] has no inverse`;
			return Result.err(GltfError.BadNode);
		}
		local.scale = vec3(x, y, z);
	}
	let children: Vec<int32> = [];
	const childField: JsonValue = fieldOf(node, "children");
	if (!isNull(childField)) {
		if (childField.kind != JsonKind.Array) {
			return Result.err(GltfError.Unsupported);
		}
		const childCount: int32 = countOf(childField);
		for (let i = 0; i < childCount; i++) {
			const childIndex: int32 = intValue(at(childField, i));
			if (childIndex < 0) {
				return Result.err(GltfError.Unsupported);
			}
			children.push(childIndex);
		}
	}
	const nameField: JsonValue = fieldOf(node, "name");
	if (!isNull(nameField) && nameField.kind != JsonKind.String) {
		return Result.err(GltfError.Unsupported);
	}
	const meshField: JsonValue = fieldOf(node, "mesh");
	let mesh: int32 = NO_MESH;
	if (!isNull(meshField)) {
		mesh = intValue(meshField);
		if (mesh < 0) { return Result.err(GltfError.Unsupported); }
	}
	return Result.ok({
		name: isNull(nameField) ? "" : nameField.asString(),
		hidden: !(try visibleOf(node)), light: try lightOf(node, lights, cause), variants: [],
		mesh: mesh,
		skin: try optionalIntField(node, "skin"), skinMeshes: [],
		morph: null, weights: move nodeWeights,
		local: local,
		children: children,
	});
}

function filterBase(code: int32): int32 | null {
	return match (code) {
		FILTER_NEAREST | FILTER_NEAREST_MIPMAP_NEAREST
			| FILTER_NEAREST_MIPMAP_LINEAR => FILTER_NEAREST,
		FILTER_LINEAR | FILTER_LINEAR_MIPMAP_NEAREST
			| FILTER_LINEAR_MIPMAP_LINEAR => FILTER_LINEAR,
		_ => null,
	};
}

function wrapOf(code: int32): Wrap | null {
	return match (code) {
		WRAP_CLAMP_TO_EDGE => Wrap.Clamp,
		WRAP_REPEAT => Wrap.Repeat,
		WRAP_MIRRORED_REPEAT => Wrap.Mirror,
		_ => null,
	};
}

// three 61de141 GLTFLoader.js:3380: a sampler that names no minFilter reads trilinear mips.
function mipFilterOf(code: int32): TextureMipFilter {
	return match (code) {
		FILTER_NEAREST | FILTER_LINEAR => TextureMipFilter.None,
		FILTER_NEAREST_MIPMAP_NEAREST | FILTER_LINEAR_MIPMAP_NEAREST => TextureMipFilter.Nearest,
		_ => TextureMipFilter.Linear,
	};
}

function filterMode(code: int32): FilterMode {
	return code == FILTER_NEAREST ? FilterMode.Nearest : FilterMode.Linear;
}

function loadSampler(sampler: JsonValue): Result<Sampling, GltfError> {
	if (sampler === null || sampler.kind != JsonKind.Object) {
		return Result.err(GltfError.UnsupportedSampler);
	}
	const magField: JsonValue = fieldOf(sampler, "magFilter");
	const minField: JsonValue = fieldOf(sampler, "minFilter");
	const mag: int32 = isNull(magField) ? FILTER_LINEAR : intValue(magField);
	const min: int32 | null = isNull(minField) ? mag : filterBase(intValue(minField));
	if (mag != FILTER_NEAREST && mag != FILTER_LINEAR) {
		return Result.err(GltfError.UnsupportedSampler);
	}
	if (min === null) { return Result.err(GltfError.UnsupportedSampler); }
	const wrapS: Wrap | null = wrapOf(intField(sampler, "wrapS", WRAP_REPEAT));
	const wrapT: Wrap | null = wrapOf(intField(sampler, "wrapT", WRAP_REPEAT));
	if (wrapS === null || wrapT === null) {
		return Result.err(GltfError.UnsupportedSampler);
	}
	const out: Sampling = {
		filter: filterMode(isNull(magField) ? min : mag),
		minFilter: isNull(magField) || min == mag ? null : filterMode(min),
		wrap: wrapS,
		wrapV: wrapT == wrapS ? null : wrapT,
		mipFilter: isNull(minField) ? TextureMipFilter.Linear : mipFilterOf(intValue(minField)),
	};
	return Result.ok(out);
}

const BASIS_TEXTURES = "KHR_texture_basisu";
const BASIS_CAUSE = "Basis Universal textures are drawn by loadGltfFile alone; give the texture a PNG, JPEG or WebP source to read it here";
const BLOCKS_CAUSE = "a KTX2 image is drawn from a file of its own or from inside the .glb, opened by loadGltfFile";

function formatForMime(mime: string): Result<ImageFormat, GltfError> {
	return match (mime) {
		"image/png" => Result.ok(ImageFormat.Png),
		"image/jpeg" => Result.ok(ImageFormat.Jpeg),
		"image/webp" => Result.ok(ImageFormat.Webp),
		"image/ktx2" => Result.ok(ImageFormat.Ktx2),
		_ => Result.err(GltfError.BadImage),
	};
}

function loadInlineImage(uri: string, image: JsonValue): Result<ImageView, GltfError> {
	const comma: int32 = uri.indexOf(",") as int32;
	if (comma < 5) { return Result.err(GltfError.BadImage); }
	const header: string = uri.substring(5, comma);
	if (!header.endsWith(";base64")) { return Result.err(GltfError.Unsupported); }
	const format: ImageFormat = try formatForMime(header.substring(0, header.length - 7));
	if (hasField(image, "mimeType")) {
		const declared: ImageFormat = try formatForMime(fieldOf(image, "mimeType").asString());
		if (declared != format) { return Result.err(GltfError.BadImage); }
	}
	let inlineBytes: Vec<uint8> = try base64Bytes(uri.substring(comma + 1), GltfError.BadImage);
	const count: int32 = inlineBytes.length as int32;
	return Result.ok({
		buffer: -1, offset: 0, length: count, format: format, inlineBytes: move inlineBytes, uri: uri,
	});
}

function fileImage(
	files: Readonly<Span<GltfFile>>, uri: string, image: JsonValue,
): Result<ImageView, GltfError> {
	let bytes: Vec<uint8> = try fileBytes(files, uri);
	const sniffed: Result<ImageFormat, ImageError> = imageFormatOf(bytes);
	if (!sniffed.ok) { return Result.err(GltfError.BadImage); }
	const format: ImageFormat = sniffed.value;
	if (hasField(image, "mimeType")) {
		const declared: ImageFormat = try formatForMime(fieldOf(image, "mimeType").asString());
		if (declared != format) { return Result.err(GltfError.BadImage); }
	}
	const count: int32 = bytes.length as int32;
	return Result.ok({
		buffer: -1, offset: 0, length: count, format: format, inlineBytes: move bytes, uri: uri,
	});
}

// A buffer embedded as a data: URI, in the two media types Bevy's `load_buffers` takes.
function inlineBuffer(uri: string): Result<Vec<uint8>, GltfError> {
	const comma: int32 = uri.indexOf(",") as int32;
	if (comma < 5) { return Result.err(GltfError.Unsupported); }
	const header: string = uri.substring(5, comma);
	if (header != "application/octet-stream;base64" && header != "application/gltf-buffer;base64") {
		return Result.err(GltfError.Unsupported);
	}
	return base64Bytes(uri.substring(comma + 1), GltfError.Unsupported);
}

// A buffer that only stands in for packed views where no decoder is.
function isFallback(buffer: JsonValue): boolean {
	const field = fieldOf(meshoptOf(buffer), "fallback");
	return field.kind == JsonKind.Bool && field.boolVal;
}

function loadBuffer(
	info: JsonValue,
	index: int32,
	fromGlb: boolean,
	supplied: Readonly<Span<uint8>>,
	source: string,
	inputs: Readonly<GltfInputs>,
): Result<GltfAccessorBuffer, GltfDiagnostic> {
	const files = inputs.files;
	const path: string = `$.buffers[${index}]`;
	const uri: JsonValue = fieldOf(info, "uri");
	if (isFallback(info)) {
		if (inputs.meshopt !== null) {
			return Result.ok({ bytes: [], byteLength: intField(info, "byteLength", -1) });
		}
		if (isNull(uri)) { return Result.err(gltfFailure(GltfError.Unsupported, source, path, "", MESHOPT_CAUSE)); }
	}
	const embedded: boolean =
		!isNull(uri) && uri.kind == JsonKind.String && uri.strVal.startsWith("data:");
	let bytes: Vec<uint8> = [];
	if (embedded) {
		if (index == 0 && supplied.length > 0) {
			return Result.err(gltfFailure(GltfError.Unsupported, source, `${path}.uri`,
				"", "a buffer embedded as a data: URI takes no supplied bytes"));
		}
		const decoded = inlineBuffer(uri.strVal);
		if (!decoded.ok) {
			return Result.err(gltfFailure(decoded.error, source, `${path}.uri`, "",
				"a data: URI buffer is base64 application/octet-stream or gltf-buffer"));
		}
		bytes = move decoded.value;
	} else if (!isNull(uri) && (index > 0 || fromGlb || supplied.length == 0) && files !== null) {
		if (uri.kind != JsonKind.String) {
			return Result.err(gltfFailure(GltfError.Unsupported, source, `${path}.uri`));
		}
		const read = fileBytes(files, uri.strVal);
		if (!read.ok) {
			return Result.err(gltfFailure(read.error, source, `${path}.uri`, uri.strVal));
		}
		bytes = move read.value;
	} else if (index > 0) {
		return Result.err(gltfFailure(GltfError.BufferByUri, source, `${path}.uri`));
	} else if (fromGlb && !isNull(uri)) {
		return Result.err(gltfFailure(GltfError.Unsupported, source, `${path}.uri`));
	} else {
		bytes = new Array(supplied.length);
		for (let i = 0; i < supplied.length; i++) { bytes[i] = supplied[i]; }
	}
	const declared: int32 = intField(info, "byteLength", -1);
	if (declared < 0 || declared > (bytes.length as int32)) {
		return Result.err(gltfFailure(GltfError.OutOfRange, source, `${path}.byteLength`));
	}
	return Result.ok({ bytes: move bytes, byteLength: declared });
}

function base64Bytes(payload: string, malformed: GltfError): Result<Vec<uint8>, GltfError> {
	const chars: int64 = payload.length as int64;
	if (chars > 2147483647) { return Result.err(GltfError.OutOfRange); }
	if (chars == 0 || chars % 4 != 0) { return Result.err(malformed); }
	const padding: int32 = payload.endsWith("==") ? 2 : (payload.endsWith("=") ? 1 : 0);
	const contentChars: int32 = (chars as int32) - padding;
	for (let i = 0; i < contentChars; i++) {
		const code: int32 = payload.charCodeAt(i) as int32;
		if (!((code >= 65 && code <= 90) || (code >= 97 && code <= 122)
			|| (code >= 48 && code <= 57) || code == 43 || code == 47)) {
			return Result.err(malformed);
		}
	}
	const count: int32 = ((chars / 4) * 3) as int32 - padding;
	const decoded = Buffer.fromString(payload, "base64");
	if (decoded.toStringEncoded("base64", 0.0, count as float64) != payload) {
		return Result.err(malformed);
	}
	let bytes: Vec<uint8> = new Array(count);
	for (let i = 0; i < count; i++) {
		bytes[i] = decoded.readUInt8(i as float64) as uint8;
	}
	return Result.ok(move bytes);
}

function loadImageView(
	image: JsonValue,
	accessorViews: Readonly<Span<GltfAccessorView>>,
	inputs: Readonly<GltfInputs>,
): Result<ImageView, GltfError> {
	const files = inputs.files;
	if (image === null || image.kind != JsonKind.Object) {
		return Result.err(GltfError.Unsupported);
	}
	if (hasField(image, "uri")) {
		if (hasField(image, "bufferView")) { return Result.err(GltfError.Unsupported); }
		const uri: JsonValue = fieldOf(image, "uri");
		if (uri === null || uri.kind != JsonKind.String) { return Result.err(GltfError.BadImage); }
		if (uri.strVal.startsWith("data:")) { return loadInlineImage(uri.strVal, image); }
		if (inputs.images != GltfImages.Decoded) {
			return Result.ok({
				buffer: -1, offset: 0, length: 0, format: ImageFormat.Png, inlineBytes: [],
				uri: uri.strVal,
			});
		}
		if (files === null) { return Result.err(GltfError.ImageByUri); }
		return fileImage(files, uri.strVal, image);
	}
	const viewIndex: int32 = intField(image, "bufferView", INVALID_INT);
	if (viewIndex < 0 || viewIndex >= (accessorViews.length as int32)) {
		return Result.err(GltfError.BadReference);
	}
	const format: ImageFormat = try formatForMime(fieldOf(image, "mimeType").asString());
	const view: GltfAccessorView = accessorViews[viewIndex];
	if (view.byteStride !== null) { return Result.err(GltfError.Unsupported); }
	if (view.byteLength <= 0) { return Result.err(GltfError.OutOfRange); }
	const out: ImageView = {
		buffer: view.buffer, offset: view.byteOffset, length: view.byteLength,
		format: format, inlineBytes: [], uri: "",
	};
	return Result.ok(out);
}

// The images a caller opens lie in a file of their own, in the .glb's binary chunk, or in a data: URI.
function leaves(images: GltfImages, image: GltfImageSource, fromGlb: boolean): boolean {
	if (images == GltfImages.Decoded) { return false; }
	if (image.uri.startsWith("data:")) { return images == GltfImages.Left; }
	return image.uri != "" || (fromGlb && image.buffer == 0);
}

function readImage(
	image: JsonValue,
	index: int32,
	named: ImageView,
	buffers: Readonly<Span<GltfAccessorBuffer>>,
	images: GltfImages,
	fromGlb: boolean,
): Result<ImageRead, GltfError> {
	const source: GltfImageSource = {
		index: index, uri: named.uri, buffer: named.buffer, offset: named.offset, length: named.length,
		mime: hasField(image, "mimeType") ? fieldOf(image, "mimeType").asString() : "",
	};
	if (leaves(images, source, fromGlb)) { return Result.ok({ left: source, pixels: { pixels: [], width: 0, height: 0 } }); }
	return Result.ok({ left: null, pixels: try decodeView(named, buffers) });
}

function decodeView(
	view: ImageView,
	buffers: Readonly<Span<GltfAccessorBuffer>>,
): Result<Pixels, GltfError> {
	const bytes: Readonly<Span<uint8>> = view.inlineBytes.length > 0
		? view.inlineBytes
		: buffers[view.buffer].bytes[view.offset..view.offset + view.length];
	const format: Result<ImageFormat, ImageError> = imageFormatOf(bytes);
	if (!format.ok || format.value != view.format) { return Result.err(GltfError.BadImage); }
	if (format.value == ImageFormat.Ktx2) { return Result.err(GltfError.Unsupported); }
	const decoded: Result<Pixels, ImageError> = decodeImage(bytes);
	if (!decoded.ok) { return Result.err(GltfError.BadImage); }
	return Result.ok(decoded.value);
}

// The image a texture draws: the KTX2 one it names when Basis Universal is read, then the WebP one, as
// three.js and PlayCanvas prefer them (GLTFLoader.js:1503-1592 @61de141, texture-source.js:5-7
// @e8346e7), else its core source. Without useBasis a KTX2 one is the last, since most hold Basis. Only a
// caller that opens images can draw its blocks.
function imageSourceOf(texture: JsonValue, opensImages: boolean, basis: boolean): JsonValue {
	const extensions = fieldOf(texture, "extensions");
	const blocks = fieldOf(fieldOf(extensions, BASIS_TEXTURES), "source");
	if (opensImages && basis && !isNull(blocks)) { return blocks; }
	const webp = fieldOf(fieldOf(extensions, "EXT_texture_webp"), "source");
	const core = isNull(webp) ? fieldOf(texture, "source") : webp;
	return isNull(core) && opensImages ? blocks : core;
}

function loadTexture(
	texture: JsonValue,
	imageCount: int32,
	samplers: Readonly<Span<Sampling>>,
	opensImages: boolean,
	basis: boolean,
): Result<TextureRead, GltfError> {
	if (texture === null || texture.kind != JsonKind.Object) {
		return Result.err(GltfError.Unsupported);
	}
	const named: JsonValue = imageSourceOf(texture, opensImages, basis);
	if (isNull(named)) { return Result.err(GltfError.Unsupported); }
	const source: int32 = intValue(named);
	if (source < 0 || source >= imageCount) { return Result.err(GltfError.BadReference); }
	let sampling: Sampling =
		{ filter: FilterMode.Linear, wrap: Wrap.Repeat, mipFilter: TextureMipFilter.Linear };
	if (!isNull(fieldOf(texture, "sampler"))) {
		const index: int32 = intField(texture, "sampler", INVALID_INT);
		if (index < 0 || index >= (samplers.length as int32)) {
			return Result.err(GltfError.BadReference);
		}
		sampling = samplers[index];
	}
	return Result.ok({ image: source, sampling: sampling });
}

function sharedSampling(
	textures: Readonly<Span<TextureData>>,
	material: GltfMaterial,
): Result<Sampling, GltfError> {
	let shared: Sampling =
		{ filter: FilterMode.Linear, wrap: Wrap.Clamp, mipFilter: TextureMipFilter.None };
	let found: boolean = false;
	const maps = material.pbrMaps;
	const packed: int32 = maps === null ? NO_TEXTURE_INDEX : maps.metalRough;
	const occluding: int32 = maps === null ? NO_TEXTURE_INDEX : maps.occlusion;
	for (const index of [
		material.texture, material.emissiveTexture, material.normalTexture, packed, occluding,
	]) {
		if (index == NO_TEXTURE_INDEX) { continue; }
		const mipped: boolean = textures[index].mipFilter != TextureMipFilter.None;
		const sampling: Sampling = {
			filter: textures[index].filter,
			minFilter: textures[index].minFilter,
			wrap: textures[index].wrap,
			wrapV: textures[index].wrapV,
			mipFilter: mipped ? textures[index].mipFilter : shared.mipFilter,
		};
		if (found && (sampling.filter != shared.filter || sampling.minFilter != shared.minFilter ||
			sampling.wrap != shared.wrap || sampling.wrapV != shared.wrapV)) {
			return Result.err(GltfError.UnsupportedSampler);
		}
		shared = sampling;
		found = true;
	}
	return Result.ok(shared);
}

function whiteFor(ref data: GltfData, ref whites: Vec<int32>, sampling: Sampling): int32 {
	for (const index of whites) {
		if (data.textures[index].filter == sampling.filter
			&& data.textures[index].minFilter == sampling.minFilter
			&& data.textures[index].wrap == sampling.wrap
			&& data.textures[index].wrapV == sampling.wrapV
			&& data.textures[index].mipFilter == sampling.mipFilter) {
			return index;
		}
	}
	const index: int32 = data.textures.length as int32;
	data.textures.push({
		pixels: [WHITE_TEXEL], width: 1, height: 1, filter: sampling.filter, minFilter: sampling.minFilter,
		wrap: sampling.wrap, wrapV: sampling.wrapV,
		mipFilter: sampling.mipFilter,
	});
	whites.push(index);
	return index;
}

const PLAIN_SAMPLING: Sampling = {
	filter: FilterMode.Linear, minFilter: null, wrap: Wrap.Repeat, wrapV: null, mipFilter: TextureMipFilter.None,
};

// Gives a material the white texture for each role it needs and has no image for: the emissive
// map of an emitting one, and the base texture of an emitting or normal-mapped one.
function substituteWhites(
	ref data: GltfData,
	ref reads: Vec<MaterialRead>,
): Result<void, GltfError> {
	let whites: Vec<int32> = [];
	for (let i = 0; i < (reads.length as int32); i++) {
		const material: GltfMaterial = data.materials[i];
		let physical = material.physical;
		if (physical !== null) {
			physical.white = whiteFor(data, whites, PLAIN_SAMPLING);
			data.materials[i].physical = physical;
			reads[i].material = data.materials[i];
			continue;
		}
		const sampling: Sampling = try sharedSampling(data.textures, material);
		const wantsEmissive: boolean =
			reads[i].emits && material.emissiveTexture == NO_TEXTURE_INDEX;
		const maps = material.pbrMaps;
		const wantsBase: boolean = (reads[i].emits || material.normalTexture != NO_TEXTURE_INDEX
			|| maps !== null || material.unlit) && material.texture == NO_TEXTURE_INDEX;
		const wantsPacked: boolean = maps !== null && maps.metalRough == NO_TEXTURE_INDEX;
		const wantsOcclusion: boolean = maps !== null && maps.occlusion == NO_TEXTURE_INDEX;
		if (wantsEmissive || wantsBase || wantsPacked || wantsOcclusion) {
			const white: int32 = whiteFor(data, whites, sampling);
			if (wantsEmissive) { data.materials[i].emissiveTexture = white; }
			if (wantsBase) { data.materials[i].texture = white; }
			if (wantsPacked || wantsOcclusion) {
				let filled: GltfPbrMaps = reads[i].heldPbrMaps();
				if (wantsPacked) { filled.metalRough = white; }
				if (wantsOcclusion) { filled.occlusion = white; }
				data.materials[i].pbrMaps = filled;
			}
		}
		reads[i].material = data.materials[i];
	}
	return Result.ok(null);
}

function markPhysical(ref data: GltfData, material: Readonly<GltfMaterial>, colours: boolean): void {
	const physical = material.physical;
	if (physical === null) { return; }
	for (let role = 0; role < physical.roles.length; role++) {
		const at: int32 = physical.roles[role];
		if (at == NO_MAP || holdsColour(role as MapRole) != colours) { continue; }
		data.textures[physical.maps[at].texture].dataTexels = !colours;
	}
}

// A texture that a colour role reads too is averaged as colour.
function markDataTexels(ref data: GltfData): void {
	for (const material of data.materials) {
		const maps = material.pbrMaps;
		const packed: int32 = maps === null ? NO_TEXTURE_INDEX : maps.metalRough;
		const occluding: int32 = maps === null ? NO_TEXTURE_INDEX : maps.occlusion;
		for (const index of [material.normalTexture, packed, occluding]) {
			if (index != NO_TEXTURE_INDEX) { data.textures[index].dataTexels = true; }
		}
		markPhysical(data, material, false);
	}
	for (const material of data.materials) {
		markPhysical(data, material, true);
		for (const index of [material.texture, material.emissiveTexture]) {
			if (index != NO_TEXTURE_INDEX) { data.textures[index].dataTexels = false; }
		}
	}
}

function alphaModeOf(material: JsonValue): Result<GltfAlphaMode, GltfError> {
	if (!hasField(material, "alphaMode")) { return Result.ok(GltfAlphaMode.Opaque); }
	const mode: JsonValue = fieldOf(material, "alphaMode");
	if (mode.kind != JsonKind.String) { return Result.err(GltfError.Unsupported); }
	return match (mode.strVal) {
		"OPAQUE" => Result.ok(GltfAlphaMode.Opaque),
		"MASK" => Result.ok(GltfAlphaMode.Mask),
		"BLEND" => Result.ok(GltfAlphaMode.Blend),
		_ => Result.err(GltfError.Unsupported),
	};
}

function alphaCutoffOf(material: JsonValue): Result<float32, GltfError> {
	if (!hasField(material, "alphaCutoff")) { return Result.ok(GLTF_DEFAULT_CUTOFF); }
	const cutoff: JsonValue = fieldOf(material, "alphaCutoff");
	const value: float32 = try numberOf(cutoff);
	if (value < 0.0) { return Result.err(GltfError.OutOfRange); }
	return Result.ok(value);
}

// The uv set read: a texCoord inside a KHR_texture_transform goes with it when it is left out.
function readSetOf(info: JsonValue, stillUvs: boolean): int32 {
	return stillUvs ? intField(info, "texCoord", 0) : textureSetOf(info);
}

// A textureInfo: the index of a texture sampled at one of the first `uvSets` UV sets. Bevy
// gives each role a channel (bevy_gltf loader/mod.rs:1369-1471, uv_channel); here only the
// occlusion texture reads TEXCOORD_1, and a set a role cannot read is refused rather than
// sampled at the wrong place.
function textureInfoIndex(
	info: JsonValue,
	textureCount: int32,
	stillUvs: boolean,
	uvSets: int32 = 1,
): Result<int32, GltfError> {
	if (info.kind != JsonKind.Object) { return Result.err(GltfError.Unsupported); }
	if (textureSetOf(info) < 0) { return Result.err(GltfError.Unsupported); }
	if (readSetOf(info, stillUvs) >= uvSets) {
		return Result.err(GltfError.UnsupportedMaterial);
	}
	const index: int32 = intField(info, "index", INVALID_INT);
	if (index < 0 || index >= textureCount) { return Result.err(GltfError.BadReference); }
	return Result.ok(index);
}

// The material's textures share the one UV transform its program reads (Bevy takes the base
// colour's and warns on another, bevy_gltf loader/mod.rs:1301-1350); one that differs is refused.
function shareTransform(info: JsonValue, ref read: MaterialRead): Result<void, GltfError> {
	if (read.stillUvs) { return Result.ok(null); }
	const transform: GltfTextureTransform = try textureTransformOf(info);
	if (!read.transformRead) {
		read.material.uvTransform = transform;
		read.transformRead = true;
		return Result.ok(null);
	}
	if (transform != read.material.uvTransform) {
		return Result.err(GltfError.UnsupportedMaterial);
	}
	return Result.ok(null);
}

// glTF 2.0 §3.9.2: emissiveFactor defaults to 0 and the emitted colour is factor times the map,
// so a factor of 0 emits nothing whatever the map is (three.js GLTFLoader.js:3774-3784 sets the
// same two terms). KHR_materials_emissive_strength scales it (GLTFLoader.js:878).
function emissiveStrengthOf(material: JsonValue): Result<float32, GltfError> {
	if (!hasField(material, "extensions")) { return Result.ok(1.0); }
	const extensions: JsonValue = fieldOf(material, "extensions");
	if (extensions.kind != JsonKind.Object) { return Result.err(GltfError.Unsupported); }
	if (!hasField(extensions, "KHR_materials_emissive_strength")) { return Result.ok(1.0); }
	const extension: JsonValue = fieldOf(extensions, "KHR_materials_emissive_strength");
	if (extension.kind != JsonKind.Object) { return Result.err(GltfError.Unsupported); }
	if (!hasField(extension, "emissiveStrength")) { return Result.ok(1.0); }
	const strength: JsonValue = fieldOf(extension, "emissiveStrength");
	const value: float32 = try numberOf(strength);
	if (value < 0.0) { return Result.err(GltfError.OutOfRange); }
	return Result.ok(value);
}

function loadEmission(
	material: JsonValue,
	textureCount: int32,
	ref read: MaterialRead,
): Result<boolean, GltfError> {
	let factor: Vec3 = vec3(0.0, 0.0, 0.0);
	const field: JsonValue = fieldOf(material, "emissiveFactor");
	if (hasField(material, "emissiveFactor")) {
		if (field.kind != JsonKind.Array || countOf(field) != 3) {
			return Result.err(GltfError.Unsupported);
		}
		const red: float32 = try unitNumberAt(field, 0);
		const green: float32 = try unitNumberAt(field, 1);
		const blue: float32 = try unitNumberAt(field, 2);
		factor = vec3(red, green, blue);
	}
	const strength: float32 = try emissiveStrengthOf(material);
	let index: int32 = NO_TEXTURE_INDEX;
	const info: JsonValue = fieldOf(material, "emissiveTexture");
	if (hasField(material, "emissiveTexture")) { index = try textureInfoIndex(info, textureCount, read.stillUvs); }
	const lit: boolean = factor.x != 0.0 || factor.y != 0.0 || factor.z != 0.0;
	if (!lit || strength == 0.0) { return Result.ok(false); }
	read.material.emissive = factor;
	read.material.emissiveStrength = strength;
	read.material.emissiveTexture = index;
	read.emits = true;
	if (index != NO_TEXTURE_INDEX) {
		read.realUvs = true;
		const _shared = try shareTransform(info, read);
	}
	return Result.ok(true);
}

// glTF 2.0 §3.9.3 normalTexture: `scale` multiplies the map's xy (three.js GLTFLoader.js:3747-3756
// sets normalScale from it). The normal-map key has no scale, so one other than 1 is refused here and
// drawn under the Physical import.
function loadNormalTexture(
	material: JsonValue,
	textureCount: int32,
	ref read: MaterialRead,
): Result<boolean, GltfError> {
	const info: JsonValue = fieldOf(material, "normalTexture");
	if (!hasField(material, "normalTexture")) { return Result.ok(false); }
	const index: int32 = try textureInfoIndex(info, textureCount, read.stillUvs);
	const scale: JsonValue = fieldOf(info, "scale");
	if (hasField(info, "scale")) {
		const value: float32 = try numberOf(scale);
		if (value != 1.0) { return Result.err(GltfError.UnsupportedMaterial); }
	}
	read.material.normalTexture = index;
	read.realUvs = true;
	const _shared = try shareTransform(info, read);
	return Result.ok(true);
}

function pbrFactor(
	pbr: JsonValue,
	name: string,
	ref cause: string,
): Result<float32, GltfError> {
	if (!hasField(pbr, name)) { return Result.ok(1.0); }
	const value: float32 = try numberOf(fieldOf(pbr, name));
	if (value < 0.0 || value > 1.0) {
		cause = `${name} ${value} is outside 0..1`;
		return Result.err(GltfError.OutOfRange);
	}
	return Result.ok(value);
}

function heldPbrMaps(this read: MaterialRead): GltfPbrMaps {
	const held = read.material.pbrMaps;
	if (held === null) {
		return {
			metalRough: NO_TEXTURE_INDEX, occlusion: NO_TEXTURE_INDEX, occlusionStrength: 1.0,
			occlusionUvB: false,
		};
	}
	return held;
}

function loadPbr(
	pbr: JsonValue,
	textureCount: int32,
	ref read: MaterialRead,
	ref cause: string,
): Result<GltfPbr, GltfError> {
	if (pbr.kind != JsonKind.Object) { return Result.err(GltfError.Unsupported); }
	if (hasField(pbr, "metallicRoughnessTexture")) {
		const info: JsonValue = fieldOf(pbr, "metallicRoughnessTexture");
		let maps: GltfPbrMaps = read.heldPbrMaps();
		maps.metalRough = try textureInfoIndex(info, textureCount, read.stillUvs);
		read.material.pbrMaps = maps;
		read.realUvs = true;
		const _shared = try shareTransform(info, read);
	}
	const metallic: float32 = try pbrFactor(pbr, "metallicFactor", cause);
	const roughness: float32 = try pbrFactor(pbr, "roughnessFactor", cause);
	return Result.ok({ metallic: metallic, roughness: Math.max(roughness, MIN_ROUGHNESS) });
}

function loadOcclusion(
	material: JsonValue,
	textureCount: int32,
	ref read: MaterialRead,
	ref cause: string,
): Result<boolean, GltfError> {
	if (!hasField(material, "occlusionTexture")) { return Result.ok(false); }
	const info: JsonValue = fieldOf(material, "occlusionTexture");
	let maps: GltfPbrMaps = read.heldPbrMaps();
	maps.occlusion = try textureInfoIndex(info, textureCount, read.stillUvs, 2);
	maps.occlusionUvB = readSetOf(info, read.stillUvs) == 1;
	if (hasField(info, "strength")) {
		const strength: float32 = try numberOf(fieldOf(info, "strength"));
		if (strength < 0.0 || strength > 1.0) {
			cause = `occlusionTexture strength ${strength} is outside 0..1`;
			return Result.err(GltfError.OutOfRange);
		}
		maps.occlusionStrength = strength;
	}
	read.material.pbrMaps = maps;
	read.realUvs = true;
	const _shared = try shareTransform(info, read);
	return Result.ok(true);
}

// KHR_materials_unlit: the base colour and its texture only, every other property ignored, as
// three.js GLTFLoader.js:813-857 and :3772-3807 build a MeshBasicMaterial (f5438f1a).
function unlitOf(material: JsonValue): Result<boolean, GltfError> {
	if (!hasField(material, "extensions")) { return Result.ok(false); }
	const extensions: JsonValue = fieldOf(material, "extensions");
	if (extensions.kind != JsonKind.Object) { return Result.err(GltfError.Unsupported); }
	if (!hasField(extensions, "KHR_materials_unlit")) { return Result.ok(false); }
	if (fieldOf(extensions, "KHR_materials_unlit").kind != JsonKind.Object) {
		return Result.err(GltfError.Unsupported);
	}
	return Result.ok(true);
}

const TEXTURE_TRANSFORM = "KHR_texture_transform";

function loadSurface(material: JsonValue, ref read: MaterialRead): Result<void, GltfError> {
	read.material.alphaMode = try alphaModeOf(material);
	if (read.material.alphaMode == GltfAlphaMode.Mask) {
		read.material.alphaKill = try alphaCutoffOf(material);
		if (read.material.alphaKill == 0.0) { read.material.alphaMode = GltfAlphaMode.Opaque; }
	}
	const doubleSided: JsonValue = fieldOf(material, "doubleSided");
	if (hasField(material, "doubleSided")) {
		if (doubleSided.kind != JsonKind.Bool) { return Result.err(GltfError.Unsupported); }
		read.material.doubleSided = doubleSided.boolVal;
	}
	return Result.ok(null);
}

// The stock key reads every map of a material but occlusion through the base texture's sampler.
function sharesSampling(textures: Readonly<Span<TextureData>>, physical: Readonly<GltfPhysical>): boolean {
	for (let i = 1; i < physical.maps.length; i++) {
		const first: int32 = physical.maps[0].texture;
		const other: int32 = physical.maps[i].texture;
		if (textures[first].filter != textures[other].filter ||
			textures[first].minFilter != textures[other].minFilter ||
			textures[first].wrap != textures[other].wrap || textures[first].wrapV != textures[other].wrapV) {
			return false;
		}
	}
	return true;
}

function physicalMaterial(
	material: JsonValue, whole: GltfPhysical, stock: MaterialRead,
): Result<MaterialRead, GltfError> {
	let read: MaterialRead = stock;
	const _surface = try loadSurface(material, read);
	let physical: GltfPhysical = whole;
	physical.alphaCutoff = read.material.alphaKill;
	read.material.pbr = { metallic: physical.metallic, roughness: Math.max(physical.roughness, MIN_ROUGHNESS) };
	read.material.emissive = physical.emissive;
	read.material.emissiveStrength = physical.emissiveStrength;
	read.factor = {
		red: physical.baseColor.x, green: physical.baseColor.y, blue: physical.baseColor.z,
		alpha: physical.baseColor.w,
	};
	read.realUvs = physical.readsUvSet(0);
	read.material.physical = physical;
	return Result.ok(read);
}

function loadMaterial(
	material: JsonValue,
	textures: Readonly<Span<TextureData>>,
	materials: GltfMaterialImport,
	source: Readonly<PhysicalSource>,
	stillUvs: boolean,
	ref cause: string,
): Result<MaterialRead, GltfError> {
	if (material === null || material.kind != JsonKind.Object) {
		return Result.err(GltfError.Unsupported);
	}
	const textureCount: int32 = source.textureCount;
	const unlit: boolean = try unlitOf(material);
	const lit: boolean = materials != GltfMaterialImport.Legacy;
	if (!unlit && hasField(material, "occlusionTexture") && !lit) {
		return Result.err(GltfError.UnsupportedMaterial);
	}
	let read: MaterialRead = defaultRead();
	read.stillUvs = stillUvs;
	read.material.name = sourceName(material);
	read.material.unlit = unlit;
	if (materials == GltfMaterialImport.Physical && !unlit) {
		const wide = try readPhysical(material, source, cause);
		read.material.undrawn = wide.undrawn;
		if (source.moved.moved || !fitsStock(wide.physical) || !sharesSampling(textures, wide.physical)) {
			return physicalMaterial(material, wide.physical, read);
		}
	} else {
		read.material.undrawn = undrawnOf(material, false);
		if (stillUvs) { read.material.undrawn.push(TEXTURE_TRANSFORM); }
	}
	if (!unlit) {
		if (lit) { read.material.pbr = GLTF_DEFAULT_PBR; }
		const _emits: boolean = try loadEmission(material, textureCount, read);
		const _normals: boolean = try loadNormalTexture(material, textureCount, read);
		const _occludes: boolean = try loadOcclusion(material, textureCount, read, cause);
	}
	const _surface = try loadSurface(material, read);
	const pbr: JsonValue = fieldOf(material, "pbrMetallicRoughness");
	if (!hasField(material, "pbrMetallicRoughness")) { return Result.ok(read); }
	if (pbr.kind != JsonKind.Object) { return Result.err(GltfError.Unsupported); }
	if (lit && !unlit) {
		read.material.pbr = try loadPbr(pbr, textureCount, read, cause);
	}
	const factor: JsonValue = fieldOf(pbr, "baseColorFactor");
	if (hasField(pbr, "baseColorFactor")) {
		if (factor.kind != JsonKind.Array || countOf(factor) != 4) {
			return Result.err(GltfError.Unsupported);
		}
		read.factor = {
			red: try unitNumberAt(factor, 0),
			green: try unitNumberAt(factor, 1),
			blue: try unitNumberAt(factor, 2),
			alpha: try unitNumberAt(factor, 3),
		};
	}
	const info: JsonValue = fieldOf(pbr, "baseColorTexture");
	if (!hasField(pbr, "baseColorTexture")) { return Result.ok(read); }
	read.material.texture = try textureInfoIndex(info, textureCount, read.stillUvs, unlit ? 2 : 1);
	read.realUvs = true;
	read.uvSet = readSetOf(info, read.stillUvs);
	const _shared = try shareTransform(info, read);
	return Result.ok(read);
}

export function validateGltfGraph(data: GltfData): Result<int32, GltfError> {
	let states: Vec<int32> = new Array(data.nodes.length as int32);
	for (let i = 0; i < (states.length as int32); i++) { states[i] = 0; }
	const skinned: boolean = data.skins.length > 0;
	let parents: Vec<int32> = [];
	let roots: Vec<int32> = [];
	if (skinned) {
		for (let i = 0; i < data.nodes.length; i++) { parents.push(-1); roots.push(-1); }
	}
	let stack: Vec<int32> = [];
	for (let i = (data.sceneRoots.length as int32) - 1; i >= 0; i--) {
		const root: int32 = data.sceneRoots[i];
		if (root < 0 || root >= data.nodes.length) { return Result.err(GltfError.BadNode); }
		if (skinned) { roots[root] = root; }
		stack.push(root);
	}
	let count: int32 = 0;
	while ((stack.length as int32) > 0) {
		const last: int32 = (stack.length as int32) - 1;
		const index: int32 = stack[last];
		stack.pop();
		if (index < 0 || index >= (data.nodes.length as int32) || states[index] != 0) {
			return Result.err(GltfError.BadNode);
		}
		const mesh: int32 = data.nodes[index].mesh;
		if (mesh < NO_MESH || mesh >= (data.meshes.length as int32)) {
			return Result.err(GltfError.BadNode);
		}
		states[index] = 1;
		count += 1;
		const childCount: int32 = data.nodes[index].children.length as int32;
		for (let i = childCount - 1; i >= 0; i--) {
			const child: int32 = data.nodes[index].children[i];
			if (child < 0 || child >= data.nodes.length) { return Result.err(GltfError.BadNode); }
			if (skinned) {
				parents[child] = index;
				roots[child] = roots[index];
			}
			stack.push(child);
		}
	}
	for (let node = 0; node < data.nodes.length; node++) {
		const skinIndex = data.nodes[node].skin;
		if (states[node] == 0 || skinIndex === null) { continue; }
		if (skinIndex < 0 || skinIndex >= data.skins.length
			|| data.nodes[node].skinMeshes.length < 1) { return Result.err(GltfError.BadNode); }
		const skin = data.skins[skinIndex];
		if (skin.joints.length < 1 || skin.inverseBindMatrices.length != skin.joints.length) {
			return Result.err(GltfError.BadNode);
		}
		let commonRoot: int32 = -1;
		const skeleton = skin.skeleton;
		for (const joint of skin.joints) {
			if (joint < 0 || joint >= states.length || states[joint] == 0) {
				return Result.err(GltfError.BadNode);
			}
			if (commonRoot < 0) { commonRoot = roots[joint]; }
			if (roots[joint] != commonRoot) { return Result.err(GltfError.BadNode); }
			if (skeleton !== null) {
				let ancestor: int32 = joint;
				while (ancestor >= 0 && ancestor != skeleton) { ancestor = parents[ancestor]; }
				if (ancestor < 0) { return Result.err(GltfError.BadNode); }
			}
		}
		for (const mesh of data.nodes[node].skinMeshes) {
			if (mesh < 0 || mesh >= data.skinMeshes.length) {
				return Result.err(GltfError.BadNode);
			}
			const input = data.skinMeshes[mesh];
			if (input === null) { return Result.err(GltfError.BadNode); }
			if (input.influences.joints.length != input.mesh.vertexCount() * 4
				|| input.influences.weights.length != input.influences.joints.length) {
				return Result.err(GltfError.BadNode);
			}
			for (const joint of input.influences.joints) {
				if (joint < 0 || joint >= skin.joints.length) {
					return Result.err(GltfError.BadNode);
				}
			}
		}
	}
	return Result.ok(count);
}

function validateAttributeStrides(
	meshes: JsonValue,
	accessors: JsonValue,
	views: JsonValue,
	source: string,
): Result<void, GltfDiagnostic> {
	let owners: Vec<int32> = [];
	for (let view = 0; view < countOf(views); view++) { owners.push(-1); }
	for (let mesh = 0; mesh < countOf(meshes); mesh++) {
		const primitives = arrayOf(meshes.at(mesh), "primitives");
		for (let primitive = 0; primitive < countOf(primitives); primitive++) {
			const attributes = fieldOf(primitives.at(primitive), "attributes");
			if (attributes === null || attributes.kind != JsonKind.Object) { continue; }
			for (let attribute = 0; attribute < (attributes.values.length as int32); attribute++) {
				const accessor: int32 = intValue(attributes.values[attribute]);
				if (accessor < 0 || accessor >= countOf(accessors)) {
					return Result.err(gltfFailure(GltfError.Unsupported, source,
						`$.meshes[${mesh}].primitives[${primitive}].attributes.` +
						attributes.keys[attribute], sourceName(meshes.at(mesh)),
						"attribute accessor reference is invalid"));
				}
				const view: int32 = intField(accessors.at(accessor), "bufferView", -1);
				if (view < 0) { continue; }
				if (view >= countOf(views)) {
					return Result.err(gltfFailure(GltfError.Unsupported, source,
						`$.accessors[${accessor}].bufferView`, sourceName(meshes.at(mesh)),
						"attribute references a missing bufferView"));
				}
				if (intField(views.at(view), "byteStride", 0) > 0) { continue; }
				if (owners[view] >= 0 && owners[view] != accessor) {
					return Result.err(gltfFailure(GltfError.Unsupported, source,
						`$.meshes[${mesh}].primitives[${primitive}].attributes.` +
						attributes.keys[attribute], sourceName(meshes.at(mesh)),
						`accessors[${accessor}] shares bufferViews[${view}] with ` +
						`accessors[${owners[view]}] without byteStride`));
				}
				owners[view] = accessor;
			}
		}
	}
	return Result.ok(null);
}

function parsedGltf(json: string, source: string): Result<JsonValue, GltfDiagnostic> {
	const parsed: Result<JsonValue, string> = parseJson(json);
	if (parsed.ok) { return Result.ok(parsed.value); }
	return Result.err(gltfFailure(GltfError.BadJson, source, "$", "", parsed.error));
}

const POINTER = "KHR_animation_pointer";

const ALWAYS_READ: readonly string[] = [
	TEXTURE_TRANSFORM, "KHR_materials_emissive_strength", "KHR_materials_unlit", "EXT_texture_webp",
	"KHR_mesh_quantization", LIGHTS, "KHR_node_visibility", POINTER, VARIANTS, INSTANCING,
];

function reads(extension: string, materials: GltfMaterialImport, inputs: Readonly<GltfInputs>): boolean {
	if (extension == BASIS_TEXTURES) { return inputs.images != GltfImages.Decoded; }
	if (extension == DRACO) { return inputs.draco !== null; }
	if (isMeshopt(extension)) { return inputs.meshopt !== null; }
	if (PHYSICAL_EXTENSIONS.includes(extension)) { return materials == GltfMaterialImport.Physical; }
	return ALWAYS_READ.includes(extension);
}

function unreadCause(extension: string): string {
	if (extension == BASIS_TEXTURES) { return BASIS_CAUSE; }
	if (extension == DRACO) { return DRACO_CAUSE; }
	if (isMeshopt(extension)) { return MESHOPT_CAUSE; }
	return PHYSICAL_EXTENSIONS.includes(extension) ? PHYSICAL_CAUSE : "";
}

function documentLights(root: JsonValue, source: string): Result<Vec<GltfLight>, GltfDiagnostic> {
	let lights: Vec<GltfLight> = [];
	const list: JsonValue = fieldOf(fieldOf(fieldOf(root, "extensions"), LIGHTS), "lights");
	for (let i = 0; i < countOf(list); i++) {
		let cause: string = "";
		const light = lightAt(list.at(i), i, cause);
		if (!light.ok) {
			return Result.err(gltfFailure(light.error, source, `$.extensions.${LIGHTS}.lights[${i}]`,
				sourceName(list.at(i)), cause));
		}
		lights.push(light.value);
	}
	return Result.ok(move lights);
}

function pointerNameOf(target: JsonValue): string {
	return stringField(fieldOf(fieldOf(target, "extensions"), POINTER), "pointer");
}

// By material, what the document's animations move of it.
function movedMaterials(root: JsonValue, count: int32): Vec<MovedMaterial> {
	let moved: Vec<MovedMaterial> = [];
	for (let i = 0; i < count; i++) { moved.push({ moved: false, roles: [], transmission: false }); }
	const animations: JsonValue = arrayOf(root, "animations");
	for (let clip = 0; clip < countOf(animations); clip++) {
		const channels: JsonValue = arrayOf(animations.at(clip), "channels");
		for (let i = 0; i < countOf(channels); i++) {
			const pointer = pointerOf(pointerNameOf(fieldOf(channels.at(i), "target")));
			if (pointer === null || pointer.index >= count) { continue; }
			if (pointer.kind != GltfPointerKind.Material && pointer.kind != GltfPointerKind.Map) { continue; }
			moved[pointer.index].moved = true;
			if (pointer.kind == GltfPointerKind.Map) { moved[pointer.index].roles.push(pointer.field); }
			else if (pointer.field == (PhysicalField.Transmission as int32)) { moved[pointer.index].transmission = true; }
		}
	}
	return move moved;
}

// A mesh of `base`'s primitive for each other material a KHR_materials_variants variant gives it.
function loadVariants(
	ref data: GltfData, reads: Readonly<Span<MaterialRead>>, primitive: JsonValue, base: int32,
	names: Readonly<Span<string>>, accessors: JsonValue, views: JsonValue,
	ref buffers: Vec<GltfAccessorBuffer>, ref accessorViews: Vec<GltfAccessorView>,
): Result<Vec<GltfVariantMesh>, GltfError> {
	let shown: Vec<GltfVariantMesh> = [];
	const mappings: JsonValue = fieldOf(fieldOf(fieldOf(primitive, "extensions"), VARIANTS), "mappings");
	for (let i = 0; i < countOf(mappings); i++) {
		const material: int32 = intField(mappings.at(i), "material", -1);
		const variants: JsonValue = fieldOf(mappings.at(i), "variants");
		if (material < 0 || material >= reads.length) { return Result.err(GltfError.BadReference); }
		if (material == data.meshMaterials[base]) { continue; }
		let sources: Vec<int32> = [];
		let count: int32 = 0;
		const mesh: MeshData =
			try loadMesh(primitive, reads[material], accessors, views, buffers, accessorViews, sources, count);
		const at: int32 = data.meshes.length as int32;
		data.meshes.push(mesh);
		data.skinMeshes.push(null);
		data.meshMaterials.push(material);
		for (let v = 0; v < countOf(variants); v++) {
			const variant: int32 = intValue(variants.at(v));
			if (variant < 0 || variant >= names.length) { return Result.err(GltfError.BadReference); }
			shown.push({ variant: names[variant], mesh: at });
		}
	}
	return Result.ok(move shown);
}

function variantNames(root: JsonValue): string[] {
	const names: string[] = [];
	const list: JsonValue = fieldOf(fieldOf(fieldOf(root, "extensions"), VARIANTS), "variants");
	for (let i = 0; i < countOf(list); i++) { names.push(stringField(list.at(i), "name")); }
	return names;
}

// The variants a document's primitives take, each once, in the order they first name them.
export function gltfVariants(data: Readonly<GltfData>): string[] {
	const names: string[] = [];
	for (const node of data.nodes) {
		for (const shown of node.variants) { if (!names.includes(shown.variant)) { names.push(shown.variant); } }
	}
	return names;
}

// The material a POINTS or LINES primitive of `material` is drawn with, made once.
function lineMaterial(ref data: GltfData, ref reads: Vec<MaterialRead>, ref made: Map<int32, int32>, material: int32): int32 {
	const known = made.get(material);
	if (known !== null) { return known; }
	const own: MaterialRead = material == DEFAULT_MATERIAL ? defaultRead() : reads[material];
	let read: MaterialRead = defaultRead();
	read.factor = own.factor;
	read.material.name = own.material.name;
	read.material.alphaMode =
		own.material.alphaMode == GltfAlphaMode.Blend ? GltfAlphaMode.Blend : GltfAlphaMode.Opaque;
	read.material.unlit = true;
	read.material.lines = true;
	const at: int32 = reads.length as int32;
	made.set(material, at);
	data.materials.push(read.material);
	reads.push(read);
	return at;
}

function decodeGltf(
	root: JsonValue,
	supplied: Readonly<Span<uint8>>,
	fromGlb: boolean,
	source: string,
	materials: GltfMaterialImport,
	inputs: Readonly<GltfInputs>,
): Result<GltfRead, GltfDiagnostic> {
	const asset: JsonValue = fieldOf(root, "asset");
	if (isNull(asset)) { return Result.err(gltfFailure(GltfError.NotGltf, source, "$.asset")); }
	const versionField: JsonValue = fieldOf(asset, "version");
	const version: string = versionField.asString();
	if (version != "2.0") {
		return Result.err(gltfFailure(GltfError.NotGltf, source, "$.asset.version"));
	}
	const opensImages: boolean = inputs.images != GltfImages.Decoded;
	const required: string[] = [];
	const requiredExtensions: JsonValue = fieldOf(root, "extensionsRequired");
	if (!isNull(requiredExtensions)) {
		if (requiredExtensions.kind != JsonKind.Array) {
			return Result.err(gltfFailure(GltfError.Unsupported, source, "$.extensionsRequired"));
		}
		for (let i = 0; i < countOf(requiredExtensions); i++) {
			const name: JsonValue = at(requiredExtensions, i);
			if (name.kind != JsonKind.String || !reads(name.strVal, materials, inputs)) {
				return Result.err(gltfFailure(GltfError.Unsupported, source, `$.extensionsRequired[${i}]`,
					name.asString(), unreadCause(name.asString())));
			}
			required.push(name.strVal);
		}
	}
	for (const key of [
		"accessors", "bufferViews", "meshes", "nodes", "buffers", "images", "samplers",
		"textures", "materials", "animations", "skins",
	]) {
		if (isArrayOrAbsent(root, key)) { continue; }
		return Result.err(gltfFailure(GltfError.Unsupported, source, "$", "",
			"accessors, views, meshes, nodes, buffers, images, samplers, textures, " +
			"materials, animations and skins must be arrays when present"));
	}
	let accessors: JsonValue = arrayOf(root, "accessors");
	let views: JsonValue = arrayOf(root, "bufferViews");
	let data: GltfData = {
		skins: [], skinMeshes: [], morphs: [],
		meshes: [],
		meshMaterials: [],
		materials: [],
		textures: [],
		nodes: [],
		sceneRoots: [],
		animations: [],
	};
	const meshArray: JsonValue = arrayOf(root, "meshes");
	const _strides = try validateAttributeStrides(meshArray, accessors, views, source);
	const meshCount: int32 = countOf(meshArray);
	const imageArray: JsonValue = arrayOf(root, "images");
	const imageCount: int32 = countOf(imageArray);
	const buffers: JsonValue = arrayOf(root, "buffers");
	const bufferCount: int32 = countOf(buffers);
	if (meshCount > 0 && bufferCount == 0) {
		return Result.err(gltfFailure(GltfError.Unsupported, source, "$.buffers", "",
			"meshes read their vertices from a buffer and the file declares none"));
	}
	let accessorBuffers: Vec<GltfAccessorBuffer> = [];
	for (let i = 0; i < bufferCount; i++) {
		const loaded = try loadBuffer(at(buffers, i), i, fromGlb, supplied, source, inputs);
		accessorBuffers.push(move loaded);
	}
	const viewRead = readAccessorViews(views, accessorBuffers);
	if (!viewRead.ok) {
		return Result.err(gltfFailure(viewRead.error, source, "$.bufferViews", "",
			"a buffer view names a missing buffer or reaches past its end"));
	}
	let accessorViews: Vec<GltfAccessorView> = move viewRead.value;
	const _unpacked = try unpackViews(views, source, accessorBuffers, accessorViews, inputs.meshopt);
	const unpacked = try unpackMeshes(meshArray, accessors, views, source, accessorBuffers, accessorViews, inputs.draco);
	accessors = jsonArray(unpacked.accessors);
	views = jsonArray(unpacked.views);
	const samplerArray: JsonValue = arrayOf(root, "samplers");
	let samplers: Vec<Sampling> = [];
	for (let i = 0; i < countOf(samplerArray); i++) {
		const sampler = loadSampler(samplerArray.at(i));
		if (!sampler.ok) {
			return Result.err(gltfFailure(sampler.error, source, `$.samplers[${i}]`,
				sourceName(samplerArray.at(i))));
		}
		samplers.push(sampler.value);
	}
	let imageReads: Vec<ImageRead | null> = [];
	for (let i = 0; i < imageCount; i++) { imageReads.push(null); }
	const textureArray: JsonValue = arrayOf(root, "textures");
	const textureCount: int32 = countOf(textureArray);
	let left: Vec<GltfImageSource | null> = [];
	for (let i = 0; i < textureCount; i++) {
		const texture = loadTexture(textureArray.at(i), imageCount, samplers, opensImages, inputs.basis);
		if (!texture.ok) {
			const basisOnly = texture.error == GltfError.Unsupported &&
				hasField(fieldOf(textureArray.at(i), "extensions"), BASIS_TEXTURES);
			return Result.err(gltfFailure(texture.error, source, `$.textures[${i}]`,
				sourceName(textureArray.at(i)), basisOnly ? BASIS_CAUSE : ""));
		}
		// An image no texture draws is not read: it may be the Basis copy of one that is.
		const named: int32 = texture.value.image;
		if (imageReads[named] === null) {
			const view = loadImageView(imageArray.at(named), accessorViews, inputs);
			if (!view.ok) {
				return Result.err(gltfFailure(view.error, source, `$.images[${named}]`,
					sourceName(imageArray.at(named))));
			}
			const read = readImage(imageArray.at(named), named, view.value, accessorBuffers, inputs.images, fromGlb);
			if (!read.ok) {
				return Result.err(gltfFailure(read.error, source, `$.textures[${i}]`,
					sourceName(textureArray.at(i)), read.error == GltfError.Unsupported ? BLOCKS_CAUSE : ""));
			}
			imageReads[named] = read.value;
		}
		const image = imageReads[named];
		if (image === null) { unreachable; }
		left.push(image.left);
		data.textures.push({
			pixels: image.pixels.pixels, width: image.pixels.width, height: image.pixels.height,
			filter: texture.value.sampling.filter, minFilter: texture.value.sampling.minFilter,
			wrap: texture.value.sampling.wrap, wrapV: texture.value.sampling.wrapV,
			mipFilter: texture.value.sampling.mipFilter,
		});
	}
	const materialArray: JsonValue = arrayOf(root, "materials");
	const materialCount: int32 = countOf(materialArray);
	let materialReads: Vec<MaterialRead> = [];
	const moved: Vec<MovedMaterial> = movedMaterials(root, materialCount);
	for (let i = 0; i < materialCount; i++) {
		const from: PhysicalSource = { textureCount: textureCount, required: required, moved: moved[i] };
		let materialCause: string = "";
		let material = loadMaterial(materialArray.at(i), data.textures, materials, from, false, materialCause);
		if (!material.ok && material.error == GltfError.UnsupportedMaterial && !required.includes(TEXTURE_TRANSFORM)) {
			const still = loadMaterial(materialArray.at(i), data.textures, materials, from, true, materialCause);
			if (still.ok) { material = still; }
		}
		if (!material.ok) {
			const wide: boolean = material.error == GltfError.UnsupportedMaterial &&
				materials == GltfMaterialImport.Pbr && materialCause == "";
			return Result.err(gltfFailure(material.error, source, `$.materials[${i}]`,
				sourceName(materialArray.at(i)), wide ? PHYSICAL_CAUSE : materialCause));
		}
		materialReads.push(material.value);
		data.materials.push(material.value.material);
	}
	const whites = substituteWhites(data, materialReads);
	if (!whites.ok) { return Result.err(gltfFailure(whites.error, source, "$.materials")); }
	markDataTexels(data);
	let runs: Vec<PrimitiveRun> = [];
	let pbrDefault: int32 = DEFAULT_MATERIAL;
	let lineMaterials: Map<int32, int32> = new Map<int32, int32>();
	const nameRepeats = new Map<string, int32>();
	for (let i = 0; i < meshCount; i++) {
		const primitiveRead = primitivesOf(meshArray.at(i));
		if (!primitiveRead.ok) {
			return Result.err(gltfFailure(primitiveRead.error, source, `$.meshes[${i}]`,
				sourceName(meshArray.at(i))));
		}
		const primitives: JsonValue = primitiveRead.value;
		const nameField: JsonValue = fieldOf(meshArray.at(i), "name");
		if (!isNull(nameField) && nameField.kind != JsonKind.String) {
			return Result.err(gltfFailure(GltfError.Unsupported, source, `$.meshes[${i}].name`));
		}
		const base: string = isNull(nameField) ? `mesh_${i}` : nameField.asString();
		let names: Vec<string> = [];
		for (let p = 0; p < countOf(primitives); p++) {
			names.push(uniqueName(nameRepeats, base));
		}
		runs.push({
			names: names, first: data.meshes.length as int32, count: countOf(primitives), morph: -1,
		});
		let morphed: boolean = false;
		for (let p = 0; p < countOf(primitives); p++) {
			if (!isNull(fieldOf(primitives.at(p), "targets"))) { morphed = true; }
		}
		let morphInputs: Vec<MorphPrimitiveInput> = [];
		let morphTargetCount: int32 = 0;
		for (let p = 0; p < countOf(primitives); p++) {
			const primitive: JsonValue = primitives.at(p);
			const materialRead = materialIndexOf(primitive, materialCount);
			if (!materialRead.ok) {
				return Result.err(gltfFailure(materialRead.error, source,
					`$.meshes[${i}].primitives[${p}].material`, base));
			}
			let material: int32 = materialRead.value;
			if (material == DEFAULT_MATERIAL && materials != GltfMaterialImport.Legacy) {
				if (pbrDefault == DEFAULT_MATERIAL) {
					let fallback: MaterialRead = defaultRead();
					fallback.material.pbr = GLTF_DEFAULT_PBR;
					pbrDefault = materialReads.length as int32;
					materialReads.push(fallback);
					data.materials.push(fallback.material);
				}
				material = pbrDefault;
			}
			const lineMode = lineModeOf(primitive);
			if (lineMode !== null) {
				material = lineMaterial(data, materialReads, lineMaterials, material);
				let cause: string = morphed ? "a POINTS or LINES primitive beside morph targets" : "";
				const lines: Result<MeshData, GltfError> = morphed ? Result.err(GltfError.Unsupported) :
					loadLines(primitive, lineMode, materialReads[material], accessors, views, accessorBuffers,
						accessorViews, cause);
				if (!lines.ok) {
					return Result.err(gltfFailure(lines.error, source, `$.meshes[${i}].primitives[${p}]`, base, cause));
				}
				data.meshes.push(lines.value);
				data.skinMeshes.push(null);
				data.meshMaterials.push(material);
				continue;
			}
			const read: MaterialRead =
				material == DEFAULT_MATERIAL ? defaultRead() : materialReads[material];
			let vertexSources: Vec<int32> = [];
			let sourceCount: int32 = 0;
			const mesh: Result<MeshData, GltfError> =
				loadMesh(
					primitive,
					read,
					accessors,
					views,
					accessorBuffers,
					accessorViews,
					vertexSources,
					sourceCount,
				);
			if (!mesh.ok) {
				return Result.err(gltfFailure(mesh.error, source,
					`$.meshes[${i}].primitives[${p}]`, base));
			}
			if (morphed) {
				let cause: string = "";
				const targets = loadMorphTargets(primitive, mesh.value, sourceCount, accessors,
					views, accessorBuffers, accessorViews,
					mesh.value.hasTangents && read.material.physical === null, cause);
				if (!targets.ok) {
					return Result.err(gltfFailure(targets.error, source,
						`$.meshes[${i}].primitives[${p}].targets`, base, cause));
				}
				const targetCount: int32 = targets.value.length as int32;
				if (targetCount == 0 || (morphTargetCount > 0 && targetCount != morphTargetCount)) {
					return Result.err(gltfFailure(GltfError.CountMismatch, source,
						`$.meshes[${i}].primitives[${p}].targets`, base,
						targetCount == 0
							? "primitive has no morph targets while its siblings have them"
							: `primitive has ${targetCount} morph targets, ` +
								`its siblings ${morphTargetCount}`));
				}
				if (targetCount > 0) { morphTargetCount = targetCount; }
				let sourceVertices: Vec<int32> = [];
				for (const vertex of vertexSources) { sourceVertices.push(vertex); }
				morphInputs.push({
					base: mesh.value, sourceVertexCount: sourceCount,
					sourceVertices: move sourceVertices, targets: move targets.value,
				});
			}
			const skinMesh = loadSkinMesh(primitive, mesh.value, vertexSources, sourceCount,
				accessors, accessorBuffers, accessorViews);
			if (!skinMesh.ok) {
				return Result.err(gltfFailure(skinMesh.error, source,
					`$.meshes[${i}].primitives[${p}].attributes`, base,
					"skin joints, weights, or palette topology are invalid"));
			}
			data.meshes.push(mesh.value);
			data.skinMeshes.push(skinMesh.value);
			data.meshMaterials.push(material);
		}
		const meshWeights = weightsField(meshArray.at(i));
		if (!meshWeights.ok) {
			return Result.err(gltfFailure(meshWeights.error, source,
				`$.meshes[${i}].weights`, base));
		}
		if (!morphed) {
			if (meshWeights.value.length > 0) {
				return Result.err(gltfFailure(GltfError.CountMismatch, source,
					`$.meshes[${i}].weights`, base, "mesh weights need morph targets"));
			}
			continue;
		}
		if (meshWeights.value.length > 0 && meshWeights.value.length != morphTargetCount) {
			return Result.err(gltfFailure(GltfError.CountMismatch, source,
				`$.meshes[${i}].weights`, base, `mesh weights hold ${meshWeights.value.length} ` +
				`values for ${morphTargetCount} morph targets`));
		}
		let defaults: Vec<float32> = [];
		for (let target = 0; target < morphTargetCount; target++) {
			defaults.push(meshWeights.value.length > 0 ? meshWeights.value[target] : 0.0);
		}
		const created = MorphData.create(morphInputs, morphTargetCount);
		if (!created.ok) {
			return Result.err(gltfFailure(match (created.error) {
				MorphGeometryError.Shape | MorphGeometryError.SourceVertex =>
					GltfError.CountMismatch,
				MorphGeometryError.NonFinite => GltfError.OutOfRange,
				_ => GltfError.Unsupported,
			}, source, `$.meshes[${i}]`, base, "morph data: " + created.error.toString()));
		}
		data.morphs.push({
			meshIndex: i, firstPrimitive: runs[i].first, targetCount: morphTargetCount,
			data: created.value, meshWeights: move defaults,
		});
		runs[i].morph = (data.morphs.length as int32) - 1;
	}
	const variants: string[] = variantNames(root);
	let shownAs: Vec<Vec<GltfVariantMesh>> = [];
	for (let i = 0; i < meshCount; i++) {
		const primitives: JsonValue = arrayOf(meshArray.at(i), "primitives");
		for (let p = 0; p < countOf(primitives); p++) {
			// A variant of a skinned or morphing primitive is not made: its node draws a mesh of its own.
			const whole: boolean = variants.length > 0 && runs[i].morph < 0 && lineModeOf(primitives.at(p)) === null &&
				!hasField(fieldOf(primitives.at(p), "attributes"), "JOINTS_0");
			if (!whole) { shownAs.push([]); continue; }
			const shown = loadVariants(data, materialReads, primitives.at(p), runs[i].first + p, variants,
				accessors, views, accessorBuffers, accessorViews);
			if (!shown.ok) {
				return Result.err(gltfFailure(shown.error, source,
					`$.meshes[${i}].primitives[${p}].extensions.${VARIANTS}`, sourceName(meshArray.at(i))));
			}
			shownAs.push(shown.value);
		}
	}
	const lights: Vec<GltfLight> = try documentLights(root, source);
	const nodeArray: JsonValue = arrayOf(root, "nodes");
	const nodeCount: int32 = countOf(nodeArray);
	for (let i = 0; i < nodeCount; i++) {
		let nodeCause: string = "";
		const node: Result<GltfNode, GltfError> = loadNode(nodeArray.at(i), lights, nodeCause);
		if (!node.ok) {
			return Result.err(gltfFailure(node.error, source, `$.nodes[${i}]`,
				sourceName(nodeArray.at(i)), nodeCause));
		}
		const skin = node.value.skin;
		if (skin !== null && (skin < 0 || skin >= countOf(arrayOf(root, "skins"))
			|| node.value.mesh < 0)) {
			return Result.err(gltfFailure(GltfError.BadNode, source, `$.nodes[${i}]`,
				sourceName(nodeArray.at(i)),
				"skin node requires a mesh and a valid skin reference"));
		}
		data.nodes.push(node.value);
	}
	data.skins = try loadSkins(root, accessors, nodeCount,
		accessorBuffers, accessorViews, source);
	const _resolved = try resolveMorphNodes(data, runs, source);
	let nodeTargets: Vec<int32> = [];
	for (const node of data.nodes) {
		const morph = node.morph;
		nodeTargets.push(morph === null ? 0 : data.morphs[morph].targetCount);
	}
	let animationCause: string = "";
	let animations = loadAnimations(root, accessors, nodeCount,
		nodeTargets, data.materials, required.includes(POINTER), accessorBuffers, accessorViews, animationCause);
	if (!animations.ok) {
		return Result.err(gltfFailure(animations.error, source, "$.animations", "",
			animationCause));
	}
	data.animations = move animations.value;
	const _instances = try placeInstances(data, nodeArray, accessors, accessorBuffers, accessorViews, source);
	placePrimitives(data, runs, data.nodes.length as int32);
	for (let i = 0; i < data.nodes.length; i++) {
		const mesh: int32 = data.nodes[i].mesh;
		if (mesh >= 0 && mesh < shownAs.length) { data.nodes[i].variants = shownAs[mesh]; }
	}
	const scenes: JsonValue = arrayOf(root, "scenes");
	if (isNull(scenes)) { return Result.err(gltfFailure(GltfError.NotGltf, source, "$.scenes")); }
	const sceneIndex: int32 = intField(root, "scene", 0);
	const scene: JsonValue = scenes.at(sceneIndex);
	if (isNull(scene) || scene.kind != JsonKind.Object) {
		return Result.err(gltfFailure(GltfError.NotGltf, source, "$.scene"));
	}
	if (!isArrayOrAbsent(scene, "nodes")) {
		return Result.err(gltfFailure(GltfError.Unsupported, source,
			`$.scenes[${sceneIndex}].nodes`));
	}
	const roots: JsonValue = arrayOf(scene, "nodes");
	const rootCount: int32 = countOf(roots);
	for (let i = 0; i < rootCount; i++) {
		const rootNode: int32 = intValue(roots.at(i));
		if (rootNode < 0) {
			return Result.err(gltfFailure(GltfError.Unsupported, source,
				`$.scenes[${sceneIndex}].nodes[${i}]`));
		}
		data.sceneRoots.push(rootNode);
	}
	const valid: Result<int32, GltfError> = validateGltfGraph(data);
	if (!valid.ok) {
		return Result.err(gltfFailure(valid.error, source, "$.nodes", "",
			"node graph, skin references, joint hierarchy, or canonical influences are invalid"));
	}
	const turned = turnMirrored(data);
	if (!turned.ok) { return Result.err(gltfFailure(turned.error, source, "$.nodes")); }
	return Result.ok({ data: move data, left: move left, binaryStart: 0 });
}

export function loadGltf(
	json: string,
	buffer: Readonly<Span<uint8>>,
	materials: GltfMaterialImport = GltfMaterialImport.Legacy,
	files: Vec<GltfFile> | null = null,
): Result<GltfData, GltfError> {
	let decoded = loadGltfDetailed(json, buffer, "<memory>", materials, files);
	if (!decoded.ok) { return Result.err(decoded.error.code); }
	return Result.ok(move decoded.value);
}

export function loadGltfDetailed(
	json: string,
	buffer: Readonly<Span<uint8>>,
	source: string = "<memory>",
	materials: GltfMaterialImport = GltfMaterialImport.Legacy,
	files: Vec<GltfFile> | null = null,
): Result<GltfData, GltfDiagnostic> {
	let read = try decodeGltf(try parsedGltf(json, source), buffer, false, source, importOf(materials), gltfInputs(files));
	return Result.ok(move read.data);
}

function uint32At(bytes: Readonly<Span<uint8>>, at: int32): uint32 {
	return (bytes[at] as uint32)
		| ((bytes[at + 1] as uint32) << (8 as uint32))
		| ((bytes[at + 2] as uint32) << (16 as uint32))
		| ((bytes[at + 3] as uint32) << (24 as uint32));
}

// Chunk layout and checks from glTF 2.0.1 §4.4: a JSON chunk first, an optional BIN chunk
// second, every chunk 4-byte aligned, unknown chunks after those two ignored.
function openGlb(
	bytes: Readonly<Span<uint8>>,
	source: string,
): Result<GltfDocument, GltfDiagnostic> {
	const total: int32 = bytes.length as int32;
	if (total < GLB_HEADER_LENGTH + GLB_CHUNK_HEADER_LENGTH) {
		return Result.err(gltfFailure(GltfError.NotGlb, source, "$.glb.header"));
	}
	if (uint32At(bytes, 0) != GLB_MAGIC || uint32At(bytes, 4) != GLB_VERSION
		|| uint32At(bytes, 8) != (total as uint32)) {
		return Result.err(gltfFailure(GltfError.NotGlb, source, "$.glb.header"));
	}
	let at: int32 = GLB_HEADER_LENGTH;
	let json: string = "";
	let binaryStart: int32 = 0;
	let binaryEnd: int32 = 0;
	let chunk: int32 = 0;
	while (at < total) {
		if (total - at < GLB_CHUNK_HEADER_LENGTH) {
			return Result.err(gltfFailure(GltfError.NotGlb, source, `$.glb.chunks[${chunk}]`));
		}
		const length: uint32 = uint32At(bytes, at);
		const kind: uint32 = uint32At(bytes, at + 4);
		const start: int32 = at + GLB_CHUNK_HEADER_LENGTH;
		if (length > ((total - start) as uint32) || length % (4 as uint32) != 0) {
			const cause: string = `chunk length ${length} at byte ${at} exceeds file bounds ` +
				"or is not 4-byte aligned";
			return Result.err(gltfFailure(GltfError.NotGlb, source,
				`$.glb.chunks[${chunk}]`, "", cause));
		}
		const end: int32 = start + (length as int32);
		if (chunk == 0) {
			if (kind != GLB_CHUNK_JSON) {
				return Result.err(gltfFailure(GltfError.NotGlb, source, "$.glb.chunks[0]", "",
					"first chunk must contain JSON"));
			}
			let text: uint8[] = [];
			for (let i = start; i < end; i++) { text.push(bytes[i]); }
			json = text.asString();
		} else if (chunk == 1 && kind == GLB_CHUNK_BIN) {
			binaryStart = start;
			binaryEnd = end;
		} else if (kind == GLB_CHUNK_JSON || kind == GLB_CHUNK_BIN) {
			return Result.err(gltfFailure(GltfError.NotGlb, source, `$.glb.chunks[${chunk}]`, "",
				"JSON or BIN chunk is duplicated or out of order"));
		}
		at = end;
		chunk += 1;
	}
	return Result.ok({
		root: try parsedGltf(json, source), fromGlb: true, binaryStart: binaryStart, binaryEnd: binaryEnd,
	});
}

export function loadGlbDetailed(
	bytes: Readonly<Span<uint8>>,
	source: string = "<memory>",
	materials: GltfMaterialImport = GltfMaterialImport.Legacy,
	files: Vec<GltfFile> | null = null,
): Result<GltfData, GltfDiagnostic> {
	return decodeDocument(try openGlb(bytes, source), bytes, source, materials, files);
}

// A .glb, told by its magic as three.js does (GLTFLoader.js parse), or a .gltf's JSON.
export function openDocument(
	bytes: Readonly<Span<uint8>>,
	source: string,
): Result<GltfDocument, GltfDiagnostic> {
	if (bytes.length >= 4 && uint32At(bytes, 0) == GLB_MAGIC) { return openGlb(bytes, source); }
	let text: uint8[] = [];
	for (const byte of bytes) { text.push(byte); }
	return Result.ok({
		root: try parsedGltf(text.asString(), source), fromGlb: false, binaryStart: 0, binaryEnd: 0,
	});
}

// The files the document's buffers name, as written.
export function bufferUris(document: GltfDocument, meshopt: MeshoptDecoder | null = meshoptDecoder()): string[] {
	const uris: string[] = [];
	const buffers: JsonValue = arrayOf(document.root, "buffers");
	if (isNull(buffers) || buffers.kind != JsonKind.Array) { return uris; }
	for (let i = 0; i < countOf(buffers); i++) {
		// Nothing reads a fallback once its views are decoded (PlayCanvas meshopt-compression.js:28-33).
		if (meshopt !== null && isFallback(buffers.at(i))) { continue; }
		const uri: JsonValue = fieldOf(buffers.at(i), "uri");
		if (isNull(uri) || uri.kind != JsonKind.String || uri.strVal.startsWith("data:")) { continue; }
		if (!uris.includes(uri.strVal)) { uris.push(uri.strVal); }
	}
	return uris;
}

// `bytes` are those openDocument read.
export function readDocument(
	document: GltfDocument,
	bytes: Readonly<Span<uint8>>,
	source: string,
	materials: GltfMaterialImport,
	inputs: Readonly<GltfInputs>,
): Result<GltfRead, GltfDiagnostic> {
	let read = try decodeGltf(document.root, bytes[document.binaryStart..document.binaryEnd], document.fromGlb,
		source, materials, inputs);
	read.binaryStart = document.binaryStart;
	return Result.ok(move read);
}

// readDocument with every image decoded.
export function decodeDocument(
	document: GltfDocument,
	bytes: Readonly<Span<uint8>>,
	source: string,
	materials: GltfMaterialImport,
	files: Vec<GltfFile> | null,
): Result<GltfData, GltfDiagnostic> {
	let read = try readDocument(document, bytes, source, importOf(materials), gltfInputs(files));
	return Result.ok(move read.data);
}

export function loadGlb(
	bytes: Readonly<Span<uint8>>,
	materials: GltfMaterialImport = GltfMaterialImport.Legacy,
	files: Vec<GltfFile> | null = null,
): Result<GltfData, GltfError> {
	let decoded = loadGlbDetailed(bytes, "<memory>", materials, files);
	if (!decoded.ok) { return Result.err(decoded.error.code); }
	return Result.ok(move decoded.value);
}
