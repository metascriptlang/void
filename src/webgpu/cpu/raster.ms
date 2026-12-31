import {
	GPUColorTargetState,
	GPUCpuStage,
	GPURenderPipelineDescriptor,
	GPU_MAX_COLOR_ATTACHMENTS,
} from "../types.ms";
import { boundFacts } from "../validate.ms";
import { pipelineRecords, shaderRecords, slotIndex, textureRecords, viewRecords } from "../pool.ms";
import { shaders } from "../dummy/shader";
import { stop, stopOnMember } from "../dummy/stop";
import { isPlainOver } from "./blend";
import { NO_EDGE, SUBPIXELS, edgeFrom, snapped } from "./edges";
import { Ink, Shape, fill, starts, stepsX, stepsY } from "./fill";
import { descriptors } from "./pipeline";
import { bindImages, heightOf, sample, widthOf } from "./sample";
import { programs } from "./shader";
import { levelSide, texelOffset, texelSlot } from "./texture";
import { readAttributes, readUniforms, vertexAt } from "./vertices";

struct Area {
	left: float32;
	top: float32;
	width: float32;
	height: float32;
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
const FURTHEST = 1.0e8;
const corners: float32[] = [0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0];
// One over each corner's w, by which its values are multiplied.
const shares: float32[] = [1.0, 1.0, 1.0, 1.0];
const values: float32[] = [];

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

function inkOf(
	fragment: (stage: GPUCpuStage) => boolean,
	area: ((stage: GPUCpuStage) => int32) | null,
	state: GPUColorTargetState,
): Ink {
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
		fragment,
		area,
		state,
		plain: isPlainOver(state),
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
	const p = pipelineRecords.slotIndex(boundFacts.pipeline);
	const s = shaderRecords.slotIndex(pipelineRecords.slots[p].shader);
	const program = programs[s];
	const vertex = program.vertex;
	const fragment = program.fragment;
	if (vertex == null || fragment == null) {
		stop(`a draw with shader ${pipelineRecords.slots[p].shader}, which holds no CPU function`);
	}
	refuseUnported(descriptors[p]);
	const ink = inkOf(fragment, program.area, descriptors[p].fragment.targets[0]);
	readUniforms(stage, program);
	bindImages(shaders[s]);
	while (values.length < program.varyings * 4) {
		values.push(0.0);
	}
	while (starts.length < program.varyings) {
		starts.push(0.0);
		stepsX.push(0.0);
		stepsY.push(0.0);
	}
	for (let i = firstInstance; i < firstInstance + instanceCount; i++) {
		readAttributes(stage, descriptors[p], true, i);
		const load = (corner: int32, index: int32): void => {
			stage.vertexIndex = index;
			readAttributes(stage, descriptors[p], false, index);
			vertex(stage);
			placeCorner(corner, program.varyings);
		};
		for (let v = 0; v + 2 < count; v += 3) {
			const at = first + v;
			const a = vertexAt(indexed, at);
			const c = vertexAt(indexed, at + 2);
			load(0, a + baseVertex);
			load(1, vertexAt(indexed, at + 1) + baseVertex);
			load(2, c + baseVertex);
			const fan =
				v + 5 < count && vertexAt(indexed, at + 3) == a && vertexAt(indexed, at + 4) == c;
			if (!fan) {
				fillShape(program.varyings, ink, false);
				continue;
			}
			load(3, vertexAt(indexed, at + 5) + baseVertex);
			if (!fillShape(program.varyings, ink, true)) {
				copyCorner(1, 2, program.varyings);
				copyCorner(2, 3, program.varyings);
				fillShape(program.varyings, ink, false);
			}
			v += 3;
		}
	}
}

function copyCorner(to: int32, from: int32, varyings: int32): void {
	shares[to] = shares[from];
	for (let axis = 0; axis < 2; axis++) {
		corners[to * 2 + axis] = corners[from * 2 + axis];
		snapped[to * 2 + axis] = snapped[from * 2 + axis];
	}
	for (let k = 0; k < varyings; k++) {
		values[to * varyings + k] = values[from * varyings + k];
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

function firstCentre(at: float32): int32 {
	return Math.ceil(at - 0.5) as int32;
}

// Twice the area of three corners, positive when they turn clockwise on the screen.
function turn(a: int32, b: int32, c: int32): float32 {
	return (
		(corners[b * 2] - corners[a * 2]) * (corners[c * 2 + 1] - corners[a * 2 + 1]) -
		(corners[b * 2 + 1] - corners[a * 2 + 1]) * (corners[c * 2] - corners[a * 2])
	);
}

// Whether corner 3 makes one convex shape of corners 0 to 2 and lies on the plane of each varying,
// as the fourth corner of a quad does. Snapping moved a corner by up to half of 1/256 pixel an axis.
function joins(varyings: int32, area2: float32): boolean {
	const convex = (twice: float32): boolean => (area2 > 0.0 ? twice > 0.0 : twice < 0.0);
	if (!convex(turn(1, 2, 3)) || !convex(turn(2, 3, 0)) || !convex(turn(3, 0, 1))) {
		return false;
	}
	const dx: float32 = corners[6] - corners[0];
	const dy: float32 = corners[7] - corners[1];
	for (let k = 0; k < varyings; k++) {
		const apart: float32 =
			starts[k] + dx * stepsX[k] + dy * stepsY[k] - values[3 * varyings + k];
		if (!(Math.abs(apart) <= (Math.abs(stepsX[k]) + Math.abs(stepsY[k])) / 128.0)) {
			return false;
		}
	}
	return true;
}

// Draws corners 0 to 2, or 0 to 3 when `quad` and they join. Answers whether it drew corner 3 too.
function fillShape(varyings: int32, ink: Ink, quad: boolean): boolean {
	const ax = corners[0];
	const ay = corners[1];
	const area2 = turn(0, 1, 2);
	if (!(area2 != 0.0)) {
		return false;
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
		starts[k] = values[k];
	}
	const flat = shares[0] == 1.0 && shares[1] == 1.0 && shares[2] == 1.0;
	const four = quad && flat && shares[3] == 1.0 && joins(varyings, area2);
	const third = 3 - second;
	const shape: Shape = {
		varyings,
		x: ax,
		y: ay,
		flat,
		share: shares[0],
		shareX: across(shares[second] - shares[0], shares[3 - second] - shares[0]),
		shareY: down(shares[second] - shares[0], shares[3 - second] - shares[0]),
		edges: !four
			? [edgeFrom(0, second), edgeFrom(second, third), edgeFrom(third, 0), NO_EDGE]
			: second == 1
				? [edgeFrom(0, 1), edgeFrom(1, 2), edgeFrom(2, 3), edgeFrom(3, 0)]
				: [edgeFrom(0, 3), edgeFrom(3, 2), edgeFrom(2, 1), edgeFrom(1, 0)],
	};
	const dx = corners[four ? 6 : 0];
	const dy = corners[four ? 7 : 1];
	const left = firstCentre(Math.min(Math.min(ax, dx), Math.min(bx, cx)) as float32);
	const right = firstCentre(Math.max(Math.max(ax, dx), Math.max(bx, cx)) as float32) + 1;
	const top = firstCentre(Math.min(Math.min(ay, dy), Math.min(by, cy)) as float32);
	const bottom = firstCentre(Math.max(Math.max(ay, dy), Math.max(by, cy)) as float32) + 1;
	fill(
		stage,
		shape,
		ink,
		Math.max(bounds.x0, left),
		Math.max(bounds.y0, top),
		Math.min(bounds.x1, right),
		Math.min(bounds.y1, bottom),
	);
	return four;
}
