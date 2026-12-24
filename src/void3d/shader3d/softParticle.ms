import {
	Mat4x4f,
	Vec2f,
	Vec3f,
	Vec4f,
	builtin,
	clamp,
	cross,
	textureLoad,
	textureSample,
	vec2f,
	vec2i,
	vec4f,
} from "../../shader/std";
import { VertexBindings } from "./bindings";
import { straightTexel } from "./colour";
import { PARTICLE_CORNERS } from "./particle";
import { ParticleVisualAttributes, particleVisualPoint } from "./particleVisual";
import { BillboardBindings, BillboardKey, billboardShaded } from "./billboard";

// ParticleVisualVaryings with the corner's softDepthLine.
export struct SoftParticleVaryings {
	worldPosition: Vec3f;
	towardCamera: Vec3f;
	uv: Vec2f;
	instanceColor: Vec4f;
	depthLine: Vec4f;
	@builtin(position) clip: Vec4f;
}

export function softParticleVs(
	input: ParticleVisualAttributes, b: VertexBindings,
): SoftParticleVaryings {
	const corner = PARTICLE_CORNERS[input.index % 6];
	const world = particleVisualPoint(input, corner, b);
	const toward = cross(b.vertexParams.cameraRight.xyz, b.vertexParams.cameraUp.xyz);
	const clip = b.vertexParams.viewProj * vec4f(world, 1.0);
	return {
		worldPosition: world,
		towardCamera: toward,
		uv: vec2f(corner.x > 0.0 ? input.tile.z : input.tile.x,
			corner.y > 0.0 ? input.tile.y : input.tile.w),
		instanceColor: input.color,
		depthLine: softDepthLine(b.vertexParams.viewProj, clip, toward),
		clip: clip,
	};
}

export struct SoftParticleFragmentInput {
	worldPosition: Vec3f;
	towardCamera: Vec3f;
	uv: Vec2f;
	instanceColor: Vec4f;
	depthLine: Vec4f;
	@builtin(position) fragCoord: Vec4f;
}

// A point's clip z and w, then how much each grows per world unit away from the camera: `d` units
// behind it the NDC depth is (z + d * dz) / (w + d * dw), for a perspective and an orthographic
// camera, so a stored depth gives `d` with neither an inverse matrix nor the camera's planes.
export function softDepthLine(viewProj: Mat4x4f, clip: Vec4f, towardCamera: Vec3f): Vec4f {
	const deeper = viewProj * vec4f(-towardCamera, 0.0);
	return vec4f(clip.z, clip.w, deeper.z, deeper.w);
}

// URP's SoftParticles (ShaderLibrary/Particles.hlsl:104-120): 0 up to `near` world units in front
// of the scene, 1 from `near` + 1 / `inverseLength` on.
export function softParticleFade(
	line: Vec4f, sceneNdc: float32, near: float32, inverseLength: float32,
): float32 {
	const behind = (sceneNdc * line.y - line.x) / (line.z - sceneNdc * line.w);
	return clamp((behind - near) * inverseLength, 0.0, 1.0);
}

// The fade scales the alpha, and a premultiplied colour with it (URP's SOFT_PARTICLE_MUL_ALBEDO,
// Particles.hlsl:51-57).
export function softParticleFs(
	input: SoftParticleFragmentInput, b: BillboardBindings, key: BillboardKey,
): Vec4f {
	let texel = textureSample(b.billboardTexture, b.billboardSampler, input.uv);
	if (key.premultiplied) {
		texel = straightTexel(texel);
	}
	let pixel = b.billboardParams.billboardColor * texel * input.instanceColor;
	pixel = billboardShaded(pixel, input.worldPosition, input.towardCamera, input.fragCoord.xy, b);
	const fade = softParticleFade(
		input.depthLine, textureLoad(b.sceneDepth, vec2i(input.fragCoord.xy), 0).x,
		b.billboardParams.billboard.z, b.billboardParams.billboard.w,
	);
	pixel = vec4f(pixel.rgb, pixel.a * fade);
	if (key.premultiplied) {
		pixel = vec4f(pixel.rgb * pixel.a, pixel.a);
	}
	return pixel;
}
