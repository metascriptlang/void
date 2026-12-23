// A recorded vector picture: paths in node-local pixels with the paint they are drawn in, kept
// device-independent so the draw flattens it at the scale it lands on (dart:ui PictureRecorder,
// Path and Canvas.drawPath are the shape of the API).

export { PathVerb, StrokeCap, StrokeJoin, StrokeStyle, solidLine } from "./stroke";
export { PaintKind, GradientStop, Paint, solid, linear, radial } from "./pictureData/paint";
export {
	PictureDraw, Picture, PictureRecorder, create, setMatrix, moveTo, lineTo, quadTo, cubicTo,
	close, drawPath, pushClip, pushLayer, finish,
} from "./pictureData/recorder";
export { FlatGradient, FlatDraw, flatten } from "./pictureData/flatten";
