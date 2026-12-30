import { GPUBackend } from "../types/names.ms";
import { stopIn } from "../types/stop.ms";

when (voidCpu) {
	export const BACKEND: GPUBackend = "cpu";
} else {
	export const BACKEND: GPUBackend = "dummy";
}

@noinline export function stop(message: string): never {
	stopIn(BACKEND, message);
}

@noinline export function stopOnMember(member: string, value: string): never {
	stop(`${member} '${value}' is not supported`);
}
