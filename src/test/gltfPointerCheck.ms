import { GltfData, GltfDiagnostic, GltfMaterialImport, GltfRead, loadGltfDetailed } from "../void3d/gltf";
import { owned, shared } from "../void3d/gltfCrossing";
import { GltfPointerKind, componentsOf, nodePointerOf, pointerOf } from "../void3d/gltfPointer";
import { MapRole, PhysicalField, TransformPart, turnPhysical } from "../void3d/gltfPhysical";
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
	import { GltfPointerPose, bindPointerPose, samplePointerPose } from "../void3d/gltfPointerPose";
	import { addGltfAssets, addGltfBoundNodes, closeGltfAssets } from "../void3d/gltfScene";
	import { NodeFlag, NodeId3D, Scene3D, closeScene, rootId } from "../void3d/scene";

	function shown(scene: Scene3D, node: NodeId3D): boolean { return scene.flags[node.index].has(NodeFlag.Visible); }

	test "a pointer pose moves the material's block, the scene's light and what is seen" {
		doorSetup(null, null, 2, 0, 1);
		defer doorShutdown();
		const made = moving();
		const result = read(made.parts, made.times, made.channels, true);
		assert result.ok;
		if (!result.ok) { return; }
		const context = DrawContext.withGrowingUniforms(FORWARD_UNIFORM_LENGTH);
		defer closeContext(context);
		const scene = Scene3D.create(context);
		defer closeScene(scene);
		const assets = addGltfAssets(context, result.value,
			{ pass: RenderState.defaults(), block: [0.0, 0.0, 0.0, 0.0, 1.0, 1.0, 1.0, 1.0] });
		assert assets.ok;
		if (!assets.ok) { return; }
		defer closeGltfAssets(assets.value);
		const bound = addGltfBoundNodes(scene, scene.rootId(), result.value, assets.value.bindings);
		assert bound.ok;
		if (!bound.ok) { return; }
		const pose = GltfPointerPose.bindPointerPose(
			scene, result.value, assets.value, bound.value, result.value.animations[0].pointerTracks);
		assert pose.ok;
		if (!pose.ok) { return; }
		const half = pose.value.samplePointerPose(0.5);
		assert half.ok && half.value == 3;
		const physical = pose.value.materials[1];
		assert physical !== null && approx(physical.baseColor.x, 0.5) && approx(physical.baseColor.y, 0.5);
		const light = pose.value.lights[0];
		assert light !== null && approx(light.intensity, 6.0) && shown(scene, bound.value.nodes[0]);
		assert pose.value.samplePointerPose(1.0).ok && !shown(scene, bound.value.nodes[0]);
	}
}
