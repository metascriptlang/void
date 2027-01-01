// expect cubeThenSpecular: void3d: Core LitTextured cube-map has no specular texture variant
// expect specularThenCube: void3d: Core LitTextured pbr specular-texture has no cube map variant
// expect specularWithoutPbr: void3d: Core LitTextured has no specular texture variant
// expect specularUntextured: void3d: Core Lit pbr has no specular texture variant
import "../../../src/test/everyRow";
import { argv } from "std/process";
import { Program, ProgramKey } from "../../../src/void3d/gpu3d";

function run(name: string): void {
	if (name == "cubeThenSpecular") {
		const _made: ProgramKey =
			ProgramKey.of(Program.LitTextured).withCubeMap(false).withSpecularTexture();
	} else if (name == "specularThenCube") {
		const _made: ProgramKey =
			ProgramKey.of(Program.LitTextured).withPbr().withSpecularTexture().withCubeMap(false);
	} else if (name == "specularWithoutPbr") {
		const _made: ProgramKey = ProgramKey.of(Program.LitTextured).withSpecularTexture();
	} else if (name == "specularUntextured") {
		const _made: ProgramKey = ProgramKey.of(Program.Lit).withPbr().withSpecularTexture();
	} else {
		console.log(`no case named '${name}'`);
		return;
	}
	console.log(`${name} returned`);
}

run((argv.length as int32) > 1 ? argv[1] : "");
