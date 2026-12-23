export function stop(message: string): never {
	console.log(`webgpu metal: ${message}`);
	unreachable;
}

export function stopOnMember(member: string, value: string): never {
	console.log(`webgpu metal: ${member} '${value}' is not supported`);
	unreachable;
}
