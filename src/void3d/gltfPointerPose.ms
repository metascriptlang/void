// A clip's KHR_animation_pointer tracks over a loaded document: the twin of gltfPose.ms GltfPose and
// gltfScene.ms GltfMorphPose for materials, lights and visibility. Two loads of one document share no
// material, and two node trees of one load share theirs, as three.js's clones do.

import { DrawContext, writeUniforms } from "./draw";
import { GltfData } from "./gltf";
import { GltfWeightCurve, sampleWeightsInto } from "./gltfCurve";
import { GltfLight } from "./gltfLight";
import { writeGltfLight } from "./gltfLightNode";
import type { GltfPhysical } from "./gltfPhysical";
import { MAP_ROLES, PhysicalField, setField, setTransformPart } from "./gltfPhysical";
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
}

export interface GltfPointerPose {
	readonly scene: Scene3D;
	readonly assets: GltfAssets;
	tracks: Vec<GltfPointerTrack>;
	nodes: Vec<NodeId3D>;
	lightNodes: Vec<GltfLightNode>;
	// What the tracks write into, by the document's material and light: null for one no track moves.
	materials: Vec<GltfPhysical | null>;
	lights: Vec<GltfLight | null>;
	moved: Vec<boolean>;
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

// `assets` and `mapped` are what addGltfAssets and addGltfBoundNodes made of `data`; `tracks` a clip's
// pointerTracks. A light no node of the document has moves nothing.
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
		scene: scene, assets: assets, tracks: [], nodes: mapped.nodes, lightNodes: mapped.lights,
		materials: [], lights: [], moved: [],
	};
	for (let i = 0; i < data.materials.length; i++) { pose.materials.push(null); pose.moved.push(false); }
	for (let i = 0; i < tracks.length; i++) {
		for (let earlier = 0; earlier < i; earlier++) {
			if (tracks[earlier].pointer == tracks[i].pointer) {
				return Result.err(GltfPointerPoseError.DuplicateTrack);
			}
		}
		if (tracks[i].curve.targetCount != tracks[i].pointer.componentsOf()) {
			return Result.err(GltfPointerPoseError.Curve);
		}
		const _known = try targetsOf(pose, data, tracks[i].pointer);
		pose.tracks.push(tracks[i]);
	}
	const shades: boolean = pose.materials.some((material) => material !== null);
	if (shades && physicalDrawingOf() === null) { return Result.err(GltfPointerPoseError.PhysicalOff); }
	return Result.ok(pose);
}

function moveLight(ref light: GltfLight, field: GltfLightField, values: Readonly<Span<float32>>): void {
	match (field) {
		GltfLightField.Color => { light.color = { x: values[0], y: values[1], z: values[2] }; },
		GltfLightField.Intensity => { light.intensity = values[0]; },
		GltfLightField.Range => { light.range = values[0]; },
		GltfLightField.InnerCone => { light.innerCone = values[0]; },
		GltfLightField.OuterCone => { light.outerCone = values[0]; },
	};
}

// Outside a pass, before the frame's collect: how many tracks it applied.
export function samplePointerPose(this pose: GltfPointerPose, seconds: float64): Result<int32, GltfPointerPoseError> {
	if (pose.assets.closed) { return Result.err(GltfPointerPoseError.Target); }
	for (let i = 0; i < pose.moved.length; i++) { pose.moved[i] = false; }
	let values: float32[4] = [0.0, 0.0, 0.0, 0.0];
	for (const track of pose.tracks) {
		const pointer: GltfPointer = track.pointer;
		const curve: Readonly<GltfWeightCurve> = track.curve;
		if (!curve.sampleWeightsInto(seconds, values[0..curve.targetCount]).ok) {
			return Result.err(GltfPointerPoseError.Curve);
		}
		match (pointer.kind) {
			GltfPointerKind.Material | GltfPointerKind.Map => {
				let physical = pose.materials[pointer.index];
				if (physical === null) { continue; }
				if (pointer.kind == GltfPointerKind.Material) {
					setField(physical, pointer.field as PhysicalField, values);
				} else {
					setTransformPart(physical, pointer.field, pointer.part, values);
				}
				pose.materials[pointer.index] = physical;
				pose.moved[pointer.index] = true;
			},
			GltfPointerKind.Light => {
				let light = pose.lights[pointer.index];
				if (light === null) { continue; }
				moveLight(light, pointer.field as GltfLightField, values);
				pose.lights[pointer.index] = light;
			},
			GltfPointerKind.NodeVisible => {
				const node: NodeId3D = pose.nodes[pointer.index];
				if (isLive(pose.scene, node)) { setVisible(pose.scene, node, values[0] > 0.5); }
			},
		};
	}
	for (const lit of pose.lightNodes) {
		const light = lit.light < pose.lights.length ? pose.lights[lit.light] : null;
		if (light !== null && isLive(pose.scene, lit.node)) { writeGltfLight(pose.scene, lit.node, light); }
	}
	pose.writeMaterials();
	return Result.ok(pose.tracks.length as int32);
}

function writeMaterials(this pose: GltfPointerPose): void {
	const drawing = physicalDrawingOf();
	const context: DrawContext = pose.assets.context;
	if (drawing === null || !pose.moved.includes(true)) { return; }
	let values: Vec<float32> = new Array(PHYSICAL_PARAMS_LENGTH);
	for (const shaded of pose.assets.physical) {
		if (shaded.material < 0 || !pose.moved[shaded.material]) { continue; }
		const physical = pose.materials[shaded.material];
		if (physical === null) { continue; }
		drawing.write(physical, shaded.flags, values);
		if (!writeUniforms(context, shaded.block, values).ok) { unreachable; }
	}
}
