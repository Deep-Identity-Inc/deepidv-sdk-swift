import Foundation
import Testing

@testable import DeepIDV
@testable import DeepIDVCore

struct MovementCaptureScheduleTests {
    private let script = ChallengeScript(
        challengeType: .faceMovement, durationMs: 4000,
        steps: [ChallengeStep(kind: "move-closer", atMs: 0)])

    /// Feeds 30 fps frames from `start` and returns (time, fraction) per capture.
    private func run(_ schedule: inout MovementCaptureSchedule, from start: TimeInterval = 0)
        -> [(TimeInterval, Double)]
    {
        var captures: [(TimeInterval, Double)] = []
        var t = start
        while !schedule.isComplete, t < start + 10 {
            if let fraction = schedule.capture(at: t - start) { captures.append((t - start, fraction)) }
            t += 1.0 / 30
        }
        return captures
    }

    @Test func capturesFourStillsAtFixedFractionsOfTheWindow() {
        var schedule = MovementCaptureSchedule(script: script)
        #expect(schedule.window == 4)
        let captures = run(&schedule)
        #expect(captures.map(\.1) == MovementCaptureSchedule.fractions)
        // Each still waits a full third of the window after the previous one;
        // frame timing can only make it later, by at most a frame per still.
        for (i, (time, fraction)) in captures.enumerated() {
            #expect(time >= fraction * 4)
            #expect(time < fraction * 4 + Double(i + 1) / 30 + 1e-9)
            if i > 0 { #expect(time - captures[i - 1].0 >= 4.0 / 3 - 1e-9) }
        }
        #expect(schedule.isComplete)
    }

    /// The burst the time-based schedule exists to prevent: after a stall, the
    /// remaining stills still come a third of the window apart, not on
    /// back-to-back frames.
    @Test func aStallDoesNotBunchTheRemainingStills() {
        var schedule = MovementCaptureSchedule(script: script)
        #expect(schedule.capture(at: 0) == 0)
        // No frames until after the whole window has passed.
        #expect(schedule.capture(at: 5) == 1.0 / 3)
        #expect(schedule.capture(at: 5.04) == nil)
        #expect(schedule.capture(at: 6.3) == nil)
        #expect(schedule.capture(at: 5 + 4.0 / 3 + 1e-9) == 2.0 / 3)
        #expect(schedule.capture(at: 5 + 8.0 / 3 + 1e-9) == 1)
        #expect(schedule.isComplete)
    }

    @Test func progressAndCountdownFollowTheClock() {
        let schedule = MovementCaptureSchedule(script: script)
        #expect(schedule.progress(at: 0) == 0)
        #expect(schedule.progress(at: 1) == 0.25)
        #expect(schedule.progress(at: 9) == 1)
        #expect(schedule.remaining(at: 1.5) == 2.5)
        #expect(schedule.remaining(at: 9) == 0)
    }

    @Test func fallsBackToADefaultWindowWithoutADuration() {
        let noDuration = ChallengeScript(challengeType: .faceMovement, durationMs: 0, steps: [])
        #expect(MovementCaptureSchedule(script: noDuration).window == MovementCaptureSchedule.defaultWindow)
    }
}
