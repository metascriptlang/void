export function accepted<T, E>(result: Result<T, E>, what: string): T {
	if (!result.ok) {
		console.log(`FAIL ${what} was refused: ${result.error.toString()}`);
		unreachable;
	}
	return result.value;
}
