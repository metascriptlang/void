// Port of h3d.pass.DirShadowMap as h3d.pass.DefaultShadowMap uses it (Dynamic mode, autoShrink,
// SAMPLING_NONE): a depth-only pass from the directional light into a square target the caller
// sizes, which every shadowed lit program samples (shader3d.ms dirShadowAt). The same map, made
// with createSpot, is h3d.pass.SpotShadowMap's: the shadowing spot's own map and shadow block half
// (shader3d.ms spotShadowAt), and with createCube h3d.pass.PointShadowMap's, one layer per cube
// face (shader3d.ms cubeShadowAt).

import { Vec3, Mat4, vec3, vec4, identity } from "../math/math3d";
import {
	SHADOW_SPOT_BASE,
	SHADOW_SPOT_BIAS,
	SHADOW_SPOT_RECEIVERS,
	SHADOW_CUBE_BASE,
	SHADOW_CUBE_FACES,
	SHADOW_CUBE_BIAS,
	SHADOW_CUBE_RANGES,
} from "./gpu3d";
import { PassState, passState } from "../gpu/door";
import { DrawItem } from "./draw";
import { CameraBasis, CameraView } from "./camera";
import { SpotShadowError, spotCasters, spotShadowView } from "./spotShadow";
import {
	CubeShadowError,
	cubeCasters,
	cubeShadowViews,
	cubePosition,
	cubeNear,
	cubeRange,
} from "./cubeShadow";
import { ShadowKind, DirShadowMap, stopOnClosed } from "./dirShadowMap/state";
import { lightBasis, mapMatrix } from "./dirShadowMap/lightSpace";
import { TEXEL_DIAGONAL, filterScaleOf, writeVec4 } from "./dirShadowMap/block";
import { drawLocalLayers } from "./dirShadowMap/cached";
import { drawSunShadows } from "./dirShadowMap/sun";

export { ShadowSamplingKind } from "./shadowSamplingKind";
export {
	ShadowKind,
	ShadowMode,
	CascadeBoxNear,
	DirShadowMap,
	isClosed,
} from "./dirShadowMap/state";
export {
	ShadowError,
	DIR_SHADOW_UNIFORM_LENGTH,
	DEFAULT_SHADOW_BIAS,
	create,
	createSpot,
	createCube,
	closeDirShadow,
} from "./dirShadowMap/lifetime";
export {
	setCascades,
	setShadowMode,
	invalidateStatic,
	redrawsStatic,
	frameCasters,
} from "./dirShadowMap/settings";
export { lightBasis } from "./dirShadowMap/lightSpace";
export {
	ShadowRange,
	shadowBounds,
	rangedShadowBounds,
	staticShadowBounds,
} from "./dirShadowMap/sunBox";
export { carryShadows } from "./dirShadowMap/block";
export { castsAll, castersClamp, casterState, sceneTexture } from "./dirShadowMap/layers";
export { staleLayers } from "./dirShadowMap/cached";
export { SunLayers, packSun } from "./dirShadowMap/sun";

function stopOnPassOpen(): void {
	console.log("void3d: the shadow pass with a pass already open; it would nest inside it");
	unreachable;
}

// DirShadowMap.draw, or SpotShadowMap.draw (SpotShadowMap.hx:107-171) for a map made with
// createSpot: the shadowing spot's perspective view-projection, or a cleared map with no shadow
// when no spot of the light block casts.
export function drawShadows(
	shadow: DirShadowMap,
	items: Readonly<Span<DrawItem>>,
	camera: Readonly<Span<float32>>,
	lights: Readonly<Span<float32>>,
): int32 {
	if (shadow.closed) { stopOnClosed("drawShadows"); }
	if (passState() != PassState.None) { stopOnPassOpen(); }
	return match (shadow.kind) {
		ShadowKind.Sun => drawSunShadows(shadow, items, camera, lights),
		ShadowKind.Spot => drawSpotShadows(shadow, items, lights),
		ShadowKind.Cube => drawCubeShadows(shadow, items, lights),
	};
}

