// URP's soft particles (com.unity.render-pipelines.universal ShaderLibrary/Particles.hlsl:104-120,
// Editor/ShaderGUI/ParticleGUI.cs:539-567) as a material of Program.SoftParticle: its block, with
// the fade where the particle nears the scene behind it.

import { registerStockRows } from "./stockRows";
import {
	BILLBOARD_UNIFORM_LENGTH,
	BILLBOARD_COLOR,
	BILLBOARD_LIGHT,
	SOFT_PARTICLE_NEAR,
	SOFT_PARTICLE_INVERSE_LENGTH,
} from "./materialBlock";
import { Rgba } from "./meshData";

export enum SoftParticleError {
	// The fade runs from `near` to `far` in front of the scene: 0 <= near < far. Unity clamps a
	// negative one to 0 and divides by zero where the two meet.
	FadeRange,
	// A distance or colour that is NaN or infinite.
	NonFinite,
}

const WHITE: Rgba = { red: 1.0, green: 1.0, blue: 1.0, alpha: 1.0 };

// The values of a SoftParticle material's block (BILLBOARD_UNIFORM_SLOT). `near` and `far` are the
// asset's renderer.softParticlesNear and softParticlesFar, in world units.
export function softParticleBlock(
	near: float32,
	far: float32,
	color: Rgba = WHITE,
	lit: boolean = false,
): Result<Vec<float32>, SoftParticleError> {
	registerStockRows(["softParticle", "softParticlePremultiplied"]);
	if (!Number.isFinite(near) || !Number.isFinite(far) || !Number.isFinite(color.red) ||
		!Number.isFinite(color.green) || !Number.isFinite(color.blue) ||
		!Number.isFinite(color.alpha)) {
		return Result.err(SoftParticleError.NonFinite);
	}
	const inverse: float32 = 1.0 / (far - near);
	if (near < 0.0 || far <= near || !Number.isFinite(inverse)) {
		return Result.err(SoftParticleError.FadeRange);
	}
	let block: Vec<float32> = new Array(BILLBOARD_UNIFORM_LENGTH);
	block[BILLBOARD_COLOR] = color.red;
	block[BILLBOARD_COLOR + 1] = color.green;
	block[BILLBOARD_COLOR + 2] = color.blue;
	block[BILLBOARD_COLOR + 3] = color.alpha;
	block[BILLBOARD_LIGHT] = lit ? 1.0 : 0.0;
	block[SOFT_PARTICLE_NEAR] = near;
	block[SOFT_PARTICLE_INVERSE_LENGTH] = inverse;
	return Result.ok(block);
}
