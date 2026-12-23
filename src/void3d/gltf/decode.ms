import { jsonArray } from "std/serialize/json/builder";
import { asString, at } from "std/serialize/json/accessors";
import { JsonKind, JsonValue } from "std/serialize/json/types";
import {
	GltfError,
	arrayOf,
	countOf,
	fieldOf,
	hasField,
	intField,
	intValue,
	isArrayOrAbsent,
	isNull,
} from "../gltfJson";
import { GltfLight } from "../gltfLight";
import { PHYSICAL_CAUSE } from "../gltfPhysical";
import { MovedMaterial, PhysicalSource } from "../gltfPhysicalRead";
import { GltfAccessorBuffer, GltfAccessorView } from "../gltfAccessor";
import { MorphData, MorphGeometryError, MorphPrimitiveInput } from "../morphGeometry";
import { MeshData } from "../meshData";
import { GltfDiagnostic, gltfFailure, sourceName } from "./diagnostic";
import { DEFAULT_MATERIAL, GltfVariantMesh, GltfNode, GLTF_DEFAULT_PBR, GltfData } from "./data";
import { GltfMaterialImport, GltfImages, GltfInputs, GltfRead, GltfImageSource } from "./inputs";
import { MaterialRead, defaultRead } from "./materialRead";
import { ImageRead, loadImageView, readImage } from "./images";
import {
	Sampling,
	loadSampler,
	BASIS_TEXTURES,
	BASIS_CAUSE,
	BLOCKS_CAUSE,
	loadTexture,
} from "./textures";
import { loadAnimations, POINTER, movedMaterials } from "./animations";
import { primitivesOf, PrimitiveRun, uniqueName, placePrimitives } from "./primitives";
import { VARIANTS, loadVariants, variantNames } from "./variants";
import { placeInstances } from "./instances";
import { turnMirrored } from "./mirrored";
import { materialIndexOf, TEXTURE_TRANSFORM, loadMaterial } from "./materials";
import { unpackViews } from "./meshoptViews";
import { unpackMeshes } from "./dracoMeshes";
import { readAccessorViews, validateAttributeStrides } from "./accessors";
import { loadSkins, loadSkinMesh } from "./skins";
import { loadMorphTargets, resolveMorphNodes, weightsField } from "./morphs";
import { lineModeOf, loadLines, lineMaterial } from "./lines";
import { loadMesh } from "./meshes";
import { loadNode, documentLights } from "./nodes";
import { loadBuffer } from "./buffers";
import { substituteWhites, markDataTexels } from "./whites";
import { validateGltfGraph } from "./graph";
import { reads, unreadCause } from "./extensions";

export function decodeGltf(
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
