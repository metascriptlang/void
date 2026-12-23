import { ExprKind, ScalarKind, ShaderExpr, ShaderType, ShaderTypeKind } from "../ir";
import { lanes } from "../print/shaderPrinter";
import { GlslPrinter } from "./glslPrinter";

function stride(t: ShaderType): int32 { return t.kind == ShaderTypeKind.Matrix ? t.columns : 1; }

function blockRow(this p: GlslPrinter, r: int32, row: string): string {
	return p.blockNames[r] + "[" + row + "]";
}

function matrixRows(
	this p: GlslPrinter,
	r: int32,
	t: ShaderType,
	row: (column: int32) => string,
): string {
	let columns: string[] = [];
	for (let c = 0; c < t.columns; c++) {
		const whole = p.blockRow(r, row(c));
		columns.push(t.rows == 4 ? whole : whole + "." + lanes(0, t.rows));
	}
	return p.typeName(t) + "(" + columns.join(", ") + ")";
}

function twoRowColumns(this p: GlslPrinter, r: int32, t: ShaderType, offset: int32): string {
	let columns: string[] = [];
	for (let c = 0; c < t.columns; c++) {
		const at = offset + 8 * c;
		const lane = (at % 16) / 4;
		columns.push(p.blockRow(r, String(at / 16)) + "." + lanes(lane, 2));
	}
	return p.typeName(t) + "(" + columns.join(", ") + ")";
}

function elementText(
	this p: GlslPrinter,
	r: int32,
	t: ShaderType,
	row: int32,
	index: string,
): string {
	const at = (column: int32) => {
		const fixed = row + column;
		if (index == "") { return String(fixed); }
		const scaled = stride(t) == 1 ? index : index + " * " + String(stride(t));
		return fixed == 0 ? scaled : String(fixed) + " + " + scaled;
	};
	return t.kind == ShaderTypeKind.Matrix ? p.matrixRows(r, t, at) : p.blockRow(r, at(0));
}

export function memberText(this p: GlslPrinter, e: ShaderExpr): string {
	const r = e.index;
	const t = e.type;
	const offset = p.blockOffsets[r][e.member];
	const row = offset / 16;
	if (t.kind == ShaderTypeKind.Array) {
		let elements: string[] = [];
		for (let i = 0; i < t.length; i++) {
			elements.push(p.elementText(r, t.element[0], row + i * stride(t.element[0]), ""));
		}
		return p.typeName(t) + p.arraySuffix(t) + "(" + elements.join(", ") + ")";
	}
	if (t.kind == ShaderTypeKind.Matrix) {
		return t.rows == 2 ? p.twoRowColumns(r, t, offset) : p.elementText(r, t, row, "");
	}
	const lane = (offset % 16) / 4;
	const width = t.kind == ShaderTypeKind.Vector ? t.rows : 1;
	const whole = p.blockRow(r, String(row));
	return lane == 0 && width == 4 ? whole : whole + "." + lanes(lane, width);
}

export function indexText(this p: GlslPrinter, e: ShaderExpr): string {
	const base = e.operands[0];
	const at = e.operands[1];
	if (base.kind != ExprKind.BlockMember || base.type.kind != ShaderTypeKind.Array) {
		return p.postfixBase(base) + "[" + p.expr(at) + "]";
	}
	const element = base.type.element[0];
	const row = p.blockOffsets[base.index][base.member] / 16;
	if (at.kind == ExprKind.Literal) {
		return p.elementText(base.index, element, row + (at.value as int32) * stride(element), "");
	}
	if (element.kind == ShaderTypeKind.Matrix) { p.pure("[]", [at]); }
	const index = at.type.scalar == ScalarKind.I32 ? p.operand(at) : p.intText(at);
	return p.elementText(base.index, element, row, index);
}
