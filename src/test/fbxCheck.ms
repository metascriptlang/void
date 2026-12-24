import { readFile, readFileBytes } from "std/fs";
import { Vec3, vec3 } from "../math/math3d";
import { GltfData, GltfImages, GltfMaterialImport } from "../void3d/gltf";
import { curveOf, valueOfCurve } from "../void3d/fbxCurves";
import { readFbx } from "../void3d/fbxModel";
import { readFbxScene } from "../void3d/fbxScene";
import { EMBEDDED, ModelRead } from "../void3d/modelDocument";
import { eulerDegrees, eulerTurn, real3 } from "../void3d/modelMath";
import { FbxChannel, mixShapes } from "../void3d/fbxMorph";
import { isFbx } from "../void3d/modelText";
import { apart, drawnCorners, volumeOf } from "./modelPose";

// The files and the poses beside them, as Maya, 3ds Max and Blender exported them, are of ufbx's own
// tests (github.com/ufbx/ufbx data/ @29903ab5, MIT or public domain, ufbx-LICENSE.txt).
const FOLDER: string = "tests/fixtures/fbx/";
const CENTIMETRE: float64 = 0.01;

function fixture(name: string): uint8[] {
	const read = readFileBytes(FOLDER + name);
	if (!read.ok) { unreachable; }
	return [...read.value];
}

function opened(bytes: Readonly<Span<uint8>>): ModelRead {
	const read = readFbx(bytes, "test.fbx", GltfMaterialImport.Pbr, GltfImages.Left);
	if (!read.ok) { console.log(read.error); unreachable; }
	return read.value;
}

function failure(bytes: Readonly<Span<uint8>>): string {
	const read = readFbx(bytes, "test.fbx", GltfMaterialImport.Pbr, GltfImages.Left);
	return read.ok ? "" : read.error;
}

// The vertices of an exported pose, in metres with y up.
function exported(name: string, unit: float64, zUp: boolean = false): Vec<Vec3> {
	const read = readFile(FOLDER + name);
	if (!read.ok) { unreachable; }
	let points: Vec<Vec3> = [];
	for (const line of read.value.split("\n")) {
		if (!line.startsWith("v ")) { continue; }
		const parts = line.trim().split(" ").filter((part: string): boolean => part != "");
		const x = (parseFloat(parts[1]) * unit) as float32;
		const y = (parseFloat(parts[2]) * unit) as float32;
		const z = (parseFloat(parts[3]) * unit) as float32;
		points.push(zUp ? vec3(x, z, -y) : vec3(x, y, z));
	}
	return points;
}

function restsAs(file: string, pose: string, unit: float64, zUp: boolean, within: float64): boolean {
	const far = apart(drawnCorners(opened(fixture(file)).read.data), exported(pose, unit, zUp));
	if (far > within) { console.log(`${file} is ${far} from ${pose}`); }
	return far <= within;
}

function posesAs(data: GltfData, seconds: float64, pose: string, unit: float64, zUp: boolean, within: float64): boolean {
	const far = apart(drawnCorners(data, 0, seconds), exported(pose, unit, zUp));
	if (far > within) { console.log(`the clip at ${seconds} is ${far} from ${pose}`); }
	return far <= within;
}

test "a binary cube is where Maya puts it, in metres and facing out" {
	assert restsAs("maya_cube_7500_binary.fbx", "maya_cube.obj", CENTIMETRE, false, 0.00001);
	const model = opened(fixture("maya_cube_7500_binary.fbx"));
	assert Math.abs(volumeOf(drawnCorners(model.read.data)) - 0.000001) < 0.0000001;
	assert model.read.data.materials.length == 1 && model.read.data.animations.length == 0;
}

test "rotation orders with a rotation before and after them" {
	assert restsAs("maya_post_rotate_order_7500_ascii.fbx", "maya_post_rotate_order.obj", CENTIMETRE, false, 0.00005);
}

test "a geometry's own transform, in inches with z up" {
	assert restsAs("max_geometry_transform_types_7700_ascii.fbx", "max_geometry_transform_types.obj", 0.0254, true, 0.0001);
}

test "a child that leaves its parent's scale, under a geometry's own transform" {
	assert restsAs(
		"synthetic_geometry_transform_inherit_mode_7700_ascii.fbx", "synthetic_geometry_transform_inherit_mode.obj", 0.0254, true, 0.0002,
	);
}

test "a clip turns and scales about moving pivots" {
	const data = opened(fixture("maya_child_pivots_7700_ascii.fbx")).read.data;
	assert data.animations.length == 1 && data.animations[0].name == "Take 001";
	assert posesAs(data, 12.0 / 24.0, "maya_child_pivots_12.obj", CENTIMETRE, false, 0.0002);
	assert posesAs(data, 6.0 / 24.0, "maya_child_pivots_6.obj", CENTIMETRE, false, 0.003);
}

