import { Mat4, Vec3, Vec4, vec3, vec4 } from "../../math/math3d";
import { CameraView } from "../camera";
import {
	ClusterFarKind,
	ClusterFar,
	ClusterConfig,
	ClusterGrid,
	ClusterFactors,
	clusterFactors,
	zSliceToDepth,
	cellOf,
	depthToZSlice,
} from "./grid";

const DEFAULT_FAR_DEPTH: float32 = 1000.0;
const MIN_POSITIVE: float32 = 1.17549435e-38;

export struct ViewSphere {
	center: Vec3;
	radius: float32;
}

export struct ClusterCell {
	x: int32;
	y: int32;
	z: int32;
}

export struct ClusterRange {
	min: ClusterCell;
	max: ClusterCell;
}

export struct ClusterSetup {
	grid: ClusterGrid;
	screenWidth: int32;
	screenHeight: int32;
	orthographic: boolean;
	projectionNear: float32;
	near: float32;
	far: float32;
	factors: ClusterFactors;
	clipFromView: Mat4;
	viewFromClip: Mat4;
	viewFromWorld: Mat4;
	xPlanes: Vec<Vec4>;
	yPlanes: Vec<Vec4>;
	zDepths: Vec<float32>;
}

function minOf(a: Vec3, b: Vec3): Vec3 {
	return vec3(Math.min(a.x, b.x), Math.min(a.y, b.y), Math.min(a.z, b.z));
}

function maxOf(a: Vec3, b: Vec3): Vec3 {
	return vec3(Math.max(a.x, b.x), Math.max(a.y, b.y), Math.max(a.z, b.z));
}

function clipToView(viewFromClip: Mat4, clip: Vec4): Vec3 {
	const view: Vec4 = clip * viewFromClip;
	return vec3(view.x / view.w, view.y / view.w, view.z / view.w);
}

// HalfSpace::new: the normal made a unit, the distance scaled with it.
function halfSpace(normal: Vec3, distance: float32): Vec4 {
	const scale: float32 = 1.0 / normal.length();
	return vec4(normal.x * scale, normal.y * scale, normal.z * scale, distance * scale);
}

// The tile boundaries in view space. Each reflected cross product is Bevy's with its operands
// swapped, because flipping z reverses the handedness and a cross product turns with it.
function xPlanesOf(grid: ClusterGrid, viewFromClip: Mat4, orthographic: boolean): Vec<Vec4> {
	let planes: Vec<Vec4> = [];
	for (let x = 0; x <= grid.x; x++) {
		const position: float32 = (x as float32) / (grid.x as float32) * 2.0 - 1.0;
		if (orthographic) {
			const viewX: float32 = clipToView(viewFromClip, vec4(position, 0.0, 0.0, 1.0)).x;
			planes.push(halfSpace(vec3(1.0, 0.0, 0.0), viewX));
		} else {
			const bottom: Vec3 = clipToView(viewFromClip, vec4(position, -1.0, 0.0, 1.0));
			const top: Vec3 = clipToView(viewFromClip, vec4(position, 1.0, 0.0, 1.0));
			const normal: Vec3 = top.cross(bottom);
			planes.push(halfSpace(normal, bottom.dot(normal)));
		}
	}
	return planes;
}

function yPlanesOf(grid: ClusterGrid, viewFromClip: Mat4, orthographic: boolean): Vec<Vec4> {
	let planes: Vec<Vec4> = [];
	for (let y = 0; y <= grid.y; y++) {
		const position: float32 = (1.0 - (y as float32) / (grid.y as float32)) * 2.0 - 1.0;
		if (orthographic) {
			const viewY: float32 = clipToView(viewFromClip, vec4(0.0, position, 0.0, 1.0)).y;
			planes.push(halfSpace(vec3(0.0, 1.0, 0.0), viewY));
		} else {
			const left: Vec3 = clipToView(viewFromClip, vec4(-1.0, position, 0.0, 1.0));
			const right: Vec3 = clipToView(viewFromClip, vec4(1.0, position, 0.0, 1.0));
			const normal: Vec3 = left.cross(right);
			planes.push(halfSpace(normal, right.dot(normal)));
		}
	}
	return planes;
}

export function cellAt(
	this setup: ClusterSetup,
	ndcX: float32,
	ndcY: float32,
	depth: float32,
): ClusterCell {
	return {
		x: cellOf((ndcX * 0.5 + 0.5) * (setup.grid.x as float32), setup.grid.x),
		y: cellOf((ndcY * -0.5 + 0.5) * (setup.grid.y as float32), setup.grid.y),
		z: depthToZSlice(setup.factors, setup.grid.z, depth, setup.orthographic),
	};
}

