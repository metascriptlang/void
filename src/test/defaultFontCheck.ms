import { addFont, fontFace } from "../void2d/font";
import { fontBytesFind, fontBytesHeld } from "../void2d/fontBytes";
import { glyphFaceBytes } from "../void2d/glyph";
import { fileCache } from "../loader/file";
import { DEFAULT_FONT } from "../void2d/textStyle";

test "the default font loads through the loader, not from a file of the working directory" {
	assert fontFace(DEFAULT_FONT) >= 0;
	assert fontBytesFind("void:default-font") >= 0;
}

test "the default font's bytes are kept once" {
	const face = glyphFaceBytes(fontFace(DEFAULT_FONT));
	assert face != null && face.data === fontBytesHeld("void:default-font");
	assert fileCache().entries.size == 0;
}

test "a font file an app keeps at assets/font.ttf is not taken for the default font" {
	const own = addFont("assets/font.ttf");
	assert own.ok;
	assert fontBytesFind("assets/font.ttf") < 0;
	if (own.ok) { assert fontFace(own.value) != fontFace(DEFAULT_FONT); }
}
