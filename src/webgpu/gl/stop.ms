@noinline export function stop(message: string): never {
	console.log(`webgpu gl: ${message}`);
	unreachable;
}

@noinline export function stopOnMember(member: string, value: string): never {
	console.log(`webgpu gl: ${member} '${value}' is not supported`);
	unreachable;
}
