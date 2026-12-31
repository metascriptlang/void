// Void Loader — a file the program ships beside itself, named where it is used (Dioxus's asset!,
// manganis-macro/src/asset.rs @88120a7c3):
//
//     loadImage(asset("./logo.png"));
//
// A missing file is a compile error, and the file is an input of the build. A desktop program is
// given the file's own path, so it runs from any directory of this machine, until assetBuild.ms
// packages it (-d:voidShipAssets): then the file lies under assets/ beside the program, as a page's
// and a phone's always does. A file only dead code names is left out, and a library's file comes
// along with the code that uses it.

import { Node, NodeKind, bindSym, createNodeAt, error, expansionFile, stringValue } from "std/meta";
import { readFile } from "std/fs";
import { dirname, join, normalize } from "std/fs/path";
import { assetName } from "./assetName";

when (!js && (!emcc || raiser)) {
	import { execPath } from "std/process";

	// The name of a shipped file, under the folder of the program that runs; inside a macOS app
	// bundle, under its Resources (Dioxus asset-resolver native.rs:152-163 @88120a7c3). On Android
	// the name inside the APK, which readShippedFilesWith reads.
	export function shippedPath(name: string): string {
		when (android) { return name; }
		const folder = dirname(execPath);
		when (macos) {
			if (folder.endsWith(".app/Contents/MacOS")) { return join(join(dirname(folder), "Resources"), name); }
		}
		return join(folder, name);
	}
} else {
	export function shippedPath(name: string): string { return name; }
}

// A program that runs where it was written reads the file at its own path.
when (!voidShipAssets && !js && (!emcc || raiser) && !android && !ios) {
	function readsSource(): boolean { return true; }
} else {
	function readsSource(): boolean { return false; }
}

export macro asset(path: Node): Node {
	if (path.kind != NodeKind.StringLiteral) {
		error("asset: the path is written out, as the compiler reads it", path);
	}
	const file = normalize(join(dirname(expansionFile()), stringValue(path)));
	if (!readFile(file).ok) { error("asset: there is no file " + file, path); }
	if (readsSource()) {
		return createNodeAt(NodeKind.StringLiteral, { value: file }, path.location);
	}
	const name: Node = createNodeAt(NodeKind.StringLiteral, { value: assetName(file) }, path.location);
	const shipped = bindSym("shippedPath");
	if (shipped == null) { error("asset: shippedPath is not in scope", path); }
	return createNodeAt(NodeKind.CallExpr, { callee: shipped, arguments: [name] }, path.location);
}
