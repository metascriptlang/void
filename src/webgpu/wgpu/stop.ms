import { stopIn } from "../types/stop.ms";

@noinline export function stop(message: string): never {
	stopIn("wgpu", message);
}

@noinline export function stopOnMember(member: string, value: string): never {
	stop(`${member} '${value}' is not supported`);
}
