import { Intrinsic } from "../ir";
import { isMath, mathName } from "../spelling";

export function wgslReservedWords(): string[] {
	let words = [
		"alias", "break", "case", "const", "const_assert", "continue", "continuing", "default",
		"diagnostic", "discard", "else", "enable", "false", "fn", "for", "if", "let", "loop",
		"override", "requires", "return", "struct", "switch", "true", "var", "while",
		"NULL", "Self", "abstract", "active", "alignas", "alignof", "as", "asm", "asm_fragment",
		"async", "attribute", "auto", "await", "become", "cast", "catch", "class", "co_await",
		"co_return", "co_yield", "coherent", "column_major", "common", "compile",
		"compile_fragment", "concept", "const_cast", "consteval", "constexpr", "constinit",
		"crate", "debugger", "decltype", "delete", "demote", "demote_to_helper", "do",
		"dynamic_cast", "enum", "explicit", "export", "extends", "extern", "external",
		"fallthrough", "filter", "final", "finally", "friend", "from", "fxgroup", "get", "goto",
		"groupshared", "highp", "impl", "implements", "import", "inline", "instanceof",
		"interface", "layout", "lowp", "macro", "macro_rules", "match", "mediump", "meta", "mod",
		"module", "move", "mut", "mutable", "namespace", "new", "nil", "noexcept", "noinline",
		"nointerpolation", "non_coherent", "noncoherent", "noperspective", "null", "nullptr",
		"of", "operator", "package", "packoffset", "partition", "pass", "patch", "pixelfragment",
		"precise", "precision", "premerge", "priv", "protected", "pub", "public", "readonly",
		"ref", "regardless", "register", "reinterpret_cast", "require", "resource", "restrict",
		"self", "set", "shared", "sizeof", "smooth", "snorm", "static", "static_assert",
		"static_cast", "std", "subroutine", "super", "target", "template", "this",
		"thread_local", "throw", "trait", "try", "type", "typedef", "typeid", "typename",
		"typeof", "union", "unless", "unorm", "unsafe", "unsized", "use", "using", "varying",
		"virtual", "volatile", "wgsl", "where", "with", "writeonly", "yield",
		"bool", "f16", "f32", "i32", "u32", "array", "atomic", "ptr", "sampler",
		"sampler_comparison", "texture_1d", "texture_2d", "texture_2d_array", "texture_3d",
		"texture_cube", "texture_cube_array", "texture_multisampled_2d", "texture_depth_2d",
		"texture_depth_2d_array", "texture_depth_cube", "texture_depth_cube_array",
		"texture_depth_multisampled_2d", "texture_storage_1d", "texture_storage_2d",
		"texture_storage_2d_array", "texture_storage_3d", "texture_external",
		"function", "private", "workgroup", "uniform", "storage", "handle", "read", "write",
		"read_write", "rgba8unorm", "rgba8snorm", "rgba8uint", "rgba8sint", "rgba16uint",
		"rgba16sint", "rgba16float", "r32uint", "r32sint", "r32float", "rg32uint", "rg32sint",
		"rg32float", "rgba32uint", "rgba32sint", "rgba32float", "bgra8unorm",
		"all", "any", "select", "bitcast", "textureSample", "textureSampleLevel", "textureLoad",
		"textureStore", "textureDimensions", "textureSampleCompare", "textureSampleCompareLevel",
		"main",
	];
	for (let n = 2; n <= 4; n++) {
		words.push("vec" + String(n));
		for (const suffix of ["f", "h", "i", "u"]) { words.push("vec" + String(n) + suffix); }
		for (let r = 2; r <= 4; r++) {
			const mat = "mat" + String(n) + "x" + String(r);
			words.push(mat);
			words.push(mat + "f");
			words.push(mat + "h");
		}
	}
	for (let i = 0; i <= (Intrinsic.TextureDimensions as int32); i++) {
		const op = i as Intrinsic;
		if (!isMath(op) && op != Intrinsic.Select) { continue; }
		const name = builtinName(op);
		if (name != "") { words.push(name); }
	}
	return words;
}

export function builtinName(op: Intrinsic): string {
	return match (op) {
		Intrinsic.InverseSqrt => "inverseSqrt",
		Intrinsic.FaceForward => "faceForward",
		Intrinsic.Dpdx => "dpdx",
		Intrinsic.Dpdy => "dpdy",
		Intrinsic.DpdxCoarse => "dpdxCoarse",
		Intrinsic.DpdxFine => "dpdxFine",
		Intrinsic.DpdyCoarse => "dpdyCoarse",
		Intrinsic.DpdyFine => "dpdyFine",
		Intrinsic.Select => "select",
		Intrinsic.CountOneBits => "countOneBits",
		Intrinsic.ReverseBits => "reverseBits",
		Intrinsic.FirstLeadingBit => "firstLeadingBit",
		Intrinsic.FirstTrailingBit => "firstTrailingBit",
		Intrinsic.ExtractBits => "extractBits",
		Intrinsic.InsertBits => "insertBits",
		Intrinsic.Pack4x8Unorm => "pack4x8unorm",
		Intrinsic.Pack4x8Snorm => "pack4x8snorm",
		Intrinsic.Pack2x16Unorm => "pack2x16unorm",
		Intrinsic.Pack2x16Snorm => "pack2x16snorm",
		Intrinsic.Pack2x16Float => "pack2x16float",
		Intrinsic.Unpack4x8Unorm => "unpack4x8unorm",
		Intrinsic.Unpack4x8Snorm => "unpack4x8snorm",
		Intrinsic.Unpack2x16Unorm => "unpack2x16unorm",
		Intrinsic.Unpack2x16Snorm => "unpack2x16snorm",
		Intrinsic.Unpack2x16Float => "unpack2x16float",
		_ => mathName(op),
	};
}
