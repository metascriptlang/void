// The mesh outline: its vertex stage on the CPU, its program keys and layouts, its block, its
// material and the child node that draws it.

import { vec3, identity as identityMat4 } from "../math/math3d";
import { Mat4x4f, Vec3f, Vec4f, mat4x4f, vec3f, vec4f } from "../shader/std";
import {
	OUTLINE_COLOR,
	OUTLINE_DISTANCE,
	OUTLINE_SIZE,
	OUTLINE_UNIFORM_LENGTH,
	MATERIAL_UNIFORM_SLOT,
	Preset,
	ProgramError,
	ProgramKey,
	VertexLayout,
	castIn,
	declares,
	drawnIn,
	uniformBlockLength,
	vertexLayoutOf,
} from "../void3d/gpu3d";
import { LitKey, VertexBindings, litVs, outlineFs, outlineVs } from "../void3d/shader3d";
import {
	MeshOutline, MeshOutlineError, outline, outlineBlock, outlineKey,
} from "../void3d/meshOutline";
import { Material, Phase, ShadowCasting, UniformBlock } from "../void3d/material";
import { Face } from "../gpu/state";
import { DrawContext, DrawItem, MeshId, MaterialId, addMaterial, reserveUniforms } from "../void3d/draw";
import { UniformError } from "../void3d/uniformPool";
import { RENDERER_UNIFORM_LENGTH } from "../void3d/renderer";
import {
	Scene3D, NodeId3D, SceneError, Transform3D, addMeshNode, addOutlineNode, refresh,
	setMeshRange,
} from "../void3d/scene";
import { added, litShape } from "./drawHelpers";

function within(a: float32, b: float32): boolean {
	return Math.abs(a - b) <= 1e-5;
}

function near(a: Vec4f, b: Vec4f): boolean {
	return within(a.x, b.x) && within(a.y, b.y) && within(a.z, b.z) && within(a.w, b.w);
}

function identity(): Mat4x4f {
	return mat4x4f(
		vec4f(1.0, 0.0, 0.0, 0.0), vec4f(0.0, 1.0, 0.0, 0.0),
		vec4f(0.0, 0.0, 1.0, 0.0), vec4f(0.0, 0.0, 0.0, 1.0),
	);
}

// A perspective-like matrix whose clip w is 2 + z, so the depth push scales with w.
function projection(): Mat4x4f {
	return mat4x4f(
		vec4f(1.0, 0.0, 0.0, 0.0), vec4f(0.0, 1.0, 0.0, 0.0),
		vec4f(0.0, 0.0, 1.0, 1.0), vec4f(0.0, 0.0, 0.0, 2.0),
	);
}

function bindings(size: float32, distance: float32, viewProj: Mat4x4f): VertexBindings {
	let rows: Vec4f[192] = [vec4f(0.0)];
	rows[0] = vec4f(2.0, 0.0, 0.0, 1.0);
	rows[1] = vec4f(0.0, 2.0, 0.0, 0.0);
	rows[2] = vec4f(0.0, 0.0, 2.0, 0.0);
	return {
		keptRows: [], jointRows: [], morphWeights: [], morphOffsets: [], morphDescriptors: [],
		vertexParams: {
			viewProj: viewProj, cameraRight: vec4f(0.0), cameraUp: vec4f(0.0),
			cameraPosition: vec4f(0.0),
		},
		skinParams: { skinRows: rows },
		outlineParams: {
			outlineShape: vec4f(size, distance, 0.0, 0.0),
			outlineColor: vec4f(0.9, 0.2, 0.1, 1.0),
		},
	};
}

const POSITION: Vec3f = vec3f(1.0, 0.0, 0.5);
// Unnormalized on purpose: the push is `size` world units whatever the normal's length.
const NORMAL: Vec3f = vec3f(3.0, 0.0, 0.0);

function plainKey(skinned: boolean): LitKey {
	return { skinned: skinned };
}

