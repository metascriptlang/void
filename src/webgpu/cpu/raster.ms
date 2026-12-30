import {
	GPUCpuProgram,
	GPUCpuStage,
	GPURenderPipelineDescriptor,
	GPU_MAX_COLOR_ATTACHMENTS,
} from "../types.ms";
import { boundFacts } from "../validate.ms";
import { pipelineRecords, shaderRecords, slotIndex, textureRecords, viewRecords } from "../pool.ms";
import { shaders } from "../dummy/shader";
import { stop, stopOnMember } from "../dummy/stop";
import { blendTexel } from "./blend";
import { descriptors } from "./pipeline";
import { bindImages, heightOf, sample, widthOf } from "./sample";
import { programs } from "./shader";
import { isScreen } from "./surface";
import { levelSide, texelOffset, texelSlot, textures, touch } from "./texture";
import { readAttributes, readUniforms, vertexAt } from "./vertices";

when (voidSceneKit) {
	import { drawToScene } from "../scenekit/draw";
	import { voidSceneClip } from "../scenekit/scene.h";
}

struct Area {
	left: float32;
	top: float32;
	width: float32;
	height: float32;
}

struct Target {
	slot: int32;
	level: int32;
	first: int32;
	width: int32;
	blueFirst: boolean;
}

// The pixels a draw may touch: x0 and y0 inclusive, x1 and y1 not.
struct Bounds {
	x0: int32;
	y0: int32;
	x1: int32;
	y1: int32;
}

const stage = new GPUCpuStage(sample, widthOf, heightOf);
let view: uint32 = 0;
let area: Area = { width: 0.0 };
let bounds: Bounds = { x0: 0 };
// A corner sits on a grid of 1/256 of a pixel, as D3D11.3's rasteriser holds it (functional
// specification, 3.4.1), so an edge test is exact and two triangles agree on the edge they share.
const SUBPIXELS: int64 = 256;
const FURTHEST = 1.0e8;
const snapped: int64[] = [0, 0, 0, 0, 0, 0];
const corners: float32[] = [0.0, 0.0, 0.0, 0.0, 0.0, 0.0];
// One over each corner's w, by which its values are multiplied.
const shares: float32[] = [1.0, 1.0, 1.0];
const values: float32[] = [];
const stepsX: float32[] = [];
const stepsY: float32[] = [];

export function openTarget(color: uint32, width: int32, height: int32): void {
	view = color;
	area = { left: 0.0, top: 0.0, width: width as float32, height: height as float32 };
	bounds = { x0: 0, y0: 0, x1: width, y1: height };
}

export function setViewport(
	x: float32,
	y: float32,
	width: float32,
	height: float32,
	_minDepth: float32,
	_maxDepth: float32,
): void {
	area = { left: x, top: y, width, height };
}

export function setScissorRect(x: int32, y: int32, width: int32, height: int32): void {
	bounds = { x0: x, y0: y, x1: x + width, y1: y + height };
}

function targetOf(): Target {
	const seen = viewRecords.slots[viewRecords.slotIndex(view)];
	const slot = texelSlot("a draw", seen.texture);
	const texture = textureRecords.slots[slot];
	if (texture.format != "rgba8unorm" && texture.format != "bgra8unorm") {
		stop(`a draw into GPUTexture ${texture.id}, which is ${texture.format}`);
	}
	return {
		slot,
		level: seen.baseMip,
		first: texelOffset(texture, seen.baseMip, 0, 0, seen.baseLayer) as int32,
		width: levelSide(texture.width, seen.baseMip),
		blueFirst: texture.format == "bgra8unorm",
	};
}

function refuseUnported(descriptor: GPURenderPipelineDescriptor): void {
	const topology = descriptor.primitive.topology ?? "triangle-list";
	if (topology != "triangle-list") {
		stopOnMember("primitive.topology", topology);
	}
	const cull = descriptor.primitive.cullMode ?? "none";
	if (cull != "none") {
		stopOnMember("primitive.cullMode", cull);
	}
	for (let i = 1; i < GPU_MAX_COLOR_ATTACHMENTS; i++) {
		if (descriptor.fragment.targets[i].format != null) {
			stop("a draw into more than one colour target");
		}
	}
}

