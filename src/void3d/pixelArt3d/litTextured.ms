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
	upperLeft3x3,
	vec3f,
	vec4f,
} from "../../shader/std";
import {
	LitBindings,
	LitKey,
	TexturedAttributes,
	VertexBindings,
	VertexWorld,
	backUv,
	backUvMatrixOf,
	backUvOffsetOf,
	colorAddOf,
	colorKeyOf,
	colorKeyed,
	colorMatrixOf,
	colorTransformed,
	cubeMapped,
	dissolveEdgeOf,
	dissolveEdgeOver,
	dissolveOf,
	distanceFade,
	distanceFadeOf,
	emissiveOf,
	emittedOver,
	faceOf,
	facingNormal,
	flipbookBlend,
	flipbookGridOf,
	flipbookPlayOf,
	flipbookUvs,
	handednessOf,
	instanceWorld,
	mappedNormal,
	materialOf,
	morphVertex,
	movedUv,
	placedIn,
	sinusDeformOf,
	sinusUv,
	skinNormal,
	skinWorld,
	straightTexel,
	surfaceOf,
	tintedSurface,
	toneMapped,
	uvMatrixOf,
	uvMotionOf,
	writtenAlpha,
} from "../shader3d";
import { PixelArtOutput } from "./output";
import { toonShade } from "./toon";

export struct PixelArtLitTexturedVaryings {
	@feature(NORMAL_MAP) worldTangent: Vec4f;
	worldPosition: Vec3f;
	worldNormal: Vec3f;
	surfaceUv: Vec2f;
	baseColor: Vec4f;
	depth01: float32;
	@builtin(position) clip: Vec4f;
}

export struct PixelArtLitTexturedFragmentInput {
	@feature(NORMAL_MAP) worldTangent: Vec4f;
	worldPosition: Vec3f;
	worldNormal: Vec3f;
	surfaceUv: Vec2f;
	baseColor: Vec4f;
	depth01: float32;
	@builtin(frontFacing) frontFacing: boolean;
	@builtin(position) fragCoord: Vec4f;
}

export function pixelArtLitTexturedVs(
	input: TexturedAttributes,
	b: VertexBindings,
	key: LitKey,
): PixelArtLitTexturedVaryings {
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
	const clip = b.vertexParams.viewProj * vec4f(moved.position, 1.0);
	return {
		worldPosition: moved.position,
		worldNormal: moved.normal,
		worldTangent: vec4f(
			upperLeft3x3(matrix) * tangent, input.tangent.w * handednessOf(matrix),
		),
		surfaceUv: input.uv,
		baseColor: color,
		depth01: clip.z,
		clip: clip,
	};
}

export function pixelArtLitTexturedFs(
	input: PixelArtLitTexturedFragmentInput,
	b: LitBindings,
	key: LitKey,
): PixelArtOutput {
	const params = materialOf(b, key);
	let uv = input.surfaceUv;
	if (key.uvTransform) {
		const time = b.frameParams.frame.x;
		uv = movedUv(input.surfaceUv, uvMatrixOf(b, key), uvMotionOf(b, key), time);
		uv = sinusUv(uv, sinusDeformOf(b, key), time);
	}
	let baseUv = uv;
	let nextUv = uv;
	let blend: float32 = 0.0;
	if (key.uvTransform) {
		const grid = flipbookGridOf(b, key);
		const play = flipbookPlayOf(b, key);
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
		const backAt = backUv(input.surfaceUv, backUvMatrixOf(b, key), backUvOffsetOf(b, key));
		const backTexel = textureSample(b.backTexture, b.baseSampler, backAt);
		texel = input.frontFacing ? texel : backTexel;
	}
	if (key.uvTransform) {
		if (colorKeyed(texel, colorKeyOf(b, key))) {
			discard();
		}
	}
	let noise: float32 = 0.0;
	if (key.dissolve) {
		noise = textureSample(b.dissolveTexture, b.dissolveSampler, input.surfaceUv).x;
		if (noise < dissolveOf(b, key).x) {
			discard();
		}
	}
	if (key.premultiplied) {
		texel = straightTexel(texel);
	}
	const surfaceNormal = facingNormal(normalize(input.worldNormal), params.z, input.frontFacing);
	let n = surfaceNormal;
	if (key.normalMap) {
		const normalTexel = textureSample(b.normalTexture, b.baseSampler, uv).rgb;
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
	let shaded = toonShade(shaped, surfaceNormal, input.fragCoord.xy, b, key);
	if (key.emissive) {
		const glow = textureSample(b.emissiveTexture, b.baseSampler, uv).rgb;
		shaded = emittedOver(shaded, glow, emissiveOf(b, key));
	}
	if (key.dissolve) {
		shaded = dissolveEdgeOver(shaded, noise, dissolveOf(b, key), dissolveEdgeOf(b, key));
	}
	if (key.cutout) {
		if (shaded.a < params.w) {
			discard();
		}
	}
	if (key.uvTransform) {
		const eye = b.frameParams.cameraPosition.xyz;
		const fade = distanceFade(length(input.worldPosition - eye), distanceFadeOf(b, key));
		shaded = vec4f(shaded.rgb, shaded.a * fade);
	}
	let color = vec4f(
		toneMapped(shaded.rgb, b.frameParams.frame), writtenAlpha(params.z, shaded.a),
	);
	if (key.premultiplied) {
		color = vec4f(color.rgb * color.a, color.a);
	}
	return { color: color, normal: vec4f(shaped.normal * 0.5 + 0.5, input.depth01),
		coverage: vec4f(1.0) };
}
