import * as backend from "./backend";
import { stop } from "../types.ms";
import { currentThread } from "../thread";

let deviceThread: uint64 = 0;

export function enterDeviceThread(): void { deviceThread = currentThread(); }
export function leaveDeviceThread(): void { deviceThread = 0; }

@noinline function stopOffThread(call: string): never {
	if (deviceThread == 0) {
		stop(`${call} with no device: requestDevice has not run, or GPUDevice.destroy ended it`);
	}
	stop(
		`${call} on thread ${currentThread()}; the device is called only from thread ` +
			`${deviceThread}, where requestDevice ran`,
	);
}

@inline export function onDeviceThread(call: string): void {
	if (currentThread() != deviceThread) { stopOffThread(call); }
}

@inline export function useDevice(call: string): void {
	onDeviceThread(call);
	backend.beginUse();
}
