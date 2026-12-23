// The curves and gradients a GPU-target system's kernels read: the start values' in one uniform
// block for init, the lifetime modules' in another for update, each built once when the system
// opens from T0's compiled forms (curve.ms), so a kernel runs T0's own segments and keys
// (curveRows.ms).

export {
	V_INFLUENCE, V_FORCE, V_VELOCITY, V_ORBITAL, V_OFFSET, V_RADIAL, V_SPEED_SCALE, V_LIMIT, V_DRAG,
	V_NOISE_STRENGTH, V_NOISE_POSITION, V_NOISE_SPIN, V_NOISE_SIZE, V_SPIN, V_FRAME, V_START_FRAME,
	V_SIZE, V_REMAP, SPEED_VALUE_ROW, V_SPEED_SPIN, V_SPEED_SIZE, V_GRAVITY, V_INHERIT, V_EXTERNAL,
	V_ACCELERATION, V_BOUNCE, V_DAMPEN, V_LOSS, SIM_VALUES, SIM_VALUE_ROWS, V_LIFETIME,
	V_START_SPEED, V_START_SIZE, V_START_ROTATION, V_ARC_SPEED, V_RADIUS_SPEED, V_START_INHERIT,
	V_LIFETIME_BY_SPEED, START_VALUES, START_VALUE_ROWS, V_RATE, V_RATE_BY_DISTANCE, RATE_VALUES,
} from "./simTables/values";
export {
	SIM_TABLE_ROWS, SimTables, ASK_HEADER, ASK_CONSTANTS, TableWriter, tableWriter, putMinMaxCurve,
	putMinMaxGradient,
} from "./simTables/writer";
export { drawsVelocity, sheetRows, flag } from "./simTables/settings";
export { SimCurves, EACH_STEP, simCurves } from "./simTables/simCurves";
export { rateTables } from "./simTables/rates";
