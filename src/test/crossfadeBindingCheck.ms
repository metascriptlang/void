import { DrawContext, closeContext } from "../void3d/draw";
import { Scene3D, NodeId3D, rootId, closeScene } from "../void3d/scene";
import { loadGltf, GltfData, GltfError } from "../void3d/gltf";
import { addGltfBoundNodes } from "../void3d/gltfScene";
import {
	GltfCurve,
	GltfCurvePath,
	GltfCurveMode,
	GltfCurveError,
	GltfPoseTrack,
	forValues,
} from "../void3d/gltfCurve";
import {
	GltfPose,
	bind,
	stageTrsChild,
	stageTrsChildInto,
	commitSmoothTrs,
} from "../void3d/gltfPose";
import {
	AnimationCompose,
	AnimationRestTarget,
	AnimationChildSample,
	create,
} from "../void3d/animationCompose";

const frames: int32 = 60;

function rig(): Result<GltfData, GltfError> {
	return loadGltf(
		'{"asset":{"version":"2.0"},"scenes":[{"nodes":[1]}],' +
			'"nodes":[' +
			'{"name":"hand","translation":[1,2,3],"rotation":[0,0,0.6,0.8]},' +
			'{"name":"arm","children":[0],"scale":[3,4,7]}],' +
			'"meshes":[],"accessors":[],"bufferViews":[],"buffers":[]}',
		[],
	);
}

function walkTracks(): Result<Vec<GltfPoseTrack>, GltfCurveError> {
	const translation = try GltfCurve.forValues(
		GltfCurvePath.Translation,
		GltfCurveMode.Linear,
		[0.0, 2.0],
		[1.0, 2.0, 3.0, 9.0, 2.0, 3.0],
	);
	const rotation = try GltfCurve.forValues(
		GltfCurvePath.Rotation,
		GltfCurveMode.Linear,
		[0.0, 2.0],
		[0.0, 0.0, 0.0, 1.0, 0.0, 0.0, 1.0, 0.0],
	);
	return Result.ok([
		{ sourceNode: 0, curve: translation },
		{ sourceNode: 1, curve: rotation },
	]);
}

function runTracks(): Result<Vec<GltfPoseTrack>, GltfCurveError> {
	const scale = try GltfCurve.forValues(
		GltfCurvePath.Scale,
		GltfCurveMode.Linear,
		[0.0, 1.5],
		[2.0, 6.0, 10.0, 6.0, 10.0, 14.0],
	);
	return Result.ok([{ sourceNode: 1, curve: scale }]);
}

function restOf(
	scene: Scene3D,
	nodes: Readonly<Span<NodeId3D>>,
): Vec<AnimationRestTarget> {
	return [
		{ sourceNode: 0, rest: scene.locals[nodes[0].index] },
		{ sourceNode: 1, rest: scene.locals[nodes[1].index] },
	];
}

