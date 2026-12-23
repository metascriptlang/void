import { StepBindings, tableRow } from "../stepBindings";
import { DRAW_COLOR, SimParams, StartValues, rotationSign } from "../simBlocks";
import { unitDraw } from "../curve";
import {
	ASK_CONSTANTS, ASK_HEADER, START_VALUES, START_VALUE_ROWS, V_ARC_SPEED, V_LIFETIME,
	V_LIFETIME_BY_SPEED, V_RADIUS_SPEED, V_START_INHERIT, V_START_ROTATION, V_START_SIZE,
	V_START_SPEED,
} from "../simTables";
import { max, vec3f } from "../../shader/std";
import { tableMinMaxGradient, asked, givesAll } from "./tables";

// The start values of a particle at its birth's cycle time, T0's spawnAt draws.
export function startOf(b: StepBindings, s: SimParams, seed: uint32, cycleN: float32): StartValues {
	let v: float32[START_VALUES] = [0.0];
	for (let i = 0; i < START_VALUE_ROWS; i++) {
		const row = tableRow(b, ASK_CONSTANTS + i);
		v[i * 4] = row.x;
		v[i * 4 + 1] = row.y;
		v[i * 4 + 2] = row.z;
		v[i * 4 + 3] = row.w;
	}
	const asks = tableRow(b, ASK_HEADER);
	for (let i = asks.x as int32; i < (asks.y as int32); i++) {
		const q = tableRow(b, i);
		const to = q.y as int32;
		const value = asked(b, q, seed, seed, vec3f(cycleN, s.emitter.w, 0.0));
		v[to] = value;
		if (givesAll(q)) {
			v[to + 1] = value;
			v[to + 2] = value;
		}
	}
	const sign: float32 = s.start.w >= 0.0 ? rotationSign(seed, s.speedLooks.w) : 0.0;
	return {
		lifetime: v[V_LIFETIME] * v[V_LIFETIME_BY_SPEED],
		inherit: v[V_START_INHERIT],
		speed: v[V_START_SPEED],
		size: vec3f(
			max(0.0, v[V_START_SIZE]), max(0.0, v[V_START_SIZE + 1]), max(0.0, v[V_START_SIZE + 2]),
		),
		rotation: vec3f(
			v[V_START_ROTATION] * sign, v[V_START_ROTATION + 1] * sign,
			v[V_START_ROTATION + 2] * sign,
		),
		arcSpeed: v[V_ARC_SPEED],
		radiusSpeed: v[V_RADIUS_SPEED],
		color: tableMinMaxGradient(b, s.start.z as int32, cycleN, unitDraw(seed, DRAW_COLOR)),
	};
}
