@noinline export function stop(message: string): never {
	console.log(`webgpu dummy: ${message}`);
	unreachable;
}

@noinline export function stopOnMember(member: string, value: string): never {
	console.log(`webgpu dummy: ${member} '${value}' is not supported`);
	unreachable;
}
