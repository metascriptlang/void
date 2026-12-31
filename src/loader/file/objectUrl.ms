import { Buffer } from "std/core/buffer";

when (emcc && !raiser) {
	import { voidObjectUrlMake, voidObjectUrlRevoke } from "../fileLoad.h";

	// A blob: URL of the page naming a copy of `bytes`, as the File API's URL.createObjectURL.
	export function createObjectURL(bytes: Buffer): string {
		const copied: uint8[] = new Array<uint8>(Math.max(bytes.length as int32, 1));
		for (let i = 0; i < (bytes.length as int32); i++) { copied[i] = bytes[i] as uint8; }
		return voidObjectUrlMake(copied[0], bytes.length as int32) as string;
	}

	export function revokeObjectURL(url: string): void { voidObjectUrlRevoke(url); }
} else when (js) {
	extern function pageObjectUrl(bytes: Buffer): string from "URL.createObjectURL(new Blob([#]))";
	extern function pageRevokeObjectUrl(url: string): void from "URL.revokeObjectURL(#)";

	// A blob: URL of the page naming a copy of `bytes`, as the File API's URL.createObjectURL.
	export function createObjectURL(bytes: Buffer): string { return pageObjectUrl(bytes); }

	export function revokeObjectURL(url: string): void { pageRevokeObjectUrl(url); }
} else {
	// Natively a blob: URL names a copy kept here, as Bevy's memory Dir keeps bytes under a path
	// (io/memory.rs:65); the URL is the File API's shape, so one name works on every backend.
	const objectUrls: Map<string, Buffer> = new Map<string, Buffer>();
	let madeObjectUrls: int32 = 0;

	function copyOf(bytes: Buffer): Buffer {
		const copy = Buffer.alloc(bytes.length);
		copy.set(bytes);
		return copy;
	}

	// A blob: URL naming a copy of `bytes` until revokeObjectURL, as the File API's
	// URL.createObjectURL: a later change to `bytes` does not reach it.
	export function createObjectURL(bytes: Buffer): string {
		madeObjectUrls++;
		const url = `blob:void/${madeObjectUrls}`;
		objectUrls.set(url, copyOf(bytes));
		return url;
	}

	// Forgets the bytes; a load already made keeps them, a later one fails, as a revoked URL's fetch.
	export function revokeObjectURL(url: string): void { objectUrls.delete(url); }

	export function objectBytes(url: string): Result<Buffer, string> {
		const kept = objectUrls.get(url);
		if (kept === null) { return Result.err("no createObjectURL names it, or it was revoked"); }
		return Result.ok(copyOf(kept));
	}
}
