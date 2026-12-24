import { GltfMaterial, GltfAlphaMode, NO_TEXTURE_INDEX, IDENTITY_TEXTURE_TRANSFORM } from "../gltf";
import {
	Program,
	ProgramKey,
	declares,
	withEmissive,
	withNormalMap,
	withOcclusionUvB,
	withPbr,
	withPbrMaps,
	withUvTransform,
	withShadowed,
} from "../gpu3d";
import { Material, MaterialKind, ofKind } from "../material";

export function kindOf(mode: GltfAlphaMode): MaterialKind {
	return match (mode) {
		GltfAlphaMode.Opaque => MaterialKind.Opaque,
		GltfAlphaMode.Mask => MaterialKind.AlphaKill,
		GltfAlphaMode.Blend => MaterialKind.Alpha,
	};
}

// The key a material draws with: a textured one when it names a base texture, and M37's emissive
// and normal-map keys when it emits or has a normal map. A kind or feature pair the build
// declares no program for is refused by addGltfAssets before anything is made
// (UndeclaredProgram).
export function gltfProgramOf(source: GltfMaterial, receiveShadows: boolean = true): ProgramKey {
	if (source.lines) { return Material.ofKind(Program.Line, kindOf(source.alphaMode)).program; }
	if (source.physical !== null) {
		const surface: ProgramKey = Material.ofKind(Program.LitTextured, kindOf(source.alphaMode)).program;
		const shown: ProgramKey = receiveShadows ? surface : { ...surface, shadowed: false };
		return shown.withPbr().withPbrMaps().withOcclusionUvB().withNormalMap();
	}
	if (source.unlit) {
		const unlit: ProgramKey = Material.ofKind(Program.UnlitTextured, kindOf(source.alphaMode)).program;
		const moved: ProgramKey = source.uvTransform != IDENTITY_TEXTURE_TRANSFORM ? unlit.withUvTransform() : unlit;
		return receiveShadows ? moved.withShadowed() : moved;
	}
	const lit: Program =
		source.texture != NO_TEXTURE_INDEX ? Program.LitTextured : Program.Lit;
	const received: ProgramKey = Material.ofKind(lit, kindOf(source.alphaMode)).program;
	const plain: ProgramKey = receiveShadows ? received : { ...received, shadowed: false };
	const pbrKey: ProgramKey = source.pbr !== null ? plain.withPbr() : plain;
	const maps = source.pbrMaps;
	const key: ProgramKey =
		source.pbr !== null && maps !== null && lit == Program.LitTextured
		? (maps.occlusionUvB ? pbrKey.withPbrMaps().withOcclusionUvB() : pbrKey.withPbrMaps())
		: pbrKey;
	const emitting: ProgramKey =
		source.emissiveTexture != NO_TEXTURE_INDEX ? key.withEmissive() : key;
	const mapped: ProgramKey =
		source.normalTexture != NO_TEXTURE_INDEX ? emitting.withNormalMap() : emitting;
	const moving: boolean = source.uvTransform != IDENTITY_TEXTURE_TRANSFORM && !mapped.pbr;
	return moving ? mapped.withUvTransform() : mapped;
}

export function declaresPbr(key: ProgramKey): boolean {
	return declares(key) && declares({ ...key, shadowed: false });
}
