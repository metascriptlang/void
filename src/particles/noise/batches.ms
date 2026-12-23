import { Vec3, vec3 } from "../../math/math3d";
import { BATCH, pcgHash } from "../curve";
import { Vec4f, floor, sqrt } from "../../shader/std";
import {
	PRIME_X, PRIME_Y, PRIME_Z, PRIME_W, SHEET_SALT_1, SHEET_SALT_2, LATTICE_MASK, BYTE_UNIT,
	NoiseDrift, fade, bitsOf,
} from "./lattice";
import { noiseDirection } from "./samples";

// How many particles noiseFields and noiseDirections take together: what they keep of them, up to 9
// KB, stays in the first cache of any CPU.
const LANES: int32 = 32;

// noiseField of `m` particles, the same to the bit: the three sheets read one cell at one place, so
// its corners' weights and offsets serve them all.
export function noiseFields(
	px: Borrow<float32[BATCH]>, py: Borrow<float32[BATCH]>, pz: Borrow<float32[BATCH]>, m: int32,
	octaves: Vec4f, quality: float32, drift: NoiseDrift,
	ref outX: float32[BATCH], ref outY: float32[BATCH], ref outZ: float32[BATCH],
): void {
	const sheets: int32 = quality == 0.0 ? 1 : (quality == 1.0 ? 2 : 3);
	const count: int32 = octaves.y as int32;
	let total: float32 = 0.0;
	let share: float32 = 1.0;
	for (let o = 0; o < count; o++) {
		total = total + share;
		share = share * octaves.z;
	}
	const mean: float32 = total > 0.0 ? 1.0 / total : 1.0;
	let cellX: float32[LANES] = [0.0]; let cellY: float32[LANES] = [0.0];
	let cellZ: float32[LANES] = [0.0]; let cellW: float32[LANES] = [0.0];
	let hx: uint32[LANES * 2] = [0]; let hy: uint32[LANES * 2] = [0];
	let hz: uint32[LANES * 2] = [0]; let hw: uint32[LANES * 2] = [0];
	let x: float32[LANES * 2] = [0.0]; let y: float32[LANES * 2] = [0.0];
	let z: float32[LANES * 2] = [0.0]; let w: float32[LANES * 2] = [0.0];
	let fx: float32[LANES * 2] = [0.0]; let fy: float32[LANES * 2] = [0.0];
	let fz: float32[LANES * 2] = [0.0]; let fw: float32[LANES * 2] = [0.0];
	let corners: uint32[LANES] = [0];
	let hashes: uint32[LANES] = [0];
	let weights: float32[LANES] = [0.0];
	for (let at = 0; at < m; at += LANES) {
		const n: int32 = m - at < LANES ? m - at : LANES;
		const xs = px[at..at + n];
		const ys = py[at..at + n];
		const zs = pz[at..at + n];
		let sums: float32[LANES * 3] = [0.0];
		let amplitude: float32 = 1.0;
		let frequency: float32 = octaves.x;
		for (let o = 0; o < count; o++) {
			let values: float32[LANES * 3] = [0.0];
			for (let k = 0; k < n; k++) {
				const qx: float32 = xs[k] * frequency;
				const qy: float32 = ys[k] * frequency;
				const qz: float32 = zs[k] * frequency;
				const skew: float32 = qx * -0.1666667 + qy * -0.1666667 + qz * -0.1666667
					+ 0.0 * -0.5;
				const sx: float32 = qx + skew + drift.fraction.x;
				const sy: float32 = qy + skew + drift.fraction.y;
				const sz: float32 = qz + skew + drift.fraction.z;
				const sw: float32 = qx * 0.5 + qy * 0.5 + qz * 0.5 + 0.0 * 0.5 + drift.fraction.w;
				cellX[k] = floor(sx);
				cellY[k] = floor(sy);
				cellZ[k] = floor(sz);
				cellW[k] = floor(sw);
				x[k] = sx - cellX[k];
				y[k] = sy - cellY[k];
				z[k] = sz - cellZ[k];
				w[k] = sw - cellW[k];
			}
			// Apart, because a checked cast keeps a loop from vectorizing.
			for (let k = 0; k < LANES; k++) {
				const lx: uint32 = (bitsOf(cellX[k]) + bitsOf(drift.cell.x)) & LATTICE_MASK;
				hx[k] = lx * PRIME_X;
				hx[LANES + k] = lx == LATTICE_MASK ? 0 : lx * PRIME_X + PRIME_X;
				const ly: uint32 = (bitsOf(cellY[k]) + bitsOf(drift.cell.y)) & LATTICE_MASK;
				hy[k] = ly * PRIME_Y;
				hy[LANES + k] = ly == LATTICE_MASK ? 0 : ly * PRIME_Y + PRIME_Y;
				const lz: uint32 = (bitsOf(cellZ[k]) + bitsOf(drift.cell.z)) & LATTICE_MASK;
				hz[k] = lz * PRIME_Z;
				hz[LANES + k] = lz == LATTICE_MASK ? 0 : lz * PRIME_Z + PRIME_Z;
				const lw: uint32 = (bitsOf(cellW[k]) + bitsOf(drift.cell.w)) & LATTICE_MASK;
				hw[k] = lw * PRIME_W;
				hw[LANES + k] = lw == LATTICE_MASK ? 0 : lw * PRIME_W + PRIME_W;
			}
			for (let k = 0; k < LANES; k++) {
				fx[LANES + k] = fade(x[k]);
				fx[k] = 1.0 - fx[LANES + k];
				x[LANES + k] = x[k] - 1.0;
				fy[LANES + k] = fade(y[k]);
				fy[k] = 1.0 - fy[LANES + k];
				y[LANES + k] = y[k] - 1.0;
				fz[LANES + k] = fade(z[k]);
				fz[k] = 1.0 - fz[LANES + k];
				z[LANES + k] = z[k] - 1.0;
				fw[LANES + k] = fade(w[k]);
				fw[k] = 1.0 - fw[LANES + k];
				w[LANES + k] = w[k] - 1.0;
			}
			for (let i: int32 = 0; i < 16; i++) {
				const sideX: int32 = (i & 1) * LANES;
				const sideY: int32 = ((i >> 1) & 1) * LANES;
				const sideZ: int32 = ((i >> 2) & 1) * LANES;
				const sideW: int32 = ((i >> 3) & 1) * LANES;
				for (let k = 0; k < LANES; k++) {
					corners[k] = hx[sideX + k] ^ hy[sideY + k] ^ hz[sideZ + k] ^ hw[sideW + k];
					weights[k] = fx[sideX + k] * fy[sideY + k] * fz[sideZ + k] * fw[sideW + k];
				}
				for (let sheet = 0; sheet < sheets; sheet++) {
					const salt: uint32 = sheet == 0
						? 0 : (sheet == 1 ? SHEET_SALT_1 : SHEET_SALT_2);
					const to: int32 = sheet * LANES;
					for (let k = 0; k < LANES; k++) { hashes[k] = pcgHash(corners[k] ^ salt); }
					for (let k = 0; k < LANES; k++) {
						const h: uint32 = hashes[k];
						const corner: float32 =
							x[sideX + k] * (((h & 255) as float32) * BYTE_UNIT - 1.0)
							+ y[sideY + k] * ((((h >> 8) & 255) as float32) * BYTE_UNIT - 1.0)
							+ z[sideZ + k] * ((((h >> 16) & 255) as float32) * BYTE_UNIT - 1.0)
							+ w[sideW + k] * (((h >> 24) as float32) * BYTE_UNIT - 1.0);
						values[to + k] = values[to + k] + corner * weights[k];
					}
				}
			}
			for (let k = 0; k < LANES * 3; k++) { sums[k] = sums[k] + values[k] * amplitude; }
			amplitude = amplitude * octaves.z;
			frequency = frequency * octaves.w;
		}
		// A component the quality leaves out is the first one's.
		const second: int32 = sheets > 1 ? LANES : 0;
		const third: int32 = sheets > 2 ? 2 * LANES : 0;
		let toX = outX[at..at + n];
		let toY = outY[at..at + n];
		let toZ = outZ[at..at + n];
		for (let k = 0; k < n; k++) {
			toX[k] = sums[k] * mean;
			toY[k] = sums[second + k] * mean;
			toZ[k] = sums[third + k] * mean;
		}
	}
}

