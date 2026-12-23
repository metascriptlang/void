@noinline export function stop(message: string): never {
	console.log(`webgpu dummy: ${message}`);
	unreachable;
}

@noinline export function stopOnMember(member: string, value: string): int32 {
	console.log(`webgpu dummy: ${member} '${value}' is not supported`);
	unreachable;
}

@inline export function has(flags: int32, flag: int32): boolean { return (flags & flag) != 0; }
