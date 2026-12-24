@noinline export function stopIn(backend: string, message: string): never {
	console.log(`webgpu ${backend}: ${message}`);
	unreachable;
}

@noinline export function stopOnMember(backend: string, member: string, value: string): never {
	stopIn(backend, `${member} '${value}' is not supported`);
}

@noinline export function stop(message: string): never {
	console.log(`webgpu: ${message}`);
	unreachable;
}

export function attachmentMember(index: int32, field: string): string {
	return index < 0 ? `depthStencilAttachment.${field}` : `colorAttachments[${index}].${field}`;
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
	stopIn(backend, `${what} is not ported to ${backend} yet`);
}

@inline export function refuse(message: string): void {
	if (message != "") { stop(message); }
}
