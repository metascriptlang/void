import { backendDirectory } from "../../tests/golden/table";

test "the GL core 4.3 capture has a directory of its own, apart from the GLES3 ones" {
	assert backendDirectory(4).equals("gl430");
	assert !backendDirectory(4).equals(backendDirectory(2));
	assert !backendDirectory(4).equals(backendDirectory(3));
}
