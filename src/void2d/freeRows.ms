export function claimRow<T>(ref rows: Vec<T>, ref free: Vec<int32>, sink row: T): int32 {
	if ((free.length as int32) == 0) {
		rows.push(row);
		return (rows.length as int32) - 1;
	}
	const index: int32 = free.pop();
	rows[index] = row;
	return index;
}
