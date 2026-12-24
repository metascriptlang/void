// The animation stacks of an FBX as glTF clips. A stack's layers are combined and its curves
// sampled as ufbx does it (ufbx.c ufbxi_combine_anim_layer 25690-25750 and ufbxi_bake_anim
// 26765-27460 of Godot @e7cfa294): a line stays two keys where a glTF line says the same, and a
// bezier, a rotation and whatever moves by a pivot is sampled thirty times a second. three.js keeps
// the keys alone.
//
// A clip is what the stack's own time span shows, from its start on, where three.js plays every key
// at the time the file gives it.

import { FbxCurve, curveOf, FbxJoin, runsOn, valueOfCurve } from "./fbxCurves";
import { FbxObject, FbxScene, realProperty, wholeProperty, writtenProperty } from "./fbxScene";
import { FbxModel, Motion, poseAt } from "./fbxHierarchy";
import { movesByPivots, Pose, TurnOrder, turnIn } from "./fbxTransform";
import { MorphNode, mixShapes } from "./fbxMorph";
import { ModelDocument } from "./modelDocument";
import {
	blendedTurn,
	eulerDegrees,
	NO_TURN,
	plus,
	Real3,
	real3,
	Real4,
	scaled,
	turned,
} from "./modelMath";

const TRANSLATION = "Lcl Translation";
const ROTATION = "Lcl Rotation";
const SCALING = "Lcl Scaling";
const PERCENT = "DeformPercent";
const WEIGHT = "Weight";

const SAMPLES_PER_SECOND: float64 = 30.0;
// Keys as close as an exporter that sampled the curve itself writes them need no more between them.
const DENSE_ENOUGH: float64 = 0.0512;
const MOST_SAMPLES: int32 = 1024;
// A held value jumps within this long, since a glTF track is joined by lines.
const JUMP: float64 = 0.001;
const MOST_KEYS: int64 = 16000000;

// What one layer has for one property of one object.
interface LayerValue {
	object: int32;
	property: string;
	x: FbxCurve | null;
	y: FbxCurve | null;
	z: FbxCurve | null;
	// The part no curve moves, null for the object's own.
	fixedX: float64 | null;
	fixedY: float64 | null;
	fixedZ: float64 | null;
}

interface FbxLayer {
	weight: float64;
	weightCurve: FbxCurve | null;
	// Neither replaces what is below it.
	adds: boolean;
	blends: boolean;
	composesTurns: boolean;
	composesScales: boolean;
	values: Map<int32, LayerValue[]>;
}

export interface FbxStack {
	name: string;
	// In seconds; `stop` is at most `start` when the file gives no span.
	start: float64;
	stop: float64;
	layers: FbxLayer[];
}

function isRead(kind: string, property: string): boolean {
	if (kind == "Model") {
		return property == TRANSLATION || property == ROTATION || property == SCALING;
	}
	return (
		(kind == "Deformer" && property == PERCENT) ||
		(kind == "AnimationLayer" && property == WEIGHT)
	);
}

function fixedPart(node: FbxObject, axis: string): float64 | null {
	const written = writtenProperty(node, `d|${axis}`) ?? writtenProperty(node, axis);
	return written === null || !Number.isFinite(written.values[4].real)
		? null
		: written.values[4].real;
}

function readCurves(
	bytes: Readonly<Span<uint8>>,
	scene: FbxScene,
	node: FbxObject,
	into: LayerValue,
	known: Map<int32, FbxCurve>,
	document: ModelDocument,
): Result<void, string> {
	for (const link of node.sources) {
		const object = scene.objects[link.object];
		if (object.kind != "AnimationCurve") { continue; }
		let curve = known.get(link.object);
		if (curve === null) {
			const read = curveOf(
				bytes,
				object.node,
				scene.version,
				scene.ascii,
				scene.ticksPerSecond,
			);
			if (!read.ok) { return Result.err(read.error); }
			curve = read.value;
			known.set(link.object, read.value);
			if (runsOn(object.node)) {
				document.leaveOut("what a curve does past its first and last key, which hold");
			}
		}
		if (curve.keys.length == 0) { continue; }
		if (link.property.endsWith("|Y") || link.property == "Y") { into.y = curve; }
		else if (link.property.endsWith("|Z") || link.property == "Z") { into.z = curve; }
		else { into.x = curve; }
	}
	return Result.ok(null);
}

