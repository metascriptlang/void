import { Intrinsic, ScalarKind, ShaderExpr, ShaderTypeKind } from "../ir";
import { mathName, splitHelperName, splitMember, splitStructName } from "../spelling";
import { isSquareMatrix, lanes } from "../print/shaderPrinter";
import { HlslPrinter } from "./hlslPrinter";

export function inverseOf(this p: HlslPrinter, e: ShaderExpr): string {
	const t = e.operands[0].type;
	if (!isSquareMatrix(t)) {
		return p.fail("Inverse of a " + t.kind.toString() + " that is no square matrix");
	}
	const typeText = p.typeName(t);
	const body = match (t.rows) {
		2 => "    return float2x2(m[1][1], -m[0][1], -m[1][0], m[0][0]) / determinant(m);\n",
		3 => "    float3 a = m[0];\n    float3 b = m[1];\n    float3 c = m[2];\n" +
			"    return transpose(float3x3(cross(b, c), cross(c, a), cross(a, b))) / " +
			"dot(a, cross(b, c));\n",
		_ => "    float3 a = m[0].xyz;\n    float3 b = m[1].xyz;\n    float3 c = m[2].xyz;\n" +
			"    float3 d = m[3].xyz;\n" +
			"    float x = m[0].w;\n    float y = m[1].w;\n    float z = m[2].w;\n" +
			"    float w = m[3].w;\n" +
			"    float3 s = cross(a, b);\n    float3 t = cross(c, d);\n" +
			"    float3 u = a * y - b * x;\n    float3 v = c * w - d * z;\n" +
			"    float k = 1.0 / (dot(s, v) + dot(t, u));\n" +
			"    s *= k;\n    t *= k;\n    u *= k;\n    v *= k;\n" +
			"    return transpose(float4x4(float4(cross(b, v) + t * y, -dot(b, t)), " +
			"float4(cross(v, a) - t * x, dot(a, t)), float4(cross(d, u) + s * w, -dot(d, s)), " +
			"float4(cross(u, c) - s * z, dot(c, s))));\n",
	};
	const name = p.helper("inverse " + typeText, "inverse",
		(n) => typeText + " " + n + "(" + typeText + " m)\n{\n" + body + "}\n");
	return name + "(" + p.expr(e.operands[0]) + ")";
}

// frexp and modf hand back one half through an
// out parameter, and frexp's mantissa is signed by hand because HLSL's carries no sign.
export function splitCall(this p: HlslPrinter, e: ShaderExpr): string {
	const t = e.type;
	const result = p.splitResult(t);
	const [half, other] = p.splitTypes(t);
	const modf = t.kind == ShaderTypeKind.ModfResult;
	const name = p.helper("splitCall " + splitStructName(t), splitHelperName(t), (n) =>
		result + " " + n + "(" + half + " arg)\n{\n    " + half + " other;\n    " + result +
		" result;\n    result." + splitMember(t, 0) + " = " +
		(modf ? "modf" : "sign(arg) * frexp") + "(arg, other);\n    result." +
		splitMember(t, 1) + " = " + (modf ? "other" : other + "(other)") +
		";\n    return result;\n}\n");
	return name + "(" + p.expr(e.operands[0]) + ")";
}

// HLSL has no intrinsic for these: each is a helper function, so an operand
// is evaluated once. FXC has no int overload of countbits, reversebits, firstbithigh and
// firstbitlow.
export function bitsOf(this p: HlslPrinter, e: ShaderExpr): string {
	const isSigned = e.type.scalar == ScalarKind.I32;
	const x = p.expr(e.operands[0]);
	const word = isSigned ? "asuint(" + x + ")" : x;
	const typed = (call: string) => isSigned ? "asint(" + call + ")" : call;
	return match (e.intrinsic) {
		Intrinsic.CountOneBits => typed("countbits(" + word + ")"),
		Intrinsic.ReverseBits => typed("reversebits(" + word + ")"),
		Intrinsic.FirstLeadingBit => typed("firstbithigh(" + x + ")"),
		Intrinsic.FirstTrailingBit => typed("firstbitlow(" + x + ")"),
		Intrinsic.CountLeadingZeros =>
			(isSigned ? "asint" : "") + "(31u - firstbithigh(" + word + "))",
		Intrinsic.CountTrailingZeros => typed("min(32u, firstbitlow(" + word + "))"),
		_ => p.fail(e.intrinsic.toString() + " counts no bits"),
	};
}

export function extractBitsOf(this p: HlslPrinter, e: ShaderExpr): string {
	const t = p.typeName(e.type);
	const name = p.helper("extractBits " + t, "extractBits", (n) =>
		t + " " + n + "(" + t + " e, uint offset, uint count)\n{\n" +
		"    uint w = 32u;\n    uint o = min(offset, w);\n    uint c = min(count, w - o);\n" +
		"    if (c == 0u) { return (" + t + ")0; }\n" +
		"    return (e << (w - c - o)) >> (w - c);\n}\n");
	return name + "(" + p.args(e.operands) + ")";
}

