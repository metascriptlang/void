import { GltfFile, GltfImages, GltfMaterialImport } from "../void3d/gltf";
import { vec3 } from "../math/math3d";
import { stride, triangleCount } from "../void3d/meshData";
import { ModelRead } from "../void3d/modelDocument";
import { modelMesh, smoothedNormals, triangulate } from "../void3d/modelMesh";
import { besideModel, elsewhere } from "../void3d/modelPath";
import { realAt, wholeAt, writtenPath } from "../void3d/modelText";
import { objLibraries, readObj } from "../void3d/objModel";
import { apart, drawnCorners, volumeOf } from "./modelPose";

// After a vertex's position and normal.
const UV_AT: int32 = 6;
const CUBE = "v 0 0 0\nv 1 0 0\nv 1 1 0\nv 0 1 0\nv 0 0 1\nv 1 0 1\nv 1 1 1\nv 0 1 1\n";
const CUBE_FACES = "f 4 3 2 1\nf 5 6 7 8\nf 1 2 6 5\nf 2 3 7 6\nf 3 4 8 7\nf 4 1 5 8\n";

function file(name: string, text: string): GltfFile { return { name: name, bytes: [...text.asBytes()] }; }

function opened(text: string, library: string = "", materials: GltfMaterialImport = GltfMaterialImport.Legacy): ModelRead {
	const read = readObj(text.asBytes(), "test.obj", materials, GltfImages.Left, [file("test.mtl", library)]);
	if (!read.ok) { console.log(read.error); unreachable; }
	return read.value;
}

function failure(text: string): string {
	const read = readObj(text.asBytes(), "test.obj", GltfMaterialImport.Legacy, GltfImages.Left, []);
	return read.ok ? "" : read.error;
}

function isNear(a: float64, b: float64): boolean { return Math.abs(a - b) < 0.0001; }

function realOf(text: string): float64 {
	let at: int32 = 0;
	return realAt(text.asBytes(), at);
}

test "an OBJ cube of quads is a closed box that faces out" {
	const model = opened(CUBE + CUBE_FACES);
	const data = model.read.data;
	assert data.nodes.length == 1 && data.meshes.length == 1 && data.meshes[0].triangleCount() == 12;
	assert isNear(volumeOf(drawnCorners(data)), 1.0);
	assert model.leftOut.length == 0;
}

test "indices count back, lines end in CRLF and go on after a backslash" {
	const text = CUBE + "f 4 3 2 1\nf -4 -3 \\\n -2 -1\nf 1 2 6 5\nf 2 3 7 6\nf 3 4 8 7\nf 4 1 5 8\n";
	const crlf = text.replaceAll("\n", "\r\n");
	assert isNear(volumeOf(drawnCorners(opened(crlf).read.data)), 1.0);
}

test "a face that names nothing is refused by its line" {
	assert failure("v 0 0 0\nv 1 0 0\nv 0 1 0\nf 1 2 4\n").includes("line 4: a face names vertex 4 of 3");
	assert failure("v 0 0 0\nv 1 0 0\nv 0 1 0\nf 1 2 0\n").includes("vertex 0 of 3");
	assert failure("v 0 0 0\nv 1 0 0\nv 0 1 0\nf 1/1 2/1 3/1\n").includes("texture coordinate 1 of 0");
	assert failure("v 0 0 0\nv 1 0 0\nv 0 1 0\nf 99999999999999999999 1 2\n").includes("a face names vertex");
	assert failure("v 0 0\n").includes("line 1: a vertex has fewer than three coordinates");
	assert failure("v 0 0 nan\nv 1 0 0\nv 0 1 0\nf 1 2 3\n").includes("no finite number");
	assert failure("hello\n").includes("holds no face");
	assert failure("").includes("holds no face");
}

test "each object is a node, and each material of it a primitive" {
	const library = "newmtl red\nKd 1 0 0\nnewmtl glass\nKd 0.5 0.5 0.5\nd 0.25\n";
	const text = CUBE + "o box\nusemtl red\nf 4 3 2 1\nf 5 6 7 8\nusemtl glass\nf 1 2 6 5\no lid\nf 2 3 7 6\n";
	const data = opened(text, library).read.data;
	assert data.nodes[data.sceneRoots[0]].name == "box" && data.nodes[data.sceneRoots[1]].name == "lid";
	assert data.materials.length == 2 && data.meshes.length == 3;
	assert data.materials[0].name == "red" && data.materials[1].name == "glass";
	assert data.meshMaterials[0] == 0 && data.meshMaterials[1] == 1 && data.meshMaterials[2] == 1;
}

test "a texture's options place it, and its name keeps its spaces" {
	const library = "newmtl wall\nmap_Kd -s 2 4 1 -o 0.5 0 sub dir\\my wall.png\nmap_Bump -bm 0.3 bump.png\nmap_d mask.png\n";
	const text = "v 0 0 0\nv 1 0 0\nv 0 1 0\nvt 0 0\nvt 1 0\nvt 0 1\nusemtl wall\nf 1/1 2/2 3/3\n";
	const model = opened(text, library);
	const image = model.read.left[0];
	assert image !== null && image.uri == "sub dir/my wall.png";
	const mesh = model.read.data.meshes[0];
	let least: float32 = 9.0;
	let most: float32 = -9.0;
	for (let i = 0; i < 3; i++) {
		least = Math.min(least, mesh.vertices[i * mesh.stride() + UV_AT]) as float32;
		most = Math.max(most, mesh.vertices[i * mesh.stride() + UV_AT]) as float32;
	}
	assert isNear(least as float64, 0.5) && isNear(most as float64, 2.5);
	assert model.leftOut.includes("wall: map_Bump bump.png") && model.leftOut.includes("wall: map_d mask.png");
}

