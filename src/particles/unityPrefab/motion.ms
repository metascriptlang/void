import {
	ExternalForcesModule, ForceOverLifetimeModule, InheritVelocityMode, InheritVelocityModule,
	LifetimeByEmitterSpeedModule, LimitVelocityOverLifetimeModule, VelocityOverLifetimeModule,
} from "../asset";
import { PrefabError } from "./error";
import { Place } from "./place";
import { curve } from "./curves";
import { spaceOf } from "./emitter";

export function readVelocity(
	m: Place, ref velocity: VelocityOverLifetimeModule,
): Result<void, PrefabError> {
	velocity.enabled = try m.flag("enabled");
	velocity.x = try m.curve("x");
	velocity.y = try m.curve("y");
	velocity.z = try m.curve("z");
	velocity.space = spaceOf(try m.flag("inWorldSpace"));
	velocity.orbitalX = try m.curve("orbitalX");
	velocity.orbitalY = try m.curve("orbitalY");
	velocity.orbitalZ = try m.curve("orbitalZ");
	velocity.orbitalOffsetX = try m.curve("orbitalOffsetX");
	velocity.orbitalOffsetY = try m.curve("orbitalOffsetY");
	velocity.orbitalOffsetZ = try m.curve("orbitalOffsetZ");
	velocity.radial = try m.curve("radial");
	velocity.speedModifier = try m.curve("speedModifier");
	return Result.ok(null);
}

export function readLimitVelocity(
	m: Place, ref limit: LimitVelocityOverLifetimeModule,
): Result<void, PrefabError> {
	limit.enabled = try m.flag("enabled");
	limit.separateAxes = try m.flag("separateAxis");
	limit.limit = try m.curve("magnitude");
	limit.limitX = try m.curve("x");
	limit.limitY = try m.curve("y");
	limit.limitZ = try m.curve("z");
	limit.space = spaceOf(try m.flag("inWorldSpace"));
	limit.dampen = try m.number("dampen");
	limit.drag = try m.curve("drag");
	limit.multiplyDragByParticleSize = try m.flag("multiplyDragByParticleSize");
	limit.multiplyDragByParticleVelocity = try m.flag("multiplyDragByParticleVelocity");
	return Result.ok(null);
}

export function readInheritVelocity(
	m: Place, ref inherit: InheritVelocityModule,
): Result<void, PrefabError> {
	inherit.enabled = try m.flag("enabled");
	inherit.mode = (try m.oneOf("m_Mode", 2)) as InheritVelocityMode;
	inherit.curve = try m.curve("m_Curve");
	return Result.ok(null);
}

export function readLifetimeBySpeed(
	m: Place, ref lifetime: LifetimeByEmitterSpeedModule,
): Result<void, PrefabError> {
	lifetime.enabled = try m.flag("enabled");
	lifetime.curve = try m.curve("m_Curve");
	lifetime.range = try m.range("m_Range");
	return Result.ok(null);
}

export function readForce(m: Place, ref force: ForceOverLifetimeModule): Result<void, PrefabError> {
	force.enabled = try m.flag("enabled");
	force.x = try m.curve("x");
	force.y = try m.curve("y");
	force.z = try m.curve("z");
	force.space = spaceOf(try m.flag("inWorldSpace"));
	force.randomized = try m.flag("randomizePerFrame");
	return Result.ok(null);
}

export function readExternalForces(
	m: Place, ref external: ExternalForcesModule,
): Result<void, PrefabError> {
	external.enabled = try m.flag("enabled");
	external.multiplier = try m.curve("multiplierCurve");
	if ((try m.oneOf("influenceFilter", 3)) != 0) {
		return Result.err(m.unsupported("influenceFilter", "force field lists are references"));
	}
	external.influenceMask = try m.layerMask("influenceMask");
	return Result.ok(null);
}
