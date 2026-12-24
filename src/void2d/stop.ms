@noinline export function stop(message: string): never {
	console.log(`void2d: ${message}`);
	unreachable;
}
