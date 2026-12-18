import { Mat4, identity, vec3 } from "../math/math3d";
import { MeshData, Rgba, addBox, vertexCount, indexCount, indexAt } from "../void3d/meshData";
import { Material, MaterialKind, Phase, ShadowCasting, passFor } from "../void3d/material";
import { Face, RenderState } from "../gpu/state";
import { Program } from "../void3d/gpu3d";
import { NO_TEXTURE } from "../void3d/texture";
import { DrawContext, DrawRange, MeshId, VertexStorage, addMaterial } from "../void3d/draw";
import { Scene3D, NodeId3D, remove } from "../void3d/scene";
import {
	Trail,
	TrailNode,
	TrailSettings,
	TrailError,
	sampleTrail,
	buildTrailMesh,
	trailMeshData,
	trailVertexReserve,
	addTrailNode,
	writeTrailNode,
} from "../void3d/trail";
import { contextOf } from "./drawHelpers";

const WHITE: Rgba = { red: 1.0, green: 1.0, blue: 1.0, alpha: 1.0 };

function at(x: float32, y: float32): Mat4 {
	let world = identity();
	world.m41 = x;
	world.m42 = y;
	return world;
}

function walked(samples: int32): Trail {
	const made = Trail.create({ ...TrailSettings.defaults(), duration: 10, movementMax: 2 });
	if (!made.ok) { unreachable; }
	let trail = made.value;
	for (let i = 0; i < samples; i++) {
		const t: float64 = i as float64;
		const bend: float32 = i % 2 == 0 ? 0.0 : 0.5;
		if (!sampleTrail(trail, at(i as float32, bend), t).ok) {
			unreachable;
		}
	}
	return trail;
}

// Mesh 0 holds `template` as addDynamicMeshData leaves it after its first upload, with no GPU
// buffer, which a headless check cannot create.
function sceneWith(template: MeshData): Scene3D {
	const context: DrawContext = contextOf(1, 1);
	context.meshData[0] = template;
	context.meshStorage[0] = VertexStorage.Dynamic;
	return Scene3D.create(context);
}

function trailNodeOf(scene: Scene3D): TrailNode {
	const added = addTrailNode(scene, scene.context.meshAt(0), scene.context.materialAt(0));
	if (!added.ok) { unreachable; }
	return added.value;
}

function rangeOf(scene: Scene3D, node: NodeId3D): DrawRange | null {
	return scene.meshes[scene.nodes[node.index].payload].range;
}

function drawsCount(scene: Scene3D, node: NodeId3D, count: int32): boolean {
	const range = rangeOf(scene, node);
	return range !== null && range.base == 0 && range.count == count;
}

function headIsRibbon(context: DrawContext, mesh: MeshId, ribbon: Readonly<MeshData>): boolean {
	const data = context.meshData[mesh.index];
	if (ribbon.vertices.length > data.vertices.length) { return false; }
	for (let i = 0; i < ribbon.vertices.length; i++) {
		if (data.vertices[i] != ribbon.vertices[i]) { return false; }
	}
	for (let i = 0; i < ribbon.indexCount(); i++) {
		if (data.indexAt(i) != ribbon.indexAt(i)) { return false; }
	}
	const min = data.bounds.min;
	const max = data.bounds.max;
	return min.x == ribbon.bounds.min.x && min.y == ribbon.bounds.min.y &&
		min.z == ribbon.bounds.min.z && max.x == ribbon.bounds.max.x &&
		max.y == ribbon.bounds.max.y && max.z == ribbon.bounds.max.z;
}

function ribbonOf(trail: Readonly<Trail>, time: float64): MeshData {
	const built = buildTrailMesh(trail, time);
	if (!built.ok) { unreachable; }
	return built.value;
}

test "a trail mesh reserves a second of points at sixty a second and holds the ribbon's indices" {
	const half = trailVertexReserve(TrailSettings.defaults());
	assert half.ok && half.value == 64;
	const whole = trailVertexReserve({ ...TrailSettings.defaults(), duration: 1 });
	assert whole.ok && whole.value == 128;
	const bad = trailVertexReserve({ ...TrailSettings.defaults(), duration: 0 });
	assert !bad.ok && bad.error == TrailError.Settings;
	const made = trailMeshData(8);
	assert made.ok;
	if (!made.ok) { return; }
	assert made.value.vertexCount() == 8 && made.value.indexCount() == 18;
	assert made.value.hasUvs;
	const ribbon = ribbonOf(walked(4), 3);
	assert ribbon.indexCount() == 12;
	for (let i = 0; i < ribbon.indexCount(); i++) {
		assert made.value.indexAt(i) == ribbon.indexAt(i);
	}
	assert !trailMeshData(7).ok && !trailMeshData(2).ok;
}

