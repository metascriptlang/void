import {
	GltfData, GltfDiagnostic, GltfMaterialImport, gltfVariants, loadGltfDetailed,
} from "../void3d/gltf";
import { AnimationCompose, create } from "../void3d/animationCompose";
import { DrawContext, closeContext } from "../void3d/draw";
import { GltfCurve, GltfCurveMode, GltfCurvePath, GltfPoseTrack, forValues } from "../void3d/gltfCurve";
import { GltfLightKind } from "../void3d/gltfLight";
import { gltfLightInstance } from "../void3d/gltfLightNode";
import { GltfPose, bind, commitSmoothTrs } from "../void3d/gltfPose";
import { addGltfBoundNodes, gltfBlockOf, gltfProgramOf } from "../void3d/gltfScene";
import { LINE_PIXEL_SIZE, LINE_UNIFORM_LENGTH, LINE_WIDTH, Program } from "../void3d/gpu3d";
import { RenderState } from "../gpu/state";
import { LightKind, Scene3D, closeScene, collectLightsFor, rootId } from "../void3d/scene";
import { indexAt, vertexCount } from "../void3d/meshData";
import { GltfParts, QUAD_ATTRIBUTES, quadParts } from "./gltfPartsHelpers";
import { approx } from "./helpers";

function read(parts: GltfParts, rest: string): Result<GltfData, GltfDiagnostic> {
	return loadGltfDetailed(parts.document(rest), parts.bytes, "parts.gltf", GltfMaterialImport.Pbr);
}

const QUAD_MESH = `"meshes":[{"primitives":[{${QUAD_ATTRIBUTES}}]}]`;

const LIGHTS = '"extensions":{"KHR_lights_punctual":{"lights":[' +
	'{"type":"point","color":[0.25,1.0,0.0],"intensity":10.0},' +
	'{"type":"spot","range":8.0,"intensity":3.0,"spot":{"innerConeAngle":0.2,"outerConeAngle":0.5}},' +
	'{"type":"directional","intensity":2.0}]}}';

test "KHR_lights_punctual makes scene lights that fall with the square and shine along -Z" {
	const lit = (light: int32): string => `{"extensions":{"KHR_lights_punctual":{"light":${light}}}}`;
	const result = read(new GltfParts(), `${LIGHTS},"extensionsRequired":["KHR_lights_punctual"],` +
		`"nodes":[${lit(0)},${lit(1)},${lit(2)}],"scenes":[{"nodes":[0,1,2]}]`);
	assert result.ok;
	if (!result.ok) { return; }
	const point = result.value.nodes[0].light;
	const spot = result.value.nodes[1].light;
	assert point !== null && point.kind == GltfLightKind.Point && point.range == 0.0;
	assert spot !== null && approx(spot.innerCone, 0.2) && approx(spot.outerCone, 0.5);
	if (point === null || spot === null) { return; }
	const reached = gltfLightInstance(point);
	assert reached.kind == LightKind.Point && reached.inverseSquare && approx(reached.radius, 100.0);
	assert gltfLightInstance(spot).radius == 8.0 && approx(gltfLightInstance(spot).shape.angle, 1.0);
	assert gltfLightInstance({ ...spot, outerCone: 1.5707963, innerCone: 0.0 }).shape.angle < 3.1415927;

	const context = DrawContext.withUniformCapacity(0);
	defer closeContext(context);
	const scene = Scene3D.create(context);
	defer closeScene(scene);
	const bound = addGltfBoundNodes(scene, scene.rootId(), result.value, []);
	assert bound.ok && bound.value.lights.length == 3 && bound.value.lights[1].light == 1;
	let block: Vec<float32> = [];
	const collected = collectLightsFor(scene, 0xFFFFFFFF, block);
	assert collected.ok && collected.value == 2;
	assert approx(block[4], 0.0) && approx(block[5], 0.0) && approx(block[6], 1.0) && block[7] == 2.0;
	assert block.includes(-8.0);
}

