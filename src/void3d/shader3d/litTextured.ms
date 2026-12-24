import {
	Vec2f,
	Vec3f,
	Vec4f,
	builtin,
	discard,
	feature,
	hook,
	mix,
	normalize,
	textureSample,
	textureSampleBias,
	upperLeft3x3,
	vec3f,
	vec4f,
} from "../../shader/std";
import { LitBindings, LitKey, LitOutput, VertexBindings } from "./bindings";
import {
	LitFaded,
	LitShaded,
	SampleUv,
	SurfaceTexel,
	SurfaceUv,
	VertexUv,
	VertexWorld,
} from "./phases";
import {
	TexturedAttributes,
	handednessOf,
	instanceWorld,
	morphVertex,
	placedIn,
	skinNormal,
	skinWorld,
} from "./vertex";
import { colorTransformed, straightTexel, toneMapped } from "./colour";
import { faceOf, facingNormal, writtenAlpha } from "./materialFlags";
import {
	backUvMatrixOf,
	backUvOffsetOf,
	colorAddOf,
	colorMatrixOf,
	materialColorOf,
	materialOf,
	parallaxStepsOf,
	pbrOf,
	specularOf,
	tintedSurface,
	uvMatrixOf,
	uvMotionOf,
} from "./materialReaders";
import { backUv, flipbookBlend, flipbookUvs, movedUv, sinusUv } from "./surfaceUv";
import { mappedNormal, parallaxUv } from "./normalMap";
import { cubeMapped } from "./cubeMap";
import { colorKeyed } from "./effects";
import { fogged } from "./fog";
import { litShade, surfaceOf } from "./lighting";
import { pbrMapped, pbrShade } from "./pbrShade";

export struct LitTexturedVaryings {
	@feature(NORMAL_MAP) worldTangent: Vec4f;
	worldPosition: Vec3f;
	worldNormal: Vec3f;
	surfaceUv: Vec2f;
	@feature(OCCLUSION_UV_B) surfaceUvB: Vec2f;
	baseColor: Vec4f;
	@builtin(position) clip: Vec4f;
}

export struct LitTexturedFragmentInput {
	@feature(NORMAL_MAP) worldTangent: Vec4f;
	worldPosition: Vec3f;
	worldNormal: Vec3f;
	surfaceUv: Vec2f;
	@feature(OCCLUSION_UV_B) surfaceUvB: Vec2f;
	baseColor: Vec4f;
	@builtin(frontFacing) frontFacing: boolean;
	@builtin(position) fragCoord: Vec4f;
}

export function litTexturedVs(
	input: TexturedAttributes, b: VertexBindings, key: LitKey,
): LitTexturedVaryings {
	const vertexUv: VertexUv = { uv: input.uv };
	const surfaceUv = hook(vertexUv).uv;
	let matrix = instanceWorld(input.instanceRow0, input.instanceRow1, input.instanceRow2);
	let color = input.color * input.instanceColor;
	if (key.skinned) {
		matrix = skinWorld(b, key, input.instanceRow0, input.skinJoints, input.skinWeights);
		color = input.color;
	}
	let tangent = vec3f(0.0);
	if (key.normalMap) { tangent = input.tangent.xyz; }
	let placed: VertexWorld = {
		local: input.position,
		position: (matrix * vec4f(input.position, 1.0)).xyz,
		normal: skinNormal(matrix, input.normal),
	};
	if (key.morphed) {
		const shape = morphVertex(b, input.instanceColor.x, input.vertexIndex,
			{ position: input.position, normal: input.normal, tangent: tangent });
		placed = placedIn(matrix, shape);
		tangent = shape.tangent;
		color = input.color;
	}
	const moved = hook(placed);
	return {
		worldPosition: moved.position,
		worldNormal: moved.normal,
		worldTangent: vec4f(
			upperLeft3x3(matrix) * tangent, input.tangent.w * handednessOf(matrix),
		),
		surfaceUv: surfaceUv,
		surfaceUvB: input.uvB,
		baseColor: color,
		clip: b.vertexParams.viewProj * vec4f(moved.position, 1.0),
	};
}

