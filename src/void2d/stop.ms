@noinline function print(message: string): void {
	console.log(`void2d: ${message}`);
}

@noinline function printIn(part: string, message: string): void {
	console.log(`void2d ${part}: ${message}`);
}

@inline export function stop(message: string): never {
	print(message);
	unreachable;
}

@inline export function stopIn(part: string, message: string): never {
	printIn(part, message);
	unreachable;
}
