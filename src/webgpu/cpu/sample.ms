// What a shader reads of a texture: one texel, or the texels around a place weighed as a GPU's sampler
// weighs them (D3D11.3 functional specification, 7.18).
import { GPUCpuStage } from "../types.ms";
import { cubeDirection, cubePlace } from "./cube";
import { compares } from "./depth";
import { Texels, readTexel, wordAt } from "./format";
import { Filter, Image, Wrapping, filters, heightAt, images, widthAt } from "./image";
import { askPlace, askedAt } from "./quad";
import { textures } from "./texture";

function wrapped(at: int32, size: int32, mode: Wrapping): int32 {
	if (at >= 0 && at < size) {
		return at;
	}
	if (mode == Wrapping.Clamp) {
		return at < 0 ? 0 : size - 1;
	}
	const period = mode == Wrapping.Repeat ? size : size * 2;
	const within = ((at % period) + period) % period;
	return within < size ? within : period - 1 - within;
}

// A coordinate no texture reaches is held where an int32 still counts it.
function texelOf(at: float32): int32 {
	return Math.floor(Math.min(Math.max(at, -1.0e6), 1.0e6)) as int32;
}

// A GPU weighs a texel by a fraction of 8 bits (D3D11.3 functional specification, 7.18.8).
function subtexel(fraction: float32): float32 {
	return (Math.floor(fraction * 256.0 + 0.5) / 256.0) as float32;
}

const one: float32[] = [0.0, 0.0, 0.0, 0.0];

function depthAt(image: Image, level: int32, texel: int32): float32 {
	return textures[image.slot].depths[image.level + level][texel];
}

// Which texel of the level, over all its layers, x and y of a layer of the view are.
function texelIndex(image: Image, level: int32, layer: int32, x: int32, y: int32): int32 {
	return ((image.layer + layer) * heightAt(image, level) + y) * widthAt(image, level) + x;
}

function addTexel(
	stage: GPUCpuStage,
	image: Image,
	level: int32,
	texel: int32,
	share: float32,
): void {
	if (image.depth) {
		stage.texel[0] += depthAt(image, level, texel) * share;
		stage.texel[3] += share;
		return;
	}
	const at = texel * image.layout.bytes;
	const own = image.level + level;
	if (image.layout.texels == Texels.Unorm8 && image.layout.channels == 1) {
		const red = textures[image.slot].levels[own][at] as float32;
		stage.texel[0] += red * (share / 255.0);
		stage.texel[3] += share;
		return;
	}
	const blueFirst = image.layout.texels == Texels.Blue8;
	if (image.layout.channels == 4 && (blueFirst || image.layout.texels == Texels.Unorm8)) {
		const k: float32 = share / 255.0;
		const first = textures[image.slot].levels[own][at] as float32;
		const third = textures[image.slot].levels[own][at + 2] as float32;
		stage.texel[0] += (blueFirst ? third : first) * k;
		stage.texel[1] += (textures[image.slot].levels[own][at + 1] as float32) * k;
		stage.texel[2] += (blueFirst ? first : third) * k;
		stage.texel[3] += (textures[image.slot].levels[own][at + 3] as float32) * k;
		return;
	}
	readTexel(one, textures[image.slot].levels[own], at, image.layout);
	for (let c = 0; c < 4; c++) {
		stage.texel[c] += one[c] * share;
	}
}

function clearTexel(stage: GPUCpuStage): void {
	for (let c = 0; c < 4; c++) {
		stage.texel[c] = 0.0;
	}
}

// A texel outside the image reads as zeros, as WebGPU lets it.
export function load(
	stage: GPUCpuStage,
	texture: int32,
	x: int32,
	y: int32,
	layer: int32,
	level: int32,
): void {
	const image = images[texture];
	clearTexel(stage);
	for (let c = 0; c < 4; c++) {
		stage.words[c] = 0;
	}
	if (
		x < 0 ||
		y < 0 ||
		layer < 0 ||
		level < 0 ||
		level >= image.levels ||
		layer >= image.layers ||
		x >= widthAt(image, level) ||
		y >= heightAt(image, level)
	) {
		return;
	}
	if (image.layout.texels != Texels.Words32) {
		addTexel(stage, image, level, texelIndex(image, level, layer, x, y), 1.0);
		return;
	}
	const at = texelIndex(image, level, layer, x, y) * image.layout.bytes;
	for (let c = 0; c < image.layout.channels; c++) {
		stage.words[c] = wordAt(textures[image.slot].levels[image.level + level], at + c * 4);
	}
}

