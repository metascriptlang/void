import { ParticleSystemAsset, ParticleVolume, SdfCollision, ShapeType } from "../asset";
import { Contact, SDF_READS, SweepPath, sdfContact, sdfRead, sdfSweep } from "../collisionBlock";
import { SdfRows, sdfPoint, sdfTap } from "../fieldBlock";
import { Texture3d, Vec3f, Vec4f, floor, pack2x16float, vec2f, vec4f } from "../../shader/std";

export function readsDistanceField(asset: ParticleSystemAsset): boolean {
	return asset.conformToSdf.enabled
		|| (asset.collision.enabled && asset.collision.sdf != SdfCollision.None)
		|| (asset.shape.enabled && asset.shape.shapeType == ShapeType.DistanceField);
}

function holds(v: ParticleVolume): boolean {
	const texels: int32 = v.texture.width * v.texture.height * v.texture.depth * 4;
	return v.texture.width > 0 && v.texture.height > 0 && texels > 0
		&& (v.texture.texels.length as int32) == texels
		&& v.scale.x != 0.0 && v.scale.y != 0.0 && v.scale.z != 0.0;
}

// Whether the app placed the volumes the asset's modules read.
export function volumesPlaced(
	asset: ParticleSystemAsset, vectorField: ParticleVolume, distanceField: ParticleVolume,
): boolean {
	return (!asset.vectorField.enabled || holds(vectorField))
		&& (!readsDistanceField(asset) || holds(distanceField));
}

struct Bracket {
	low: int32;
	high: int32;
	share: float32;
}

function bracket(u: float32, size: int32, repeats: boolean): Bracket {
	const at: float32 = u * (size as float32) - 0.5;
	const whole: float32 = floor(at);
	const low: int32 = whole as int32;
	const last: int32 = size - 1;
	if (repeats) {
		const first: int32 = ((low % size) + size) % size;
		return { low: first, high: (first + 1) % size, share: at - whole };
	}
	return {
		low: low < 0 ? 0 : (low > last ? last : low),
		high: low + 1 < 0 ? 0 : (low + 1 > last ? last : low + 1),
		share: at - whole,
	};
}

// The texel a linear sampler gives at `at`, its edge held or repeated. The shader library's own
// sampling of a Texture3d copies both slices it reads, a whole image a particle.
export function sampleVolume(t: Texture3d, at: Vec3f, repeats: boolean): Vec4f {
	const x: Bracket = bracket(at.x, t.width, repeats);
	const y: Bracket = bracket(at.y, t.height, repeats);
	const z: Bracket = bracket(at.z, t.depth, repeats);
	let sum: Vec4f = vec4f(0.0, 0.0, 0.0, 0.0);
	for (let corner = 0; corner < 8; corner++) {
		const right: boolean = corner % 2 == 1;
		const down: boolean = (corner / 2) % 2 == 1;
		const deep: boolean = corner / 4 == 1;
		const weight: float32 = (right ? x.share : 1.0 - x.share) * (down ? y.share : 1.0 - y.share)
			* (deep ? z.share : 1.0 - z.share);
		const row: int32 = (deep ? z.high : z.low) * t.height + (down ? y.high : y.low);
		const first: int32 = (row * t.width + (right ? x.high : x.low)) * 4;
		sum = vec4f(
			sum.x + t.texels[first] * weight, sum.y + t.texels[first + 1] * weight,
			sum.z + t.texels[first + 2] * weight, sum.w + t.texels[first + 3] * weight,
		);
	}
	return sum;
}

// sdfRead over the CPU's texels until nothing is left to read.
export function sweepSdf(path: SweepPath, t: Texture3d, f: SdfRows, side: float32): Contact {
	let q = sdfSweep(path);
	for (let k = 0; k < SDF_READS && q.read < 6; k++) {
		q = sdfRead(q, sampleVolume(t, sdfPoint(q.at, f).xyz, false).x, f, side, path);
	}
	return sdfContact(q, path);
}

// The four texels conformToSdf reads.
export function sdfTexels(p: Vec3f, t: Texture3d, f: SdfRows): Vec4f {
	const at: Vec4f = sdfPoint(p, f);
	return vec4f(
		sampleVolume(t, sdfTap(at, 0), false).x, sampleVolume(t, sdfTap(at, 1), false).x,
		sampleVolume(t, sdfTap(at, 2), false).x, sampleVolume(t, sdfTap(at, 3), false).x,
	);
}

// The texels as an Rgba16f image holds them, two words each: WebGPU filters no 32-bit float texture
// without a feature.
export function volumeWords(t: Borrow<Texture3d>): Vec<uint32> {
	let words: Vec<uint32> = [];
	for (let k = 0; k * 2 < (t.texels.length as int32); k++) {
		words.push(pack2x16float(vec2f(t.texels[k * 2], t.texels[k * 2 + 1])));
	}
	return words;
}
