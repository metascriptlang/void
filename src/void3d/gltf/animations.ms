import { asString, at } from "std/serialize/json/accessors";
import { JsonKind, JsonValue } from "std/serialize/json/types";
import {
	GltfError,
	arrayOf,
	countOf,
	fieldOf,
	hasField,
	intField,
	isNull,
	stringField,
} from "../gltfJson";
import { LIGHTS } from "../gltfLight";
import { PHYSICAL_CAUSE, PhysicalField } from "../gltfPhysical";
import { MovedMaterial } from "../gltfPhysicalRead";
import {
	GltfPointer,
	GltfPointerKind,
	GltfPointerTrack,
	componentsOf,
	nodePointerOf,
	pointerOf,
} from "../gltfPointer";
import { GltfAccessorBuffer, GltfAccessorView } from "../gltfAccessor";
import {
	GltfCurve,
	GltfCurvePath,
	GltfCurveMode,
	GltfWeightCurve,
	GltfWeightTrack,
	forValues,
	forWeightValues,
} from "../gltfCurve";
import { GltfMaterial, GltfAnimation } from "./data";
import { animationValues } from "./accessors";

function animationPath(value: string): Result<GltfCurvePath, GltfError> {
	return match (value) {
		"translation" => Result.ok(GltfCurvePath.Translation),
		"rotation" => Result.ok(GltfCurvePath.Rotation),
		"scale" => Result.ok(GltfCurvePath.Scale),
		_ => Result.err(GltfError.Unsupported),
	};
}

function animationMode(value: JsonValue): Result<GltfCurveMode, GltfError> {
	if (isNull(value)) { return Result.ok(GltfCurveMode.Linear); }
	if (value.kind != JsonKind.String) { return Result.err(GltfError.Unsupported); }
	return match (value.strVal) {
		"STEP" => Result.ok(GltfCurveMode.Step),
		"LINEAR" => Result.ok(GltfCurveMode.Linear),
		"CUBICSPLINE" => Result.ok(GltfCurveMode.CubicSpline),
		_ => Result.err(GltfError.Unsupported),
	};
}

function weightTrack(
	sampler: JsonValue, node: int32, targetCount: int32,
	accessors: JsonValue,
	ref buffers: Vec<GltfAccessorBuffer>, ref accessorViews: Vec<GltfAccessorView>,
	ref cause: string,
): Result<GltfWeightTrack, GltfError> {
	if (targetCount < 1) {
		cause = "a weights channel targets a node whose mesh has no morph targets";
		return Result.err(GltfError.BadReference);
	}
	const mode = try animationMode(fieldOf(sampler, "interpolation"));
	const times = try animationValues(accessors,
		intField(sampler, "input", -1), 1, buffers, accessorViews);
	const values = try animationValues(accessors,
		intField(sampler, "output", -1), 1, buffers, accessorViews, true, true);
	const curve = GltfWeightCurve.forWeightValues(mode, targetCount, times, values);
	if (!curve.ok) {
		cause = `weights output must hold ${targetCount} scalars per keyframe ` +
			`(three times that for CUBICSPLINE) at strictly increasing times: ` +
			`${curve.error.toString()}`;
		return Result.err(GltfError.CountMismatch);
	}
	return Result.ok({ sourceNode: node, curve: curve.value });
}

// Why the document cannot move what `pointer` names, "" when it can.
function pointerCause(
	root: JsonValue, named: string, pointer: GltfPointer | null, materials: Readonly<Span<GltfMaterial>>,
): string {
	if (pointer === null) { return `${named} names nothing that is animated here`; }
	return match (pointer.kind) {
		GltfPointerKind.Material | GltfPointerKind.Map =>
			pointer.index < materials.length && materials[pointer.index].physical !== null ? "" :
				`${named} moves a material: ${PHYSICAL_CAUSE}`,
		GltfPointerKind.Light =>
			pointer.index < countOf(fieldOf(fieldOf(fieldOf(root, "extensions"), LIGHTS), "lights")) ? "" :
				`${named} names no light of the document`,
		GltfPointerKind.NodeVisible =>
			pointer.index < countOf(arrayOf(root, "nodes")) ? "" : `${named} names no node of the document`,
	};
}

function pointerTrack(
	sampler: JsonValue, pointer: Readonly<GltfPointer>, accessors: JsonValue,
	ref buffers: Vec<GltfAccessorBuffer>, ref accessorViews: Vec<GltfAccessorView>,
): Result<GltfPointerTrack, GltfError> {
	const mode = try animationMode(fieldOf(sampler, "interpolation"));
	const visible: boolean = pointer.kind == GltfPointerKind.NodeVisible;
	if (visible && mode != GltfCurveMode.Step) { return Result.err(GltfError.Unsupported); }
	const components: int32 = pointer.componentsOf();
	const times = try animationValues(accessors, intField(sampler, "input", -1), 1, buffers, accessorViews);
	const values = try animationValues(accessors, intField(sampler, "output", -1), components,
		buffers, accessorViews, true, true, visible);
	const curve = GltfWeightCurve.forWeightValues(mode, components, times, values);
	if (!curve.ok) { return Result.err(GltfError.CountMismatch); }
	return Result.ok({ pointer: pointer, curve: curve.value });
}

