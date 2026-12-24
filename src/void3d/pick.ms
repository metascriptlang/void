// The picking half of h3d.scene.Interactive and h3d.scene.Scene.rayCastEventTargets (its
// non-physics branch): a ray against the visible meshes under pickable nodes, each tested
// against its bounds and then its triangles, the nearest hit kept.

import { Vec3, Mat4, vec3 } from "../math/math3d";
import { stop } from "./stop";
import { Bounds3D } from "./bounds";
import { Sphere3D } from "./sphere";
import { MeshData, MeshRayHit, Uv } from "./meshData";
import {
	rayIntersection, rayIntersectionElements, deformIfStale, setSourceVertices,
} from "./skinGeometry";
import { deform } from "./morphGeometry";
import { DrawContext, DrawRange, MESH_INSTANCE_STRIDE } from "./draw";
import { Face } from "../gpu/state";
import { Ray } from "./ray";
import { DEFAULT_LAYERS, layersTest } from "./layers";
import {
	Scene3D,
	NodeId3D,
	NodeKind,
	NodeFlag,
	NO_NODE_3D,
	NO_NODE_ID,
	rowMatrix,
	syncWorld,
	syncSceneGeometry,
	SceneSyncError,
} from "./scene";

export struct PickHit {
	owner: NodeId3D;
	mesh: NodeId3D;
	distance: float32;
	point: Vec3;
	uv: Uv | null;
}

export enum PickError {
	NothingHit,
	SkinGeometry,
	MorphGeometry,
}

struct MeshHit {
	distance: float32;
	point: Vec3;
	uv: Uv | null;
	instance: int32;
}

const MESH_MISS: MeshRayHit = { distance: -1.0, uv: null };

const SPHERE_REJECT_MARGIN: float32 = 1.001;

const MISS: MeshHit = { distance: -1.0, point: { x: 0.0, y: 0.0, z: 0.0 }, uv: null, instance: -1 };

// PENDING3D: pick-owner-is-a-flag
// PENDING3D: pick-distance-from-ray-origin
export function pickNearest(scene: Scene3D, ray: Ray): Result<PickHit, PickError> {
	scene.requireOpen("pickNearest");
	return pickNearestOn(scene, ray, DEFAULT_LAYERS);
}

export function pickNearestOn(
	scene: Scene3D, ray: Ray, layers: uint32,
): Result<PickHit, PickError> {
	scene.requireOpen("pickNearestOn");
	const _synced: int32 = try syncForPick(scene);
	let best: PickHit = {
		owner: NO_NODE_ID,
		mesh: NO_NODE_ID,
		distance: -1.0,
		point: ray.origin,
		uv: null,
	};
	let top: int32 = 0;
	scene.stack[top] = scene.root;
	top = top + 1;
	while (top > 0) {
		top = top - 1;
		const index: int32 = scene.stack[top];
		if (!scene.flags[index].has(NodeFlag.Visible)) { continue; }
		const owner: int32 = scene.ownerOnLayers(index, layers);
		if (owner != NO_NODE_3D) {
			const hit: MeshHit = try scene.nodeHit(index, ray);
			const nearer: boolean = best.distance < 0.0 || hit.distance < best.distance;
			if (hit.distance >= 0.0 && nearer) {
				best = scene.pickHitOf(owner, index, hit);
			}
		}
		top = scene.pushChildren(index, top);
	}
	if (best.distance < 0.0) { return Result.err(PickError.NothingHit); }
	return Result.ok(best);
}

// `except` are nodes whose meshes are not tested.
export function pickEachOn(
	scene: Scene3D, ray: Ray, layers: uint32, except: Readonly<Span<int32>> = [],
): Result<Vec<PickHit>, PickError> {
	scene.requireOpen("pickEachOn");
	const _synced: int32 = try syncForPick(scene);
	let hits: Vec<PickHit> = [];
	let top: int32 = 0;
	scene.stack[top] = scene.root;
	top = top + 1;
	while (top > 0) {
		top = top - 1;
		const index: int32 = scene.stack[top];
		if (!scene.flags[index].has(NodeFlag.Visible)) { continue; }
		const owner: int32 = scene.ownerOnLayers(index, layers);
		if (owner != NO_NODE_3D && !holds(except, owner)) {
			const hit: MeshHit = try scene.nodeHit(index, ray);
			if (hit.distance >= 0.0) {
				const found: PickHit = scene.pickHitOf(owner, index, hit);
				const at: int32 = indexOfOwner(hits, owner);
				if (at < 0) {
					hits.push(found);
				} else if (hit.distance < hits[at].distance) {
					hits[at] = found;
				}
			}
		}
		top = scene.pushChildren(index, top);
	}
	return Result.ok(move hits);
}

