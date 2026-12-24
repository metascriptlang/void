import { Vec2f, Vec4f, binding, builtin, discard, feature, vec2f, vec4f } from "../../shader/std";
import { FrameParams } from "./sceneBlocks";
import { VertexBindings } from "./bindings";
import { toneMapped } from "./colour";

export const PARTICLE_CORNERS: Vec2f[6] = [
	vec2f(-0.5, -0.5), vec2f(0.5, -0.5), vec2f(0.5, 0.5),
	vec2f(-0.5, -0.5), vec2f(0.5, 0.5), vec2f(-0.5, 0.5),
];

export struct ParticleAttributes {
	root: Vec4f;
	color: Vec4f;
	@builtin(vertexIndex) index: uint32;
}

export struct ParticleVaryings {
	particleColor: Vec4f;
	@builtin(position) clip: Vec4f;
}

export struct ParticleFragmentInput {
	particleColor: Vec4f;
}

export struct ParticleBindings {
	@binding(6) frameParams: FrameParams;
}

export struct ParticleKey {
	@feature(CUTOUT) cutout: boolean;
}

export function particleVs(input: ParticleAttributes, b: VertexBindings): ParticleVaryings {
	const corner = PARTICLE_CORNERS[input.index % 6];
	const right = b.vertexParams.cameraRight.xyz;
	const up = b.vertexParams.cameraUp.xyz;
	const world = input.root.xyz + right * (corner.x * input.root.w) +
		up * (corner.y * input.root.w);
	return { particleColor: input.color, clip: b.vertexParams.viewProj * vec4f(world, 1.0) };
}

export function particleFs(
	input: ParticleFragmentInput, b: ParticleBindings, key: ParticleKey,
): Vec4f {
	const color = input.particleColor;
	if (key.cutout) {
		if (color.a < 0.5) {
			discard();
		}
	}
	return vec4f(toneMapped(color.rgb, b.frameParams.frame), color.a);
}
