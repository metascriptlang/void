// How the GPU target holds an asset's trails and what it cannot hold, apart from the kernels of
// gpuTrails.ms so that a build without compute can ask.

import { ParticleSystemAsset } from "./asset";
import { CompiledCurves } from "./compiled";
import { CompiledMinMaxCurve } from "./curve";
import { SIM_TABLE_ROWS, SimTables, putMinMaxCurve, putMinMaxGradient, tableWriter } from "./simTables";
import { maxTrailSeconds, recordsTrails, ringPoints } from "./trailRing";
import { Vec4f, vec4f } from "../shader/std";

// WebGPU's default maxStorageBufferBindingSize, which every buffer of a GPU target's trails keeps to.
const TRAIL_BUFFER_BYTES: float64 = 134217728.0;
// One Program.ParticleVisual instance.
const QUAD_BYTES: float64 = 144.0;

// How an asset's trails are held: rings a slot and points a ring, or ribbons.
export struct TrailShape {
	ringsEach: int32;
	pointsEach: int32;
	ribbons: int32;
}

function lowest(c: CompiledMinMaxCurve): float32 {
	const flipped: CompiledMinMaxCurve = { ...c, scalar: -c.scalar, minScalar: -c.minScalar };
	return -flipped.maxValue();
}

export function trailShape(a: ParticleSystemAsset, c: CompiledCurves, step: float64): TrailShape {
	if (!recordsTrails(a)) {
		return { ringsEach: 0, pointsEach: 0, ribbons: a.trails.ribbonCount > 0 ? a.trails.ribbonCount : 1 };
	}
	let rings: int32 = 1;
	if (!a.trails.dieWithParticles) {
		// A trail lasts maxTrailSeconds past its particle; the slot lives through at least this many
		// other particles before it needs that ring again.
		rings = rings + (Math.ceil(maxTrailSeconds(a, c) / (lowest(c.startLifetime) as float64)) as int32);
	}
	return { ringsEach: rings, pointsEach: ringPoints(a, c, step), ribbons: 0 };
}

// The curves and gradients a trail's look reads on the GPU, and the rows they start at.
export struct TrailTables {
	tables: SimTables;
	looks: Vec4f;
}

export function trailTables(a: Borrow<ParticleSystemAsset>, c: Borrow<CompiledCurves>): Result<TrailTables, string> {
	let w = tableWriter(0);
	const width = putMinMaxCurve(w, c.trailWidth);
	const overLifetime = putMinMaxGradient(w, a.trails.colorOverLifetime);
	const overTrail = putMinMaxGradient(w, a.trails.colorOverTrail);
	if (w.used > SIM_TABLE_ROWS) {
		return Result.err(`trails whose curves need ${w.used} table rows, past the GPU table's ${SIM_TABLE_ROWS}`);
	}
	return Result.ok({
		tables: w.tables, looks: vec4f(width as float32, overLifetime as float32, overTrail as float32, 0.0),
	});
}

// What keeps the asset's trails on the CPU, or "" when the GPU target draws them, for `capacity`
// particles that record a point every `step` seconds (system.ms trailStep).
export function trailGap(
	a: ParticleSystemAsset, c: CompiledCurves, capacity: int32, step: float64,
): string {
	if (!a.trails.enabled) { return ""; }
	const tables = trailTables(a, c);
	if (!tables.ok) { return tables.error; }
	if (recordsTrails(a) && !a.trails.dieWithParticles && !(lowest(c.startLifetime) > 0.0)) {
		return "trails that outlive particles whose lifetime can be 0";
	}
	const shape = trailShape(a, c, step);
	const segments: float64 = shape.ribbons > 0 ? capacity as float64 :
		(capacity as float64) * (shape.ringsEach as float64) * (shape.pointsEach as float64);
	if (segments * QUAD_BYTES > TRAIL_BUFFER_BYTES) {
		return `trails of up to ${segments} segments, past the ${Math.floor(TRAIL_BUFFER_BYTES / QUAD_BYTES)} one buffer holds`;
	}
	return "";
}
