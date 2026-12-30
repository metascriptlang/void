import SceneKit
import SwiftUI
import WatchKit

@main
struct WatchApp: App {
	private let host = WatchHost()

	var body: some Scene {
		WindowGroup { WatchScreen(host: host) }
	}
}

@MainActor
final class WatchHost {
	static let crownRange = 20000.0
	let size = WKInterfaceDevice.current().screenBounds.size
	let scale = WKInterfaceDevice.current().screenScale
	private let widthPx: Int
	private let heightPx: Int
	private let start = Date.now
	private var image: CGImage?
	let scene: SCNScene?
	let eye: SCNNode?
	private var pointerIsDown = false
	private(set) var crown = 0.0

	init() {
		widthPx = Int((size.width * scale).rounded())
		heightPx = Int((size.height * scale).rounded())
		MsMain()
		voidWatchInit(Int32(widthPx), Int32(heightPx), Float(scale))
		scene = voidWatchScene().map { Unmanaged<SCNScene>.fromOpaque($0).takeUnretainedValue() }
		eye = voidWatchSceneEye().map { Unmanaged<SCNNode>.fromOpaque($0).takeUnretainedValue() }
	}

	func step(at date: Date) { _ = voidWatchFrame(date.timeIntervalSince(start)) }

	func image(at date: Date) -> CGImage? {
		if voidWatchFrame(date.timeIntervalSince(start)) || image == nil { image = copyPixels() }
		return image
	}

	private func copyPixels() -> CGImage {
		let stride = Int(voidWatchStrideBytes())
		let pixels = CFDataCreate(nil, voidWatchPixels(), stride * heightPx)!
		return CGImage(
			width: widthPx, height: heightPx,
			bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: stride,
			space: CGColorSpace(name: CGColorSpace.sRGB)!,
			bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
			provider: CGDataProvider(data: pixels)!,
			decode: nil, shouldInterpolate: false, intent: .defaultIntent
		)!
	}

	func dragged(to point: CGPoint) {
		send(pointerIsDown ? VOID_WATCH_POINTER_MOVE : VOID_WATCH_POINTER_DOWN, point)
		pointerIsDown = true
	}

	func dragEnded(at point: CGPoint) {
		pointerIsDown = false
		send(VOID_WATCH_POINTER_UP, point)
	}

	func dragCancelled() {
		guard pointerIsDown else { return }
		pointerIsDown = false
		send(VOID_WATCH_POINTER_CANCEL, .zero)
	}

	func crownTurned(to value: Double) {
		voidWatchCrown(Float((value - crown).remainder(dividingBy: Self.crownRange)))
		crown = value
	}

	func covered(by insets: EdgeInsets) {
		voidWatchSafeArea(
			Float(insets.top * scale), Float(insets.leading * scale),
			Float(insets.bottom * scale), Float(insets.trailing * scale)
		)
	}

	private func send(_ phase: VoidWatchPointerPhase, _ point: CGPoint) {
		voidWatchPointer(phase, Float(point.x * scale), Float(point.y * scale))
	}
}

struct WatchScreen: View {
	let host: WatchHost
	@GestureState private var touching = false
	@FocusState private var crownFocused: Bool

	var body: some View {
		FrameClock(host: host)
			.frame(width: host.size.width, height: host.size.height)
			.contentShape(Rectangle())
			.gesture(
				DragGesture(minimumDistance: 0)
					.updating($touching) { _, touching, _ in touching = true }
					.onChanged { host.dragged(to: $0.location) }
					.onEnded { host.dragEnded(at: $0.location) }
			)
			.onChange(of: touching) { _, touching in
				if !touching { DispatchQueue.main.async { host.dragCancelled() } }
			}
			.focusable()
			.focused($crownFocused)
			.focusEffectDisabled()
			.digitalCrownRotation(
				Binding(get: { host.crown }, set: { host.crownTurned(to: $0) }),
				from: -WatchHost.crownRange / 2, through: WatchHost.crownRange / 2, by: 0.05,
				isContinuous: true,
				isHapticFeedbackEnabled: false
			)
			.digitalCrownAccessory(.hidden)
			.onAppear { crownFocused = true }
			.frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity)
			.ignoresSafeArea()
			// The insets read right only here: zero inside ignoresSafeArea, and 17 px for 106 around a
			// view that cannot shrink to the safe area.
			.overlay {
				GeometryReader { proxy in
					Color.clear
						.onAppear { host.covered(by: proxy.safeAreaInsets) }
						.onChange(of: proxy.safeAreaInsets) { _, insets in host.covered(by: insets) }
				}
				.allowsHitTesting(false)
			}
	}
}

struct FrameClock: View {
	let host: WatchHost

	var body: some View {
		if let scene = host.scene {
			SceneView(scene: scene, pointOfView: host.eye, antialiasingMode: .none)
				.background { SceneClock(host: host) }
		} else {
			pixels
		}
	}

	private var pixels: some View {
		TimelineView(.animation) { context in
			if let image = host.image(at: context.date) {
				Frame(image: image, scale: host.scale).equatable()
			}
		}
	}
}

struct SceneClock: View {
	let host: WatchHost

	var body: some View {
		TimelineView(.animation) { context in
			let _ = host.step(at: context.date)
			Color.clear
		}
	}
}

struct Frame: View, @MainActor Equatable {
	let image: CGImage
	let scale: CGFloat

	static func == (old: Frame, new: Frame) -> Bool { old.image === new.image }

	var body: some View {
		Image(decorative: image, scale: scale)
	}
}