// noiseDirection of `m` particles, the same to the bit: the corners of the cell a sheet's four
// samples share are walked once for all of them, so the hash and the sums vectorize over the
// particles. One whose samples lie in two cells takes noiseDirection. A pair of halves holds each
// corner's two sides.
export function noiseDirections(
	px: Borrow<float32[BATCH]>, py: Borrow<float32[BATCH]>, pz: Borrow<float32[BATCH]>, m: int32,
	strength: float32, scale: float32, drift: NoiseDrift,
	ref outX: float32[BATCH], ref outY: float32[BATCH], ref outZ: float32[BATCH],
): void {
	const excess: float32 = strength > 1.0 ? strength - 1.0 : 0.0;
	const e: float32 = 0.001 + excess * 70.0;
	let split: int32[LANES] = [0];
	let slopeA: float32[LANES * 3] = [0.0]; let slopeB: float32[LANES * 3] = [0.0];
	let hashes: uint32[LANES] = [0];
	let cellX: float32[LANES] = [0.0]; let cellY: float32[LANES] = [0.0];
	let cellZ: float32[LANES] = [0.0]; let cellW: float32[LANES] = [0.0];
	let hx: uint32[LANES * 2] = [0]; let hy: uint32[LANES * 2] = [0];
	let hz: uint32[LANES * 2] = [0]; let hw: uint32[LANES * 2] = [0];
	let x0: float32[LANES * 2] = [0.0]; let y0: float32[LANES * 2] = [0.0];
	let z0: float32[LANES * 2] = [0.0]; let w0: float32[LANES * 2] = [0.0];
	let fx0: float32[LANES * 2] = [0.0]; let fy0: float32[LANES * 2] = [0.0];
	let fz0: float32[LANES * 2] = [0.0]; let fw0: float32[LANES * 2] = [0.0];
	let x1: float32[LANES * 2] = [0.0]; let y1: float32[LANES * 2] = [0.0];
	let z1: float32[LANES * 2] = [0.0]; let w1: float32[LANES * 2] = [0.0];
	let fx1: float32[LANES * 2] = [0.0]; let fy1: float32[LANES * 2] = [0.0];
	let fz1: float32[LANES * 2] = [0.0]; let fw1: float32[LANES * 2] = [0.0];
	let x2: float32[LANES * 2] = [0.0]; let y2: float32[LANES * 2] = [0.0];
	let z2: float32[LANES * 2] = [0.0]; let w2: float32[LANES * 2] = [0.0];
	let fx2: float32[LANES * 2] = [0.0]; let fy2: float32[LANES * 2] = [0.0];
	let fz2: float32[LANES * 2] = [0.0]; let fw2: float32[LANES * 2] = [0.0];
	let x3: float32[LANES * 2] = [0.0]; let y3: float32[LANES * 2] = [0.0];
	let z3: float32[LANES * 2] = [0.0]; let w3: float32[LANES * 2] = [0.0];
	let fx3: float32[LANES * 2] = [0.0]; let fy3: float32[LANES * 2] = [0.0];
	let fz3: float32[LANES * 2] = [0.0]; let fw3: float32[LANES * 2] = [0.0];
	let v0: float32[LANES] = [0.0]; let v1: float32[LANES] = [0.0];
	let v2: float32[LANES] = [0.0]; let v3: float32[LANES] = [0.0];
	for (let at = 0; at < m; at += LANES) {
		const n: int32 = m - at < LANES ? m - at : LANES;
		const xs = px[at..at + n];
		const ys = py[at..at + n];
		const zs = pz[at..at + n];
		let outs: float32[LANES * 3] = [0.0];
		for (let k = 0; k < n; k++) { split[k] = 0; }
		for (let sheet = 0; sheet < 3; sheet++) {
			const salt: uint32 = sheet == 0 ? 0 : (sheet == 1 ? SHEET_SALT_1 : SHEET_SALT_2);
			// The axes the sheet's samples step along: Y and Z, X and Z, X and Y.
			const ax: float32 = sheet == 0 ? 0.0 : 1.0;
			const ay: float32 = sheet == 0 ? 1.0 : 0.0;
			const by: float32 = sheet == 2 ? 1.0 : 0.0;
			const bz: float32 = sheet == 2 ? 0.0 : 1.0;
			for (let k = 0; k < n; k++) {
				const x: float32 = xs[k] * scale;
				const y: float32 = ys[k] * scale;
				const z: float32 = zs[k] * scale;
				const qx0: float32 = x + ax * e;
				const qy0: float32 = y + ay * e;
				const qz0: float32 = z + 0.0 * e;
				const skew0: float32 = qx0 * -0.1666667 + qy0 * -0.1666667 + qz0 * -0.1666667
					+ 0.0 * -0.5;
				const sx0: float32 = qx0 + skew0 + drift.fraction.x;
				const sy0: float32 = qy0 + skew0 + drift.fraction.y;
				const sz0: float32 = qz0 + skew0 + drift.fraction.z;
				const sw0: float32 = qx0 * 0.5 + qy0 * 0.5 + qz0 * 0.5 + 0.0 * 0.5
					+ drift.fraction.w;
				const qx1: float32 = x - ax * e;
				const qy1: float32 = y - ay * e;
				const qz1: float32 = z - 0.0 * e;
				const skew1: float32 = qx1 * -0.1666667 + qy1 * -0.1666667 + qz1 * -0.1666667
					+ 0.0 * -0.5;
				const sx1: float32 = qx1 + skew1 + drift.fraction.x;
				const sy1: float32 = qy1 + skew1 + drift.fraction.y;
				const sz1: float32 = qz1 + skew1 + drift.fraction.z;
				const sw1: float32 = qx1 * 0.5 + qy1 * 0.5 + qz1 * 0.5 + 0.0 * 0.5
					+ drift.fraction.w;
				const qx2: float32 = x + 0.0 * e;
				const qy2: float32 = y + by * e;
				const qz2: float32 = z + bz * e;
				const skew2: float32 = qx2 * -0.1666667 + qy2 * -0.1666667 + qz2 * -0.1666667
					+ 0.0 * -0.5;
				const sx2: float32 = qx2 + skew2 + drift.fraction.x;
				const sy2: float32 = qy2 + skew2 + drift.fraction.y;
				const sz2: float32 = qz2 + skew2 + drift.fraction.z;
				const sw2: float32 = qx2 * 0.5 + qy2 * 0.5 + qz2 * 0.5 + 0.0 * 0.5
					+ drift.fraction.w;
				const qx3: float32 = x - 0.0 * e;
				const qy3: float32 = y - by * e;
				const qz3: float32 = z - bz * e;
				const skew3: float32 = qx3 * -0.1666667 + qy3 * -0.1666667 + qz3 * -0.1666667
					+ 0.0 * -0.5;
				const sx3: float32 = qx3 + skew3 + drift.fraction.x;
				const sy3: float32 = qy3 + skew3 + drift.fraction.y;
				const sz3: float32 = qz3 + skew3 + drift.fraction.z;
				const sw3: float32 = qx3 * 0.5 + qy3 * 0.5 + qz3 * 0.5 + 0.0 * 0.5
					+ drift.fraction.w;
				const cx: float32 = floor(sx0);
				const cy: float32 = floor(sy0);
				const cz: float32 = floor(sz0);
				const cw: float32 = floor(sw0);
				let apart: int32 = split[k];
				apart = apart | (floor(sx1) != cx ? 1 : 0) | (floor(sy1) != cy ? 1 : 0)
					| (floor(sz1) != cz ? 1 : 0) | (floor(sw1) != cw ? 1 : 0);
				apart = apart | (floor(sx2) != cx ? 1 : 0) | (floor(sy2) != cy ? 1 : 0)
					| (floor(sz2) != cz ? 1 : 0) | (floor(sw2) != cw ? 1 : 0);
				apart = apart | (floor(sx3) != cx ? 1 : 0) | (floor(sy3) != cy ? 1 : 0)
					| (floor(sz3) != cz ? 1 : 0) | (floor(sw3) != cw ? 1 : 0);
				split[k] = apart;
				x0[k] = sx0 - cx;
				y0[k] = sy0 - cy;
				z0[k] = sz0 - cz;
				w0[k] = sw0 - cw;
				x1[k] = sx1 - cx;
				y1[k] = sy1 - cy;
				z1[k] = sz1 - cz;
				w1[k] = sw1 - cw;
				x2[k] = sx2 - cx;
				y2[k] = sy2 - cy;
				z2[k] = sz2 - cz;
				w2[k] = sw2 - cw;
				x3[k] = sx3 - cx;
				y3[k] = sy3 - cy;
				z3[k] = sz3 - cz;
				w3[k] = sw3 - cw;
				cellX[k] = cx;
				cellY[k] = cy;
				cellZ[k] = cz;
				cellW[k] = cw;
			}
			// Apart, because a checked cast keeps a loop from vectorizing.
			for (let k = 0; k < n; k++) {
				const lx: uint32 = (bitsOf(cellX[k]) + bitsOf(drift.cell.x)) & LATTICE_MASK;
				hx[k] = lx * PRIME_X ^ salt;
				hx[LANES + k] = (lx == LATTICE_MASK ? 0 : lx * PRIME_X + PRIME_X) ^ salt;
				const ly: uint32 = (bitsOf(cellY[k]) + bitsOf(drift.cell.y)) & LATTICE_MASK;
				hy[k] = ly * PRIME_Y;
				hy[LANES + k] = (ly == LATTICE_MASK ? 0 : ly * PRIME_Y + PRIME_Y);
				const lz: uint32 = (bitsOf(cellZ[k]) + bitsOf(drift.cell.z)) & LATTICE_MASK;
				hz[k] = lz * PRIME_Z;
				hz[LANES + k] = (lz == LATTICE_MASK ? 0 : lz * PRIME_Z + PRIME_Z);
				const lw: uint32 = (bitsOf(cellW[k]) + bitsOf(drift.cell.w)) & LATTICE_MASK;
				hw[k] = lw * PRIME_W;
				hw[LANES + k] = (lw == LATTICE_MASK ? 0 : lw * PRIME_W + PRIME_W);
			}
			for (let k = 0; k < n; k++) {
				fx0[LANES + k] = fade(x0[k]);
				fx0[k] = 1.0 - fx0[LANES + k];
				x0[LANES + k] = x0[k] - 1.0;
				fy0[LANES + k] = fade(y0[k]);
				fy0[k] = 1.0 - fy0[LANES + k];
				y0[LANES + k] = y0[k] - 1.0;
				fz0[LANES + k] = fade(z0[k]);
				fz0[k] = 1.0 - fz0[LANES + k];
				z0[LANES + k] = z0[k] - 1.0;
				fw0[LANES + k] = fade(w0[k]);
				fw0[k] = 1.0 - fw0[LANES + k];
				w0[LANES + k] = w0[k] - 1.0;
				v0[k] = 0.0;
			}
			for (let k = 0; k < n; k++) {
				fx1[LANES + k] = fade(x1[k]);
				fx1[k] = 1.0 - fx1[LANES + k];
				x1[LANES + k] = x1[k] - 1.0;
				fy1[LANES + k] = fade(y1[k]);
				fy1[k] = 1.0 - fy1[LANES + k];
				y1[LANES + k] = y1[k] - 1.0;
				fz1[LANES + k] = fade(z1[k]);
				fz1[k] = 1.0 - fz1[LANES + k];
				z1[LANES + k] = z1[k] - 1.0;
				fw1[LANES + k] = fade(w1[k]);
				fw1[k] = 1.0 - fw1[LANES + k];
				w1[LANES + k] = w1[k] - 1.0;
				v1[k] = 0.0;
			}
			for (let k = 0; k < n; k++) {
				fx2[LANES + k] = fade(x2[k]);
				fx2[k] = 1.0 - fx2[LANES + k];
				x2[LANES + k] = x2[k] - 1.0;
				fy2[LANES + k] = fade(y2[k]);
				fy2[k] = 1.0 - fy2[LANES + k];
				y2[LANES + k] = y2[k] - 1.0;
				fz2[LANES + k] = fade(z2[k]);
				fz2[k] = 1.0 - fz2[LANES + k];
				z2[LANES + k] = z2[k] - 1.0;
				fw2[LANES + k] = fade(w2[k]);
				fw2[k] = 1.0 - fw2[LANES + k];
				w2[LANES + k] = w2[k] - 1.0;
				v2[k] = 0.0;
			}
			for (let k = 0; k < n; k++) {
				fx3[LANES + k] = fade(x3[k]);
				fx3[k] = 1.0 - fx3[LANES + k];
				x3[LANES + k] = x3[k] - 1.0;
				fy3[LANES + k] = fade(y3[k]);
				fy3[k] = 1.0 - fy3[LANES + k];
				y3[LANES + k] = y3[k] - 1.0;
				fz3[LANES + k] = fade(z3[k]);
				fz3[k] = 1.0 - fz3[LANES + k];
				z3[LANES + k] = z3[k] - 1.0;
				fw3[LANES + k] = fade(w3[k]);
				fw3[k] = 1.0 - fw3[LANES + k];
				w3[LANES + k] = w3[k] - 1.0;
				v3[k] = 0.0;
			}
			for (let i: int32 = 0; i < 16; i++) {
				const sideX: int32 = (i & 1) * LANES;
				const sideY: int32 = ((i >> 1) & 1) * LANES;
				const sideZ: int32 = ((i >> 2) & 1) * LANES;
				const sideW: int32 = ((i >> 3) & 1) * LANES;
				for (let k = 0; k < n; k++) {
					hashes[k] = pcgHash(
						hx[sideX + k] ^ hy[sideY + k] ^ hz[sideZ + k] ^ hw[sideW + k],
					);
				}
				for (let k = 0; k < n; k++) {
					const h: uint32 = hashes[k];
					const gx: float32 = ((h & 255) as float32) * BYTE_UNIT - 1.0;
					const gy: float32 = (((h >> 8) & 255) as float32) * BYTE_UNIT - 1.0;
					const gz: float32 = (((h >> 16) & 255) as float32) * BYTE_UNIT - 1.0;
					const gw: float32 = ((h >> 24) as float32) * BYTE_UNIT - 1.0;
					const corner0: float32 = x0[sideX + k] * gx + y0[sideY + k] * gy
						+ z0[sideZ + k] * gz + w0[sideW + k] * gw;
					v0[k] = v0[k] + corner0 * (
						fx0[sideX + k] * fy0[sideY + k] * fz0[sideZ + k] * fw0[sideW + k]
					);
					const corner1: float32 = x1[sideX + k] * gx + y1[sideY + k] * gy
						+ z1[sideZ + k] * gz + w1[sideW + k] * gw;
					v1[k] = v1[k] + corner1 * (
						fx1[sideX + k] * fy1[sideY + k] * fz1[sideZ + k] * fw1[sideW + k]
					);
					const corner2: float32 = x2[sideX + k] * gx + y2[sideY + k] * gy
						+ z2[sideZ + k] * gz + w2[sideW + k] * gw;
					v2[k] = v2[k] + corner2 * (
						fx2[sideX + k] * fy2[sideY + k] * fz2[sideZ + k] * fw2[sideW + k]
					);
					const corner3: float32 = x3[sideX + k] * gx + y3[sideY + k] * gy
						+ z3[sideZ + k] * gz + w3[sideW + k] * gw;
					v3[k] = v3[k] + corner3 * (
						fx3[sideX + k] * fy3[sideY + k] * fz3[sideZ + k] * fw3[sideW + k]
					);
				}
			}
			for (let k = 0; k < n; k++) {
				slopeA[sheet * LANES + k] = v0[k] - v1[k];
				slopeB[sheet * LANES + k] = v2[k] - v3[k];
			}
		}
		for (let k = 0; k < n; k++) {
			const x: float32 = slopeB[2 * LANES + k] - slopeB[LANES + k];
			const y: float32 = slopeB[k] - slopeA[2 * LANES + k];
			const z: float32 = slopeA[LANES + k] - slopeA[k];
			const length: float32 = sqrt(x * x + y * y + z * z);
			outs[k] = length > 0.0 ? x / length : 0.0;
			outs[LANES + k] = length > 0.0 ? y / length : 0.0;
			outs[2 * LANES + k] = length > 0.0 ? z / length : 0.0;
		}
		let toX = outX[at..at + n];
		let toY = outY[at..at + n];
		let toZ = outZ[at..at + n];
		for (let k = 0; k < n; k++) {
			toX[k] = outs[k];
			toY[k] = outs[LANES + k];
			toZ[k] = outs[2 * LANES + k];
		}
		for (let k = 0; k < n; k++) {
			if (split[k] == 0) { continue; }
			const d: Vec3 = noiseDirection(vec3(xs[k], ys[k], zs[k]), strength, scale, drift);
			toX[k] = d.x;
			toY[k] = d.y;
			toZ[k] = d.z;
		}
	}
}
