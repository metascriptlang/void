import { sceneRows, sceneExclusion, backendDirectory } from "../../tests/golden/table";

function excludedCount(directory: string): int32 {
	let count: int32 = 0;
	for (const row of sceneRows()) {
		if (sceneExclusion(directory, row.name).length > 0) { count = count + 1; }
	}
	return count;
}

test "the GL core 4.3 backend includes both scenes that draw with void3d" {
	assert sceneExclusion("gl430", "mixed/void3dTarget").length == 0;
	assert sceneExclusion("gl430", "mixed/void3dTranslucentTarget").length == 0;
	assert excludedCount("gl430") == 0;
}

test "no other backend leaves a scene out" {
	assert excludedCount("d3d12") == 0;
	assert excludedCount("gles3") == 0;
	assert excludedCount("webgl2") == 0;
}

test "a CPU build leaves out what it refuses, each with its reason" {
	assert backendDirectory(9).equals("cpu");
	assert sceneExclusion("cpu", "shader/drawable").equals("a CPU build runs no app shader");
	assert sceneExclusion("cpu", "mixed/void3dTarget").equals("a CPU build has no void3d");
}

test "the GL core 4.3 capture has a directory of its own, apart from the GLES3 ones" {
	assert backendDirectory(4).equals("gl430");
	assert !backendDirectory(4).equals(backendDirectory(2));
	assert !backendDirectory(4).equals(backendDirectory(3));
}
