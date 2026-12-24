// Port of h3d.pass.DirShadowMap as h3d.pass.DefaultShadowMap uses it (Dynamic mode, autoShrink,
// SAMPLING_NONE): a depth-only pass from the directional light into a square target the caller
// sizes, which every shadowed lit program samples (shader3d.ms dirShadowAt). The same map, made
// with createSpot, is h3d.pass.SpotShadowMap's: the shadowing spot's own map and shadow block half
// (shader3d.ms spotShadowAt), and with createCube h3d.pass.PointShadowMap's, one layer per cube
// face (shader3d.ms cubeShadowAt).

import { Vec3, Mat4, vec3, vec4, identity } from "../math/math3d";
import { STEP_SHADOW_SETUP, stepClock, endStep } from "./frameSteps";
import {
	SHADOW_CASCADE_FAR,
	SHADOW_CASCADE_INFO,
	SHADOW_CASCADE_VIEW,
	SHADOW_CASCADE_FILTER,
	SHADOW_CASCADE_NORMAL_BIAS,
	SHADOW_SPOT_BASE,
	SHADOW_SPOT_BIAS,
	SHADOW_SPOT_RECEIVERS,
	SHADOW_CUBE_BASE,
	SHADOW_CUBE_FACES,
	SHADOW_CUBE_BIAS,
	SHADOW_CUBE_RANGES,
} from "./gpu3d";
import { PassState, passState } from "../gpu/door";
import { DrawContext, DrawItem, writeUniforms, localBounds } from "./draw";
import { UniformError } from "./uniformPool";
import { CasterSet, collectCasters } from "./passList";
import { Bounds3D, addBounds, empty, isEmpty, transformed } from "./bounds";
import { CameraBasis, CameraView, OrthoBounds, makeCameraMatrix, projectionMatrix } from "./camera";
import { SpotShadowError, spotCasters, spotShadowView } from "./spotShadow";
import {
	CubeShadowError,
	cubeCasters,
	cubeShadowViews,
	cubePosition,
	cubeNear,
	cubeRange,
} from "./cubeShadow";
import {
	Cascade,
	CascadeConfig,
	CascadeError,
	MAX_CASCADES,
	cascadesOf,
	viewForward,
} from "./cascades";
import {
	ShadowKind,
	ShadowMode,
	CascadeBoxNear,
	DirShadowMap,
	stopOnClosed,
	stopOnLostBlocks,
} from "./dirShadowMap/state";
import { redrawsStatic, frameCasters } from "./dirShadowMap/settings";
import { lightBasis, mapMatrix } from "./dirShadowMap/lightSpace";
import {
	ShadowRange,
	isFullRange,
	rangedShadowBounds,
	staticShadowBounds,
} from "./dirShadowMap/sunBox";
import { TEXEL_DIAGONAL, filterScaleOf, writeVec4 } from "./dirShadowMap/block";
import { everyLayer, drawLayers, castersClamp } from "./dirShadowMap/layers";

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

const NO_MAP: Mat4 = {
	m11: 0.0, m12: 0.0, m13: 0.0, m14: 0.0,
	m21: 0.0, m22: 0.0, m23: 0.0, m24: 0.0,
	m31: 0.0, m32: 0.0, m33: 0.0, m34: 0.0,
	m41: 0.0, m42: 0.0, m43: 0.0, m44: 0.0,
};

function casterBounds(
	shadow: DirShadowMap,
	items: Readonly<Span<DrawItem>>,
	basis: CameraBasis,
): Bounds3D {
	const context: DrawContext = shadow.context;
	const toLight: Mat4 = basis.makeCameraMatrix(vec3(0.0, 0.0, 0.0));
	let bounds: Bounds3D = Bounds3D.empty();
	for (let i = 0; i < shadow.casters.count; i++) {
		const item: Readonly<DrawItem> = items[shadow.casters.indices[i]];
		const geometry = item.skinGeometry;
		if (geometry !== null) {
			if (!geometry.bounds.isEmpty()) {
				addBounds(bounds, geometry.bounds.transformed(toLight));
			}
		} else {
			const local: Bounds3D = item.localBounds(context.meshData);
			if (local.isEmpty()) { continue; }
			addBounds(bounds, local.transformed(item.world * toLight));
		}
	}
	return bounds;
}

