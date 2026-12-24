// An FBX file, binary or ASCII, from version 7.0 on, into the glTF document gltf.ms reads, as
// Godot's FBXDocument and Facebook's FBX2glTF do. The parts are ported from three.js and from ufbx
// where the two differ and ufbx follows the format; each file says which.

import { GltfImages, GltfMaterialImport } from "./gltf";
import { namedLevels } from "./gltfLevels";
import { childOf } from "./fbxNodes";
import {
	FbxObject,
	FbxScene,
	readFbxScene,
	realProperty,
	realsIn,
	wholeProperty,
} from "./fbxScene";
import { FbxCluster, FbxGeometry, geometryOf, shapeOf, skinOf } from "./fbxMesh";
import { FbxSurface, surfaceOf } from "./fbxMaterials";
import { FbxModel, modelsOf } from "./fbxHierarchy";
import { geometryPose, isAtRest, Pose } from "./fbxTransform";
import { addClips, readStacks, scaledObjects } from "./fbxAnimation";
import { FbxChannel, mixShapes, MorphNode } from "./fbxMorph";
import { ModelDocument, modelNode, ModelRead, PLAIN_MATERIAL } from "./modelDocument";
import { faceCount, primitiveOf, PrimitiveLook, UV_AS_WRITTEN } from "./modelMesh";
import { Affine, determinant, joined, placed, real3, Real3, scaled, undone } from "./modelMath";
import { JsonValue } from "std/serialize/json/types";

const MOST_SHAPE_NUMBERS: int64 = 268435456;

// A geometry read once, however many models draw it.
interface FbxDrawable {
	geometry: FbxGeometry;
	clusters: FbxCluster[];
	channels: FbxChannel[];
	shapeCount: int32;
	// The document's mesh by the materials it is drawn with and whether it is turned inside out.
	meshes: Map<string, int32>;
}

interface FbxBuild {
	scene: FbxScene;
	document: ModelDocument;
	models: FbxModel[];
	modelOf: Map<int32, int32>;
	drawables: Map<int32, FbxDrawable>;
	surfaces: Map<int32, FbxSurface>;
	plain: FbxSurface | null;
	morphs: MorphNode[];
}

function readChannels(
	bytes: Readonly<Span<uint8>>,
	build: FbxBuild,
	object: FbxObject,
	drawable: FbxDrawable,
): Result<void, string> {
	const scene = build.scene;
	const pointCount = (drawable.geometry.mesh.points.length as int32) / 3;
	for (const deformer of object.sources) {
		const blend = scene.objects[deformer.object];
		if (blend.kind != "Deformer" || blend.subtype != "BlendShape") { continue; }
		for (const link of blend.sources) {
			const slider = scene.objects[link.object];
			if (slider.kind != "Deformer" || slider.subtype != "BlendShapeChannel") { continue; }
			const written = try realsIn(bytes, slider.node, "FullWeights");
			let full: Vec<float64> = [];
			const first = drawable.shapeCount;
			for (const target of slider.sources) {
				const shape = scene.objects[target.object];
				if (shape.kind != "Geometry" || shape.subtype != "Shape") { continue; }
				if ((pointCount as int64) * (drawable.shapeCount + 1) * 3 > MOST_SHAPE_NUMBERS) {
					return Result.err("its shapes take more than 1 GiB");
				}
				drawable.geometry.mesh.shapes.push(try shapeOf(bytes, shape, pointCount));
				full.push(full.length < written.length ? written[full.length] : 100.0);
				drawable.shapeCount++;
			}
			// Blender writes the percent beside the properties.
			const field = childOf(slider.node, "DeformPercent");
			const percent = realProperty(
				scene,
				slider,
				"DeformPercent",
				field === null || field.values.length == 0 ? 0.0 : field.values[0].real,
			);
			drawable.channels.push({
				object: link.object,
				first: first,
				full: full,
				percent: percent,
			});
		}
	}
	return Result.ok(null);
}

function drawableOf(
	bytes: Readonly<Span<uint8>>,
	build: FbxBuild,
	index: int32,
): Result<FbxDrawable, string> {
	const known = build.drawables.get(index);
	if (known !== null) { return Result.ok(known); }
	const object = build.scene.objects[index];
	const geometry = geometryOf(bytes, object, build.document);
	if (!geometry.ok) { return Result.err(`mesh "${object.name}": ${geometry.error}`); }
	const drawable: FbxDrawable = {
		geometry: geometry.value,
		clusters: [],
		channels: [],
		shapeCount: 0,
		meshes: new Map<string, int32>(),
	};
	build.drawables.set(index, drawable);
	const clusters = skinOf(bytes, build.scene, object, geometry.value.mesh, build.document);
	if (!clusters.ok) { return Result.err(`mesh "${object.name}": ${clusters.error}`); }
	drawable.clusters = clusters.value;
	const shapes = readChannels(bytes, build, object, drawable);
	if (!shapes.ok) { return Result.err(`mesh "${object.name}": ${shapes.error}`); }
	return Result.ok(drawable);
}

