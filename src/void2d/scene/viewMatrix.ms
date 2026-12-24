import { Scene2D, View2D } from "../node";
import { snappedShift } from "../render/scopes";
import { Transform2D, Bounds2D, Camera, ScaleMode, Vec2, viewMatrix, trs2d, vec2 } from "../types";

function wholeSceneUnits(window: float32, design: float32, zoom: float64): float32 {
	const margin: float64 = ((window as float64) - (design as float64) * zoom) / (2.0 * zoom);
	return (Math.floor(margin) * zoom) as float32;
}

export function designFold(s: Scene2D, wf: float32, hf: float32): float32 {
	return modeFold(s.scaleMode, s.designW, s.designH, wf, hf);
}

function modeFold(
	mode: ScaleMode, designW: float32, designH: float32, wf: float32, hf: float32,
): float32 {
	if (designW <= 0.0 || designH <= 0.0) { return 1.0; }
	const across: float32 = wf / designW;
	const down: float32 = hf / designH;
	let fold: float32 = 1.0;
	match (mode) {
		ScaleMode.Resize => {},
		ScaleMode.Fixed => {},
		ScaleMode.Stretch => {
			if (across == down) { fold = across; }
		},
		ScaleMode.LetterBox => {
			fold = across < down ? across : down;
		},
		ScaleMode.Zoom => {
			fold = across > down ? across : down;
		},
		ScaleMode.AutoZoom => {
			const whole: int32 = (across < down ? across : down) as int32;
			if (whole > 0) { fold = whole as float32; }
		},
	}
	return fold;
}

export function sceneViewMatrix(s: Scene2D, wf: float32, hf: float32): Transform2D {
	return modeMatrix(s.cam, s.scaleMode, s.designW, s.designH, wf, hf);
}

function modeMatrix(
	cam: Camera, mode: ScaleMode, designW: float32, designH: float32, wf: float32, hf: float32,
): Transform2D {
	if (designW <= 0.0 || designH <= 0.0) {
		return cam.viewMatrix(wf, hf);
	}
	const dw: float32 = designW;
	const dh: float32 = designH;
	let scaleX: float32 = 1.0;
	let scaleY: float32 = 1.0;
	let offsetX: float32 = 0.0;
	let offsetY: float32 = 0.0;
	match (mode) {
		ScaleMode.Resize => {
			return cam.viewMatrix(wf, hf);
		},
		ScaleMode.Stretch => {
			scaleX = wf / dw;
			scaleY = hf / dh;
		},
		ScaleMode.LetterBox => {
			const r: float32 = wf / dw < hf / dh ? wf / dw : hf / dh;
			const across: float64 = (wf as float64) / (dw as float64);
			const down: float64 = (hf as float64) / (dh as float64);
			const zoom: float64 = across < down ? across : down;
			scaleX = r; scaleY = r;
			offsetX = wholeSceneUnits(wf, dw, zoom);
			offsetY = wholeSceneUnits(hf, dh, zoom);
		},
		ScaleMode.Fixed => {
			offsetX = wholeSceneUnits(wf, dw, 1.0);
			offsetY = wholeSceneUnits(hf, dh, 1.0);
		},
		ScaleMode.Zoom => {
			const r: float32 = wf / dw > hf / dh ? wf / dw : hf / dh;
			scaleX = r; scaleY = r;
			offsetX = (wf - dw * r) * 0.5;
			offsetY = (hf - dh * r) * 0.5;
		},
		ScaleMode.AutoZoom => {
			const ratio: float32 = wf / dw < hf / dh ? wf / dw : hf / dh;
			const ir: int32 = ratio as int32;
			let r: float32;
			if (ir > 0) { r = ir as float32; } else { r = 1.0; }
			scaleX = r; scaleY = r;
			offsetX = (wf - dw * r) * 0.5;
			offsetY = (hf - dh * r) * 0.5;
		},
	}
	return trs2d(offsetX, offsetY, 0.0, scaleX, scaleY) * cam.viewMatrix(dw, dh);
}

// The view's viewport in window units, its edges on whole device pixels; the whole window when
// it covers it, so a one-view scene computes exactly what it did before views.
export function viewportOf(v: View2D, wf: float32, hf: float32, dpi: float32): Bounds2D {
	if (v.viewX == 0.0 && v.viewY == 0.0 && v.viewW == 1.0 && v.viewH == 1.0) {
		return { xMin: 0.0, yMin: 0.0, xMax: wf, yMax: hf };
	}
	return {
		xMin: snappedShift(v.viewX * wf, dpi), yMin: snappedShift(v.viewY * hf, dpi),
		xMax: snappedShift((v.viewX + v.viewW) * wf, dpi),
		yMax: snappedShift((v.viewY + v.viewH) * hf, dpi),
	};
}

// The camera and scale mode over the viewport's size, then moved to its corner (h2d adds
// `scene.width * viewX` to the camera's absX).
export function cameraMatrix(s: Scene2D, v: View2D, vp: Bounds2D): Transform2D {
	const w: float32 = vp.xMax - vp.xMin;
	const h: float32 = vp.yMax - vp.yMin;
	const m: Transform2D = v.primary
		? sceneViewMatrix(s, w, h)
		: modeMatrix(v.cam, v.scaleMode, v.designW, v.designH, w, h);
	if (vp.xMin == 0.0 && vp.yMin == 0.0) { return m; }
	return { ...m, tx: m.tx + vp.xMin, ty: m.ty + vp.yMin };
}

export function foldOf(s: Scene2D, v: View2D, vp: Bounds2D): float32 {
	const w: float32 = vp.xMax - vp.xMin;
	const h: float32 = vp.yMax - vp.yMin;
	return v.primary ? designFold(s, w, h) : modeFold(v.scaleMode, v.designW, v.designH, w, h);
}

export function linearPart(m: Transform2D): Transform2D {
	return { ...m, tx: 0.0, ty: 0.0 };
}

export function shiftOf(m: Transform2D, dpi: float32): Vec2 {
	return vec2(snappedShift(m.tx, dpi), snappedShift(m.ty, dpi));
}