// The map's range for this frame; the casters' world y span is read only for autoHeightPlanes.
function rangeOf(shadow: DirShadowMap, items: Readonly<Span<DrawItem>>, eye: Vec3): ShadowRange {
	if (Number.isNaN(shadow.minDist) || Number.isNaN(shadow.maxDist) ||
		shadow.minDist == Infinity || shadow.maxDist == Infinity) {
		console.log(`void3d: a sun map with minDist ${shadow.minDist} and maxDist ` +
			`${shadow.maxDist}; each is a finite distance, or below 0 for the camera's own`);
		unreachable;
	}
	let world: Bounds3D = Bounds3D.empty();
	if (shadow.autoHeightPlanes) {
		const context: DrawContext = shadow.context;
		for (let i = 0; i < shadow.casters.count; i++) {
			const item: Readonly<DrawItem> = items[shadow.casters.indices[i]];
			const geometry = item.skinGeometry;
			if (geometry !== null) {
				if (!geometry.bounds.isEmpty()) { addBounds(world, geometry.bounds); }
			} else {
				const local: Bounds3D = item.localBounds(context.meshData);
				if (!local.isEmpty()) { addBounds(world, local.transformed(item.world)); }
			}
		}
	}
	return {
		eye: eye,
		minDist: shadow.minDist,
		maxDist: shadow.maxDist,
		autoHeightPlanes: shadow.autoHeightPlanes,
		casterBottom: world.min.y,
		casterTop: world.max.y,
	};
}

function stopOnPassOpen(): void {
	console.log("void3d: the shadow pass with a pass already open; it would nest inside it");
	unreachable;
}

// The sun's cascades: each layer's clip-from-world and far bound in view depth.
export struct SunLayers {
	clips: Vec<Mat4>;
	far: Vec<float32>;
}

// Past every view depth, so one map covers the whole view.
const ALL_DEPTHS: float32 = 3.0e38;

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

export function drawSunShadows(
	shadow: DirShadowMap,
	items: Readonly<Span<DrawItem>>,
	camera: Readonly<Span<float32>>,
	lights: Readonly<Span<float32>>,
): int32 {
	const context: DrawContext = shadow.context;
	const basis: CameraBasis = lightBasis(vec3(lights[4], lights[5], lights[6]));
	const cameraViewProj: Mat4 = {
		m11: camera[0], m12: camera[1], m13: camera[2], m14: camera[3],
		m21: camera[4], m22: camera[5], m23: camera[6], m24: camera[7],
		m31: camera[8], m32: camera[9], m33: camera[10], m34: camera[11],
		m41: camera[12], m42: camera[13], m43: camera[14], m44: camera[15],
	};
	const cameraInverse: Mat4 = cameraViewProj.inverse();
	if (shadow.mode != ShadowMode.Dynamic) {
		return drawCachedSun(shadow, items, basis, viewForward(cameraInverse));
	}
	const setupStart: float64 = stepClock();
	collectCasters(shadow.casters, items, context.materials);
	const casters: Bounds3D = casterBounds(shadow, items, basis);
	const range: ShadowRange =
		rangeOf(shadow, items, vec3(camera[24], camera[25], camera[26]));
	const layers: SunLayers = sunLayers(shadow, casters, basis, cameraInverse, range);
	shadow.viewProj = layers.clips[0];
	shadow.packSun(layers, mapMatrix(), viewForward(cameraInverse));
	const _setup: float64 = endStep(STEP_SHADOW_SETUP, setupStart);
	let bases: Vec<CameraBasis> = [];
	for (const _clip of layers.clips) { bases.push(basis); }
	return drawLayers(shadow, items, bases, layers.clips, everyLayer(layers.clips), false);
}

function drawCachedSun(
	shadow: DirShadowMap,
	items: Readonly<Span<DrawItem>>,
	basis: CameraBasis,
	forward: Vec3,
): int32 {
	let drawn: int32 = 0;
	if (shadow.redrawsStatic()) {
		collectCasters(shadow.casters, items, shadow.context.materials, CasterSet.StaticOnly);
		const bounds: Bounds3D = staticShadowBounds(casterBounds(shadow, items, basis));
		let box: OrthoBounds =
			{ minX: -1.0, maxX: 1.0, minY: -1.0, maxY: 1.0, minZ: 0.0, maxZ: 1.0 };
		if (!bounds.isEmpty()) {
			box = {
				minX: bounds.min.x, maxX: bounds.max.x,
				minY: bounds.min.y, maxY: bounds.max.y,
				minZ: bounds.min.z, maxZ: bounds.max.z,
			};
		} else {
			shadow.casters.count = 0;
		}
		shadow.staticClips = [basis.makeCameraMatrix(vec3(0.0, 0.0, 0.0)) * box.projectionMatrix()];
		shadow.packSun({ clips: shadow.staticClips, far: [ALL_DEPTHS] }, mapMatrix(), forward);
		drawn = drawLayers(shadow, items, [basis], shadow.staticClips, [0], true);
		shadow.staticCurrent = true;
		shadow.staticRedraws = shadow.staticRedraws + 1;
	}
	shadow.viewProj = shadow.staticClips[0];
	shadow.packSun({ clips: shadow.staticClips, far: [ALL_DEPTHS] }, mapMatrix(), forward);
	return drawOverCached(shadow, items, [basis], shadow.staticClips, drawn);
}