function plainSurface(build: FbxBuild): FbxSurface {
	const known = build.plain;
	if (known !== null) { return known; }
	const surface: FbxSurface = {
		material: build.document.material(PLAIN_MATERIAL),
		textured: false,
		normalMapped: false,
		place: UV_AS_WRITTEN,
		set: "",
		occluded: false,
		occlusionPlace: UV_AS_WRITTEN,
		occlusionSet: "",
	};
	build.plain = surface;
	return surface;
}

function materialsOf(build: FbxBuild, model: FbxObject): int32[] {
	const materials: int32[] = [];
	for (const link of model.sources) {
		if (link.property == "" && build.scene.objects[link.object].kind == "Material") {
			materials.push(link.object);
		}
	}
	return materials;
}

function setNamed(drawable: FbxDrawable, name: string): int32 {
	const sets = drawable.geometry.mesh.uvSets;
	for (let i = 0; i < (sets.length as int32); i++) {
		if (sets[i].name == name) { return i; }
	}
	return 0;
}

// The document's mesh for a geometry drawn with a model's materials, or -1 when it holds no
// triangle.
function meshOf(
	bytes: Readonly<Span<uint8>>,
	build: FbxBuild,
	drawable: FbxDrawable,
	model: FbxObject,
	mirrored: boolean,
): int32 {
	const materials = materialsOf(build, model);
	const key = `${mirrored} ${materials.join(" ")}`;
	const known = drawable.meshes.get(key);
	if (known !== null) { return known; }
	const order: int32[] = [];
	const facesOf = new Map<int32, int32[]>();
	for (let face = 0; face < drawable.geometry.mesh.faceCount(); face++) {
		const slot = drawable.geometry.materials[face];
		const faces = facesOf.get(slot);
		if (faces !== null) { faces.push(face); continue; }
		facesOf.set(slot, [face]);
		order.push(slot);
	}
	const primitives: JsonValue[] = [];
	for (const slot of order) {
		const surface =
			slot < (materials.length as int32)
				? knownSurface(bytes, build, materials[slot])
				: plainSurface(build);
		const look: PrimitiveLook = {
			material: surface.material,
			place: surface.place,
			secondPlace: surface.occlusionPlace,
			textured: surface.textured,
			uvSet: setNamed(drawable, surface.set),
			secondUvSet: surface.occluded ? setNamed(drawable, surface.occlusionSet) : -1,
			// The decoder makes no tangents for a mesh that morphs.
			tangents: surface.normalMapped && drawable.shapeCount > 0,
			mirrored: mirrored,
		};
		const primitive = primitiveOf(
			build.document,
			drawable.geometry.mesh,
			facesOf.get(slot) ?? [],
			look,
		);
		if (primitive !== null) { primitives.push(primitive); }
	}
	const name = drawable.geometry.name == "" ? model.name : drawable.geometry.name;
	const mesh = primitives.length == 0 ? -1 : build.document.mesh(name, primitives);
	drawable.meshes.set(key, mesh);
	return mesh;
}

function knownSurface(bytes: Readonly<Span<uint8>>, build: FbxBuild, material: int32): FbxSurface {
	const known = build.surfaces.get(material);
	if (known !== null) { return known; }
	const surface = surfaceOf(bytes, build.scene, build.scene.objects[material], build.document);
	build.surfaces.set(material, surface);
	return surface;
}

function addWeights(build: FbxBuild, drawable: FbxDrawable, node: int32): void {
	if (drawable.shapeCount == 0) { return; }
	let weights: Vec<float64> = new Array(drawable.shapeCount);
	for (const channel of drawable.channels) { mixShapes(channel, channel.percent, weights); }
	build.document.nodes[node].weights = weights;
	build.morphs.push({ node: node, channels: drawable.channels, shapeCount: drawable.shapeCount });
}

// A mesh that its bones do not move: on the model's own node, or on one below it when the model's
// geometry has a transform of its own.
function addRigid(
	bytes: Readonly<Span<uint8>>,
	build: FbxBuild,
	drawable: FbxDrawable,
	model: FbxModel,
): void {
	const object = build.scene.objects[model.object];
	const own = geometryPose(build.scene, object);
	const sign: float64 = model.mirrored ? -1.0 : 1.0;
	const mirrored = own.scale.x * own.scale.y * own.scale.z * sign < 0.0;
	const mesh = meshOf(bytes, build, drawable, object, mirrored);
	if (mesh < 0) { return; }
	const outer = build.document.nodes[model.outer];
	if (isAtRest(own) && outer.mesh < 0) {
		outer.mesh = mesh;
		addWeights(build, drawable, model.outer);
		return;
	}
	const node = modelNode(`${object.name}_geometry`);
	node.position = scaled(own.position, sign);
	node.turn = own.turn;
	node.scale = nonZero(scaled(own.scale, mirrored ? -sign : sign));
	node.mesh = mesh;
	const index = build.document.node(node);
	outer.children.push(index);
	addWeights(build, drawable, index);
}

