import { Vec3 } from "../../math/math3d";
import { ParticleSystemAsset, ParticleVolume, ShapeType } from "../asset";
import { SpawnMeshError, spawnPatches } from "../spawnMesh";
import { PATCH_ROWS } from "../surfaceBlock";
import { Vec4f } from "../../shader/std";
import { volumesPlaced } from "../collision";
import { ParticleSystem } from "./state";

// The mesh ShapeType.Mesh spawns on, in the emitter's space, by the asset's meshShapeType; give it
// before playSystem, and again whenever it moves, as a skinned mesh does each frame.
export function placeSpawnMesh(
	ref sys: ParticleSystem, positions: Readonly<Span<Vec3>>, normals: Readonly<Span<Vec3>>,
	indices: Readonly<Span<int32>>,
): Result<int32, SpawnMeshError> {
	const patches: Vec<Vec4f> = try spawnPatches(
		sys.asset.shape.meshShapeType, positions, normals, indices,
	);
	sys.patches = patches;
	sys.patchesAt = sys.patchesAt + 1;
	return Result.ok((sys.patches.length as int32) / PATCH_ROWS);
}

export function lacksMesh(sys: ParticleSystem): boolean {
	return sys.asset.shape.enabled && sys.asset.shape.shapeType == ShapeType.Mesh
		&& sys.patches.length == 0;
}

export function requireVolumes(
	asset: ParticleSystemAsset, vectorField: ParticleVolume, distanceField: ParticleVolume,
): void {
	if (volumesPlaced(asset, vectorField, distanceField)) { return; }
	unreachable(
		"a particle module reads vectorField or distanceField, and the app placed no texture there"
	);
}
