// The digest pinned for `name` in rows of "name<separator>digest".
export function pinnedIn(pins: string[], name: string, separator: string = " "): string {
	for (const pin of pins) {
		const parts = pin.split(separator);
		if (parts[0] == name) { return parts[1]; }
	}
	return "unpinned";
}
