import {
	Vec2f,
	Vec3f,
	Vec4f,
	builtin,
	discard,
	feature,
	hook,
	length,
	mix,
	normalize,
	textureSample,
	textureSampleBias,
	vec3f,
	vec4f,
} from "../../shader/std";
import { LitKey, LitOutput, UnlitBindings, VertexBindings } from "./bindings";
import { SurfaceTexel } from "./phases";
import {
	TexturedAttributes,
	instanceWorld,
	morphVertex,
	placedIn,
	skinNormal,
	skinWorld,
} from "./vertex";
import { colorTransformed, linearToSrgb, srgbToLinear, straightTexel, toneMapped } from "./colour";
import { facingNormal, writtenAlpha } from "./materialFlags";
import { materialColorOf, materialOf } from "./materialReaders";
import { backUv, flipbookBlend, flipbookUvs, movedUv, sinusUv } from "./surfaceUv";
import { cubeMapped } from "./cubeMap";
import { colorKeyed, dissolveEdgeOver, distanceFade } from "./effects";
import { dirShadowAt } from "./sunShadow";
import { fogged } from "./fog";

export struct UnlitTexturedVaryings {
	@feature(NORMAL_MRT, SHADOWED, CUBE_MAP) worldNormal: Vec3f;
	worldPosition: Vec3f;
	surfaceUv: Vec2f;
	baseColor: Vec4f;
	@builtin(position) clip: Vec4f;
}

export struct UnlitTexturedFragmentInput {
	@feature(NORMAL_MRT, SHADOWED, CUBE_MAP) worldNormal: Vec3f;
	worldPosition: Vec3f;
	surfaceUv: Vec2f;
	baseColor: Vec4f;
	@builtin(frontFacing) frontFacing: boolean;
}

export function unlitTexturedVs(
	input: TexturedAttributes,
	b: VertexBindings,
	key: LitKey,
): UnlitTexturedVaryings {
	if (key.morphed) {
		let matrix = instanceWorld(input.instanceRow0, input.instanceRow1, input.instanceRow2);
		if (key.skinned) {
			matrix = skinWorld(b, key, input.instanceRow0, input.skinJoints, input.skinWeights);
		}
		const placed = placedIn(matrix, morphVertex(b, input.instanceColor.x, input.vertexIndex,
			{ position: input.position, normal: input.normal, tangent: vec3f(0.0) }));
		return {
			clip: b.vertexParams.viewProj * vec4f(placed.position, 1.0),
			worldNormal: placed.normal,
			worldPosition: placed.position,
			surfaceUv: input.uv,
			baseColor: input.color,
		};
	} else if (key.skinned) {
		const matrix = skinWorld(b, key, input.instanceRow0, input.skinJoints, input.skinWeights);
		const world = matrix * vec4f(input.position, 1.0);
		return {
			clip: b.vertexParams.viewProj * world,
			worldNormal: skinNormal(matrix, input.normal),
			worldPosition: world.xyz,
			surfaceUv: input.uv,
			baseColor: input.color * input.instanceColor,
		};
	} else {
		const matrix = instanceWorld(input.instanceRow0, input.instanceRow1, input.instanceRow2);
		const world = matrix * vec4f(input.position, 1.0);
		return {
			clip: b.vertexParams.viewProj * world,
			worldNormal: skinNormal(matrix, input.normal),
			worldPosition: world.xyz,
			surfaceUv: input.uv,
			baseColor: input.color * input.instanceColor,
		};
	}
}

// The unlit surface: the vertex colour times the material colour times the texel, in linear light.
export function unlitShade(
	texel: Vec4f, baseColor: Vec4f, materialColor: Vec4f, shadow: float32,
): Vec4f {
	let surface = srgbToLinear(baseColor.rgb) * srgbToLinear(materialColor.rgb);
	surface = surface * srgbToLinear(texel.rgb) * shadow;
	return vec4f(linearToSrgb(surface), baseColor.a * materialColor.a * texel.a);
}

// Read for the normal target, a shadow and a cube map.
function unlitNormal(input: UnlitTexturedFragmentInput, params: Vec4f): Vec3f {
	return facingNormal(normalize(input.worldNormal), params.z, input.frontFacing);
}

