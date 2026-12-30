import { GltfData, GltfDiagnostic, GltfMaterialImport, GltfRead, loadGltfDetailed } from "../void3d/gltf";
import { owned, shared } from "../void3d/gltfCrossing";
import { GltfPointerKind, componentsOf, nodePointerOf, pointerOf } from "../void3d/gltfPointer";
import {
	MapRole, PhysicalField, TransformPart, defaultPhysical, readField, setField, turnPhysical, width,
} from "../void3d/gltfPhysical";
import { usePhysicalMaterials } from "../void3d/physicalMaterial";
import { GltfParts, QUAD_ATTRIBUTES, quadParts } from "./gltfPartsHelpers";
import { approx } from "./helpers";

test "a pointer names a material's factor, a map's transform, a light, a node's visibility or a node's own channel" {
	const base = pointerOf("/materials/3/pbrMetallicRoughness/baseColorFactor");
	assert base !== null && base.kind == GltfPointerKind.Material && base.index == 3;
	assert base !== null && base.field == (PhysicalField.BaseColor as int32) && base.componentsOf() == 4;
	const map = pointerOf("/materials/0/normalTexture/extensions/KHR_texture_transform/rotation");
	assert map !== null && map.kind == GltfPointerKind.Map && map.field == (MapRole.Normal as int32);
	assert map !== null && map.part == TransformPart.Rotation && map.componentsOf() == 1;
	const light = pointerOf("/extensions/KHR_lights_punctual/lights/1/color");
	assert light !== null && light.kind == GltfPointerKind.Light && light.index == 1 && light.componentsOf() == 3;
	const seen = pointerOf("/nodes/12/extensions/KHR_node_visibility/visible");
	assert seen !== null && seen.kind == GltfPointerKind.NodeVisible && seen.index == 12;
	const turn = nodePointerOf("/nodes/2/rotation");
	assert turn !== null && turn.node == 2 && turn.path == "rotation";
	for (const named of ["", "/materials/", "/materials/x/alphaCutoff", "/materials/1/name", "/cameras/0/znear",
		"/materials/99999999999/alphaCutoff", "/nodes/0/extensions/KHR_node_visibility/visible/x"]) {
		assert pointerOf(named) === null && nodePointerOf(named) === null;
	}
}

test "a material's field reads back what was written, and an unwritten distance as infinite" {
	for (let at = 0; at <= (PhysicalField.Retroreflectivity as int32); at++) {
		const field = at as PhysicalField;
		let physical = defaultPhysical();
		setField(physical, field, [2.0, 3.0, 4.0, 5.0]);
		const read = readField(physical, field);
		assert read.x == 2.0 && (field.width() < 3 || (read.y == 3.0 && read.z == 4.0));
		assert field.width() < 4 || read.w == 5.0;
	}
	let clear = defaultPhysical();
	const distance = readField(clear, PhysicalField.AttenuationDistance);
	assert distance.x == Infinity;
	setField(clear, PhysicalField.AttenuationDistance, [distance.x]);
	assert clear.attenuationDistance == 0.0;
}

struct Channel { pointer: string; values: int32; mode: string; }

// One clip over a second: each channel runs from the first half of its accessor to the second.
function read(
	parts: GltfParts, times: int32, channels: Readonly<Vec<Channel>>, required: boolean,
): Result<GltfData, GltfDiagnostic> {
	usePhysicalMaterials();
	defer turnPhysical(false);
	const samplers: string[] = [];
	const targets: string[] = [];
	for (let i = 0; i < channels.length; i++) {
		samplers.push(`{"input":${times},"output":${channels[i].values},"interpolation":"${channels[i].mode}"}`);
		targets.push(`{"sampler":${i},"target":{"path":"pointer","extensions":` +
			`{"KHR_animation_pointer":{"pointer":"${channels[i].pointer}"}}}}`);
	}
	const needs: string = required ? '"extensionsRequired":["KHR_animation_pointer"],' : "";
	return loadGltfDetailed(parts.document(needs +
		'"materials":[{"name":"still"},{"name":"moved"}],' +
		`"meshes":[{"primitives":[{${QUAD_ATTRIBUTES},"material":1}]}],` +
		'"extensions":{"KHR_lights_punctual":{"lights":[{"type":"point","intensity":4.0}]}},' +
		'"nodes":[{"mesh":0},{"extensions":{"KHR_lights_punctual":{"light":0}}}],"scenes":[{"nodes":[0,1]}],' +
		`"animations":[{"samplers":[${samplers.join(",")}],"channels":[${targets.join(",")}]}]`),
		parts.bytes, "pointer.gltf", GltfMaterialImport.Pbr);
}

