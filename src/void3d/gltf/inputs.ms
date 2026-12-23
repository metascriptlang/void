import { MeshoptDecoder, meshoptDecoder } from "../gltfPackedView";
import { DracoDecoder, dracoDecoder } from "../gltfPackedMesh";
import { GltfError } from "../gltfJson";
import { readsPhysical } from "../gltfPhysical";
import { percentDecoded } from "../../loader/file";
import { ktx2Codec } from "../../assets/ktx2";
import { GltfData } from "./data";

// `alphaKill` is `alphaCutoff` under MASK, 0 otherwise. `emissiveTexture` names a texture exactly
// when the material emits (a non-zero `emissive` and `emissiveStrength`); one with no emissive
// map of its own names the loader's 1x1 white texture, as M37's emissive key requires a map. The
// same white stands in for a base colour texture when an emitting or normal-mapped material has
// none, so `texture` is a texture whenever either role is. A material's textures share one filter
// and wrap, because the renderer reads its emissive and normal maps with the base texture's
// sampler (draw.ms textureFits); a white is made with the sampler its material's textures use.
// `emissive` is glTF's linear `emissiveFactor`; `emissiveStrength` is
// KHR_materials_emissive_strength's, default 1.
// Which material model an import produces. Legacy keeps the forward looks (the base colour and
// the emissive and normal maps); Pbr also reads pbrMetallicRoughness' factors into
// GltfMaterial.pbr, so the scene can light the material with the direct BRDF. Physical reads the
// KHR_materials extensions too: what Pbr means once usePhysicalMaterials ran (importOf).
export enum GltfMaterialImport {
	Legacy,
	Pbr,
	Physical,
}

export function importOf(materials: GltfMaterialImport): GltfMaterialImport {
	return materials == GltfMaterialImport.Pbr && readsPhysical() ? GltfMaterialImport.Physical : materials;
}

// A file a .gltf names by URI, handed in by the caller as Heaps' hxd.res.Loader takes an
// hxd.fs.FileSystem (Loader.hx:14,31-36): Void reads no disk or network itself. `name` is the URI
// percent-decoded, relative to the .gltf (Bevy loader/mod.rs).
export struct GltfFile {
	name: string;
	bytes: Vec<uint8>;
}

// Which images a decode leaves for its caller to open.
export enum GltfImages {
	Decoded,
	LeftUnlessInline,
	Left,
}

// What a decode is handed beside its document: all of it data, so a pool thread can run it.
export struct GltfInputs {
	files: Vec<GltfFile> | null;
	images: GltfImages;
	draco: DracoDecoder | null;
	meshopt: MeshoptDecoder | null;
	// Whether a texture's KTX2 image is drawn before its others, once the app called useBasis().
	basis: boolean;
}

export function gltfInputs(files: Vec<GltfFile> | null, images: GltfImages = GltfImages.Decoded): GltfInputs {
	return { files: files, images: images, draco: dracoDecoder(), meshopt: meshoptDecoder(), basis: ktx2Codec() !== null };
}

// A decoded document, and by texture the image it left to the caller. One in the .glb itself lies
// `binaryStart` further into the file than its `offset`.
export struct GltfRead {
	data: GltfData;
	left: Vec<GltfImageSource | null>;
	binaryStart: int32;
}

// Where image `index` of the document lies: at `uri`, or when that is "" in `length` bytes of
// buffer `buffer` from `offset`. `mime` is "" when the document names none.
export struct GltfImageSource {
	index: int32;
	uri: string;
	buffer: int32;
	offset: int32;
	length: int32;
	mime: string;
}

export function fileBytes(files: Readonly<Span<GltfFile>>, uri: string): Result<Vec<uint8>, GltfError> {
	const path: string = percentDecoded(uri);
	for (let i = 0; i < files.length; i++) {
		if (files[i].name == path) { return Result.ok([...files[i].bytes]); }
	}
	return Result.err(GltfError.FileNotFound);
}
