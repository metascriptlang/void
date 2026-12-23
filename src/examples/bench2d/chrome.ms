// The masked scenes: an editor window's sidebar, tabs, scrolled code and status bar, and a list of
// clipped rows.

import { IconId, registerIcon } from "../../void2d/icon";
import { NodeRef, Scene2D } from "../../void2d/node";
import { add } from "../../void2d/scene";
import { Color, rgba } from "../../void2d/types";
import { CODE_LINE } from "./codeBlock";

const CHECK_ICON: string = `<svg xmlns="http://www.w3.org/2000/svg" width="24" height="24" ` +
	`viewBox="0 0 24 24" fill="none" stroke="#000" stroke-width="2" stroke-linecap="round" ` +
	`stroke-linejoin="round"><circle cx="12" cy="12" r="9"/><path d="M8 12.5 L11 15.5 L16 9"/>` +
	`</svg>`;
const TRIANGLE_ICON: string = `<svg xmlns="http://www.w3.org/2000/svg" width="24" height="24" ` +
	`viewBox="0 0 24 24"><path d="M12 3 L21 20 L3 20 Z" fill="#000"/></svg>`;
const CHROME_FILES: int32 = 4;
const CHROME_TABS: int32 = 2;
const CHROME_CODE_LINES: int32 = 30;
const CHROME_BADGE_TURN: float32 = 0.2;
const MASK_ROWS: int32 = 30;

function chromeIcon(source: string): IconId {
	const r = registerIcon(source);
	if (!r.ok) {
		console.log(`bench2d: the chrome icon was refused, ${r.error.what}`);
		unreachable;
	}
	return r.value;
}

function chromeEntry(s: Scene2D, id: IconId, name: string): NodeRef {
	const entry = s.group();
	entry.addChild(s.icon(id, 16.0, 16.0, rgba(0.62, 0.70, 0.82, 1.0)).at(0.0, 1.0));
	entry.addChild(s.label(name, 13.0, rgba(0.86, 0.90, 0.98, 1.0)).at(22.0, 0.0));
	return entry;
}

export function editorChromeLabels(s: Scene2D): int32 {
	const file: IconId = chromeIcon(TRIANGLE_ICON);
	const check: IconId = chromeIcon(CHECK_ICON);
	const text: Color = rgba(0.86, 0.90, 0.98, 1.0);
	s.add(s.rect(1280.0, 720.0, rgba(0.10, 0.11, 0.13, 1.0)));
	s.add(s.rect(1280.0, 28.0, rgba(0.14, 0.15, 0.18, 1.0)));
	s.add(s.label("void2d - editorChrome.ms", 13.0, text).at(12.0, 7.0));

	const sidebar = s.add(s.mask(240.0, 664.0).at(0.0, 28.0));
	sidebar.addChild(s.rect(240.0, 664.0, rgba(0.12, 0.13, 0.16, 1.0)));
	for (let k: int32 = 0; k < CHROME_FILES; k++) {
		const name: string = `module${k}.ms`;
		sidebar.addChild(chromeEntry(s, file, name).at(12.0, 12.0 + (k as float32) * 24.0));
	}
	sidebar.scrollTo(0.0, 6.0);

	const panel = s.add(s.mask(1040.0, 664.0).at(240.0, 28.0));
	panel.addChild(s.rect(1040.0, 32.0, rgba(0.13, 0.14, 0.17, 1.0)));
	for (let k: int32 = 0; k < CHROME_TABS; k++) {
		const tab = panel.addChild(s.mask(150.0, 28.0).at(8.0 + (k as float32) * 156.0, 4.0));
		tab.setMaskRadii({ topLeft: 6.0, topRight: 6.0, bottomRight: 0.0, bottomLeft: 0.0 });
		tab.addChild(s.rect(150.0, 28.0, rgba(0.18, 0.20, 0.24, 1.0)));
		tab.addChild(chromeEntry(s, file, `tab${k}.ms`).at(10.0, 7.0));
	}
	const code = panel.addChild(s.mask(1040.0, 600.0).at(0.0, 32.0));
	let source: string = "";
	for (let line: int32 = 0; line < CHROME_CODE_LINES; line++) {
		source += CODE_LINE + (line + 1 < CHROME_CODE_LINES ? "\n" : "");
	}
	code.addChild(s.label(source, 13.0, text).at(8.0, 0.0));
	code.scrollTo(0.0, 20.0);
	const badge = panel.addChild(s.mask(84.0, 20.0).at(940.0, 6.0));
	badge.setPivot(42.0, 10.0);
	badge.setRotation(CHROME_BADGE_TURN);
	badge.addChild(s.rect(84.0, 20.0, rgba(0.75, 0.45, 0.20, 1.0)));
	badge.addChild(s.label("modified", 12.0, text).at(10.0, 3.0));

	s.add(s.rect(1280.0, 28.0, rgba(0.14, 0.15, 0.18, 1.0)).at(0.0, 692.0));
	s.add(chromeEntry(s, check, "0 problems").at(12.0, 698.0));
	s.add(chromeEntry(s, file, "Ln 101, Col 21").at(1120.0, 698.0));
	return CHROME_FILES + CHROME_TABS + 5;
}

export function maskRows(s: Scene2D): int32 {
	const file: IconId = chromeIcon(TRIANGLE_ICON);
	s.add(s.rect(1280.0, 720.0, rgba(0.10, 0.11, 0.13, 1.0)));
	for (let k: int32 = 0; k < MASK_ROWS; k++) {
		const row = s.add(s.mask(240.0, 22.0).at(0.0, (k as float32) * 24.0));
		row.addChild(chromeEntry(s, file, `module${k}.ms`).at(12.0, 3.0));
	}
	return MASK_ROWS;
}
