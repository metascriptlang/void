import { PixelArtSettings, setLook, setPalette, setSettings } from "../../void3d/pixelArtRenderer";
import { CAMPFIRE_LOOK, renderer } from "./stage";

// A night palette for the palette-LUT check (0xRRGGBB): ground and grass blues, cool stone
// greys, the warm tones of firelit stone and grass, wood browns and the flame ramp.
const CAMPFIRE_PALETTE: Vec<uint32> = [
	0x07080F, 0x0E1224, 0x18203D, 0x243259, 0x33477F, 0x4A64A8, 0x6F8AD6,
	0x4F4A66, 0x6E6784, 0x8E86A6,
	0x5E3F4F, 0x8A5A64, 0xB5766E, 0xD99A7E, 0xF2C29A,
	0x2E1A17, 0x4F2E24,
	0xC8502A, 0xF08A36, 0xFFC857, 0xFFF1B0,
];

const WINTER_PALETTE: Vec<uint32> = [
	0x0B0E1A, 0x151C33, 0x22304F, 0x34486E, 0x4C6690, 0x6D88B0, 0x97AFCF, 0xC4D4EA,
	0xEEF4FC, 0x3A3F4F, 0x5C6272, 0x868C9C, 0x6E4A4A, 0xB0705A, 0xE0A070, 0xFFE0A8,
];

const LOOK_WINTER_AT: int32 = 5;
const LOOK_GREY_AT: int32 = 10;
const LOOK_RESTORED_AT: int32 = 15;

let settingsWanted: PixelArtSettings = PixelArtSettings.full();
let paletteWanted: boolean = false;
let lookScheduleWanted: boolean = false;

// For the checks in out/tmp: the renderer settings and whether CAMPFIRE_PALETTE is on. Call
// before voidRun.
export function configureCampfire(settings: PixelArtSettings, palette: boolean): void {
	settingsWanted = settings;
	paletteWanted = palette;
}

// Swaps to WINTER_PALETTE at frame 5, greys the look at frame 10 and puts both back at frame 15.
// Needs the palette on.
export function configureCampfireLookSchedule(on: boolean): void {
	lookScheduleWanted = on;
}

function fillPalette(colors: Readonly<Span<uint32>>, name: string): boolean {
	const filled = setPalette(renderer, colors);
	if (!filled.ok) { console.log(`campfire: the ${name} palette was refused`); }
	return filled.ok;
}

export function applySettings(): void {
	setSettings(renderer, settingsWanted);
	if (paletteWanted && fillPalette(CAMPFIRE_PALETTE, "night")) {
		setSettings(renderer, { ...settingsWanted, palette: true });
	}
}

export function applyLookSchedule(frame: int32): void {
	if (!lookScheduleWanted) { return; }
	if (frame == LOOK_WINTER_AT) {
		const _swapped = fillPalette(WINTER_PALETTE, "winter");
	}
	if (frame == LOOK_GREY_AT) {
		setLook(renderer, { ...CAMPFIRE_LOOK, saturation: -1.0 });
	}
	if (frame == LOOK_RESTORED_AT) {
		const _restored = fillPalette(CAMPFIRE_PALETTE, "night");
		setLook(renderer, CAMPFIRE_LOOK);
	}
}
