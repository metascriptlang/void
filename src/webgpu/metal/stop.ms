import { stopIn } from "../types/stop.ms";
import { mtlErrorLog } from "./metal.h";

export function stop(message: string): never {
	stopIn("metal", message);
}

export function stopOnMember(member: string, value: string): never {
	stop(`${member} '${value}' is not supported`);
}

@noinline export function stopWithLog(what: string): never {
	const log: string = mtlErrorLog() as string;
	stop(`${what}:\n${log}`);
}
