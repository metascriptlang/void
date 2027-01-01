import {
	GPUColorTargetState,
	GPUCpuProgram,
	GPUCpuStage,
	GPURenderPipelineDescriptor,
	GPU_MAX_COLOR_ATTACHMENTS,
} from "../types.ms";
import { boundFacts } from "../validate.ms";
import { pipelineRecords, shaderRecords, slotIndex, textureRecords, viewRecords } from "../pool.ms";
import { shaders } from "../dummy/shader";
import { stop, stopOnMember } from "../dummy/stop";
import { isPlainOver } from "./blend";
import { HEAD, clipTriangle, clippedVertex, isInside } from "./clip";
import { biasOf, depthTestOf } from "./depth";
import { NO_EDGE, SUBPIXELS, edgeFrom, snapped } from "./edges";
import { Ink, Shape, Target, fill, starts, stepsX, stepsY } from "./fill";
import { Texels, isDrawable, texelLayout } from "./format";
import { descriptors } from "./pipeline";
import {
	bindResources,
	floatAt,
	heightOf,
	layersOf,
	levelsOf,
	widthOf,
	wordAt,
	wordsOf,
} from "./image";
import { slopeX, slopeY } from "./quad";
import { compare, load, sample, sampleBias, sampleLevel } from "./sample";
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

const stage = new GPUCpuStage({
	sample,
	sampleBias,
	sampleLevel,
	compare,
	load,
	widthOf,
	heightOf,
	layersOf,
	levelsOf,
	wordsOf,
	wordAt,
	floatAt,
	slopeX,
	slopeY,
});
let views: uint32[GPU_MAX_COLOR_ATTACHMENTS] = [];
let area: Area = { width: 0.0 };
let bounds: Bounds = { x0: 0 };
let nearest: float32 = 0.0;
let furthest: float32 = 1.0;
const FURTHEST = 1.0e8;
const corners: float32[] = [0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0];
// One over each corner's w, by which its values are multiplied.
const shares: float32[] = [1.0, 1.0, 1.0, 1.0];
// Corners 0 to 3 as the vertex stage gave them, laid out as clip.ms says.
const vertices: float32[] = [];

export function openTargets(
	colors: uint32[GPU_MAX_COLOR_ATTACHMENTS],
	width: int32,
	height: int32,
): void {
	views = colors;
	area = { left: 0.0, top: 0.0, width: width as float32, height: height as float32 };
	bounds = { x0: 0, y0: 0, x1: width, y1: height };
	nearest = 0.0;
	furthest = 1.0;
}

export function setViewport(
	x: float32,
	y: float32,
	width: float32,
	height: float32,
	minDepth: float32,
	maxDepth: float32,
): void {
	area = { left: x, top: y, width, height };
	nearest = minDepth;
	furthest = maxDepth;
}

export function setScissorRect(x: int32, y: int32, width: int32, height: int32): void {
	bounds = { x0: x, y0: y, x1: x + width, y1: y + height };
}

function targetOf(color: uint32, state: GPUColorTargetState, lane: int32): Target {
	const seen = viewRecords.slots[viewRecords.slotIndex(color)];
	const slot = texelSlot("a draw", seen.texture);
	const texture = textureRecords.slots[slot];
	if (!isDrawable(texture.format)) {
		stop(`a draw into GPUTexture ${texture.id}, which is ${texture.format}`);
	}
	return {
		slot,
		level: seen.baseMip,
		first: texelOffset(texture, seen.baseMip, 0, 0, seen.baseLayer) as int32,
		width: levelSide(texture.width, seen.baseMip),
		layout: texelLayout(texture.format),
		state,
		lane,
	};
}

// Where the draw writes: a pass without a colour target writes depth alone.
function inkOf(
	program: GPUCpuProgram,
	fragment: (stage: GPUCpuStage) => boolean,
	descriptor: GPURenderPipelineDescriptor,
	quads: boolean,
): Ink {
	const states = descriptor.fragment.targets;
	const depth = depthTestOf(descriptor.depthStencil);
	let targets: Vec<Target> = [];
	for (let i = 0; i < GPU_MAX_COLOR_ATTACHMENTS; i++) {
		if (views[i] != 0 && states[i].format != null) {
			targets.push(targetOf(views[i], states[i], (i * 4) as int32));
		}
	}
	const target: Target = targets.length > 0 ? targets[0] : { slot: -1 };
	let others: Vec<Target> = [];
	for (let i = 1; i < targets.length; i++) {
		others.push(targets[i]);
	}
	const isBytes =
		target.layout.channels == 4 &&
		(target.layout.texels == Texels.Unorm8 || target.layout.texels == Texels.Blue8);
	return {
		target,
		others,
		setsDepth: program.setsDepth,
		quads,
		fragment,
		area: program.area,
		plain:
			targets.length == 1 &&
			target.lane == 0 &&
			isBytes &&
			isPlainOver(states[0]) &&
			!depth.used &&
			!program.setsDepth,
		depth,
	};
}

