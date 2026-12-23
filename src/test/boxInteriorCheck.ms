import { boxInterior, stripsAround } from "../void2d/boxInterior";
import { roundedRectDistance } from "../void2d/sdf";
import { Bounds2D } from "../void2d/types";

type Sides = [float32, float32, float32, float32];

function sides(all: float32): Sides { return [all, all, all, all]; }

const CARD: Bounds2D = { xMin: 10.0, yMin: 20.0, xMax: 410.0, yMax: 320.0 };

function inside(b: Bounds2D, x: float32, y: float32): boolean {
	return x > b.xMin && x < b.xMax && y > b.yMin && y < b.yMax;
}

test "a bordered box leaves out what its border and one pixel of ramp do not reach" {
	const plain = boxInterior(CARD, sides(0.0), sides(1.0));
	assert plain != null;
	assert plain.xMin == 12.0 && plain.yMin == 22.0 && plain.xMax == 408.0 && plain.yMax == 318.0;
	const uneven = boxInterior(CARD, sides(0.0), [1.0, 2.0, 3.0, 4.0]);
	assert uneven != null;
	assert uneven.xMin == 12.0 && uneven.yMin == 23.0 && uneven.xMax == 406.0 && uneven.yMax == 315.0;
}

test "a box is left whole when too little of it is empty" {
	assert boxInterior({ xMin: 0.0, yMin: 0.0, xMax: 128.0, yMax: 128.0 }, sides(0.0), sides(1.0)) == null;
	assert boxInterior({ xMin: 0.0, yMin: 0.0, xMax: 132.0, yMax: 132.0 }, sides(0.0), sides(1.0)) != null;
	assert boxInterior({ xMin: 0.0, yMin: 0.0, xMax: 900.0, yMax: 40.0 }, sides(20.0), sides(1.0)) != null;
	assert boxInterior({ xMin: 0.0, yMin: 0.0, xMax: 900.0, yMax: 40.0 }, sides(999.0), sides(1.0)) == null;
	assert boxInterior({ xMin: 5.0, yMin: 5.0, xMax: 5.0, yMax: 5.0 }, sides(0.0), sides(0.0)) == null;
}

test "no corner of the interior is within the border or a pixel of it, whatever the radius" {
	for (const radius of [0.0, 6.0, 24.0, 90.0, 150.0]) {
		for (const width of [1.0, 5.0]) {
			const b = boxInterior(CARD, sides(radius as float32), sides(width as float32));
			assert b != null;
			for (const x of [b.xMin, b.xMax]) {
				for (const y of [b.yMin, b.yMax]) {
					const edge: float32 = roundedRectDistance(x - 210.0, y - 170.0, 200.0, 150.0, radius as float32);
					assert edge <= -(width as float32) - 1.0 + 1.0e-3;
				}
			}
		}
	}
}

test "every pixel of a box is in its interior or in one strip" {
	const b = boxInterior(CARD, sides(24.0), [1.0, 2.0, 3.0, 4.0]);
	assert b != null;
	const strips = stripsAround(CARD, b);
	for (let y: float32 = 18.5; y < 322.0; y += 1.0) {
		for (let x: float32 = 8.5; x < 412.0; x += 1.0) {
			let parts: int32 = inside(b, x, y) ? 1 : 0;
			for (const strip of strips) {
				if (inside(strip, x, y)) { parts = parts + 1; }
			}
			assert parts == 1;
		}
	}
}
