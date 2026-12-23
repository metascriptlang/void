import { Vec2f, Vec4f, mat2x2f, vec4f } from "../../shader/std";
import { LitBindings } from "../shader3d";

export struct MapTexels {
	texel1: Vec4f;
	texel2: Vec4f;
	texel3: Vec4f;
	texel4: Vec4f;
	texel5: Vec4f;
	texel6: Vec4f;
	texel7: Vec4f;
}

function mapUv(uvs: Vec4f, matrix: Vec4f, offset: Vec4f): Vec2f {
	const uv = offset.z > 0.5 ? uvs.zw : uvs.xy;
	return mat2x2f(matrix.xy, matrix.zw) * uv + offset.xy;
}

// What a role reads: its map's texel, white when it has none, which leaves its factor alone.
export function mapAt(texels: MapTexels, which: float32): Vec4f {
	let texel = vec4f(1.0);
	if (which > 6.5) {
		texel = texels.texel7;
	} else if (which > 5.5) {
		texel = texels.texel6;
	} else if (which > 4.5) {
		texel = texels.texel5;
	} else if (which > 3.5) {
		texel = texels.texel4;
	} else if (which > 2.5) {
		texel = texels.texel3;
	} else if (which > 1.5) {
		texel = texels.texel2;
	} else if (which > 0.5) {
		texel = texels.texel1;
	}
	return texel;
}

export function uvAt(b: LitBindings, uvs: Vec4f, which: float32): Vec2f {
	let uv = uvs.xy;
	if (which > 6.5) {
		uv = mapUv(uvs, b.physicalParams.uvMatrix7, b.physicalParams.uvOffset7);
	} else if (which > 5.5) {
		uv = mapUv(uvs, b.physicalParams.uvMatrix6, b.physicalParams.uvOffset6);
	} else if (which > 4.5) {
		uv = mapUv(uvs, b.physicalParams.uvMatrix5, b.physicalParams.uvOffset5);
	} else if (which > 3.5) {
		uv = mapUv(uvs, b.physicalParams.uvMatrix4, b.physicalParams.uvOffset4);
	} else if (which > 2.5) {
		uv = mapUv(uvs, b.physicalParams.uvMatrix3, b.physicalParams.uvOffset3);
	} else if (which > 1.5) {
		uv = mapUv(uvs, b.physicalParams.uvMatrix2, b.physicalParams.uvOffset2);
	} else if (which > 0.5) {
		uv = mapUv(uvs, b.physicalParams.uvMatrix1, b.physicalParams.uvOffset1);
	}
	return uv;
}
