// expect: was not registered; for a model you loaded yourself, pass it through Neon's gltfData(), or call registerGltfStock()
// flags: -d:voidDummy
import { doorSetup } from "../../src/gpu/doorGpu";
import { Program, ProgramKey } from "../../src/void3d/gpu3d";
import { doorProgram } from "../../src/void3d/gpu3d/programs";

doorSetup(null, null, 2, 0, 1);
const program = doorProgram({ ...ProgramKey.of(Program.Lit), noRecordMaps: true });
console.log(`door program ${program} was linked without its row`);
