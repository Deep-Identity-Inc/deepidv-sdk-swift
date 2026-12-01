# deepidv iOS SDK

The iOS SDK for [deepidv](https://deepidv.com) identity verification — built
SwiftUI-first with a UIKit interop path. Capture an ID document and a selfie
on-device, run server-side OCR, face detection, and face matching, and run a
native **face-liveness** check — all with only an `x-api-key`.

- **Workflows** — run a server-defined verification workflow (ID verification →
  face liveness) from one view.
- **Drop-in and composable UI** — a guided identity-verification flow, or the
  individual capture steps to assemble your own.
- **Headless API** — `async` methods that take already-captured images.
- **Re-verification** — recognize a returning applicant by face.
- **iGaming checks** — anti-cheat face dedup, VPN detection, and IP
  jurisdiction.
- **No third-party dependencies** — Apple frameworks only.

**Documentation:** guides, every screen and state, and the full reference are
at [docs.deepidv.com/integrate/sdks/ios](https://docs.deepidv.com/integrate/sdks/ios/overview).

## Requirements

- iOS 15+
- Xcode 26+ (Swift 6.2)
- A host **`NSCameraUsageDescription`** for the camera views (see
  [Camera & permissions](#camera--permissions))

The SDK is iOS-only; it doesn't build for macOS.

## Installation

Swift Package Manager. In Xcode: **File ▸ Add Package Dependencies…** and enter
the repository URL:

```
https://github.com/Deep-Identity-Inc/deepidv-sdk-swift
```

Or add it to a `Package.swift`:

```swift
dependencies: [
    .package(url: "https://github.com/Deep-Identity-Inc/deepidv-sdk-swift", from: "1.3.1"),
],
targets: [
    .target(
        name: "YourApp",
        dependencies: [.product(name: "DeepIDV", package: "deepidv-sdk-swift")]
    ),
]
```

The package exposes a single product, **`DeepIDV`**.

Release notes for every version are in [CHANGELOG.md](CHANGELOG.md).

## Quick start

Configure a client with your `x-api-key`, then call one of the headless methods.
They take already-captured images — no camera involved. In an app you ship,
don't embed the key: see [Proxying through your backend](#proxying-through-your-backend).

```swift
import DeepIDV

let client = DeepIDVClient(apiKey: "sk_live_…")

// ID scan → OCR. Only the front is OCR'd; a back image (if given) is uploaded and
// its key returned, but not separately scanned. Passports are front-only.
let scan = try await client.scanDocument(
    front: .fileURL(frontImageURL),
    back: .fileURL(backImageURL),     // omit for passports / single-sided
    type: .driversLicense
)
print(scan.fullName, scan.documentNumber, scan.confidence)  // confidence is 0–1

// Identity verify → combined OCR + face detect + face compare.
let verify = try await client.verifyIdentity(
    documentFront: .data(frontJPEG),
    selfie: .data(selfieJPEG),
    type: .passport
)
print(verify.verified, verify.faceMatch.confidence)         // confidences are 0–100
```

A `FileInput` is `.data(Data)`, `.fileURL(URL)`, or `.base64(String)` (raw base64
or a `data:` URL). Images must be JPEG or PNG and ≤ 15 MiB; the SDK uploads each
through a presigned URL before calling the endpoint.

### Document types

`DocumentType` is `.passport`, `.idCard`, `.driversLicense`, or `.auto`. `.auto`
lets the server classify the document and is accepted **only** on the headless
`scanDocument` method — the capture views need an explicit type up front, because
the front-only (passport) vs. front-and-back (cards) capture rule must be known
before the camera starts.

### Configuration

`DeepIDVClient(apiKey:)` applies the defaults. For full control, pass a
`DeepIDVConfig`:

```swift
let config = DeepIDVConfig(
    apiKey: "sk_live_…",
    baseURL: URL(string: "https://api.deepidv.com")!,  // default
    timeout: 30,             // per-attempt seconds
    maxRetries: 3,           // 429 / 5xx
    initialRetryDelay: 0.5,  // backoff base, seconds
    uploadTimeout: 120,      // upload per-attempt seconds
    documentCamera: .front,   // the default; .back on a phone pointed at the ID
    showsDocumentCaptureIntro: false,  // the default; true shows a framing-tips intro before the camera
    usesDocumentClassifier: true,      // the default; document recognition during workflow ID capture
    showsCompletionScreen: true,       // the default; false skips the closing thank-you screen
    language: nil                      // the default follows the device; or .english, .spanish, .french
)
let client = DeepIDVClient(config: config)
```

The resolved configuration is readable on `client.config`.

## Camera & permissions

The capture views use the camera, so the **host app must declare
`NSCameraUsageDescription`** in its `Info.plist`:

```xml
<key>NSCameraUsageDescription</key>
<string>Used to scan your ID document and capture a selfie for verification.</string>
```

Before opening the camera, each view checks `AVCaptureDevice` authorization. If
access is **denied or restricted**, the view reports
`onResult(.failure(.cameraPermissionDenied))` **and** shows an in-view button that
deep-links to Settings. If the user **backs out**, the view reports
`onResult(.failure(.cancelled))` — distinct from a real failure, so you can tell
"user quit" apart from an error.

## Privacy manifest

The SDK ships an Apple privacy manifest (`PrivacyInfo.xcprivacy`), which Xcode
includes in your app's privacy report. It declares the data the SDK sends to
deepidv — all linked to the user, used for app functionality (identity
verification and fraud prevention), and never for tracking:

- **Photos or Videos** — ID document images, selfies, liveness frames, and the
  liveness replay clip.
- **Sensitive Info** — biometric use of face images (face match, liveness, face
  search).
- **Name, Email Address, Phone Number** — the `WorkflowUser` fields, when the SDK
  creates a workflow session.

The SDK uses none of Apple's required-reason APIs.

Two values are sent only when **your app** supplies them, so declare them in
your own manifest if you use them: the `deviceFingerprint` passed to
`checkAntiCheat` (Device ID — see [Device fingerprints](#device-fingerprints)) and
the `ipAddress` passed to `checkVPN` / `checkIPJurisdiction`.

## Workflows

`DeepIDVWorkflowView` runs a server-defined verification workflow — for example
**ID verification → face liveness** — step by step against one session. Supported steps are `ID_VERIFICATION` and
`FACE_LIVENESS`; a workflow containing any other step fails with `.validation`.

Let the view create the session:

```swift
DeepIDVWorkflowView(
    client: client,
    workflowID: "wf_…",
    user: WorkflowUser(
        email: "ada@example.com",
        firstName: "Ada",
        lastName: "Lovelace",
        phone: "+15555550100",       // optional, E.164
        externalID: "your-user-id"   // optional
    )
) { result in
    switch result {
    case .success(let run):
        print(run.sessionStatus, run.steps.map(\.status))
    case .failure(let error):
        print("workflow error:", error)
    }
}
```

`phone` is optional, but a workflow that includes a phone verification step
needs one.

Or run a session your backend created
(`POST /v1/workflows/{workflow_id}/sessions`), passing the app only its id:

```swift
DeepIDVWorkflowView(client: client, sessionID: sessionID) { result in /* … */ }
```

- The result is a `WorkflowRunResult`: the session's `sessionStatus` and
  `sessionProgress`, each step's status, attempt count, and typed `failure`,
  and a `sessionFailure` when the run ended without reaching submission. See
  [Workflow failures](#workflow-failures).
- A run that ends `FAILED` because a step's attempts ran out is still a
  completed run — it arrives on `.success`, with `sessionFailure` set.
  `.failure` is reserved for errors (network, permission, cancellation, …).
- When a step ends the run with an error, the view shows an error screen and
  reports `.failure` once the applicant closes it. Connectivity and server
  faults also offer **Try again**, which continues from the current step.
- When the workflow decides automatically, `sessionStatus` already reads
  `.verified` or `.rejected`. Otherwise the decision is made server-side
  after the run (for example in manual review); read it from your backend or
  the webhooks.
- `DeepIDVWorkflowView(client:sessionID:onResult:)` only runs a session that
  has never been submitted to: one that has already started, or is terminal,
  fails with `.conflict`. To continue a started session, resume it.

### Resuming a session

A run can end before the session is finished — the applicant cancels, the app
is killed, or a step ends on an error. The session is still open on the server,
so continue it from its current step instead of creating a new one:

```swift
// With UI — continues from the session's current step.
DeepIDVWorkflowView(client: client, resumingSessionID: sessionID) { result in /* … */ }

// Headless — inspect where the session stands before presenting UI.
do {
    let state = try await client.resumeWorkflowSession(sessionID: sessionID)
    print("resuming at step", state.currentStep ?? -1, "attempts left", state.attemptsRemaining as Any)
} catch let error as DeepIDVError where error.apiCode == .sessionTerminal {
    let final = try await client.fetchWorkflowState(sessionID: sessionID)  // read the outcome instead
}
```

- Resuming works for any session that isn't finished, whether or not it has
  been started.
- The session keeps its attempt budget: attempts used before the resume stay
  used.
- Captures from the earlier run are not kept. The current step starts again
  from its beginning (type selection for ID verification, a new capture for
  face liveness), even when its last attempt failed. To tell the applicant why
  that attempt failed, read `steps[i].failure` from the state returned by
  `resumeWorkflowSession(sessionID:)` before presenting the view.
- The final `WorkflowRunResult` covers the whole session, including the steps
  completed before the resume.
- A finished session (submitted, completed, failed, or expired) can't be
  resumed: it fails with `.conflict` and `apiCode == .sessionTerminal`.

The headless helpers `createWorkflowSession(workflowID:user:expiresInHours:)`,
`startWorkflowSession(sessionID:)`, `resumeWorkflowSession(sessionID:)`, and
`fetchWorkflowState(sessionID:)` expose the same session lifecycle without UI.

## Workflow failures

Failures are typed, so you can branch on them without parsing strings.

- **`WorkflowFailure`** — why a step's most recent attempt failed a check. It
  is on every step outcome (`WorkflowRunResult.steps[i].failure`,
  `WorkflowExecutionState.steps[i].failure`), both while the step can still be
  retried and once it has failed for good.
- **`WorkflowSessionFailure`** — why a run ended without reaching submission.
  It is on `WorkflowRunResult.sessionFailure` and
  `WorkflowExecutionState.sessionFailure`.

```swift
DeepIDVWorkflowView(client: client, workflowID: id, user: user) { result in
    switch result {
    case .success(let run):
        if let failure = run.sessionFailure {
            switch failure.code {
            case .attemptsExhausted: log("Failed at \(failure.stepID?.rawValue ?? "?"): \(failure.failure?.code.rawValue ?? "?")")
            case .sessionExpired:    restart()
            default:                 break
            }
        }
    case .failure(let error):
        if error.apiCode == .sessionTerminal { /* already finished */ }
        switch error.kind {
        case .cancelled: break
        @unknown default: report(error)
        }
    }
}
```

A `WorkflowFailure` carries:

| Field         | Meaning                                                                                                                                  |
| ------------- | ---------------------------------------------------------------------------------------------------------------------------------------- |
| `code`        | The specific cause (table below).                                                                                                        |
| `category`    | Coarse grouping: `.document`, `.selfie`, `.faceMatch`, `.liveness`, `.other`.                                                            |
| `userAction`  | What the applicant should do next: `.retakeDocument`, `.useDifferentDocument`, `.retakeSelfie`, `.retryLiveness`, `.retryStep`, `.none`. |
| `isRetryable` | Whether the step can still be submitted again. `false` once its attempts have run out.                                                   |
| `slot`        | The document the failure is about (`.primary`, `.secondary`, `.tertiary`), when it is document-specific.                                 |
| `message`     | A developer-facing description from the server.                                                                                          |

`WorkflowFailure.Code`:

| Code                         | Meaning                                                      |
| ---------------------------- | ------------------------------------------------------------ |
| `.idFaceNotDetected`         | No face photo was found on the ID.                           |
| `.idTextNotReadable`         | The text on the ID couldn't be read.                         |
| `.documentTypeNotAccepted`   | The workflow doesn't accept this type of document.           |
| `.documentTypeUnrecognized`  | The document couldn't be recognized as the selected type.    |
| `.documentTypeLowConfidence` | The document type was recognized with too little confidence. |
| `.selfieFaceNotDetected`     | No face was found in the selfie.                             |
| `.selfieMultipleFaces`       | More than one face was found in the selfie.                  |
| `.selfieIDFaceMismatch`      | The selfie doesn't match the face on the ID.                 |
| `.livenessIDMismatch`        | The face in the liveness check doesn't match the ID.         |
| `.livenessFailed`            | The liveness check didn't pass.                              |
| `.unknown`                   | The server couldn't classify the failure.                    |

`WorkflowSessionFailure.Code`:

| Code                 | Meaning                                                                    |
| -------------------- | -------------------------------------------------------------------------- |
| `.attemptsExhausted` | The session ran out of attempts. `stepID` and `failure` say where and why. |
| `.stepBlocked`       | A step failed in a way that can't be retried.                              |
| `.sessionExpired`    | The session expired before it was finished.                                |

- **Codes are open sets.** `WorkflowFailure.Code`, `WorkflowSessionFailure.Code`
  and `APIErrorCode` are structs, not enums: a newer server can send a code this
  SDK version has no constant for, and it arrives as-is in `rawValue`. Compare
  against the constants and keep a `default:` arm. Prefer `category` and
  `userAction` for decisions — they are small and stable.
- **`message` fields are not for display.** `WorkflowFailure.message` and
  `DeepIDVError.message` are developer strings for logs. The SDK's own screens
  never show them; build applicant-facing text from `code` / `userAction`.
- **The SDK acts on `userAction` for you.** In `DeepIDVWorkflowView`, a selfie
  failure retakes only the selfie, a document type the workflow doesn't accept
  returns to the type picker for that document, a document that couldn't be
  read is captured again with the same type, and a liveness ↔ ID mismatch
  explains itself on the liveness retry screen.
- Scores and thresholds are not exposed. `FaceLivenessResult.confidence` is
  `nil` on a failed workflow liveness attempt.

## Drop-in guided flow

`DeepIDVVerificationView` runs the whole identity verification in one view:
document-type select → guided front/back capture → selfie → `verifyIdentity`.
It returns `DeepIDVVerificationResult { identity, antiCheat? }`. It doesn't
include face liveness — for identity verification **plus** liveness, use
[`DeepIDVWorkflowView`](#workflows).

```swift
import DeepIDV
import SwiftUI

struct ContentView: View {
    let client = DeepIDVClient(apiKey: "sk_live_…")
    var body: some View {
        DeepIDVVerificationView(client: client) { result in
            switch result {
            case .success(let outcome):
                print("verified:", outcome.identity.verified)
            case .failure(let error):
                print("failed:", error)
            }
        }
    }
}
```

## Composable views

Assemble your own flow from the individual views, each taking a result
callback:

- **`DocumentTypePicker(onSelect:)`** — the document-type selection step
  (Passport / ID card / Driver's license).
- **`DocumentScannerView(client:documentType:documentCamera:onResult:)`** —
  guided document capture and OCR → `DocumentScanResult`. `documentCamera`
  (optional) overrides `DeepIDVConfig.documentCamera` for this view.
- **`SelfieCaptureView(onResult:)`** — a front-camera selfie capture that
  returns the captured `FileInput` for you to pass to `verifyIdentity`.
- **`CustomFaceLivenessView(client:sessionID:onResult:)`** — the face-liveness
  check → `FaceLivenessResult` (see [Face liveness](#face-liveness)).
- **`AntiCheatCheckView(client:sessionID:deviceFingerprint:onResult:)`** — face
  capture plus the iGaming anti-cheat check (see [iGaming checks](#igaming-checks)).

Document capture is automatic; if it hasn't fired 8 seconds after a document
comes into view (15 seconds into a side at the latest) — glare, low light,
motion — a **manual shutter** appears so the user is never stuck. Two-sided
documents are captured front then back; passports are front-only.

### UIKit interop

Wrap any SDK view in a `UIHostingController`:

```swift
let vc = UIHostingController(
    rootView: DeepIDVVerificationView(client: client) { result in
        // handle the outcome
    }
)
navigationController?.pushViewController(vc, animated: true)
```

## Face liveness

The simplest way to run liveness is a [workflow](#workflows) with a
`FACE_LIVENESS` step.

To run the liveness step on its own, use `CustomFaceLivenessView` with a
workflow session your backend created. The SDK fetches the challenge, runs the
native capture on-device (face movement, optionally with a colored-light
sequence), uploads the frames, and returns the server-scored outcome:

```swift
CustomFaceLivenessView(client: client, sessionID: sessionID) { result in
    switch result {
    case .success(let liveness):
        // A completed-but-not-live check is a SUCCESS with passed == false,
        // not an error.
        print(liveness.status, liveness.confidence ?? 0, liveness.passed)
    case .failure(let error):
        // Camera permission, cancellation, capture, or network failure.
        print("liveness failed:", error)
    }
}
```

- **Pass/fail is computed server-side**: the challenge type and pass threshold
  live in the workflow step's configuration, and the SDK surfaces `passed`
  verbatim.
- No imagery ever comes back to the app — the result is exactly
  `{ status, confidence?, passed }`.
- `FACE_LIVENESS` must be the session's **current** step: the server runs
  workflow steps in order and rejects an out-of-order submission with
  `.conflict`.
- A not-live result offers **Try again** in the view.

### Headless movement liveness

To use your own camera and screens, capture the frames yourself and let
`client.checkMovementLiveness(sessionID:frames:clip:)` upload and score them.
It takes 3–8 frames in capture order and runs the **movement challenge only**;
a step configured for the flashing-colors challenge fails with `.validation`.

1. On each camera frame, call `client.faceProbe(_:)`. Start capturing once
   there's exactly one face, centered (`centerOffset ≤ FaceProbe.centeredMaxOffset`),
   between `FaceProbe.centeredMinWidth` and about `0.40` wide, held for about a
   second. A face that starts closer has no room left to approach.
2. Take the frames **on a timer**, not on proximity: four frames evenly spaced
   over about four seconds, each a third of the window after the previous one,
   while you prompt the user to slowly move closer. Don't capture when
   `widthRatio` crosses thresholds: when proximity jumps between frames,
   several thresholds fire at once, the frames come out nearly identical, and
   the server sees no approach.
3. Optionally, feed every frame of the window to a recorder from
   `client.makeMovementReplayRecorder()` and pass its `finish()` bytes as
   `clip`.

```swift
let probe = client.faceProbe(pixelBuffer)       // every frame
recorder.append(pixelBuffer)                    // every frame while capturing
// … four JPEGs taken ~1.33 s apart …
let result = try await client.checkMovementLiveness(
    sessionID: sessionID,
    frames: jpegs.map { .data($0) },
    clip: await recorder.finish()
)
print(result.passed)
```

The server passes the attempt when the face in the last frames is clearly
larger (about 1.15×) than in the first.

## Re-verify Flow

`client.makeReVerifyView(workflowID:email:onResult:)` returns a view that
re-verifies a returning applicant. Presenting it creates the re-verification,
runs the liveness challenge, uploads the capture, and reports one result:

```swift
client.makeReVerifyView(workflowID: "wf_…", email: user.email) { result in
    switch result {
    case .success(.verified(let reVerificationID, let originalSessionID, let userID)):
        // The applicant is the user of `originalSessionID`.
        print("re-verified:", userID, originalSessionID, reVerificationID)
    case .success(.failed(let reason)):
        // Not re-verified — show your own copy for `reason`.
        print("not re-verified:", reason)
    case .failure(let error):
        // `.cancelled` means it was closed or dismissed before an outcome.
        print("re-verification error:", error.kind)
    }
}
```

- **You name the applicant.** Pass the email of a user in your organization
  who was verified on this workflow before. The view never asks for it. Their
  face is matched against that user's verified sessions; a face that belongs to
  someone else is not re-verified.
- **Enrolment is automatic.** Every session approved on a workflow with
  re-verification enabled is enrolled after approval; nothing in the app
  registers faces.
- **One sitting.** A failed match or liveness check starts a new challenge in
  place, with guidance and the remaining-attempts count. Network and capture
  errors offer **Try again** (re-running only the call that failed) and
  **Close**. The close button (shown while it gets ready and during the face
  check) ends it with `.cancelled`, as does dismissing the view.

**Results.** `onResult` fires exactly once, with one of:

| Result                                                            | Meaning                                                                                                                                                                                                            |
| ----------------------------------------------------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------ |
| `.success(.verified(reVerificationID:originalSessionID:userID:))` | Re-verified: matched to exactly one approved session in your organization under this workflow. `userID` is the user the email resolved to.                                                                         |
| `.success(.failed(reason: .notReVerified))`                       | The user was recognized, but it can't be re-verified for this workflow in your organization. Ends on the first occurrence.                                                                                         |
| `.success(.failed(reason: .attemptsExhausted))`                   | The attempt budget is spent, usually because nobody was recognized. A recognized-but-ineligible user on the **final** allowed attempt is also reported here, because the server doesn't say why an attempt failed. |
| `.success(.failed(reason: .notEligible(_)))`                      | Re-verification can't run at all. Ends immediately with no retry; never fixable by the applicant (reasons below).                                                                                                  |
| `.success(.failed(reason: .expired))`                             | The re-verification expired or had already ended before a decision. Present the view again to start a new one.                                                                                                     |
| `.failure(DeepIDVError)`                                          | An error the applicant closed on the view's error screen, or a blank `email` (kind `.validation`, ends immediately with no screen).                                                                                |
| `.failure(DeepIDVError)`, kind `.cancelled`                       | The close button was tapped, or the view was dismissed, before an outcome.                                                                                                                                         |

`.notEligible(_)` carries one of:

| `NotEligibleReason`      | Meaning                                                                                                                                                                         |
| ------------------------ | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `.notFound`              | The workflow doesn't exist for this API key's organization, or re-verification isn't available to the organization.                                                             |
| `.disabled`              | The workflow is inactive, or re-verification is off on it.                                                                                                                      |
| `.insufficientBalance`   | The organization's balance can't cover the check.                                                                                                                               |
| `.notAuthorized`         | This API key can't use re-verification (for example, a sandbox key).                                                                                                            |
| `.userNotFound`          | No user with this email exists in your organization. The SDK never creates one: check the email you passed.                                                                     |
| `.notPreviouslyVerified` | The user exists, but has no verified session under this workflow to match against. A session approved only moments ago may land here briefly while it is prepared for matching. |

**The view renders nothing once `onResult` fires** — no confirmation or failure
screen, no Done button. Dismiss it and show your own result screen, including
your own copy for each failure reason. `DeepIDVError.message` is a developer
string (it can carry raw server text); don't show it to applicants as-is.

## iGaming checks

Anti-cheat (face dedup + self-exclusion), VPN/proxy/Tor detection, and IP
jurisdiction eligibility are workflow-gated checks against a **verification
session your backend already created** (on a workflow with the `anti-cheat` /
`vpn-detection` / `ip-jurisdiction` step) — the SDK only checks against a
session you supply.

### Headless

```swift
let antiCheat = try await client.checkAntiCheat(
    sessionID: sessionID, image: .fileURL(faceImageURL))
if antiCheat.isDuplicate {
    // this face (or its linked identity) is already known — your policy call
}

let vpn = try await client.checkVPN(sessionID: sessionID, ipAddress: publicIP)
let geo = try await client.checkIPJurisdiction(sessionID: sessionID, ipAddress: publicIP)
```

- **`checkAntiCheat(sessionID:image:deviceFingerprint:)`** — face dedup ("has
  this face already signed up?"), self-exclusion, and multi-accounting linkage;
  enrolls the face on first sight.
- **`checkVPN(sessionID:ipAddress:)`** — VPN / proxy / Tor detection.
- **`checkIPJurisdiction(sessionID:ipAddress:)`** — IP jurisdiction eligibility.

The two IP checks are **headless-only, by design**: they take the IP address as
input, and a phone can't reliably know its own public IP. Supply it from your
backend (or your own IP-resolution call).

### Composable — `AntiCheatCheckView`

`AntiCheatCheckView(client:sessionID:deviceFingerprint:onResult:)` captures a
face photo (with the same camera-permission handling as the other views) and
runs the anti-cheat check, reporting the typed `AntiCheatResult` through
`onResult`.

### Guided flow — `igamingSessionID`

Pass `igamingSessionID:` to `DeepIDVVerificationView` to run the anti-cheat
check between the **selfie** and **verify**. It **reuses the captured selfie** —
no second capture. A `block` action ends the flow as
`DeepIDVError.antiCheatBlocked` (the server has already marked the session
failed); every other verdict rides `DeepIDVVerificationResult.antiCheat` for you
to act on.

### Fail-soft semantics

Both check families are **fail-soft**: bad input, a terminal session, an
unconfigured workflow step, or an internal server error all come back as a
normal success — `verdict == .unavailable` with `action == .allow` — never a
thrown error. The only hard failure is a missing session (`.notFound`). Both
verdict enums decode tolerantly, so a value this SDK version doesn't know yet
folds into `.unknown(raw)` rather than failing.

### Device fingerprints

`checkAntiCheat`'s optional `deviceFingerprint` feeds the backend's
multi-account linkage. Pass the SDK's standardized helper:

```swift
let result = try await client.checkAntiCheat(
    sessionID: sessionID, image: image,
    deviceFingerprint: DeviceFingerprint.current())
```

`DeviceFingerprint.current()` is a random UUID minted once and persisted in
the keychain: stable across app reinstalls, per-device (a backup restored
onto new hardware mints a fresh value), no permissions, and not derived from
hardware or user data. It's a linkage _signal_, not security — a wiped device
starts fresh, and the backend weighs it alongside the face-dedup check. If
you adopt it, declare a collected device ID with the fraud-prevention purpose
in your app's privacy manifest. The SDK never attaches it automatically.

## Results & confidence scales

`scanDocument` returns a `DocumentScanResult` (OCR fields + the uploaded image
keys); `verifyIdentity` returns an `IdentityVerifyResult` (`verified`, the OCR
`document`, `faceDetection`, `faceMatch`, and `overallConfidence`, plus the image
keys). The liveness APIs return a `FaceLivenessResult` (`status`, optional
`confidence`, server-computed `passed`), and `DeepIDVVerificationView` returns a
`DeepIDVVerificationResult` — the `identity` result and the optional `antiCheat`
result (`nil` when the flow ran without an `igamingSessionID`).

`checkAntiCheat` returns an `AntiCheatResult` (`verdict` — `.duplicate` /
`.unique` / `.unavailable` / `.selfExclusion` / `.unknown(raw)` — plus the
policy `action`, with `isDuplicate` and `isBlocked` convenience flags).
`checkVPN` and `checkIPJurisdiction` both return an `IPCheckResult` (`verdict` —
`.hit` / `.clear` / `.unavailable` / `.unknown(raw)` — a raw `action` string,
free-form `evidence`, and an optional `escalation` when the workflow routes a
hit to manual handling instead of an outright block).

**Confidence scales differ by endpoint and are preserved as-is** (the SDK never
rescales): `DocumentScanResult.confidence` is **0–1**, while every confidence on
`IdentityVerifyResult` (document, face detection, face match, overall) and
`FaceLivenessResult.confidence` is **0–100**. Each field documents its scale
inline.

## Errors

Everything throwable is the single value type `DeepIDVError`, with a `Kind`
that can grow in future releases. Every public enum in the SDK is
non-exhaustive: a `switch` over one must end in `@unknown default`, or it won't
compile in Swift 6 mode (a warning in Swift 5 mode).

```swift
switch error.kind {
case .cancelled: break
case .network, .timeout: retryLater()
@unknown default: report(error)
}
```

The kinds are:

- HTTP/transport: `.authentication`, `.authorization`, `.notFound`, `.validation`,
  `.insufficientFunds`, `.rateLimit`, `.serviceUnavailable`, `.api`, `.network`,
  `.timeout`, `.conflict`.
- Capture: `.cameraPermissionDenied`, `.cancelled`, `.captureFailed`.
- iGaming: `.antiCheatBlocked` — the guided flow's anti-cheat step returned
  `action == "block"`, ending the flow. Only the guided flow produces this; the
  headless `checkAntiCheat` surfaces a block as a normal `AntiCheatResult`.

**`apiCode`.** When the server refuses a request it also says why in a
machine-readable code, exposed as `DeepIDVError.apiCode` (`APIErrorCode?`) —
for example `.sessionTerminal`, `.sessionAlreadyStarted`, `.stepOutOfOrder`,
`.invalidMedia`, `.insufficientFunds`. It is `nil` for transport, capture and
other SDK-originated errors, and when the server sends no code. `kind` tells
you the class of error; `apiCode` tells you the exact cause.

429 and 5xx responses are retried with exponential backoff (`maxRetries`);
capture errors are never retried. API keys are redacted everywhere — the full
key is never logged or serialized.

## Theming

Style the SDK's screens with your brand by applying `.deepIDVAppearance(_:)` to
any SDK view; it reaches every screen that view shows:

```swift
DeepIDVWorkflowView(client: client, sessionID: sessionID) { result in /* … */ }
    .deepIDVAppearance(DeepIDVAppearance(
        accentColor: .indigo,
        fontFamily: "Avenir Next",   // must be registered by your app (UIAppFonts)
        cornerRadius: 8
    ))
```

Every option is optional: `accentColor`, `successColor`, `warningColor`,
`errorColor`, `fontFamily`, `headingFontFamily`, `cornerRadius` and
`colorScheme`. Text on a color you set turns black or white, whichever reads.
The camera screens are always dark, and the document frame keeps its ID-card
shape.

## Languages

The screens are in English, Spanish and French. By default they follow the
device (the first of the user's preferred languages the SDK has, or English),
even when your app lists only English. Set `DeepIDVConfig.language`
(`.english`, `.spanish`, `.french`) to match an app with its own language
setting. The language applies to the whole app: the client created last wins.

## Proxying through your backend

Don't ship your deepidv API key in the app. Point `baseURL` at your own
backend and pass your app's own user token as `apiKey`; the SDK sends it as
`x-api-key` and appends paths such as `/v1/sessions/{id}/workflow` to
`baseURL`. Your backend checks the user, adds your deepidv key and forwards
the request. Uploads go straight to presigned URLs. Forward
`POST /v1/sessions/{id}/id-capture/detect` too, or document recognition turns
itself off and capture falls back to on-device checks.

## Development

The package is iOS-only, so build and test against an iOS simulator:

```sh
xcodebuild test -scheme DeepIDV \
  -destination 'platform=iOS Simulator,name=iPhone 17'
```

House style is enforced by
[`swift-format`](https://github.com/swiftlang/swift-format) using the repo
`.swift-format` config (100-column lines, 4-space indentation):

```sh
swift format --in-place --recursive Sources Tests
```

## License

The deepidv iOS SDK is available under the [MIT License](LICENSE).
