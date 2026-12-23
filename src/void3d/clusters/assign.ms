import { Vec3, Vec4, vec3, vec4 } from "../../math/math3d";
import { sqrtf } from "../../math/mat4";
import { CameraView } from "../camera";
import { Frustum3D } from "../frustum";
import {
	ClusterError,
	ClusterFarKind,
	ClusterFar,
	ClusterConfig,
	ClusterGrid,
	gridFor,
} from "./grid";
import {
	ViewSphere,
	ClusterCell,
	ClusterRange,
	ClusterSetup,
	cellAt,
	coveredRange,
	clusterSphere,
	setupOf,
} from "./viewGrid";

export enum ClusterLightKind {
	Point,
	Spot,
}

// `direction` is where a spot light shines, and `outerHalfAngle` the cone's angle from that axis;
// a point light ignores both.
export struct ClusterLight {
	kind: ClusterLightKind;
	position: Vec3;
	range: float32;
	direction: Vec3;
	outerHalfAngle: float32;
}

// Cluster (x, y, z) is `(y * grid.x + x) * grid.z + z`. Its lights are
// `lightIndices[offsets[i] .. offsets[i] + counts[i]]`, indices into the input span, the first
// `pointCounts[i]` of them point lights.
export struct ClusterAssignment {
	grid: ClusterGrid;
	near: float32;
	far: float32;
	farthestZ: float32;
	offsets: Vec<int32>;
	counts: Vec<int32>;
	pointCounts: Vec<int32>;
	lightIndices: Vec<int32>;
}

// project_to_plane_z: the circle where the sphere meets the plane at `depth`, as a sphere.
function projectToPlaneZ(this sphere: ViewSphere, depth: float32): ViewSphere | null {
	const distance: float32 = depth - sphere.center.z;
	if (Math.abs(distance) > sphere.radius) { return null; }
	return {
		center: vec3(sphere.center.x, sphere.center.y, depth),
		radius: sqrtf(sphere.radius * sphere.radius - distance * distance),
	};
}

// project_to_plane_y
function projectToPlaneY(
	this sphere: ViewSphere,
	plane: Vec4,
	orthographic: boolean,
): ViewSphere | null {
	const distance: float32 = orthographic
		? plane.w - sphere.center.y
		: -(sphere.center.y * plane.y + sphere.center.z * plane.z);
	if (Math.abs(distance) > sphere.radius) { return null; }
	return {
		center: sphere.center + vec3(plane.x, plane.y, plane.z).scaled(distance),
		radius: sqrtf(sphere.radius * sphere.radius - distance * distance),
	};
}

// get_distance_x: how far the point is to the right of the plane.
function distanceX(plane: Vec4, point: Vec3, orthographic: boolean): float32 {
	if (orthographic) { return point.x - plane.w; }
	return plane.x * point.x + plane.z * point.z;
}

// The spot light's cone against a cluster's bounding sphere, after Wronski's "Cull that cone".
// `back` points from the cone's tip away from where it shines, in view space.
function spotReaches(this light: PlacedLight, cluster: ViewSphere): boolean {
	const offset: Vec3 = light.sphere.center - cluster.center;
	const alongAxis: float32 = offset.dot(light.back);
	const closest: float32 =
		light.angleCos * sqrtf(offset.lengthSquared() - alongAxis * alongAxis) -
		alongAxis * light.angleSin;
	const angleCull: boolean = closest > cluster.radius;
	const frontCull: boolean = alongAxis > cluster.radius + light.sphere.radius;
	const backCull: boolean = alongAxis < -cluster.radius;
	return !angleCull && !frontCull && !backCull;
}

function validate(this light: ClusterLight): Result<void, ClusterError> {
	if (!Number.isFinite(light.position.x) || !Number.isFinite(light.position.y) ||
		!Number.isFinite(light.position.z)) {
		return Result.err(ClusterError.Position);
	}
	if (!Number.isFinite(light.range) || light.range < 0.0) {
		return Result.err(ClusterError.Range);
	}
	if (light.kind == ClusterLightKind.Spot) {
		const direction: Vec3 = light.direction;
		if (!Number.isFinite(direction.x) || !Number.isFinite(direction.y) ||
			!Number.isFinite(direction.z) || direction.lengthSquared() <= 0.0) {
			return Result.err(ClusterError.Direction);
		}
		if (!Number.isFinite(light.outerHalfAngle)) { return Result.err(ClusterError.Angle); }
	}
	return Result.ok(null);
}

function checkInputs(
	config: ClusterConfig,
	previousFarthestZ: float32 | null,
	lights: Readonly<Span<ClusterLight>>,
): Result<void, ClusterError> {
	if (!Number.isFinite(config.firstSliceDepth) || config.firstSliceDepth <= 0.0) {
		return Result.err(ClusterError.FirstSliceDepth);
	}
	const far: ClusterFar = config.far;
	if (far.kind == ClusterFarKind.Constant && !Number.isFinite(far.depth)) {
		return Result.err(ClusterError.FarDepth);
	}
	if (previousFarthestZ !== null && !Number.isFinite(previousFarthestZ)) {
		return Result.err(ClusterError.FarDepth);
	}
	for (const light of lights) {
		const _checked = try light.validate();
	}
	return Result.ok(null);
}

