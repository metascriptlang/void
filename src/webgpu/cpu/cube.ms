// The faces of a cube texture, +x, -x, +y, -y, +z and -z, and where a direction meets them (D3D11.3
// functional specification, 7.18.12).
export struct Direction {
	x: float32;
	y: float32;
	z: float32;
}

export struct CubePlace {
	face: int32;
	u: float32;
	v: float32;
}

function faceOf(d: Direction): int32 {
	const x = Math.abs(d.x);
	const y = Math.abs(d.y);
	const z = Math.abs(d.z);
	if (z >= x && z >= y) {
		return d.z < 0.0 ? 5 : 4;
	}
	if (y >= x) {
		return d.y < 0.0 ? 3 : 2;
	}
	return d.x < 0.0 ? 1 : 0;
}

// Where `d` meets the plane of `face`, or of the face it points into when that is -1.
export function cubePlace(d: Direction, face: int32): CubePlace {
	const met = face < 0 ? faceOf(d) : face;
	const [across, down, along]: [float32, float32, float32] = match (met) {
		0 => [-d.z, -d.y, d.x],
		1 => [d.z, -d.y, -d.x],
		2 => [d.x, d.z, d.y],
		3 => [d.x, -d.z, -d.y],
		4 => [d.x, -d.y, d.z],
		_ => [-d.x, -d.y, -d.z],
	};
	const far: float32 = along > 0.0 ? along : 1.0e-20;
	return { face: met, u: (across / far + 1.0) * 0.5, v: (down / far + 1.0) * 0.5 };
}

export function cubeDirection(face: int32, u: float32, v: float32): Direction {
	const s: float32 = u * 2.0 - 1.0;
	const t: float32 = v * 2.0 - 1.0;
	return match (face) {
		0 => ({ x: 1.0, y: -t, z: -s }),
		1 => ({ x: -1.0, y: -t, z: s }),
		2 => ({ x: s, y: 1.0, z: t }),
		3 => ({ x: s, y: -1.0, z: -t }),
		4 => ({ x: s, y: -t, z: 1.0 }),
		_ => ({ x: -s, y: -t, z: -1.0 }),
	};
}
