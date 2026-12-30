// A clip's KHR_animation_pointer tracks over a loaded document: the twin of gltfPose.ms GltfPose and
// gltfScene.ms GltfMorphPose for materials, lights and visibility. Two loads of one document share no
// material, and two node trees of one load share theirs, as three.js's clones do.

import { Vec4, vec4 } from "../math/math3d";
import { DrawContext, writeUniforms } from "./draw";
import { GltfData } from "./gltf";
import { GltfWeightCurve, sampleWeightsInto } from "./gltfCurve";
import { GltfLight } from "./gltfLight";
import { writeGltfLight } from "./gltfLightNode";
import type { GltfPhysical } from "./gltfPhysical";
import {
	MAP_ROLES, PhysicalField, readField, readTransformPart, setField, setTransformPart,
} from "./gltfPhysical";
import { GltfLightField, GltfPointer, GltfPointerKind, GltfPointerTrack, componentsOf } from "./gltfPointer";
import { GltfAssets, GltfLightNode, GltfNodeBinding, physicalDrawingOf } from "./gltfScene.ms";
import { PHYSICAL_PARAMS_LENGTH } from "./physicalParams";
import { NodeId3D, Scene3D, isLive, setVisible } from "./scene";

export enum GltfPointerPoseError {
	// A track names a material, light or node the document, the assets or the nodes do not have.
	Target,
	DuplicateTrack,
	Curve,
	PhysicalOff,
	Weight,
}

// One property the clips move, whatever number of them name it.
export struct GltfPointerTarget {
	pointer: GltfPointer;
	// The document's value: what the property returns to when no clip holds it.
	rest: float32[4];
	// The clips mixed since the last applyPointers, and the sum of their weights.
	values: float32[4];
	weight: float64;
}

struct BoundPointerTrack { target: int32; curve: Readonly<GltfWeightCurve>; }

export interface GltfPointerPose {
	readonly scene: Scene3D;
	readonly assets: GltfAssets;
	targets: Vec<GltfPointerTarget>;
	clips: Vec<Vec<BoundPointerTrack>>;
	nodes: Vec<NodeId3D>;
	lightNodes: Vec<GltfLightNode>;
	// What the targets write into, by the document's material and light: null for one no clip moves.
	materials: Vec<GltfPhysical | null>;
	lights: Vec<GltfLight | null>;
}

function lightOf(data: Readonly<GltfData>, light: int32): GltfLight | null {
	for (const node of data.nodes) {
		const own = node.light;
		if (own !== null && own.index == light) { return own; }
	}
	return null;
}

function targetsOf(
	ref pose: GltfPointerPose, data: GltfData, pointer: Readonly<GltfPointer>,
): Result<void, GltfPointerPoseError> {
	const at: int32 = pointer.index;
	if (at < 0) { return Result.err(GltfPointerPoseError.Target); }
	match (pointer.kind) {
		GltfPointerKind.Material | GltfPointerKind.Map => {
			if (at >= pose.materials.length) { return Result.err(GltfPointerPoseError.Target); }
			if (pointer.kind == GltfPointerKind.Map && (pointer.field < 0 || pointer.field >= MAP_ROLES)) {
				return Result.err(GltfPointerPoseError.Target);
			}
			if (pose.materials[at] === null) { pose.materials[at] = data.materials[at].physical; }
			if (pose.materials[at] === null) { return Result.err(GltfPointerPoseError.Target); }
		},
		GltfPointerKind.Light => {
			while (pose.lights.length <= at) { pose.lights.push(null); }
			if (pose.lights[at] === null) { pose.lights[at] = lightOf(data, at); }
		},
		GltfPointerKind.NodeVisible => {
			if (at >= pose.nodes.length) { return Result.err(GltfPointerPoseError.Target); }
		},
	};
	return Result.ok(null);
}

function readLight(light: Readonly<GltfLight>, field: GltfLightField): Vec4 {
	return match (field) {
		GltfLightField.Color => vec4(light.color.x, light.color.y, light.color.z, 0.0),
		GltfLightField.Intensity => vec4(light.intensity, 0.0, 0.0, 0.0),
		GltfLightField.Range => vec4(light.range > 0.0 ? light.range : (Infinity as float32), 0.0, 0.0, 0.0),
		GltfLightField.InnerCone => vec4(light.innerCone, 0.0, 0.0, 0.0),
		GltfLightField.OuterCone => vec4(light.outerCone, 0.0, 0.0, 0.0),
	};
}