struct Made { parts: GltfParts; times: int32; channels: Vec<Channel>; }

function moving(): Made {
	const parts: GltfParts = quadParts();
	const times: int32 = parts.floats([0.0, 1.0], 1);
	const base: int32 = parts.floats([1.0, 0.0, 0.0, 1.0, 0.0, 1.0, 0.0, 1.0], 4);
	const intensity: int32 = parts.floats([4.0, 8.0], 1);
	const seen: int32 = parts.flags([1, 0]);
	const raised: int32 = parts.floats([0.0, 0.0, 0.0, 0.0, 2.0, 0.0], 3);
	return { parts: parts, times: times, channels: [
		{ pointer: "/materials/1/pbrMetallicRoughness/baseColorFactor", values: base, mode: "LINEAR" },
		{ pointer: "/extensions/KHR_lights_punctual/lights/0/intensity", values: intensity, mode: "LINEAR" },
		{ pointer: "/nodes/0/extensions/KHR_node_visibility/visible", values: seen, mode: "STEP" },
		{ pointer: "/nodes/1/translation", values: raised, mode: "LINEAR" },
	] };
}

test "a clip keeps its pointer tracks across threads, and a node's own pointer is a pose track" {
	const made = moving();
	const result = read(made.parts, made.times, made.channels, true);
	assert result.ok;
	if (!result.ok) { return; }
	const clip = result.value.animations[0];
	assert clip.pointerTracks.length == 3 && clip.tracks.length == 1 && clip.tracks[0].sourceNode == 1;
	assert result.value.materials[0].physical === null && result.value.materials[1].physical !== null;
	let whole: GltfRead = { data: result.value, left: [], binaryStart: 0 };
	let crossing = owned(whole);
	const again = shared(crossing).data.animations[0].pointerTracks;
	assert again.length == 3 && again[0].pointer == pointerOf("/materials/1/pbrMetallicRoughness/baseColorFactor");
	assert approx(again[0].curve.values[0], 1.0) && again[0].curve.targetCount == 4;
}

test "a pointer the document cannot follow is left out and named, and refused when the extension is required" {
	const parts: GltfParts = quadParts();
	const times: int32 = parts.floats([0.0, 1.0], 1);
	const values: int32 = parts.floats([0.0, 1.0], 1);
	const flags: int32 = parts.flags([1, 0]);
	const camera: Vec<Channel> = [{ pointer: "/cameras/0/perspective/yfov", values: values, mode: "LINEAR" }];
	const optional = read(parts, times, camera, false);
	assert optional.ok && optional.value.animations[0].leftOut.join(",") == "/cameras/0/perspective/yfov";
	const needed = read(parts, times, camera, true);
	assert !needed.ok && needed.error.describe().includes("/cameras/0/perspective/yfov");
	const shown = "/nodes/0/extensions/KHR_node_visibility/visible";
	assert !read(parts, times, [{ pointer: shown, values: flags, mode: "LINEAR" }], false).ok;
	assert !read(parts, times, [{ pointer: shown, values: values, mode: "STEP" }], false).ok;
	const cutoff: Channel = { pointer: "/materials/1/alphaCutoff", values: values, mode: "LINEAR" };
	const twice = read(parts, times, [cutoff, cutoff], false);
	assert twice.ok && twice.value.animations[0].pointerTracks.length == 1;
	assert twice.value.animations[0].leftOut.join(",") == cutoff.pointer;
	assert !read(parts, times, [cutoff, cutoff], true).ok;
}

