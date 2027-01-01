// The names and ids of the flags a pipeline fixes, shared by the printers and the run time.

export const SPEC_PREFIX = "spec_";

export function specIdOf(name: string): int32 {
	return name == SPEC_PREFIX + "NO_RECORD_MAPS" ? 0 : 1;
}
