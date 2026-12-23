import { ShaderType, ShaderTypeKind } from "../ir";
import { splitHelperName, splitMember, splitStructName } from "../spelling";
import { inverseName } from "../print/compactPrinter";

export const FORCE_INLINE = "static inline __attribute__((always_inline))";

export function recordText(name: string, members: string[]): string {
	return "struct " + name + " {\n" + members.map((m) => "  " + m + ";\n").join("") + "};";
}

export function exchangeSuffix(slot: int32): string { return slot == 0 ? "I32" : "U32"; }

export function exchangeText(slot: int32): string {
	const scalar = slot == 0 ? "int" : "uint";
	const result = "AtomicExchange" + exchangeSuffix(slot);
	return recordText(result, [scalar + " old_value", "bool exchanged"]) + "\n\n" +
		"template <typename A>\n" + FORCE_INLINE + " " + result + " atomicCompareExchangeWeak" +
		exchangeSuffix(slot) + "(A place, " + scalar + " compare, " + scalar + " value) {\n" +
		"  bool exchanged = atomic_compare_exchange_weak_explicit(place, &compare, value, " +
		"memory_order_relaxed, memory_order_relaxed);\n  return " + result +
		"{compare, exchanged};\n}";
}

export function inverseHelper(n: int32): string {
	const mat = "float" + String(n) + "x" + String(n);
	const body = match (n) {
		2 => [
			"float k = 1.0 / determinant(m);",
			"return float2x2(float2(m[1].y, -m[0].y) * k, float2(-m[1].x, m[0].x) * k);",
		],
		3 => [
			"float k = 1.0 / determinant(m);",
			"return transpose(float3x3(cross(m[1], m[2]) * k, cross(m[2], m[0]) * k, " +
				"cross(m[0], m[1]) * k));",
		],
		_ => [
			"float3 a = m[0].xyz;",
			"float3 b = m[1].xyz;",
			"float3 c = m[2].xyz;",
			"float3 d = m[3].xyz;",
			"float3 s = cross(a, b);",
			"float3 t = cross(c, d);",
			"float3 u = a * m[1].w - b * m[0].w;",
			"float3 v = c * m[3].w - d * m[2].w;",
			"float k = 1.0 / (dot(s, v) + dot(t, u));",
			"return transpose(float4x4(",
			"  float4(cross(b, v * k) + t * k * m[1].w, -dot(b, t * k)),",
			"  float4(cross(v * k, a) - t * k * m[0].w, dot(a, t * k)),",
			"  float4(cross(d, u * k) + s * k * m[3].w, -dot(d, s * k)),",
			"  float4(cross(u * k, c) - s * k * m[2].w, dot(c, s * k))));",
		],
	};
	return FORCE_INLINE + " " + mat + " " + inverseName(n) + "(" + mat + " m) {\n" +
		body.map((line) => "  " + line + "\n").join("") + "}";
}

export function splitText(t: ShaderType, half: string, other: string): string {
	const result = splitStructName(t);
	const call = t.kind == ShaderTypeKind.ModfResult ? "modf" : "frexp";
	return recordText(result, [half + " " + splitMember(t, 0), other + " " + splitMember(t, 1)]) +
		"\n\n" + FORCE_INLINE + " " + result + " " + splitHelperName(t) + "(" + half +
		" arg) {\n  " + other + " other;\n  " + half + " part = " + call +
		"(arg, other);\n  return " + result + "{part, other};\n}";
}
