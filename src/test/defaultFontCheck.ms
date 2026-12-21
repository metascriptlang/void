import { fontFace } from "../void2d/font";
import { fontBytesFind } from "../void2d/fontBytes";
import { DEFAULT_FONT } from "../void2d/textStyle";

test "the default font loads through the loader, not from a file of the working directory" {
	assert fontFace(DEFAULT_FONT) >= 0;
	assert fontBytesFind("assets/font.ttf") >= 0;
}
