import { PROGRAM_IR_ROWS } from "./programIrRows.ms";

// A row of programKeys.txt as tools/irPrograms.ms writes it: `source` is the preset whose stages
// it names.
export struct ProgramRow {
	name: string;
	source: string;
	vertex: string;
	fragment: string;
	features: string[];
	needsVertexStorage: boolean;
}

export function programRow(index: int32): Result<ProgramRow, string> {
	const columns = PROGRAM_IR_ROWS[index].split(" ");
	if (columns.length != 6) {
		return Result.err("program row " + String(index) + " has " + String(columns.length) +
			" columns");
	}
	return Result.ok({
		name: columns[0],
		source: columns[1],
		vertex: columns[2],
		fragment: columns[3],
		features: columns[4] == "-" ? [] : columns[4].split(":"),
		needsVertexStorage: columns[5] == "VERTEX_STORAGE",
	});
}