export function loadAnimations(
	root: JsonValue, accessors: JsonValue, nodeCount: int32,
	nodeTargets: Readonly<Span<int32>>,
	materials: Readonly<Span<GltfMaterial>>,
	pointersRequired: boolean,
	ref buffers: Vec<GltfAccessorBuffer>, ref accessorViews: Vec<GltfAccessorView>,
	ref cause: string,
): Result<Vec<GltfAnimation>, GltfError> {
	let clips: Vec<GltfAnimation> = [];
	const animations = arrayOf(root, "animations");
	for (let index = 0; index < countOf(animations); index++) {
		const animation = animations.at(index);
		const channels = arrayOf(animation, "channels");
		const samplers = arrayOf(animation, "samplers");
		const name = fieldOf(animation, "name");
		if (countOf(channels) < 1 || countOf(samplers) < 1 ||
			(!isNull(name) && name.kind != JsonKind.String)) {
			return Result.err(GltfError.Unsupported);
		}
		let clip: GltfAnimation = {
			name: isNull(name) ? "" : name.asString(), tracks: [], weightTracks: [],
			pointerTracks: [], leftOut: [],
		};
		for (let channelIndex = 0; channelIndex < countOf(channels); channelIndex++) {
			const channel = channels.at(channelIndex);
			const target = fieldOf(channel, "target");
			const samplerIndex: int32 = intField(channel, "sampler", -1);
			if (samplerIndex < 0 || samplerIndex >= countOf(samplers)) {
				return Result.err(GltfError.BadReference);
			}
			let node: int32 = intField(target, "node", -1);
			let pathName: string = stringField(target, "path");
			if (pathName == "pointer") {
				const named: string = pointerNameOf(target);
				const own = nodePointerOf(named);
				if (own === null) {
					const pointer = pointerOf(named);
					const why: string = clip.pointerTracks.some((each: GltfPointerTrack): boolean => each.pointer == pointer)
						? `two channels of one animation move ${named}` : pointerCause(root, named, pointer, materials);
					if (pointer === null || why != "") {
						if (pointersRequired) { cause = why; return Result.err(GltfError.Unsupported); }
						clip.leftOut.push(named);
						continue;
					}
					clip.pointerTracks.push(try pointerTrack(
						samplers.at(samplerIndex), pointer, accessors, buffers, accessorViews,
					));
					continue;
				}
				node = own.node;
				pathName = own.path;
			} else if (!hasField(target, "node")) {
				continue;
			}
			if (node < 0 || node >= nodeCount) { return Result.err(GltfError.BadReference); }
			if (pathName == "weights") {
				for (const previous of clip.weightTracks) {
					if (previous.sourceNode == node) {
						cause = "two weights channels of one animation target the same node";
						return Result.err(GltfError.Unsupported);
					}
				}
				const track = try weightTrack(samplers.at(samplerIndex), node, nodeTargets[node],
					accessors, buffers, accessorViews, cause);
				clip.weightTracks.push(track);
				continue;
			}
			const path = try animationPath(pathName);
			if (hasField(arrayOf(root, "nodes").at(node), "matrix")) {
				return Result.err(GltfError.Unsupported);
			}
			for (const previous of clip.tracks) {
				if (previous.sourceNode == node && previous.curve.path == path) {
					return Result.err(GltfError.Unsupported);
				}
			}
			const sampler = samplers.at(samplerIndex);
			const mode = try animationMode(fieldOf(sampler, "interpolation"));
			const times = try animationValues(accessors,
				intField(sampler, "input", -1), 1, buffers, accessorViews);
			const values = try animationValues(accessors,
				intField(sampler, "output", -1), path == GltfCurvePath.Rotation ? 4 : 3,
				buffers, accessorViews, false, path == GltfCurvePath.Rotation);
			const curve = GltfCurve.forValues(path, mode, times, values);
			if (!curve.ok) { return Result.err(GltfError.Unsupported); }
			clip.tracks.push({ sourceNode: node, curve: curve.value });
		}
		clips.push(move clip);
	}
	return Result.ok(move clips);
}

export const POINTER = "KHR_animation_pointer";

function pointerNameOf(target: JsonValue): string {
	return stringField(fieldOf(fieldOf(target, "extensions"), POINTER), "pointer");
}

// By material, what the document's animations move of it.
export function movedMaterials(root: JsonValue, count: int32): Vec<MovedMaterial> {
	let moved: Vec<MovedMaterial> = [];
	for (let i = 0; i < count; i++) { moved.push({ moved: false, roles: [], transmission: false }); }
	const animations: JsonValue = arrayOf(root, "animations");
	for (let clip = 0; clip < countOf(animations); clip++) {
		const channels: JsonValue = arrayOf(animations.at(clip), "channels");
		for (let i = 0; i < countOf(channels); i++) {
			const pointer = pointerOf(pointerNameOf(fieldOf(channels.at(i), "target")));
			if (pointer === null || pointer.index >= count) { continue; }
			if (pointer.kind != GltfPointerKind.Material && pointer.kind != GltfPointerKind.Map) { continue; }
			moved[pointer.index].moved = true;
			if (pointer.kind == GltfPointerKind.Map) { moved[pointer.index].roles.push(pointer.field); }
			else if (pointer.field == (PhysicalField.Transmission as int32)) { moved[pointer.index].transmission = true; }
		}
	}
	return move moved;
}
