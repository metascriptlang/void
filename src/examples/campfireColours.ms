import { Rgba } from "../void3d/meshData";

export struct Texel {
	red: int32;
	green: int32;
	blue: int32;
}

export const GROUND: Rgba = { red: 0.15, green: 0.17, blue: 0.3, alpha: 1.0 };
export const FLAME_CORE: Texel = { red: 255, green: 236, blue: 140 };
export const FLAME_BODY: Texel = { red: 255, green: 150, blue: 50 };
export const FLAME_EDGE: Texel = { red: 214, green: 70, blue: 38 };