export function insertBitsOf(this p: HlslPrinter, e: ShaderExpr): string {
	const t = p.typeName(e.type);
	const name = p.helper("insertBits " + t, "insertBits", (n) =>
		t + " " + n + "(" + t + " e, " + t + " newBits, uint offset, uint count)\n{\n" +
		"    uint w = 32u;\n    uint o = min(offset, w);\n    uint c = min(count, w - o);\n" +
		"    if (c == 0u) { return e; }\n" +
		"    uint mask = (0xFFFFFFFFu >> (32u - c)) << o;\n" +
		"    return (e & ~mask) | ((newBits << o) & mask);\n}\n");
	return name + "(" + p.args(e.operands) + ")";
}

function packLanes(count: int32, width: int32, scale: string, signed: boolean): string {
	let parts: string[] = [];
	for (let i = 0; i < count; i++) {
		const component = "e." + lanes(i as int32, 1);
		const lane = signed ? "(int(round(clamp(" + component + ", -1.0, 1.0) * " + scale +
			")) & " + (width == 8 ? "0xFF" : "0xFFFF") + ")" :
			"uint(round(clamp(" + component + ", 0.0, 1.0) * " + scale + "))";
		parts.push(i == 0 ? lane : "(" + lane + " << " + String(i * width) + ")");
	}
	return signed ? "uint(" + parts.join(" | ") + ")" : parts.join(" | ");
}

function unpackLanes(width: int32, scale: string, signed: boolean): string {
	if (signed) {
		const shifts = width == 8 ? ["e << 24", "e << 16", "e << 8", "e"] : ["e << 16", "e"];
		const rows = String(shifts.length);
		return "max(float" + rows + "(int" + rows + "(" + shifts.join(", ") + ") >> " +
			String(32 - width) + ") / " + scale + ", -1.0)";
	}
	const fields = width == 8 ? ["e & 0xFF", "(e >> 8) & 0xFF", "(e >> 16) & 0xFF", "e >> 24"] :
		["e & 0xFFFF", "e >> 16"];
	return "float" + String(fields.length) + "(" + fields.join(", ") + ") / " + scale;
}

function packText(this p: HlslPrinter, op: Intrinsic): string {
	return match (op) {
		Intrinsic.Pack4x8Unorm => packLanes(4, 8, "255.0", false),
		Intrinsic.Pack4x8Snorm => packLanes(4, 8, "127.0", true),
		Intrinsic.Pack2x16Unorm => packLanes(2, 16, "65535.0", false),
		Intrinsic.Pack2x16Snorm => packLanes(2, 16, "32767.0", true),
		Intrinsic.Pack2x16Float => "f32tof16(e.x) | (f32tof16(e.y) << 16)",
		Intrinsic.Unpack4x8Unorm => unpackLanes(8, "255.0", false),
		Intrinsic.Unpack4x8Snorm => unpackLanes(8, "127.0", true),
		Intrinsic.Unpack2x16Unorm => unpackLanes(16, "65535.0", false),
		Intrinsic.Unpack2x16Snorm => unpackLanes(16, "32767.0", true),
		Intrinsic.Unpack2x16Float => "float2(f16tof32(e), f16tof32(e >> 16))",
		_ => p.fail(op.toString() + " has no HLSL helper"),
	};
}

export function packOf(this p: HlslPrinter, e: ShaderExpr): string {
	const op = e.intrinsic;
	const to = p.typeName(e.type);
	const from = p.typeName(e.operands[0].type);
	const name = p.helper(op.toString(), mathName(op), (n) =>
		to + " " + n + "(" + from + " e)\n{\n    return " + p.packText(op) + ";\n}\n");
	return name + "(" + p.expr(e.operands[0]) + ")";
}

// HLSL has no asinh, acosh, atanh or coarse and fine fwidth: each is a helper, so an operand
// is evaluated once. asinh is odd by construction, where the plain form loses
// every digit of a large negative operand to the cancellation in e + sqrt(e * e + 1).
export function polyfillOf(this p: HlslPrinter, e: ShaderExpr): string {
	const op = e.intrinsic;
	const t = p.typeName(e.type);
	const body = match (op) {
		Intrinsic.Asinh => "sign(e) * log(abs(e) + sqrt(e * e + 1.0))",
		Intrinsic.Acosh => "log(e + sqrt(e * e - 1.0))",
		Intrinsic.Atanh => "0.5 * log((1.0 + e) / (1.0 - e))",
		Intrinsic.FwidthCoarse => "abs(ddx_coarse(e)) + abs(ddy_coarse(e))",
		Intrinsic.FwidthFine => "abs(ddx_fine(e)) + abs(ddy_fine(e))",
		_ => p.fail(op.toString() + " has no HLSL helper"),
	};
	const name = p.helper(op.toString() + " " + t, mathName(op), (n) =>
		t + " " + n + "(" + t + " e)\n{\n    return " + body + ";\n}\n");
	return name + "(" + p.expr(e.operands[0]) + ")";
}

export function bitcastOf(this p: HlslPrinter, e: ShaderExpr): string {
	const to = e.type.scalar;
	const name = to == ScalarKind.F32 ? "asfloat" : to == ScalarKind.I32 ? "asint" : "asuint";
	return name + "(" + p.expr(e.operands[0]) + ")";
}
