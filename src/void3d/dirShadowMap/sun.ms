import { Vec3, Mat4, vec3 } from "../../math/math3d";
import { STEP_SHADOW_SETUP, stepClock, endStep } from "../frameSteps";
import {
	SHADOW_CASCADE_FAR,
	SHADOW_CASCADE_INFO,
	SHADOW_CASCADE_VIEW,
	SHADOW_CASCADE_FILTER,
	SHADOW_CASCADE_NORMAL_BIAS,
} from "../gpu3d";
import { DrawContext, DrawItem, localBounds } from "../draw";
import { CasterSet, collectCasters } from "../passList";
import { Bounds3D, addBounds, empty, isEmpty, transformed } from "../bounds";
import { CameraBasis, OrthoBounds, makeCameraMatrix, projectionMatrix } from "../camera";
import {
	Cascade,
	CascadeConfig,
	CascadeError,
	MAX_CASCADES,
	cascadesOf,
	viewForward,
} from "../cascades";
import { ShadowMode, CascadeBoxNear, DirShadowMap, stopOnClosed } from "./state";
import { redrawsStatic } from "./settings";
import { lightBasis, mapMatrix } from "./lightSpace";
import { ShadowRange, isFullRange, rangedShadowBounds, staticShadowBounds } from "./sunBox";
import { TEXEL_DIAGONAL, filterScaleOf } from "./block";
import { everyLayer, drawLayers, castersClamp } from "./layers";
import { drawOverCached } from "./cached";

const NO_MAP: Mat4 = {
	m11: 0.0, m12: 0.0, m13: 0.0, m14: 0.0,
	m21: 0.0, m22: 0.0, m23: 0.0, m24: 0.0,
	m31: 0.0, m32: 0.0, m33: 0.0, m34: 0.0,
	m41: 0.0, m42: 0.0, m43: 0.0, m44: 0.0,
};

// Past every view depth, so one map covers the whole view.
const ALL_DEPTHS: float32 = 3.0e38;

// The sun's cascades: each layer's clip-from-world and far bound in view depth.
export struct SunLayers {
	clips: Vec<Mat4>;
	far: Vec<float32>;
}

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
