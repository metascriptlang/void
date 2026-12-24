import {
	Sampler,
	Texture2d,
	Texture2dU32,
	Vec2f,
	Vec3f,
	Vec4f,
	Vec4i,
	binding,
	builtin,
	cross,
	discard,
	dot,
	feature,
	max,
	normalize,
	sampleType,
	textureLoad,
	textureSample,
	vec2f,
	vec4f,
	vec4i,
} from "../../shader/std";
import {
	dataTexelOf,
	fragmentClusterOf,
	indexOfWord,
	indexTexelOf,
	recordTexelOf,
} from "../clusterLookup";
import { FrameParams, LightParams } from "./sceneBlocks";
import { VertexBindings } from "./bindings";
import { linearToSrgb, srgbToLinear, straightTexel, toneMapped } from "./colour";
import { lightAt } from "./lightShapes";
import { PARTICLE_CORNERS } from "./particle";
import { ParticleVisualVaryings } from "./particleVisual";

export struct BillboardAttributes {
	position: Vec3f;
	size: Vec2f;
	anchor: Vec2f;
	tile: Vec4f;
	color: Vec4f;
	@builtin(vertexIndex) index: uint32;
}

export struct BillboardFragmentInput {
	worldPosition: Vec3f;
	towardCamera: Vec3f;
	uv: Vec2f;
	instanceColor: Vec4f;
	@builtin(position) fragCoord: Vec4f;
}

export struct BillboardParams {
	billboardColor: Vec4f;
	billboard: Vec4f;
}

export struct BillboardBindings {
	@binding(2) billboardParams: BillboardParams;
	@binding(1) lightParams: LightParams;
	@binding(6) frameParams: FrameParams;
	@binding(0) billboardTexture: Texture2d;
	@binding(0) billboardSampler: Sampler;
	@binding(9) @sampleType(unfilterable_float) lightRecords: Texture2d;
	@binding(10) clusterRecords: Texture2dU32;
	@binding(14) @sampleType(unfilterable_float) sceneDepth: Texture2d;
}

export struct BillboardKey {
	@feature(CUTOUT) cutout: boolean;
	@feature(PREMULTIPLIED) premultiplied: boolean;
}

export function billboardPoint(
	position: Vec3f, size: Vec2f, anchor: Vec2f, corner: Vec2f, right: Vec3f, up: Vec3f,
): Vec3f {
	const offset = corner - anchor;
	return position + right * (offset.x * size.x) + up * (offset.y * size.y);
}

export function billboardVs(input: BillboardAttributes, b: VertexBindings): ParticleVisualVaryings {
	const corner = PARTICLE_CORNERS[input.index % 6];
	const right = b.vertexParams.cameraRight.xyz;
	const up = b.vertexParams.cameraUp.xyz;
	// PENDING3D: particle-size-world-units
	const world = billboardPoint(input.position, input.size, input.anchor, corner, right, up);
	return {
		worldPosition: world,
		// PENDING3D: billboard-normal-toward-camera
		towardCamera: cross(right, up),
		uv: vec2f(corner.x > 0.0 ? input.tile.z : input.tile.x,
			corner.y > 0.0 ? input.tile.y : input.tile.w),
		instanceColor: input.color,
		clip: b.vertexParams.viewProj * vec4f(world, 1.0),
	};
}

export function billboardFs(
	input: BillboardFragmentInput, b: BillboardBindings, key: BillboardKey,
): Vec4f {
	let texel = textureSample(b.billboardTexture, b.billboardSampler, input.uv);
	if (key.premultiplied) {
		texel = straightTexel(texel);
	}
	let pixel = b.billboardParams.billboardColor * texel * input.instanceColor;
	if (key.cutout) {
		if (pixel.a < 0.5) {
			discard();
		}
	}
	pixel = billboardShaded(pixel, input.worldPosition, input.towardCamera, input.fragCoord.xy, b);
	if (key.premultiplied) {
		pixel = vec4f(pixel.rgb * pixel.a, pixel.a);
	}
	return pixel;
}

// A billboard's straight-alpha pixel, lit when its material takes the lights, then exposed and
// encoded for the target.
export function billboardShaded(
	color: Vec4f, worldPosition: Vec3f, towardCamera: Vec3f, frag: Vec2f, b: BillboardBindings,
): Vec4f {
	let rgb = color.rgb;
	if (b.billboardParams.billboard.y != 0.0) {
		const n = normalize(towardCamera);
		const dir = b.lightParams.dirLight;
		const lambert = max(dot(n, dir.xyz), 0.0) * dir.w;
		let light = srgbToLinear(b.lightParams.ambient.rgb) +
			srgbToLinear(b.lightParams.dirColor.rgb) * lambert;
		for (let k = 0; k < (b.lightParams.dirCount.x as int32); k++) {
			const fill = b.lightParams.fillLights[k];
			light = light + srgbToLinear(b.lightParams.fillColors[k].rgb) *
				(max(dot(n, fill.xyz), 0.0) * fill.w);
		}
		const cluster = billboardClusterOf(frag, worldPosition, b);
		for (let k = 0; k < cluster.y + cluster.z; k++) {
			const i = billboardLightOf(b, cluster, k);
			light = light + lightAt(worldPosition, n, billboardTexelOf(b, i, 0),
				billboardTexelOf(b, i, 1), billboardTexelOf(b, i, 2), billboardTexelOf(b, i, 3),
				billboardTexelOf(b, i, 4), billboardTexelOf(b, i, 5));
		}
		rgb = linearToSrgb(srgbToLinear(rgb) * light);
	}
	return vec4f(toneMapped(rgb, b.frameParams.frame), color.a);
}

export function billboardClusterOf(frag: Vec2f, position: Vec3f, b: BillboardBindings): Vec4i {
	const cluster = fragmentClusterOf(frag, position, b.lightParams.clusterGrid,
		b.lightParams.clusterFactors, b.lightParams.clusterView);
	return vec4i(textureLoad(b.clusterRecords, dataTexelOf(cluster), 0));
}

export function billboardLightOf(b: BillboardBindings, cluster: Vec4i, k: int32): int32 {
	const j = cluster.x + k;
	return indexOfWord(textureLoad(b.clusterRecords, indexTexelOf(j), 0), j);
}

export function billboardTexelOf(b: BillboardBindings, light: int32, texel: int32): Vec4f {
	return textureLoad(b.lightRecords, recordTexelOf(light, texel), 0);
}