// Whether a visible mesh that writes depth, pickable or not, meets the ray before `reach`; `except`
// and what stands under it do not count.
export function coveredBefore(
	scene: Scene3D, ray: Ray, reach: float32, except: NodeId3D, layers: uint32,
): Result<boolean, PickError> {
	scene.requireOpen("coveredBefore");
	const _synced: int32 = try syncForPick(scene);
	let top: int32 = 1;
	scene.stack[0] = scene.root;
	while (top > 0) {
		top = top - 1;
		const index: int32 = scene.stack[top];
		if (index == except.index || !scene.flags[index].has(NodeFlag.Visible)) { continue; }
		if (scene.nodes[index].kind == NodeKind.Mesh &&
			layersTest(scene.nodes[index].layers, layers) && writesDepth(scene, index)) {
			const hit: MeshHit = try scene.nodeHit(index, ray);
			if (hit.distance >= 0.0 && hit.distance < reach) { return Result.ok(true); }
		}
		top = scene.pushChildren(index, top);
	}
	return Result.ok(false);
}

function writesDepth(scene: Scene3D, index: int32): boolean {
	const material = scene.meshes[scene.nodes[index].payload].material;
	return scene.context.materials[material.index].pass.depthWrite;
}

function pickHitOf(this scene: Scene3D, owner: int32, mesh: int32, hit: MeshHit): PickHit {
	return {
		owner: scene.nodeIdAt(owner),
		mesh: scene.nodeIdAt(mesh),
		distance: hit.distance,
		point: hit.point,
		uv: hit.uv,
	};
}

function holds(nodes: Readonly<Span<int32>>, index: int32): boolean {
	for (const node of nodes) { if (node == index) { return true; } }
	return false;
}

function indexOfOwner(hits: Readonly<Span<PickHit>>, owner: int32): int32 {
	for (let i = 0; i < (hits.length as int32); i++) {
		if (hits[i].owner.index == owner) { return i; }
	}
	return -1;
}

function syncForPick(scene: Scene3D): Result<int32, PickError> {
	const synced: int32 = syncWorld(scene);
	const geometry = syncSceneGeometry(scene);
	if (!geometry.ok) {
		return Result.err(geometry.error == SceneSyncError.Skin
			? PickError.SkinGeometry : PickError.MorphGeometry);
	}
	return Result.ok(synced);
}

function ownerOnLayers(this scene: Scene3D, index: int32, layers: uint32): int32 {
	const seen: boolean = layersTest(scene.nodes[index].layers, layers);
	return seen && scene.nodes[index].kind == NodeKind.Mesh
		? scene.pickableOwner(index)
		: NO_NODE_3D;
}

function pushChildren(this scene: Scene3D, index: int32, top: int32): int32 {
	let at: int32 = top;
	const count: int32 = scene.nodes[index].children.length as int32;
	for (let i = count - 1; i >= 0; i--) {
		scene.stack[at] = scene.nodes[index].children[i];
		at = at + 1;
	}
	return at;
}

function nodeHit(this scene: Scene3D, index: int32, ray: Ray): Result<MeshHit, PickError> {
	const context: DrawContext = scene.context;
	const instance = scene.meshes[scene.nodes[index].payload];
	const geometry = instance.skinGeometry;
	const face: Face = context.materials[instance.material.index].pass.culling;
	const run = instance.instances;
	if (run !== null) {
		const rows = context.streamRows[run.stream.index];
		const last: int32 = Math.min(run.first + run.count,
			(rows.length as int32) / MESH_INSTANCE_STRIDE) as int32;
		let best: MeshHit = MISS;
		for (let r = run.first; r < last; r++) {
			const hit: MeshHit = context.meshData[instance.mesh.index].meshHit(
				face, rowMatrix(rows, r), ray, instance.range,
			);
			if (hit.distance >= 0.0 && (best.distance < 0.0 || hit.distance < best.distance)) {
				best = { ...hit, instance: r - run.first };
			}
		}
		return Result.ok(best);
	}
	const morph = instance.morph;
	if (instance.morphed !== null && morph !== null) {
		if (!deform(morph.geometry).ok) { return Result.err(PickError.MorphGeometry); }
		const primitive: int32 = instance.morphPrimitive;
		if (geometry === null) {
			return Result.ok(morph.geometry.meshes[primitive].meshHit(
				face, scene.worlds[index], ray, instance.range,
			));
		}
		if (geometry.shape === geometry.resting &&
			!geometry.setSourceVertices(morph.geometry.meshes[primitive].vertices).ok) {
			return Result.err(PickError.MorphGeometry);
		}
	}
	if (geometry === null) {
		return Result.ok(context.meshData[instance.mesh.index].meshHit(
			face, scene.worlds[index], ray, instance.range,
		));
	}
	if (!geometry.deformIfStale().ok) { return Result.err(PickError.SkinGeometry); }
	const range = instance.range;
	const posed = range === null ? geometry.rayIntersection(ray, face)
		: geometry.rayIntersectionElements(ray, face, range.base, range.count);
	if (!posed.ok) { return Result.err(PickError.SkinGeometry); }
	if (posed.value.distance < 0) { return Result.ok(MISS); }
	const point: Vec3 = ray.pointAt(posed.value.distance);
	return Result.ok({
		distance: (point - ray.origin).length(),
		point: point,
		uv: posed.value.uv,
		instance: -1,
	});
}

