// What a renderer asks between its opaque and its blended items, filled by sceneCopy.ms.

import { RenderTarget } from "../gpu/target";
import { DrawContext } from "./draw";
import { TextureId } from "./texture";
import { BufferId } from "../gpu/handles";

export interface SceneCopier {
	// The texture the scene is copied into, null while no material of the context reads one.
	texture: (context: DrawContext) => TextureId | null;
	take: (context: DrawContext, scene: RenderTarget, triangle: BufferId) => void;
}

let copier: SceneCopier | null = null;

export function copyScenesWith(made: SceneCopier): void { copier = made; }

export function sceneCopier(): SceneCopier | null { return copier; }
