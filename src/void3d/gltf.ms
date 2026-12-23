// A mesh with several primitives decodes into one drawable `MeshData` per primitive, and its
// node into a group whose children are one mesh node per primitive: three.js d4ea9b9
// GLTFLoader.js:4035-4053 returns the mesh itself for one primitive and a Group of them otherwise.
//
// The caller owns the bytes: `json` is the .gltf document and `buffer` is buffer #0's
// content, already read from wherever it lives, or `loadGlb` splits a .glb into the two.
// There is no on-disk path here — nothing has verified one against a real exported file, and
// a loader that reads files it has never seen is a claim this port does not make.
// PENDING3D: gltf-real-export-not-exercised

export { GltfError } from "./gltfJson";
export { GltfTextureTransform, IDENTITY_TEXTURE_TRANSFORM } from "./gltfPhysical";
export { GltfDiagnostic, describe } from "./gltf/diagnostic";
export {
	DEFAULT_MATERIAL,
	NO_TEXTURE_INDEX,
	GltfTransform,
	GltfVariantMesh,
	GltfNode,
	GltfAlphaMode,
	GLTF_DEFAULT_CUTOFF,
	GltfPbr,
	GltfPbrMaps,
	GltfMaterial,
	GltfAnimation,
	GltfMorph,
	GltfSkin,
	GltfSkinMesh,
	GltfData,
} from "./gltf/data";
export {
	GltfMaterialImport,
	importOf,
	GltfFile,
	GltfImages,
	GltfInputs,
	gltfInputs,
	GltfRead,
	GltfImageSource,
} from "./gltf/inputs";
export { GltfDocument, openDocument } from "./gltf/container";
export { bufferUris } from "./gltf/buffers";
export { gltfVariants } from "./gltf/variants";
export { validateGltfGraph } from "./gltf/graph";
export {
	loadGltf,
	loadGltfDetailed,
	loadGlbDetailed,
	readDocument,
	decodeDocument,
	loadGlb,
} from "./gltf/load";