function instanced(b: VertexBindings): Vec4f {
	return outlineVs({
		position: POSITION, normal: NORMAL, color: vec4f(1.0),
		instanceRow0: vec4f(1.0, 0.0, 0.0, 0.0), instanceRow1: vec4f(0.0, 1.0, 0.0, 0.0),
		instanceRow2: vec4f(0.0, 0.0, 1.0, 0.0), instanceColor: vec4f(1.0),
	}, b, plainKey(false)).clip;
}

function skinned(b: VertexBindings): Vec4f {
	return outlineVs({
		position: POSITION, normal: NORMAL, color: vec4f(1.0),
		skinJoints: vec4f(0.0), skinWeights: vec4f(1.0, 0.0, 0.0, 0.0),
	}, b, plainKey(true)).clip;
}

test "an instanced vertex moves size units along its normal, its depth distance of w nearer" {
	const out = instanced(bindings(0.25, 0.0, identity()));
	assert near(out, vec4f(1.25, 0.0, 0.5, 1.0));
	const pushed = instanced(bindings(0.25, 0.1, projection()));
	assert near(pushed, vec4f(1.25, 0.0, 0.5 - 0.1 * 2.5, 2.5));
}

test "a skinned vertex moves along its skinned normal from its skinned position" {
	const out = skinned(bindings(0.5, 0.0, identity()));
	assert near(out, vec4f(2.0 + 1.0 + 0.5, 0.0, 1.0, 1.0));
	const pushed = skinned(bindings(0.5, 0.2, projection()));
	assert near(pushed, vec4f(3.5, 0.0, 1.0 - 0.2 * 3.0, 3.0));
}

test "with size and distance 0 the outline lands where the lit vertex does" {
	const b = bindings(0.0, 0.0, projection());
	const lit = litVs({
		position: POSITION, normal: NORMAL, color: vec4f(1.0),
		instanceRow0: vec4f(1.0, 0.0, 0.0, 0.0), instanceRow1: vec4f(0.0, 1.0, 0.0, 0.0),
		instanceRow2: vec4f(0.0, 0.0, 1.0, 0.0), instanceColor: vec4f(1.0),
	}, b, plainKey(false));
	assert near(instanced(b), lit.clip);
	assert !near(instanced(bindings(0.1, 0.0, projection())), lit.clip);
}

test "the fragment is the flat colour, through the frame's tone map" {
	const color = vec4f(0.9, 0.2, 0.1, 0.5);
	const plain = outlineFs({ flatColor: color },
		{ frameParams: { frame: vec4f(0.0, 1.0, 0.0, 0.0), cameraPosition: vec4f(0.0),
			envParams: vec4f(0.0) } });
	assert near(plain, color);
	const linear = outlineFs({ flatColor: color },
		{ frameParams: { frame: vec4f(0.0, 1.0, 1.0, 0.0), cameraPosition: vec4f(0.0),
			envParams: vec4f(0.0) } });
	assert !near(linear, color) && within(linear.w, 0.5);
}

test "the outline keys: plain on the Lit layout, skinned on SkinLit, core only, never cast" {
	const plain: ProgramKey = outlineKey(false);
	const skin: ProgramKey = outlineKey(true);
	assert declares(plain) && declares(skin) && skin.skinned && !plain.skinned;
	assert vertexLayoutOf(plain) == VertexLayout.Lit;
	assert vertexLayoutOf(skin) == VertexLayout.SkinLit;
	for (const key of [plain, skin]) {
		const core: Result<ProgramKey, ProgramError> = drawnIn(key, Preset.Core, true);
		assert core.ok && core.value == key;
		assert uniformBlockLength(key, MATERIAL_UNIFORM_SLOT) == OUTLINE_UNIFORM_LENGTH;
		assert !drawnIn(key, Preset.PixelArt, false).ok;
		assert !drawnIn(key, Preset.Core, false, true).ok;
		assert !castIn(key).ok;
	}
}

