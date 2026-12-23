import { StepBindings, tableRow } from "../stepBindings";
import { DRAW_COLOR_LIFE, DRAW_COLOR_SPEED, SimParams, within } from "../simBlocks";
import { unitDraw } from "../curve";
import { ASK_CONSTANTS, ASK_HEADER, SPEED_VALUE_ROW, V_SPEED_SPIN } from "../simTables";
import { Vec3f, Vec4f, vec3f, vec4f } from "../../shader/std";
import { tableMinMaxGradient, asked, givesAll } from "./tables";

// What the modules by speed give at `speed`: V_SPEED_SPIN's three values and V_SPEED_SIZE's.
export struct SpeedValues {
	spin: Vec3f;
	size: Vec3f;
}

export function speedValuesOf(
	b: StepBindings, s: SimParams, seed: uint32, speed: float32,
): SpeedValues {
	const asks = tableRow(b, ASK_HEADER);
	let bySpeed = vec3f(0.0, 0.0, 0.0);
	if (s.modules.z >= 0.0) {
		const range = tableRow(b, s.modules.z as int32);
		bySpeed.x = within(range.x, range.y, speed);
	}
	if (s.speedLooks.x >= 0.0) {
		const range = tableRow(b, s.speedLooks.x as int32);
		bySpeed.y = within(range.x, range.y, speed);
	}
	let fast: float32[8] = [0.0];
	for (let i = 0; i < 2; i++) {
		const row = tableRow(b, ASK_CONSTANTS + SPEED_VALUE_ROW + i);
		fast[i * 4] = row.x;
		fast[i * 4 + 1] = row.y;
		fast[i * 4 + 2] = row.z;
		fast[i * 4 + 3] = row.w;
	}
	for (let i = asks.z as int32; i < (asks.w as int32); i++) {
		const q = tableRow(b, i);
		const to = q.y as int32;
		const value = asked(b, q, seed, seed, bySpeed);
		fast[to - V_SPEED_SPIN] = value;
		if (givesAll(q)) {
			fast[to - V_SPEED_SPIN + 1] = value;
			fast[to - V_SPEED_SPIN + 2] = value;
		}
	}
	return { spin: vec3f(fast[0], fast[1], fast[2]), size: vec3f(fast[3], fast[4], fast[5]) };
}

// The colour over lifetime times the colour by speed.
export function tintOf(
	b: StepBindings, s: SimParams, seed: uint32, tN: float32, speed: float32,
): Vec4f {
	let c = vec4f(1.0, 1.0, 1.0, 1.0);
	for (let i = 0; i < 2; i++) {
		let gradient: float32 = s.looks.w;
		let t: float32 = tN;
		let salt: uint32 = DRAW_COLOR_LIFE;
		if (i == 1) {
			gradient = -1.0;
			salt = DRAW_COLOR_SPEED;
			if (s.speedLooks.y >= 0.0) {
				const at = tableRow(b, s.speedLooks.y as int32);
				gradient = at.x;
				t = within(at.y, at.z, speed);
			}
		}
		if (gradient >= 0.0) {
			c = c * tableMinMaxGradient(b, gradient as int32, t, unitDraw(seed, salt));
		}
	}
	return c;
}