// The four texels of a texture of one byte a texel, which holds text: what addLevel's loop gives, without asking
// each texel its format.
function addReds(
	stage: GPUCpuStage,
	texels: Readonly<Span<uint8>>,
	above: int32,
	under: int32,
	left: int32,
	right: int32,
	across: float32,
	down: float32,
	share: float32,
): void {
	const a: float32 = (1.0 - across) * (1.0 - down) * share;
	const b: float32 = across * (1.0 - down) * share;
	const c: float32 = (1.0 - across) * down * share;
	const d: float32 = across * down * share;
	stage.texel[0] +=
		(texels[above + left] as float32) * (a / 255.0) +
		(texels[above + right] as float32) * (b / 255.0) +
		(texels[under + left] as float32) * (c / 255.0) +
		(texels[under + right] as float32) * (d / 255.0);
	stage.texel[3] += a + b + c + d;
}

// Adds the texels around u, v of one level and layer, or of a cube's face, times `share`.
function addLevel(
	stage: GPUCpuStage,
	image: Image,
	wrapU: Wrapping,
	wrapV: Wrapping,
	nearest: boolean,
	level: int32,
	layer: int32,
	u: float32,
	v: float32,
	share: float32,
): void {
	const width = widthAt(image, level);
	const height = heightAt(image, level);
	const x: float32 = u * (width as float32);
	const y: float32 = v * (height as float32);
	const first = (image.layer + layer) * height * width;
	if (nearest) {
		const row = wrapped(texelOf(y), height, wrapV);
		const texel = first + row * width + wrapped(texelOf(x), width, wrapU);
		addTexel(stage, image, level, texel, share);
		return;
	}
	const left = texelOf(x - 0.5);
	const top = texelOf(y - 0.5);
	const right = subtexel(x - 0.5 - (left as float32));
	const low = subtexel(y - 0.5 - (top as float32));
	if (!image.cube && image.layout.texels == Texels.Unorm8 && image.layout.channels == 1) {
		addReds(
			stage,
			textures[image.slot].levels[image.level + level],
			first + wrapped(top, height, wrapV) * width,
			first + wrapped(top + 1, height, wrapV) * width,
			wrapped(left, width, wrapU),
			wrapped(left + 1, width, wrapU),
			right,
			low,
			share,
		);
		return;
	}
	for (let corner = 0; corner < 4; corner++) {
		const dx = corner & 1;
		const dy = corner >> 1;
		const part: float32 = (dx == 1 ? right : 1.0 - right) * (dy == 1 ? low : 1.0 - low);
		if (part == 0.0) {
			continue;
		}
		if (image.cube) {
			addCubeTexel(stage, image, level, layer, left + dx, top + dy, part * share);
			continue;
		}
		const column = wrapped(left + dx, width, wrapU);
		const row = wrapped(top + dy, height, wrapV);
		addTexel(stage, image, level, first + row * width + column, part * share);
	}
}

// A texel past a face's edge is the nearest one of the face beside it (7.18.12).
function addCubeTexel(
	stage: GPUCpuStage,
	image: Image,
	level: int32,
	layer: int32,
	x: int32,
	y: int32,
	share: float32,
): void {
	const size = widthAt(image, level);
	if (x >= 0 && y >= 0 && x < size && y < size) {
		addTexel(stage, image, level, texelIndex(image, level, layer, x, y), share);
		return;
	}
	const side = size as float32;
	const u: float32 = ((x as float32) + 0.5) / side;
	const v: float32 = ((y as float32) + 0.5) / side;
	const beside = cubePlace(cubeDirection(layer % 6, u, v), -1);
	const column = wrapped(texelOf(beside.u * side), size, Wrapping.Clamp);
	const row = wrapped(texelOf(beside.v * side), size, Wrapping.Clamp);
	const own = (layer / 6) * 6 + beside.face;
	addTexel(stage, image, level, texelIndex(image, level, own, column, row), share);
}