// cluster_space_clusterable_object_aabb and the two ndc_position_to_cluster calls on its corners:
// the clusters the sphere's view-space box covers. A perspective box has its depth held in front
// of the eye, where the projection does not flip it; an orthographic one keeps its depth, since
// its near plane can lie behind the eye and the slices there are lit too.
export function coveredRange(this setup: ClusterSetup, sphere: ViewSphere): ClusterRange {
	const low: Vec3 = sphere.center - vec3(sphere.radius, sphere.radius, sphere.radius);
	const high: Vec3 = sphere.center + vec3(sphere.radius, sphere.radius, sphere.radius);
	const nearDepth: float32 = setup.orthographic ? low.z : Math.max(low.z, MIN_POSITIVE);
	const farDepth: float32 = setup.orthographic ? high.z : Math.max(high.z, MIN_POSITIVE);
	let ndcMin: Vec3 = vec3(1e30, 1e30, 1e30);
	let ndcMax: Vec3 = vec3(-1e30, -1e30, -1e30);
	for (let corner = 0; corner < 4; corner++) {
		const upper: boolean = corner >= 2;
		const clip: Vec4 = vec4(upper ? high.x : low.x, upper ? high.y : low.y,
			corner % 2 == 0 ? nearDepth : farDepth, 1.0) * setup.clipFromView;
		const ndc: Vec3 = vec3(clip.x / clip.w, clip.y / clip.w, 0.0);
		ndcMin = minOf(ndcMin, ndc);
		ndcMax = maxOf(ndcMax, ndc);
	}
	const lowCell: ClusterCell = setup.cellAt(ndcMin.x, ndcMin.y, nearDepth);
	const highCell: ClusterCell = setup.cellAt(ndcMax.x, ndcMax.y, farDepth);
	return {
		min: {
			x: Math.min(lowCell.x, highCell.x),
			y: Math.min(lowCell.y, highCell.y),
			z: Math.min(lowCell.z, highCell.z),
		},
		max: {
			x: Math.max(lowCell.x, highCell.x),
			y: Math.max(lowCell.y, highCell.y),
			z: Math.max(lowCell.z, highCell.z),
		},
	};
}

function screenToView(
	this setup: ClusterSetup,
	pixelX: float32,
	pixelY: float32,
	ndcZ: float32,
): Vec3 {
	const u: float32 = pixelX / (setup.screenWidth as float32);
	const v: float32 = pixelY / (setup.screenHeight as float32);
	return clipToView(setup.viewFromClip, vec4(u * 2.0 - 1.0, (1.0 - v) * 2.0 - 1.0, ndcZ, 1.0));
}

function lineToDepth(point: Vec3, depth: float32): Vec3 {
	return point.scaled(depth / point.z);
}

// compute_aabb_for_cluster, as the sphere around the box.
export function clusterSphere(this setup: ClusterSetup, x: int32, y: int32, z: int32): ViewSphere {
	const grid: ClusterGrid = setup.grid;
	const lowX: float32 = (x * grid.tileWidth) as float32;
	const lowY: float32 = (y * grid.tileHeight) as float32;
	const highX: float32 = lowX + (grid.tileWidth as float32);
	const highY: float32 = lowY + (grid.tileHeight as float32);
	const a: Vec3 = setup.screenToView(lowX, lowY, 0.0);
	const b: Vec3 = setup.screenToView(highX, highY, 0.0);
	let low: Vec3;
	let high: Vec3;
	if (setup.orthographic) {
		const depthA: float32 = zSliceToDepth(setup.near, setup.far, grid.z, z, true);
		const depthB: float32 = zSliceToDepth(setup.near, setup.far, grid.z, z + 1, true);
		low = minOf(vec3(a.x, a.y, depthA), vec3(b.x, b.y, depthB));
		high = maxOf(vec3(a.x, a.y, depthA), vec3(b.x, b.y, depthB));
	} else {
		const clusterNear: float32 = zSliceToDepth(setup.near, setup.far, grid.z, z, false);
		const clusterFar: float32 = zSliceToDepth(setup.near, setup.far, grid.z, z + 1, false);
		const aNear: Vec3 = lineToDepth(a, clusterNear);
		const aFar: Vec3 = lineToDepth(a, clusterFar);
		const bNear: Vec3 = lineToDepth(b, clusterNear);
		const bFar: Vec3 = lineToDepth(b, clusterFar);
		low = minOf(minOf(aNear, aFar), minOf(bNear, bFar));
		high = maxOf(maxOf(aNear, aFar), maxOf(bNear, bFar));
	}
	const half: Vec3 = (high - low).scaled(0.5);
	return { center: (low + high).scaled(0.5), radius: half.length() };
}

export function setupOf(
	config: ClusterConfig,
	grid: ClusterGrid,
	view: CameraView,
	screenWidth: int32,
	screenHeight: int32,
	previousFarthestZ: float32 | null,
): ClusterSetup {
	const viewFromWorld: Mat4 = view.basis.makeCameraMatrix(view.eye);
	const clipFromView: Mat4 = viewFromWorld.inverseAffine() * view.viewProj;
	const viewFromClip: Mat4 = view.inverseViewProj * viewFromWorld;
	const orthographic: boolean = clipFromView.m44 > 0.5;
	const projectionNear: float32 = -clipFromView.m43 / clipFromView.m33;
	let farDepth: float32 = DEFAULT_FAR_DEPTH;
	const far: ClusterFar = config.far;
	match (far.kind) {
		ClusterFarKind.MaxLightRange => {
			if (previousFarthestZ !== null) { farDepth = previousFarthestZ; }
		},
		ClusterFarKind.Constant => { farDepth = far.depth; },
	}
	let near: float32 = config.firstSliceDepth;
	if (orthographic) {
		near = projectionNear;
	} else if (grid.z == 1) {
		near = Math.max(near, farDepth);
	}
	farDepth = Math.max(farDepth, near);
	let zDepths: Vec<float32> = [];
	for (let z = 0; z <= grid.z; z++) {
		zDepths.push(zSliceToDepth(near, farDepth, grid.z, z, orthographic));
	}
	return {
		grid: grid,
		screenWidth: screenWidth,
		screenHeight: screenHeight,
		orthographic: orthographic,
		projectionNear: projectionNear,
		near: near,
		far: farDepth,
		factors: clusterFactors(near, farDepth, grid.z as float32, orthographic),
		clipFromView: clipFromView,
		viewFromClip: viewFromClip,
		viewFromWorld: viewFromWorld,
		xPlanes: xPlanesOf(grid, viewFromClip, orthographic),
		yPlanes: yPlanesOf(grid, viewFromClip, orthographic),
		zDepths: zDepths,
	};
}