// The per-cluster and per-pair storage assignLightsInto rebuilds each frame, kept by its caller
// and grown only when the grid or the pair count outgrows it.
export struct ClusterScratch {
	known: Vec<boolean>;
	spheres: Vec<ViewSphere>;
	filled: Vec<int32>;
	pairClusters: Vec<int32>;
	pairLights: Vec<int32>;
}

export function create(this typeof ClusterScratch): ClusterScratch {
	return { known: [], spheres: [], filled: [], pairClusters: [], pairLights: [] };
}

function resetClusters(ref scratch: ClusterScratch, clusterCount: int32): void {
	while ((scratch.known.length as int32) < clusterCount) {
		scratch.known.push(false);
		scratch.spheres.push({ center: vec3(0.0, 0.0, 0.0), radius: 0.0 });
		scratch.filled.push(0);
	}
	for (let i = 0; i < clusterCount; i++) {
		scratch.known[i] = false;
		scratch.filled[i] = 0;
	}
}

function setPair(ref scratch: ClusterScratch, at: int32, cluster: int32, light: int32): void {
	if (at < (scratch.pairClusters.length as int32)) {
		scratch.pairClusters[at] = cluster;
		scratch.pairLights[at] = light;
	} else {
		scratch.pairClusters.push(cluster);
		scratch.pairLights.push(light);
	}
}

export function assignLights(
	config: ClusterConfig,
	view: CameraView,
	screenWidth: int32,
	screenHeight: int32,
	previousFarthestZ: float32 | null,
	lights: Readonly<Span<ClusterLight>>,
): Result<ClusterAssignment, ClusterError> {
	let scratch: ClusterScratch = ClusterScratch.create();
	return assignLightsInto(scratch, config, view, screenWidth, screenHeight, previousFarthestZ,
		lights);
}

// The clusters, in z-fastest order, that each light reaches: Bevy visits every point light and
// then every spot light, so a cluster lists its point lights first.
export function assignLightsInto(
	ref scratch: ClusterScratch,
	config: ClusterConfig,
	view: CameraView,
	screenWidth: int32,
	screenHeight: int32,
	previousFarthestZ: float32 | null,
	lights: Readonly<Span<ClusterLight>>,
): Result<ClusterAssignment, ClusterError> {
	const grid: ClusterGrid = try gridFor(config, screenWidth, screenHeight);
	const _checked = try checkInputs(config, previousFarthestZ, lights);
	const setup: ClusterSetup =
		setupOf(config, grid, view, screenWidth, screenHeight, previousFarthestZ);
	const frustum: Frustum3D = Frustum3D.fromMatrix(view.viewProj);
	const clusterCount: int32 = grid.x * grid.y * grid.z;
	resetClusters(scratch, clusterCount);
	let pointCounts: Vec<int32> = zeros(clusterCount);
	let pairCount: int32 = 0;
	let farthestZ: float32 = 0.0;
	for (let pass = 0; pass < 2; pass++) {
		const kind: ClusterLightKind = pass == 0 ? ClusterLightKind.Point : ClusterLightKind.Spot;
		for (let light = 0; light < lights.length; light++) {
			const source: ClusterLight = lights[light];
			if (source.kind != kind) { continue; }
			if (!frustum.intersectsSphere(source.position, source.range)) { continue; }
			const placed: PlacedLight = setup.placeLight(source);
			farthestZ = Math.max(farthestZ, placed.sphere.center.z + source.range);
			pairCount = pairLight(scratch, pointCounts, pairCount, setup, placed, light as int32);
		}
	}
	const counts: Vec<int32> = countPairs(scratch, clusterCount, pairCount);
	const offsets: Vec<int32> = runningSum(counts);
	const lightIndices: Vec<int32> = groupPairs(scratch, offsets, pairCount);
	return Result.ok({
		grid: grid,
		near: setup.near,
		far: setup.far,
		farthestZ: farthestZ,
		offsets: offsets,
		counts: counts,
		pointCounts: pointCounts,
		lightIndices: lightIndices,
	});
}

struct PlacedLight {
	kind: ClusterLightKind;
	sphere: ViewSphere;
	covered: ClusterRange;
	back: Vec3;
	angleSin: float32;
	angleCos: float32;
	zCenter: int32;
	hasZCenter: boolean;
	yCenter: int32;
	hasYCenter: boolean;
}