// How far the place moves over the texture's first level, in texels, to the quad's next pixels.
struct Footprint {
	rightU: float32;
	rightV: float32;
	belowU: float32;
	belowV: float32;
}

const NO_FOOTPRINT: Footprint = { rightU: 0.0 };

function lengthOf(a: float32, b: float32): float32 {
	return Math.sqrt(a * a + b * b) as float32;
}

// The level of detail and, for an anisotropic sampler, how many reads along the longer side make up
// for the shorter one (EXT_texture_filter_anisotropic).
struct Detail {
	level: float32;
	reads: int32;
}

function detailOf(moved: Footprint, anisotropy: int32): Detail {
	const across = lengthOf(moved.rightU, moved.rightV);
	const down = lengthOf(moved.belowU, moved.belowV);
	const long = Math.max(across, down) as float32;
	const short = Math.min(across, down) as float32;
	if (!(long > 0.0)) {
		return { level: -1000.0, reads: 1 };
	}
	const wanted = short > 0.0 ? Math.ceil(long / short) : anisotropy as float64;
	const reads = Math.max(1.0, Math.min(wanted, anisotropy as float64)) as int32;
	return { level: Math.log2(long / (reads as float32)) as float32, reads };
}

function footprint(image: Image, layer: int32): Footprint {
	const width = image.width >> image.level;
	const height = image.height >> image.level;
	const places: float32[] = [];
	for (let pixel = 0; pixel < 3; pixel++) {
		if (image.cube) {
			const seen = cubePlace(
				{ x: askedAt(pixel, 0), y: askedAt(pixel, 1), z: askedAt(pixel, 2) },
				layer % 6,
			);
			places.push(seen.u);
			places.push(seen.v);
		} else {
			places.push(askedAt(pixel, 0));
			places.push(askedAt(pixel, 1));
		}
	}
	return {
		rightU: (places[2] - places[0]) * (Math.max(width, 1) as float32),
		rightV: (places[3] - places[1]) * (Math.max(height, 1) as float32),
		belowU: (places[4] - places[0]) * (Math.max(width, 1) as float32),
		belowV: (places[5] - places[1]) * (Math.max(height, 1) as float32),
	};
}

function addDetail(
	stage: GPUCpuStage,
	image: Image,
	filter: Filter,
	layer: int32,
	u: float32,
	v: float32,
	detail: float32,
	share: float32,
): void {
	const held = Math.min(Math.max(detail, filter.lodMin), filter.lodMax) as float32;
	const wrapU = image.cube ? Wrapping.Clamp : filter.wrapU;
	const wrapV = image.cube ? Wrapping.Clamp : filter.wrapV;
	const last = image.levels - 1;
	if (!(held > 0.0)) {
		addLevel(stage, image, wrapU, wrapV, filter.magNearest, 0, layer, u, v, share);
		return;
	}
	if (!filter.mipLinear) {
		const level = Math.min(Math.floor(held + 0.5), last as float64) as int32;
		addLevel(stage, image, wrapU, wrapV, filter.minNearest, level, layer, u, v, share);
		return;
	}
	const upper = Math.min(Math.floor(held), last as float64) as int32;
	const part = upper == last ? 0.0 as float32 : subtexel(held - (upper as float32));
	addLevel(
		stage,
		image,
		wrapU,
		wrapV,
		filter.minNearest,
		upper,
		layer,
		u,
		v,
		share * (1.0 - part),
	);
	if (part > 0.0) {
		addLevel(
			stage,
			image,
			wrapU,
			wrapV,
			filter.minNearest,
			upper + 1,
			layer,
			u,
			v,
			share * part,
		);
	}
}

// Where GPUCpuStage.place lies in the view: its layer or cube face, and u and v there.
struct Spot {
	layer: int32;
	u: float32;
	v: float32;
}

function spotOf(stage: GPUCpuStage, image: Image): Spot {
	if (image.cube) {
		const seen = cubePlace({ x: stage.place[0], y: stage.place[1], z: stage.place[2] }, -1);
		return { layer: seen.face, u: seen.u, v: seen.v };
	}
	const layer = image.layers > 1 ? Math.floor(stage.place[3] + 0.5) : 0.0;
	return {
		layer: Math.max(0.0, Math.min(layer, (image.layers - 1) as float64)) as int32,
		u: stage.place[0],
		v: stage.place[1],
	};
}

