// Void Loader — for a build.ms: a program built with the files its asset() calls name, as one
// directory to install.
//
//     export const site = installDirectory({
//         source: shippedProgram({ entry: path("src/main.ms"), args: ["--release", "--os=emcc"], output: "app.js" }),
//         installSubdir: "site",
//     });

import {
	LazyPath, Optimize, addArgs, addFileArg, addPrefixedDepFileOutputArg, addPrefixedOutputDirectoryArg,
	addPrefixedOutputFileArg, executable, mscExe, path, systemCommand,
} from "std/build";

export interface ShippedProgramOptions {
	entry: LazyPath;
	output: string;
	args?: string[];
}

export function shippedProgram(o: ShippedProgramOptions): LazyPath {
	const build = systemCommand([mscExe(), "build"]);
	build.addArgs(["-d:voidShipAssets", ...(o.args ?? [])]);
	build.addFileArg(o.entry);
	const program = build.addPrefixedOutputFileArg("--output=", o.output);
	const inputs = build.addPrefixedDepFileOutputArg("--depfile=", "inputs.d");
	const tool = executable({ entry: path("shipAssets.ms"), optimize: Optimize.ReleaseSafe });
	const ship = systemCommand([tool]);
	ship.addFileArg(inputs);
	ship.addFileArg(program);
	const shipped = ship.addPrefixedOutputDirectoryArg("", "shipped");
	ship.addArgs([`--msc=${mscExe()}`]);
	ship.addPrefixedDepFileOutputArg("--depfile=", "shipped.d");
	return shipped;
}