function readLayer(
	bytes: Readonly<Span<uint8>>,
	scene: FbxScene,
	index: int32,
	known: Map<int32, FbxCurve>,
	document: ModelDocument,
): Result<FbxLayer, string> {
	const object = scene.objects[index];
	const mode = wholeProperty(scene, object, "BlendMode", 0);
	const layer: FbxLayer = {
		weight: shareOf(realProperty(scene, object, WEIGHT, 100.0)),
		weightCurve: null,
		adds: mode == 0,
		blends: mode == 2,
		composesTurns: wholeProperty(scene, object, "RotationAccumulationMode", 0) == 0,
		composesScales: wholeProperty(scene, object, "ScaleAccumulationMode", 0) == 0,
		values: new Map<int32, LayerValue[]>(),
	};
	for (const link of object.sources) {
		const node = scene.objects[link.object];
		if (node.kind != "AnimationCurveNode") { continue; }
		for (const target of node.owners) {
			const moved = scene.objects[target.object];
			if (target.property == "") { continue; }
			if (!isRead(moved.kind, target.property)) {
				if (node.sources.length > 0) {
					document.leaveOut(`the animation of ${target.property}`);
				}
				continue;
			}
			const value: LayerValue = {
				object: target.object,
				property: target.property,
				x: null,
				y: null,
				z: null,
				fixedX: fixedPart(node, "X"),
				fixedY: fixedPart(node, "Y"), fixedZ: fixedPart(node, "Z"),
			};
			const _curves = try readCurves(bytes, scene, node, value, known, document);
			if (moved.kind == "AnimationLayer") {
				if (target.object == index) { layer.weightCurve = value.x; }
				continue;
			}
			const values = layer.values.get(target.object);
			if (values === null) {
				layer.values.set(target.object, [value]);
			} else {
				values.push(value);
			}
		}
	}
	return Result.ok(layer);
}

// ufbx.c:22239: as much as all of it is all of it.
function shareOf(percent: float64): float64 {
	return percent > 99.999 ? 1.0 : Math.max(percent / 100.0, 0.0);
}

export function readStacks(
	bytes: Readonly<Span<uint8>>,
	scene: FbxScene,
	document: ModelDocument,
): Result<FbxStack[], string> {
	const stacks: FbxStack[] = [];
	const known = new Map<int32, FbxCurve>();
	for (const object of scene.objects) {
		if (object.kind != "AnimationStack") { continue; }
		const stack: FbxStack = {
			name: object.name,
			layers: [],
			start: secondsOf(scene, object, "LocalStart"),
			stop: secondsOf(scene, object, "LocalStop"),
		};
		if (stack.stop <= stack.start) {
			stack.start = secondsOf(scene, object, "ReferenceStart");
			stack.stop = secondsOf(scene, object, "ReferenceStop");
		}
		for (const link of object.sources) {
			if (scene.objects[link.object].kind != "AnimationLayer") { continue; }
			stack.layers.push(try readLayer(bytes, scene, link.object, known, document));
		}
		if (stack.stop <= stack.start) { spanKeys(stack); }
		stacks.push(stack);
	}
	return Result.ok(stacks);
}

function secondsOf(scene: FbxScene, object: FbxObject, name: string): float64 {
	return (wholeProperty(scene, object, name, 0) as float64) / scene.ticksPerSecond;
}

function curvesOf(value: LayerValue): FbxCurve[] {
	const curves: FbxCurve[] = [];
	for (const curve of [value.x, value.y, value.z]) {
		if (curve !== null) { curves.push(curve); }
	}
	return curves;
}

// The span of a stack that gives none: from 0, or from a key before it, to its last key.
function spanKeys(stack: FbxStack): void {
	stack.start = 0.0;
	stack.stop = 0.0;
	for (const layer of stack.layers) {
		for (const values of layer.values.values()) {
			for (const value of values) {
				for (const curve of curvesOf(value)) {
					stack.start = Math.min(stack.start, curve.keys[0].time);
					stack.stop = Math.max(stack.stop, curve.keys[curve.keys.length - 1].time);
				}
			}
		}
	}
}

