export enum ScalarKind {
	F32,
	I32,
	U32,
	Bool,
}

export enum ShaderTypeKind {
	Void,
	Scalar,
	Vector,
	Matrix,
	Array,
	RuntimeArray,
	Struct,
	Texture,
	Sampler,
	StorageTexture,
	Atomic,
	ExchangeResult,
	ModfResult,
	FrexpResult,
}

export enum TextureShape {
	D2,
	D2Array,
	D3,
	Cube,
	CubeArray,
	Depth2d,
	Depth2dArray,
	DepthCube,
	Multisampled2d,
	D1,
}

export enum TexelFormat {
	Rgba8unorm,
	Rgba8snorm,
	Rgba8uint,
	Rgba16float,
	Rgba32float,
	R32float,
	R32uint,
	Rg32float,
	Rgba8sint,
	Rgba16uint,
	Rgba16sint,
	R32sint,
	Rg32uint,
	Rg32sint,
	Rgba32uint,
	Rgba32sint,
	Bgra8unorm,
}

// The scalar of a storage texel: WGSL's texel format table gives each format the channel type
// textureLoad returns and textureStore takes, a vec4 of it.
export function texelScalar(format: TexelFormat): ScalarKind {
	if (format == TexelFormat.Rgba8uint || format == TexelFormat.Rgba16uint ||
		format == TexelFormat.R32uint || format == TexelFormat.Rg32uint ||
		format == TexelFormat.Rgba32uint) {
		return ScalarKind.U32;
	}
	if (format == TexelFormat.Rgba8sint || format == TexelFormat.Rgba16sint ||
		format == TexelFormat.R32sint || format == TexelFormat.Rg32sint ||
		format == TexelFormat.Rgba32sint) {
		return ScalarKind.I32;
	}
	if (format == TexelFormat.Rgba8unorm || format == TexelFormat.Rgba8snorm ||
		format == TexelFormat.Rgba16float || format == TexelFormat.Rgba32float ||
		format == TexelFormat.R32float || format == TexelFormat.Rg32float ||
		format == TexelFormat.Bgra8unorm) {
		return ScalarKind.F32;
	}
	throw new Error("texelScalar: a texel format with no channel type");
}

export enum Access {
	Read,
	Write,
	ReadWrite,
}

export class ShaderType {
	kind: ShaderTypeKind = ShaderTypeKind.Void;
	scalar: ScalarKind = ScalarKind.F32;
	rows: int32 = 1;
	columns: int32 = 1;
	length: int32 = 0;
	element: ShaderType[] = [];
	structIndex: int32 = -1;
	shape: TextureShape = TextureShape.D2;
	format: TexelFormat = TexelFormat.Rgba8unorm;
	access: Access = Access.Read;
}

export function isDepthShape(shape: TextureShape): boolean {
	return shape == TextureShape.Depth2d || shape == TextureShape.Depth2dArray ||
		shape == TextureShape.DepthCube;
}

export function isArrayTexture(t: ShaderType): boolean {
	return t.shape == TextureShape.D2Array || t.shape == TextureShape.CubeArray ||
		t.shape == TextureShape.Depth2dArray;
}

export function isNumericShape(t: ShaderType): boolean {
	return (t.kind == ShaderTypeKind.Scalar || t.kind == ShaderTypeKind.Vector) &&
		t.scalar != ScalarKind.Bool;
}

export function sameShape(a: ShaderType, b: ShaderType): boolean {
	return a.kind == b.kind && (a.kind == ShaderTypeKind.Scalar || a.rows == b.rows);
}

export function scalarType(scalar: ScalarKind): ShaderType {
	let t = new ShaderType();
	t.kind = ShaderTypeKind.Scalar;
	t.scalar = scalar;
	return t;
}

export function vectorType(scalar: ScalarKind, rows: int32): ShaderType {
	let t = scalarType(scalar);
	t.kind = ShaderTypeKind.Vector;
	t.rows = rows;
	return t;
}

