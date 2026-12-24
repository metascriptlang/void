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
import {
	GltfCurve,
	GltfCurvePath,
	GltfCurveMode,
	GltfWeightCurve,
	forValues,
	forWeightValues,
} from "../gltfCurve";
import { AccessorTable, AnimatedKind, animationValues } from "./accessors";
import { GltfAnimation, GltfData, GltfMaterial } from "./data";
import { GltfDiagnostic, gltfFailure } from "./diagnostic";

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

// The keys of an animation sampler, before a track says what they move.
struct SamplerKeys {
	mode: GltfCurveMode;
	times: Vec<float32>;
	values: Vec<float32>;
}

function samplerKeys(
	sampler: JsonValue, components: int32, kind: AnimatedKind, table: AccessorTable,
): Result<SamplerKeys, GltfError> {
	const mode = try animationMode(fieldOf(sampler, "interpolation"));
	let times = try table.animationValues(intField(sampler, "input", -1), 1);
	let values = try table.animationValues(intField(sampler, "output", -1), components, kind);
	return Result.ok({ mode: mode, times: move times, values: move values });
}

// Why the document cannot move what `pointer` names, "" when it can.
function pointerCause(
	root: JsonValue, named: string, pointer: GltfPointer | null,
	materials: Readonly<Span<GltfMaterial>>,
): string {
	if (pointer === null) { return `${named} names nothing that is animated here`; }
	return match (pointer.kind) {
		GltfPointerKind.Material | GltfPointerKind.Map =>
			pointer.index < materials.length && materials[pointer.index].physical !== null ? "" :
				`${named} moves a material: ${PHYSICAL_CAUSE}`,
		GltfPointerKind.Light =>
			pointer.index < countOf(fieldOf(fieldOf(fieldOf(root, "extensions"), LIGHTS), "lights"))
				? "" : `${named} names no light of the document`,
		GltfPointerKind.NodeVisible =>
			pointer.index < countOf(arrayOf(root, "nodes"))
				? "" : `${named} names no node of the document`,
	};
}

export function loadAnimations(
	data: Readonly<GltfData>, root: JsonValue, table: AccessorTable, pointersRequired: boolean,
	source: string,
): Result<Vec<GltfAnimation>, GltfDiagnostic> {
	let clips: Vec<GltfAnimation> = [];
	const animations = arrayOf(root, "animations");
	for (let i = 0; i < countOf(animations); i++) {
		let cause: string = "";
		let clip = loadClip(data, root, animations.at(i), table, pointersRequired, cause);
		if (!clip.ok) {
			return Result.err(gltfFailure(clip.error, source, "$.animations", "", cause));
		}
		clips.push(move clip.value);
	}
	return Result.ok(move clips);
}

function loadClip(
	data: Readonly<GltfData>, root: JsonValue, animation: JsonValue, table: AccessorTable,
	pointersRequired: boolean, ref cause: string,
): Result<GltfAnimation, GltfError> {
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
	for (let i = 0; i < countOf(channels); i++) {
		const target = fieldOf(channels.at(i), "target");
		const samplerIndex: int32 = intField(channels.at(i), "sampler", -1);
		if (samplerIndex < 0 || samplerIndex >= countOf(samplers)) {
			return Result.err(GltfError.BadReference);
		}
		const sampler = samplers.at(samplerIndex);
		let node: int32 = intField(target, "node", -1);
		let path: string = stringField(target, "path");
		if (path == "pointer") {
			const named: string = pointerNameOf(target);
			const own = nodePointerOf(named);
			if (own === null) {
				const _moved = try addPointerTrack(
					clip, named, sampler, data, root, table, pointersRequired, cause,
				);
				continue;
			}
			node = own.node;
			path = own.path;
		} else if (!hasField(target, "node")) {
			continue;
		}
		if (node < 0 || node >= data.nodes.length) { return Result.err(GltfError.BadReference); }
		if (path == "weights") {
			const _weighed = try addWeightTrack(clip, node, sampler, data, table, cause);
		} else {
			const _posed = try addPoseTrack(clip, node, path, sampler, root, table, cause);
		}
	}
	return Result.ok(move clip);
}

function addPoseTrack(
	ref clip: GltfAnimation, node: int32, pathName: string, sampler: JsonValue, root: JsonValue,
	table: AccessorTable, ref cause: string,
): Result<void, GltfError> {
	const path = try animationPath(pathName);
	if (hasField(arrayOf(root, "nodes").at(node), "matrix")) {
		cause = `node ${node} is animated and has a matrix; give it translation, rotation and scale`;
		return Result.err(GltfError.Unsupported);
	}
	for (const previous of clip.tracks) {
		if (previous.sourceNode == node && previous.curve.path == path) {
			cause = `two ${pathName} channels of one animation target node ${node}`;
			return Result.err(GltfError.Unsupported);
		}
	}
	const turns: boolean = path == GltfCurvePath.Rotation;
	const keys: SamplerKeys = try samplerKeys(
		sampler, turns ? 4 : 3, turns ? AnimatedKind.Numbers : AnimatedKind.Floats, table,
	);
	const curve = GltfCurve.forValues(path, keys.mode, keys.times, keys.values);
	if (!curve.ok) {
		cause = `the ${pathName} keys of node ${node} are refused: ${curve.error.toString()}`;
		return Result.err(GltfError.Unsupported);
	}
	clip.tracks.push({ sourceNode: node, curve: curve.value });
	return Result.ok(null);
}