// Every object whose scale a stack moves.
export function scaledObjects(stacks: readonly FbxStack[]): Map<int32, boolean> {
	const moved = new Map<int32, boolean>();
	for (const stack of stacks) {
		for (const layer of stack.layers) {
			for (const values of layer.values.values()) {
				for (const value of values) {
					if (value.property == SCALING) { moved.set(value.object, true); }
				}
			}
		}
	}
	return moved;
}

function layerValue(layer: FbxLayer, object: int32, property: string): LayerValue | null {
	for (const value of layer.values.get(object) ?? []) {
		if (value.property == property) { return value; }
	}
	return null;
}

function partAt(
	curve: FbxCurve | null,
	fixed: float64 | null,
	missing: float64,
	time: float64,
): float64 {
	return curve === null ? fixed ?? missing : valueOfCurve(curve, time, missing);
}

function powered(value: float64, by: float64): float64 {
	if (by <= 0.0) { return 1.0; }
	if (by >= 1.0) { return value; }
	return value < 0.0 ? -Math.pow(-value, by) : Math.pow(value, by);
}

function poweredAll(v: Real3, by: float64): Real3 {
	return real3(powered(v.x, by), powered(v.y, by), powered(v.z, by));
}

function multiplied(a: Real3, b: Real3): Real3 { return real3(a.x * b.x, a.y * b.y, a.z * b.z); }

function combined(
	layer: FbxLayer,
	weight: float64,
	property: string,
	below: Real3,
	value: Real3,
	order: TurnOrder,
): Real3 {
	if (!layer.adds && !layer.blends) { return value; }
	const kept = layer.adds ? 1.0 : 1.0 - weight;
	if (property == SCALING && layer.composesScales) {
		return multiplied(layer.adds ? below : poweredAll(below, kept), poweredAll(value, weight));
	}
	if (property == ROTATION && layer.composesTurns) {
		const under = turnIn(below, order);
		const over = turnIn(value, order);
		const turn: Real4 = layer.adds
			? turned(under, blendedTurn(NO_TURN, over, weight))
			: blendedTurn(under, over, weight);
		return eulerDegrees(turn, order.first, order.second, order.third);
	}
	return plus(scaled(below, kept), scaled(value, weight));
}

// The property's value at `time`, `rest` where no layer moves it.
function valueIn(
	stack: FbxStack,
	object: int32,
	property: string,
	rest: Real3,
	order: TurnOrder,
	time: float64,
): Real3 {
	let result = rest;
	for (let i = 0; i < (stack.layers.length as int32); i++) {
		const layer = stack.layers[i];
		const value = layerValue(layer, object, property);
		if (value === null) { continue; }
		const at = real3(
			partAt(value.x, value.fixedX, rest.x, time),
			partAt(value.y, value.fixedY, rest.y, time),
			partAt(value.z, value.fixedZ, rest.z, time),
		);
		if (i == 0) { result = at; continue; }
		const weight =
			layer.weightCurve === null
				? layer.weight
				: shareOf(valueOfCurve(layer.weightCurve, time, 100.0));
		result = combined(layer, weight, property, result, at, order);
	}
	return result;
}

function motionIn(stack: FbxStack, model: FbxModel, time: float64): Motion {
	return {
		translation: valueIn(
			stack,
			model.object,
			TRANSLATION,
			model.rest.translation,
			model.pivots.order,
			time,
		),
		degrees: valueIn(
			stack,
			model.object,
			ROTATION,
			model.rest.degrees,
			model.pivots.order,
			time,
		),
		scale: valueIn(stack, model.object, SCALING, model.rest.scale, model.pivots.order, time),
	};
}

// Between two keys, what a glTF line would not say.
function addBetween(ref times: Vec<float64>, from: float64, to: float64): void {
	const run = to - from;
	if (run <= DENSE_ENOUGH) { return; }
	const steps = Math.min(Math.ceil(run * SAMPLES_PER_SECOND), MOST_SAMPLES as float64) as int32;
	for (let i = 1; i < steps; i++) {
		times.push(from + run * ((i as float64) / (steps as float64)));
	}
}

