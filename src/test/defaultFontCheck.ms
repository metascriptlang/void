import { addFont, fontFace } from "../void2d/font";
import { fontBytesFind } from "../void2d/fontBytes";
import { DEFAULT_FONT } from "../void2d/textStyle";

test "the default font loads through the loader, not from a file of the working directory" {
	assert fontFace(DEFAULT_FONT) >= 0;
	assert fontBytesFind("void:default-font") >= 0;
}

test "a font file an app keeps at assets/font.ttf is not taken for the default font" {
	const own = addFont("assets/font.ttf");
	assert own.ok;
	assert fontBytesFind("assets/font.ttf") < 0;
	if (own.ok) { assert fontFace(own.value) != fontFace(DEFAULT_FONT); }
}
