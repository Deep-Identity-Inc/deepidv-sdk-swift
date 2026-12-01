// DeepIDV › FaceLiveness

import AVFoundation
import DeepIDVCore
import Foundation
import UIKit

/// One captured frame's metadata, uploaded as `timeline.json` alongside the JPEGs.
struct TimelineEntry: Encodable, Sendable, Equatable {
    let index: Int
    let atMs: Int
    let kind: String   // "checkpoint" | "color"
    let value: String  // checkpoint fraction, or the hex color
}

/// The output of a capture run: the JPEG frames, their timeline, and an
/// optional full-attempt replay clip (mp4). `clip` is `nil` when recording
/// isn't available (e.g. the non-AVFoundation test/preview camera).
struct CaptureResult: Sendable, Equatable {
    let frames: [Data]
    let timeline: [TimelineEntry]
    let clip: Data?
}

/// The **pure** timing for the flashing-colors challenge, driven by the video
/// frame stream: show each color at its scripted offset, then take the first
/// streamed frame at least `settle` seconds after it went up.
///
/// Frames come from the video stream, not the photo output: on-device replay
/// clips show the face takes on a new color within ~100 ms, but a photo
/// requested 200 ms after the switch still came back lit by the PREVIOUS color
/// (zero-shutter-lag photos are taken from a buffer of earlier frames), which
/// sank the server's color correlation on genuine captures.
struct LightCaptureSchedule {
    enum Action: Equatable {
        case wait
        case show(index: Int, color: String)
        case capture(index: Int, color: String)
        case done
    }

    private let steps: [ChallengeStep]
    private let settle: TimeInterval
    private(set) var step = 0
    private var shownAt: TimeInterval?
    /// When the previous color actually went up, and its scripted offset.
    private var lastShow: (at: TimeInterval, atMs: Int)?

    init(script: ChallengeScript, settle: TimeInterval) {
        self.steps = script.steps.filter { $0.kind == "color" && $0.color != nil }
        self.settle = settle
    }

    var colorCount: Int { steps.count }

    /// What to do on a frame arriving `elapsed` seconds into the light phase.
    mutating func next(at elapsed: TimeInterval) -> Action {
        guard step < steps.count, let color = steps[step].color else { return .done }
        guard let shownAt else {
            // Each color is due its scripted gap after the previous one actually
            // went up, not at a fixed offset from the phase start: if the frame
            // stream stalls (seen on device: ~2 s with no frames as the phase
            // began), fixed offsets all fall due at once and every later color
            // gets only `settle` on screen.
            let atMs = steps[step].atMs
            let due = lastShow.map { $0.at + Double(atMs - $0.atMs) / 1000 } ?? Double(atMs) / 1000
            guard elapsed >= due else { return .wait }
            self.shownAt = elapsed
            lastShow = (elapsed, atMs)
            return .show(index: step, color: color)
        }
        guard elapsed - shownAt >= settle else { return .wait }
        let index = step
        step += 1
        self.shownAt = nil
        return .capture(index: index, color: color)
    }
}

/// The **pure** timing for the movement challenge: four stills at fixed
/// fractions of the capture window (the script's `durationMs`), whatever the
/// face is doing. Matches the web `CustomLivenessCapture`.
///
/// Stills used to fire when the face crossed proximity thresholds. When
/// proximity jumped between frames, several thresholds fired on the same frame,
/// so the server got near-identical stills with no approach to measure. Time
/// also gives every attempt the same length.
struct MovementCaptureSchedule {
    static let fractions: [Double] = [0, 1.0 / 3, 2.0 / 3, 1]
    /// Used when the script carries no duration.
    static let defaultWindow: TimeInterval = 3

    let window: TimeInterval
    private(set) var captured = 0
    /// When the previous still was actually taken, and its fraction.
    private var lastCapture: (at: TimeInterval, fraction: Double)?

    init(script: ChallengeScript) {
        window = script.durationMs > 0 ? Double(script.durationMs) / 1000 : Self.defaultWindow
    }