export function drawTriangles(
	indexed: boolean,
	count: int32,
	instanceCount: int32,
	first: int32,
	baseVertex: int32,
	firstInstance: int32,
): void {
	when (voidSceneKit) {
		if (isScreen(viewRecords.slots[viewRecords.slotIndex(view)].texture)) {
			if (bounds.x1 <= bounds.x0 || bounds.y1 <= bounds.y0) { return; }
			voidSceneClip(
				(bounds.x0 as float32) / area.width * 2.0 - 1.0,
				1.0 - (bounds.y1 as float32) / area.height * 2.0,
				(bounds.x1 as float32) / area.width * 2.0 - 1.0,
				1.0 - (bounds.y0 as float32) / area.height * 2.0,
			);
			drawToScene(indexed, count, instanceCount, first, baseVertex, firstInstance);
			return;
		}
	}
	const p = pipelineRecords.slotIndex(boundFacts.pipeline);
	const s = shaderRecords.slotIndex(pipelineRecords.slots[p].shader);
	const program = programs[s];
	const vertex = program.vertex;
	const fragment = program.fragment;
	if (vertex == null || fragment == null) {
		stop(`a draw with shader ${pipelineRecords.slots[p].shader}, which holds no CPU function`);
	}
	refuseUnported(descriptors[p]);
	const target = targetOf();
	touch(target.slot);
	readUniforms(stage, program);
	bindImages(shaders[s]);
	while (values.length < program.varyings * 3) {
		values.push(0.0);
		stepsX.push(0.0);
		stepsY.push(0.0);
	}
	for (let i = firstInstance; i < firstInstance + instanceCount; i++) {
		readAttributes(stage, descriptors[p], true, i);
		for (let v = 0; v + 2 < count; v += 3) {
			for (let corner = 0; corner < 3; corner++) {
				const index = vertexAt(indexed, first + v + corner) + baseVertex;
				stage.vertexIndex = index;
				readAttributes(stage, descriptors[p], false, index);
				vertex(stage);
				placeCorner(corner as int32, program.varyings);
			}
			fillTriangle(target, descriptors[p], program.varyings, fragment);
		}
	}
}

function placeCorner(corner: int32, varyings: int32): void {
	const w = stage.position[3];
	if (!(w > 0.0)) {
		stop(`a vertex with w ${w}, behind the eye: the CPU device clips no depth`);
	}
	const share: float32 = 1.0 / w;
	shares[corner] = share;
	corners[corner * 2] = area.left + (stage.position[0] * share + 1.0) * 0.5 * area.width;
	corners[corner * 2 + 1] = area.top + (1.0 - stage.position[1] * share) * 0.5 * area.height;
	for (let axis = corner * 2; axis < corner * 2 + 2; axis++) {
		const placed = Math.floor(corners[axis] * (SUBPIXELS as float64) + 0.5);
		if (!(Math.abs(placed) < FURTHEST)) {
			stop(`a vertex at pixel ${corners[axis]}`);
		}
		snapped[axis] = placed as int64;
		corners[axis] = (placed / (SUBPIXELS as float64)) as float32;
	}
	for (let k = 0; k < varyings; k++) {
		values[corner * varyings + k] = stage.varyings[k] * share;
	}
}

// Turns varyings held over w into their own values and slopes at a pixel whose 1/w is `share`.
function foreshorten(varyings: int32, share: float32, shareX: float32, shareY: float32): void {
	const w: float32 = 1.0 / share;
	for (let k = 0; k < varyings; k++) {
		const value: float32 = stage.varyings[k] * w;
		stage.varyings[k] = value;
		stage.slopesX[k] = (stepsX[k] - value * shareX) * w;
		stage.slopesY[k] = (stepsY[k] - value * shareY) * w;
	}
}

// Whether a pixel centre that lies on the edge belongs to it: a top or a left edge of a triangle
// wound clockwise on the screen, so two triangles that share an edge draw its pixels once.
function ownsEdge(dx: int64, dy: int64): boolean {
	return dy < 0 || (dy == 0 && dx > 0);
}

struct Edge {
	x: int64;
	y: int64;
	dx: int64;
	dy: int64;
	least: int64;
}

