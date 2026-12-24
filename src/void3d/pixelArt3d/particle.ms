import { Vec4f, builtin, discard, vec4f } from "../../shader/std";
import {
	PARTICLE_CORNERS,
	ParticleAttributes,
	ParticleBindings,
	ParticleKey,
	VertexBindings,
	toneMapped,
} from "../shader3d";
import { PixelArtOutput } from "./output";

export struct PixelArtParticleVaryings {
	particleColor: Vec4f;
	depth01: float32;
	@builtin(position) clip: Vec4f;
}

export struct PixelArtParticleFragmentInput {
	particleColor: Vec4f;
	depth01: float32;
}

export function pixelArtParticleVs(
	input: ParticleAttributes, b: VertexBindings,
): PixelArtParticleVaryings {
	const corner = PARTICLE_CORNERS[input.index % 6];
	const right = b.vertexParams.cameraRight.xyz;
	const up = b.vertexParams.cameraUp.xyz;
	const world = input.root.xyz + right * (corner.x * input.root.w) +
		up * (corner.y * input.root.w);
	const clip = b.vertexParams.viewProj * vec4f(world, 1.0);
	return { particleColor: input.color, depth01: clip.z, clip: clip };
}

export function pixelArtParticleFs(
	input: PixelArtParticleFragmentInput,
	b: ParticleBindings,
	key: ParticleKey,
): PixelArtOutput {
	let color = input.particleColor;
	if (key.cutout) {
		if (color.a < 0.5) {
			discard();
		}
		color = vec4f(color.rgb, 0.0);
	}
	return {
		color: vec4f(toneMapped(color.rgb, b.frameParams.frame), color.a),
		normal: vec4f(0.5, 1.0, 0.5, input.depth01),
		coverage: vec4f(1.0),
	};
}
