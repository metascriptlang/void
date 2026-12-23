import { oglDisable, oglEnable, oglHasExtension } from "./glCalls";

@inline export function setCapability(capability: int32, on: boolean): void {
	if (on) { oglEnable(capability); } else { oglDisable(capability); }
}

// A driver names an extension with GL_ in front, a WebGL context without.
export function extensionOn(name: string): boolean {
	return oglHasExtension("GL_" + name) != 0 || oglHasExtension(name) != 0;
}
