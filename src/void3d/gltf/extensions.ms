import { LIGHTS } from "../gltfLight";
import { PHYSICAL_CAUSE } from "../gltfPhysical";
import { PHYSICAL_EXTENSIONS } from "../gltfPhysicalRead";
import { GltfMaterialImport, GltfImages, GltfInputs } from "./inputs";
import { INSTANCING } from "./instances";
import { VARIANTS } from "./variants";
import { MESHOPT_CAUSE, isMeshopt } from "./meshoptViews";
import { DRACO, DRACO_CAUSE } from "./dracoMeshes";
import { BASIS_TEXTURES, BASIS_CAUSE } from "./textures";
import { TEXTURE_TRANSFORM } from "./materials";
import { POINTER } from "./animations";

const ALWAYS_READ: readonly string[] = [
	TEXTURE_TRANSFORM, "KHR_materials_emissive_strength", "KHR_materials_unlit", "EXT_texture_webp",
	"KHR_mesh_quantization", LIGHTS, "KHR_node_visibility", POINTER, VARIANTS, INSTANCING,
	"MSFT_lod",
];

export function reads(
	extension: string, materials: GltfMaterialImport, inputs: Readonly<GltfInputs>,
): boolean {
	if (extension == BASIS_TEXTURES) { return inputs.images != GltfImages.Decoded; }
	if (extension == DRACO) { return inputs.draco !== null; }
	if (isMeshopt(extension)) { return inputs.meshopt !== null; }
	if (PHYSICAL_EXTENSIONS.includes(extension)) {
		return materials == GltfMaterialImport.Physical;
	}
	return ALWAYS_READ.includes(extension);
}

export function unreadCause(extension: string): string {
	if (extension == BASIS_TEXTURES) { return BASIS_CAUSE; }
	if (extension == DRACO) { return DRACO_CAUSE; }
	if (isMeshopt(extension)) { return MESHOPT_CAUSE; }
	return PHYSICAL_EXTENSIONS.includes(extension) ? PHYSICAL_CAUSE : "";
}
