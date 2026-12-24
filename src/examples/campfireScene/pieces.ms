import { sinf, cosf } from "../../math/mat4";
import { MeshId, MaterialId, addMeshData } from "../../void3d/draw";
import { Vec3, vec3, eulerQuat } from "../../math/math3d";
import { MeshData, Rgba, Box, addBox, addPlane } from "../../void3d/meshData";
import {
	NodeId3D,
	Transform3D,
	addGroup,
	addMeshNode,
	setName,
	setPickable,
	NO_NODE_ID,
} from "../../void3d/scene";
import { addBakedFrames } from "../../void3d/animation";
import { CampfireError, bailedAt, context, tree } from "./stage";
import { groundColor } from "./materials";

const GROUND_HALF_SIZE: float32 = 40.0;
const LOG_RING_RADIUS: float32 = 0.42;
const LOGS: int32 = 3;
const BAKED_STONE: int32 = 0;
const PLAIN_STONE: int32 = 1;
const STONE: Rgba = { red: 0.5, green: 0.44, blue: 0.48, alpha: 1.0 };
const LOG_WOOD: Rgba = { red: 0.3, green: 0.18, blue: 0.14, alpha: 1.0 };

const STONES: Vec<Box> = [
	stone(-2.2, 0.5, 1.1, 1.1, 4.6, 0.0),
	stone(-1.3, 1.9, 1.2, 1.2, 1.5, 0.0),
	stone(-2.6, -2.9, 1.0, 1.0, 3.0, 0.0),
	stone(0.2, -3.6, 1.0, 1.0, 1.9, 0.0),
	stone(2.0, -1.9, 1.3, 1.3, 1.7, 0.0),
	stone(2.6, -3.1, 1.2, 1.2, 3.3, 0.0),
	stone(2.3, 2.0, 1.6, 0.9, 0.35, 0.1),
	stone(3.3, 2.8, 1.6, 0.9, 0.35, 0.05),
	stone(4.3, 3.6, 1.6, 0.9, 0.35, 0.12),
	stone(5.3, 4.4, 1.6, 0.9, 0.35, 0.02),
	stone(-6.6, 3.6, 3.2, 2.6, 0.7, 0.0),
	stone(-8.2, -1.8, 1.4, 1.4, 1.2, 0.0),
	stone(-7.1, -3.1, 1.4, 1.4, 1.9, 0.0),
	stone(-9.3, -0.6, 1.4, 1.4, 0.7, 0.0),
	stone(-6.0, -4.3, 1.2, 1.2, 2.6, 0.0),
	stone(4.2, -7.2, 1.3, 1.3, 2.4, 0.0),
	stone(5.4, -6.2, 1.2, 1.2, 1.4, 0.0),
	stone(6.2, -5.0, 1.2, 1.2, 0.8, 0.0),
	stone(3.2, -8.4, 1.2, 1.2, 3.6, 0.0),
	stone(7.2, 0.4, 1.3, 1.3, 0.9, 0.0),
	stone(-3.8, 7.2, 1.4, 1.4, 1.1, 0.0),
	stone(0.4, -10.5, 1.3, 1.3, 2.2, 0.0),
	stone(9.0, 6.2, 1.2, 1.2, 0.6, 0.0),
	stone(-11.0, -7.0, 1.5, 1.5, 3.0, 0.0),
	stone(10.5, -3.5, 1.4, 1.4, 1.8, 0.0),
	stone(-1.0, 11.0, 1.6, 1.2, 0.8, 0.0),
];

// The logs hang under their own group rather than off the root, so the tree has a real nested
// transform to propagate through. The group sits at the identity unless a check turns it, and
// `local * identity` is exact, so the six standing configurations see the same pixels.
let logGroup: NodeId3D = NO_NODE_ID;

let firstLogNode: NodeId3D = NO_NODE_ID;
let bakedStoneNode: NodeId3D = NO_NODE_ID;
let plainStoneNode: NodeId3D = NO_NODE_ID;
let stoneFrameMeshes: Vec<MeshId> = [];

function stone(
	x: float32,
	z: float32,
	width: float32,
	depth: float32,
	height: float32,
	yaw: float32,
): Box {
	return {
		base: { x: x, y: 0.0, z: z },
		size: { x: width, y: height, z: depth },
		yaw: yaw,
		tilt: 0.0,
		color: STONE,
	};
}

function leaningLog(i: int32): Box {
	const yaw: float32 = (i as float32) * 2.094 + 0.4;
	const logX: float32 = sinf(yaw) * LOG_RING_RADIUS;
	const logZ: float32 = cosf(yaw) * LOG_RING_RADIUS;
	return {
		base: { x: logX, y: 0.0, z: logZ },
		size: { x: 0.16, y: 0.95, z: 0.16 },
		yaw: yaw,
		tilt: -0.85,
		color: LOG_WOOD,
	};
}

export function insideStone(x: float32, z: float32): boolean {
	for (const block of STONES) {
		const halfX: float32 = block.size.x * 0.5 + 0.15;
		const halfZ: float32 = block.size.z * 0.5 + 0.15;
		if (Math.abs(x - block.base.x) < halfX && Math.abs(z - block.base.z) < halfZ) {
			return true;
		}
	}
	return false;
}

