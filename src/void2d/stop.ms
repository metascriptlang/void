@noinline export function stop(message: string): never {
	console.log(`void2d: ${message}`);
	unreachable;
}

@noinline export function stopIn(part: string, message: string): never {
	console.log(`void2d ${part}: ${message}`);
	unreachable;
}
