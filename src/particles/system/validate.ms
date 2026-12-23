import {
	ParticleSystemAsset, RenderMode, RendererModule, MeshDistribution, MAX_MESHES,
	TextureSheetTimeMode, CustomDataMode, CustomDataStream, Range, TrailMode, MainModule,
	TextureSheetAnimationModule,
} from "../asset";
import { MinMaxGradient } from "../curve";
import { validate } from "../shape";
import { particleModuleCount } from "../particleModule";
import { PARTICLE_COLUMNS, COLUMN_PAD } from "../columns";

export const MAX_TRIGGER_COLLIDERS: int32 = 32;

export enum ParticleSystemError {
	InvalidCurve,
	InvalidGradient,
	InvalidShape,
	NoCapacity,
	NonPositiveDuration,
	PrewarmNeedsLoop,
	PrewarmWithDelay,
	EmptyRange,
	EndlessBurst,
	NoTiles,
	NonFiniteStep,
	TooManyTriggerColliders,
	// Sub-emitter children splitting their parent's ribbon: not drawn yet.
	SplitSubEmitterRibbons,
	// Mesh render mode: no meshes, more than MAX_MESHES, a weight that is negative or not a
	// number, or weights that are all zero under NonUniformRandom.
	NoMeshes,
	TooManyMeshes,
	InvalidMeshWeight,
	ZeroMeshWeights,
	// EmissionModule.phaseRandomness outside 0 to 1, where jittered spawns would leave their order.
	PhaseRandomnessOutOfRange,
	// TurbulenceModule.noiseStrength of 0 or less, where Godot's direction is a normalized zero.
	TurbulenceWithoutStrength,
	// simTarget Gpu on a device or build with no compute (simTarget.ms).
	GpuTargetWithoutCompute,
	// simTarget Gpu for an asset with a part the GPU target does not run; gpuSimGap names it.
	GpuTargetCannotRun,
	// The CPU target for an asset with a part only the GPU runs; cpuSimGap (collision.ms) names it.
	CpuTargetCannotRun,
	// A module or the shape reads vectorField or distanceField, and the app placed no texture
	// there, or one whose texels do not fill it; or the shape is a mesh and placeSpawnMesh gave
	// none.
	MissingVolume,
	// asset.modules names a number no particleModule declared.
	UnknownModule,
}

function okRange(enabled: boolean, range: Range): boolean {
	return !enabled || range.max > range.min;
}

function gradientOk(value: MinMaxGradient): boolean {
	return value.validate().ok;
}

function streamOk(stream: CustomDataStream): boolean {
	return stream.mode != CustomDataMode.Color || gradientOk(stream.color);
}

function validateMeshes(renderer: Borrow<RendererModule>): Result<int32, ParticleSystemError> {
	if (renderer.renderMode != RenderMode.Mesh) { return Result.ok(1); }
	if (renderer.meshCount <= 0) { return Result.err(ParticleSystemError.NoMeshes); }
	if (renderer.meshCount > MAX_MESHES) { return Result.err(ParticleSystemError.TooManyMeshes); }
	let total: float32 = 0.0;
	for (let k = 0; k < renderer.meshCount; k++) {
		const weight: float32 = renderer.meshWeights[k];
		if (!Number.isFinite(weight) || weight < 0.0) {
			return Result.err(ParticleSystemError.InvalidMeshWeight);
		}
		total = total + weight;
	}
	if (renderer.meshDistribution == MeshDistribution.NonUniformRandom && !(total > 0.0)) {
		return Result.err(ParticleSystemError.ZeroMeshWeights);
	}
	return Result.ok(1);
}

// Refuses an asset the simulation cannot run as authored: Unity's editor rules, ranges a
// by-speed module divides by, and a burst that would fire every instant forever.
export function validateAsset(asset: ParticleSystemAsset): Result<int32, ParticleSystemError> {
	const m: Borrow<MainModule> = asset.main;
	if (!(m.duration > 0.0)) { return Result.err(ParticleSystemError.NonPositiveDuration); }
	if (m.maxParticles <= 0 || m.maxParticles > 2147483647 / PARTICLE_COLUMNS - COLUMN_PAD) {
		return Result.err(ParticleSystemError.NoCapacity);
	}
	if (m.prewarm && !m.loop) { return Result.err(ParticleSystemError.PrewarmNeedsLoop); }
	if (m.prewarm && !(m.startDelay.scalar == 0.0 && m.startDelay.minScalar == 0.0)) {
		return Result.err(ParticleSystemError.PrewarmWithDelay);
	}
	if (!asset.shape.validate().ok) { return Result.err(ParticleSystemError.InvalidShape); }
	const jitter: float32 = asset.emission.phaseRandomness;
	if (!(jitter >= 0.0 && jitter <= 1.0)) {
		return Result.err(ParticleSystemError.PhaseRandomnessOutOfRange);
	}
	if (asset.turbulence.enabled && !(asset.turbulence.noiseStrength > 0.0)) {
		return Result.err(ParticleSystemError.TurbulenceWithoutStrength);
	}
	for (const burst of asset.emission.bursts) {
		if (burst.cycleCount != 1 && !(burst.repeatInterval > 0.0)) {
			return Result.err(ParticleSystemError.EndlessBurst);
		}
	}
	const rangesOk: boolean =
		okRange(asset.lifetimeByEmitterSpeed.enabled, asset.lifetimeByEmitterSpeed.range)
		&& okRange(asset.colorBySpeed.enabled, asset.colorBySpeed.range)
		&& okRange(asset.sizeBySpeed.enabled, asset.sizeBySpeed.range)
		&& okRange(asset.rotationBySpeed.enabled, asset.rotationBySpeed.range)
		&& okRange(asset.textureSheetAnimation.enabled
			&& asset.textureSheetAnimation.timeMode == TextureSheetTimeMode.Speed,
			asset.textureSheetAnimation.speedRange);
	if (!rangesOk) { return Result.err(ParticleSystemError.EmptyRange); }
	if (asset.trigger.enabled
		&& (asset.trigger.colliders.length as int32) > MAX_TRIGGER_COLLIDERS) {
		return Result.err(ParticleSystemError.TooManyTriggerColliders);
	}
	for (const use of asset.modules) {
		if (use.module < 0 || use.module >= particleModuleCount()) {
			return Result.err(ParticleSystemError.UnknownModule);
		}
	}
	const sheet: Borrow<TextureSheetAnimationModule> = asset.textureSheetAnimation;
	if (sheet.enabled && (sheet.numTilesX <= 0 || sheet.numTilesY <= 0)) {
		return Result.err(ParticleSystemError.NoTiles);
	}
	const gradientsOk: boolean = gradientOk(m.startColor)
		&& gradientOk(asset.colorOverLifetime.color)
		&& gradientOk(asset.trails.colorOverLifetime) && gradientOk(asset.trails.colorOverTrail)
		&& gradientOk(asset.colorBySpeed.color) && streamOk(asset.customData.first)
		&& streamOk(asset.customData.second);
	if (!gradientsOk) { return Result.err(ParticleSystemError.InvalidGradient); }
	if (asset.trails.enabled && asset.trails.mode == TrailMode.Ribbon
		&& asset.trails.splitSubEmitterRibbons) {
		return Result.err(ParticleSystemError.SplitSubEmitterRibbons);
	}
	const meshes = validateMeshes(asset.renderer);
	if (!meshes.ok) { return meshes; }
	return Result.ok(1);
}
