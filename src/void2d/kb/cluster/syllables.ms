import { kbBoundsFail } from "../blob";

export function transition(
	table: uint8[],
	classValue: int64,
	classCount: int64,
	stateCount: int64,
	state: int64,
	what: string,
): int64 {
	if (classValue >= classCount) {
		throw kbBoundsFail(what, classValue);
	}
	return table[(classValue * stateCount + state) as int32] as int64;
}
