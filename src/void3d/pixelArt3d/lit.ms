import { Vec3f, Vec4f, builtin, discard, hook, normalize, vec3f, vec4f } from "../../shader/std";
import {
	LitAttributes,
	LitBindings,
	LitKey,
	VertexBindings,
	VertexWorld,
	colorAddOf,
	colorMatrixOf,
	colorTransformed,
	cubeMapped,
	facingNormal,
	instanceWorld,
	materialOf,
	morphVertex,
	placedIn,
	skinNormal,
	skinWorld,
	surfaceOf,
	tintedSurface,
	toneMapped,
	writtenAlpha,
} from "../shader3d";
import { PixelArtOutput } from "./output";
import { toonShade } from "./toon";

export struct PixelArtLitVaryings {
	worldPosition: Vec3f;
	worldNormal: Vec3f;
	baseColor: Vec4f;
	depth01: float32;
	@builtin(position) clip: Vec4f;
}

export struct PixelArtLitFragmentInput {
	worldPosition: Vec3f;
	worldNormal: Vec3f;
	baseColor: Vec4f;
	depth01: float32;
	@builtin(frontFacing) frontFacing: boolean;
	@builtin(position) fragCoord: Vec4f;
}

export function pixelArtLitVs(
	input: LitAttributes,
	b: VertexBindings,
	key: LitKey,
): PixelArtLitVaryings {
	let matrix = instanceWorld(input.instanceRow0, input.instanceRow1, input.instanceRow2);
	let color = input.color * input.instanceColor;
	if (key.skinned) {
		matrix = skinWorld(b, key, input.instanceRow0, input.skinJoints, input.skinWeights);
		color = input.color;
	}
	let placed: VertexWorld = {
		local: input.position,
		position: (matrix * vec4f(input.position, 1.0)).xyz,
		normal: skinNormal(matrix, input.normal),
	};
	if (key.morphed) {
		placed = placedIn(matrix, morphVertex(b, input.instanceColor.x, input.vertexIndex,
			{ position: input.position, normal: input.normal, tangent: vec3f(0.0) }));
		color = input.color;
	}
	const moved = hook(placed);
	const clip = b.vertexParams.viewProj * vec4f(moved.position, 1.0);
	return {
		worldPosition: moved.position,
		worldNormal: moved.normal,
		baseColor: color,
		// PENDING3D: pixel-art-depth-orthographic
		depth01: clip.z,
		clip: clip,
	};
}

export function pixelArtLitFs(
	input: PixelArtLitFragmentInput,
	b: LitBindings,
	key: LitKey,
): PixelArtOutput {
	const params = materialOf(b, key);
	const n = facingNormal(normalize(input.worldNormal), params.z, input.frontFacing);
	let surfaceColor = tintedSurface(b, key, input.baseColor);
	if (key.cubeMap) {
		surfaceColor = cubeMapped(b, key, surfaceColor, n, input.worldPosition);
	}
	if (key.colorTransform) {
		surfaceColor = colorTransformed(surfaceColor, colorMatrixOf(b, key), colorAddOf(b, key));
	}
	const shaped = surfaceOf(n, input.worldPosition, surfaceColor, b, key);
	const shaded = toonShade(shaped, n, input.fragCoord.xy, b, key);
	if (key.cutout) {
		if (shaded.a < params.w) {
			discard();
		}
	}
	return {
		color: vec4f(toneMapped(shaded.rgb, b.frameParams.frame), writtenAlpha(params.z, shaded.a)),
		normal: vec4f(shaped.normal * 0.5 + 0.5, input.depth01),
		coverage: vec4f(1.0),
	};
}
