import { mtlErrorLog } from "./metal.h";

export function stop(message: string): never {
	console.log(`webgpu metal: ${message}`);
	unreachable;
}

export function stopOnMember(member: string, value: string): never {
	console.log(`webgpu metal: ${member} '${value}' is not supported`);
	unreachable;
}

@noinline export function stopWithLog(what: string): never {
	const log: string = mtlErrorLog() as string;
	stop(`${what}:\n${log}`);
}
