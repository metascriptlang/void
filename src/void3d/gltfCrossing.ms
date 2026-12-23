// A decoded document as it leaves a pool thread. GltfData shares its curves and morphs read-only
// with every pose drawn from them; what crosses to another thread is owned, and shared again there.
// Each literal here `satisfies` its type, so a field added to a document and not carried across
// stops the build.

import { GltfCurve, GltfPoseTrack, GltfWeightCurve, GltfWeightTrack } from "./gltfCurve";
import { GltfPointer, GltfPointerTrack } from "./gltfPointer";
import { MorphData, MorphPrimitiveData, copiedMesh } from "./morphGeometry";
import { MeshData } from "./meshData";
import { TextureData } from "./texture";
import {
	GltfAnimation,
	GltfData,
	GltfImageSource,
	GltfMaterial,
	GltfMorph,
	GltfNode,
	GltfRead,
	GltfSkin,
	GltfSkinMesh,
} from "./gltf";

struct OwnedTrack {
	sourceNode: int32;
	curve: GltfCurve;
}

struct OwnedWeightTrack {
	sourceNode: int32;
	curve: GltfWeightCurve;
}

struct OwnedPointerTrack {
	pointer: GltfPointer;
	curve: GltfWeightCurve;
}

struct OwnedAnimation {
	name: string;
	tracks: Vec<OwnedTrack>;
	weightTracks: Vec<OwnedWeightTrack>;
	pointerTracks: Vec<OwnedPointerTrack>;
	leftOut: Vec<string>;
}

function ownedCurve(curve: Readonly<GltfWeightCurve>): GltfWeightCurve {
	return {
		mode: curve.mode, targetCount: curve.targetCount,
		times: [...curve.times], values: [...curve.values],
	} satisfies GltfWeightCurve;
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
		} satisfies GltfCurve });
	}
	let weightTracks: Vec<OwnedWeightTrack> = [];
	for (const track of clip.weightTracks) {
		weightTracks.push({ sourceNode: track.sourceNode, curve: ownedCurve(track.curve) });
	}
	let pointerTracks: Vec<OwnedPointerTrack> = [];
	for (const track of clip.pointerTracks) {
		pointerTracks.push({ pointer: track.pointer, curve: ownedCurve(track.curve) });
	}
	return {
		name: clip.name, tracks: move tracks, weightTracks: move weightTracks,
		pointerTracks: move pointerTracks, leftOut: [...clip.leftOut],
	} satisfies OwnedAnimation;
}

function ownedSkin(skin: Readonly<GltfSkin>): GltfSkin {
	return {
		joints: [...skin.joints], inverseBindMatrices: [...skin.inverseBindMatrices],
		skeleton: skin.skeleton,
	} satisfies GltfSkin;
}

function ownedMorph(morph: Readonly<GltfMorph>): OwnedMorph {
	let primitives: Vec<MorphPrimitiveData> = [];
	for (const primitive of morph.data.primitives) {
		primitives.push({
			base: copiedMesh(primitive.base), targetVertexXyz: [...primitive.targetVertexXyz],
		});
	}
	return {
		meshIndex: morph.meshIndex, firstPrimitive: morph.firstPrimitive,
		targetCount: morph.targetCount,
		primitives: move primitives, meshWeights: [...morph.meshWeights],
	};
}

// Takes everything out of `read`; only curves, morphs and skins are copied.
export function owned(ref read: GltfRead): GltfCrossing {
	let morphs: Vec<OwnedMorph> = [];
	for (const morph of read.data.morphs) { morphs.push(ownedMorph(morph)); }
	let animations: Vec<OwnedAnimation> = [];
	for (const clip of read.data.animations) { animations.push(ownedAnimation(clip)); }
	let skins: Vec<GltfSkin> = [];
	for (const skin of read.data.skins) { skins.push(ownedSkin(skin)); }
	return {
		morphs: move morphs, animations: move animations,
		skins: move skins, skinMeshes: move read.data.skinMeshes, meshes: move read.data.meshes,
		meshMaterials: move read.data.meshMaterials, materials: move read.data.materials,
		textures: move read.data.textures, nodes: move read.data.nodes,
		sceneRoots: move read.data.sceneRoots,
		left: move read.left, binaryStart: read.binaryStart,
	} satisfies GltfCrossing;
}

function sharedAnimation(clip: OwnedAnimation): GltfAnimation {
	let tracks: Vec<GltfPoseTrack> = [];
	for (let i = 0; i < clip.tracks.length; i++) {
		tracks.push({ sourceNode: clip.tracks[i].sourceNode, curve: clip.tracks[i].curve });
	}
	let weightTracks: Vec<GltfWeightTrack> = [];
	for (let i = 0; i < clip.weightTracks.length; i++) {
		weightTracks.push({
			sourceNode: clip.weightTracks[i].sourceNode, curve: clip.weightTracks[i].curve,
		});
	}
	let pointerTracks: Vec<GltfPointerTrack> = [];
	for (let i = 0; i < clip.pointerTracks.length; i++) {
		pointerTracks.push({
			pointer: clip.pointerTracks[i].pointer, curve: clip.pointerTracks[i].curve,
		});
	}
	return {
		name: clip.name, tracks: move tracks, weightTracks: move weightTracks,
		pointerTracks: move pointerTracks, leftOut: clip.leftOut,
	} satisfies GltfAnimation;
}

function sharedMorph(ref morph: OwnedMorph): GltfMorph {
	const data: MorphData = { targetCount: morph.targetCount, primitives: move morph.primitives };
	return {
		meshIndex: morph.meshIndex, firstPrimitive: morph.firstPrimitive,
		targetCount: morph.targetCount,
		data: data, meshWeights: move morph.meshWeights,
	} satisfies GltfMorph;
}

// Takes everything out of `crossing` and copies nothing.
export function shared(ref crossing: GltfCrossing): GltfRead {
	let morphs: Vec<GltfMorph> = [];
	for (let i = 0; i < crossing.morphs.length; i++) {
		morphs.push(sharedMorph(crossing.morphs[i]));
	}
	let animations: Vec<GltfAnimation> = [];
	for (let i = 0; i < crossing.animations.length; i++) {
		animations.push(sharedAnimation(crossing.animations[i]));
	}
	return {
		data: {
			morphs: move morphs, animations: move animations,
			skins: move crossing.skins, skinMeshes: move crossing.skinMeshes,
			meshes: move crossing.meshes,
			meshMaterials: move crossing.meshMaterials, materials: move crossing.materials,
			textures: move crossing.textures, nodes: move crossing.nodes,
			sceneRoots: move crossing.sceneRoots,
			textureImages: null,
		} satisfies GltfData,
		left: move crossing.left, binaryStart: crossing.binaryStart,
	} satisfies GltfRead;
}
