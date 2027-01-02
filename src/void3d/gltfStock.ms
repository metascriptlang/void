// Every row a glTF file's materials and meshes can be drawn with, for a model the build did not
// read.

when (raiser) {} else {
	import { registerStockGroup } from "./stockRows";
}

// A Raiser guest draws nothing itself, its host does, and its VM cannot call into the GPU door
// that registering reaches.
export function registerGltfStock(): void {
	when (raiser) {} else {
		registerStockGroup("LIT", "*", "*");
		registerStockGroup("LIT_TEXTURED", "*", "*");
		registerStockGroup("UNLIT_TEXTURED", "*", "*");
		registerStockGroup("LIT_RESIDENT", "*", "*");
		registerStockGroup("LINE", "*", "*");
	}
}