export function unlitTexturedFs(
	input: UnlitTexturedFragmentInput,
	b: UnlitBindings,
	key: LitKey,
): LitOutput {
	const params = materialOf(b, key);
	let uv = input.surfaceUv;
	if (key.uvTransform) {
		const matrix = b.movingUnlitMaterialParams.uvMatrix;
		const motion = b.movingUnlitMaterialParams.uvMotion;
		uv = movedUv(input.surfaceUv, matrix, motion, b.frameParams.frame.x);
		uv = sinusUv(uv, b.movingUnlitMaterialParams.sinusDeform, b.frameParams.frame.x);
	}
	let baseUv = uv;
	let nextUv = uv;
	let blend: float32 = 0.0;
	if (key.uvTransform) {
		const grid = b.movingUnlitMaterialParams.flipbookGrid;
		const play = b.movingUnlitMaterialParams.flipbookPlay;
		if (grid.z > 0.0) {
			const time = b.frameParams.frame.x;
			const frames = flipbookUvs(uv, grid, play, time);
			baseUv = frames.xy;
			nextUv = frames.zw;
			blend = flipbookBlend(grid, play, time);
		}
	}
	let texel = textureSample(b.baseTexture, b.baseSampler, baseUv);
	if (key.lodBias) {
		texel = textureSampleBias(b.baseTexture, b.baseSampler, baseUv,
			b.lodBiasUnlitMaterialParams.lodBias.x);
	}
	if (blend > 0.0) {
		texel = mix(texel, textureSample(b.baseTexture, b.baseSampler, nextUv), blend);
	}
	if (key.backTexture) {
		const backMatrix = b.movingUnlitMaterialParams.backUvMatrix;
		const backOffset = b.movingUnlitMaterialParams.backUvOffset;
		const backAt = backUv(input.surfaceUv, backMatrix, backOffset);
		const backTexel = textureSample(b.backTexture, b.baseSampler, backAt);
		texel = input.frontFacing ? texel : backTexel;
	}
	const surfaceTexel: SurfaceTexel = { texel: texel, surfaceUv: input.surfaceUv, noise: 0.0 };
	texel = hook(surfaceTexel).texel;
	if (key.uvTransform) {
		if (colorKeyed(texel, b.movingUnlitMaterialParams.colorKey)) {
			discard();
		}
	}
	let noise: float32 = 0.0;
	if (key.dissolve) {
		noise = textureSample(b.dissolveTexture, b.dissolveSampler, input.surfaceUv).x;
		if (noise < b.movingUnlitMaterialParams.dissolve.x) {
			discard();
		}
	}
	if (key.premultiplied) {
		texel = straightTexel(texel);
	}
	if (key.cubeMap) {
		texel = cubeMapped(b, key, texel, unlitNormal(input, params), input.worldPosition);
	}
	let shadow: float32 = 1.0;
	if (key.shadowed) {
		shadow = dirShadowAt(input.worldPosition, unlitNormal(input, params), b, key);
	}
	let shaded = unlitShade(texel, input.baseColor, materialColorOf(b, key), shadow);
	if (key.colorTransform) {
		shaded = colorTransformed(shaded, b.colorTransformUnlitMaterialParams.colorMatrix,
			b.colorTransformUnlitMaterialParams.colorAdd);
	}
	if (key.dissolve) {
		const edge = b.movingUnlitMaterialParams.dissolveEdge;
		shaded = dissolveEdgeOver(shaded, noise, b.movingUnlitMaterialParams.dissolve, edge);
	}
	if (key.cutout) {
		if (shaded.a < params.w) {
			discard();
		}
	}
	if (key.uvTransform) {
		const eye = b.frameParams.cameraPosition.xyz;
		const range = b.movingUnlitMaterialParams.distanceFade;
		const fade = distanceFade(length(input.worldPosition - eye), range);
		shaded = vec4f(shaded.rgb, shaded.a * fade);
	}
	const rgb = fogged(shaded.rgb, input.worldPosition, params.z, b, key);
	let color = vec4f(toneMapped(rgb, b.frameParams.frame), writtenAlpha(params.z, shaded.a));
	if (key.premultiplied) {
		color = vec4f(color.rgb * color.a, color.a);
	}
	return {
		color: color,
		normal: vec4f(unlitNormal(input, params) * 0.5 + 0.5, 1.0),
	};
}

export function shadowUnlitTexturedFs(
	input: UnlitTexturedFragmentInput,
	b: UnlitBindings,
	key: LitKey,
): void {
	if (key.dissolve) {
		const noise = textureSample(b.dissolveTexture, b.dissolveSampler, input.surfaceUv).x;
		if (noise < b.movingUnlitMaterialParams.dissolve.x) {
			discard();
		}
	}
	let texel = vec4f(1.0);
	if (key.cutout) {
		let uv = input.surfaceUv;
		if (key.uvTransform) {
			const matrix = b.movingUnlitMaterialParams.uvMatrix;
			const motion = b.movingUnlitMaterialParams.uvMotion;
			uv = movedUv(input.surfaceUv, matrix, motion, b.frameParams.frame.x);
			uv = sinusUv(uv, b.movingUnlitMaterialParams.sinusDeform, b.frameParams.frame.x);
		}
		let nextUv = uv;
		let blend: float32 = 0.0;
		if (key.uvTransform) {
			const grid = b.movingUnlitMaterialParams.flipbookGrid;
			const play = b.movingUnlitMaterialParams.flipbookPlay;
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
		if (colorKeyed(surface.texel, b.movingUnlitMaterialParams.colorKey)) {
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
