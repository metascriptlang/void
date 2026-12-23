import { GPUShaderModuleDescriptor } from "../types.ms";
import { oglProgramReady } from "./glCalls";

// A module whose program the driver still compiles and links on threads of its own. Nothing asks
// the program anything but whether it is ready until a pipeline is made of the module, because any
// other question waits for the link.
struct StartedModule {
	id: uint32;
	program: uint32;
	descriptor: GPUShaderModuleDescriptor;
}

struct AskedModule {
	ticket: int32;
	id: uint32;
}

let started: Vec<StartedModule> = [];
let asked: Vec<AskedModule> = [];
let issued: int32 = 0;

export function keepStarted(
	id: uint32,
	program: uint32,
	descriptor: GPUShaderModuleDescriptor,
): void {
	started.push({ id: id, program: program, descriptor: descriptor });
}

export function takeStarted(id: uint32): GPUShaderModuleDescriptor | null {
	const at = started.findIndex((module) => module.id == id);
	if (at < 0) { return null; }
	const descriptor = started[at].descriptor;
	started.splice(at, 1);
	return descriptor;
}

// A ticket for the module's program, 0 when it is linked already.
export function askStarted(id: uint32): int32 {
	if (!started.some((module) => module.id == id)) { return 0; }
	issued++;
	asked.push({ ticket: issued, id: id });
	return issued;
}

export function startedWaits(ticket: int32): boolean {
	const at = asked.findIndex((one) => one.ticket == ticket);
	if (at < 0) { return false; }
	const id = asked[at].id;
	if (started.some((module) => module.id == id && oglProgramReady(module.program) == 0)) {
		return true;
	}
	asked.splice(at, 1);
	return false;
}

export function forgetStarted(): void {
	started = [];
	asked = [];
}
