// No thread pool runs here (JS), so the step reads the noise itself; noiseFanOut.cms shares it.

import { NoiseRead } from "./noiseRange";

export const NOISE_RANGE: int32 = 1024;

export function noiseRanges(
	columns: Borrow<Vec<float32>>, stride: int32, count: int32, read: NoiseRead,
): Vec<float32>[] {
	return [];
}
