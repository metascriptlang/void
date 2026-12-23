// The table's procedural assets: the board's felt and its normal map, the dissolve's noise, and the
// board, card and cube meshes.

import { Vec3, vec3 } from "../../math/math3d";
import { FilterMode, Wrap } from "../../gpu/state";
import { originTopLeft } from "../../gpu/door";
import {
	MeshData, MeshError, Rgba, Uv, addTexturedVertex, addTriangle, addTangents, addTexturedCube,
} from "../../void3d/meshData";
import { TextureId } from "../../void3d/texture";
import { MeshId } from "../../void3d/draw";
import { ANCHOR_CENTER } from "../../void3d/billboard";
import { labelQuad } from "../../void3d/worldLabel";
import { mesh, texture } from "./table";

const BOARD_HALF_X: float32 = 4.0;
const BOARD_HALF_Z: float32 = 3.0;
const BOARD_REPEAT_X: float32 = 4.0;
const BOARD_REPEAT_Z: float32 = 3.0;
const TILE: int32 = 32;
const WHITE: Rgba = { red: 1.0, green: 1.0, blue: 1.0, alpha: 1.0 };

export function texelOf(red: int32, green: int32, blue: int32): uint32 {
	return (0xFF000000 as uint32) | ((blue as uint32) << (16 as uint32)) |
		((green as uint32) << (8 as uint32)) | (red as uint32);
}

// A cheap repeatable hash in [0, 12], so the felt is not flat.
function grain(x: int32, y: int32): int32 {
	return (x * 73 + y * 151 + x * y * 13) % 13;
}

// The board's felt: green, with a darker stitch line along the tile's first row and column.
export function feltTile(): TextureId {
	let pixels: uint32[] = [];
	for (let y = 0; y < TILE; y++) {
		for (let x = 0; x < TILE; x++) {
			const noise: int32 = grain(x, y);
			if (x == 0 || y == 0) {
				pixels.push(texelOf(14, 60 + noise, 30));
			} else {
				pixels.push(texelOf(24 + noise / 2, 108 + noise, 54 + noise / 2));
			}
		}
	}
	return texture(pixels, TILE, TILE, FilterMode.Nearest, Wrap.Repeat);
}

// A tangent-space normal map: flat, with the stitch line tilted each side of its groove, so the
// light catches one edge of it. Bytes are (n * 0.5 + 0.5) * 255.
export function stitchNormals(): TextureId {
	let pixels: uint32[] = [];
	for (let y = 0; y < TILE; y++) {
		for (let x = 0; x < TILE; x++) {
			let red: int32 = 128;
			let green: int32 = 128;
			if (x == 0) { red = 204; }
			if (x == 1) { red = 51; }
			if (y == 0) { green = 204; }
			if (y == 1) { green = 51; }
			pixels.push(texelOf(red, green, 229));
		}
	}
	return texture(pixels, TILE, TILE, FilterMode.Nearest, Wrap.Repeat);
}

// Sixteen columns whose red climbs with u, so a dissolve threshold takes the card from its left
// edge. Every column's grain stays under its 16-step, so a threshold between two columns cuts
// exactly the columns below it.
export function noiseRamp(): TextureId {
	let pixels: uint32[] = [];
	for (let y = 0; y < 16; y++) {
		for (let x = 0; x < 16; x++) {
			pixels.push(texelOf(x * 16 + 4 + grain(x, y) / 2, 0, 0));
		}
	}
	return texture(pixels, 16, 16, FilterMode.Nearest, Wrap.Clamp);
}

// The board lies in the xz plane facing +y and repeats its tile; the tangents follow the uvs.
export function boardMesh(): MeshId {
	let data: MeshData = MeshData.withUvs();
	const normal: Vec3 = vec3(0.0, 1.0, 0.0);
	const corners: Vec<Vec3> = [
		vec3(-BOARD_HALF_X, 0.0, BOARD_HALF_Z), vec3(BOARD_HALF_X, 0.0, BOARD_HALF_Z),
		vec3(BOARD_HALF_X, 0.0, -BOARD_HALF_Z), vec3(-BOARD_HALF_X, 0.0, -BOARD_HALF_Z),
	];
	const uvs: Vec<Uv> = [
		{ u: 0.0, v: BOARD_REPEAT_Z }, { u: BOARD_REPEAT_X, v: BOARD_REPEAT_Z },
		{ u: BOARD_REPEAT_X, v: 0.0 }, { u: 0.0, v: 0.0 },
	];
	for (let i = 0; i < 4; i++) {
		if (!addTexturedVertex(data, corners[i], normal, uvs[i], WHITE).ok) { unreachable; }
	}
	if (!addTriangle(data, 0, 1, 2).ok || !addTriangle(data, 0, 2, 3).ok) { unreachable; }
	if (!addTangents(data).ok) { unreachable; }
	return mesh(data);
}

// A unit quad facing +z, centred, with v flipped where a target's rows run bottom-up.
export function cardQuad(): MeshId {
	const shape: Result<MeshData, MeshError> = labelQuad(ANCHOR_CENTER, !originTopLeft());
	if (!shape.ok) { unreachable; }
	return mesh(shape.value);
}

export function cube(width: float32, height: float32, depth: float32): MeshId {
	let data: MeshData = MeshData.withUvs();
	if (!addTexturedCube(data, vec3(width, height, depth), true, WHITE).ok) { unreachable; }
	return mesh(data);
}
