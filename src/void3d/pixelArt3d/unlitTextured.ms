import {
	Vec2f,
	Vec3f,
	Vec4f,
	builtin,
	discard,
	feature,
	length,
	mix,
	normalize,
	textureSample,
	vec3f,
	vec4f,
} from "../../shader/std";
import {
	LitKey,
	TexturedAttributes,
	UnlitBindings,
	VertexBindings,
	backUv,
	colorKeyed,
	colorTransformed,
	cubeMapped,
	dirShadowAt,
	dissolveEdgeOver,
	distanceFade,
	facingNormal,
	flipbookBlend,
	flipbookUvs,
	instanceWorld,
	materialColorOf,
	materialOf,
	morphVertex,
	movedUv,
	placedIn,
	sinusUv,
	skinNormal,
	skinWorld,
	straightTexel,
	toneMapped,
	unlitShade,
	writtenAlpha,
} from "../shader3d";
import { PixelArtOutput } from "./output";

export struct PixelArtUnlitTexturedVaryings {
	worldNormal: Vec3f;
	@feature(UV_TRANSFORM, SHADOWED, CUBE_MAP) worldPosition: Vec3f;
	surfaceUv: Vec2f;
	baseColor: Vec4f;
	depth01: float32;
	@builtin(position) clip: Vec4f;
}

export struct PixelArtUnlitTexturedFragmentInput {
	worldNormal: Vec3f;
	@feature(UV_TRANSFORM, SHADOWED, CUBE_MAP) worldPosition: Vec3f;
	surfaceUv: Vec2f;
	baseColor: Vec4f;
	depth01: float32;
	@builtin(frontFacing) frontFacing: boolean;
}

export function pixelArtUnlitTexturedVs(
	input: TexturedAttributes,
	b: VertexBindings,
	key: LitKey,
): PixelArtUnlitTexturedVaryings {
	if (key.morphed) {
		let matrix = instanceWorld(input.instanceRow0, input.instanceRow1, input.instanceRow2);
		if (key.skinned) {
			matrix = skinWorld(b, key, input.instanceRow0, input.skinJoints, input.skinWeights);
		}
		const placed = placedIn(matrix, morphVertex(b, input.instanceColor.x, input.vertexIndex,
			{ position: input.position, normal: input.normal, tangent: vec3f(0.0) }));
		const clip = b.vertexParams.viewProj * vec4f(placed.position, 1.0);
		return {
			worldNormal: placed.normal,
			worldPosition: placed.position,
			surfaceUv: input.uv,
			baseColor: input.color,
			depth01: clip.z,
			clip: clip,
		};
	} else if (key.skinned) {
		const matrix = skinWorld(b, key, input.instanceRow0, input.skinJoints, input.skinWeights);
		const world = matrix * vec4f(input.position, 1.0);
		const clip = b.vertexParams.viewProj * world;
		return {
			worldNormal: skinNormal(matrix, input.normal),
			worldPosition: world.xyz,
			surfaceUv: input.uv,
			baseColor: input.color,
			depth01: clip.z,
			clip: clip,
		};
	} else {
		const matrix = instanceWorld(input.instanceRow0, input.instanceRow1, input.instanceRow2);
		const world = matrix * vec4f(input.position, 1.0);
		const clip = b.vertexParams.viewProj * world;
		return {
			worldNormal: skinNormal(matrix, input.normal),
			worldPosition: world.xyz,
			surfaceUv: input.uv,
			baseColor: input.color * input.instanceColor,
			depth01: clip.z,
			clip: clip,
		};
	}
}

export function pixelArtUnlitTexturedFs(
	input: PixelArtUnlitTexturedFragmentInput,
	b: UnlitBindings,
	key: LitKey,
): PixelArtOutput {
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
	const n = facingNormal(normalize(input.worldNormal), params.z, input.frontFacing);
	if (key.cubeMap) {
		texel = cubeMapped(b, key, texel, n, input.worldPosition);
	}
	let shadow: float32 = 1.0;
	if (key.shadowed) {
		shadow = dirShadowAt(input.worldPosition, n, b, key);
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
	let color = vec4f(
		toneMapped(shaded.rgb, b.frameParams.frame), writtenAlpha(params.z, shaded.a),
	);
	if (key.premultiplied) {
		color = vec4f(color.rgb * color.a, color.a);
	}
	return { color: color, normal: vec4f(n * 0.5 + 0.5, input.depth01),
		coverage: vec4f(1.0) };
}
