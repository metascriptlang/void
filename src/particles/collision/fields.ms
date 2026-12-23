import { Mat4, inverseAffine } from "../../math/math3d";
import {
	ConformToSdfModule, ConformToSphereModule, ForceField, ForceFieldShape, ParticleSystemAsset,
	ParticleVolume, VectorFieldModule,
} from "../asset";
import {
	FIELD_BALL, FIELD_BOX, FIELD_CYLINDER, FIELD_HEMISPHERE, FIELD_TABLE_FIELDS, FieldTable,
	ForceFieldRows, SdfRows, VectorFieldRows,
} from "../fieldBlock";
import { placed } from "../shape";
import { flag } from "../simTables";
import { AxisRows, axisRows } from "../spawnRun";
import { Vec3f, Vec4f, abs, max, vec3f, vec4f } from "../../shader/std";
import { ZERO_ROW, xyzw, inMask } from "./rows";

function fieldKind(shape: ForceFieldShape): float32 {
	return match (shape) {
		ForceFieldShape.Sphere => FIELD_BALL,
		ForceFieldShape.Hemisphere => FIELD_HEMISPHERE,
		ForceFieldShape.Cylinder => FIELD_CYLINDER,
		ForceFieldShape.Box => FIELD_BOX,
	};
}

function forceFieldRow(f: ForceField): ForceFieldRows {
	return {
		at: xyzw(f.position, fieldKind(f.shape)), push: xyzw(f.direction, f.gravity),
		range: vec4f(f.startRange, f.endRange, f.length * 0.5, f.endRange * f.gravityFocus),
		drag: vec4f(
			f.drag, flag(f.multiplyDragByParticleSize), flag(f.multiplyDragByParticleVelocity), 0.0,
		),
	};
}

// The fields whose layer the External Forces module's influenceMask holds, in the app's order.
export function forceFieldRows(
	fields: Readonly<Span<ForceField>>, mask: uint32,
): Vec<ForceFieldRows> {
	let rows: Vec<ForceFieldRows> = [];
	for (let k = 0; k < (fields.length as int32); k++) {
		if (inMask(mask, fields[k].layer)) { rows.push(forceFieldRow(fields[k])); }
	}
	return rows;
}

// The rows of the vector field, 0 when its module is off.
export function vectorFieldRows(m: VectorFieldModule, v: Borrow<ParticleVolume>): VectorFieldRows {
	if (!m.enabled) {
		return {
			intoFieldX: ZERO_ROW, intoFieldY: ZERO_ROW, intoFieldZ: ZERO_ROW,
			outOfFieldX: ZERO_ROW, outOfFieldY: ZERO_ROW, outOfFieldZ: ZERO_ROW, decode: ZERO_ROW,
		};
	}
	const box: Mat4 = placed(v.position, v.rotation, v.scale);
	const into: AxisRows = axisRows(box.inverseAffine());
	const out: AxisRows = axisRows(box);
	const drag: float32 = m.relative ? m.drag : -1.0;
	const scale: float32 = m.unsignedNormalized ? 2.0 : 1.0;
	return {
		intoFieldX: into.x, intoFieldY: into.y, intoFieldZ: into.z,
		outOfFieldX: vec4f(out.x.x, out.x.y, out.x.z, m.intensity),
		outOfFieldY: vec4f(out.y.x, out.y.y, out.y.z, drag),
		outOfFieldZ: vec4f(out.z.x, out.z.y, out.z.z, flag(m.conserveMagnitude)),
		decode: vec4f(scale, 1.0 - scale, flag(m.closed), 0.0),
	};
}

// The rows of the distance field, 0 when no module `reads` it (readsDistanceField).
export function sdfRows(reads: boolean, v: Borrow<ParticleVolume>): SdfRows {
	if (!reads) {
		return { toX: ZERO_ROW, toY: ZERO_ROW, toZ: ZERO_ROW, size: ZERO_ROW, center: ZERO_ROW };
	}
	const into: AxisRows = axisRows(placed(v.position, v.rotation, v.scale).inverseAffine());
	const side: Vec3f = abs(vec3f(v.scale.x, v.scale.y, v.scale.z));
	const longest: float32 = max(side.x, max(side.y, side.z));
	const texels: int32 = Math.max(v.texture.width, Math.max(v.texture.height, v.texture.depth));
	return {
		toX: into.x, toY: into.y, toZ: into.z,
		size: vec4f(side.x, side.y, side.z, longest / (texels as float32)),
		center: xyzw(v.position, longest),
	};
}

export function conformSphere(s: ConformToSphereModule): Vec4f {
	return xyzw(s.center, s.radius);
}

export function spherePull(s: ConformToSphereModule): Vec4f {
	return vec4f(s.attractionSpeed, s.attractionForce, s.stickDistance, s.stickForce);
}

export function sdfPull(s: ConformToSdfModule): Vec4f {
	return vec4f(s.attractionSpeed, s.attractionForce, s.stickDistance, s.stickForce);
}

// What pushes the update kernel's particles this step, or why the table does not hold it.
export function fieldTable(
	asset: Borrow<ParticleSystemAsset>, fields: Readonly<Span<ForceField>>,
	v: VectorFieldRows, s: SdfRows,
): Result<FieldTable, string> {
	let forces: Vec<ForceFieldRows> = [];
	if (asset.externalForces.enabled) {
		forces = forceFieldRows(fields, asset.externalForces.influenceMask);
	}
	const count: int32 = forces.length as int32;
	if (count > FIELD_TABLE_FIELDS) {
		return Result.err(
			`externalForces has ${count} force fields, past the GPU table's ${FIELD_TABLE_FIELDS}`,
		);
	}
	let table: FieldTable = {
		fieldCounts: vec4f(
			count as float32, flag(asset.vectorField.enabled), flag(asset.conformToSphere.enabled),
			flag(asset.conformToSdf.enabled),
		),
		intoFieldX: v.intoFieldX, intoFieldY: v.intoFieldY, intoFieldZ: v.intoFieldZ,
		outOfFieldX: v.outOfFieldX, outOfFieldY: v.outOfFieldY, outOfFieldZ: v.outOfFieldZ,
		fieldDecode: v.decode,
		sphere: conformSphere(asset.conformToSphere), spherePull: spherePull(asset.conformToSphere),
		sdfPull: sdfPull(asset.conformToSdf), sdfX: s.toX, sdfY: s.toY, sdfZ: s.toZ,
		sdfSize: s.size, sdfCenter: s.center,
		fieldRows: [],
	};
	for (let k = 0; k < count; k++) {
		table.fieldRows[k * 4] = forces[k].at;
		table.fieldRows[k * 4 + 1] = forces[k].push;
		table.fieldRows[k * 4 + 2] = forces[k].range;
		table.fieldRows[k * 4 + 3] = forces[k].drag;
	}
	return Result.ok(table);
}
