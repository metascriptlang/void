// The asset's animatable values compiled once at create, so a step evaluates segments and never
// re-validates keys (docs/PARTICLES.md: Heaps' split of authored state from the simulation).

import { CompiledMinMaxCurve, CurveError, compile } from "./curve";
import { ParticleSystemAsset, MainModule, NoiseModule, TextureSheetAnimationModule } from "./asset";

export struct CompiledCurves {
	startDelay: CompiledMinMaxCurve;
	startLifetime: CompiledMinMaxCurve;
	startSpeed: CompiledMinMaxCurve;
	startSizeX: CompiledMinMaxCurve;
	startSizeY: CompiledMinMaxCurve;
	startSizeZ: CompiledMinMaxCurve;
	startRotationX: CompiledMinMaxCurve;
	startRotationY: CompiledMinMaxCurve;
	startRotationZ: CompiledMinMaxCurve;
	gravityModifier: CompiledMinMaxCurve;
	rateOverTime: CompiledMinMaxCurve;
	rateOverDistance: CompiledMinMaxCurve;
	burstCounts: Vec<CompiledMinMaxCurve>;
	arcSpeed: CompiledMinMaxCurve;
	radiusSpeed: CompiledMinMaxCurve;
	velocityX: CompiledMinMaxCurve;
	velocityY: CompiledMinMaxCurve;
	velocityZ: CompiledMinMaxCurve;
	orbitalX: CompiledMinMaxCurve;
	orbitalY: CompiledMinMaxCurve;
	orbitalZ: CompiledMinMaxCurve;
	orbitalOffsetX: CompiledMinMaxCurve;
	orbitalOffsetY: CompiledMinMaxCurve;
	orbitalOffsetZ: CompiledMinMaxCurve;
	radial: CompiledMinMaxCurve;
	speedModifier: CompiledMinMaxCurve;
	limit: CompiledMinMaxCurve;
	limitX: CompiledMinMaxCurve;
	limitY: CompiledMinMaxCurve;
	limitZ: CompiledMinMaxCurve;
	drag: CompiledMinMaxCurve;
	inheritVelocity: CompiledMinMaxCurve;
	lifetimeByEmitterSpeed: CompiledMinMaxCurve;
	forceX: CompiledMinMaxCurve;
	forceY: CompiledMinMaxCurve;
	forceZ: CompiledMinMaxCurve;
	externalMultiplier: CompiledMinMaxCurve;
	sizeX: CompiledMinMaxCurve;
	sizeY: CompiledMinMaxCurve;
	sizeZ: CompiledMinMaxCurve;
	sizeBySpeedX: CompiledMinMaxCurve;
	sizeBySpeedY: CompiledMinMaxCurve;
	sizeBySpeedZ: CompiledMinMaxCurve;
	rotationX: CompiledMinMaxCurve;
	rotationY: CompiledMinMaxCurve;
	rotationZ: CompiledMinMaxCurve;
	rotationBySpeedX: CompiledMinMaxCurve;
	rotationBySpeedY: CompiledMinMaxCurve;
	rotationBySpeedZ: CompiledMinMaxCurve;
	noiseStrengthX: CompiledMinMaxCurve;
	noiseStrengthY: CompiledMinMaxCurve;
	noiseStrengthZ: CompiledMinMaxCurve;
	noiseScroll: CompiledMinMaxCurve;
	noiseRemapX: CompiledMinMaxCurve;
	noiseRemapY: CompiledMinMaxCurve;
	noiseRemapZ: CompiledMinMaxCurve;
	noisePosition: CompiledMinMaxCurve;
	noiseRotation: CompiledMinMaxCurve;
	noiseSize: CompiledMinMaxCurve;
	turbulenceInfluence: CompiledMinMaxCurve;
	linearAcceleration: CompiledMinMaxCurve;
	radialAcceleration: CompiledMinMaxCurve;
	tangentialAcceleration: CompiledMinMaxCurve;
	collisionDampen: CompiledMinMaxCurve;
	collisionBounce: CompiledMinMaxCurve;
	collisionLifetimeLoss: CompiledMinMaxCurve;
	frameOverTime: CompiledMinMaxCurve;
	startFrame: CompiledMinMaxCurve;
	lightRange: CompiledMinMaxCurve;
	trailLifetime: CompiledMinMaxCurve;
	trailWidth: CompiledMinMaxCurve;
	lightIntensity: CompiledMinMaxCurve;
	custom1X: CompiledMinMaxCurve;
	custom1Y: CompiledMinMaxCurve;
	custom1Z: CompiledMinMaxCurve;
	custom1W: CompiledMinMaxCurve;
	custom2X: CompiledMinMaxCurve;
	custom2Y: CompiledMinMaxCurve;
	custom2Z: CompiledMinMaxCurve;
	custom2W: CompiledMinMaxCurve;
}