// The frame's own casters over the cached map, or the cached map as it is; `cached` items were drawn
// into it this frame.
export function drawOverCached(
	shadow: DirShadowMap,
	items: Readonly<Span<DrawItem>>,
	bases: Readonly<Span<CameraBasis>>,
	clips: Readonly<Span<Mat4>>,
	cached: int32,
): int32 {
	const casters: CasterSet | null = frameCasters(shadow.mode);
	let total: int32 = cached;
	if (casters === null) {
		const written: Result<int32, UniformError> =
			writeUniforms(shadow.context, shadow.shadowBlock, shadow.shadowValues);
		if (!written.ok) { stopOnLostBlocks(); }
	} else {
		collectCasters(shadow.casters, items, shadow.context.materials, casters);
		total = total + drawLayers(shadow, items, bases, clips, everyLayer(clips), false);
	}
	shadow.casterCount = total;
	return total;
}

// The layers of `clips` whose cached part was drawn from another view, or never: a light that moved,
// or took the place of one that stopped casting.
export function staleLayers(shadow: DirShadowMap, clips: Readonly<Span<Mat4>>): Vec<int32> {
	const kept: int32 = shadow.redrawsStatic() || shadow.staticTarget.layers < (clips.length as int32)
		? 0 : shadow.staticClips.length as int32;
	let stale: Vec<int32> = [];
	for (let i = 0; i < (clips.length as int32); i++) {
		if (i >= kept || !sameView(shadow.staticClips[i], clips[i])) { stale.push(i); }
	}
	return stale;
}

function sameView(a: Mat4, b: Mat4): boolean {
	return a.m11 == b.m11 && a.m12 == b.m12 && a.m13 == b.m13 && a.m14 == b.m14 &&
		a.m21 == b.m21 && a.m22 == b.m22 && a.m23 == b.m23 && a.m24 == b.m24 &&
		a.m31 == b.m31 && a.m32 == b.m32 && a.m33 == b.m33 && a.m34 == b.m34 &&
		a.m41 == b.m41 && a.m42 == b.m42 && a.m43 == b.m43 && a.m44 == b.m44;
}

// The spot's or the cube's layers, `lit` when a light casts into them. A cached mode draws the
// static casters into the stale layers alone (Heaps' updateStatic draws all of a light's map).
export function drawLocalLayers(
	shadow: DirShadowMap,
	items: Readonly<Span<DrawItem>>,
	bases: Readonly<Span<CameraBasis>>,
	clips: Readonly<Span<Mat4>>,
	lit: boolean,
): int32 {
	const materials = shadow.context.materials;
	shadow.casters.count = 0;
	if (!lit) {
		const cached: boolean = shadow.mode == ShadowMode.Static;
		const cleared: Vec<int32> = cached && !shadow.redrawsStatic() ? [] : everyLayer(clips);
		return drawLayers(shadow, items, bases, clips, cleared, cached);
	}
	if (shadow.mode == ShadowMode.Dynamic) {
		collectCasters(shadow.casters, items, materials);
		return drawLayers(shadow, items, bases, clips, everyLayer(clips), false);
	}
	const stale: Vec<int32> = staleLayers(shadow, clips);
	let drawn: int32 = 0;
	if (stale.length > 0) {
		collectCasters(shadow.casters, items, materials, CasterSet.StaticOnly);
		drawn = drawLayers(shadow, items, bases, clips, stale, true);
		for (const layer of stale) {
			while ((shadow.staticClips.length as int32) <= layer) { shadow.staticClips.push(identity()); }
			shadow.staticClips[layer] = clips[layer];
		}
		shadow.staticCurrent = true;
		shadow.staticRedraws = shadow.staticRedraws + 1;
	}
	return drawOverCached(shadow, items, bases, clips, drawn);
}