test "the block holds size, distance and colour; a non-finite number is refused" {
	const value: MeshOutline = {
		size: 0.05, distance: 0.001, color: { red: 1.0, green: 0.5, blue: 0.0, alpha: 1.0 },
	};
	const block: Result<Vec<float32>, MeshOutlineError> = outlineBlock(value);
	assert block.ok;
	if (!block.ok) { return; }
	assert block.value.length == OUTLINE_UNIFORM_LENGTH;
	assert block.value[OUTLINE_SIZE] == 0.05 && block.value[OUTLINE_DISTANCE] == 0.001;
	assert block.value[OUTLINE_COLOR] == 1.0 && block.value[OUTLINE_COLOR + 1] == 0.5;
	assert block.value[OUTLINE_COLOR + 3] == 1.0;
	for (const bad of [NaN, Infinity]) {
		const refused = outlineBlock({ ...value, size: bad as float32 });
		assert !refused.ok && refused.error == MeshOutlineError.NonFinite;
		const colour = outlineBlock({ ...value, color: { ...value.color, alpha: bad as float32 } });
		assert !colour.ok;
	}
}

test "the outline material culls front faces in the opaque phase and casts nothing" {
	for (const skin of [false, true]) {
		const material: Material = Material.outline(skin);
		assert material.pass.culling == Face.Front && material.pass.depthWrite;
		assert material.phase == Phase.Opaque && material.castShadows == ShadowCasting.Off;
		assert material.program == outlineKey(skin);
	}
}

function outlineContext(): DrawContext {
	const context: DrawContext =
		DrawContext.withUniformCapacity(RENDERER_UNIFORM_LENGTH + 2 * OUTLINE_UNIFORM_LENGTH);
	const _mesh: MeshId = added(context, litShape());
	for (let i = 0; i < 2; i++) {
		const block: Result<UniformBlock, UniformError> =
			reserveUniforms(context, MATERIAL_UNIFORM_SLOT, OUTLINE_UNIFORM_LENGTH);
		if (!block.ok) { unreachable; }
		const made = addMaterial(context, { ...Material.outline(false), uniforms: block.value });
		if (!made.ok) { unreachable; }
	}
	return context;
}

function materialAt(context: DrawContext, index: int32): MaterialId {
	return { store: context.serial, index: index, generation: 1 };
}

test "an outline node draws its mesh node's mesh and range again with the outline material" {
	const scene = Scene3D.create(outlineContext());
	const mesh: MeshId = { store: scene.context.serial, index: 0, generation: 1 };
	const node = addMeshNode(scene, scene.rootId(), Transform3D.fromTranslation(vec3(1.0, 2.0, 3.0)),
		mesh, materialAt(scene.context, 0));
	if (!node.ok) { unreachable; }
	const child: Result<NodeId3D, SceneError> =
		addOutlineNode(scene, node.value, materialAt(scene.context, 1));
	assert child.ok;
	let items: Vec<DrawItem> = [];
	const _count = refresh(scene, items);
	assert items.length == 2;
	assert items[0].mesh == items[1].mesh && items[0].world == items[1].world;
	assert items[0].material.index != items[1].material.index;
	assert items[1].range === null;
}

test "the outline node copies the mesh node's range; a node added after has its own" {
	const scene = Scene3D.create(outlineContext());
	const mesh: MeshId = { store: scene.context.serial, index: 0, generation: 1 };
	const node = addMeshNode(scene, scene.rootId(), Transform3D.identity(), mesh,
		materialAt(scene.context, 0));
	if (!node.ok) { unreachable; }
	const ranged = setMeshRange(scene, node.value, { base: 0, count: 0 });
	assert ranged.ok;
	const child = addOutlineNode(scene, node.value, materialAt(scene.context, 1));
	assert child.ok;
	const control = addMeshNode(scene, scene.rootId(), Transform3D.identity(), mesh,
		materialAt(scene.context, 1));
	assert control.ok;
	let items: Vec<DrawItem> = [];
	const _count = refresh(scene, items);
	assert items.length == 3;
	const range = items[1].range;
	assert range !== null && range.base == 0 && range.count == 0;
	assert items[2].range === null;
	assert identityMat4() == items[2].world;
}
