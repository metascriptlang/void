// A share of the noise a step reads: the field at the start positions of particles [start, end), which is
// all of a step a thread can work out alone (noiseFanOut.cms).

import { POS_X, POS_Y, POS_Z } from "./columns";
import { BATCH } from "./curve";
import { NoiseDrift, noiseDirections, noiseField } from "./noise";
import { Vec4f, vec3f } from "../shader/std";

// Turbulence's directions, from `strength` and `scale`, or the Noise module's field, from `octaves` and `quality`.
export struct NoiseRead {
	directions: boolean;
	strength: float32;
	scale: float32;
	octaves: Vec4f;
	quality: float32;
	drift: NoiseDrift;
}

export function noiseBatch(
	read: NoiseRead, px: float32[BATCH], py: float32[BATCH], pz: float32[BATCH], m: int32,
	ref outX: float32[BATCH], ref outY: float32[BATCH], ref outZ: float32[BATCH],
): void {
	if (read.directions) {
		noiseDirections(px, py, pz, m, read.strength, read.scale, read.drift, outX, outY, outZ);
		return;
	}
	for (let k = 0; k < m; k++) {
		const v = noiseField(vec3f(px[k], py[k], pz[k]), read.octaves, read.quality, read.drift);
		outX[k] = v.x;
		outY[k] = v.y;
		outZ[k] = v.z;
	}
}

// Every x, then every y, then every z.
export function noiseRange(columns: Readonly<Vec<float32>>, stride: int32, read: NoiseRead, start: int32, end: int32): Vec<float32> {
	const n: int32 = end - start;
	let out: Vec<float32> = new Array(n * 3);
	let px: float32[BATCH] = [0.0]; let py: float32[BATCH] = [0.0]; let pz: float32[BATCH] = [0.0];
	let vx: float32[BATCH] = [0.0]; let vy: float32[BATCH] = [0.0]; let vz: float32[BATCH] = [0.0];
	for (let at = 0; at < n; at += BATCH) {
		const m: int32 = n - at < BATCH ? n - at : BATCH;
		const from: int32 = start + at;
		{ const xs = columns[POS_X * stride + from..POS_X * stride + from + m]; for (let k = 0; k < m; k++) { px[k] = xs[k]; } }
		{ const ys = columns[POS_Y * stride + from..POS_Y * stride + from + m]; for (let k = 0; k < m; k++) { py[k] = ys[k]; } }
		{ const zs = columns[POS_Z * stride + from..POS_Z * stride + from + m]; for (let k = 0; k < m; k++) { pz[k] = zs[k]; } }
		noiseBatch(read, px, py, pz, m, vx, vy, vz);
		{ let to = out[at..at + m]; for (let k = 0; k < m; k++) { to[k] = vx[k]; } }
		{ let to = out[n + at..n + at + m]; for (let k = 0; k < m; k++) { to[k] = vy[k]; } }
		{ let to = out[2 * n + at..2 * n + at + m]; for (let k = 0; k < m; k++) { to[k] = vz[k]; } }
	}
	return out;
}
