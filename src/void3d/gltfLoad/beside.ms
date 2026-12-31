import { percentDecoded } from "../../loader/file";

// A URI of the document at `url`, resolved beside it (RFC 3986 §5.3, for the forms glTF writes).
export function besideOf(url: string, uri: string): string {
	if (namesPaths(url)) { return besidePath(url, percentDecoded(uri)); }
	return besidePath(url, uri);
}

// Whether a URL's siblings are looked up by name, where a fetched one is sent as it is written.
when ((emcc && !raiser) || js) {
	function namesPaths(url: string): boolean { return false; }
} else {
	function namesPaths(url: string): boolean {
		return !url.startsWith("http://") && !url.startsWith("https://") &&
			!url.startsWith("file://");
	}
}

// A URI that starts with "/" stays on the document's own server (three.js LoaderUtils.js:36-41
// @61de141).
function besidePath(url: string, uri: string): string {
	if (uri.indexOf("://") > 0 || uri.startsWith("data:") || uri.startsWith("blob:")) {
		return uri;
	}
	const scheme: int32 = url.indexOf("://") as int32;
	const origin: int32 = scheme < 0 ? 0 : originEnd(url, scheme + 3);
	if (uri.startsWith("//")) { return scheme < 0 ? uri : url.substring(0, scheme + 1) + uri; }
	if (uri.startsWith("/")) { return url.substring(0, origin) + withoutDots(uri); }
	const query: int32 = url.indexOf("?") as int32;
	const path: string = url.substring(origin, query < 0 ? url.length as int32 : query);
	const folder: string = path.substring(0, (path.lastIndexOf("/") as int32) + 1);
	return url.substring(0, origin) + withoutDots(folder + uri);
}

function originEnd(url: string, host: int32): int32 {
	const slash = url.indexOf("/", host) as int32;
	return slash < 0 ? url.length as int32 : slash;
}

// RFC 3986 §5.2.4; a ".." with nothing before it stays, since a path may lead above the working
// directory.
function withoutDots(path: string): string {
	const parts = path.split("/");
	const kept: string[] = [];
	for (let i = 0; i < (parts.length as int32); i++) {
		const part = parts[i];
		const last = i == (parts.length as int32) - 1;
		if (part == "." && !last) { continue; }
		const above = kept.length > 0 ? kept[kept.length - 1] : "..";
		if (part == ".." && above != "..") {
			if (above != "") { kept.pop(); }
			continue;
		}
		kept.push(part);
	}
	return kept.join("/");
}
