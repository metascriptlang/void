import {
	Mat4x4f,
	Vec2f,
	Vec2i,
	Vec3f,
	Vec4f,
	abs,
	acos,
	builtin,
	clamp,
	cross,
	discard,
	dot,
	dpdx,
	dpdy,
	inverse,
	mat4x4f,
	max,
	normalize,
	pow,
	textureDimensions,
	textureLoad,
	textureSample,
	vec2f,
	vec2i,
	vec4f,
} from "../../shader/std";
import { DecalBindings, VertexBindings } from "./bindings";
import { LitAttributes, instanceWorld } from "./vertex";
import { toneMapped } from "./colour";
import { fogged } from "./fog";

// Heaps' DecalOverlay (h3d/shader/pbr/VolumeDecal.hx:86-106): the scene depth under a fragment
// back through the camera into the decal's own box, which spans -0.5..0.5 on each axis.
// `screenToLocal` is Heaps' `matrix`, the box's inverse world after the inverse viewProj.
export function decalLocalAt(screen: Vec2f, depth: float32, screenToLocal: Mat4x4f): Vec3f {
	const local = screenToLocal * vec4f(screen.x, screen.y, depth, 1.0);
	return local.xyz / local.w;
}

export function outsideDecal(local: Vec3f): boolean {
	return abs(local.x) > 0.5 || abs(local.y) > 0.5 || abs(local.z) > 0.5;
}

export function decalFade(z: float32, start: float32, end: float32, power: float32): float32 {
	return 1.0 - clamp(pow(max(0.0, abs(z * 2.0) - start) / (end - start), power), 0.0, 1.0);
}

// BaseDecal.getWorldNormal (VolumeDecal.hx:52-58): the surface under the pixel from the world
// points rebuilt at it and one pixel along each screen axis, turned to face `eye`, as Heaps'
// screen axes turn it.
export function decalSurfaceNormal(at: Vec3f, alongX: Vec3f, alongY: Vec3f, eye: Vec3f): Vec3f {
	const n = normalize(cross(alongY - at, alongX - at));
	return dot(n, eye - at) < 0.0 ? n * -1.0 : n;
}

// BaseDecal.normalFade (VolumeDecal.hx:39-44): 1 where the surface faces along the box's z, 0.5
// across it, 0 against it, mapped from normalFadeStart..normalFadeEnd onto 0..1.
export function decalNormalFade(boxZ: Vec3f, normal: Vec3f, start: float32, end: float32): float32 {
	const angle = 1.0 - abs(acos(clamp(dot(boxZ, normal), -1.0, 1.0))) / 3.14159265358979;
	return clamp((angle - start) / (end - start), 0.0, 1.0);
}

// DecalOverlay.fragment (VolumeDecal.hx:108-123): the tint times the texel, squared under
// GAMMA_CORRECT, lifted by the emissive; AUTO_ALPHA takes the alpha from the brightest channel.
export function decalOverlayColor(
	tint: Vec4f,
	texel: Vec4f,
	emissive: float32,
	gammaCorrect: boolean,
	autoAlpha: boolean,
	fade: float32,
): Vec4f {
	let rgb = tint.rgb * texel.rgb;
	if (gammaCorrect) {
		rgb = rgb * rgb;
	}
	rgb = rgb + rgb * emissive;
	const alpha: float32 = autoAlpha ? clamp(max(max(rgb.r, rgb.g), rgb.b), 0.0, 1.0) : texel.a;
	return vec4f(rgb, alpha * fade);
}

// A decal draws its box (a Lit-layout mesh) and reads the scene through it: the box's matrix
// back from the screen is made per vertex, the same at every vertex of the box.
export struct DecalVaryings {
	screenToLocal0: Vec4f;
	screenToLocal1: Vec4f;
	screenToLocal2: Vec4f;
	screenToLocal3: Vec4f;
	boxWorld0: Vec4f;
	boxWorld1: Vec4f;
	boxWorld2: Vec4f;
	boxWorld3: Vec4f;
	baseColor: Vec4f;
	screen: Vec4f;
	@builtin(position) clip: Vec4f;
}