test "a skin bends as 3ds Max bends it" {
	const data = opened(fixture("max_transformed_skin_7500_binary.fbx")).read.data;
	assert data.skins.length == 1 && data.skins[0].joints.length == 5;
	assert posesAs(data, 5.0 / 30.0, "max_transformed_skin_5.obj", CENTIMETRE, true, 0.0002);
	assert posesAs(data, 15.0 / 30.0, "max_transformed_skin_15.obj", CENTIMETRE, true, 0.0002);
}

test "a slider passes through the shapes between" {
	const data = opened(fixture("maya_blend_inbetween_7500_ascii.fbx")).read.data;
	assert data.morphs.length == 1 && data.morphs[0].targetCount == 5;
	// The take starts at frame 1.
	for (const frame of [30, 65, 120]) {
		assert posesAs(data, ((frame - 1) as float64) / 24.0, `maya_blend_inbetween_${frame}.obj`, CENTIMETRE, false, 0.00005);
	}
}

test "a curve's keys join as Maya joins them" {
	// ufbx test/test_animation.h maya_interpolation_modes, by frame at 24 a second.
	const frames: float64[] = [1.0, 5.0, 11.0, 16.0, 25.0, 40.0, 50.0, 57.0, 66.0, 70.0, 75.0, 85.0, 92.0, 120.0];
	const values: float64[] = [
		-8.653366, -8.00075, -6.490576, -6.160368, -5.538507, -4.737258, -4.83559, -4.93845, -5.285445, -4.124978, -3.875225,
		-2.942738, -1.243537, 5.603338,
	];
	const bytes = fixture("maya_interpolation_modes_7500_ascii.fbx");
	const scene = readFbxScene(bytes);
	if (!scene.ok) { unreachable; }
	let read: int32 = 0;
	for (const object of scene.value.objects) {
		if (object.kind != "AnimationCurve") { continue; }
		const curve = curveOf(bytes, object.node, scene.value.version, scene.value.ascii, scene.value.ticksPerSecond);
		if (!curve.ok) { unreachable; }
		assert curve.value.keys.length == 12;
		for (let i = 0; i < (frames.length as int32); i++) {
			assert Math.abs(valueOfCurve(curve.value, frames[i] / 24.0, 0.0) - values[i]) < 0.001;
		}
		read++;
	}
	assert read == 1;
}

test "images inside a file are ranges of it, and a map that is not drawn is named" {
	const bytes = fixture("blender_293_embedded_textures_7400_binary.fbx");
	const model = opened(bytes);
	assert model.embedded.length == 3;
	for (const image of model.embedded) {
		assert image.mime == "image/png" && bytes[image.offset + 1] == "P".code && image.offset + image.length <= (bytes.length as int32);
	}
	const first = model.read.left[0];
	assert first !== null && first.uri.startsWith(EMBEDDED);
	const material = model.read.data.materials[0];
	assert material.name == "Material.001" && material.texture >= 0 && material.emissiveTexture >= 0;
	assert model.leftOut.includes("Material.001: the texture of ShininessExponent");
	assert model.leftOut.includes("Material.001: a transparency texture other than its colour's");
}

const TETRAHEDRON = `Vertices: *12 { a: 0,0,0,1,0,0,0,1,0,0,0,1 }
	PolygonVertexIndex: *12 { a: 0,2,-2,0,1,-4,0,3,-3,1,2,-4 }`;

function ascii(settings: string, models: string, connections: string, more: string = ""): uint8[] {
	const text = `; FBX 7.5.0 project file
FBXHeaderExtension:  { FBXHeaderVersion: 1003
	FBXVersion: 7500 }
GlobalSettings: { Properties70: { ${settings} } }
Objects: {
	Geometry: 10, "Geometry::shape", "Mesh" { ${TETRAHEDRON} }
	${models}
	${more}
}
Connections: {
	${connections}
}
`;
	return [...text.asBytes()];
}

function vector(name: string, x: float64, y: float64, z: float64): string { return `P: "${name}", "Vector", "", "A",${x},${y},${z}\n`; }

// No node mirrors, which is what the decoder asks of a glTF.
function isUpright(data: GltfData): boolean {
	for (const node of data.nodes) {
		if (node.local.scale.x * node.local.scale.y * node.local.scale.z <= 0.0) { return false; }
	}
	return true;
}

