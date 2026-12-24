import { Mat4, Vec3 } from "../../math/math3d";
import { DEFAULT_LAYERS, layersTest } from "../layers";
import { objectFrame } from "../objectCollider";
import { PickHit } from "../pick";
import { Ray, pointAt } from "../ray";
import { NodeId3D, Scene3D, isLive } from "../scene";
import { localRay, worldHitDistance } from "../transformCollider";
import { HitShape } from "./events";
import { Interactives, shownUnderRoot } from "./registry";

// The nodes hit by a shape of their own, whose meshes a pointer passes through.
export function shapedNodes(this interactives: Interactives): Vec<int32> {
	let nodes: Vec<int32> = [];
	for (const entry of interactives.entries) {
		if (entry.settings.shape !== null) {
			nodes.push(entry.node.index);
		}
	}
	return nodes;
}

// Where `ray` meets `shape`, which stands where `node` does; null for a miss, and for a node scaled
// to nothing.
function shapeHit(scene: Scene3D, node: NodeId3D, shape: HitShape, ray: Ray): PickHit | null {
	const frame = objectFrame(scene.worlds[node.index]);
	if (!frame.ok) {
		return null;
	}
	const local: Ray = frame.value.localRay(ray);
	const along: float32 = shape(local);
	if (!(along >= 0.0)) {
		return null;
	}
	const distance = frame.value.worldHitDistance(local, along, ray);
	if (!distance.ok) {
		return null;
	}
	const placed: Mat4 = frame.value.mat;
	const point: Vec3 = local.pointAt(along) * placed;
	return { owner: node, mesh: node, distance: distance.value, point: point, uv: null };
}

// Adds a hit for each shown node whose shape `ray` meets; pickEachOn synced the scene's worlds.
export function addShapeHits(
	this interactives: Interactives,
	scene: Scene3D,
	ray: Ray,
	ref hits: Vec<PickHit>,
): void {
	for (const entry of interactives.entries) {
		const shape: HitShape | null = entry.settings.shape;
		if (
			shape === null ||
			!scene.isLive(entry.node) ||
			!shownUnderRoot(scene, entry.node) ||
			!layersTest(scene.nodes[entry.node.index].layers, DEFAULT_LAYERS)
		) {
			continue;
		}
		const hit = shapeHit(scene, entry.node, shape, ray);
		if (hit !== null) {
			hits.push(hit);
		}
	}
}

// Scene.rayCastEventTargets' second look: a hit whose node has a precise shape stands where that is
// met, and behind every other where it is not.
export function refined(
	this interactives: Interactives,
	scene: Scene3D,
	ray: Ray,
	hit: Readonly<PickHit>,
): PickHit {
	const precise: HitShape | null = interactives.settingsOf(hit.owner).preciseShape;
	if (precise === null) {
		return hit;
	}
	const met = shapeHit(scene, hit.owner, precise, ray);
	return met ?? { ...hit, distance: Number.POSITIVE_INFINITY as float32 };
}