function nonZero(scale: Real3): Real3 {
	const least: float64 = 0.000001;
	return real3(
		scale.x == 0.0 ? least : scale.x,
		scale.y == 0.0 ? least : scale.y,
		scale.z == 0.0 ? least : scale.z,
	);
}

function affineOf(pose: Pose): Affine { return placed(pose.position, pose.turn, pose.scale); }

// From the geometry's points to the bone at the time it was bound (ufbx.c
// ufbxi_update_skin_cluster): what the file says, else by where the bone and the model were, else
// by where they rest.
function boundTo(
	build: FbxBuild,
	cluster: FbxCluster,
	bone: FbxModel,
	model: FbxModel,
	own: Affine,
): Affine {
	const written = cluster.fromBone;
	if (written !== null && determinant(written) != 0.0) { return joined(written, own); }
	const boundAt = cluster.boundAt;
	// The file's matrix is in the scene's own space, below the root that converts it.
	const back =
		undone(boundAt === null ? bone.world : joined(build.models[0].world, boundAt)) ??
		undone(bone.world);
	return back === null ? own : joined(joined(back, model.world), own);
}

// The joint's node: the bone's, or an empty one under it when the skin holds the bone already,
// since a skin names a node once.
function jointNode(build: FbxBuild, bone: FbxModel, taken: int32[]): int32 {
	if (!taken.includes(bone.outer)) { return bone.outer; }
	const again = build.document.node(modelNode(`${build.scene.objects[bone.object].name}_joint`));
	build.document.nodes[bone.outer].children.push(again);
	return again;
}

function pushColumn(ref into: Vec<float32>, column: Real3, last: float32): void {
	into.push(column.x as float32);
	into.push(column.y as float32);
	into.push(column.z as float32);
	into.push(last);
}

// `bound` for a joint and a mesh that are each their own reflection in the origin, or are not.
function pushMatrix(ref into: Vec<float32>, bound: Affine, joint: boolean, mesh: boolean): void {
	const turned: float64 = joint == mesh ? 1.0 : -1.0;
	pushColumn(into, scaled(bound.x, turned), 0.0);
	pushColumn(into, scaled(bound.y, turned), 0.0);
	pushColumn(into, scaled(bound.z, turned), 0.0);
	pushColumn(into, scaled(bound.origin, joint ? -1.0 : 1.0), 1.0);
}

// A mesh its bones move. A joint's node hands on its reflection as any node does, so the matrix
// takes it, and the mesh is turned inside out when the bones mirror it as it was bound.
function addSkinned(
	bytes: Readonly<Span<uint8>>,
	build: FbxBuild,
	drawable: FbxDrawable,
	model: FbxModel,
): void {
	const object = build.scene.objects[model.object];
	const own = affineOf(geometryPose(build.scene, object));
	const bones: FbxModel[] = [];
	const bound: Affine[] = [];
	for (const cluster of drawable.clusters) {
		const at = build.modelOf.get(cluster.bone);
		// Its slot stays, since the weights count slots.
		const bone = at === null ? build.models[0] : build.models[at];
		bones.push(bone);
		bound.push(boundTo(build, cluster, bone, model, own));
	}
	if (drawable.geometry.mesh.joints.includes(drawable.clusters.length as int32)) {
		bones.push(model);
		bound.push(own);
	}
	const mirrored = determinant(joined(bones[0].world, bound[0])) < 0.0;
	const mesh = meshOf(bytes, build, drawable, object, mirrored);
	if (mesh < 0) { return; }
	const joints: int32[] = [];
	let matrices: Vec<float32> = [];
	for (let i = 0; i < (bones.length as int32); i++) {
		joints.push(jointNode(build, bones[i], joints));
		pushMatrix(matrices, bound[i], bones[i].mirrored, mirrored);
	}
	const node = modelNode(`${object.name}_skin`);
	node.mesh = mesh;
	node.skin = build.document.skin(joints, matrices);
	const index = build.document.node(node);
	build.document.nodes[model.outer].children.push(index);
	addWeights(build, drawable, index);
}