test "a mirrored model keeps its place and faces out" {
	const pair = `Model: 1, "Model::a", "Null" { Properties70: { ${vector("Lcl Translation", 5.0, 0.0, 0.0)}${vector("Lcl Scaling", -1.0, 2.0, 1.0)} } }
	Model: 2, "Model::b", "Mesh" { Properties70: { ${vector("Lcl Translation", 1.0, 0.0, 0.0)}${vector("Lcl Rotation", 0.0, 0.0, 90.0)} } }`;
	const data = opened(ascii("", pair, 'C: "OO",1,0\nC: "OO",2,1\nC: "OO",10,2')).read.data;
	assert isUpright(data);
	const corners = drawnCorners(data);
	// (x, y, z) goes to (-y + 1, x, z) and then to (5 - x, 2y, z), in centimetres.
	const expected: Vec<Vec3> = [vec3(0.04, 0.0, 0.0), vec3(0.04, 0.02, 0.0), vec3(0.05, 0.0, 0.0), vec3(0.04, 0.0, 0.01)];
	assert apart(corners, expected) < 0.00001;
	assert Math.abs(volumeOf(corners) - 0.000001 / 3.0) < 0.00000001;
}

// Three models of one shape under a group with `thresholds`, the lowest hidden.
function grouped(thresholds: string): ModelRead {
	const models = `NodeAttribute: 5, "NodeAttribute::levels", "LodGroup" { Properties70: { ${thresholds} } }
	Model: 1, "Model::levels", "LodGroup" { }
	Model: 2, "Model::high", "Mesh" { Properties70: { ${vector("Lcl Translation", 3.0, 0.0, 0.0)} } }
	Model: 3, "Model::middle", "Mesh" { Properties70: { ${vector("Lcl Translation", 3.0, 0.0, 0.0)} } }
	Model: 4, "Model::low", "Mesh" { Properties70: { P: "Visibility", "Visibility", "", "A",0 } }`;
	return opened(ascii("", models, 'C: "OO",1,0\nC: "OO",5,1\nC: "OO",2,1\nC: "OO",3,1\nC: "OO",4,1\n' +
		'C: "OO",10,2\nC: "OO",10,3\nC: "OO",10,4'));
}

test "a group's children are levels of the first, changing at its percentages or at the reader's own" {
	const percent = 'P: "ThresholdsUsedAsPercentage", "bool", "", "",1\n' +
		'P: "Thresholds|Level0", "Distance", "", "",44.0, "cm"\nP: "Thresholds|Level1", "Distance", "", "",23.0, "cm"\n';
	for (const thresholds of [percent, percent.replace(",1\n", ",0\n"), ""]) {
		const model = grouped(thresholds);
		const data = model.read.data;
		let leveled: int32 = 0;
		for (const node of data.nodes) {
			const levels = node.levels;
			if (levels === null) { continue; }
			leveled += 1;
			assert node.name == "high" && levels.nodes.length == 2 && levels.hiddenBelow == 0.0;
			assert data.nodes[levels.nodes[0]].name == "middle" && data.nodes[levels.nodes[1]].name == "low";
			assert Math.abs(levels.thresholds[0] - (thresholds == percent ? 0.44 : 0.5)) < 0.000001;
			assert Math.abs(levels.thresholds[1] - (thresholds == percent ? 0.23 : 0.2)) < 0.000001;
			assert data.nodes[levels.nodes[1]].mesh >= 0;
		}
		assert leveled == 1;
		const distances: boolean = thresholds != percent && thresholds != "";
		assert model.leftOut.includes("the distances its levels of detail change at") == distances;
	}
}

test "a hidden model is left out, unless its name makes it a level of one beside it" {
	const hidden = 'Properties70: { P: "Visibility", "Visibility", "", "A",0 }';
	const models = `Model: 1, "Model::rock_LOD0", "Mesh" { }
	Model: 2, "Model::rock_LOD1", "Mesh" { ${hidden} }
	Model: 3, "Model::sign_LOD1", "Mesh" { ${hidden} }`;
	const model = opened(ascii("", models,
		'C: "OO",1,0\nC: "OO",2,0\nC: "OO",3,0\nC: "OO",10,1\nC: "OO",10,2\nC: "OO",10,3'));
	assert model.leftOut.includes('the hidden mesh "sign_LOD1"');
	assert !model.leftOut.includes('the hidden mesh "rock_LOD1"');
}

test "a left-handed scene is turned right-handed, facing out" {
	const axes = `P: "UpAxis", "int", "Integer", "",1
		P: "UpAxisSign", "int", "Integer", "",1
		P: "FrontAxis", "int", "Integer", "",2
		P: "FrontAxisSign", "int", "Integer", "",-1
		P: "CoordAxis", "int", "Integer", "",0
		P: "CoordAxisSign", "int", "Integer", "",1
		P: "UnitScaleFactor", "double", "Number", "",100`;
	const model = 'Model: 1, "Model::a", "Mesh" { }';
	const data = opened(ascii(axes, model, 'C: "OO",1,0\nC: "OO",10,1')).read.data;
	assert isUpright(data);
	const corners = drawnCorners(data);
	const expected: Vec<Vec3> = [vec3(0.0, 0.0, 0.0), vec3(1.0, 0.0, 0.0), vec3(0.0, 1.0, 0.0), vec3(0.0, 0.0, -1.0)];
	assert apart(corners, expected) < 0.00001;
	assert volumeOf(corners) > 0.1;
}

