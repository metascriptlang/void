// Stroking a path into the outline a nonzero fill covers, dashing first: a port of Skia's
// SkPathStroker (SkStroke.cpp), its joiners and cappers (SkStrokerPriv.cpp) and
// SkDashPath::InternalFilter over SkContourMeasure (SkDashPath.cpp), all at skia 174a47f9c9f5.
// Curves are sampled as Impeller's StrokePathSegmentReceiver::RecordCurve does
// (impeller/entity/geometry/stroke_path_geometry.cc @6c7c938f161e): round joins between samples,
// the curve's own tangent at both ends, and a tolerance divided by max(1, half the width).

export {
	PathVerb, StrokeCap, StrokeJoin, StrokeStyle, solidLine, Path, Loops,
} from "./stroke/path";
export { wangSegments, quadSegments, cubicSegments, quadAt, cubicAt } from "./stroke/curve";
export { strokePath } from "./stroke/outline";
export { checkDashes, dashPath } from "./stroke/dash";
