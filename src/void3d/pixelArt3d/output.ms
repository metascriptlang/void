import { Vec4f, location } from "../../shader/std";

export struct PixelArtOutput {
	@location(0) color: Vec4f;
	@location(1) normal: Vec4f;
	@location(2) coverage: Vec4f;
}
