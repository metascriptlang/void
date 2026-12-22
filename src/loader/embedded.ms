// Void Loader — a file put into the program while it compiles, and loaded by the URL of its name
// like any other (Bevy's embedded_asset!, io/embedded/mod.rs:296):
//
//     embeddedFile(logo, "./logo.png");
//     const entry = loadImage(logo);
//
// A missing file is a compile error, and an edited one is built in again. The bytes reach the
// program through the C compiler's #embed, or on --target=js as a data: URL. A file in the program
// changes only with the program and is downloaded with it, so large art belongs beside it instead.

import { DeclKind, Node, NodeKind, bindSym, createNodeAt, expansionFile, stringValue } from "std/meta";
import { changeStamp, isFile, readFileBytes } from "std/fs";
import { dirname, join, normalize, relative } from "std/fs/path";

export const EMBEDDED = "embedded://";

when (!js) {
	import { cwd } from "std/process";
	import { voidEmbeddedCopy, voidEmbeddedSize } from "./embedded.h";

	// Stops when the registration a macro wrote did not reach the program.
	export function embeddedUrl(url: string): string {
		if (voidEmbeddedSize(url) < 0) {
			console.log(`${url} was embedded by the build and is not in the program`);
			unreachable;
		}
		return url;
	}

	// The bytes embeddedFile put in the program, read at once, for what needs them before any
	// load can settle (Godot hands its built-in font to FreeType this way, default_theme.cpp).
	export function embeddedFileBytes(url: string): uint8[] {
		const size = voidEmbeddedSize(url);
		const bytes: uint8[] = new Array<uint8>(Math.max(size, 1));
		if (size > 0) { voidEmbeddedCopy(url, bytes[0]); }
		return size > 0 ? bytes : [];
	}
} else {
	import { Buffer } from "std/core/buffer";

	export function embeddedUrl(url: string): string { return url; }

	export function embeddedFileBytes(url: string): uint8[] {
		const decoded = Buffer.fromString(url.substring((url.indexOf(",") as int32) + 1), "base64");
		const bytes: uint8[] = new Array<uint8>(decoded.length as int32);
		for (let i = 0; i < (decoded.length as int32); i++) { bytes[i] = decoded[i] as uint8; }
		return bytes;
	}
}

// `url` names the file from the directory msc runs in, so two files never share one.
function embeddedCode(url: string, file: string): string {
	let symbol: string = "voidEmbedded";
	for (let i = 0; i < url.length; i++) {
		const code: int32 = url.charCodeAt(i) as int32;
		const plain: boolean = (code >= 48 && code <= 57) || (code >= 65 && code <= 90) || (code >= 97 && code <= 122);
		symbol += plain ? url.charAt(i) : "_" + code;
	}
	// NDK 28's clang 19.0.0 (r530567c) predates #embed; its assembler's .incbin reads the same file
	// on ELF. A compiler with neither stops here by name.
	return "/*VARSECTION*/\n" +
		"extern void voidEmbeddedAdd(const char *url, const unsigned char *bytes, int size);\n" +
		"// " + changeStamp(file) + "\n" +
		"#if defined(__has_embed)\n" +
		"#pragma clang diagnostic push\n#pragma clang diagnostic ignored \"-Wc23-extensions\"\n" +
		"static const unsigned char " + symbol + "[] = {\n" +
		"#embed \"" + file + "\"\n};\n#pragma clang diagnostic pop\n" +
		"#define " + symbol + "_size ((int)sizeof " + symbol + ")\n" +
		"#elif defined(__ELF__)\n" +
		"__asm__(\".pushsection .rodata\\n.balign 16\\n.hidden " + symbol + "\\n" + symbol + ":\\n" +
		".incbin \\\"" + file + "\\\"\\n.hidden " + symbol + "_end\\n" + symbol + "_end:\\n.popsection\\n\");\n" +
		"extern const unsigned char " + symbol + "[], " + symbol + "_end[];\n" +
		"#define " + symbol + "_size ((int)(" + symbol + "_end - " + symbol + "))\n" +
		"#else\n#error \"embeddedFile: this C compiler has neither #embed nor an ELF .incbin\"\n#endif\n" +
		"__attribute__((constructor)) static void " + symbol + "_add(void) {\n" +
		"\tvoidEmbeddedAdd(\"" + url + "\", " + symbol + ", " + symbol + "_size);\n}";
}

const BASE64 = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";

function dataUrl(file: string): string {
	const read = readFileBytes(file);
	if (!read.ok) { return ""; }
	const parts: string[] = [];
	const bytes = read.value;
	for (let i = 0; i < bytes.length; i += 3) {
		const left = bytes.length - i;
		const word = ((bytes[i] as int32) << 16) | ((left > 1 ? bytes[i + 1] as int32 : 0) << 8) | (left > 2 ? bytes[i + 2] as int32 : 0);
		parts.push(BASE64.charAt((word >> 18) & 63) + BASE64.charAt((word >> 12) & 63) +
			(left > 1 ? BASE64.charAt((word >> 6) & 63) : "=") + (left > 2 ? BASE64.charAt(word & 63) : "="));
	}
	return "data:application/octet-stream;base64," + parts.join("");
}

// Declares `name`, a string constant, as the URL of the file at `path` beside the calling module.
export macro embeddedFile(name: Node, path: Node): Node {
	if (name.kind != NodeKind.Identifier) {
		error("embeddedFile: the first argument names the constant it declares", name);
	}
	if (path.kind != NodeKind.StringLiteral) {
		error("embeddedFile: the second argument is a path written out, as the compiler reads it", path);
	}
	const file = normalize(join(dirname(expansionFile()), stringValue(path)));
	if (!isFile(file)) { error("embeddedFile: there is no file " + file, path); }
	const checked = bindSym("embeddedUrl");
	if (checked == null) { error("embeddedFile: embeddedUrl is not in scope", name); }
	const statements: Node[] = [];
	let url: string = "";
	when (js) {
		url = dataUrl(file);
	} else {
		url = EMBEDDED + relative(normalize(cwd()), file);
		const code: Node = createNodeAt(NodeKind.StringLiteral, { value: embeddedCode(url, file) }, name.location);
		const directive: Node = createNodeAt(NodeKind.MacroInvocation,
			{ macroName: "emit", macroArgs: [code], macroHasParens: true }, name.location);
		statements.push(createNodeAt(NodeKind.ExprStmt, { expr: directive }, name.location));
	}
	const text: Node = createNodeAt(NodeKind.StringLiteral, { value: url }, name.location);
	const value: Node = createNodeAt(NodeKind.CallExpr, { callee: checked, arguments: [text] }, name.location);
	statements.push(createNodeAt(NodeKind.VariableDecl, {
		declName: name.name, declType: "string", initializer: value, declKind: DeclKind.Const, nameLocation: name.location,
	}, name.location));
	return createNodeAt(NodeKind.SpliceMany, { spliceNodes: statements }, name.location);
}