test "a crossfade builds each pose binding once and rebuilds it only when its targets change" {
	const loaded = rig();
	const walk = walkTracks();
	const run = runTracks();
	assert loaded.ok && walk.ok && run.ok;
	if (!loaded.ok || !walk.ok || !run.ok) {
		return;
	}
	const context = DrawContext.withUniformCapacity(0);
	defer closeContext(context);
	const scene = Scene3D.create(context);
	defer closeScene(scene);
	const kept = addGltfBoundNodes(scene, scene.rootId(), loaded.value, []);
	const fresh = addGltfBoundNodes(scene, scene.rootId(), loaded.value, []);
	assert kept.ok && fresh.ok;
	if (!kept.ok || !fresh.ok) {
		return;
	}
	const keptMade = AnimationCompose.create(restOf(scene, kept.value.nodes));
	const freshMade = AnimationCompose.create(restOf(scene, fresh.value.nodes));
	const first = GltfPose.bind(scene, kept.value.nodes, walk.value);
	const second = GltfPose.bind(scene, kept.value.nodes, run.value);
	assert keptMade.ok && freshMade.ok && first.ok && second.ok;
	if (!keptMade.ok || !freshMade.ok || !first.ok || !second.ok) {
		return;
	}
	let keptCompose = keptMade.value;
	let freshCompose = freshMade.value;
	let freshBindings: int32 = 0;
	for (let frame = 0; frame < frames; frame++) {
		const seconds: float64 = (frame as float64) / 30.0;
		const blend: float32 = ((frame as float64) /
			(frames as float64)) as float32;
		const firstFresh = GltfPose.bind(scene, fresh.value.nodes, walk.value);
		const secondFresh = GltfPose.bind(scene, fresh.value.nodes, run.value);
		assert firstFresh.ok && secondFresh.ok;
		if (!firstFresh.ok || !secondFresh.ok) {
			return;
		}
		assert commitSmoothTrs(
			keptCompose,
			first.value,
			second.value,
			seconds,
			seconds,
			blend,
		).ok;
		assert commitSmoothTrs(
			freshCompose,
			firstFresh.value,
			secondFresh.value,
			seconds,
			seconds,
			blend,
		).ok;
		freshBindings +=
			firstFresh.value.bindingsBuilt + secondFresh.value.bindingsBuilt;
		for (let i = 0; i < keptCompose.output.length; i++) {
			assert keptCompose.output[i].value == freshCompose.output[i].value;
		}
	}
	assert freshBindings == 2 * frames;
	assert first.value.bindingsBuilt + second.value.bindingsBuilt == 2;
	const targets = restOf(scene, kept.value.nodes);
	const reversed: Vec<AnimationRestTarget> = [targets[1], targets[0]];
	assert first.value.stageTrsChild(reversed, 0.5).ok;
	assert first.value.bindingsBuilt == 2;
	assert first.value.stageTrsChild(reversed, 0.75).ok;
	assert first.value.bindingsBuilt == 2;
	assert first.value.stageTrsChild(targets, 0.5).ok;
	assert first.value.bindingsBuilt == 3;
}

test "a crossfade restages its kept children in place: after the first frame their samples never grow" {
	const loaded = rig();
	const walk = walkTracks();
	const run = runTracks();
	assert loaded.ok && walk.ok && run.ok;
	if (!loaded.ok || !walk.ok || !run.ok) {
		return;
	}
	const context = DrawContext.withUniformCapacity(0);
	defer closeContext(context);
	const scene = Scene3D.create(context);
	defer closeScene(scene);
	const nodes = addGltfBoundNodes(scene, scene.rootId(), loaded.value, []);
	assert nodes.ok;
	if (!nodes.ok) {
		return;
	}
	const first = GltfPose.bind(scene, nodes.value.nodes, walk.value);
	const second = GltfPose.bind(scene, nodes.value.nodes, run.value);
	assert first.ok && second.ok;
	if (!first.ok || !second.ok) {
		return;
	}
	const targets = restOf(scene, nodes.value.nodes);
	let firstChild: AnimationChildSample = { seconds: 0.0, samples: [] };
	let secondChild: AnimationChildSample = { seconds: 0.0, samples: [] };
	let firstCapacity: int32 = 0;
	let secondCapacity: int32 = 0;
	for (let frame = 0; frame < frames; frame++) {
		const seconds: float64 = (frame as float64) / 30.0;
		assert first.value.stageTrsChildInto(targets, seconds, firstChild).ok;
		assert second.value.stageTrsChildInto(targets, seconds, secondChild).ok;
		if (frame == 0) {
			firstCapacity = firstChild.samples.capacity() as int32;
			secondCapacity = secondChild.samples.capacity() as int32;
		}
		assert firstChild.samples.capacity() as int32 == firstCapacity;
		assert secondChild.samples.capacity() as int32 == secondCapacity;
		const fresh = first.value.stageTrsChild(targets, seconds);
		assert fresh.ok;
		if (!fresh.ok) {
			return;
		}
		assert firstChild.seconds == seconds && fresh.value.samples.length == firstChild.samples.length;
		for (let i = 0; i < firstChild.samples.length; i++) {
			assert fresh.value.samples[i].sourceNode == firstChild.samples[i].sourceNode;
			assert fresh.value.samples[i].value == firstChild.samples[i].value;
		}
	}
	assert firstChild.samples.length == 2 && secondChild.samples.length == 1;
}