// PENDING3D: material-saturation-only
export function litTexturedFs(
	input: LitTexturedFragmentInput,
	b: LitBindings,
	key: LitKey,
): LitOutput {
	const params = materialOf(b, key);
	let moved = input.surfaceUv;
	if (key.uvTransform || key.pbr) {
		const time = b.frameParams.frame.x;
		moved = movedUv(input.surfaceUv, uvMatrixOf(b, key), uvMotionOf(b, key), time);
	}
	const surfaceUv: SurfaceUv = { uv: moved };
	let uv = hook(surfaceUv).uv;
	if (key.normalMap && key.parallax) {
		const view = normalize(b.frameParams.cameraPosition.xyz - input.worldPosition);
		uv = parallaxUv(b, uv, view, normalize(input.worldNormal), input.worldTangent,
			materialOf(b, key).x, parallaxStepsOf(b, key));
	}
	const sampleUv: SampleUv = { baseUv: uv, nextUv: uv, blend: 0.0 };
	const sampled = hook(sampleUv);
	let texel = textureSample(b.baseTexture, b.baseSampler, sampled.baseUv);
	if (key.lodBias) {
		texel = textureSampleBias(b.baseTexture, b.baseSampler, sampled.baseUv,
			b.lodBiasMaterialParams.lodBias.x);
	}
	if (sampled.blend > 0.0) {
		texel = mix(texel, textureSample(b.baseTexture, b.baseSampler, sampled.nextUv),
			sampled.blend);
	}
	if (key.backTexture) {
		const backAt = backUv(input.surfaceUv, backUvMatrixOf(b, key), backUvOffsetOf(b, key));
		const backTexel = textureSample(b.backTexture, b.baseSampler, backAt);
		texel = input.frontFacing ? texel : backTexel;
	}
	const surfaceTexel: SurfaceTexel = { texel: texel, surfaceUv: input.surfaceUv, noise: 0.0 };
	const surface = hook(surfaceTexel);
	texel = surface.texel;
	const noise = surface.noise;
	if (key.premultiplied) {
		texel = straightTexel(texel);
	}
	const surfaceNormal = facingNormal(normalize(input.worldNormal), params.z, input.frontFacing);
	let n = surfaceNormal;
	if (key.normalMap) {
		let normalTexel = textureSample(b.normalTexture, b.baseSampler, uv).rgb;
		if (key.lodBias) {
			normalTexel = textureSampleBias(b.normalTexture, b.baseSampler, uv,
				b.lodBiasMaterialParams.lodBias.x).rgb;
		}
		const face = faceOf(params.z, input.frontFacing);
		n = mappedNormal(normalize(input.worldNormal), input.worldTangent, face, normalTexel);
	}
	let surfaceColor = tintedSurface(
		b, key, vec4f(input.baseColor.rgb * texel.rgb, input.baseColor.a * texel.a),
	);
	if (key.cubeMap) {
		surfaceColor = cubeMapped(b, key, surfaceColor, n, input.worldPosition);
	}
	if (key.colorTransform) {
		surfaceColor = colorTransformed(surfaceColor, colorMatrixOf(b, key), colorAddOf(b, key));
	}
	const shaped = surfaceOf(n, input.worldPosition, surfaceColor, b, key);
	let shaded = vec4f(0.0);
	if (key.pbr) {
		let pbrValues = pbrOf(b, key).xyz;
		if (key.pbrMaps) {
			let occlusionUv = uv;
			if (key.occlusionUvB) {
				occlusionUv = movedUv(input.surfaceUvB, uvMatrixOf(b, key), uvMotionOf(b, key),
					b.frameParams.frame.x);
			}
			pbrValues = pbrMapped(b, key, uv, occlusionUv);
		}
		let specular = specularOf(b, key);
		if (key.specularTexture) {
			specular = vec4f(
				specular.rgb * textureSample(b.specularTexture, b.reflectionSampler, uv).rgb,
				specular.w,
			);
		}
		shaded = pbrShade(shaped, surfaceNormal, input.fragCoord.xy, b, key, pbrValues,
			specular);
	} else {
		shaded = litShade(shaped, surfaceNormal, input.fragCoord.xy, b, key);
	}
	const litShaded: LitShaded = { color: shaded, uv: uv, noise: noise };
	const lit = hook(litShaded);
	shaded = lit.color;
	if (key.cutout) {
		if (shaded.a < params.w) {
			discard();
		}
	}
	const litFaded: LitFaded = { color: shaded, worldPosition: input.worldPosition };
	const faded = hook(litFaded);
	shaded = faded.color;
	const rgb = fogged(shaded.rgb, input.worldPosition, params.z, b, key);
	let color = vec4f(toneMapped(rgb, b.frameParams.frame), writtenAlpha(params.z, shaded.a));
	if (key.premultiplied) {
		color = vec4f(color.rgb * color.a, color.a);
	}
	return { color: color, normal: vec4f(shaped.normal * 0.5 + 0.5, 1.0) };
}

export function shadowLitTexturedFs(
	input: LitTexturedFragmentInput,
	b: LitBindings,
	key: LitKey,
): void {
	let texel = vec4f(1.0);
	if (key.cutout) {
		let uv = input.surfaceUv;
		if (key.uvTransform || key.pbr) {
			uv = movedUv(input.surfaceUv, uvMatrixOf(b, key), uvMotionOf(b, key),
				b.frameParams.frame.x);
			if (key.uvTransform) {
				uv = sinusUv(uv, b.movingMaterialParams.sinusDeform, b.frameParams.frame.x);
			}
		}
		let nextUv = uv;
		let blend: float32 = 0.0;
		if (key.uvTransform) {
			const grid = b.movingMaterialParams.flipbookGrid;
			const play = b.movingMaterialParams.flipbookPlay;
			if (grid.z > 0.0) {
				const time = b.frameParams.frame.x;
				const frames = flipbookUvs(uv, grid, play, time);
				uv = frames.xy;
				nextUv = frames.zw;
				blend = flipbookBlend(grid, play, time);
			}
		}
		texel = textureSample(b.baseTexture, b.baseSampler, uv);
		if (blend > 0.0) {
			texel = mix(texel, textureSample(b.baseTexture, b.baseSampler, nextUv), blend);
		}
	}
	const surfaceTexel: SurfaceTexel = { texel: texel, surfaceUv: input.surfaceUv, noise: 0.0 };
	const surface = hook(surfaceTexel);
	if (key.uvTransform) {
		if (colorKeyed(surface.texel, b.movingMaterialParams.colorKey)) {
			discard();
		}
	}
	if (key.cutout) {
		const tint = materialColorOf(b, key);
		if (input.baseColor.a * tint.a * surface.texel.a < materialOf(b, key).w) {
			discard();
		}
	}
}