    var isComplete: Bool { captured == Self.fractions.count }

    /// 0–1 through the window, for the countdown ring.
    func progress(at elapsed: TimeInterval) -> Double { min(1, max(0, elapsed / window)) }

    /// Seconds left in the window.
    func remaining(at elapsed: TimeInterval) -> TimeInterval { max(0, window - elapsed) }

    /// Whether the frame arriving `elapsed` seconds into the window should be
    /// captured, and with which fraction.
    ///
    /// Each still is due its scripted gap after the previous one was actually
    /// taken, not at a fixed offset from the window's start: after a stalled
    /// stream, fixed offsets would all fall due at once and the remaining
    /// stills would land on consecutive frames — the burst this exists to stop.
    mutating func capture(at elapsed: TimeInterval) -> Double? {
        guard captured < Self.fractions.count else { return nil }
        let fraction = Self.fractions[captured]
        let due = lastCapture.map { $0.at + (fraction - $0.fraction) * window } ?? fraction * window
        guard elapsed >= due else { return nil }
        captured += 1
        lastCapture = (elapsed, fraction)
        return fraction
    }
}

/// The **pure** centering choreography — no camera, no UI, so it is unit-tested.
/// Fed a stream of ``FaceQuality`` samples, it decides when the face is centered
/// (and, for the movement challenge, far enough back to approach). What follows
/// is time-driven: ``MovementCaptureSchedule`` / ``LightCaptureSchedule``.
/// Ported from the web `CustomLivenessCapture`.
struct LivenessChoreography {
    static let minFaceWidthRatio = 0.25
    static let maxCenterOffset = 0.20
    static let holdCenteredFrames = 20            // ≈1s at ~20fps
    /// How close a face looks at the end of a good approach. The headless
    /// ``FaceProbe`` uses it as its "close" target.
    static let targetFaceWidthRatio = 0.55
    /// The widest face the movement challenge may start from. The server
    /// passes the attempt only when the face box in the last two stills is at
    /// least 1.15× the first two, so a face that starts near the camera has no
    /// room left to approach — which is exactly where a retry begins, since the
    /// previous attempt ended close up.
    static let maxStartFaceWidthRatio = 0.40

    struct Tick: Equatable {
        var centeringDone: Bool
        /// Centering is waiting for the face to move back (movement challenge only).
        var tooClose = false
    }

    private let script: ChallengeScript
    private var centeredFrames = 0
    private(set) var centeringDone = false

    init(script: ChallengeScript) { self.script = script }

    mutating func ingest(_ q: FaceQuality) -> Tick {
        guard !centeringDone else { return Tick(centeringDone: true) }
        // Only the movement challenge needs room to approach; the light
        // challenge can start at any distance.
        let tooClose = script.challengeType == .faceMovement
            && q.faceCount == 1
            && q.faceWidthRatio > Self.maxStartFaceWidthRatio
        let ok = q.faceCount == 1
            && q.faceWidthRatio >= Self.minFaceWidthRatio
            && !tooClose
            && q.centerOffset <= Self.maxCenterOffset
        centeredFrames = ok ? centeredFrames + 1 : 0
        if centeredFrames >= Self.holdCenteredFrames { centeringDone = true }
        return Tick(centeringDone: centeringDone, tooClose: tooClose)
    }
}

/// Device capture engine: runs the ``LivenessChoreography`` against a live
/// ``CameraController`` + Vision evaluator until the face is centered, then
/// takes JPEG frames from the video stream on a timer (movement) or after each
/// flashed color (light), and returns a ``CaptureResult``.
///
/// Publishes `centeringDone` / `tooClose` / `progress` / `countdown` /
/// `activeColor` for ``CaptureRunView`` to render the oval, the "move back" /
/// "move closer" prompts, the countdown, and the full-screen color overlay.
@MainActor
final class CustomLivenessCaptureController: ObservableObject {
    @Published private(set) var centeringDone = false
    /// The face is too close to start the movement challenge ("Move back").
    @Published private(set) var tooClose = false
    @Published private(set) var progress: Double = 0
    /// Seconds left in the movement capture window; `nil` outside it.
    @Published private(set) var countdown: TimeInterval?
    @Published private(set) var activeColor: String?

