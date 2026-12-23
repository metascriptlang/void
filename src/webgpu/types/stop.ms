@noinline export function stopOnMember(backend: string, member: string, value: string): int32 {
	console.log(`webgpu ${backend}: ${member} '${value}' is not supported`);
	unreachable;
}

@noinline export function stop(message: string): never {
	console.log(`webgpu: ${message}`);
	unreachable;
}

export function labelText(label: string | null): string {
	if (label === null) { return ""; }
	return label;
}

export function labelOf(label: string | null): string {
	if (label === null) { return "an unlabeled resource"; }
	return `'${label}'`;
}

@noinline export function stopOnUnported(backend: string, what: string): void {
	console.log(`webgpu ${backend}: ${what} is not ported to ${backend} yet`);
	unreachable;
}

@inline export function refuse(message: string): void {
	if (message != "") { stop(message); }
}