test "a material no library holds is drawn plain and named" {
	const model = opened("v 0 0 0\nv 1 0 0\nv 0 1 0\nusemtl gone\nf 1 2 3\nl 1 2\nwhat 1\n");
	assert model.read.data.materials[0].name == "gone";
	assert model.leftOut.includes('material "gone": no library of the model holds it');
	assert model.leftOut.includes("lines (l)") && model.leftOut.includes('"what" statements');
}

test "vertex colours and material colours are taken from sRGB, which a mesh keeps" {
	const corners = "v 1 0 0\nv 0 1 0\n";
	const coloured = opened("v 0 0 0 0.5 0.5 0.5\nv 1 0 0 0.5 0.5 0.5\nv 0 1 0 0.5 0.5 0.5\nf 1 2 3\n");
	const painted = opened("v 0 0 0\n" + corners + "usemtl grey\nf 1 2 3\n", "newmtl grey\nKd 0.5 0.5 0.5\n");
	for (const model of [coloured, painted]) {
		const mesh = model.read.data.meshes[0];
		assert mesh.stride() == 10 && isNear(mesh.vertices[6] as float64, 0.5);
	}
}

test "faces of one smoothing group share a normal, and the rest are flat" {
	const roof = "v 0 0 0\nv 1 0 0\nv 0 1 1\nv 1 1 1\nv 0 2 0\nv 1 2 0\n";
	const faces = "f 1 2 4 3\nf 3 4 6 5\n";
	const smooth = opened(roof + "s 1\n" + faces).read.data.meshes[0];
	const flat = opened(roof + "s off\n" + faces).read.data.meshes[0];
	assert (smooth.vertices.length as int32) / smooth.stride() == 6;
	assert (flat.vertices.length as int32) / flat.stride() == 8;
}

test "a polygon with a bay is cut inside its outline" {
	const mesh = modelMesh();
	mesh.points = [0.0, 0.0, 0.0, 4.0, 0.0, 0.0, 4.0, 4.0, 0.0, 2.0, 1.0, 0.0, 0.0, 4.0, 0.0];
	mesh.corners = [0, 1, 2, 3, 4];
	mesh.faces = [0, 5];
	let corners: Vec<int32> = [];
	triangulate(mesh, 0, corners);
	assert corners.length == 9;
	let area: float64 = 0.0;
	for (let i = 0; i < 9; i += 3) {
		const a = mesh.corners[corners[i]] * 3;
		const b = mesh.corners[corners[i + 1]] * 3;
		const c = mesh.corners[corners[i + 2]] * 3;
		const twice = (mesh.points[b] - mesh.points[a]) * (mesh.points[c + 1] - mesh.points[a + 1])
			- (mesh.points[b + 1] - mesh.points[a + 1]) * (mesh.points[c] - mesh.points[a]);
		assert twice > 0.0;
		area += (twice as float64) * 0.5;
	}
	assert isNear(area, 10.0);
}

test "a normal is shared across an edge both faces run apart, and not across a corner" {
	const mesh = modelMesh();
	mesh.points = [0.0, 0.0, 0.0, 1.0, 0.0, 0.0, 0.0, 1.0, 0.0, -1.0, 0.0, 1.0, 0.0, -1.0, 0.0];
	mesh.corners = [0, 1, 2, 0, 3, 4];
	mesh.faces = [0, 3, 6];
	const normals = smoothedNormals(mesh, { groups: [1, 1], masks: false, edges: [] });
	assert isNear(normals[2] as float64, 1.0) && !isNear(normals[11] as float64, 1.0);
}

test "numbers are read as they are written" {
	assert realOf("1.5") == 1.5 && realOf("-0.25e2") == -25.0 && realOf(".5") == 0.5 && realOf("1e-3") == 0.001;
	assert Number.isNaN(realOf("-1.#IND")) && Number.isNaN(realOf("nan")) && realOf("1e-999") == 0.0;
	assert !Number.isFinite(realOf("1e999"));
	let at: int32 = 0;
	assert wholeAt("99999999999999999999".asBytes(), at) == 9223372036854775807 && at == 20;
}

test "the libraries of a line, and where a named file lies" {
	const named = objLibraries("mtllib my colours.mtl other.mtl\n  mtllib C:\\work\\last.mtl\n".asBytes());
	assert named.length == 3 && named[0] == "my colours.mtl" && named[1] == "other.mtl" && named[2] == "last.mtl";
	assert writtenPath("tex\\a.png") == "tex/a.png" && writtenPath("/home/x/a.png") == "a.png";
	assert besideModel("models/car/car.obj", "../wheel.png") == "models/wheel.png";
	assert besideModel("car.obj", "a b.png") == "a b.png";
	assert besideModel("https://x.org/m/car.obj?v=1", "a #1.png") == "https://x.org/m/a%20%231.png";
	assert elsewhere("../../work/a.png") == "a.png" && elsewhere("tex/a.png") == "";
}

test "an OBJ of any broken length is read or refused" {
	const text = CUBE + "vt 0 0\nvn 0 0 1\nusemtl a\ns 1\n" + CUBE_FACES + "f 1/1/1 2/1/1 3/1/1\n";
	const bytes = text.asBytes();
	for (let end = 0; end < (bytes.length as int32); end++) {
		const _read = readObj(bytes[0..end], "cut.obj", GltfMaterialImport.Legacy, GltfImages.Left, []);
	}
	assert apart([vec3(0.0, 0.0, 0.0)], [vec3(0.0, 0.0, 3.0)]) == 3.0;
}
