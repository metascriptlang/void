const TESSELLATION_TOLERANCE: float32 = 0.05;
const DISTANCE_TOLERANCE: float32 = 0.01;

// nsvg__PointFlags.
export enum PointFlag {
	Corner,
	Bevel,
	Left,
}

export const SMOOTH: BitSet<PointFlag> = 0 as BitSet<PointFlag>;
export const CORNER: BitSet<PointFlag> = SMOOTH.incl(PointFlag.Corner);

export class Rasterizer {
	tessTol: float32 = TESSELLATION_TOLERANCE;
	distTol: float32 = DISTANCE_TOLERANCE;
	ex0: float32[] = [];
	ey0: float32[] = [];
	ex1: float32[] = [];
	ey1: float32[] = [];
	edir: int32[] = [];
	nedges: int32 = 0;
	px: float32[] = [];
	py: float32[] = [];
	pdx: float32[] = [];
	pdy: float32[] = [];
	plen: float32[] = [];
	pdmx: float32[] = [];
	pdmy: float32[] = [];
	pflags: BitSet<PointFlag>[] = [];
	npoints: int32 = 0;
	qx: float32[] = [];
	qy: float32[] = [];
	qflags: BitSet<PointFlag>[] = [];
	nq: int32 = 0;
	ndx: float32 = 0.0;
	ndy: float32 = 0.0;
	ax: int32[] = [];
	adx: int32[] = [];
	aey: float32[] = [];
	adir: int32[] = [];
	anext: int32[] = [];
	na: int32 = 0;
	freelist: int32 = -1;
	scanline: uint8[] = [];
	xmin: int32 = 0;
	xmax: int32 = 0;
	width: int32 = 0;
	height: int32 = 0;
}
