// The spritesMixed scene of bench/web/README.md: the sprites scene with sprite i on texture i % TEXTURES.
import { COUNT, SIZE, sprites as spriteState } from '../sprites/scene.js';
export { HEIGHT, SIZE, TEXTURE_SIZE, WIDTH, checkerPixels, step } from '../sprites/scene.js';
export const TEXTURES = 4;
export const sprites = () => spriteState(`spritesMixed count=${COUNT} size=${SIZE} textures=${TEXTURES}`);
