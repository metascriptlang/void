// Where a file a model names lies, when the model came from `url`.

// The file at `path`, beside the model. A path is no URI: what a URL gives another meaning is escaped
// when the model was fetched, and left when it was read by its name.
export function besideModel(url: string, path: string): string {
	if (path.indexOf("://") > 0) { return path; }
	const query: int32 = url.indexOf("?") as int32;
	const from = isFetched(url) && query >= 0 ? url.substring(0, query) : url;
	const folder = from.substring(0, (from.lastIndexOf("/") as int32) + 1);
	const scheme: int32 = folder.indexOf("://") as int32;
	const host: int32 = scheme < 0 ? 0 : (folder.indexOf("/", scheme + 3) as int32);
	return folder.substring(0, host) + withoutDots(folder.substring(host) + (isFetched(url) ? escaped(path) : path));
}

when ((emcc && !raiser) || js) {
	function isFetched(url: string): boolean { return true; }
} else {
	function isFetched(url: string): boolean {
		return url.startsWith("http://") || url.startsWith("https://") || url.startsWith("file://");
	}
}

function escaped(path: string): string {
	return path.replaceAll("%", "%25").replaceAll("#", "%23").replaceAll("?", "%3F").replaceAll(" ", "%20");
}

// RFC 3986 §5.2.4, as gltfLoad.ms does it; a ".." with nothing before it stays.
function withoutDots(path: string): string {
	const kept: string[] = [];
	for (const part of path.split("/")) {
		if (part == ".") { continue; }
		const above = kept.length > 0 ? kept[kept.length - 1] : "..";
		if (part == ".." && above != "..") {
			if (above != "") { kept.pop(); }
			continue;
		}
		kept.push(part);
	}
	return kept.join("/");
}

// Where else to look for a path that leaves the model's folder, which is often where the file lay on
// the machine that wrote it: beside the model by its last name (Godot fbx_document.cpp looks there
// too). "" when there is nowhere else.
export function elsewhere(path: string): string {
	return path.startsWith("../") ? path.substring((path.lastIndexOf("/") as int32) + 1) : "";
}
