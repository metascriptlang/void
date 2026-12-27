import { Mat4, Vec4 } from "../../math/math3d";
import { SkinPose, jointsLive } from "../skinPose";
import { SkinGeometry, boundsCurrent } from "../skinGeometry";
import { MeshLodPick } from "../meshLod";
import { Bounds3D } from "../bounds";
import { CullingCollider } from "../frustum";
import { MeshData } from "../meshData";
import {
	VertexLayout,
	vertexLayoutOf,
	readsInstanceRows,
	ProgramKey,
	storesJoints,
} from "../gpu3d";
import { GpuMesh } from "./gpuMesh";
import { MeshId, MaterialId, hasMesh } from "./handles";
import { DrawContext } from "./context";
import { MorphInstance } from "./meshTargets";

export struct DrawRange {
	base: int32;
	count: int32;
}

export struct DrawItem {
	mesh: MeshId;
	material: MaterialId;
	world: Mat4;
	order: int32;
	skin: SkinPose | null;
	skinGeometry: SkinGeometry | null;
	skinPalette: int32;
	range: DrawRange | null;
	instances: InstanceRun | null;
	// Null too for a morph the CPU deforms, whose mesh is already moved.
	morph: MorphInstance | null;
	lod: MeshLodPick | null;
	lodCulled: boolean;
	lodSource: int32 | null;
	lodRatio: float64;
	notShadowCaster: boolean;
	notShadowReceiver: boolean;
	// Multiplies the item's vertex colours and leaves its batch whole; null for white. A mesh the
	// GPU morphs has no room for one in its row.
	color: Vec4 | null;
	// The shape the item is culled by in place of its mesh bounds (scene.ms setCullingCollider);
	// null culls by the bounds.
	collider: CullingCollider | null;
}

export function programOf(
	this item: Readonly<DrawItem>,
	drawn: Readonly<Span<ProgramKey>>,
): ProgramKey {
	return drawnFor(drawn[item.material.index], item.notShadowReceiver, item.morph !== null);
}

// The key a material's item draws with: a non-receiver draws it unshadowed, a mesh the GPU morphs
// with the morph.
export function drawnFor(key: ProgramKey, notReceiver: boolean, morphed: boolean): ProgramKey {
	const unshadowed: boolean = notReceiver && key.shadowed;
	if (!unshadowed && !morphed) { return key; }
	return {
		...key, shadowed: key.shadowed && !unshadowed, shadowPcf5: key.shadowPcf5 && !unshadowed,
		morphed: morphed,
	};
}

// The box an item's mesh stays in, in the space its world matrix moves.
export function localBounds(
	this item: Readonly<DrawItem>, meshes: Readonly<Span<MeshData>>,
): Bounds3D {
	const morph = item.morph;
	return morph !== null ? morph.bounds : meshes[item.mesh.index].bounds;
}

// The instance rows a mesh item draws its mesh once each for, in place of the one row its world
// matrix makes: `count` rows of the MeshInstances stream `stream` from row `first`
// (docs/PARTICLES-RENDER.md A.2.1).
export struct InstanceRun {
	stream: MeshId;
	first: int32;
	count: int32;
}

export function validRange(this item: Readonly<DrawItem>, total: int32): boolean {
	const range = item.range;
	return range === null || (range.base >= 0 && range.count >= 0 &&
		range.base <= total && range.count <= total - range.base);
}

export function validInstances(
	this item: Readonly<DrawItem>,
	context: DrawContext,
	program: ProgramKey,
): boolean {
	const run = item.instances;
	if (run === null) { return true; }
	if (program.skinned || !readsInstanceRows(vertexLayoutOf(program)) ||
		!context.hasMesh(run.stream)) {
		return false;
	}
	const stream: GpuMesh = context.meshes[run.stream.index];
	return stream.layout == VertexLayout.MeshInstances && run.first >= 0 &&
		run.count >= 0 && run.first <= stream.instanceCount &&
		run.count <= stream.instanceCount - run.first;
}

export function skinPoseOf(this item: Readonly<DrawItem>): Readonly<SkinPose> | null {
	const geometry = item.skinGeometry;
	return geometry === null ? item.skin : geometry.pose;
}

export function validSkin(this item: Readonly<DrawItem>, program: ProgramKey): boolean {
	const geometry = item.skinGeometry;
	if (geometry !== null && (item.skin !== null || !geometry.boundsCurrent())) { return false; }
	const pose = item.skinPoseOf();
	if (!program.skinned) { return pose === null; }
	if (pose === null || !pose.ready || item.skinPalette < 0 ||
		item.skinPalette >= pose.palettes.length || !pose.jointsLive()) { return false; }
	return !program.jointStorage || item.jointBase() >= 0;
}

// Whether `item` can share an instanced draw with `first`: the same mesh, material and range,
// and nothing but a world matrix of its own.
export function sameBatch(this first: Readonly<DrawItem>, item: Readonly<DrawItem>): boolean {
	return alone(first) && first.takesIn(item);
}

// sameBatch once `first` is known to be alone: what the device and the material answered for its
// skin holds for another skin of that material.
export function takesIn(this first: Readonly<DrawItem>, item: Readonly<DrawItem>): boolean {
	const range = item.range;
	const firstRange = first.range;
	const sameRange: boolean = range === null ? firstRange === null :
		firstRange !== null && range.base == firstRange.base && range.count == firstRange.count;
	return item.mesh.index == first.mesh.index && item.mesh.generation == first.mesh.generation &&
		item.material.index == first.material.index &&
		item.material.generation == first.material.generation && sameRange &&
		item.notShadowReceiver == first.notShadowReceiver &&
		(item.morph === null) == (first.morph === null) && item.instances === null &&
		(item.skinPoseOf() === null) == (first.skinPoseOf() === null) &&
		(item.skinPoseOf() === null || item.jointBase() >= 0);
}

export function alone(item: Readonly<DrawItem>): boolean {
	if (item.instances !== null) { return false; }
	if (item.skin === null && item.skinGeometry === null) { return true; }
	const pose = item.skinPoseOf();
	return item.jointBase() >= 0 && storesJoints() && pose !== null &&
		pose.scene.context.materials[item.material.index].appFamily == 0;
}

// The first joint of the item's palette in the joint buffer, -1 for an item that is not skinned.
export function jointBase(this item: Readonly<DrawItem>): int32 {
	const pose = item.skinPoseOf();
	if (pose === null || item.skinPalette < 0 || item.skinPalette >= pose.jointBases.length) {
		return -1;
	}
	return pose.jointBases[item.skinPalette];
}