// A box's placement as a node transform. `toWorld` tilts about X first and then yaws about Y,
// so the node's rotation is `eulerQuat(tilt, yaw, 0)` — measured against the builder's own
// matrix in out/tmp/quatProbe, where the three other orderings are wrong by 0.78 to 1.5 and
// this one agrees to 1.19e-7, one float32 ulp at this magnitude.
function placement(this block: Box): Transform3D {
	return {
		...Transform3D.identity(),
		position: block.base,
		rotation: eulerQuat(block.tilt, block.yaw, 0.0),
	};
}

// The same box modelled at the origin, unturned: everything that used to be baked into the
// vertices now lives in the node instead. Size and colour stay, because they are the shape
// rather than the placement.
function unplaced(this block: Box): Box {
	const origin: Vec3 = vec3(0.0, 0.0, 0.0);
	const flat: float32 = 0.0;
	return { ...block, base: origin, yaw: flat, tilt: flat };
}

function geometry(this block: Box): Result<MeshData, CampfireError> {
	let data: MeshData = MeshData.empty();
	const added = addBox(data, block.unplaced());
	if (!added.ok) { return Result.err(bailedAt(`a box, ${added.error.toString()}`)); }
	return Result.ok(data);
}

function placeMesh(
	data: MeshData,
	where: Transform3D,
	under: NodeId3D,
	material: MaterialId,
): Result<NodeId3D, CampfireError> {
	const uploaded = addMeshData(context, data);
	if (!uploaded.ok) { return Result.err(bailedAt("addMeshData")); }
	const placed = addMeshNode(tree, under, where, uploaded.value, material);
	if (!placed.ok) { return Result.err(bailedAt("placing a piece")); }
	return Result.ok(placed.value);
}

function placeBox(
	block: Box,
	under: NodeId3D,
	material: MaterialId,
): Result<NodeId3D, CampfireError> {
	const data = try block.geometry();
	return placeMesh(data, block.placement(), under, material);
}

function placeGround(root: NodeId3D, material: MaterialId): Result<NodeId3D, CampfireError> {
	let ground: MeshData = MeshData.empty();
	const plane = addPlane(ground, GROUND_HALF_SIZE, groundColor());
	if (!plane.ok) { return Result.err(bailedAt(`the ground, ${plane.error.toString()}`)); }
	return placeMesh(ground, Transform3D.identity(), root, material);
}

// One stone goes through the vertex-baked path with two identical frames: the image cannot
// change, and upload, frame swap and the mid-run rebuild all run on it every capture.
function placeBakedStone(
	block: Box,
	root: NodeId3D,
	material: MaterialId,
): Result<NodeId3D, CampfireError> {
	const data = try block.geometry();
	const frames: Vec<MeshData> = [data, data];
	const baked = addBakedFrames(context, frames);
	if (!baked.ok) { return Result.err(bailedAt("the baked stone")); }
	stoneFrameMeshes = baked.value;
	const placed = addMeshNode(tree, root, block.placement(), stoneFrameMeshes[0], material);
	if (!placed.ok) { return Result.err(bailedAt("placing the baked stone")); }
	setName(tree, placed.value, "bakedStone");
	setPickable(tree, placed.value, true);
	return Result.ok(placed.value);
}

export function bakedStoneFrames(): Vec<MeshId> { return stoneFrameMeshes; }

export function addLogGroup(root: NodeId3D): void {
	logGroup = addGroup(tree, root, Transform3D.identity());
	setName(tree, logGroup, "logs");
	setPickable(tree, logGroup, true);
}

// The ground, the stones and three leaning logs, each its own piece of local-space geometry
// with its own place in the tree. The ground and the stones hang off the root; the logs hang off
// the group, so their world matrix is the two-level product the flat pieces never exercise.
export function placePieces(
	root: NodeId3D,
	lit: MaterialId,
	ground: MaterialId,
): Result<void, CampfireError> {
	const _ground = try placeGround(root, ground);
	bakedStoneNode = try placeBakedStone(STONES[BAKED_STONE], root, lit);
	plainStoneNode = try placeBox(STONES[PLAIN_STONE], root, lit);
	for (let i = PLAIN_STONE + 1; i < (STONES.length as int32); i++) {
		const _stone = try placeBox(STONES[i], root, lit);
	}
	firstLogNode = try placeBox(leaningLog(0), logGroup, lit);
	for (let i = 1; i < LOGS; i++) {
		const _log = try placeBox(leaningLog(i), logGroup, lit);
	}
	return Result.ok(null);
}

export struct CampfireTargets {
	logs: NodeId3D;
	firstLog: NodeId3D;
	bakedStone: NodeId3D;
	plainStone: NodeId3D;
}

export function campfireTargets(): CampfireTargets {
	return {
		logs: logGroup,
		firstLog: firstLogNode,
		bakedStone: bakedStoneNode,
		plainStone: plainStoneNode,
	};
}