// The sun's part of the block: each layer's clip taken on to the map by `map`, its far bound,
// the count, the overlap, the bias in map depth, the opacity, the view's forward axis, the size.
export function packSun(
	this shadow: DirShadowMap,
	layers: SunLayers,
	map: Mat4,
	forward: Vec3,
): void {
	if (shadow.closed) { stopOnClosed("packSun"); }
	const count: int32 = layers.clips.length as int32;
	if (count < 1 || count > MAX_CASCADES || (layers.far.length as int32) != count) {
		console.log(`void3d: packSun with ${count} clips and ${layers.far.length} far bounds`);
		unreachable;
	}
	for (let i = 0; i < MAX_CASCADES; i++) {
		const clip: Mat4 = i < count ? layers.clips[i] * map : NO_MAP;
		clip.writeTo(shadow.shadowValues[i * 16..i * 16 + 16], 0);
		shadow.shadowValues[SHADOW_CASCADE_FAR + i] = i < count ? layers.far[i] : 0.0;
	}
	const config: CascadeConfig | null = shadow.cascades;
	shadow.shadowValues[SHADOW_CASCADE_INFO] = count as float32;
	shadow.shadowValues[SHADOW_CASCADE_INFO + 1] = config === null ? 0.0 : config.overlap;
	shadow.shadowValues[SHADOW_CASCADE_INFO + 2] = shadow.bias * map.m33;
	shadow.shadowValues[SHADOW_CASCADE_INFO + 3] = shadow.opacity;
	shadow.shadowValues[SHADOW_CASCADE_VIEW] = forward.x;
	shadow.shadowValues[SHADOW_CASCADE_VIEW + 1] = forward.y;
	shadow.shadowValues[SHADOW_CASCADE_VIEW + 2] = forward.z;
	shadow.shadowValues[SHADOW_CASCADE_VIEW + 3] = shadow.size as float32;
	shadow.shadowValues[SHADOW_CASCADE_FILTER] = filterScaleOf(shadow);
	shadow.shadowValues[SHADOW_CASCADE_NORMAL_BIAS] = shadow.normalBias * TEXEL_DIAGONAL;
}

// One layer fitted to the casters in view (calcShadowBounds), or one per cascade.
function sunLayers(
	shadow: DirShadowMap,
	casters: Bounds3D,
	basis: CameraBasis,
	cameraInverse: Mat4,
	range: ShadowRange,
): SunLayers {
	const config: CascadeConfig | null = shadow.cascades;
	if (config !== null && !isFullRange(range)) {
		console.log("void3d: a sun map with cascades and minDist, maxDist or autoHeightPlanes; " +
			"the cascades' own config bounds the view");
		unreachable;
	}
	if (config === null) {
		const bounds: Bounds3D = rangedShadowBounds(basis, casters, cameraInverse, range);
		let box: OrthoBounds =
			{ minX: -1.0, maxX: 1.0, minY: -1.0, maxY: 1.0, minZ: 0.0, maxZ: 1.0 };
		if (!bounds.isEmpty()) {
			box = {
				minX: bounds.min.x, maxX: bounds.max.x,
				minY: bounds.min.y, maxY: bounds.max.y,
				minZ: bounds.min.z, maxZ: bounds.max.z,
			};
		} else {
			shadow.casters.count = 0;
		}
		return {
			clips: [basis.makeCameraMatrix(vec3(0.0, 0.0, 0.0)) * box.projectionMatrix()],
			far: [ALL_DEPTHS],
		};
	}
	const keepsSliceNear: boolean = match (shadow.boxNear) {
		CascadeBoxNear.Auto => castersClamp(shadow),
		CascadeBoxNear.Slice => true,
		CascadeBoxNear.Casters => false,
	};
	const casterNear: float32 = keepsSliceNear ? (Infinity as float32) :
		casters.isEmpty() ? 0.0 : casters.min.z;
	const made: Result<Vec<Cascade>, CascadeError> =
		cascadesOf(config, cameraInverse, range.eye, basis, shadow.size, casterNear);
	if (!made.ok) {
		console.log(`void3d: drawShadows found its cascades refused (${made.error.toString()})`);
		unreachable;
	}
	let layers: SunLayers = { clips: [], far: [] };
	for (const cascade of made.value) {
		layers.clips.push(cascade.clipFromWorld);
		layers.far.push(cascade.farBound);
	}
	return layers;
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
