@noinline export function stop(message: string): never {
	console.log(`particles: ${message}`);
	unreachable;
}
