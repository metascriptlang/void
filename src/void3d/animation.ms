// h3d.anim, cut to what a scene of tens of retained nodes needs: a clock (Animation), object
// keyframes that write a node's local transform (LinearAnimation), and vertex-baked frames that
// swap which uploaded mesh a node draws. docs/VOID3D.md "M9 as built" lists what is not ported.

export {
	Interpolation, AnimationError, AnimationClock, KeyPair, UvOffset, forFrames, isPlaying,
	isFinished, duration, samePair, keys, update, setFrame, sampleCurve, sampleUvCurve,
} from "./animation/clock";
export {
	CrossingKind, AnimationCrossing, AnimationEvent, AnimationEvents, empty, addEvent, eventTime,
	seekWithEvents, advance,
} from "./animation/events";
export { clipSeconds, forClip, seconds, frameAt } from "./animation/fileClip";
export {
	ObjectTrack, ObjectAnimation, blendTo, forClock, addTrack, bindTracks, createInstance,
	forgetSync, syncPose,
} from "./animation/objectTracks";
export {
	MeshFrameAnimation, forMeshes, closeMeshFrames, isClosed, bindMeshFrames, syncMeshFrame,
	checkBakedFrames, addBakedFrames,
} from "./animation/meshFrames";