test "a base64 image in an ASCII file is a data URI in one piece, and a path is one beside the model" {
	const more = `Material: 20, "Material::m", "" { Properties70: { P: "DiffuseFactor", "Number", "", "A",0.5 } }
	Texture: 30, "Texture::t", "" { RelativeFilename: "..\\work\\t.png" }
	Texture: 31, "Texture::n", "" { RelativeFilename: "tex\\n.png" }
	Video: 40, "Video::v", "Clip" { Content: , "iVBORw0KGgoA", "AAAA" }`;
	const model = opened(ascii("", 'Model: 1, "Model::a", "Mesh" { }',
		'C: "OO",1,0\nC: "OO",10,1\nC: "OO",20,1\nC: "OP",30,20, "DiffuseColor"\nC: "OO",40,30\nC: "OP",31,20, "NormalMap"', more));
	const inside = model.read.left[0];
	const beside = model.read.left[1];
	assert inside !== null && inside.uri == "data:image/png;base64,iVBORw0KGgoAAAAA";
	assert beside !== null && beside.uri == "tex/n.png";
}

test "what cannot be read is refused by name" {
	assert failure(ascii("", 'Model: 1, "Model::a", "Null" { }\nModel: 2, "Model::b", "Null" { }', 'C: "OO",1,2\nC: "OO",2,1')).includes("connected in a circle");
	const old = 'FBXHeaderExtension: { FBXVersion: 6100 }\nObjects: { }';
	assert failure(old.asBytes()).includes("it is FBX 6.1, and FBX is read from 7.0 on");
	const bent = ascii("", 'Model: 1, "Model::a", "Mesh" { }\nGeometry: 11, "Geometry::g", "Mesh" { Vertices: *3 { a: 0,0,0 }\nPolygonVertexIndex: *3 { a: 0,1,-3 } }', 'C: "OO",1,0\nC: "OO",11,1');
	assert failure(bent).includes('mesh "g": a polygon names vertex 1 of 1');
	assert failure('FBXHeaderExtension: { FBXVersion: 7400 } Objects: { Model: *9 { a: 1,2 } }'.asBytes()).includes("an array holds fewer numbers than it says");
	const swapped = fixture("maya_cube_7500_binary.fbx");
	swapped[22] = 1;
	assert failure(swapped).includes("big-endian");
	assert isFbx(swapped) && !isFbx("v 0 0 0\n".asBytes());
}

test "a binary FBX cut or bent anywhere is read or refused" {
	const bytes = fixture("maya_cube_7500_binary.fbx");
	const count = bytes.length as int32;
	for (let end = 0; end < count; end += 97) { const _cut = readFbx(bytes[0..end], "cut.fbx", GltfMaterialImport.Legacy, GltfImages.Left); }
	let seed: uint32 = 1;
	for (let i = 0; i < 400; i++) {
		seed = seed * 1664525 + 1013904223;
		const at = ((seed >> 8) % (count as uint32)) as int32;
		const kept = bytes[at];
		bytes[at] = (seed >> 3) as uint8;
		const _bent = readFbx(bytes, "bent.fbx", GltfMaterialImport.Legacy, GltfImages.Left);
		bytes[at] = kept;
	}
}

test "degrees come back from a turn in every order" {
	const orders: int32[][] = [[0, 1, 2], [0, 2, 1], [1, 2, 0], [1, 0, 2], [2, 0, 1], [2, 1, 0]];
	for (const order of orders) {
		const back = eulerDegrees(eulerTurn(real3(20.0, -35.0, 50.0), order[0], order[1], order[2]), order[0], order[1], order[2]);
		assert Math.abs(back.x - 20.0) < 0.0001 && Math.abs(back.y + 35.0) < 0.0001 && Math.abs(back.z - 50.0) < 0.0001;
	}
}

test "a slider past its last shape goes on, and below none takes the first off" {
	let weights: Vec<float64> = [0.0, 0.0];
	const channel: FbxChannel = { object: 0, first: 0, full: [50.0, 100.0], percent: 0.0 };
	mixShapes(channel, 25.0, weights);
	assert weights[0] == 0.5 && weights[1] == 0.0;
	mixShapes(channel, 75.0, weights);
	assert weights[0] == 0.5 && weights[1] == 0.5;
	mixShapes(channel, 125.0, weights);
	assert weights[0] == -0.5 && weights[1] == 1.5;
	mixShapes(channel, -25.0, weights);
	assert weights[0] == -0.5 && weights[1] == 0.0;
}
