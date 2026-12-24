import { Vec2f, Vec3f, Vec4f, discard, textureSample, vec2f, vec3f, vec4f } from "../../shader/std";
import {
	BillboardAttributes,
	BillboardBindings,
	BillboardKey,
	PARTICLE_CORNERS,
	ParticleVisualPixelArtVaryings,
	VertexBindings,
	billboardPoint,
	billboardTexelOf,
	linearToSrgb,
	srgbToLinear,
	straightTexel,
	toneMapped,
} from "../shader3d";
import { PixelArtOutput } from "./output";
import { toonPointLightAt } from "./toon";

export struct PixelArtBillboardFragmentInput {
	uv: Vec2f;
	rootPosition: Vec3f;
	instanceColor: Vec4f;
	depth01: float32;
}

export function pixelArtBillboardVs(
	input: BillboardAttributes,
	b: VertexBindings,
): ParticleVisualPixelArtVaryings {
	const corner = PARTICLE_CORNERS[input.index % 6];
	const world = billboardPoint(input.position, input.size, input.anchor, corner,
		b.vertexParams.cameraRight.xyz, b.vertexParams.cameraUp.xyz);
	const clip = b.vertexParams.viewProj * vec4f(world, 1.0);
	return {
		uv: vec2f(corner.x > 0.0 ? input.tile.z : input.tile.x,
			corner.y > 0.0 ? input.tile.y : input.tile.w),
		rootPosition: input.position,
		instanceColor: input.color,
		depth01: clip.z,
		clip: clip,
	};
}

// Lit by the point lights at the root raised billboard.z, on billboard.x bands. A cutout pixel
// writes alpha 0, so the post pass outlines it as background. The point it is lit at is not the
// fragment, whose cluster need not list that point's lights, so every light of the frame is read
// (clusterScreen.z of them): a pixel-art scene's few lights, not a clustered scene's many.
export function pixelArtBillboardFs(
	input: PixelArtBillboardFragmentInput,
	b: BillboardBindings,
	key: BillboardKey,
): PixelArtOutput {
	let texel = textureSample(b.billboardTexture, b.billboardSampler, input.uv);
	if (key.premultiplied) {
		texel = straightTexel(texel);
	}
	const tint = b.billboardParams.billboardColor;
	const alpha = tint.a * texel.a * input.instanceColor.a;
	if (key.cutout) {
		if (alpha < 0.5) {
			discard();
		}
	}
	let rgb = tint.rgb * texel.rgb * input.instanceColor.rgb;
	const shape = b.billboardParams.billboard;
	if (shape.y != 0.0) {
		const lightPoint = input.rootPosition + vec3f(0.0, shape.z, 0.0);
		let points = vec3f(0.0);
		for (let i = 0; i < ((b.lightParams.clusterScreen.z + 0.5) as int32); i++) {
			const up = vec3f(0.0, 1.0, 0.0);
			points = points + toonPointLightAt(lightPoint, up, billboardTexelOf(b, i, 0),
				billboardTexelOf(b, i, 1), 0.0, shape.x);
		}
		rgb = linearToSrgb(srgbToLinear(rgb) + points);
	}
	rgb = toneMapped(rgb, b.frameParams.frame);
	let color = vec4f(rgb, alpha);
	if (key.cutout) {
		color = vec4f(rgb, 0.0);
	}
	if (key.premultiplied) {
		color = vec4f(rgb * alpha, alpha);
	}
	return { color: color, normal: vec4f(0.5, 1.0, 0.5, input.depth01),
		coverage: vec4f(1.0) };
}