    private let controller: any CameraController
    private let evaluator: any FaceFrameEvaluating
    private let encoder: any SelfieStillEncoding
    private let script: ChallengeScript

    /// The live `AVCaptureSession` for `CameraPreviewView`, when the controller is
    /// the AVFoundation-backed one (mirrors `SelfieCaptureModel.previewSession`).
    var previewSession: AVCaptureSession? { (controller as? AVFoundationCameraController)?.session }

    private static let framingTimeout: TimeInterval = 20
    /// How long past the movement window to wait for frames before giving up.
    private static let movementTimeout: TimeInterval = 5
    /// How long a flashed color stays up before its frame is taken. Steps are
    /// 1000 ms apart; the face settles on the new color within ~100 ms of the
    /// switch (plus the overlay's 150 ms fade), so mid-step is safely clear of
    /// both transitions.
    private static let lightSettle: TimeInterval = 0.5
    /// Upper bound on the light phase, should the frame stream stall.
    private static let lightTimeout: TimeInterval = 10

    init(
        controller: any CameraController,
        evaluator: any FaceFrameEvaluating = VisionFaceFrameEvaluator(),
        encoder: any SelfieStillEncoding = SelfieStillEncoder(),
        script: ChallengeScript
    ) {
        self.controller = controller
        self.evaluator = evaluator
        self.encoder = encoder
        self.script = script
    }

    /// Runs the full challenge and returns the captured frames + timeline.
    /// Throws `DeepIDVError` on camera/timeout failure.
    func run() async throws -> CaptureResult {
        try await controller.start()
        defer { controller.stop() }

        // The operator replay clip records only the challenge (the actual scan),
        // not the centering/framing phase — during framing the face isn't yet in
        // position and frames barely flow, which would leave a long frozen gap at
        // the head of the clip. No-op on the non-AVFoundation test/preview camera.
        let recorder = controller as? AVFoundationCameraController

        var choreo = LivenessChoreography(script: script)
        var frames: [Data] = []
        var timeline: [TimelineEntry] = []
        let startedAt = Date()

        // 1. Frame loop until centered (or framing timeout).
        centerLoop: for await frame in controller.frames {
            if Date().timeIntervalSince(startedAt) > Self.framingTimeout {
                throw DeepIDVError.captureFailed("We couldn't detect your face. Please try again.")
            }
            let tick = choreo.ingest(evaluator.quality(of: frame))
            centeringDone = tick.centeringDone
            tooClose = tick.tooClose
            if tick.centeringDone { break centerLoop }
        }
        guard centeringDone else {
            throw DeepIDVError.captureFailed("We couldn't detect your face. Please try again.")
        }

        // Start recording now that the face is centered — the clip covers the
        // scan from here.
        recorder?.startRecording()

        // 2. Run the challenge.
        switch script.challengeType {
        case .faceMovement:
            try await runMovement(frames: &frames, timeline: &timeline, startedAt: startedAt)
        case .faceMovementAndLight:
            try await runLight(frames: &frames, timeline: &timeline, startedAt: startedAt)
        }

        // Finalize the replay clip before the deferred `stop()` tears the
        // session down. Best-effort — a nil clip never blocks the result.
        let clip = await recorder?.stopRecording()
        return CaptureResult(frames: frames, timeline: timeline, clip: clip)
    }

