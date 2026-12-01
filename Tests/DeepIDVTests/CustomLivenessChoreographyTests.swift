import Foundation
import Testing

@testable import DeepIDV
@testable import DeepIDVCore

struct CustomLivenessChoreographyTests {
    @Test func centeringRequiresCenteredAdequateFaceHeld() {
        var choreo = LivenessChoreography(script: .movement)
        // too small → not centered
        #expect(choreo.ingest(FaceQuality(faceCount: 1, faceWidthRatio: 0.10, centerOffset: 0.05)).centeringDone == false)
        // off-center → not centered (and resets the hold)
        #expect(choreo.ingest(FaceQuality(faceCount: 1, faceWidthRatio: 0.40, centerOffset: 0.50)).centeringDone == false)
        // adequate + centered, held for the required frames → centeringDone
        var done = false
        for _ in 0..<LivenessChoreography.holdCenteredFrames {
            done = choreo.ingest(FaceQuality(faceCount: 1, faceWidthRatio: 0.40, centerOffset: 0.05)).centeringDone
        }
        #expect(done == true)
    }

    @Test func multipleFacesBlockCentering() {
        var choreo = LivenessChoreography(script: .movement)
        for _ in 0..<LivenessChoreography.holdCenteredFrames {
            _ = choreo.ingest(FaceQuality(faceCount: 2, faceWidthRatio: 0.40, centerOffset: 0.05))
        }
        #expect(choreo.centeringDone == false)
    }

    // MARK: Start distance (movement challenge)

    @Test func movementCenteringWaitsForTheFaceToMoveBack() {
        var choreo = LivenessChoreography(script: .movement)
        var tick = LivenessChoreography.Tick(centeringDone: false)
        for _ in 0..<LivenessChoreography.holdCenteredFrames * 2 {
            tick = choreo.ingest(FaceQuality(faceCount: 1, faceWidthRatio: 0.55, centerOffset: 0.05))
        }
        #expect(tick.centeringDone == false)
        #expect(tick.tooClose == true)

        for _ in 0..<LivenessChoreography.holdCenteredFrames {
            tick = choreo.ingest(
                FaceQuality(
                    faceCount: 1, faceWidthRatio: LivenessChoreography.maxStartFaceWidthRatio,
                    centerOffset: 0.05))
        }
        #expect(tick.centeringDone == true)
        #expect(tick.tooClose == false)
    }

    @Test func movingTooCloseResetsTheCenteringHold() {
        var choreo = LivenessChoreography(script: .movement)
        for _ in 0..<(LivenessChoreography.holdCenteredFrames - 1) {
            _ = choreo.ingest(FaceQuality(faceCount: 1, faceWidthRatio: 0.35, centerOffset: 0.05))
        }
        _ = choreo.ingest(FaceQuality(faceCount: 1, faceWidthRatio: 0.50, centerOffset: 0.05))
        let tick = choreo.ingest(FaceQuality(faceCount: 1, faceWidthRatio: 0.35, centerOffset: 0.05))
        #expect(tick.centeringDone == false)
    }

    @Test func lightChallengeHasNoStartDistanceLimit() {
        let light = ChallengeScript(
            challengeType: .faceMovementAndLight, durationMs: 4000,
            steps: [ChallengeStep(kind: "color", atMs: 0, color: "#FF0000")])
        var choreo = LivenessChoreography(script: light)
        var tick = LivenessChoreography.Tick(centeringDone: false)
        for _ in 0..<LivenessChoreography.holdCenteredFrames {
            tick = choreo.ingest(FaceQuality(faceCount: 1, faceWidthRatio: 0.60, centerOffset: 0.05))
        }
        #expect(tick.centeringDone == true)
        #expect(tick.tooClose == false)
    }
}
