// Chrome's connections per host on HTTP/1.1: more prefetches in flight only queue in the browser,
// ahead of a load the frame asks for.
export const PREFETCH_IN_FLIGHT: int32 = 6;
// Babylon's default for a request no server answered: three more, after 500, 1000 and 2000 ms
// (Misc/retryStrategy.ts:12-20).
export const RETRIES: int32 = 3;
export const RETRY_DELAY_MS: int32 = 500;

let resolver: (url: string) => string = (url: string): string => url;

// Names where each URL asked for from now on is fetched, such as a manifest's hashed file on a CDN
// (three.js LoadingManager.setURLModifier). Entries keep the URL the app wrote.
export function resolveUrls(resolve: (url: string) => string): void {
	resolver = resolve;
}

// Where `url` is fetched, for what a page loads itself, such as the program of a Worker.
export function resolvedUrl(url: string): string { return resolver(url); }

// What a request for a file says beside its URL, named as fetch names it (three.js Loader
// setRequestHeader and setWithCredentials @61de141, Godot HTTPRequest.timeout @e7cfa29).
export interface FileRequest {
	headers?: Record<string, string>;
	// Whether a page sends its cookies to another origin; a native program has none.
	credentials?: "omit" | "same-origin" | "include";
	// How many milliseconds a server may send nothing before it is asked again.
	timeout?: int32;
}

// std's own limit for a native request, so a page gives up on a silent server as soon.
const SILENT_MS: int32 = 30000;

let describer: (url: string) => FileRequest = (url: string): FileRequest => ({});

// Says how each URL asked for from now on is requested. It is asked for every URL, so a token goes
// only to the server it is for.
export function requestFilesWith(describe: (url: string) => FileRequest): void {
	describer = describe;
}

// A FileRequest as every backend takes it: `headers` holds a "name:value" line each.
export struct RequestLines {
	headers: string;
	credentials: string;
	timeout: int32;
}

export function requestLines(url: string): RequestLines {
	const request = describer(url);
	const lines: string[] = [];
	const headers = request.headers;
	if (headers !== undefined) {
		for (const [name, value] of headers) {
			const line = `${name}:${value.trim()}`;
			if (line.includes("\n") || line.includes("\r")) {
				console.log(`requestFilesWith gives ${url} a header ${name} with a line break in it`);
				unreachable;
			}
			lines.push(line);
		}
	}
	return {
		headers: lines.join("\n"),
		credentials: request.credentials ?? "same-origin",
		timeout: request.timeout ?? SILENT_MS,
	};
}

const outdated: Map<string, boolean> = new Map<string, boolean>();

// The next load of `url` asks its server whether a cached copy is still current.
export function outdateFile(url: string): void {
	outdated.set(url, true);
}

export function takeOutdated(url: string): boolean {
	return outdated.delete(url);
}
