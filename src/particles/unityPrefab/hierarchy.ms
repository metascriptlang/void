import { vec3, Vec3 } from "../../math/math3d";
import { CollisionPlane } from "../asset";
import { PrefabError, PrefabErrorKind } from "./error";
import { MAX_DEPTH, PrefabDocument, PrefabFile } from "./yaml";
import { Place } from "./place";

const TRANSFORM: int32 = 4;
const RIGIDBODY_2D: int32 = 50;
const RIGIDBODY: int32 = 54;
const PARTICLE_SYSTEM: int32 = 198;
const RECT_TRANSFORM: int32 = 224;
const PREFAB_INSTANCE: int32 = 1001;

// The path of an error in the prefab's own tree.
const HIERARCHY: string = "hierarchy";

export function documentOf(this file: PrefabFile, fileId: string): int32 | null {
	for (let i = 0; i < (file.documents.length as int32); i++) {
		if (file.documents[i].fileId == fileId) { return i; }
	}
	return null;
}

export function placeOf(this file: PrefabFile, document: int32, path: string): Place {
	return { file, node: file.documents[document].body, path };
}

export function isTransform(this document: PrefabDocument): boolean {
	return document.classId == TRANSFORM || document.classId == RECT_TRANSFORM;
}

export function hasRigidbody(this file: PrefabFile): boolean {
	for (let i = 0; i < (file.documents.length as int32); i++) {
		const classId: int32 = file.documents[i].classId;
		if (classId == RIGIDBODY || classId == RIGIDBODY_2D) { return true; }
	}
	return false;
}

// The document of class `classId` among the components of the GameObject of document `document`. An
// error names a field of `path`.
export function componentOf(
	this file: PrefabFile, document: int32, classId: int32, path: string,
): Result<int32 | null, PrefabError> {
	const object: int32 | null = file.documentOf(
		try file.placeOf(document, path).reference("m_GameObject"),
	);
	if (object == null) { return Result.ok(null); }
	for (const item of try file.placeOf(object, path).items("m_Component")) {
		const entry: Place = { ...item, path };
		const component: int32 | null = file.documentOf(try entry.reference("component"));
		if (component != null && file.documents[component].classId == classId) {
			return Result.ok(component);
		}
	}
	return Result.ok(null);
}

// Depth-first from a transform: the particle systems on its GameObject, then its children's.
function collect(
	file: PrefabFile, transform: int32, depth: int32, ref order: Vec<int32>,
): Result<void, PrefabError> {
	if (depth > MAX_DEPTH) {
		return Result.err({
			kind: PrefabErrorKind.Syntax,
			path: HIERARCHY,
			detail: `transform hierarchy deeper than ${MAX_DEPTH}`,
		});
	}
	const system: int32 | null = try file.componentOf(transform, PARTICLE_SYSTEM, HIERARCHY);
	if (system != null) { order.push(system); }
	for (const item of try file.placeOf(transform, HIERARCHY).items("m_Children")) {
		const entry: Place = { ...item, path: HIERARCHY };
		const child: int32 | null = file.documentOf(try entry.text("fileID"));
		if (child == null) {
			return Result.err({
				kind: PrefabErrorKind.BadReference,
				path: HIERARCHY,
				detail: "a child transform is not in the prefab",
			});
		}
		try collect(file, child, depth + 1, order);
	}
	return Result.ok(null);
}

// The documents of the prefab's particle systems, in hierarchy order.
export function systemsOf(file: PrefabFile): Result<Vec<int32>, PrefabError> {
	for (let d = 0; d < (file.documents.length as int32); d++) {
		if (file.documents[d].classId == PREFAB_INSTANCE) {
			return Result.err({
				kind: PrefabErrorKind.Unsupported,
				path: "PrefabInstance",
				detail: "a nested or variant prefab has overrides to resolve",
			});
		}
	}
	let order: Vec<int32> = [];
	for (let d = 0; d < (file.documents.length as int32); d++) {
		if (!file.documents[d].isTransform() || file.documents[d].body == null) { continue; }
		const father: string = try file.placeOf(d, HIERARCHY).reference("m_Father");
		if (father == "0") { try collect(file, d, 0, order); }
	}
	if (order.length == 0) {
		return Result.err({
			kind: PrefabErrorKind.NoParticleSystem,
			path: "ParticleSystem",
			detail: "the prefab has no ParticleSystem component",
		});
	}
	return Result.ok(order);
}

function rotate(q: Vec3, w: float32, v: Vec3): Vec3 {
	const t: Vec3 = vec3(
		2.0 * (q.y * v.z - q.z * v.y), 2.0 * (q.z * v.x - q.x * v.z), 2.0 * (q.x * v.y - q.y * v.x),
	);
	return vec3(
		v.x + w * t.x + (q.y * t.z - q.z * t.y),
		v.y + w * t.y + (q.z * t.x - q.x * t.z),
		v.z + w * t.z + (q.x * t.y - q.y * t.x),
	);
}

// A collision plane from a Transform document: its world position and its up axis, with the
// prefab root at the origin.
export function planeOf(
	file: PrefabFile, transform: int32, path: string,
): Result<CollisionPlane, PrefabError> {
	let next: int32 | null = transform;
	let point: Vec3 = vec3(0.0, 0.0, 0.0);
	let normal: Vec3 = vec3(0.0, 1.0, 0.0);
	for (let depth = 0; depth < MAX_DEPTH; depth++) {
		if (next == null) { break; }
		const at: Place = file.placeOf(next, path);
		const turn: Place = { ...(try at.field("m_LocalRotation")), path };
		const q: Vec3 = vec3(try turn.number("x"), try turn.number("y"), try turn.number("z"));
		const w: float32 = try turn.number("w");
		const position: Vec3 = try at.vector("m_LocalPosition");
		const scale: Vec3 = try at.vector("m_LocalScale");
		if (depth == 0) {
			point = position;
		} else {
			const scaled: Vec3 = vec3(point.x * scale.x, point.y * scale.y, point.z * scale.z);
			const turned: Vec3 = rotate(q, w, scaled);
			point = vec3(position.x + turned.x, position.y + turned.y, position.z + turned.z);
		}
		normal = rotate(q, w, normal);
		const father: string = try at.reference("m_Father");
		next = father == "0" ? null : file.documentOf(father);
	}
	return Result.ok({ point, normal });
}