export function sampleLevel(
	stage: GPUCpuStage,
	texture: int32,
	sampler: int32,
	level: float32,
): void {
	const image = images[texture];
	const spot = spotOf(stage, image);
	clearTexel(stage);
	addDetail(stage, image, filters[sampler], spot.layer, spot.u, spot.v, level, 1.0);
}

export function sampleBias(
	stage: GPUCpuStage,
	texture: int32,
	sampler: int32,
	bias: float32,
): void {
	const image = images[texture];
	const filter = filters[sampler];
	const spot = spotOf(stage, image);
	const known = askPlace(stage.place[0], stage.place[1], stage.place[2]);
	const moved = known ? footprint(image, spot.layer) : NO_FOOTPRINT;
	const detail = detailOf(moved, filter.anisotropy);
	const level: float32 = detail.level + bias;
	clearTexel(stage);
	const reads = detail.reads as float32;
	const isAcross = lengthOf(moved.rightU, moved.rightV) >= lengthOf(moved.belowU, moved.belowV);
	const width = Math.max(image.width >> image.level, 1) as float32;
	const height = Math.max(image.height >> image.level, 1) as float32;
	const alongU: float32 = (isAcross ? moved.rightU : moved.belowU) / width;
	const alongV: float32 = (isAcross ? moved.rightV : moved.belowV) / height;
	for (let i = 0; i < detail.reads; i++) {
		const part: float32 = ((i as float32) + 0.5) / reads - 0.5;
		const u: float32 = spot.u + alongU * part;
		const v: float32 = spot.v + alongV * part;
		addDetail(stage, image, filter, spot.layer, u, v, level, 1.0 / reads);
	}
}

function sampleOf(
	stage: GPUCpuStage,
	image: Image,
	filter: Filter,
	texture: int32,
	sampler: int32,
	u: float32,
	v: float32,
): void {
	if (image.levels > 1 || filter.magNearest != filter.minNearest) {
		stage.place[0] = u;
		stage.place[1] = v;
		stage.place[2] = 0.0;
		stage.place[3] = 0.0;
		sampleBias(stage, texture, sampler, 0.0);
		return;
	}
	askPlace(u, v, 0.0);
	clearTexel(stage);
	addLevel(stage, image, filter.wrapU, filter.wrapV, filter.magNearest, 0, 0, u, v, 1.0);
}

export function sample(
	stage: GPUCpuStage,
	texture: int32,
	sampler: int32,
	u: float32,
	v: float32,
): void {
	sampleOf(stage, images[texture], filters[sampler], texture, sampler, u, v);
}

export function compare(
	stage: GPUCpuStage,
	texture: int32,
	sampler: int32,
	depth: float32,
): float32 {
	const image = images[texture];
	const filter = filters[sampler];
	const spot = spotOf(stage, image);
	const width = widthAt(image, 0);
	const height = heightAt(image, 0);
	const nearest = filter.magNearest;
	const offset: float32 = nearest ? 0.0 : 0.5;
	const x: float32 = spot.u * (width as float32) - offset;
	const y: float32 = spot.v * (height as float32) - offset;
	const left = texelOf(x);
	const top = texelOf(y);
	const right: float32 = nearest ? 0.0 : subtexel(x - (left as float32));
	const low: float32 = nearest ? 0.0 : subtexel(y - (top as float32));
	let passed: float32 = 0.0;
	for (let corner = 0; corner < 4; corner++) {
		const dx = corner & 1;
		const dy = corner >> 1;
		const part: float32 = (dx == 1 ? right : 1.0 - right) * (dy == 1 ? low : 1.0 - low);
		const column = wrapped(left + dx, width, filter.wrapU);
		const row = wrapped(top + dy, height, filter.wrapV);
		const held = depthAt(image, 0, texelIndex(image, 0, spot.layer, column, row));
		if (part > 0.0 && compares(filter.comparison, depth, held)) {
			passed += part;
		}
	}
	return passed;
}
