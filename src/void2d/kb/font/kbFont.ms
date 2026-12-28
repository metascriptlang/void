export class KbFont {
	blob: uint8[] = [];
	hasBlob: boolean = false;
	cmap: int64 = 0;
	cmap14: int64 = 0;
	error: int32 = 0;
}

export function kbFontIsValid(font: KbFont): boolean {
	return font.hasBlob && font.error == 0;
}