function isRestart(index: int32): boolean {
	return index == (boundFacts.indexFormat == "uint32" ? -1 : 65535);
}

function refuseUnported(descriptor: GPURenderPipelineDescriptor): void {
	const topology = descriptor.primitive.topology ?? "triangle-list";
	if (topology != "triangle-list" && topology != "triangle-strip") {
		stopOnMember("primitive.topology", topology);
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
	const primitive = descriptors[p].primitive;
	const cull = primitive.cullMode ?? "none";
	const draw: Draw = {
		varyings: program.varyings,
		size: HEAD + program.varyings,
		depthClips: !primitive.unclippedDepth,
		hides:
			cull == "none"
				? 0
				: (cull == "back") == ((primitive.frontFace ?? "ccw") == "ccw")
					? 1
					: -1,
		frontTurn: (primitive.frontFace ?? "ccw") == "ccw" ? -1 : 1,
	};
	readUniforms(stage, program);
	const leveled = bindResources(shaders[s]);
	const ink = inkOf(program, fragment, descriptors[p], leveled || program.derives);
	while (vertices.length < draw.size * 4) {
		vertices.push(0.0);
	}
	while (starts.length < program.varyings) {
		starts.push(0.0);
		stepsX.push(0.0);
		stepsY.push(0.0);
	}
	for (let i = firstInstance; i < firstInstance + instanceCount; i++) {
		stage.instanceIndex = i;
		readAttributes(stage, program, descriptors[p], true, i);
		const load = (corner: int32, index: int32): void => {
			stage.vertexIndex = index;
			readAttributes(stage, program, descriptors[p], false, index);
			vertex(stage);
			for (let lane = 0; lane < HEAD; lane++) {
				vertices[corner * draw.size + lane] = stage.position[lane];
			}
			for (let k = 0; k < draw.varyings; k++) {
				vertices[corner * draw.size + HEAD + k] = stage.varyings[k];
			}
		};
		if (descriptors[p].primitive.topology == "triangle-strip") {
			// Every other triangle takes its first two corners turned, so all face one way. The
			// largest index starts a new strip.
			let begun = 0;
			for (let v = 0; v + 2 < count; v++) {
				if (indexed && isRestart(vertexAt(indexed, first + v + 2))) {
					v += 2;
					begun = v + 1;
					continue;
				}
				const odd = (v - begun) & 1;
				load(0, vertexAt(indexed, first + v + odd) + baseVertex);
				load(1, vertexAt(indexed, first + v + 1 - odd) + baseVertex);
				load(2, vertexAt(indexed, first + v + 2) + baseVertex);
				drawTriangle(draw, ink);
			}
			continue;
		}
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
				drawTriangle(draw, ink);
				continue;
			}
			load(3, vertexAt(indexed, at + 5) + baseVertex);
			if (!drawQuad(draw, ink)) {
				drawTriangle(draw, ink);
				copyVertex(1, 2, draw.size);
				copyVertex(2, 3, draw.size);
				drawTriangle(draw, ink);
			}
			v += 3;
		}
	}
}

// What every triangle of a draw shares.
struct Draw {
	varyings: int32;
	size: int32;
	depthClips: boolean;
	// The turn on the screen whose triangles are not drawn: 1 clockwise, -1 the other way, 0 none.
	hides: int32;
	frontTurn: int32;
}

function copyVertex(to: int32, from: int32, size: int32): void {
	for (let i = 0; i < size; i++) {
		vertices[to * size + i] = vertices[from * size + i];
	}
}

function areInside(draw: Draw, count: int32): boolean {
	for (let corner = 0; corner < count; corner++) {
		if (!isInside(vertices, corner * draw.size, draw.depthClips)) {
			return false;
		}
	}
	return true;
}

// Draws corners 0 to 3 as one shape, or answers false and draws nothing.
function drawQuad(draw: Draw, ink: Ink): boolean {
	if (ink.depth.used || !areInside(draw, 4)) {
		return false;
	}
	for (let corner = 0; corner < 4; corner++) {
		placeCorner(corner as int32, draw.size);
	}
	return fillShape(draw, ink, true);
}

function drawTriangle(draw: Draw, ink: Ink): void {
	if (areInside(draw, 3)) {
		placeThree(draw, ink);
		return;
	}
	const count = clipTriangle(vertices, draw.size, draw.depthClips);
	const whole = vertices.slice(0, draw.size * 3);
	for (let v = 1; v + 1 < count; v++) {
		clippedVertex(0, draw.size, vertices[0 .. draw.size]);
		clippedVertex(v as int32, draw.size, vertices[draw.size .. 2 * draw.size]);
		clippedVertex((v + 1) as int32, draw.size, vertices[2 * draw.size .. 3 * draw.size]);
		placeThree(draw, ink);
	}
	// The next triangle of a fan reads these corners again.
	for (let i = 0; i < whole.length; i++) {
		vertices[i] = whole[i];
	}
}

