@inline export function stop(message: string): never {
	console.log(`void3d: ${message}`);
	unreachable;
}
