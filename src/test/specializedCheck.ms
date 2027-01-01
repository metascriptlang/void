// A stored lit module holds the light code behind constants, and fixing them changes the module.

import { stockModule } from "./stockModule";
import { specialized } from "../void3d/specialized";
import { rowIndexOf } from "../void3d/appMaterialFamily";

// The builds that compile while running: GL and Vulkan.
when (!voidCpu && !webgpu && !webgl2 && !(((macos || ios) && !voidVulkan) ||
	(windows && !voidVulkan && !voidGlCore))) {
	test "fixing the light constants changes a lit row's fragment module" {
		const made = stockModule(rowIndexOf("lit"));
		for (let form = 1; form <= 3; form++) {
			const fixed = specialized(made, (form & 1) != 0, (form & 2) != 0);
			let changed = fixed.fragmentCode != made.fragmentCode;
			for (let i = 0; i < fixed.fragmentBytecode.length; i++) {
				changed = changed || fixed.fragmentBytecode[i] != made.fragmentBytecode[i];
			}
			assert changed;
		}
	}
}
