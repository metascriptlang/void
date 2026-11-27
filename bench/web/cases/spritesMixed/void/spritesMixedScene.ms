// The spritesMixed scene of bench/web/README.md for Void: the sprites scene with sprite i on texture i % 4.

import { spritesInitWith } from "../../sprites/void/spritesScene";
export { spritesFrame } from "../../sprites/void/spritesScene";

export function spritesMixedInit(): void { spritesInitWith("spritesMixed", 4); }