export function drawSpotShadows(
	shadow: DirShadowMap,
	items: Readonly<Span<DrawItem>>,
	lights: Readonly<Span<float32>>,
): int32 {
	const casters: Result<Vec<int32>, SpotShadowError> = spotCasters(lights);
	if (!casters.ok) {
		console.log(`void3d: drawShadows found a spot caster bad (${casters.error.toString()})`);
		unreachable;
	}
	let clips: Vec<Mat4> = [];
	let bases: Vec<CameraBasis> = [];
	const map: Mat4 = mapMatrix();
	for (const light of casters.value) {
		const view: Result<CameraView, SpotShadowError> = spotShadowView(lights, light);
		if (!view.ok) {
			console.log(
				"void3d: drawShadows found the shadowing spot unplaceable (" +
					view.error.toString() + ")",
			);
			unreachable;
		}
		const layer: int32 = clips.length as int32;
		const at: int32 = SHADOW_SPOT_BASE + layer * 16;
		(view.value.viewProj * map).writeTo(shadow.shadowValues[at..at + 16], 0);
		const texel: float32 = 2.0 / (view.value.projectionY * (shadow.size as float32));
		const eye: Vec3 = view.value.eye;
		writeVec4(shadow.shadowValues, SHADOW_SPOT_RECEIVERS + layer * 4,
			vec4(shadow.normalBias * texel * TEXEL_DIAGONAL, eye.x, eye.y, eye.z));
		clips.push(view.value.viewProj);
		bases.push(view.value.basis);
	}
	writeVec4(shadow.shadowValues, SHADOW_SPOT_BIAS, vec4(shadow.bias * map.m33,
		casters.value.length > 0 ? shadow.opacity : 0.0, shadow.size as float32, filterScaleOf(shadow)));
	if (clips.length == 0) {
		clips.push(identity());
		bases.push(lightBasis(vec3(0.0, 0.0, 0.0)));
	}
	shadow.viewProj = clips[0];
	return drawLocalLayers(shadow, items, bases, clips, casters.value.length > 0);
}

// CubeShadowMap.draw: six faces a casting light, each a layer, or cleared layers with no shadow when
// no light of the light block casts the cube map.
export function drawCubeShadows(
	shadow: DirShadowMap,
	items: Readonly<Span<DrawItem>>,
	lights: Readonly<Span<float32>>,
): int32 {
	const casters: Result<Vec<int32>, CubeShadowError> = cubeCasters(lights);
	if (!casters.ok) {
		console.log(`void3d: drawShadows found a cube caster bad (${casters.error.toString()})`);
		unreachable;
	}
	let clips: Vec<Mat4> = [];
	let bases: Vec<CameraBasis> = [];
	for (const light of casters.value) {
		const views: Result<Vec<CameraView>, CubeShadowError> = cubeShadowViews(lights, light);
		if (!views.ok) {
			console.log(
				"void3d: drawShadows found the cube caster unplaceable (" +
					views.error.toString() + ")",
			);
			unreachable;
		}
		for (const view of views.value) {
			clips.push(view.viewProj);
			bases.push(view.basis);
		}
	}
	shadow.packCubes(lights, casters.value);
	while ((clips.length as int32) < SHADOW_CUBE_FACES) {
		clips.push(identity());
		bases.push(lightBasis(vec3(0.0, 0.0, 0.0)));
	}
	shadow.viewProj = clips[0];
	return drawLocalLayers(shadow, items, bases, clips, casters.value.length > 0);
}

// The cube casters' part of the block, the bias in world units: from a caster's position the shader
// finds the face, and from its planes the distance a stored depth stands for.
export function packCubes(
	this shadow: DirShadowMap, lights: Readonly<Span<float32>>, casters: Readonly<Span<int32>>,
): void {
	if (shadow.closed) { stopOnClosed("packCubes"); }
	const normalBias: float32 = shadow.normalBias * 2.0 / (shadow.size as float32) * TEXEL_DIAGONAL;
	for (let k = 0; k < (casters.length as int32); k++) {
		const at: Vec3 = cubePosition(lights, casters[k]);
		writeVec4(shadow.shadowValues, SHADOW_CUBE_BASE + k * 4,
			vec4(at.x, at.y, at.z, cubeNear(lights, casters[k])));
		writeVec4(shadow.shadowValues, SHADOW_CUBE_RANGES + k * 4,
			vec4(cubeRange(lights, casters[k]), normalBias, 0.0, 0.0));
	}
	writeVec4(shadow.shadowValues, SHADOW_CUBE_BIAS, vec4(shadow.bias,
		casters.length > 0 ? shadow.opacity : 0.0, shadow.size as float32, filterScaleOf(shadow)));
}