function restOf(data: Readonly<GltfData>, pointer: Readonly<GltfPointer>): Vec4 {
	const none: Vec4 = vec4(0.0, 0.0, 0.0, 0.0);
	match (pointer.kind) {
		GltfPointerKind.Material | GltfPointerKind.Map => {
			const physical = data.materials[pointer.index].physical;
			if (physical === null) { return none; }
			return pointer.kind == GltfPointerKind.Material
				? readField(physical, pointer.field as PhysicalField)
				: readTransformPart(physical, pointer.field, pointer.part);
		},
		GltfPointerKind.Light => {
			const light = lightOf(data, pointer.index);
			return light === null ? none : readLight(light, pointer.field as GltfLightField);
		},
		GltfPointerKind.NodeVisible => {
			return vec4(data.nodes[pointer.index].hidden ? 0.0 : 1.0, 0.0, 0.0, 0.0);
		},
	};
}

// `assets` and `mapped` are what addGltfAssets and addGltfBoundNodes made of `data`; `tracks` a clip's
// pointerTracks, clip 0 of the pose. A light no node of the document has moves nothing.
export function bindPointerPose(
	this typeof GltfPointerPose,
	scene: Scene3D,
	data: GltfData,
	assets: GltfAssets,
	mapped: GltfNodeBinding,
	tracks: Readonly<Span<GltfPointerTrack>>,
): Result<GltfPointerPose, GltfPointerPoseError> {
	if (assets.closed || mapped.nodes.length != data.nodes.length) {
		return Result.err(GltfPointerPoseError.Target);
	}
	let pose: GltfPointerPose = {
		scene: scene, assets: assets, targets: [], clips: [], nodes: mapped.nodes, lightNodes: mapped.lights,
		materials: [], lights: [],
	};
	for (let i = 0; i < data.materials.length; i++) { pose.materials.push(null); }
	const _first = try pose.addPointerClip(data, tracks);
	return Result.ok(pose);
}

// Another clip of the document over the same nodes and assets: its number for mixPointers.
export function addPointerClip(
	this pose: GltfPointerPose, data: GltfData, tracks: Readonly<Span<GltfPointerTrack>>,
): Result<int32, GltfPointerPoseError> {
	let bound: Vec<BoundPointerTrack> = [];
	for (let i = 0; i < tracks.length; i++) {
		const pointer: GltfPointer = tracks[i].pointer;
		if (tracks[i].curve.targetCount != pointer.componentsOf()) {
			return Result.err(GltfPointerPoseError.Curve);
		}
		let target: int32 = pose.targets.findIndex((known) => known.pointer == pointer) as int32;
		if (bound.some((earlier) => earlier.target == target)) {
			return Result.err(GltfPointerPoseError.DuplicateTrack);
		}
		if (target < 0) {
			const _known = try targetsOf(pose, data, pointer);
			const rest: Vec4 = restOf(data, pointer);
			target = pose.targets.length as int32;
			pose.targets.push({
				pointer: pointer, rest: [rest.x, rest.y, rest.z, rest.w], values: [0.0, 0.0, 0.0, 0.0], weight: 0.0,
			});
		}
		bound.push({ target: target, curve: tracks[i].curve });
	}
	const shades: boolean = pose.materials.some((material) => material !== null);
	if (shades && physicalDrawingOf() === null) { return Result.err(GltfPointerPoseError.PhysicalOff); }
	pose.clips.push(move bound);
	return Result.ok((pose.clips.length as int32) - 1);
}

function moveLight(ref light: GltfLight, field: GltfLightField, values: Readonly<Span<float32>>): void {
	match (field) {
		GltfLightField.Color => { light.color = { x: values[0], y: values[1], z: values[2] }; },
		GltfLightField.Intensity => { light.intensity = values[0]; },
		GltfLightField.Range => { light.range = Number.isFinite(values[0]) ? values[0] : 0.0; },
		GltfLightField.InnerCone => { light.innerCone = values[0]; },
		GltfLightField.OuterCone => { light.outerCone = values[0]; },
	};
}

// three.js 61de141 src/animation/PropertyMixer.js accumulate and _select: each clip takes its share of
// the weight so far, and visibility, which has no half way, goes to a share of half or more.
function mixInto(ref target: GltfPointerTarget, values: Readonly<Span<float32>>, weight: float64): void {
	target.weight += weight;
	const share: float64 = weight / target.weight;
	if (target.pointer.kind == GltfPointerKind.NodeVisible) {
		if (share >= 0.5) { target.values[0] = values[0]; }
		return;
	}
	for (let i = 0; i < values.length; i++) {
		target.values[i] = share == 1.0
			? values[i]
			: (target.values[i] * (1.0 - share) + values[i] * share) as float32;
	}
}