test "a light of an unknown type, or a node that names none of the document's, is refused by name" {
	const wrong = read(new GltfParts(),
		'"extensions":{"KHR_lights_punctual":{"lights":[{"type":"area"}]}},"nodes":[],"scenes":[{"nodes":[]}]');
	assert !wrong.ok && wrong.error.describe().includes('"area"');
	const missing = read(new GltfParts(), LIGHTS +
		',"nodes":[{"extensions":{"KHR_lights_punctual":{"light":3}}}],"scenes":[{"nodes":[0]}]');
	assert !missing.ok && missing.error.describe().includes("light 3");
}

test "KHR_node_visibility hides the node it is on" {
	const result = read(new GltfParts(), '"extensionsRequired":["KHR_node_visibility"],"scenes":[{"nodes":[0,1]}],' +
		'"nodes":[{"extensions":{"KHR_node_visibility":{"visible":false}}},{"extensions":{"KHR_node_visibility":{}}}]');
	assert result.ok && result.value.nodes[0].hidden && !result.value.nodes[1].hidden;
}

test "EXT_mesh_gpu_instancing draws its mesh once a row, under the node that carries it" {
	const parts: GltfParts = quadParts();
	const moves: int32 = parts.floats([1.0, 0.0, 0.0, 2.0, 0.0, 0.0, 3.0, 0.0, 0.0], 3);
	const scales: int32 = parts.floats([1.0, 1.0, 1.0, 2.0, 2.0, 2.0, 0.0, 1.0, 1.0], 3);
	const node = (extra: string): string => `"extensionsRequired":["EXT_mesh_gpu_instancing"],${QUAD_MESH},` +
		`"scenes":[{"nodes":[0]}],"nodes":[{"mesh":0,"extensions":{"EXT_mesh_gpu_instancing":{"attributes":{${extra}}}}}]`;
	const result = read(parts, node(`"TRANSLATION":${moves},"SCALE":${scales}`));
	assert result.ok;
	if (!result.ok) { return; }
	const nodes = result.value.nodes;
	assert nodes.length == 3 && nodes[0].mesh < 0 && nodes[0].children.length == 2;
	assert nodes[1].mesh == nodes[2].mesh && nodes[2].local.position.x == 2.0 && nodes[2].local.scale.y == 2.0;
	const uneven = read(parts, node(`"TRANSLATION":${moves},"ROTATION":0`));
	assert !uneven.ok;
}

test "a mirrored node draws a copy whose triangles are turned, and a node mirrored twice the mesh itself" {
	const result = read(quadParts(), `${QUAD_MESH},"scenes":[{"nodes":[0,1]}],` +
		'"nodes":[{"mesh":0,"scale":[-1,1,1],"children":[2]},{"mesh":0},{"mesh":0,"scale":[1,-1,1]}]');
	assert result.ok;
	if (!result.ok) { return; }
	const data = result.value;
	const turned = data.meshes[data.nodes[0].mesh];
	const plain = data.meshes[data.nodes[1].mesh];
	assert data.nodes[0].mesh != data.nodes[1].mesh && data.nodes[2].mesh == data.nodes[1].mesh;
	assert turned.vertexCount() == plain.vertexCount();
	assert turned.indexAt(0) == plain.indexAt(0);
	assert turned.indexAt(1) == plain.indexAt(2) && turned.indexAt(2) == plain.indexAt(1);
}

test "KHR_materials_variants keeps a mesh for each material a variant gives a primitive" {
	const variants = '"extensions":{"KHR_materials_variants":{"variants":[{"name":"red"},{"name":"blue"},{"name":"same"}]}}';
	const mapped = '"material":0,"extensions":{"KHR_materials_variants":{"mappings":[' +
		'{"material":1,"variants":[0]},{"material":2,"variants":[1]},{"material":0,"variants":[2]}]}}';
	const result = read(quadParts(), `${variants},"materials":[{"name":"a"},{"name":"b"},{"name":"c"}],` +
		`"meshes":[{"primitives":[{${QUAD_ATTRIBUTES},${mapped}}]}],"nodes":[{"mesh":0}],"scenes":[{"nodes":[0]}]`);
	assert result.ok;
	if (!result.ok) { return; }
	const data = result.value;
	assert gltfVariants(data).join(",") == "red,blue";
	const shown = data.nodes[0].variants;
	assert shown.length == 2 && data.meshMaterials[shown[0].mesh] == 1 && data.meshMaterials[shown[1].mesh] == 2;
}

