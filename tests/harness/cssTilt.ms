function mul4(a: float64[], b: float64[]): float64[] {
	const out: float64[] = [];
	for (let col: int32 = 0; col < 4; col++) {
		for (let row: int32 = 0; row < 4; row++) {
			let sum: float64 = 0.0;
			for (let k: int32 = 0; k < 4; k++) { sum += a[k * 4 + row] * b[col * 4 + k]; }
			out.push(sum);
		}
	}
	return out;
}

function translate(x: float64, y: float64): float64[] {
	return [1.0, 0.0, 0.0, 0.0, 0.0, 1.0, 0.0, 0.0, 0.0, 0.0, 1.0, 0.0, x, y, 0.0, 1.0];
}

export function cssTilt(
	width: float64, height: float64, depth: float64, angle: float64,
): float64[] {
	const perspective: float64[] = [
		1.0, 0.0, 0.0, 0.0, 0.0, 1.0, 0.0, 0.0, 0.0, 0.0, 1.0, -1.0 / depth, 0.0, 0.0, 0.0, 1.0,
	];
	const c: float64 = Math.cos(angle);
	const s: float64 = Math.sin(angle);
	const rotateY: float64[] = [
		c, 0.0, -s, 0.0, 0.0, 1.0, 0.0, 0.0, s, 0.0, c, 0.0, 0.0, 0.0, 0.0, 1.0,
	];
	return mul4(
		mul4(translate(width / 2.0, height / 2.0), mul4(perspective, rotateY)),
		translate(-width / 2.0, -height / 2.0),
	);
}
