// expect: src/void3d/renderer.ms:19:16 void3d draws a Scene3D with a GPU, which a CPU build (-d:voidCpu) does not have
import { Renderer } from "../../../src/void3d/renderer";
import { Scene3D } from "../../../src/void3d/scene";

export function draws(renderer: Renderer, scene: Scene3D): void {}
