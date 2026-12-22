// The quarter turns of src/webgpu/vulkan/turn.ms against where each swapchain texel's upright texel lies,
// Android's HAL_TRANSFORM_ROT_90 being clockwise.

import { ScreenTurn, turnWords, turned } from "../webgpu/vulkan/turn";

const W: int32 = 5;
const H: int32 = 3;

function uprightTexel(degrees: int32, x: int32, y: int32): int32 {
	if (degrees == 90) { return (H - 1 - x) * W + y; }
	if (degrees == 180) { return (H - 1 - y) * W + (W - 1 - x); }
	if (degrees == 270) { return x * W + (W - 1 - y); }
	return y * W + x;
}

test "the pushed rows and origin take every swapchain pixel to its upright pixel" {
	for (const degrees of [0, 90, 180, 270]) {
		const turn: ScreenTurn = { degrees: degrees, width: W, height: H };
		const m = turnWords(turn);
		const quarter = degrees == 90 || degrees == 270;
		for (let y = 0; y < (quarter ? W : H); y++) {
			for (let x = 0; x < (quarter ? H : W); x++) {
				const px = (x as float32) + 0.5;
				const py = (y as float32) + 0.5;
				const ux = px * m[0] + py * m[1] + m[4];
				const uy = px * m[2] + py * m[3] + m[5];
				assert Math.floor(uy) * W + Math.floor(ux) == uprightTexel(degrees, x, y);
			}
		}
	}
}

test "a turned scissor covers the swapchain texels its upright rectangle holds" {
	for (const degrees of [0, 90, 180, 270]) {
		const turn: ScreenTurn = { degrees: degrees, width: W, height: H };
		const r = turn.turned(1, 0, 3, 2);
		const quarter = degrees == 90 || degrees == 270;
		for (let y = 0; y < (quarter ? W : H); y++) {
			for (let x = 0; x < (quarter ? H : W); x++) {
				const at = uprightTexel(degrees, x, y);
				const held = at % W >= 1 && at % W < 4 && at / W < 2;
				const covered = x >= r.x && x < r.x + r.width && y >= r.y && y < r.y + r.height;
				assert held == covered;
			}
		}
	}
}
