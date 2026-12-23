import {
	Access,
	Intrinsic,
	ShaderExpr,
	ShaderStage,
	ShaderTypeKind,
	TextureShape,
	hasOffset,
	isArrayTexture,
	offsetOf,
	sampleBase,
} from "../ir";
import { hasCallOrEffect, withoutSamplers } from "../irWalk";
import { MslPrinter } from "./mslPrinter";

function texelCoordinate(this p: MslPrinter, at: ShaderExpr): string {
	const rows = at.type.kind == ShaderTypeKind.Vector ? String(at.type.rows) : "";
	return "uint" + rows + "(" + p.expr(at) + ")";
}

function lookup(this p: MslPrinter, o: ShaderExpr[]): string[] {
	let args = [p.expr(o[1]), p.expr(o[2])];
	if (isArrayTexture(o[0].type)) { args.push("uint(" + p.expr(o[3]) + ")"); }
	return args;
}

function gradientName(this p: MslPrinter, shape: TextureShape): string {
	return match (shape) {
		TextureShape.D3 => "gradient3d(",
		TextureShape.Cube | TextureShape.CubeArray | TextureShape.DepthCube => "gradientcube(",
		TextureShape.D2 | TextureShape.D2Array | TextureShape.Depth2d |
			TextureShape.Depth2dArray => "gradient2d(",
		TextureShape.Multisampled2d => p.fail("a gradient sample of a multisampled texture"),
		TextureShape.D1 => p.fail("a gradient sample of a 1D texture"),
	};
}

function levelText(this p: MslPrinter, e: ShaderExpr): string {
	const shape = e.operands[0].type.shape;
	const picked = e.operands.slice(isArrayTexture(e.operands[0].type) ? 4 : 3);
	return match (e.intrinsic) {
		Intrinsic.TextureSample => p.stage == ShaderStage.Fragment || shape == TextureShape.D1 ?
			"" : "level(0.0)",
		Intrinsic.TextureSampleLevel => shape == TextureShape.D1 ? "" :
			"level(" + p.expr(picked[0]) + ")",
		Intrinsic.TextureSampleBias => "bias(" + p.expr(picked[0]) + ")",
		Intrinsic.TextureSampleGrad => p.gradientName(shape) + p.expr(picked[0]) + ", " +
			p.expr(picked[1]) + ")",
		_ => p.fail(e.intrinsic.toString() + " is no explicit sample"),
	};
}

export function sampleText(this p: MslPrinter, e: ShaderExpr): string {
	let args = p.lookup(e.operands);
	const level = p.levelText(e);
	if (level != "") { args.push(level); }
	if (hasOffset(e)) { args.push(p.expr(offsetOf(e))); }
	return p.expr(e.operands[0]) + ".sample(" + args.join(", ") + ")";
}

export function compareText(this p: MslPrinter, e: ShaderExpr, level: boolean): string {
	let args = p.lookup(e.operands);
	args.push(p.expr(e.operands[sampleBase(e) - 1]));
	if (level) { args.push("level(0.0)"); }
	if (hasOffset(e)) { args.push(p.expr(offsetOf(e))); }
	return p.expr(e.operands[0]) + ".sample_compare(" + args.join(", ") + ")";
}

export function loadText(this p: MslPrinter, e: ShaderExpr): string {
	const o = withoutSamplers(e.operands);
	if (o.length < 2) { return p.fail("TextureLoad without coordinates"); }
	const t = o[0].type;
	const texture = p.expr(o[0]);
	const at = p.texelCoordinate(o[1]);
	if (t.kind == ShaderTypeKind.StorageTexture) {
		if (t.access == Access.Write) {
			return p.fail("TextureLoad of a write-only storage texture");
		}
		return texture + ".read(" + at + p.layerText(o) + ")";
	}
	if (t.kind != ShaderTypeKind.Texture) {
		return p.fail("TextureLoad of a " + t.kind.toString());
	}
	if (t.shape == TextureShape.Cube || t.shape == TextureShape.CubeArray ||
		t.shape == TextureShape.DepthCube) {
		return p.fail("TextureLoad of a cube texture, which names no face");
	}
	const wanted = isArrayTexture(t) ? 4 : 3;
	if (o.length < wanted) {
		return p.fail(t.shape == TextureShape.Multisampled2d ?
			"TextureLoad of a multisampled texture takes a sample index" :
			"TextureLoad of a sampled texture takes a level");
	}
	let args = [at];
	for (let k = 2; k < wanted && t.shape != TextureShape.D1; k++) {
		args.push("uint(" + p.expr(o[k]) + ")");
	}
	return texture + ".read(" + args.join(", ") + ")";
}

function layerText(this p: MslPrinter, o: ShaderExpr[]): string {
	return o[0].type.shape == TextureShape.D2Array ? ", uint(" + p.expr(o[2]) + ")" : "";
}

export function storeText(this p: MslPrinter, e: ShaderExpr): string {
	const value = p.storedValue(e);
	if (value === null) { return ""; }
	const o = e.operands;
	if (o[0].type.access == Access.Read) {
		return p.fail("TextureStore to a read-only storage texture");
	}
	return p.expr(o[0]) + ".write(" + p.expr(value) + ", " + p.texelCoordinate(o[1]) +
		p.layerText(o) + ")";
}

export function dimensionsText(this p: MslPrinter, e: ShaderExpr): string {
	const o = withoutSamplers(e.operands);
	const t = o[0].type;
	if (t.kind != ShaderTypeKind.Texture && t.kind != ShaderTypeKind.StorageTexture) {
		return p.fail("TextureDimensions of a " + t.kind.toString());
	}
	const levelled = t.kind == ShaderTypeKind.Texture && t.shape != TextureShape.Multisampled2d &&
		t.shape != TextureShape.D1 && o.length > 1;
	if (levelled && hasCallOrEffect(o[1])) {
		return p.fail("TextureDimensions whose level calls a function");
	}
	const level = levelled ? "uint(" + p.expr(o[1]) + ")" : "";
	const texture = p.expr(o[0]);
	let sizes = [texture + ".get_width(" + level + ")"];
	if (t.shape != TextureShape.D1) { sizes.push(texture + ".get_height(" + level + ")"); }
	if (t.shape == TextureShape.D3) { sizes.push(texture + ".get_depth(" + level + ")"); }
	const wanted = e.type.kind == ShaderTypeKind.Vector ? e.type.rows :
		e.type.kind == ShaderTypeKind.Scalar ? 1 : 0;
	if (wanted != sizes.length) {
		return p.fail("TextureDimensions of " + String(sizes.length) + " sizes into a " +
			e.type.kind.toString());
	}
	return p.typeName(e.type) + "(" + sizes.join(", ") + ")";
}

export function countText(this p: MslPrinter, e: ShaderExpr, method: string): string {
	return p.typeName(e.type) + "(" + p.expr(e.operands[0]) + "." + method + "())";
}