// The row of `hit`'s instance run the ray hit nearest, counted from the run's first row, as
// three.js InstancedMesh.raycast reports instanceId; -1 when the mesh node draws no run or the
// ray meets none of its rows. `hit` is what pickNearest or pickEach answered for `ray`.
export function pickedInstance(scene: Scene3D, ray: Ray, hit: Readonly<PickHit>): int32 {
	scene.requireOpen("pickedInstance");
	if (!scene.isLive(hit.mesh) || scene.nodes[hit.mesh.index].kind != NodeKind.Mesh) { return -1; }
	if (scene.meshes[scene.nodes[hit.mesh.index].payload].instances === null) { return -1; }
	const found = scene.nodeHit(hit.mesh.index, ray);
	return found.ok ? found.value.instance : -1;
}

function stopOnRange(range: Readonly<DrawRange>): void {
	stop(`pick of a mesh node whose draw range ${range.base}+${range.count} ` +
		"does not fit its mesh data");
}

function pickableOwner(this scene: Scene3D, index: int32): int32 {
	let at: int32 = index;
	while (at != NO_NODE_3D) {
		if (scene.flags[at].has(NodeFlag.Pickable)) { return at; }
		at = scene.parents[at];
	}
	return NO_NODE_3D;
}

// Heaps' ObjectCollider over OptimizedCollider(bounds, polygon), except that a ray starting
// inside the bounds still reaches the triangles: getCollider() never yields the
// OptimizedCollider that rayCastEventTargets would set checkInside on (Scene.hx:331).
// PENDING3D: pick-origin-inside-bounds
function meshHit(
	this data: MeshData, culling: Face, world: Mat4, ray: Ray, range: Readonly<DrawRange> | null,
): MeshHit {
	const box: Bounds3D = data.bounds;
	if (box.isEmpty()) { return MISS; }
	if (ray.missesWorldSphere(box, world)) { return MISS; }
	const local: Ray = ray.transformed(world.inverseAffine());
	if (box.rayIntersection(local) < 0.0 && !box.contains(local.origin)) { return MISS; }
	const face: Face = seenThrough(culling, world);
	let hit: MeshRayHit = MESH_MISS;
	if (range === null) {
		hit = data.rayIntersection(local, face);
	} else {
		const ranged = data.rayIntersectionElements(local, face, range.base, range.count);
		if (ranged.ok) { hit = ranged.value; } else { stopOnRange(range); }
	}
	if (hit.distance < 0.0) { return MISS; }
	const point: Vec3 = local.pointAt(hit.distance) * world;
	return { distance: (point - ray.origin).length(), point: point, uv: hit.uv, instance: -1 };
}

// The box's bounding sphere carried to world space, its radius grown by the longest scaled
// axis and by a rounding margin, so a miss costs a point transform instead of the matrix inverse
// and a ray grazing the box is never rejected. A test that cannot answer (a non-finite input)
// rejects nothing; the exact test below still decides.
function missesWorldSphere(this ray: Ray, box: Bounds3D, world: Mat4): boolean {
	const local: Sphere3D = box.toSphere();
	const scaleX: float32 = vec3(world.m11, world.m12, world.m13).length();
	const scaleY: float32 = vec3(world.m21, world.m22, world.m23).length();
	const scaleZ: float32 = vec3(world.m31, world.m32, world.m33).length();
	const scale: float32 = Math.max(scaleX, Math.max(scaleY, scaleZ)) as float32;
	const radius: float32 = local.radius * scale * SPHERE_REJECT_MARGIN;
	const sphere: Sphere3D = { center: local.center * world, radius: radius };
	const crossed = sphere.rayIntersection(ray);
	return crossed.ok && crossed.value < 0.0;
}

// A mirroring world matrix turns the local winding over on screen, so the face the pass culls
// is the other local one.
function seenThrough(culling: Face, world: Mat4): Face {
	if (world.determinant3x3() >= 0.0) { return culling; }
	return match (culling) {
		Face.Back => Face.Front,
		Face.Front => Face.Back,
		Face.None => Face.None,
	};
}
