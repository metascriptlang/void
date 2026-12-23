import { Column, Word } from "../simBlocks";
import { AGE, POS_X, POS_Y, POS_Z } from "../columns";
import { SimInput, cell } from "../gpuExecutor";
import { Counter } from "../stepBindings";
import { Vec4f, access, atomicLoad, binding, dot, length, vec3f } from "../../shader/std";
import { asCount, placed } from "./shared";

export struct KeyParams {
	// x the columns' stride, y the alive list's counter, z ParticleSortMode's number.
	shape: Vec4f;
	toX: Vec4f;
	toY: Vec4f;
	toZ: Vec4f;
	eye: Vec4f;
	forward: Vec4f;
}

export struct KeyBindings {
	@binding(0) params: KeyParams;
	@binding(0) @access(read) columns: Column[];
	@binding(1) @access(read) alive: Word[];
	@binding(2) @access(read_write) counters: Counter[];
	@binding(3) @access(read_write) keys: Column[];
	@binding(4) @access(read_write) slots: Word[];
}

const BY_DISTANCE: float32 = 1.0;
const OLDEST_IN_FRONT: float32 = 2.0;
const YOUNGEST_IN_FRONT: float32 = 3.0;
const BY_DEPTH: float32 = 4.0;
const BY_DISTANCE_REVERSE: float32 = 5.0;

// The keys of particleWriter.ms drawOrder: whatever is drawn first gets the smallest.
export function simKeysCs(input: SimInput, b: KeyBindings): void {
	const k = input.id.x;
	const alive = atomicLoad(b.counters[b.params.shape.y as int32].v);
	if (k >= alive) { return; }
	const slot = b.alive[k].v;
	const stride = asCount(b.params.shape.x);
	const mode = b.params.shape.z;
	const age = b.columns[cell(AGE, stride, slot)].v;
	let key: float32 = mode == OLDEST_IN_FRONT ? age : -age;
	if (mode != OLDEST_IN_FRONT && mode != YOUNGEST_IN_FRONT) {
		const p = placed(vec3f(
			b.columns[cell(POS_X, stride, slot)].v, b.columns[cell(POS_Y, stride, slot)].v,
			b.columns[cell(POS_Z, stride, slot)].v,
		), b.params.toX, b.params.toY, b.params.toZ) - b.params.eye.xyz;
		const near: float32 = mode == BY_DISTANCE || mode == BY_DISTANCE_REVERSE
			? length(p) : dot(p, b.params.forward.xyz);
		key = mode == BY_DISTANCE || mode == BY_DEPTH ? -near : near;
	}
	b.keys[k].v = key;
	b.slots[k].v = slot;
}
