import { PROGRAM_IR_ROWS } from "../void3d/programIrRows.ms";

export function representativePrograms(): int32[] {
	let seen: Set<string> = new Set();
	let picked: int32[] = [];
	for (let i = 0; i < (PROGRAM_IR_ROWS.length as int32); i++) {
		const columns = PROGRAM_IR_ROWS[i].split(" ");
		const traits = [columns[1] + " " + columns[2], columns[1] + " " + columns[3], columns[5]]
			.concat(columns[4].split(":"));
		const before = seen.size;
		for (const trait of traits) { seen.add(trait); }
		if (seen.size > before) { picked.push(i); }
	}
	return picked;
}