function addTimes(
	ref times: Vec<float64>,
	curve: FbxCurve,
	bends: boolean,
	start: float64,
	stop: float64,
): void {
	for (let i = 0; i < (curve.keys.length as int32); i++) {
		const key = curve.keys[i];
		times.push(key.time);
		if (i + 1 >= (curve.keys.length as int32)) { break; }
		// Past what a clip may hold, which takeKeys refuses, there is no use in more.
		if ((times.length as int64) > MOST_KEYS) { break; }
		const next = curve.keys[i + 1].time;
		if (next < start || key.time > stop) { continue; }
		const jump = Math.min(JUMP, (next - key.time) * 0.5);
		if (key.join == FbxJoin.Held) {
			times.push(next - jump);
		} else if (key.join == FbxJoin.HeldNext) {
			times.push(key.time + jump);
		} else if (bends || key.join == FbxJoin.Cubic) {
			addBetween(times, Math.max(key.time, start), Math.min(next, stop));
		}
	}
}

// The times one track needs, and whether anything moves it.
struct TrackTimes {
	times: Vec<float64>;
	moved: boolean;
}

function addProperty(
	ref track: TrackTimes,
	stack: FbxStack,
	object: int32,
	property: string,
	bends: boolean,
): void {
	let layered: boolean = false;
	for (const layer of stack.layers) {
		const value = layerValue(layer, object, property);
		if (value === null) { continue; }
		for (const curve of curvesOf(value)) {
			track.moved = true;
			addTimes(track.times, curve, bends || layered, stack.start, stack.stop);
		}
		if (layered && layer.weightCurve !== null) {
			addTimes(track.times, layer.weightCurve, true, stack.start, stack.stop);
		}
		layered = true;
	}
}

// In order within the clip, from its start, as float32 tells them apart; the clip's ends are among
// them.
function clipTimes(ref track: TrackTimes, stack: FbxStack): Vec<float64> {
	const inside: float64[] = [stack.start, stack.stop];
	for (const time of track.times) {
		if (time > stack.start && time < stack.stop) { inside.push(time); }
	}
	inside.sort((a: float64, b: float64): float64 => a - b);
	let kept: Vec<float64> = [];
	let last: float32 = -1.0;
	for (const time of inside) {
		const from = (time - stack.start) as float32;
		if (from <= last) { continue; }
		last = from;
		kept.push(time);
	}
	return kept;
}

// A glTF track being written, `width` numbers a key.
class Track {
	private times: Vec<float32> = [];
	private values: Vec<float32> = [];
	private width: int32;

	constructor(width: int32) { this.width = width; }

	key(time: float64, parts: Readonly<Span<float64>>): void {
		// The one before is on a level line, which its neighbours draw without it.
		if (this.isLevel(parts)) {
			this.times[this.times.length - 1] = time as float32;
			return;
		}
		this.times.push(time as float32);
		for (const part of parts) { this.values.push(part as float32); }
	}

	private isLevel(parts: Readonly<Span<float64>>): boolean {
		const count = this.times.length as int32;
		if (count < 2) { return false; }
		for (let i = 0; i < this.width; i++) {
			const at = (count - 1) * this.width + i;
			if (
				this.values[at] != (parts[i] as float32) ||
				this.values[at - this.width] != this.values[at]
			) {
				return false;
			}
		}
		return true;
	}

	write(document: ModelDocument, clip: int32, node: int32, path: string): void {
		document.track(clip, node, path, this.times, this.values);
	}
}

interface Baking {
	document: ModelDocument;
	stack: FbxStack;
	models: readonly FbxModel[];
	clip: int32;
	keys: int64;
}

function takeKeys(baking: Baking, count: int64): boolean {
	baking.keys += count;
	if (baking.keys > MOST_KEYS) {
		baking.document.fail(`its animation takes more than ${MOST_KEYS} keys`);
	}
	return baking.keys <= MOST_KEYS;
}

function posesAt(baking: Baking, model: FbxModel, time: float64): Pose {
	return poseAt(baking.models, model, (of: FbxModel): Motion => motionIn(baking.stack, of, time));
}

// The scales `index` takes from the models above it move with theirs.
function addScales(ref track: TrackTimes, baking: Baking, index: int32, bends: boolean): void {
	let at = index;
	while (at >= 0) {
		addProperty(track, baking.stack, baking.models[at].object, SCALING, bends);
		at = baking.models[at].scaleFrom;
	}
}

