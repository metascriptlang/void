// Unity .prefab (Force Text YAML) to ParticleEffect (docs/PARTICLES-AUTHORING.md §3). Every
// ParticleSystem component (class 198) becomes one system, in hierarchy order, so a sub-emitter
// child comes after its parent. Only ParticleSystem serializedVersion 8 is read, and every field
// the importer maps must be present; a value the asset cannot hold is an error naming its path.
//
// Not read, because no ParticleSystemAsset field holds them and a particle simulation does not
// depend on them: materials, shadows, probes, lightmap and GI keys, sorting layer and mask
// interaction, GPU instancing, mesh and sprite references, custom vertex streams, shape texture
// clip settings, collision quality/voxelSize/maxCollisionShapes/colliderForce keys,
// collidesWithDynamic, interiorCollisions, trigger colliderQueryMode, trail shadowBias and
// generateLightingData, custom data labels, the soft particle and camera fade distances (Unity
// keeps those on the material). Left at the asset default: space2D. A system without a
// ParticleSystemRenderer, or with a disabled one, gets RenderMode.None. An Rigidbody emitter
// velocity mode reads as Transform when the prefab has no Rigidbody, as Unity does.

import { ParticleEffect, ParticleSystemAsset, RenderMode } from "./asset";
import { PrefabError, PrefabErrorKind } from "./unityPrefab/error";
import { parsePrefab, PrefabFile } from "./unityPrefab/yaml";
import { Place } from "./unityPrefab/place";
import { componentOf, hasRigidbody, placeOf, systemsOf } from "./unityPrefab/hierarchy";
import { readEmission, readMain, readShape } from "./unityPrefab/emitter";
import {
	readExternalForces, readForce, readInheritVelocity, readLifetimeBySpeed, readLimitVelocity,
	readVelocity,
} from "./unityPrefab/motion";
import {
	readColor, readColorBySpeed, readNoise, readRotation, readRotationBySpeed, readSize,
	readSizeBySpeed, readTextureSheet,
} from "./unityPrefab/appearance";
import { readCollision, readTrigger } from "./unityPrefab/collision";
import { readSubEmitters } from "./unityPrefab/subEmitters";
import { readCustomData, readLights, readRenderer, readTrails } from "./unityPrefab/output";
export { PrefabError, PrefabErrorKind } from "./unityPrefab/error";

const PARTICLE_RENDERER: int32 = 199;
const SERIALIZED_VERSION: int32 = 8;

// The system of the ParticleSystem component `ids[index]`, whose document is `document`.
function systemAsset(
	file: PrefabFile, document: int32, ids: Vec<string>, index: int32,
): Result<ParticleSystemAsset, PrefabError> {
	const ps: Place = file.placeOf(document, `ParticleSystem[${index}]`);
	const version: int32 = try ps.integer("serializedVersion");
	if (version != SERIALIZED_VERSION) {
		const kind = PrefabErrorKind.UnsupportedVersion;
		return Result.err(ps.errorAt("serializedVersion", kind, version.toString()));
	}
	const renderer: int32 | null = try file.componentOf(document, PARTICLE_RENDERER, ps.path);
	let a: ParticleSystemAsset = ParticleSystemAsset.defaults();
	try readMain(ps, file.hasRigidbody(), a.main);
	try readEmission(try ps.field("EmissionModule"), a.emission);
	try readShape(try ps.field("ShapeModule"), a.shape);
	try readVelocity(try ps.field("VelocityModule"), a.velocityOverLifetime);
	try readLimitVelocity(try ps.field("ClampVelocityModule"), a.limitVelocityOverLifetime);
	try readInheritVelocity(try ps.field("InheritVelocityModule"), a.inheritVelocity);
	try readLifetimeBySpeed(try ps.field("LifetimeByEmitterSpeedModule"), a.lifetimeByEmitterSpeed);
	try readForce(try ps.field("ForceModule"), a.forceOverLifetime);
	try readExternalForces(try ps.field("ExternalForcesModule"), a.externalForces);
	try readColor(try ps.field("ColorModule"), a.colorOverLifetime);
	try readColorBySpeed(try ps.field("ColorBySpeedModule"), a.colorBySpeed);
	try readSize(try ps.field("SizeModule"), a.sizeOverLifetime);
	try readSizeBySpeed(try ps.field("SizeBySpeedModule"), a.sizeBySpeed);
	try readRotation(try ps.field("RotationModule"), a.rotationOverLifetime);
	try readRotationBySpeed(try ps.field("RotationBySpeedModule"), a.rotationBySpeed);
	try readNoise(try ps.field("NoiseModule"), a.noise);
	try readTextureSheet(try ps.field("UVModule"), a.textureSheetAnimation);
	try readCollision(try ps.field("CollisionModule"), a.collision);
	try readTrigger(try ps.field("TriggerModule"), a.trigger);
	try readSubEmitters(try ps.field("SubModule"), ids, index, a.subEmitters);
	try readLights(try ps.field("LightsModule"), a.lights);
	try readTrails(try ps.field("TrailModule"), a.trails);
	try readCustomData(try ps.field("CustomDataModule"), a.customData);
	a.renderer.renderMode = RenderMode.None;
	if (renderer != null && file.documents[renderer].body != null) {
		const path: string = ps.path + ".ParticleSystemRenderer";
		try readRenderer(file.placeOf(renderer, path), a.renderer);
	}
	return Result.ok(a);
}

export function importUnityPrefab(text: string): Result<ParticleEffect, PrefabError> {
	const file: PrefabFile = try parsePrefab(text);
	const order: Vec<int32> = try systemsOf(file);
	let ids: Vec<string> = [];
	for (const document of order) { ids.push(file.documents[document].fileId); }
	let systems: Vec<ParticleSystemAsset> = [];
	for (let i = 0; i < (order.length as int32); i++) {
		systems.push(try systemAsset(file, order[i], ids, i));
	}
	return Result.ok({ systems });
}