export struct DecalFragmentInput {
	screenToLocal0: Vec4f;
	screenToLocal1: Vec4f;
	screenToLocal2: Vec4f;
	screenToLocal3: Vec4f;
	boxWorld0: Vec4f;
	boxWorld1: Vec4f;
	boxWorld2: Vec4f;
	boxWorld3: Vec4f;
	baseColor: Vec4f;
	screen: Vec4f;
	@builtin(position) fragCoord: Vec4f;
}

export function decalVs(input: LitAttributes, b: VertexBindings): DecalVaryings {
	const world = instanceWorld(input.instanceRow0, input.instanceRow1, input.instanceRow2);
	const clip = b.vertexParams.viewProj * world * vec4f(input.position, 1.0);
	const toLocal = inverse(world) * inverse(b.vertexParams.viewProj);
	return {
		screenToLocal0: toLocal.columns[0],
		screenToLocal1: toLocal.columns[1],
		screenToLocal2: toLocal.columns[2],
		screenToLocal3: toLocal.columns[3],
		boxWorld0: world.columns[0],
		boxWorld1: world.columns[1],
		boxWorld2: world.columns[2],
		boxWorld3: world.columns[3],
		baseColor: input.color * input.instanceColor,
		screen: clip,
		clip: clip,
	};
}

function decalLocalAtPixel(b: DecalBindings, pixel: Vec2i, ndc: Vec2f, toLocal: Mat4x4f): Vec3f {
	return decalLocalAt(ndc, textureLoad(b.sceneDepth, pixel, 0).x, toLocal);
}

// The fragment's NDC moves by dpdx and dpdy per pixel on every backend, whichever way its rows
// run, so the neighbours' NDC needs no pixel size.
export function decalFs(input: DecalFragmentInput, b: DecalBindings): Vec4f {
	const ndc = input.screen.xy / input.screen.w;
	const ndcDx = dpdx(ndc);
	const ndcDy = dpdy(ndc);
	const pixel = vec2i(input.fragCoord.xy);
	const toLocal = mat4x4f(
		input.screenToLocal0, input.screenToLocal1, input.screenToLocal2, input.screenToLocal3,
	);
	const local = decalLocalAtPixel(b, pixel, ndc, toLocal);
	if (outsideDecal(local)) {
		discard();
	}
	const fade = b.decalParams.decalFade;
	const mode = b.decalParams.decalMode;
	let faded = decalFade(local.z, fade.x, fade.y, fade.z);
	const normalFade = b.decalParams.decalNormalFade;
	if (normalFade.z == 1.0) {
		const world = mat4x4f(input.boxWorld0, input.boxWorld1, input.boxWorld2, input.boxWorld3);
		const last = textureDimensions(b.sceneDepth, 0) - vec2i(1, 1);
		const right = clamp(pixel + vec2i(1, 0), vec2i(0, 0), last);
		const below = clamp(pixel + vec2i(0, 1), vec2i(0, 0), last);
		const alongX = decalLocalAtPixel(b, right, ndc + ndcDx, toLocal);
		const alongY = decalLocalAtPixel(b, below, ndc + ndcDy, toLocal);
		const normal = decalSurfaceNormal(
			(world * vec4f(local, 1.0)).xyz, (world * vec4f(alongX, 1.0)).xyz,
			(world * vec4f(alongY, 1.0)).xyz, b.frameParams.cameraPosition.xyz,
		);
		faded = faded * decalNormalFade(
			normalize(world.columns[2].xyz), normal, normalFade.x, normalFade.y,
		);
	}
	const uv = mode.x == 1.0 ? local.xy + vec2f(0.5, 0.5) : local.xy;
	const texel = textureSample(b.decalTexture, b.decalSampler, uv);
	const tint = b.decalParams.decalColor * input.baseColor;
	const shaded = decalOverlayColor(tint, texel, fade.w, mode.y == 1.0, mode.z == 1.0, faded);
	if (mode.w != 1.0) {
		return shaded;
	}
	const at = input.boxWorld0 * local.x + input.boxWorld1 * local.y + input.boxWorld2 * local.z +
		input.boxWorld3;
	return vec4f(toneMapped(fogged(shaded.rgb, at.xyz, b), b.frameParams.frame), shaded.a);
}
