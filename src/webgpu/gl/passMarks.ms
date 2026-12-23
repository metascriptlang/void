import { GPUPassTimestampWrites } from "../types.ms";
import { endLabel, labelPass } from "./debugGroup";
import { writeTimestamp } from "./query";

struct PassMarks {
	labeled: boolean;
	timestampSet: uint32;
	timestampEnd: int32;
}

let marks: PassMarks = { labeled: false };

export function openMarks(label: string | null, writes: GPUPassTimestampWrites): void {
	marks = {
		labeled: labelPass(label),
		timestampSet: writes.querySet.id,
		timestampEnd: writes.endOfPassWriteIndex,
	};
	if (marks.timestampSet != 0 && writes.beginningOfPassWriteIndex >= 0) {
		writeTimestamp(marks.timestampSet, writes.beginningOfPassWriteIndex);
	}
}

export function closeMarks(): void {
	if (marks.timestampSet != 0 && marks.timestampEnd >= 0) {
		writeTimestamp(marks.timestampSet, marks.timestampEnd);
	}
	if (marks.labeled) { endLabel(); }
}
