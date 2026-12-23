import { asString } from "std/serialize/json/accessors";
import { JsonKind, JsonValue } from "std/serialize/json/types";
import { GltfError, INVALID_INT, fieldOf, hasField, intField } from "../gltfJson";
import { decodeImage, imageFormatOf, ImageError, ImageFormat, Pixels } from "../../assets/image";
import { GltfAccessorBuffer, GltfAccessorView } from "../gltfAccessor";
import { GltfFile, GltfImages, GltfInputs, GltfImageSource, fileBytes } from "./inputs";
import { base64Bytes } from "./buffers";

export struct ImageView {
	buffer: int32;
	offset: int32;
	length: int32;
	format: ImageFormat;
	inlineBytes: Vec<uint8>;
	uri: string;
}

// What an image became the first time a texture named it; textures sharing an image share this.
export struct ImageRead {
	left: GltfImageSource | null;
	pixels: Pixels;
}

function formatForMime(mime: string): Result<ImageFormat, GltfError> {
	return match (mime) {
		"image/png" => Result.ok(ImageFormat.Png),
		"image/jpeg" => Result.ok(ImageFormat.Jpeg),
		"image/webp" => Result.ok(ImageFormat.Webp),
		"image/ktx2" => Result.ok(ImageFormat.Ktx2),
		_ => Result.err(GltfError.BadImage),
	};
}

// Refuses `image` when it names another format than its bytes have.
function checkDeclared(image: JsonValue, format: ImageFormat): Result<void, GltfError> {
	if (!hasField(image, "mimeType")) { return Result.ok(null); }
	const declared: ImageFormat = try formatForMime(fieldOf(image, "mimeType").asString());
	if (declared != format) { return Result.err(GltfError.BadImage); }
	return Result.ok(null);
}

function loadInlineImage(uri: string, image: JsonValue): Result<ImageView, GltfError> {
	const comma: int32 = uri.indexOf(",") as int32;
	if (comma < 5) { return Result.err(GltfError.BadImage); }
	const header: string = uri.substring(5, comma);
	if (!header.endsWith(";base64")) { return Result.err(GltfError.Unsupported); }
	const format: ImageFormat = try formatForMime(header.substring(0, header.length - 7));
	const _declared = try checkDeclared(image, format);
	let inlineBytes: Vec<uint8> = try base64Bytes(uri.substring(comma + 1), GltfError.BadImage);
	const count: int32 = inlineBytes.length as int32;
	return Result.ok({
		buffer: -1, offset: 0, length: count, format: format, inlineBytes: move inlineBytes,
		uri: uri,
	});
}

function fileImage(
	files: Readonly<Span<GltfFile>>, uri: string, image: JsonValue,
): Result<ImageView, GltfError> {
	let bytes: Vec<uint8> = try fileBytes(files, uri);
	const sniffed: Result<ImageFormat, ImageError> = imageFormatOf(bytes);
	if (!sniffed.ok) { return Result.err(GltfError.BadImage); }
	const format: ImageFormat = sniffed.value;
	const _declared = try checkDeclared(image, format);
	const count: int32 = bytes.length as int32;
	return Result.ok({
		buffer: -1, offset: 0, length: count, format: format, inlineBytes: move bytes, uri: uri,
	});
}

export function loadImageView(
	image: JsonValue,
	accessorViews: Readonly<Span<GltfAccessorView>>,
	inputs: Readonly<GltfInputs>,
): Result<ImageView, GltfError> {
	const files = inputs.files;
	if (image === null || image.kind != JsonKind.Object) {
		return Result.err(GltfError.Unsupported);
	}
	if (hasField(image, "uri")) {
		if (hasField(image, "bufferView")) { return Result.err(GltfError.Unsupported); }
		const uri: JsonValue = fieldOf(image, "uri");
		if (uri === null || uri.kind != JsonKind.String) { return Result.err(GltfError.BadImage); }
		if (uri.strVal.startsWith("data:")) { return loadInlineImage(uri.strVal, image); }
		if (inputs.images != GltfImages.Decoded) {
			return Result.ok({
				buffer: -1, offset: 0, length: 0, format: ImageFormat.Png, inlineBytes: [],
				uri: uri.strVal,
			});
		}
		if (files === null) { return Result.err(GltfError.ImageByUri); }
		return fileImage(files, uri.strVal, image);
	}
	const viewIndex: int32 = intField(image, "bufferView", INVALID_INT);
	if (viewIndex < 0 || viewIndex >= (accessorViews.length as int32)) {
		return Result.err(GltfError.BadReference);
	}
	const format: ImageFormat = try formatForMime(fieldOf(image, "mimeType").asString());
	const view: GltfAccessorView = accessorViews[viewIndex];
	if (view.byteStride !== null) { return Result.err(GltfError.Unsupported); }
	if (view.byteLength <= 0) { return Result.err(GltfError.OutOfRange); }
	const out: ImageView = {
		buffer: view.buffer, offset: view.byteOffset, length: view.byteLength,
		format: format, inlineBytes: [], uri: "",
	};
	return Result.ok(out);
}

// The images a caller opens lie in a file of their own, in the .glb's binary chunk, or in a data:
// URI.
function leaves(images: GltfImages, image: GltfImageSource, fromGlb: boolean): boolean {
	if (images == GltfImages.Decoded) { return false; }
	if (image.uri.startsWith("data:")) { return images == GltfImages.Left; }
	return image.uri != "" || (fromGlb && image.buffer == 0);
}

export function readImage(
	image: JsonValue,
	index: int32,
	named: ImageView,
	buffers: Readonly<Span<GltfAccessorBuffer>>,
	images: GltfImages,
	fromGlb: boolean,
): Result<ImageRead, GltfError> {
	const source: GltfImageSource = {
		index: index, uri: named.uri, buffer: named.buffer, offset: named.offset,
		length: named.length,
		mime: hasField(image, "mimeType") ? fieldOf(image, "mimeType").asString() : "",
	};
	if (leaves(images, source, fromGlb)) {
		return Result.ok({ left: source, pixels: { pixels: [], width: 0, height: 0 } });
	}
	return Result.ok({ left: null, pixels: try decodeView(named, buffers) });
}

function decodeView(
	view: ImageView,
	buffers: Readonly<Span<GltfAccessorBuffer>>,
): Result<Pixels, GltfError> {
	const bytes: Readonly<Span<uint8>> = view.inlineBytes.length > 0
		? view.inlineBytes
		: buffers[view.buffer].bytes[view.offset..view.offset + view.length];
	const format: Result<ImageFormat, ImageError> = imageFormatOf(bytes);
	if (!format.ok || format.value != view.format) { return Result.err(GltfError.BadImage); }
	if (format.value == ImageFormat.Ktx2) { return Result.err(GltfError.Unsupported); }
	const decoded: Result<Pixels, ImageError> = decodeImage(bytes);
	if (!decoded.ok) { return Result.err(GltfError.BadImage); }
	return Result.ok(decoded.value);
}
