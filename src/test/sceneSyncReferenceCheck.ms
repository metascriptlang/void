import { Vec3, vec3, Mat4, eulerQuat, multiplyAffine } from "../math/math3d";
import { DrawContext } from "../void3d/draw";
import {
	Scene3D, NodeId3D, Transform3D, SceneError,
	addGroup, setLocal, syncWorld, setIgnoreParentTransform, setFollow, toMatrix,
} from "../void3d/scene";

struct Lcg {
	state: uint32;
}

function next(this ref lcg: Lcg, bound: int32): int32 {
	lcg.state = lcg.state * 1664525 + 1013904223;
	return ((lcg.state >> 8) % (bound as uint32)) as int32;
}

function unit(this ref lcg: Lcg): float32 {
	return (lcg.next(2000) as float32) / 1000.0 - 1.0;
}

function randomLocal(ref lcg: Lcg): Transform3D {
	return {
		position: vec3(lcg.unit() * 9.0, lcg.unit() * 9.0, lcg.unit() * 9.0),
		rotation: eulerQuat(lcg.unit(), lcg.unit(), lcg.unit()),
		scale: vec3(1.0 + lcg.unit() * 0.5, 1.0 + lcg.unit() * 0.5, 1.0 + lcg.unit() * 0.5),
	};
}

struct Tree {
	ids: Vec<NodeId3D>;
	parents: Vec<int32>;
	locals: Vec<Transform3D>;
	ignores: Vec<boolean>;
	targets: Vec<int32>;
}

// The world of `node` the way a plain recursion reads the tree: its own matrix on its parent's
// world, or on its follow target's, or alone under an ignored parent.
function referenceWorld(tree: Readonly<Tree>, node: int32): Mat4 {
	const local: Mat4 = toMatrix(tree.locals[node]);
	if (tree.targets[node] >= 0) { return multiplyAffine(local, referenceWorld(tree, tree.targets[node])); }
	if (tree.parents[node] < 0 || tree.ignores[node]) { return local; }
	return multiplyAffine(local, referenceWorld(tree, tree.parents[node]));
}

function sameMatrix(a: Mat4, b: Mat4): boolean {
	return a.m11 == b.m11 && a.m12 == b.m12 && a.m13 == b.m13 &&
		a.m21 == b.m21 && a.m22 == b.m22 && a.m23 == b.m23 &&
		a.m31 == b.m31 && a.m32 == b.m32 && a.m33 == b.m33 &&
		a.m41 == b.m41 && a.m42 == b.m42 && a.m43 == b.m43;
}

// Nodes a row at a time: `shape` 0 picks any earlier parent, 1 the last node (a chain), 2 the
// first few (wide). A tenth ignore their parent, a twentieth follow an earlier node that is not
// their parent. Every round turns a fifth of the nodes, at every depth, then compares each world.
function staysEqualToReference(seed: uint32, count: int32, shape: int32, rounds: int32): boolean {
	let lcg: Lcg = { state: seed };
	const scene: Scene3D = Scene3D.create(DrawContext.withUniformCapacity(0));
	let tree: Tree = { ids: [], parents: [], locals: [], ignores: [], targets: [] };
	for (let i = 0; i < count; i++) {
		let parent: int32 = -1;
		if (i > 0) {
			parent = shape == 1 ? i - 1 : (shape == 2 ? lcg.next(Math.min(i, 4) as int32) : lcg.next(i));
		}
		const local: Transform3D = randomLocal(lcg);
		const id: NodeId3D = addGroup(scene, parent < 0 ? scene.rootId() : tree.ids[parent], local);
		tree.ids.push(id);
		tree.parents.push(parent);
		tree.locals.push(local);
		tree.ignores.push(false);
		tree.targets.push(-1);
		if (i > 2 && lcg.next(10) == 0) {
			tree.ignores[i] = true;
			setIgnoreParentTransform(scene, id, true);
		} else if (i > 2 && lcg.next(20) == 0) {
			const target: int32 = lcg.next(i);
			if (target != parent) {
				tree.targets[i] = target;
				setFollow(scene, id, tree.ids[target]);
			}
		}
	}
	for (let round = 0; round < rounds; round++) {
		const _synced: int32 = syncWorld(scene);
		for (let i = 0; i < count; i++) {
			const world: Result<Mat4, SceneError> = scene.worldOf(tree.ids[i]);
			if (!world.ok || !sameMatrix(world.value, referenceWorld(tree, i))) { return false; }
		}
		for (let i = 0; i < count; i++) {
			if (lcg.next(5) != 0) { continue; }
			tree.locals[i] = randomLocal(lcg);
			setLocal(scene, tree.ids[i], tree.locals[i]);
		}
	}
	return true;
}

test "worlds after syncWorld equal a plain recursive computation, a node moved at any depth" {
	assert staysEqualToReference(1, 300, 0, 8);
	assert staysEqualToReference(2, 300, 2, 8);
	assert staysEqualToReference(3, 400, 1, 8);
	assert staysEqualToReference(4, 3000, 0, 4);
	assert staysEqualToReference(5, 2500, 1, 3);
}
