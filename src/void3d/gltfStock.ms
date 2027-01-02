// Every row a glTF file's materials and meshes can be drawn with, for a model the build did not read.

import { registerStockGroup } from "./stockRows";

export function registerGltfStock(): void {
	registerStockGroup("LIT", "*", "*");
	registerStockGroup("LIT_TEXTURED", "*", "*");
	registerStockGroup("UNLIT_TEXTURED", "*", "*");
	registerStockGroup("LIT_RESIDENT", "*", "*");
	registerStockGroup("LINE", "*", "*");
}