function placeThree(draw: Draw, ink: Ink): void {
	for (let corner = 0; corner < 3; corner++) {
		placeCorner(corner as int32, draw.size);
	}
	fillShape(draw, ink, false);
}

function placeCorner(corner: int32, size: int32): void {
	const at = corner * size;
	const share: float32 = 1.0 / vertices[at + 3];
	shares[corner] = share;
	corners[corner * 2] = area.left + (vertices[at] * share + 1.0) * 0.5 * area.width;
	corners[corner * 2 + 1] = area.top + (1.0 - vertices[at + 1] * share) * 0.5 * area.height;
	for (let axis = corner * 2; axis < corner * 2 + 2; axis++) {
		const placed = Math.floor(corners[axis] * (SUBPIXELS as float64) + 0.5);
		if (!(Math.abs(placed) < FURTHEST)) {
			stop(`a vertex at pixel ${corners[axis]}`);
		}
		snapped[axis] = placed as int64;
		corners[axis] = (placed / (SUBPIXELS as float64)) as float32;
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
function joins(draw: Draw, area2: float32): boolean {
	const convex = (twice: float32): boolean => (area2 > 0.0 ? twice > 0.0 : twice < 0.0);
	if (!convex(turn(1, 2, 3)) || !convex(turn(2, 3, 0)) || !convex(turn(3, 0, 1))) {
		return false;
	}
	const dx: float32 = corners[6] - corners[0];
	const dy: float32 = corners[7] - corners[1];
	for (let k = 0; k < draw.varyings; k++) {
		const apart: float32 =
			starts[k] + dx * stepsX[k] + dy * stepsY[k] - vertices[3 * draw.size + HEAD + k];
		if (!(Math.abs(apart) <= (Math.abs(stepsX[k]) + Math.abs(stepsY[k])) / 128.0)) {
			return false;
		}
	}
	return true;
}

// Draws corners 0 to 2, or 0 to 3 when `quad`, which it leaves undrawn and answers false when they do not join.
function fillShape(draw: Draw, ink: Ink, quad: boolean): boolean {
	const ax = corners[0];
	const ay = corners[1];
	const area2 = turn(0, 1, 2);
	const turned = area2 > 0.0 ? 1 : -1;
	if (!(area2 != 0.0) || turned == draw.hides) {
		return false;
	}
	stage.frontFacing = turned == draw.frontTurn;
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
	const third = 3 - second;
	const flat = shares[0] == 1.0 && shares[1] == 1.0 && shares[2] == 1.0;
	for (let k = 0; k < draw.varyings; k++) {
		// Over w a varying changes evenly on the screen.
		const start: float32 = vertices[HEAD + k] * shares[0];
		const alongB: float32 = vertices[second * draw.size + HEAD + k] * shares[second] - start;
		const alongC: float32 = vertices[third * draw.size + HEAD + k] * shares[third] - start;
		starts[k] = start;
		stepsX[k] = across(alongB, alongC);
		stepsY[k] = down(alongB, alongC);
	}
	if (quad && !(flat && shares[3] == 1.0 && joins(draw, area2))) {
		return false;
	}
	const range: float32 = furthest - nearest;
	const depthOf = (corner: int32): float32 =>
		nearest + vertices[corner * draw.size + 2] * shares[corner] * range;
	const depth = depthOf(0);
	const depthB: float32 = depthOf(second) - depth;
	const depthC: float32 = depthOf(third) - depth;
	const depthX = across(depthB, depthC);
	const depthY = down(depthB, depthC);
	const most: float32 = depth + Math.max(0.0, Math.max(depthB, depthC));
	const slope = Math.max(Math.abs(depthX), Math.abs(depthY)) as float32;
	const shape: Shape = {
		varyings: draw.varyings,
		x: ax,
		y: ay,
		flat,
		share: shares[0],
		shareX: across(shares[second] - shares[0], shares[third] - shares[0]),
		shareY: down(shares[second] - shares[0], shares[third] - shares[0]),
		depth: depth + (ink.depth.used ? biasOf(ink.depth, most, slope) : 0.0),
		depthX,
		depthY,
		edges: !quad
			? [edgeFrom(0, second), edgeFrom(second, third), edgeFrom(third, 0), NO_EDGE]
			: second == 1
				? [edgeFrom(0, 1), edgeFrom(1, 2), edgeFrom(2, 3), edgeFrom(3, 0)]
				: [edgeFrom(0, 3), edgeFrom(3, 2), edgeFrom(2, 1), edgeFrom(1, 0)],
	};
	const dx = corners[quad ? 6 : 0];
	const dy = corners[quad ? 7 : 1];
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
	return quad;
}