function noteAttribute(build: FbxBuild, object: FbxObject): void {
	if (object.kind == "NodeAttribute" && object.subtype == "Light") {
		build.document.leaveOut("lights");
	} else if (object.kind == "NodeAttribute" && object.subtype == "Camera") {
		build.document.leaveOut("cameras");
	} else if (object.kind == "Geometry" && object.subtype != "Mesh" && object.subtype != "Shape") {
		build.document.leaveOut(`${object.subtype} geometry`);
	} else if (object.kind == "Constraint") {
		build.document.leaveOut("constraints");
	} else if (object.kind == "Deformer" && object.subtype == "VertexCacheDeformer") {
		build.document.leaveOut("vertex caches");
	}
}

function isLodGroup(object: FbxObject): boolean {
	return object.kind == "NodeAttribute" && object.subtype == "LodGroup";
}

// ufbx.h ufbx_lod_group: a group's children are its levels in order, with a threshold between two,
// a percentage of the screen or a distance.
function addLevels(build: FbxBuild, model: FbxModel): void {
	const scene = build.scene;
	if (model.children.length < 2) { return; }
	for (const link of scene.objects[model.object].sources) {
		const group = scene.objects[link.object];
		if (!isLodGroup(group)) { continue; }
		const finest = build.document.nodes[build.models[model.children[0]].inner];
		let shares: Vec<float64> = [];
		for (let level = 1; level < (model.children.length as int32); level++) {
			finest.levels.push(build.models[model.children[level]].inner);
			const threshold = realProperty(scene, group, `Thresholds|Level${level - 1}`, -1.0);
			if (threshold >= 0.0) { shares.push(threshold / 100.0); }
		}
		if (shares.length == 0) { return; }
		if (wholeProperty(scene, group, "ThresholdsUsedAsPercentage", 0) == 0) {
			build.document.leaveOut("the distances its levels of detail change at");
			return;
		}
		shares.push(0.0);
		finest.coverage = shares;
		return;
	}
}

// By model, whether it is a level of detail, which an artist hides to see another and the reader
// draws all the same.
function levelsAmong(scene: FbxScene, models: readonly FbxModel[]): boolean[] {
	const leveled: boolean[] = new Array(models.length);
	let names: Vec<string> = [];
	for (const model of models) { names.push(scene.objects[model.object].name); }
	for (const model of models) {
		if (
			scene.objects[model.object].sources.some((link) =>
				isLodGroup(scene.objects[link.object]),
			)
		) {
			for (const child of model.children) { leveled[child] = true; }
		}
		for (const group of namedLevels(model.children, names)) {
			for (const level of [group.finest, ...group.lower]) { leveled[level] = true; }
		}
	}
	return leveled;
}

function addModel(
	bytes: Readonly<Span<uint8>>,
	build: FbxBuild,
	model: FbxModel,
	isLevel: boolean,
): Result<void, string> {
	const object = build.scene.objects[model.object];
	const hidden = !isLevel && realProperty(build.scene, object, "Visibility", 1.0) == 0.0;
	for (const link of object.sources) {
		const source = build.scene.objects[link.object];
		if (source.kind != "Geometry" || source.subtype != "Mesh") { continue; }
		if (hidden) { build.document.leaveOut(`the hidden mesh "${object.name}"`); continue; }
		const drawable = try drawableOf(bytes, build, link.object);
		if (drawable.clusters.length > 0) { addSkinned(bytes, build, drawable, model); }
		else { addRigid(bytes, build, drawable, model); }
	}
	return Result.ok(null);
}

function readModel(bytes: Readonly<Span<uint8>>, document: ModelDocument): Result<void, string> {
	const scene = try readFbxScene(bytes);
	const stacks = try readStacks(bytes, scene, document);
	const moved = scaledObjects(stacks);
	const models = try modelsOf(scene, document, (object: int32): boolean => moved.has(object));
	const build: FbxBuild = {
		scene: scene,
		document: document,
		models: models,
		modelOf: new Map<int32, int32>(),
		drawables: new Map<int32, FbxDrawable>(),
		surfaces: new Map<int32, FbxSurface>(),
		plain: null,
		morphs: [],
	};
	for (let at = 0; at < (models.length as int32); at++) {
		build.modelOf.set(models[at].object, at);
	}
	for (const object of scene.objects) { noteAttribute(build, object); }
	const leveled = levelsAmong(scene, models);
	for (let at = 0; at < (models.length as int32); at++) {
		const _added = try addModel(bytes, build, models[at], leveled[at]);
		addLevels(build, models[at]);
		if (!document.ok()) { return Result.ok(null); }
	}
	addClips(document, stacks, models, build.morphs);
	return Result.ok(null);
}

export function readFbx(
	bytes: Readonly<Span<uint8>>, source: string, materials: GltfMaterialImport, images: GltfImages,
): Result<ModelRead, string> {
	const document = new ModelDocument(materials);
	const read = readModel(bytes, document);
	if (!read.ok) { return Result.err(`${source}: ${read.error}`); }
	return document.read(source, materials, images);
}