test "a LINES and a POINTS primitive become quads that Program.Line widens to one pixel" {
	const parts: GltfParts = quadParts();
	const primitive = (mode: int32): string => `{"attributes":{"POSITION":0},"mode":${mode},"material":0}`;
	const result = read(parts, '"materials":[{"pbrMetallicRoughness":{"baseColorFactor":[1.0,0.0,0.0,1.0]}}],' +
		`"meshes":[{"primitives":[${primitive(0)},${primitive(1)},${primitive(2)},${primitive(3)}]}],` +
		'"nodes":[{"mesh":0}],"scenes":[{"nodes":[0]}]');
	assert result.ok;
	if (!result.ok) { return; }
	const data = result.value;
	const quads: int32[] = [4, 2, 4, 3];
	for (let i = 0; i < 4; i++) { assert data.meshes[i].vertexCount() == quads[i] * 4; }
	const material = data.materials[data.meshMaterials[0]];
	assert material.lines && material.unlit && data.meshMaterials[3] == data.meshMaterials[0];
	const key = gltfProgramOf(material);
	assert key.program == Program.Line;
	const block = gltfBlockOf({ pass: RenderState.defaults(), block: [] }, material, key);
	assert block.length == LINE_UNIFORM_LENGTH && block[LINE_WIDTH] == 1.0 && block[LINE_PIXEL_SIZE] == 0.0;
}

test "a rest rotation an encoder rounded is normalised and blends in a crossfade, one further off is refused" {
	const rounded = '"nodes":[{"rotation":[0.0,0.0,0.6003,0.7996]}],"scenes":[{"nodes":[0]}]';
	const result = read(new GltfParts(), rounded);
	assert result.ok;
	if (!result.ok) { return; }
	const rest = result.value.nodes[0].local.rotation;
	assert Math.abs(rest.z * rest.z + rest.w * rest.w - 1.0) < 1.0e-6;
	const off = read(new GltfParts(), '"nodes":[{"rotation":[0.0,0.0,0.6,0.9]}],"scenes":[{"nodes":[0]}]');
	assert !off.ok;

	const context = DrawContext.withUniformCapacity(0);
	defer closeContext(context);
	const scene = Scene3D.create(context);
	defer closeScene(scene);
	const bound = addGltfBoundNodes(scene, scene.rootId(), result.value, []);
	const turn = GltfCurve.forValues(GltfCurvePath.Rotation, GltfCurveMode.Linear, [0.0, 1.0],
		[0.0, 0.0, 0.0, 1.0, 0.0, 0.0, 1.0, 0.0]);
	const move = GltfCurve.forValues(GltfCurvePath.Translation, GltfCurveMode.Linear, [0.0, 1.0],
		[0.0, 0.0, 0.0, 4.0, 0.0, 0.0]);
	assert bound.ok && turn.ok && move.ok;
	if (!bound.ok || !turn.ok || !move.ok) { return; }
	const turning: Vec<GltfPoseTrack> = [{ sourceNode: 0, curve: turn.value }];
	const moving: Vec<GltfPoseTrack> = [{ sourceNode: 0, curve: move.value }];
	const nodes = bound.value.nodes;
	const compose = AnimationCompose.create([{ sourceNode: 0, rest: scene.locals[nodes[0].index] }]);
	const from = GltfPose.bind(scene, nodes, turning);
	const to = GltfPose.bind(scene, nodes, moving);
	assert compose.ok && from.ok && to.ok;
	if (!compose.ok || !from.ok || !to.ok) { return; }
	let staged = compose.value;
	assert commitSmoothTrs(staged, from.value, to.value, 0.5, 0.5, 0.5).ok;
	assert commitSmoothTrs(staged, from.value, to.value, 0.5, 0.5, 1.0).ok;
	assert approx(scene.locals[nodes[0].index].rotation.z, rest.z);
}
