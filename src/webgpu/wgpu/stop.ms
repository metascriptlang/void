@noinline export function stop(message: string): never {
	console.log(`webgpu wgpu: ${message}`);
	unreachable;
}

@noinline export function stopOnMember(member: string, value: string): never {
	console.log(`webgpu wgpu: ${member} '${value}' is not supported`);
	unreachable;
}
