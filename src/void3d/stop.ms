@noinline function print(message: string): void {
	console.log(`void3d: ${message}`);
}

@inline export function stop(message: string): never {
	print(message);
	unreachable;
}
