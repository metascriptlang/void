export enum ClusterError {
	ScreenSize,
	ZSlices,
	Total,
	Dimensions,
	FirstSliceDepth,
	FarDepth,
	Range,
	Position,
	Direction,
	Angle,
}

export enum ClusterLayoutKind {
	FixedZ,
	Xyz,
}

// FixedZ: `total` clusters over `zSlices` depth slices with square tiles; Xyz: the counts as given.
export struct ClusterLayout = match (kind: ClusterLayoutKind) {
	ClusterLayoutKind.FixedZ => { total: int32, zSlices: int32 },
	ClusterLayoutKind.Xyz => { x: int32, y: int32, z: int32 },
};

export enum ClusterFarKind {
	MaxLightRange,
	Constant,
}

// Where the last slice ends: at the farthest light of the previous frame, or at `depth`.
export struct ClusterFar = match (kind: ClusterFarKind) {
	ClusterFarKind.MaxLightRange => {},
	ClusterFarKind.Constant => { depth: float32 },
};

export struct ClusterConfig {
	layout: ClusterLayout;
	firstSliceDepth: float32;
	far: ClusterFar;
}

export struct ClusterGrid {
	x: int32;
	y: int32;
	z: int32;
	tileWidth: int32;
	tileHeight: int32;
}

export struct ClusterFactors {
	x: float32;
	y: float32;
}

// ClusterConfig::default: 24 slices, square tiles, at most 4096 clusters, the first slice ending
// at 5 and the last at the previous frame's farthest light.
export function defaults(this typeof ClusterConfig): ClusterConfig {
	return {
		layout: { kind: ClusterLayoutKind.FixedZ, total: 4096, zSlices: 24 },
		firstSliceDepth: 5.0,
		far: { kind: ClusterFarKind.MaxLightRange },
	};
}

function lnOf(value: float32): float32 { return Math.log(value as float64) as float32; }

function powOf(base: float32, exponent: float32): float32 {
	return Math.pow(base as float64, exponent as float64) as float32;
}

export function sqrtOf(value: float32): float32 { return Math.sqrt(value as float64) as float32; }

// ClusterConfig::dimensions_for_screen_size followed by Clusters::update: the requested counts,
// then the tile size that covers the screen with them and the counts that tile size needs.
export function gridFor(
	config: ClusterConfig,
	screenWidth: int32,
	screenHeight: int32,
): Result<ClusterGrid, ClusterError> {
	if (screenWidth < 1 || screenHeight < 1) { return Result.err(ClusterError.ScreenSize); }
	let requestedX: int32 = 0;
	let requestedY: int32 = 0;
	let requestedZ: int32 = 0;
	const layout: ClusterLayout = config.layout;
	match (layout.kind) {
		ClusterLayoutKind.FixedZ => {
			if (layout.zSlices < 1) { return Result.err(ClusterError.ZSlices); }
			if (layout.total < layout.zSlices) { return Result.err(ClusterError.Total); }
			const aspect: float32 = (screenWidth as float32) / (screenHeight as float32);
			const perLayer: float32 = (layout.total as float32) / (layout.zSlices as float32);
			const rows: float32 = sqrtOf(perLayer / aspect);
			requestedX = (rows * aspect) as int32;
			requestedY = rows as int32;
			if (requestedX == 0) {
				requestedX = 1;
				requestedY = perLayer as int32;
			}
			if (requestedY == 0) {
				requestedX = perLayer as int32;
				requestedY = 1;
			}
			requestedZ = layout.zSlices;
		},
		ClusterLayoutKind.Xyz => {
			if (layout.x < 1 || layout.y < 1 || layout.z < 1) {
				return Result.err(ClusterError.Dimensions);
			}
			requestedX = layout.x;
			requestedY = layout.y;
			requestedZ = layout.z;
		},
	}
	const width: float32 = screenWidth as float32;
	const height: float32 = screenHeight as float32;
	const tileWidth: int32 = Math.max(Math.ceil(width / (requestedX as float32)) as int32, 1);
	const tileHeight: int32 = Math.max(Math.ceil(height / (requestedY as float32)) as int32, 1);
	return Result.ok({
		x: Math.max(Math.ceil(width / (tileWidth as float32)) as int32, 1),
		y: Math.max(Math.ceil(height / (tileHeight as float32)) as int32, 1),
		z: requestedZ,
		tileWidth: tileWidth,
		tileHeight: tileHeight,
	});
}

// calculate_cluster_factors. Orthographic slices are linear in depth, perspective ones
// logarithmic after the first.
export function clusterFactors(
	near: float32,
	far: float32,
	zSlices: float32,
	orthographic: boolean,
): ClusterFactors {
	if (orthographic) {
		return { x: near, y: zSlices / (far - near) };
	}
	const slicesOfLnFarOverNear: float32 = (zSlices - 1.0) / lnOf(far / near);
	return { x: slicesOfLnFarOverNear, y: lnOf(near) * slicesOfLnFarOverNear };
}

// z_slice_to_view_z, as a depth: where slice `zSlice` begins; `zSlices` is the far end.
export function zSliceToDepth(
	near: float32,
	far: float32,
	zSlices: int32,
	zSlice: int32,
	orthographic: boolean,
): float32 {
	if (orthographic) {
		return near + (far - near) * (zSlice as float32) / (zSlices as float32);
	}
	if (zSlice == 0) { return 0.0; }
	if (zSlices == 1) { return far; }
	return near * powOf(far / near, ((zSlice - 1) as float32) / ((zSlices - 1) as float32));
}

// A float that Rust's saturating `as u32` would turn into a cell: NaN and anything below one cell
// is the first, anything past the last is the last.
export function cellOf(position: float32, cells: int32): int32 {
	if (!(position > 0.0)) { return 0; }
	if (position >= (cells as float32)) { return cells - 1; }
	return position as int32;
}

// view_z_to_z_slice
export function depthToZSlice(
	factors: ClusterFactors,
	zSlices: int32,
	depth: float32,
	orthographic: boolean,
): int32 {
	const slice: float32 = orthographic
		? Math.floor(((depth - factors.x) * factors.y) as float64) as float32
		: lnOf(depth) * factors.x - factors.y + 1.0;
	return cellOf(slice, zSlices);
}
