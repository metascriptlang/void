import { JsonKind, JsonValue } from "std/serialize/json/types";
import { GltfError, fieldOf } from "../gltfJson";

export struct GltfDiagnostic {
	code: GltfError;
	source: string;
	location: string;
	name: string;
	cause: string;
}

export function describe(this error: Readonly<GltfDiagnostic>): string {
	const named: string = error.name == "" ? "" : ` (${error.name})`;
	return `${error.source}: ${error.code.toString()} at ${error.location}${named}: ${error.cause}`;
}

function gltfCause(code: GltfError): string {
	return match (code) {
		GltfError.BadJson => "JSON could not be parsed",
		GltfError.NotGltf => "glTF 2.0 asset or selected scene is missing or invalid",
		GltfError.Unsupported => "feature, accessor component, shape, or layout is unsupported",
		GltfError.OutOfRange => "buffer range or accessor count exceeds available bytes",
		GltfError.CountMismatch => "attribute counts differ or vertex/index count is incomplete",
		GltfError.MeshTooLarge => "mesh exceeds vertex storage or index draw capacity",
		GltfError.BadIndex => "index >= vertex count or equals component maximum restart value",
		GltfError.BadNode => "node transform is invalid or not representable",
		GltfError.NotGlb => "GLB header or aligned JSON/BIN chunk layout is invalid",
		GltfError.BadReference => "node, mesh, material, texture, or graph reference is invalid",
		GltfError.ImageByUri => "an image named by an external URI needs its GltfFile; " +
			"pass one, or embed the image",
		GltfError.BufferByUri => "a buffer named by an external URI needs its GltfFile; " +
			"pass one, embed it, or pass the first buffer's bytes to the loader",
		GltfError.FileNotFound => "no GltfFile has this URI's name",
		GltfError.BadImage => "embedded PNG, JPEG or WebP bytes or image dimensions are invalid",
		GltfError.UnsupportedSampler => "sampler filter or wrap is unsupported or incompatible",
		GltfError.UnsupportedMaterial => "material property or texture combination is unsupported",
		GltfError.MissingTexCoord =>
			"textured material requires a valid attribute for each TEXCOORD_n it samples",
	};
}

export function gltfFailure(
	code: GltfError, source: string, location: string, name: string = "", cause: string = "",
): GltfDiagnostic {
	return {
		code: code, source: source, location: location, name: name,
		cause: cause == "" ? gltfCause(code) : cause,
	};
}

// What of a document is being read: where it stands in which file, and the name the file gives it.
export struct GltfPlace {
	source: string;
	location: string;
	name: string;
}

export function failure(
	this place: GltfPlace, code: GltfError, within: string = "", cause: string = "",
): GltfDiagnostic {
	return gltfFailure(code, place.source, place.location + within, place.name, cause);
}

export function sourceName(value: JsonValue): string {
	const name = fieldOf(value, "name");
	return name.kind == JsonKind.String ? name.strVal : "";
}