function placeLight(this setup: ClusterSetup, light: ClusterLight): PlacedLight {
	const sphere: ViewSphere = {
		center: light.position * setup.viewFromWorld,
		radius: light.range,
	};
	const centerClip: Vec4 = vec4(sphere.center.x, sphere.center.y, sphere.center.z, 1.0)
		* setup.clipFromView;
	const centerNdcY: float32 = centerClip.y / centerClip.w;
	const centerCell: ClusterCell =
		setup.cellAt(centerClip.x / centerClip.w, centerNdcY, sphere.center.z);
	return {
		kind: light.kind,
		sphere: sphere,
		covered: setup.coveredRange(sphere),
		back: light.direction.scaled(-1.0).transformDirection(setup.viewFromWorld).normalized(),
		angleSin: Math.sin(light.outerHalfAngle as float64) as float32,
		angleCos: Math.cos(light.outerHalfAngle as float64) as float32,
		zCenter: centerCell.z,
		hasZCenter: setup.orthographic
			? sphere.center.z >= setup.projectionNear
			: sphere.center.z < 0.0 || sphere.center.z >= setup.projectionNear,
		yCenter: centerNdcY < -1.0 ? setup.grid.y + 1 : centerCell.y,
		hasYCenter: !(centerNdcY > 1.0),
	};
}

function pairLight(
	ref scratch: ClusterScratch,
	ref pointCounts: Vec<int32>,
	pairsBefore: int32,
	setup: ClusterSetup,
	placed: PlacedLight,
	light: int32,
): int32 {
	const grid: ClusterGrid = setup.grid;
	const covered: ClusterRange = placed.covered;
	let pairCount: int32 = pairsBefore;
	for (let z = covered.min.z; z <= covered.max.z; z++) {
		const zSphere: ViewSphere | null = setup.sphereInSlice(placed, z);
		if (zSphere === null) { continue; }
		for (let y = covered.min.y; y <= covered.max.y; y++) {
			const ySphere: ViewSphere | null = setup.sphereInRow(placed, zSphere, y);
			if (ySphere === null) { continue; }
			const minX: int32 = setup.firstColumn(covered, ySphere);
			const maxX: int32 = setup.lastColumn(covered, ySphere, minX);
			for (let x = minX; x <= maxX; x++) {
				const cluster: int32 = (y * grid.x + x) * grid.z + z;
				if (placed.kind == ClusterLightKind.Spot) {
					if (!scratch.known[cluster]) {
						scratch.spheres[cluster] = setup.clusterSphere(x, y, z);
						scratch.known[cluster] = true;
					}
					if (!placed.spotReaches(scratch.spheres[cluster])) { continue; }
				} else {
					pointCounts[cluster] += 1;
				}
				setPair(scratch, pairCount, cluster, light);
				pairCount += 1;
			}
		}
	}
	return pairCount;
}

function sphereInSlice(this setup: ClusterSetup, placed: PlacedLight, z: int32): ViewSphere | null {
	if (placed.hasZCenter && z == placed.zCenter) { return placed.sphere; }
	const plane: float32 = placed.hasZCenter && z < placed.zCenter
		? setup.zDepths[z + 1]
		: setup.zDepths[z];
	return placed.sphere.projectToPlaneZ(plane);
}

function sphereInRow(
	this setup: ClusterSetup,
	placed: PlacedLight,
	zSphere: ViewSphere,
	y: int32,
): ViewSphere | null {
	if (placed.hasYCenter && y == placed.yCenter) { return zSphere; }
	const plane: Vec4 = placed.hasYCenter && y < placed.yCenter
		? setup.yPlanes[y + 1]
		: setup.yPlanes[y];
	return zSphere.projectToPlaneY(plane, setup.orthographic);
}

function firstColumn(this setup: ClusterSetup, covered: ClusterRange, sphere: ViewSphere): int32 {
	let minX: int32 = covered.min.x;
	while (minX < covered.max.x &&
		!(-distanceX(setup.xPlanes[minX + 1], sphere.center, setup.orthographic)
			+ sphere.radius > 0.0)) {
		minX += 1;
	}
	return minX;
}

function lastColumn(
	this setup: ClusterSetup,
	covered: ClusterRange,
	sphere: ViewSphere,
	minX: int32,
): int32 {
	let maxX: int32 = covered.max.x;
	while (maxX > minX &&
		!(distanceX(setup.xPlanes[maxX], sphere.center, setup.orthographic)
			+ sphere.radius > 0.0)) {
		maxX -= 1;
	}
	return maxX;
}

function zeros(count: int32): Vec<int32> {
	let values: Vec<int32> = [];
	for (let i = 0; i < count; i++) { values.push(0); }
	return values;
}

function countPairs(scratch: ClusterScratch, clusterCount: int32, pairCount: int32): Vec<int32> {
	let counts: Vec<int32> = zeros(clusterCount);
	for (let i = 0; i < pairCount; i++) { counts[scratch.pairClusters[i]] += 1; }
	return counts;
}

function runningSum(counts: Readonly<Span<int32>>): Vec<int32> {
	let offsets: Vec<int32> = [];
	let running: int32 = 0;
	for (const count of counts) {
		offsets.push(running);
		running += count;
	}
	return offsets;
}

function groupPairs(
	ref scratch: ClusterScratch,
	offsets: Readonly<Span<int32>>,
	pairCount: int32,
): Vec<int32> {
	let lightIndices: Vec<int32> = zeros(pairCount);
	for (let i = 0; i < pairCount; i++) {
		const cluster: int32 = scratch.pairClusters[i];
		lightIndices[offsets[cluster] + scratch.filled[cluster]] = scratch.pairLights[i];
		scratch.filled[cluster] += 1;
	}
	return lightIndices;
}