test "writing a trail puts the ribbon at the head of its mesh and draws only its indices" {
	const template = trailMeshData(16);
	assert template.ok;
	if (!template.ok) { return; }
	const scene = sceneWith(template.value);
	let drawn = trailNodeOf(scene);
	assert drawsCount(scene, drawn.node, 0);
	const trail = walked(5);
	const written = writeTrailNode(scene, drawn, trail, 4.5);
	const ribbon = ribbonOf(trail, 4.5);
	assert written.ok && written.value == 18 && ribbon.indexCount() == 18;
	assert drawsCount(scene, drawn.node, 18);
	assert headIsRibbon(scene.context, drawn.mesh, ribbon);
	assert scene.context.meshStorage[drawn.mesh.index] == VertexStorage.Pending;
	const longer = walked(7);
	const again = writeTrailNode(scene, drawn, longer, 6.25);
	assert again.ok && again.value == 30;
	assert drawsCount(scene, drawn.node, 30);
	assert headIsRibbon(scene.context, drawn.mesh, ribbonOf(longer, 6.25));
	const ageing = writeTrailNode(scene, drawn, longer, 7.0);
	assert ageing.ok;
	assert headIsRibbon(scene.context, drawn.mesh, ribbonOf(longer, 7.0));
	assert !headIsRibbon(scene.context, drawn.mesh, ribbonOf(longer, 6.25));
}

test "a trail of two points draws nothing and leaves the mesh as it was" {
	const template = trailMeshData(8);
	assert template.ok;
	if (!template.ok) { return; }
	const scene = sceneWith(template.value);
	let drawn = trailNodeOf(scene);
	let before: Vec<float32> = [];
	for (const value of scene.context.meshData[drawn.mesh.index].vertices) { before.push(value); }
	const written = writeTrailNode(scene, drawn, walked(2), 1.0);
	assert written.ok && written.value == 0;
	assert drawsCount(scene, drawn.node, 0);
	assert scene.context.meshStorage[drawn.mesh.index] == VertexStorage.Dynamic;
	const after = scene.context.meshData[drawn.mesh.index].vertices;
	for (let i = 0; i < before.length; i++) { assert after[i] == before[i]; }
}

test "a trail node takes the caller's hold and refuses a mesh that is not a trail's" {
	const template = trailMeshData(8);
	assert template.ok;
	if (!template.ok) { return; }
	const scene = sceneWith(template.value);
	const context = scene.context;
	const drawn = trailNodeOf(scene);
	assert context.meshHolders[drawn.mesh.index] == 1;
	assert context.meshPinned(drawn.mesh) == 1;
	const _removed: int32 = remove(scene, drawn.node);
	assert !context.hasMesh(drawn.mesh);
	const boxed = sceneWith(MeshData.withUvs());
	const empty = addTrailNode(boxed, boxed.context.meshAt(0), boxed.context.materialAt(0));
	assert !empty.ok && empty.error == TrailError.Mesh;
	let box: MeshData = MeshData.empty();
	const _cube: int32 = try addBox(box, {
		base: vec3(0.0, 0.0, 0.0), size: vec3(1.0, 1.0, 1.0), yaw: 0.0, tilt: 0.0, color: WHITE,
	}) catch -1;
	const solid = sceneWith(box);
	const refused = addTrailNode(solid, solid.context.meshAt(0), solid.context.materialAt(0));
	assert !refused.ok && refused.error == TrailError.Mesh;
}

test "a trail's material is alpha blended over both faces, lit, without shadows" {
	const material = Material.trail(NO_TEXTURE);
	assert material.program.program == Program.LitTextured;
	assert !material.program.shadowed && !material.program.cutout;
	const blended = passFor(MaterialKind.Alpha, RenderState.defaults());
	assert material.phase == Phase.Alpha;
	assert material.pass.blendSource == blended.blendSource;
	assert material.pass.blendDestination == blended.blendDestination;
	assert material.pass.culling == Face.None && !material.pass.depthWrite;
	assert material.castShadows == ShadowCasting.Off;
	const context: DrawContext = contextOf(0, 0);
	assert addMaterial(context, material).ok;
}
