import { CompiledMinMaxCurve } from "../curve";
import { DRAW_BIRTH } from "../simBlocks";
import {
	SIM_TABLE_ROWS, SimTables, AT_AGE, TableWriter, tableWriter, give, sealed,
} from "./writer";
import { V_RATE, V_RATE_BY_DISTANCE, RATE_VALUES } from "./values";

export function rateTables(
	rate: Borrow<CompiledMinMaxCurve>, byDistance: Borrow<CompiledMinMaxCurve>,
): Result<SimTables, string> {
	let w: TableWriter = tableWriter(RATE_VALUES);
	give(w, AT_AGE, V_RATE, rate, 0, DRAW_BIRTH);
	give(w, AT_AGE, V_RATE_BY_DISTANCE, byDistance, 0, DRAW_BIRTH);
	const tables = sealed(w);
	if (w.used > SIM_TABLE_ROWS) {
		return Result.err(
			`a sub-emitter's rates need ${w.used} table rows, `
				+ `past the GPU table's ${SIM_TABLE_ROWS}`,
		);
	}
	return Result.ok(tables);
}