function addWeightTrack(
	ref clip: GltfAnimation, node: int32, sampler: JsonValue, data: Readonly<GltfData>,
	table: AccessorTable, ref cause: string,
): Result<void, GltfError> {
	for (const previous of clip.weightTracks) {
		if (previous.sourceNode == node) {
			cause = "two weights channels of one animation target the same node";
			return Result.err(GltfError.Unsupported);
		}
	}
	const morph = data.nodes[node].morph;
	const targetCount: int32 = morph === null ? 0 : data.morphs[morph].targetCount;
	if (targetCount < 1) {
		cause = "a weights channel targets a node whose mesh has no morph targets";
		return Result.err(GltfError.BadReference);
	}
	const keys: SamplerKeys = try samplerKeys(sampler, 1, AnimatedKind.Numbers, table);
	const curve = GltfWeightCurve.forWeightValues(keys.mode, targetCount, keys.times, keys.values);
	if (!curve.ok) {
		cause = `weights output must hold ${targetCount} scalars per keyframe ` +
			`(three times that for CUBICSPLINE) at strictly increasing times: ` +
			`${curve.error.toString()}`;
		return Result.err(GltfError.CountMismatch);
	}
	clip.weightTracks.push({ sourceNode: node, curve: curve.value });
	return Result.ok(null);
}

// A pointer the document cannot move is left out, unless the file requires them all.
function addPointerTrack(
	ref clip: GltfAnimation, named: string, sampler: JsonValue, data: Readonly<GltfData>,
	root: JsonValue, table: AccessorTable, required: boolean, ref cause: string,
): Result<void, GltfError> {
	const pointer = pointerOf(named);
	const why: string =
		clip.pointerTracks.some((each: GltfPointerTrack): boolean => each.pointer == pointer)
			? `two channels of one animation move ${named}`
			: pointerCause(root, named, pointer, data.materials);
	if (pointer === null || why != "") {
		if (required) { cause = why; return Result.err(GltfError.Unsupported); }
		clip.leftOut.push(named);
		return Result.ok(null);
	}
	const visible: boolean = pointer.kind == GltfPointerKind.NodeVisible;
	if (visible && (try animationMode(fieldOf(sampler, "interpolation"))) != GltfCurveMode.Step) {
		cause = `${named} is on or off, so its sampler's interpolation is STEP`;
		return Result.err(GltfError.Unsupported);
	}
	const components: int32 = pointer.componentsOf();
	const keys: SamplerKeys = try samplerKeys(
		sampler, components, visible ? AnimatedKind.Flags : AnimatedKind.Numbers, table,
	);
	const curve = GltfWeightCurve.forWeightValues(keys.mode, components, keys.times, keys.values);
	if (!curve.ok) { return Result.err(GltfError.CountMismatch); }
	clip.pointerTracks.push({ pointer: pointer, curve: curve.value });
	return Result.ok(null);
}

export const POINTER = "KHR_animation_pointer";

function pointerNameOf(target: JsonValue): string {
	return stringField(fieldOf(fieldOf(target, "extensions"), POINTER), "pointer");
}

// By material, what the document's animations move of it.
export function movedMaterials(root: JsonValue, count: int32): Vec<MovedMaterial> {
	let moved: Vec<MovedMaterial> = [];
	for (let i = 0; i < count; i++) {
		moved.push({ moved: false, roles: [], transmission: false });
	}
	const animations: JsonValue = arrayOf(root, "animations");
	for (let clip = 0; clip < countOf(animations); clip++) {
		const channels: JsonValue = arrayOf(animations.at(clip), "channels");
		for (let i = 0; i < countOf(channels); i++) {
			const pointer = pointerOf(pointerNameOf(fieldOf(channels.at(i), "target")));
			if (pointer === null || pointer.index >= count) { continue; }
			const map: boolean = pointer.kind == GltfPointerKind.Map;
			if (!map && pointer.kind != GltfPointerKind.Material) { continue; }
			moved[pointer.index].moved = true;
			if (map) {
				moved[pointer.index].roles.push(pointer.field);
			} else if (pointer.field == (PhysicalField.Transmission as int32)) {
				moved[pointer.index].transmission = true;
			}
		}
	}
	return move moved;
}