when (voidDummy) {
	import { RenderState } from "../gpu/state";
	import { doorSetup, doorShutdown } from "../gpu/doorGpu.ms";
	import { DrawContext, closeContext } from "../void3d/draw";
	import { FORWARD_UNIFORM_LENGTH } from "../void3d/forwardRenderer";
	import {
		GltfPointerPose, GltfPointerPoseError, addPointerClip, applyPointers, bindPointerPose, mixPointers,
		samplePointerPose,
	} from "../void3d/gltfPointerPose";
	import { addGltfAssets, addGltfBoundNodes, closeGltfAssets } from "../void3d/gltfScene";
	import { NodeFlag, NodeId3D, Scene3D, closeScene, rootId } from "../void3d/scene";

	function shown(scene: Scene3D, node: NodeId3D): boolean { return scene.flags[node.index].has(NodeFlag.Visible); }

	struct Played { scene: Scene3D; pose: GltfPointerPose; data: GltfData; seen: NodeId3D; }

	function played(made: Made, use: (it: Played) => void): boolean {
		doorSetup(null, null, 2, 0, 1);
		defer doorShutdown();
		const result = read(made.parts, made.times, made.channels, true);
		if (!result.ok) { return false; }
		const context = DrawContext.withGrowingUniforms(FORWARD_UNIFORM_LENGTH);
		defer closeContext(context);
		const scene = Scene3D.create(context);
		defer closeScene(scene);
		const assets = addGltfAssets(context, result.value,
			{ pass: RenderState.defaults(), block: [0.0, 0.0, 0.0, 0.0, 1.0, 1.0, 1.0, 1.0] });
		if (!assets.ok) { return false; }
		defer closeGltfAssets(assets.value);
		const bound = addGltfBoundNodes(scene, scene.rootId(), result.value, assets.value.bindings);
		if (!bound.ok) { return false; }
		const pose = GltfPointerPose.bindPointerPose(
			scene, result.value, assets.value, bound.value, result.value.animations[0].pointerTracks);
		if (!pose.ok) { return false; }
		use({ scene: scene, pose: pose.value, data: result.value, seen: bound.value.nodes[0] });
		return true;
	}

	function baseX(it: Played): float32 {
		const physical = it.pose.materials[1];
		return physical === null ? -1.0 : physical.baseColor.x;
	}

	function intensity(it: Played): float32 {
		const light = it.pose.lights[0];
		return light === null ? -1.0 : light.intensity;
	}

	test "a pointer pose moves the material's block, the scene's light and what is seen" {
		assert played(moving(), (it) => {
			const half = it.pose.samplePointerPose(0.5);
			assert half.ok && half.value == 3;
			const physical = it.pose.materials[1];
			assert physical !== null && approx(physical.baseColor.x, 0.5) && approx(physical.baseColor.y, 0.5);
			assert approx(intensity(it), 6.0) && shown(it.scene, it.seen);
			assert it.pose.samplePointerPose(1.0).ok && !shown(it.scene, it.seen);
		});
	}

	// The file: base colour (1,1,1,1), intensity 4, node 0 visible. The clip ends at (0,1,0,1), 8, hidden.
	test "clips on one pointer blend by weight, and the file's value returns when they leave" {
		assert played(moving(), (it) => {
			const second = it.pose.addPointerClip(it.data, it.data.animations[0].pointerTracks);
			assert second.ok && second.value == 1 && it.pose.targets.length == 3;
			assert it.pose.mixPointers(0, 1.0, 0.25).ok && approx(baseX(it), 1.0) && approx(intensity(it), 4.0);
			assert it.pose.applyPointers().ok;
			assert approx(baseX(it), 0.75) && approx(intensity(it), 5.0) && shown(it.scene, it.seen);
			assert it.pose.mixPointers(0, 0.0, 1.0).ok && it.pose.mixPointers(1, 1.0, 3.0).ok;
			assert it.pose.applyPointers().ok;
			assert approx(baseX(it), 0.25) && approx(intensity(it), 7.0) && !shown(it.scene, it.seen);
			assert it.pose.applyPointers().ok;
			assert approx(baseX(it), 1.0) && approx(intensity(it), 4.0) && shown(it.scene, it.seen);
		});
	}

	test "a refused mix drops the frame's other clips" {
		assert played(moving(), (it) => {
			assert it.pose.mixPointers(0, 1.0, 1.0).ok;
			const refused = it.pose.mixPointers(0, 1.0, NaN);
			assert !refused.ok && refused.error == GltfPointerPoseError.Weight;
			assert !it.pose.mixPointers(7, 1.0, 1.0).ok && !it.pose.mixPointers(0, Infinity, 1.0).ok;
			assert it.pose.applyPointers().ok && approx(baseX(it), 1.0);
		});
	}

	test "a light with no range keeps reaching any distance until a clip holds it whole" {
		let made = moving();
		const ranges: int32 = made.parts.floats([2.0, 6.0], 1);
		made.channels.push({ pointer: "/extensions/KHR_lights_punctual/lights/0/range", values: ranges, mode: "LINEAR" });
		assert played(made, (it) => {
			const light = (): float32 => {
				const own = it.pose.lights[0];
				return own === null ? -1.0 : own.range;
			};
			assert it.pose.mixPointers(0, 1.0, 0.5).ok && it.pose.applyPointers().ok && light() == 0.0;
			assert it.pose.mixPointers(0, 1.0, 1.0).ok && it.pose.applyPointers().ok && approx(light(), 6.0);
			assert it.pose.applyPointers().ok && light() == 0.0;
		});
	}
}
