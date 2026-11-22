// The spritesMixed scene as an emscripten wasm build (scripts/build-web.sh).

import { spritesMixedInit, spritesFrame } from "./spritesMixedScene";
import "../../../../../src/host/gpuWindow";

@include("../../../../../src/host/bridge.h");
extern function voidRun(w: int32, h: int32, init: () => void, frame: () => void): void;

voidRun(1280, 720, spritesMixedInit, spritesFrame);