    private func runMovement(
        frames: inout [Data], timeline: inout [TimelineEntry], startedAt: Date
    ) async throws {
        var schedule = MovementCaptureSchedule(script: script)
        countdown = schedule.window
        defer { countdown = nil }

        let phaseStart = Date()
        // The window opens on the first frame, not on `phaseStart`, so a stalled
        // stream at the start can't eat into it and bunch the stills together.
        var windowStart: Date?
        frameLoop: for await frame in controller.frames {
            if Date().timeIntervalSince(phaseStart) > schedule.window + Self.movementTimeout {
                break frameLoop
            }
            let now = Date()
            let elapsed = now.timeIntervalSince(windowStart ?? now)
            if windowStart == nil { windowStart = now }
            progress = schedule.progress(at: elapsed)
            countdown = schedule.remaining(at: elapsed)
            // Streamed frames, not photos: a photo comes from a buffer of
            // earlier frames, so it lags what's on camera.
            guard let fraction = schedule.capture(at: elapsed) else { continue }
            guard let data = encodedData(frame) else {
                throw DeepIDVError.captureFailed("Liveness capture failed. Please try again.")
            }
            timeline.append(TimelineEntry(
                index: frames.count, atMs: msSince(startedAt), kind: "checkpoint",
                value: String(fraction)))
            frames.append(data)
            if schedule.isComplete { break frameLoop }
        }
        guard schedule.isComplete else {
            throw DeepIDVError.captureFailed("Liveness check timed out. Please try again.")
        }
    }

    private func runLight(
        frames: inout [Data], timeline: inout [TimelineEntry], startedAt: Date
    ) async throws {
        var schedule = LightCaptureSchedule(script: script, settle: Self.lightSettle)
        guard schedule.colorCount > 0 else { return }

        // The screen is the light source: run it at full brightness, and hold
        // the camera's white balance so it can't neutralize the cast the check
        // measures. Both are put back however the phase ends.
        let camera = controller as? AVFoundationCameraController
        let brightness = ScreenBrightnessBoost()
        camera?.setWhiteBalanceLocked(true)
        brightness.raise()
        defer {
            activeColor = nil
            brightness.restore()
            camera?.setWhiteBalanceLocked(false)
        }

        let phaseStart = Date()
        frameLoop: for await frame in controller.frames {
            let elapsed = Date().timeIntervalSince(phaseStart)
            if elapsed > Self.lightTimeout { break frameLoop }
            switch schedule.next(at: elapsed) {
            case .wait:
                continue
            case .show(_, let color):
                activeColor = color
            case .capture(let index, let color):
                guard let data = encodedData(frame) else {
                    throw DeepIDVError.captureFailed("Liveness capture failed. Please try again.")
                }
                timeline.append(TimelineEntry(
                    index: frames.count, atMs: msSince(startedAt), kind: "color", value: color))
                frames.append(data)
                progress = Double(index + 1) / Double(schedule.colorCount)
                if index + 1 == schedule.colorCount { break frameLoop }
            case .done:
                break frameLoop
            }
        }
        // One frame per color, in order, or the server can't line them up.
        guard frames.count == schedule.colorCount else {
            throw DeepIDVError.captureFailed("Liveness check timed out. Please try again.")
        }
    }

    /// JPEG bytes for a streamed frame, or `nil` if it can't be encoded.
    private func encodedData(_ frame: CameraFrame) -> Data? {
        guard let file = try? encoder.encode(frame) else { return nil }
        switch file {
        case .data(let d): return d
        case .base64(let s): return Data(base64Encoded: s)
        case .fileURL(let u): return try? Data(contentsOf: u)
        }
    }

    private func msSince(_ date: Date) -> Int { Int(Date().timeIntervalSince(date) * 1000) }
}

/// Turns the screen to full brightness for the flashing-colors challenge and
/// puts the user's level back afterwards.
@MainActor
private final class ScreenBrightnessBoost {
    private var saved: (screen: UIScreen, brightness: CGFloat)?

    func raise() {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        guard
            let screen = (scenes.first { $0.activationState == .foregroundActive } ?? scenes.first)?
                .screen
        else { return }
        saved = (screen, screen.brightness)
        screen.brightness = 1
    }

    func restore() {
        guard let saved else { return }
        saved.screen.brightness = saved.brightness
        self.saved = nil
    }
}
