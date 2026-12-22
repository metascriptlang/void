// A decoded document as it leaves a pool thread. GltfData shares its curves and morphs read-only with
// every pose drawn from them; what crosses to another thread is owned, and shared again there.

import { GltfCurve, GltfPoseTrack, GltfWeightCurve, GltfWeightTrack } from "./gltfCurve";
import { MorphData, MorphPrimitiveData, copiedMesh } from "./morphGeometry";
import { MeshData } from "./meshData";
import { TextureData } from "./texture";
import {
	GltfAnimation, GltfImageSource, GltfMaterial, GltfMorph, GltfNode, GltfRead, GltfSkin, GltfSkinMesh,
} from "./gltf";

struct OwnedTrack {
	sourceNode: int32;
	curve: GltfCurve;
}

struct OwnedWeightTrack {
	sourceNode: int32;
	curve: GltfWeightCurve;
}

struct OwnedAnimation {
	name: string;
	tracks: Vec<OwnedTrack>;
	weightTracks: Vec<OwnedWeightTrack>;
}

struct OwnedMorph {
	meshIndex: int32;
	firstPrimitive: int32;
	targetCount: int32;
	primitives: Vec<MorphPrimitiveData>;
	meshWeights: Vec<float32>;
}

export struct GltfCrossing {
	skins: Vec<GltfSkin>;
	skinMeshes: Vec<GltfSkinMesh | null>;
	meshes: Vec<MeshData>;
	meshMaterials: Vec<int32>;
	materials: Vec<GltfMaterial>;
	textures: Vec<TextureData>;
	nodes: Vec<GltfNode>;
	sceneRoots: Vec<int32>;
	left: Vec<GltfImageSource | null>;
	binaryStart: int32;
	morphs: Vec<OwnedMorph>;
	animations: Vec<OwnedAnimation>;
}

function ownedAnimation(clip: Readonly<GltfAnimation>): OwnedAnimation {
	let tracks: Vec<OwnedTrack> = [];
	for (const track of clip.tracks) {
		const curve = track.curve;
		tracks.push({ sourceNode: track.sourceNode, curve: {
			path: curve.path, mode: curve.mode, times: [...curve.times], values: [...curve.values],
		} });
	}
	let weightTracks: Vec<OwnedWeightTrack> = [];
	for (const track of clip.weightTracks) {
		const curve = track.curve;
		weightTracks.push({ sourceNode: track.sourceNode, curve: {
			mode: curve.mode, targetCount: curve.targetCount, times: [...curve.times], values: [...curve.values],
		} });
	}
	return { name: clip.name, tracks: move tracks, weightTracks: move weightTracks };
}

function ownedMorph(morph: Readonly<GltfMorph>): OwnedMorph {
	let primitives: Vec<MorphPrimitiveData> = [];
	for (const primitive of morph.data.primitives) {
		primitives.push({ base: copiedMesh(primitive.base), targetVertexXyz: [...primitive.targetVertexXyz] });
	}
	return {
		meshIndex: morph.meshIndex, firstPrimitive: morph.firstPrimitive, targetCount: morph.targetCount,
		primitives: move primitives, meshWeights: [...morph.meshWeights],
	};
}

// Takes everything out of `read`; only curves and morphs are copied.
export function owned(ref read: GltfRead): GltfCrossing {
	let morphs: Vec<OwnedMorph> = [];
	for (const morph of read.data.morphs) { morphs.push(ownedMorph(morph)); }
	let animations: Vec<OwnedAnimation> = [];
	for (const clip of read.data.animations) { animations.push(ownedAnimation(clip)); }
	return {
		morphs: move morphs, animations: move animations,
		skins: move read.data.skins, skinMeshes: move read.data.skinMeshes, meshes: move read.data.meshes,
		meshMaterials: move read.data.meshMaterials, materials: move read.data.materials,
		textures: move read.data.textures, nodes: move read.data.nodes, sceneRoots: move read.data.sceneRoots,
		left: move read.left, binaryStart: read.binaryStart,
	};
}

function sharedAnimation(clip: OwnedAnimation): GltfAnimation {
	let tracks: Vec<GltfPoseTrack> = [];
	for (let i = 0; i < clip.tracks.length; i++) {
		tracks.push({ sourceNode: clip.tracks[i].sourceNode, curve: clip.tracks[i].curve });
	}
	let weightTracks: Vec<GltfWeightTrack> = [];
	for (let i = 0; i < clip.weightTracks.length; i++) {
		weightTracks.push({ sourceNode: clip.weightTracks[i].sourceNode, curve: clip.weightTracks[i].curve });
	}
	return { name: clip.name, tracks: move tracks, weightTracks: move weightTracks };
}

function sharedMorph(ref morph: OwnedMorph): GltfMorph {
	const data: MorphData = { targetCount: morph.targetCount, primitives: move morph.primitives };
	return {
		meshIndex: morph.meshIndex, firstPrimitive: morph.firstPrimitive, targetCount: morph.targetCount,
		data: data, meshWeights: move morph.meshWeights,
	};
}

// Takes everything out of `crossing` and copies nothing.
export function shared(ref crossing: GltfCrossing): GltfRead {
	let morphs: Vec<GltfMorph> = [];
	for (let i = 0; i < crossing.morphs.length; i++) { morphs.push(sharedMorph(crossing.morphs[i])); }
	let animations: Vec<GltfAnimation> = [];
	for (let i = 0; i < crossing.animations.length; i++) { animations.push(sharedAnimation(crossing.animations[i])); }
	return {
		data: {
			morphs: move morphs, animations: move animations,
			skins: move crossing.skins, skinMeshes: move crossing.skinMeshes, meshes: move crossing.meshes,
			meshMaterials: move crossing.meshMaterials, materials: move crossing.materials,
			textures: move crossing.textures, nodes: move crossing.nodes, sceneRoots: move crossing.sceneRoots,
			textureImages: null,
		},
		left: move crossing.left, binaryStart: crossing.binaryStart,
	};
}