function edgeFrom(from: int32, to: int32): Edge {
	const dx = snapped[to * 2] - snapped[from * 2];
	const dy = snapped[to * 2 + 1] - snapped[from * 2 + 1];
	return {
		x: snapped[from * 2],
		y: snapped[from * 2 + 1],
		dx,
		dy,
		least: ownsEdge(dx, dy) ? 0 : 1,
	};
}

function holds(this edge: Edge, x: int32, y: int32): boolean {
	const px = (x as int64) * SUBPIXELS + SUBPIXELS / 2;
	const py = (y as int64) * SUBPIXELS + SUBPIXELS / 2;
	return edge.dx * (py - edge.y) - edge.dy * (px - edge.x) >= edge.least;
}

function firstCentre(at: float32): int32 {
	return Math.ceil(at - 0.5) as int32;
}

function fillTriangle(
	target: Target,
	descriptor: GPURenderPipelineDescriptor,
	varyings: int32,
	fragment: (stage: GPUCpuStage) => boolean,
): void {
	const ax = corners[0];
	const ay = corners[1];
	const area2: float32 =
		(corners[2] - ax) * (corners[5] - ay) - (corners[3] - ay) * (corners[4] - ax);
	if (!(area2 != 0.0)) {
		return;
	}
	const second = area2 > 0.0 ? 1 : 2;
	const bx = corners[second * 2];
	const by = corners[second * 2 + 1];
	const cx = corners[(3 - second) * 2];
	const cy = corners[(3 - second) * 2 + 1];
	const size: float32 = Math.abs(area2) as float32;
	const across = (alongB: float32, alongC: float32): float32 =>
		(alongB * (cy - ay) - alongC * (by - ay)) / size;
	const down = (alongB: float32, alongC: float32): float32 =>
		(alongC * (bx - ax) - alongB * (cx - ax)) / size;
	for (let k = 0; k < varyings; k++) {
		const alongB: float32 = values[second * varyings + k] - values[k];
		const alongC: float32 = values[(3 - second) * varyings + k] - values[k];
		stepsX[k] = across(alongB, alongC);
		stepsY[k] = down(alongB, alongC);
		stage.slopesX[k] = stepsX[k];
		stage.slopesY[k] = stepsY[k];
	}
	const flat = shares[0] == 1.0 && shares[1] == 1.0 && shares[2] == 1.0;
	const shareX = across(shares[second] - shares[0], shares[3 - second] - shares[0]);
	const shareY = down(shares[second] - shares[0], shares[3 - second] - shares[0]);
	const x0 = Math.max(bounds.x0, firstCentre(Math.min(ax, Math.min(bx, cx)) as float32));
	const x1 = Math.min(bounds.x1, firstCentre(Math.max(ax, Math.max(bx, cx)) as float32) + 1);
	const y0 = Math.max(bounds.y0, firstCentre(Math.min(ay, Math.min(by, cy)) as float32));
	const y1 = Math.min(bounds.y1, firstCentre(Math.max(ay, Math.max(by, cy)) as float32) + 1);
	const ab = edgeFrom(0, second);
	const bc = edgeFrom(second, 3 - second);
	const ca = edgeFrom(3 - second, 0);
	for (let y = y0; y < y1; y++) {
		const py: float32 = (y as float32) + 0.5;
		for (let x = x0; x < x1; x++) {
			const px: float32 = (x as float32) + 0.5;
			if (!ab.holds(x, y) || !bc.holds(x, y) || !ca.holds(x, y)) {
				continue;
			}
			for (let k = 0; k < varyings; k++) {
				stage.varyings[k] = values[k] + (px - ax) * stepsX[k] + (py - ay) * stepsY[k];
			}
			if (!flat) {
				foreshorten(
					varyings,
					shares[0] + (px - ax) * shareX + (py - ay) * shareY,
					shareX,
					shareY,
				);
			}
			if (!fragment(stage)) {
				continue;
			}
			blendTexel(
				textures[target.slot].levels[target.level],
				target.first + (y * target.width + x) * 4,
				target.blueFirst,
				descriptor.fragment.targets[0],
				stage.color,
			);
		}
	}
}
