import { Intrinsic } from "../ir";
import { isMath, mathName } from "../spelling";

export function mslReservedWords(): string[] {
	let words = [
		"alignas", "alignof", "and", "and_eq", "asm", "auto", "bitand", "bitor", "bool", "break",
		"case", "catch", "char", "char16_t", "char32_t", "class", "compl", "const", "constexpr",
		"const_cast", "continue", "decltype", "default", "delete", "do", "double", "dynamic_cast",
		"else", "enum", "explicit", "export", "extern", "false", "final", "float", "for", "friend",
		"goto", "if", "inline", "int", "long", "mutable", "namespace", "new", "noexcept", "not",
		"not_eq", "nullptr", "operator", "or", "or_eq", "override", "private", "protected",
		"public", "register", "reinterpret_cast", "return", "short", "signed", "sizeof", "static",
		"static_assert", "static_cast", "struct", "switch", "template", "this", "thread_local",
		"throw", "true", "try", "typedef", "typeid", "typename", "union", "unsigned", "using",
		"virtual", "void", "volatile", "wchar_t", "while", "xor", "xor_eq",
		"metal", "std", "main", "kernel", "vertex", "fragment", "compute", "device", "constant",
		"thread", "threadgroup", "threadgroup_imageblock", "ray_data", "object_data", "stage_in",
		"half", "uint", "ushort", "uchar", "size_t", "ptrdiff_t", "access", "array", "vec",
		"matrix", "packed_float2", "packed_float3", "packed_float4", "sampler", "texture1d",
		"texture2d", "texture3d", "texturecube", "texture2d_array", "texturecube_array",
		"texture2d_ms", "depth2d", "depth2d_array", "depthcube", "depth2d_ms", "level", "bias",
		"discard_fragment", "select", "fmod", "rint", "rsqrt", "faceforward", "dfdx", "dfdy",
		"all", "any", "as_type", "ctz", "clz", "extract_bits", "insert_bits", "popcount",
		"reverse_bits", "half", "modf", "frexp",
	];
	for (const scalar of ["float", "int", "uint", "bool", "half"]) {
		for (let n = 2; n <= 4; n++) {
			words.push(scalar + String(n));
			if (scalar == "float" || scalar == "half") {
				for (let r = 2; r <= 4; r++) { words.push(scalar + String(n) + "x" + String(r)); }
			}
		}
	}
	for (let i = 0; i <= (Intrinsic.TextureDimensions as int32); i++) {
		const op = i as Intrinsic;
		if (!isMath(op)) { continue; }
		const name = builtinName(op);
		if (name != "") { words.push(name); }
	}
	return words;
}

export function builtinName(op: Intrinsic): string {
	return match (op) {
		Intrinsic.Round => "rint",
		Intrinsic.InverseSqrt => "rsqrt",
		Intrinsic.Dpdx => "dfdx",
		Intrinsic.Dpdy => "dfdy",
		Intrinsic.DpdxCoarse | Intrinsic.DpdxFine => "dfdx",
		Intrinsic.DpdyCoarse | Intrinsic.DpdyFine => "dfdy",
		Intrinsic.FwidthCoarse | Intrinsic.FwidthFine => "fwidth",
		Intrinsic.CountLeadingZeros => "clz",
		Intrinsic.CountTrailingZeros => "ctz",
		Intrinsic.CountOneBits => "popcount",
		Intrinsic.ReverseBits => "reverse_bits",
		Intrinsic.Pack4x8Unorm => "pack_float_to_unorm4x8",
		Intrinsic.Pack4x8Snorm => "pack_float_to_snorm4x8",
		Intrinsic.Pack2x16Unorm => "pack_float_to_unorm2x16",
		Intrinsic.Pack2x16Snorm => "pack_float_to_snorm2x16",
		Intrinsic.Unpack4x8Unorm => "unpack_unorm4x8_to_float",
		Intrinsic.Unpack4x8Snorm => "unpack_snorm4x8_to_float",
		Intrinsic.Unpack2x16Unorm => "unpack_unorm2x16_to_float",
		Intrinsic.Unpack2x16Snorm => "unpack_snorm2x16_to_float",
		Intrinsic.FirstLeadingBit | Intrinsic.FirstTrailingBit | Intrinsic.ExtractBits |
			Intrinsic.InsertBits | Intrinsic.Pack2x16Float | Intrinsic.Unpack2x16Float => "",
		Intrinsic.Sign | Intrinsic.Degrees | Intrinsic.Radians | Intrinsic.Modf |
			Intrinsic.Frexp => "",
		_ => mathName(op),
	};
}
