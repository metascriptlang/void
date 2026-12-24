// What a reflection asks of the surface it leaves: the world normal, encoded as `n * 0.5 + 0.5`,
// and in w the roughness pbrShade takes, above the 0 of a texel nothing drew on. Heaps writes both
// in its G-buffer (h3d/scene/pbr/Renderer.hx textures.normal and textures.pbr).
import { Vec3f, Vec4f, discard, max, normalize, textureSample, vec4f } from "../shader/std";
import {
	LitBindings,
	LitFragmentInput,
	LitKey,
	LitTexturedFragmentInput,
	faceOf,
	facingNormal,
	mappedNormal,
	materialOf,
	movedUv,
	parallaxStepsOf,
	parallaxUv,
	pbrOf,
	tintedSurface,
	uvMatrixOf,
	uvMotionOf,
} from "./shader3d";

function mirrorTexel(normal: Vec3f, roughness: float32): Vec4f {
	return vec4f(normal * 0.5 + 0.5, max(roughness, 0.01));
}

// A cutout's threshold is its block's, and a material that does not cut holds 0 there.
export function mirrorLitFs(input: LitFragmentInput, b: LitBindings, key: LitKey): Vec4f {
	const params = materialOf(b, key);
	if (tintedSurface(b, key, input.baseColor).a < params.w) {
		discard();
	}
	return mirrorTexel(
		facingNormal(normalize(input.worldNormal), params.z, input.frontFacing),
		pbrOf(b, key).y,
	);
}

export function mirrorLitTexturedFs(
	input: LitTexturedFragmentInput,
	b: LitBindings,
	key: LitKey,
): Vec4f {
	const params = materialOf(b, key);
	let uv = movedUv(
		input.surfaceUv,
		uvMatrixOf(b, key),
		uvMotionOf(b, key),
		b.frameParams.frame.x,
	);
	if (key.normalMap && key.parallax) {
		const view = normalize(b.frameParams.cameraPosition.xyz - input.worldPosition);
		uv = parallaxUv(
			b,
			uv,
			view,
			normalize(input.worldNormal),
			input.worldTangent,
			params.x,
			parallaxStepsOf(b, key),
		);
	}
	const alpha = textureSample(b.baseTexture, b.baseSampler, uv).a;
	let normal = facingNormal(normalize(input.worldNormal), params.z, input.frontFacing);
	if (key.normalMap) {
		const bent = textureSample(b.normalTexture, b.baseSampler, uv).rgb;
		normal = mappedNormal(
			normalize(input.worldNormal),
			input.worldTangent,
			faceOf(params.z, input.frontFacing),
			bent,
		);
	}
	let roughness = pbrOf(b, key).y;
	if (key.pbrMaps) {
		roughness = max(roughness * textureSample(b.metalRoughTexture, b.baseSampler, uv).g, 0.089);
	}
	if (tintedSurface(b, key, input.baseColor).a * alpha < params.w) {
		discard();
	}
	return mirrorTexel(normal, roughness);
}