function bakeModel(baking: Baking, model: FbxModel): void {
	const stack = baking.stack;
	const pivoted = movesByPivots(model.pivots);
	const free = model.parent >= 0 && model.takesNoScale;
	let moves: TrackTimes = { times: [], moved: false };
	addProperty(moves, stack, model.object, TRANSLATION, pivoted || free);
	if (pivoted) {
		addProperty(moves, stack, model.object, ROTATION, true);
		addProperty(moves, stack, model.object, SCALING, true);
	}
	if (free) { addScales(moves, baking, model.parent, true); }
	if (moves.moved) {
		const times = clipTimes(moves, stack);
		if (!takeKeys(baking, times.length as int64)) { return; }
		const track = new Track(3);
		for (const time of times) {
			const at = posesAt(baking, model, time).position;
			track.key(time - stack.start, [at.x, at.y, at.z]);
		}
		track.write(baking.document, baking.clip, model.inner, "translation");
	}

	let turns: TrackTimes = { times: [], moved: false };
	addProperty(turns, stack, model.object, ROTATION, true);
	if (turns.moved) {
		const times = clipTimes(turns, stack);
		if (!takeKeys(baking, times.length as int64)) { return; }
		const track = new Track(4);
		let last = NO_TURN;
		for (const time of times) {
			let at = posesAt(baking, model, time).turn;
			// The same turn on the near side of the one before.
			if (at.x * last.x + at.y * last.y + at.z * last.z + at.w * last.w < 0.0) {
				at = { x: -at.x, y: -at.y, z: -at.z, w: -at.w };
			}
			last = at;
			track.key(time - stack.start, [at.x, at.y, at.z, at.w]);
		}
		track.write(baking.document, baking.clip, model.inner, "rotation");
	}

	let scales: TrackTimes = { times: [], moved: false };
	addProperty(scales, stack, model.object, SCALING, model.scaleFrom >= 0);
	if (model.scaleFrom >= 0) { addScales(scales, baking, model.scaleFrom, true); }
	if (scales.moved) {
		const times = clipTimes(scales, stack);
		if (!takeKeys(baking, times.length as int64)) { return; }
		const track = new Track(3);
		for (const time of times) {
			const at = posesAt(baking, model, time).scale;
			track.key(time - stack.start, [at.x, at.y, at.z]);
		}
		track.write(baking.document, baking.clip, model.outer, "scale");
	}
}

function bakeMorph(baking: Baking, morph: MorphNode): void {
	const stack = baking.stack;
	let moves: TrackTimes = { times: [], moved: false };
	for (const channel of morph.channels) {
		addProperty(moves, stack, channel.object, PERCENT, channel.full.length > 1);
	}
	if (!moves.moved) { return; }
	const times = clipTimes(moves, stack);
	if (!takeKeys(baking, (times.length as int64) * morph.shapeCount)) { return; }
	const track = new Track(morph.shapeCount);
	const order: TurnOrder = { first: 0, second: 1, third: 2 };
	let weights: Vec<float64> = new Array(morph.shapeCount);
	for (const time of times) {
		for (const channel of morph.channels) {
			mixShapes(
				channel,
				valueIn(
					stack,
					channel.object,
					PERCENT,
					real3(channel.percent, 0.0, 0.0),
					order,
					time,
				).x,
				weights,
			);
		}
		track.key(time - stack.start, weights);
	}
	track.write(baking.document, baking.clip, morph.node, "weights");
}

// A clip for each stack that moves something.
export function addClips(
	document: ModelDocument,
	stacks: readonly FbxStack[],
	models: readonly FbxModel[],
	morphs: readonly MorphNode[],
): void {
	let keys: int64 = 0;
	for (const stack of stacks) {
		if (stack.stop <= stack.start) { continue; }
		const baking: Baking = {
			document: document,
			stack: stack,
			models: models,
			clip: document.clip(stack.name),
			keys: keys,
		};
		for (const model of models) { bakeModel(baking, model); }
		for (const morph of morphs) { bakeMorph(baking, morph); }
		keys = baking.keys;
	}
}