// Adds `clip` at `seconds` to what the next applyPointers writes. A refusal drops the clips mixed before it.
export function mixPointers(
	this pose: GltfPointerPose, clip: int32, seconds: float64, weight: float64,
): Result<void, GltfPointerPoseError> {
	const mixed = pose.mixClip(clip, seconds, weight);
	if (!mixed.ok) {
		for (let i = 0; i < pose.targets.length; i++) { pose.targets[i].weight = 0.0; }
	}
	return mixed;
}

function mixClip(
	this pose: GltfPointerPose, clip: int32, seconds: float64, weight: float64,
): Result<void, GltfPointerPoseError> {
	if (clip < 0 || clip >= pose.clips.length) { return Result.err(GltfPointerPoseError.Target); }
	if (!Number.isFinite(weight) || weight < 0.0) { return Result.err(GltfPointerPoseError.Weight); }
	if (weight == 0.0) { return Result.ok(null); }
	let values: float32[4] = [0.0, 0.0, 0.0, 0.0];
	for (const track of pose.clips[clip]) {
		const width: int32 = track.curve.targetCount;
		if (!track.curve.sampleWeightsInto(seconds, values[0..width]).ok) {
			return Result.err(GltfPointerPoseError.Curve);
		}
		mixInto(pose.targets[track.target], values[0..width], weight);
	}
	return Result.ok(null);
}

// Outside a pass, before the frame's collect: writes every target and starts the next mix. Weights under
// a sum of 1 leave the rest value what is missing, so a target no clip was mixed into returns to it.
export function applyPointers(this pose: GltfPointerPose): Result<int32, GltfPointerPoseError> {
	if (pose.assets.closed) { return Result.err(GltfPointerPoseError.Target); }
	for (let i = 0; i < pose.targets.length; i++) {
		const pointer: GltfPointer = pose.targets[i].pointer;
		if (pose.targets[i].weight < 1.0) {
			const rest: float32[4] = pose.targets[i].rest;
			mixInto(pose.targets[i], rest[0..pointer.componentsOf()], 1.0 - pose.targets[i].weight);
		}
		pose.targets[i].weight = 0.0;
		pose.writeTarget(pointer, pose.targets[i].values);
	}
	for (const lit of pose.lightNodes) {
		const light = lit.light < pose.lights.length ? pose.lights[lit.light] : null;
		if (light !== null && isLive(pose.scene, lit.node)) { writeGltfLight(pose.scene, lit.node, light); }
	}
	pose.writeMaterials();
	return Result.ok(pose.targets.length as int32);
}

// Clip 0 alone: how many properties it wrote.
export function samplePointerPose(this pose: GltfPointerPose, seconds: float64): Result<int32, GltfPointerPoseError> {
	const _mixed = try pose.mixPointers(0, seconds, 1.0);
	return pose.applyPointers();
}

function writeTarget(this pose: GltfPointerPose, pointer: GltfPointer, values: float32[4]): void {
	match (pointer.kind) {
		GltfPointerKind.Material | GltfPointerKind.Map => {
			let physical = pose.materials[pointer.index];
			if (physical === null) { return; }
			if (pointer.kind == GltfPointerKind.Material) {
				setField(physical, pointer.field as PhysicalField, values);
			} else {
				setTransformPart(physical, pointer.field, pointer.part, values);
			}
			pose.materials[pointer.index] = physical;
		},
		GltfPointerKind.Light => {
			let light = pose.lights[pointer.index];
			if (light === null) { return; }
			moveLight(light, pointer.field as GltfLightField, values);
			pose.lights[pointer.index] = light;
		},
		GltfPointerKind.NodeVisible => {
			const node: NodeId3D = pose.nodes[pointer.index];
			if (isLive(pose.scene, node)) { setVisible(pose.scene, node, values[0] > 0.5); }
		},
	};
}

function writeMaterials(this pose: GltfPointerPose): void {
	const drawing = physicalDrawingOf();
	const context: DrawContext = pose.assets.context;
	if (drawing === null || !pose.materials.some((material) => material !== null)) { return; }
	let values: Vec<float32> = new Array(PHYSICAL_PARAMS_LENGTH);
	for (const shaded of pose.assets.physical) {
		if (shaded.material < 0) { continue; }
		const physical = pose.materials[shaded.material];
		if (physical === null) { continue; }
		drawing.write(physical, shaded.flags, values);
		if (!writeUniforms(context, shaded.block, values).ok) { unreachable; }
	}
}
