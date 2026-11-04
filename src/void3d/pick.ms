// The picking half of h3d.scene.Interactive and h3d.scene.Scene.rayCastEventTargets (its
// non-physics branch): a ray against the visible meshes under pickable nodes, each tested
// against its bounds and then its triangles, the nearest hit kept.

import { Vec3, Mat4, vec3 } from "../math/math3d";
import { Bounds3D } from "./bounds";
import { Sphere3D } from "./sphere";
import { MeshData, MeshRayHit, Uv } from "./meshData";
import { rayIntersection, rayIntersectionElements, deformIfStale } from "./skinGeometry";
import { DrawContext, DrawRange } from "./draw";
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
}

const MESH_MISS: MeshRayHit = { distance: -1.0, uv: null };

const SPHERE_REJECT_MARGIN: float32 = 1.001;

const MISS: MeshHit = { distance: -1.0, point: { x: 0.0, y: 0.0, z: 0.0 }, uv: null };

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
		if (!scene.nodes[index].flags.has(NodeFlag.Visible)) { continue; }
		const owner: int32 = scene.ownerOnLayers(index, layers);
		if (owner != NO_NODE_3D) {
			const hit: MeshHit = try scene.nodeHit(index, ray);
			const nearer: boolean = best.distance < 0.0 || hit.distance < best.distance;
			if (hit.distance >= 0.0 && nearer) {
				best = {
					owner: scene.nodeIdAt(owner),
					mesh: scene.nodeIdAt(index),
					distance: hit.distance,
					point: hit.point,
					uv: hit.uv,
				};
			}
		}
		top = scene.pushChildren(index, top);
	}
	if (best.distance < 0.0) { return Result.err(PickError.NothingHit); }
	return Result.ok(best);
}

export function pickEachOn(
	scene: Scene3D, ray: Ray, layers: uint32,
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
		if (!scene.nodes[index].flags.has(NodeFlag.Visible)) { continue; }
		const owner: int32 = scene.ownerOnLayers(index, layers);
		if (owner != NO_NODE_3D) {
			const hit: MeshHit = try scene.nodeHit(index, ray);
			if (hit.distance >= 0.0) {
				const found: PickHit = {
					owner: scene.nodeIdAt(owner),
					mesh: scene.nodeIdAt(index),
					distance: hit.distance,
					point: hit.point,
					uv: hit.uv,
				};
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
	if (geometry === null) {
		return Result.ok(context.meshData[instance.mesh.index].meshHit(
			face, scene.nodes[index].world, ray, instance.range,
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
	});
}

function stopOnRange(range: Readonly<DrawRange>): void {
	console.log(`void3d: pick of a mesh node whose draw range ${range.base}+${range.count} ` +
		"does not fit its mesh data");
	unreachable;
}

function pickableOwner(this scene: Scene3D, index: int32): int32 {
	let at: int32 = index;
	while (at != NO_NODE_3D) {
		if (scene.nodes[at].flags.has(NodeFlag.Pickable)) { return at; }
		at = scene.nodes[at].parent;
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
	return { distance: (point - ray.origin).length(), point: point, uv: hit.uv };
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