export function matrixType(columns: int32, rows: int32): ShaderType {
	let t = vectorType(ScalarKind.F32, rows);
	t.kind = ShaderTypeKind.Matrix;
	t.columns = columns;
	return t;
}

export function indexCount(t: ShaderType): int32 {
	return match (t.kind) {
		ShaderTypeKind.Vector => t.rows,
		ShaderTypeKind.Matrix => t.columns,
		ShaderTypeKind.Array => t.length,
		_ => 0,
	};
}

export function arrayType(element: ShaderType, length: int32): ShaderType {
	let t = new ShaderType();
	t.kind = length < 0 ? ShaderTypeKind.RuntimeArray : ShaderTypeKind.Array;
	t.length = length;
	t.element = [element];
	return t;
}

export function structType(structIndex: int32): ShaderType {
	let t = new ShaderType();
	t.kind = ShaderTypeKind.Struct;
	t.structIndex = structIndex;
	return t;
}

export function textureType(shape: TextureShape, texel: ScalarKind): ShaderType {
	let t = scalarType(texel);
	t.kind = ShaderTypeKind.Texture;
	t.shape = shape;
	return t;
}

export function samplerType(): ShaderType {
	let t = new ShaderType();
	t.kind = ShaderTypeKind.Sampler;
	return t;
}

export function storageTextureType(
	format: TexelFormat,
	access: Access,
	shape: TextureShape = TextureShape.D2,
): ShaderType {
	let t = new ShaderType();
	t.kind = ShaderTypeKind.StorageTexture;
	t.format = format;
	t.access = access;
	t.shape = shape;
	return t;
}

export function atomicType(scalar: ScalarKind): ShaderType {
	let t = scalarType(scalar);
	t.kind = ShaderTypeKind.Atomic;
	return t;
}

// WGSL's __atomic_compare_exchange_result<T>: member 0 is old_value, member 1 exchanged.
export function exchangeResultType(scalar: ScalarKind): ShaderType {
	let t = scalarType(scalar);
	t.kind = ShaderTypeKind.ExchangeResult;
	return t;
}

// WGSL's __modf_result_* and __frexp_result_*: rows is 1 for the f32 forms and the width of a
// vector
// form otherwise. Member 0 is fract, member 1 whole for modf and exp for frexp.
export function modfResultType(rows: int32): ShaderType {
	let t = scalarType(ScalarKind.F32);
	t.kind = ShaderTypeKind.ModfResult;
	t.rows = rows;
	return t;
}

export function frexpResultType(rows: int32): ShaderType {
	let t = modfResultType(rows);
	t.kind = ShaderTypeKind.FrexpResult;
	return t;
}

export function isPredeclaredResult(t: ShaderType): boolean {
	return t.kind == ShaderTypeKind.ExchangeResult || t.kind == ShaderTypeKind.ModfResult ||
		t.kind == ShaderTypeKind.FrexpResult;
}

function shapeOf(scalar: ScalarKind, rows: int32): ShaderType {
	return rows == 1 ? scalarType(scalar) : vectorType(scalar, rows);
}

export function predeclaredMemberType(t: ShaderType, member: int32): ShaderType {
	const exponent = t.kind == ShaderTypeKind.FrexpResult && member == 1;
	return shapeOf(exponent ? ScalarKind.I32 : ScalarKind.F32, t.rows);
}

export function sameShaderType(a: ShaderType, b: ShaderType): boolean {
	if (a.kind != b.kind || a.scalar != b.scalar || a.rows != b.rows || a.columns != b.columns ||
		a.length != b.length || a.structIndex != b.structIndex || a.shape != b.shape ||
		a.format != b.format || a.access != b.access || a.element.length != b.element.length) {
		return false;
	}
	return a.element.length == 0 || sameShaderType(a.element[0], b.element[0]);
}

export function isIntegral(t: ShaderType): boolean {
	const own = t.kind == ShaderTypeKind.Array ? t.element[0] : t;
	return (own.kind == ShaderTypeKind.Scalar || own.kind == ShaderTypeKind.Vector) &&
		(own.scalar == ScalarKind.I32 || own.scalar == ScalarKind.U32);
}