export function compileCurves(
	asset: Borrow<ParticleSystemAsset>,
): Result<CompiledCurves, CurveError> {
	const m: Borrow<MainModule> = asset.main;
	const v = asset.velocityOverLifetime;
	const l = asset.limitVelocityOverLifetime;
	const n: Borrow<NoiseModule> = asset.noise;
	const sheet: Borrow<TextureSheetAnimationModule> = asset.textureSheetAnimation;
	const cd = asset.customData;
	let bursts: Vec<CompiledMinMaxCurve> = [];
	for (const burst of asset.emission.bursts) { bursts.push(try burst.count.compile()); }
	return Result.ok({
		startDelay: try m.startDelay.compile(),
		startLifetime: try m.startLifetime.compile(),
		startSpeed: try m.startSpeed.compile(),
		startSizeX: try m.startSizeX.compile(),
		startSizeY: try m.startSizeY.compile(),
		startSizeZ: try m.startSizeZ.compile(),
		startRotationX: try m.startRotationX.compile(),
		startRotationY: try m.startRotationY.compile(),
		startRotationZ: try m.startRotationZ.compile(),
		gravityModifier: try m.gravityModifier.compile(),
		rateOverTime: try asset.emission.rateOverTime.compile(),
		rateOverDistance: try asset.emission.rateOverDistance.compile(),
		burstCounts: bursts,
		arcSpeed: try asset.shape.arcSpeed.compile(),
		radiusSpeed: try asset.shape.radiusSpeed.compile(),
		velocityX: try v.x.compile(),
		velocityY: try v.y.compile(),
		velocityZ: try v.z.compile(),
		orbitalX: try v.orbitalX.compile(),
		orbitalY: try v.orbitalY.compile(),
		orbitalZ: try v.orbitalZ.compile(),
		orbitalOffsetX: try v.orbitalOffsetX.compile(),
		orbitalOffsetY: try v.orbitalOffsetY.compile(),
		orbitalOffsetZ: try v.orbitalOffsetZ.compile(),
		radial: try v.radial.compile(),
		speedModifier: try v.speedModifier.compile(),
		limit: try l.limit.compile(),
		limitX: try l.limitX.compile(),
		limitY: try l.limitY.compile(),
		limitZ: try l.limitZ.compile(),
		drag: try l.drag.compile(),
		inheritVelocity: try asset.inheritVelocity.curve.compile(),
		lifetimeByEmitterSpeed: try asset.lifetimeByEmitterSpeed.curve.compile(),
		forceX: try asset.forceOverLifetime.x.compile(),
		forceY: try asset.forceOverLifetime.y.compile(),
		forceZ: try asset.forceOverLifetime.z.compile(),
		externalMultiplier: try asset.externalForces.multiplier.compile(),
		sizeX: try asset.sizeOverLifetime.x.compile(),
		sizeY: try asset.sizeOverLifetime.y.compile(),
		sizeZ: try asset.sizeOverLifetime.z.compile(),
		sizeBySpeedX: try asset.sizeBySpeed.x.compile(),
		sizeBySpeedY: try asset.sizeBySpeed.y.compile(),
		sizeBySpeedZ: try asset.sizeBySpeed.z.compile(),
		rotationX: try asset.rotationOverLifetime.x.compile(),
		rotationY: try asset.rotationOverLifetime.y.compile(),
		rotationZ: try asset.rotationOverLifetime.z.compile(),
		rotationBySpeedX: try asset.rotationBySpeed.x.compile(),
		rotationBySpeedY: try asset.rotationBySpeed.y.compile(),
		rotationBySpeedZ: try asset.rotationBySpeed.z.compile(),
		noiseStrengthX: try n.strengthX.compile(),
		noiseStrengthY: try n.strengthY.compile(),
		noiseStrengthZ: try n.strengthZ.compile(),
		noiseScroll: try n.scrollSpeed.compile(),
		noiseRemapX: try n.remapX.compile(),
		noiseRemapY: try n.remapY.compile(),
		noiseRemapZ: try n.remapZ.compile(),
		noisePosition: try n.positionAmount.compile(),
		noiseRotation: try n.rotationAmount.compile(),
		noiseSize: try n.sizeAmount.compile(),
		turbulenceInfluence: try asset.turbulence.influence.compile(),
		linearAcceleration: try asset.accelerations.linear.compile(),
		radialAcceleration: try asset.accelerations.radial.compile(),
		tangentialAcceleration: try asset.accelerations.tangential.compile(),
		collisionDampen: try asset.collision.dampen.compile(),
		collisionBounce: try asset.collision.bounce.compile(),
		collisionLifetimeLoss: try asset.collision.lifetimeLoss.compile(),
		frameOverTime: try sheet.frameOverTime.compile(),
		startFrame: try sheet.startFrame.compile(),
		lightRange: try asset.lights.range.compile(),
		trailLifetime: try asset.trails.lifetime.compile(),
		trailWidth: try asset.trails.widthOverTrail.compile(),
		lightIntensity: try asset.lights.intensity.compile(),
		custom1X: try cd.first.x.compile(),
		custom1Y: try cd.first.y.compile(),
		custom1Z: try cd.first.z.compile(),
		custom1W: try cd.first.w.compile(),
		custom2X: try cd.second.x.compile(),
		custom2Y: try cd.second.y.compile(),
		custom2Z: try cd.second.z.compile(),
		custom2W: try cd.second.w.compile(),
	});
}
