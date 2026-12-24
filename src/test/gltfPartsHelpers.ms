import { bitcastF32toU32 } from "../shader/std";
import { rgbaPng } from "./imageBytes";
import { FilterMode, Wrap } from "../gpu/state";
import { GltfData, GltfMaterial } from "../void3d/gltf";
import { TextureData } from "../void3d/texture";

const SIZES: readonly string[] = ["SCALAR", "VEC2", "VEC3", "VEC4"];

// A glTF document written part by part: each call that adds an accessor answers its index.
export class GltfParts {
	bytes: Vec<uint8> = [];
	views: string[] = [];
	accessors: string[] = [];

	private view(length: int32): int32 {
		const from: int32 = (this.bytes.length as int32) - length;
		this.views.push(`{"buffer":0,"byteOffset":${from},"byteLength":${length}}`);
		while (this.bytes.length % 4 != 0) { this.bytes.push(0); }
		return (this.views.length as int32) - 1;
	}

	private accessor(length: int32, component: int32, count: int32, type: string): int32 {
		this.accessors.push(
			`{"bufferView":${this.view(length)},"componentType":${component},"count":${count},"type":"${type}"}`,
		);
		return (this.accessors.length as int32) - 1;
	}

	floats(values: Readonly<Span<float32>>, components: int32): int32 {
		for (const value of values) {
			const bits: uint32 = bitcastF32toU32(value);
			for (let shift = 0; shift < 32; shift += 8) { this.bytes.push(((bits >> (shift as uint32)) & 0xFF) as uint8); }
		}
		const count: int32 = (values.length as int32) / components;
		return this.accessor((values.length as int32) * 4, 5126, count, SIZES[components - 1]);
	}

	shorts(values: Readonly<Span<int32>>): int32 {
		for (const value of values) { this.bytes.push((value & 0xFF) as uint8); this.bytes.push((value >> 8) as uint8); }
		return this.accessor((values.length as int32) * 2, 5123, values.length as int32, "SCALAR");
	}

	flags(values: Readonly<Span<int32>>): int32 {
		for (const value of values) { this.bytes.push(value as uint8); }
		return this.accessor(values.length as int32, 5121, values.length as int32, "SCALAR");
	}

	// `count` textures of one picture, to go in the document.
	textures(count: int32): string {
		const picture = rgbaPng();
		for (const value of picture) { this.bytes.push(value); }
		const view: int32 = this.view(picture.length as int32);
		const named: string[] = [];
		for (let i = 0; i < count; i++) { named.push('{"source":0}'); }
		return `"images":[{"bufferView":${view},"mimeType":"image/png"}],"textures":[${named.join(",")}]`;
	}

	document(rest: string): string {
		return `{"asset":{"version":"2.0"},"accessors":[${this.accessors.join(",")}],` +
			`"bufferViews":[${this.views.join(",")}],"buffers":[{"byteLength":${this.bytes.length}}],${rest}}`;
	}
}

// Accessors 0 to 4: a unit quad's positions, normals to +Z, uvs, second uvs (half the first) and indices.
export function quadParts(): GltfParts {
	const parts = new GltfParts();
	parts.floats([0.0, 0.0, 0.0, 1.0, 0.0, 0.0, 1.0, 1.0, 0.0, 0.0, 1.0, 0.0], 3);
	parts.floats([0.0, 0.0, 1.0, 0.0, 0.0, 1.0, 0.0, 0.0, 1.0, 0.0, 0.0, 1.0], 3);
	parts.floats([0.0, 1.0, 1.0, 1.0, 1.0, 0.0, 0.0, 0.0], 2);
	parts.floats([0.0, 0.5, 0.5, 0.5, 0.5, 0.0, 0.0, 0.0], 2);
	parts.shorts([0, 1, 2, 0, 2, 3]);
	return parts;
}

export const QUAD_ATTRIBUTES = '"attributes":{"POSITION":0,"NORMAL":1,"TEXCOORD_0":2,"TEXCOORD_1":3},"indices":4';

export function materialsOnly(
	materials: Readonly<Span<GltfMaterial>>, withTexture: boolean = false,
): GltfData {
	let list: Vec<GltfMaterial> = [];
	for (const material of materials) { list.push(material); }
	let textures: Vec<TextureData> = [];
	if (withTexture) {
		textures.push({
			pixels: [0xFFFFFFFF], width: 1, height: 1, filter: FilterMode.Linear, wrap: Wrap.Clamp,
		});
	}
	return {
		meshes: [], meshMaterials: [], materials: list, textures: textures, nodes: [],
		sceneRoots: [],
	};
}
