import Foundation
import Testing

@testable import DeepIDV
@testable import DeepIDVCore

struct LightCaptureScheduleTests {
    private let script = ChallengeScript(
        challengeType: .faceMovementAndLight, durationMs: 4000,
        steps: [
            ChallengeStep(kind: "color", atMs: 0, color: "#FF0000"),
            ChallengeStep(kind: "color", atMs: 1000, color: "#00FF00"),
            ChallengeStep(kind: "color", atMs: 2000, color: "#0000FF"),
        ])

    /// Feeds 30 fps frames and records every non-wait action with its time.
    private func run(_ schedule: inout LightCaptureSchedule, until end: TimeInterval)
        -> [(TimeInterval, LightCaptureSchedule.Action)]
    {
        var log: [(TimeInterval, LightCaptureSchedule.Action)] = []
        var t = 0.0
        while t <= end {
            let action = schedule.next(at: t)
            if action != .wait { log.append((t, action)) }
            if action == .done { break }
            t += 1.0 / 30
        }
        return log
    }

    @Test func showsEachColorThenCapturesItOnlyAfterItSettles() {
        var schedule = LightCaptureSchedule(script: script, settle: 0.5)
        let log = run(&schedule, until: 5)
        let actions = log.map(\.1)
        #expect(actions == [
            .show(index: 0, color: "#FF0000"), .capture(index: 0, color: "#FF0000"),
            .show(index: 1, color: "#00FF00"), .capture(index: 1, color: "#00FF00"),
            .show(index: 2, color: "#0000FF"), .capture(index: 2, color: "#0000FF"),
            .done,
        ])
        // Every capture lands at least `settle` after its color went up, and
        // before the next color is shown.
        for i in stride(from: 0, to: 6, by: 2) {
            #expect(log[i + 1].0 - log[i].0 >= 0.5)
            #expect(log[i + 1].0 < log[i + 2].0)
        }
    }

    @Test func showsTheNextColorAtItsScriptedOffset() {
        var schedule = LightCaptureSchedule(script: script, settle: 0.5)
        let shows = run(&schedule, until: 5).filter {
            if case .show = $0.1 { return true } else { return false }
        }
        #expect(shows.count == 3)
        #expect(shows[1].0 >= 1.0 && shows[1].0 < 1.0 + 1.0 / 30 + 1e-9)
        #expect(shows[2].0 >= 2.0 && shows[2].0 < 2.0 + 1.0 / 30 + 1e-9)
    }

    /// A stalled frame stream (no frames for the first 2.5 s) must not squeeze
    /// the colors together: each still gets its full scripted second on screen.
    @Test func keepsTheScriptedGapAfterAStall() {
        var schedule = LightCaptureSchedule(script: script, settle: 0.5)
        var shows: [TimeInterval] = []
        var t = 2.5
        while t <= 8 {
            let action = schedule.next(at: t)
            if case .show = action { shows.append(t) }
            if action == .done { break }
            t += 1.0 / 30
        }
        #expect(shows.count == 3)
        #expect(shows[0] == 2.5)
        #expect(shows[1] - shows[0] >= 1.0 - 1e-9)
        #expect(shows[2] - shows[1] >= 1.0 - 1e-9)
    }

    @Test func ignoresNonColorStepsAndFinishesImmediatelyWithoutColors() {
        let movement = ChallengeScript(
            challengeType: .faceMovement, durationMs: 4000,
            steps: [ChallengeStep(kind: "move-closer", atMs: 0)])
        var schedule = LightCaptureSchedule(script: movement, settle: 0.5)
        #expect(schedule.colorCount == 0)
        #expect(schedule.next(at: 0) == .done)
    }
}
