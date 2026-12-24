import { stop } from "../gpu/stop";
import { PROGRAM_IR_ROWS } from "./programIrRows.ms";
import { PROGRAM_STAGE_TEXTS } from "./programStageTexts.ms";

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

export function stageText(source: string, name: string): string | null {
	for (const stage of PROGRAM_STAGE_TEXTS) {
		if (stage[0] == source && stage[1] == name) { return stage[2]; }
	}
	return null;
}

export function programStageText(source: string, name: string): string {
	const text = stageText(source, name);
	if (text === null) { stop("no " + source + " stage '" + name + "'"); }
	return text;
}
