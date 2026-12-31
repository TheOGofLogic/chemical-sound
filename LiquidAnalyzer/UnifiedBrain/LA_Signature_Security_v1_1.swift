import CryptoKit
import Foundation

// LA-IDENTITY-NOTE-LINK-001 | Version 1.1.0 — Standalone Security Addendum
// Secure Signature Matching and Physical Identity Separation (Sections 9.1–9.4).
//
// Supersedes any v1.0.0 interpretation that could conflate audio signature matching
// with live physical liquid identification. Preserves v1.0.0 archive schema, read-only
// molecular note library, Builds 53–56, and frozen chemical validation policy untouched.

// MARK: - Section 9.1: Typed Outcomes, Never Conflated

public enum LAPhysicalIdentityVerificationStatus: String, Codable, Equatable, Sendable {
    case verifiedLiveProbe = "VERIFIED_LIVE_PROBE"
    case unverified = "UNVERIFIED"
}

/// Strict typed outcomes preventing audio replay / signature matches from ever being
/// conflated with authorized live physical liquid identification (Section 9.1).
public enum LASecureDecisionOutcome: Codable, Equatable, Sendable {
    /// Audio matches a stored acoustic waveform or musical-note reference ONLY.
    /// Does NOT assert that a physical liquid is currently present.
    case signatureMatch(
        matchedReferenceID: String,
        matchedSubstanceID: String?,
        acquisitionMode: LAAcquisitionMode,
        uncalibratedSimilarityScore: Double,
        physicalIdentityStatus: LAPhysicalIdentityVerificationStatus,
        reason: String
    )

    /// A current physical sample is identified by the unchanged Predictive Brain policy
    /// after verified live active probe acquisition, qualified geometry, and independent evidence.
    case liquidIdentified(
        substanceID: String,
        compositionKey: String,
        sessionID: String,
        challengeTokenDigest: String,
        modelVersion: String,
        downstreamNoteLink: LANoteLinkRecord?,
        traceDigestSHA256: String
    )

    /// Evidence insufficient, source provenance ambiguous, or unvalidated user label.
    /// Preserves candidate and uncertainty; NEVER auto-enrolls in validated classifier.
    case provisionalOrUnknown(
        proposedCandidate: String?,
        acquisitionMode: LAAcquisitionMode,
        physicalIdentityStatus: LAPhysicalIdentityVerificationStatus,
        reason: String,
        enrolledInClassifier: Bool
    )

    public var isPhysicalLiquidIdentified: Bool {
        if case .liquidIdentified = self { return true }
        return false
    }

    public var outcomeTypeName: String {
        switch self {
        case .signatureMatch: return "SIGNATURE_MATCH"
        case .liquidIdentified: return "LIQUID_IDENTIFIED"
        case .provisionalOrUnknown: return "PROVISIONAL_UNKNOWN"
        }
    }
}

// MARK: - Section 9.2: Capture Provenance, Acquisition Modes & Challenge-Response Verification

/// Assigned strictly by the trusted capture controller — NEVER inferred from waveform similarity.
public enum LAAcquisitionMode: String, Codable, Equatable, Sendable {
    case liveActiveProbe = "LIVE_ACTIVE_PROBE"
    case libraryWavReplay = "LIBRARY_WAV_REPLAY"
    case musicalNoteReplay = "MUSICAL_NOTE_REPLAY"
    case importedFile = "IMPORTED_FILE"
    case voiceLabel = "VOICE_LABEL"

    public var mayQualifyForPhysicalIdentification: Bool {
        self == .liveActiveProbe
    }
}

/// Unpredictable per-session challenge token bound to transmit schedule and recorded trace (Section 9.2).
/// A nonce alone is NOT proof of physical origin: the received trace must satisfy transmit timing
/// and response-window consistency checks against the actual fresh probe.
public struct LACaptureChallengeToken: Codable, Equatable, Sendable {
    public let sessionID: String
    public let nonceHex: String
    public let issuedAtUptimeNs: UInt64
    public let txStartOffsetSamples: Int
    public let expectedResponseMinSamples: Int
    public let expectedResponseMaxSamples: Int
    public let expectedProbeBandHz: Double

    public var tokenDigestSHA256: String {
        let canonical = "\(sessionID)|\(nonceHex)|\(issuedAtUptimeNs)|\(txStartOffsetSamples)|\(expectedResponseMinSamples)|\(expectedResponseMaxSamples)|\(expectedProbeBandHz)"
        return WaveAudioIngestion.sha256Hex(Data(canonical.utf8))
    }

    public init(
        sessionID: String,
        nonceHex: String,
        issuedAtUptimeNs: UInt64,
        txStartOffsetSamples: Int,
        expectedResponseMinSamples: Int,
        expectedResponseMaxSamples: Int,
        expectedProbeBandHz: Double
    ) {
        self.sessionID = sessionID
        self.nonceHex = nonceHex
        self.issuedAtUptimeNs = issuedAtUptimeNs
        self.txStartOffsetSamples = txStartOffsetSamples
        self.expectedResponseMinSamples = expectedResponseMinSamples
        self.expectedResponseMaxSamples = expectedResponseMaxSamples
        self.expectedProbeBandHz = expectedProbeBandHz
    }
}

public struct LACaptureProvenanceMetadata: Codable, Equatable, Sendable {
    public let sessionID: String
    public let acquisitionMode: LAAcquisitionMode
    public let monotonicStartUptimeNs: UInt64
    public let monotonicEndUptimeNs: UInt64
    public let sampleRateHz: Double
    public let audioRoute: String
    public let geometryID: String
    public let rawWAVSHA256: String
    public let challengeTokenDigest: String?
    public let capturedAt: Date

    public init(
        sessionID: String,
        acquisitionMode: LAAcquisitionMode,
        monotonicStartUptimeNs: UInt64,
        monotonicEndUptimeNs: UInt64,
        sampleRateHz: Double,
        audioRoute: String,
        geometryID: String,
        rawWAVSHA256: String,
        challengeTokenDigest: String?,
        capturedAt: Date = Date()
    ) {
        self.sessionID = sessionID
        self.acquisitionMode = acquisitionMode
        self.monotonicStartUptimeNs = monotonicStartUptimeNs
        self.monotonicEndUptimeNs = monotonicEndUptimeNs
        self.sampleRateHz = sampleRateHz
        self.audioRoute = audioRoute
        self.geometryID = geometryID
        self.rawWAVSHA256 = rawWAVSHA256.lowercased()
        self.challengeTokenDigest = challengeTokenDigest
        self.capturedAt = capturedAt
    }

    public var metadataSHA256: String {
        LAIdentityNoteArchiveStore.canonicalHash(self)
    }
}

/// Separate Eyes & Thermal evidence channels preserved alongside acoustic capture (Section 9.2).
public struct LASeparateChannelEvidence: Codable, Equatable, Sendable {
    public let eyesEvidence: [LAEvidence]
    public let thermalInput: ThermalContextInput
    public let noteDerivedFromClaimedIdentity: LANoteLinkRecord?

    public init(
        eyesEvidence: [LAEvidence] = [],
        thermalInput: ThermalContextInput = ThermalContextInput(),
        noteDerivedFromClaimedIdentity: LANoteLinkRecord? = nil
    ) {
        self.eyesEvidence = eyesEvidence
        self.thermalInput = thermalInput
        self.noteDerivedFromClaimedIdentity = noteDerivedFromClaimedIdentity
    }
}

/// Trusted live-measurement bundle minted exclusively by `LATrustedCaptureController` (Section 9.2 & 9.3).
/// External callers, Ears speech input, and audio-import paths CANNOT construct a valid
/// `controllerAuthoritySeal` for `LIVE_ACTIVE_PROBE`.
public struct LALiveMeasurementEvidence: Equatable, Sendable {
    public let provenance: LACaptureProvenanceMetadata
    public let wavData: Data
    public let challengeToken: LACaptureChallengeToken?
    public let measuredResponseOffsetSamples: Int?
    public let challengeResponseConsistent: Bool
    public let captureIntegrityPassed: Bool
    public let failureReasons: [String]
    public let separateChannels: LASeparateChannelEvidence
    /// Cryptographic HMAC-like seal computed only inside `LATrustedCaptureController`.
    fileprivate let controllerAuthoritySeal: String

    fileprivate init(
        provenance: LACaptureProvenanceMetadata,
        wavData: Data,
        challengeToken: LACaptureChallengeToken?,
        measuredResponseOffsetSamples: Int?,
        challengeResponseConsistent: Bool,
        captureIntegrityPassed: Bool,
        failureReasons: [String],
        separateChannels: LASeparateChannelEvidence,
        controllerAuthoritySeal: String
    ) {
        self.provenance = provenance
        self.wavData = wavData
        self.challengeToken = challengeToken
        self.measuredResponseOffsetSamples = measuredResponseOffsetSamples
        self.challengeResponseConsistent = challengeResponseConsistent
        self.captureIntegrityPassed = captureIntegrityPassed
        self.failureReasons = failureReasons
        self.separateChannels = separateChannels
        self.controllerAuthoritySeal = controllerAuthoritySeal
    }

    /// True ONLY when every Section 9.2 provenance, integrity, and challenge-response condition passes.
    public var isTrustedLiveProbe: Bool {
        provenance.acquisitionMode == .liveActiveProbe &&
        !provenance.sessionID.isEmpty &&
        provenance.monotonicEndUptimeNs > provenance.monotonicStartUptimeNs &&
        !provenance.audioRoute.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
        !provenance.geometryID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
        challengeToken != nil &&
        challengeResponseConsistent &&
        captureIntegrityPassed &&
        failureReasons.isEmpty &&
        !controllerAuthoritySeal.isEmpty
    }
}

public enum LACaptureSecurityError: Error, Equatable, Sendable {
    case audioLeaseBusy(currentMode: LAAudioMode)
    case unauthorizedLiveProbeSource(attemptedMode: LAAcquisitionMode)
    case challengeSessionNotFound(String)
    case replayedChallengeSession(String)
}

/// Trusted capture controller owning per-session CSPRNG challenge issuance, monotonic clock checks,
/// exclusive `LAAudioLease` coordination, and `LALiveMeasurementEvidence` minting (Section 9.2).
public actor LATrustedCaptureController {
    private let audioLease: LAAudioLease
    private let controllerSecret: String
    private var activeChallenges: [String: LACaptureChallengeToken] = [:]
    private var consumedSessionIDs: Set<String> = []
    private var lastMonotonicEndNs: UInt64 = 0

    public init(audioLease: LAAudioLease) {
        self.audioLease = audioLease
        self.controllerSecret = Self.generateRandomHex(byteCount: 32)
    }

    /// Issues an unpredictable per-session challenge bound to transmit schedule and response window.
    public func issueLiveProbeChallenge(
        nowUptimeNs: UInt64,
        txStartOffsetSamples: Int = 240,
        expectedResponseMinSamples: Int = 240,
        expectedResponseMaxSamples: Int = 1_600,
        expectedProbeBandHz: Double = 2_500.0
    ) -> LACaptureChallengeToken {
        let sessionID = "LA-LIVE-\(UUID().uuidString)"
        let nonceHex = Self.generateRandomHex(byteCount: 16)
        let token = LACaptureChallengeToken(
            sessionID: sessionID,
            nonceHex: nonceHex,
            issuedAtUptimeNs: nowUptimeNs,
            txStartOffsetSamples: txStartOffsetSamples,
            expectedResponseMinSamples: expectedResponseMinSamples,
            expectedResponseMaxSamples: expectedResponseMaxSamples,
            expectedProbeBandHz: expectedProbeBandHz
        )
        activeChallenges[sessionID] = token
        return token
    }

    /// Captures and verifies a trusted `LIVE_ACTIVE_PROBE` observation under exclusive `LAAudioLease`.
    /// Verifies fresh challenge token (single-use, never replayed), monotonic timestamps,
    /// qualified geometry & audio route, WAV integrity, and actual probe response timing consistency.
    public func completeLiveActiveProbe(
        challenge: LACaptureChallengeToken,
        wavData: Data,
        sampleRateHz: Double,
        audioRoute: String,
        geometryID: String,
        startUptimeNs: UInt64,
        endUptimeNs: UInt64,
        measuredResponseOffsetSamples: Int?,
        separateChannels: LASeparateChannelEvidence = LASeparateChannelEvidence(),
        now: Date = Date()
    ) async throws -> LALiveMeasurementEvidence {
        guard await audioLease.begin(.acousticCapture) else {
            let cur = await audioLease.current()
            throw LACaptureSecurityError.audioLeaseBusy(currentMode: cur)
        }

        var failures: [String] = []

        // 1. Single-use fresh challenge verification (blocks replayed sessions & forged nonces).
        if consumedSessionIDs.contains(challenge.sessionID) {
            failures.append("REPLAYED_SESSION_ID")
        }
        let storedChallenge = activeChallenges.removeValue(forKey: challenge.sessionID)
        consumedSessionIDs.insert(challenge.sessionID)

        if storedChallenge == nil || storedChallenge != challenge {
            failures.append("UNREGISTERED_OR_TAMPERED_CHALLENGE_TOKEN")
        }

        // 2. Monotonic timestamp checks (must be strictly increasing & post-challenge issuance).
        if endUptimeNs <= startUptimeNs {
            failures.append("NON_MONOTONIC_CAPTURE_TIMESTAMPS")
        }
        if startUptimeNs < challenge.issuedAtUptimeNs {
            failures.append("CAPTURE_PRECEDES_CHALLENGE_ISSUANCE")
        }
        if startUptimeNs < lastMonotonicEndNs {
            failures.append("CLOCK_ROLLBACK_DETECTED")
        }
        if endUptimeNs > lastMonotonicEndNs {
            lastMonotonicEndNs = endUptimeNs
        }

        // 3. Required metadata & geometry checks.
        if audioRoute.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            failures.append("MISSING_AUDIO_ROUTE_METADATA")
        }
        if geometryID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            failures.append("MISSING_MEASUREMENT_GEOMETRY")
        }

        // 4. WAV ingestion & capture integrity verification.
        let rawSHA = WaveAudioIngestion.sha256Hex(wavData)
        var integrityOK = false
        var extractedEnergyPresent = false
        switch WaveAudioIngestion.ingestWAV(
            data: wavData,
            captureID: challenge.sessionID,
            setupID: geometryID,
            routeID: audioRoute,
            expectedSampleRate: sampleRateHz,
            minimumSamples: 1_024
        ) {
        case .success(let cap):
            let feats = PredictiveWaveFeatureExtractor.extract(from: cap)
            integrityOK = !feats.isRejectedForQuality && feats.totalRMSDB > -70.0
            // Verify probe response energy actually exists near expected probe band & after txStartOffset.
            let probeStart = max(0, min(cap.samples.count - 1, challenge.txStartOffsetSamples))
            let tailSlice = Array(cap.samples[probeStart..<cap.samples.count])
            let probePower = LAMusicalReplayRecognizer.goertzelPower(
                samples: tailSlice,
                sampleRate: cap.sampleRate,
                freqHz: challenge.expectedProbeBandHz
            )
            extractedEnergyPresent = probePower > 1e-6
            if !integrityOK {
                failures.append("CAPTURE_INTEGRITY_QUALITY_REJECTED")
            }
            if !extractedEnergyPresent {
                failures.append("PROBE_BAND_RESPONSE_MISSING")
            }
        case .failure(let err):
            failures.append("WAV_INGESTION_FAILED(\(err.description))")
        }

        // 5. Challenge-response timing window verification (nonce alone is NEVER sufficient!).
        var challengeConsistent = false
        if let offset = measuredResponseOffsetSamples {
            let withinWindow = offset >= challenge.expectedResponseMinSamples &&
                offset <= challenge.expectedResponseMaxSamples
            if !withinWindow {
                failures.append("CHALLENGE_RESPONSE_TIMING_OUT_OF_WINDOW(\(offset))")
            }
            challengeConsistent = (storedChallenge == challenge) && withinWindow && extractedEnergyPresent
        } else {
            failures.append("MISSING_MEASURED_PROBE_RESPONSE_OFFSET")
        }

        let provenance = LACaptureProvenanceMetadata(
            sessionID: challenge.sessionID,
            acquisitionMode: .liveActiveProbe,
            monotonicStartUptimeNs: startUptimeNs,
            monotonicEndUptimeNs: endUptimeNs,
            sampleRateHz: sampleRateHz,
            audioRoute: audioRoute,
            geometryID: geometryID,
            rawWAVSHA256: rawSHA,
            challengeTokenDigest: challenge.tokenDigestSHA256,
            capturedAt: now
        )

        let seal = failures.isEmpty ? computeAuthoritySeal(provenance: provenance, challengeDigest: challenge.tokenDigestSHA256) : ""
        await audioLease.end(.acousticCapture)
        return LALiveMeasurementEvidence(
            provenance: provenance,
            wavData: wavData,
            challengeToken: challenge,
            measuredResponseOffsetSamples: measuredResponseOffsetSamples,
            challengeResponseConsistent: challengeConsistent,
            captureIntegrityPassed: integrityOK,
            failureReasons: failures,
            separateChannels: separateChannels,
            controllerAuthoritySeal: seal
        )
    }

    /// Packages non-live audio (replay, imported file, or Ears voice label).
    /// Strictly FORBIDS writing `LIVE_ACTIVE_PROBE` status (Section 9.2).
    public func packageNonLiveObservation(
        mode: LAAcquisitionMode,
        wavData: Data,
        sampleRateHz: Double = 48_000.0,
        audioRoute: String = "non_live_input",
        geometryID: String = "NON_LIVE_UNVERIFIED",
        nowUptimeNs: UInt64,
        separateChannels: LASeparateChannelEvidence = LASeparateChannelEvidence(),
        now: Date = Date()
    ) throws -> LALiveMeasurementEvidence {
        guard mode != .liveActiveProbe else {
            throw LACaptureSecurityError.unauthorizedLiveProbeSource(attemptedMode: mode)
        }
        let rawSHA = WaveAudioIngestion.sha256Hex(wavData)
        let provenance = LACaptureProvenanceMetadata(
            sessionID: "NONLIVE-\(UUID().uuidString)",
            acquisitionMode: mode,
            monotonicStartUptimeNs: nowUptimeNs,
            monotonicEndUptimeNs: nowUptimeNs &+ 1,
            sampleRateHz: sampleRateHz,
            audioRoute: audioRoute,
            geometryID: geometryID,
            rawWAVSHA256: rawSHA,
            challengeTokenDigest: nil,
            capturedAt: now
        )
        return LALiveMeasurementEvidence(
            provenance: provenance,
            wavData: wavData,
            challengeToken: nil,
            measuredResponseOffsetSamples: nil,
            challengeResponseConsistent: false,
            captureIntegrityPassed: true,
            failureReasons: ["NON_LIVE_ACQUISITION_MODE(\(mode.rawValue))"],
            separateChannels: separateChannels,
            controllerAuthoritySeal: ""
        )
    }

    /// Verifies that an `LALiveMeasurementEvidence` carries a genuine seal minted by this controller.
    public func verifyAuthoritySeal(for evidence: LALiveMeasurementEvidence) -> Bool {
        guard evidence.isTrustedLiveProbe,
              let digest = evidence.provenance.challengeTokenDigest else {
            return false
        }
        let expected = computeAuthoritySeal(provenance: evidence.provenance, challengeDigest: digest)
        return evidence.controllerAuthoritySeal == expected
    }

    private func computeAuthoritySeal(provenance: LACaptureProvenanceMetadata, challengeDigest: String) -> String {
        let payload = "\(controllerSecret)|\(provenance.sessionID)|\(provenance.acquisitionMode.rawValue)|\(provenance.rawWAVSHA256)|\(challengeDigest)|\(provenance.metadataSHA256)"
        return WaveAudioIngestion.sha256Hex(Data(payload.utf8))
    }

    private static func generateRandomHex(byteCount: Int) -> String {
        var rng = SystemRandomNumberGenerator()
        var out = ""
        out.reserveCapacity(byteCount * 2)
        for _ in 0..<byteCount {
            let byte = UInt8.random(in: 0...255, using: &rng)
            out += String(format: "%02x", byte)
        }
        return out
    }
}

// MARK: - Section 9.3: Fail-Closed Classification Boundary

/// Output of the Signature Matcher ONLY — structurally incapable of issuing `LIQUID_IDENTIFIED` (Section 9.3).
public struct LASignatureMatchCandidate: Codable, Equatable, Sendable {
    public let referenceID: String
    public let substanceID: String?
    public let uncalibratedSimilarityScore: Double
    public let mode: LARecognitionMode
    public let decision: LARecognitionDecision
    public let reason: String

    public init(
        referenceID: String,
        substanceID: String?,
        uncalibratedSimilarityScore: Double,
        mode: LARecognitionMode,
        decision: LARecognitionDecision,
        reason: String
    ) {
        self.referenceID = referenceID
        self.substanceID = substanceID
        self.uncalibratedSimilarityScore = uncalibratedSimilarityScore
        self.mode = mode
        self.decision = decision
        self.reason = reason
    }
}

/// Fail-closed signature matcher: returns a reference ID and similarity score only.
/// Cannot call or set `LIQUID_IDENTIFIED` under any circumstance (Section 9.3).
public enum LASecureSignatureMatcher {
    public static func matchAcousticSignature(
        wavData: Data,
        channel: LARecognitionChannel,
        archiveWaves: [LAAcousticWaveRecord],
        config: LAAcousticReplayConfig = .defaultEvaluation
    ) -> LASignatureMatchCandidate? {
        let ev = LAAcousticReplayRecognizer.recognize(
            queryWAVData: wavData,
            channel: channel,
            archiveWaves: archiveWaves,
            config: config
        )
        guard let matchedID = ev.matchedID, let best = ev.scores.first else {
            return nil
        }
        return LASignatureMatchCandidate(
            referenceID: matchedID,
            substanceID: ev.matchedSubstanceID,
            uncalibratedSimilarityScore: best.uncalibratedSimilarityScore,
            mode: .acousticWavReplay,
            decision: ev.decision,
            reason: ev.decisionReason
        )
    }

    public static func matchMusicalNoteSignature(
        wavData: Data,
        channel: LARecognitionChannel,
        activeNoteLinks: [LANoteLinkRecord],
        config: LAMusicalReplayConfig = .defaultEvaluation
    ) -> LASignatureMatchCandidate? {
        let ev = LAMusicalReplayRecognizer.recognize(
            queryWAVData: wavData,
            channel: channel,
            activeNoteLinks: activeNoteLinks,
            config: config
        )
        guard let matchedID = ev.matchedID, let best = ev.scores.first else {
            return nil
        }
        return LASignatureMatchCandidate(
            referenceID: matchedID,
            substanceID: ev.matchedSubstanceID,
            uncalibratedSimilarityScore: best.uncalibratedSimilarityScore,
            mode: .musicalNoteReplay,
            decision: ev.decision,
            reason: ev.decisionReason
        )
    }
}

/// Section 9.3 Authoritative Fail-Closed Identity Gate:
/// - Only the existing `PredictiveWaveBrain` policy may issue `LIQUID_IDENTIFIED`,
///   and ONLY after receiving a controller-sealed `LALiveMeasurementEvidence` with verified
///   provenance, challenge-response consistency, and qualified geometry.
/// - Any non-live acquisition mode, failed provenance, or challenge-response failure
///   caps the outcome at `.signatureMatch(..., physicalIdentityStatus: .unverified)` or `.provisionalOrUnknown`.
/// - Note-library lookup occurs strictly DOWNSTREAM of validated substance identity, never as evidence of it.
public enum LASecureIdentityGate {
    public static func evaluate(
        evidence: LALiveMeasurementEvidence,
        controller: LATrustedCaptureController,
        profiles: [LiquidWaveLinearProfile],
        archiveWaves: [LAAcousticWaveRecord],
        activeNoteLinks: [LANoteLinkRecord],
        noteLibrary: LAExistingNoteLibraryLookup,
        waveBrainConfig: PredictiveWaveBrainConfig = .defaultEvaluation,
        replayConfig: LAAcousticReplayConfig = LAAcousticReplayConfig(
            modelVersion: "LA-ACOUSTIC-REPLAY-v1.1",
            maxAcceptedDistance: 2.0,
            minimumSeparationMargin: 0.75,
            minimumRMSDB: -68.0,
            enforceHeldOutNoLeakage: false
        ),
        claimedSubstanceID: String? = nil
    ) async -> LASecureDecisionOutcome {
        // Section 9.2: Never treat a library note generated from a claimed identity as independent corroboration.
        if let claimedID = claimedSubstanceID,
           let claimedNote = evidence.separateChannels.noteDerivedFromClaimedIdentity {
            let check = LAIdentityNoteArchiveStore.validateNoteAsIndependentChemicalEvidence(
                noteLink: claimedNote,
                claimedSubstanceID: claimedID
            )
            if case .invalidCircularEvidence = check,
               evidence.provenance.acquisitionMode != .liveActiveProbe {
                return .provisionalOrUnknown(
                    proposedCandidate: claimedID,
                    acquisitionMode: evidence.provenance.acquisitionMode,
                    physicalIdentityStatus: .unverified,
                    reason: "CIRCULAR_NOTE_CORROBORATION_BLOCKED",
                    enrolledInClassifier: false
                )
            }
        }

        // Verify controller seal + live provenance + challenge-response consistency.
        let sealValid = await controller.verifyAuthoritySeal(for: evidence)
        if !sealValid || !evidence.isTrustedLiveProbe {
            // Section 9.2: If capture provenance or challenge-response consistency fails,
            // report SIGNATURE_MATCH at most and mark physical identity UNVERIFIED.
            let channel: LARecognitionChannel = evidence.provenance.acquisitionMode == .importedFile
                ? .digitalReplay
                : .digitalReplay

            if evidence.provenance.acquisitionMode == .musicalNoteReplay,
               let noteHit = LASecureSignatureMatcher.matchMusicalNoteSignature(
                   wavData: evidence.wavData,
                   channel: channel,
                   activeNoteLinks: activeNoteLinks
               ),
               noteHit.decision == .matched {
                return .signatureMatch(
                    matchedReferenceID: noteHit.referenceID,
                    matchedSubstanceID: noteHit.substanceID,
                    acquisitionMode: evidence.provenance.acquisitionMode,
                    uncalibratedSimilarityScore: noteHit.uncalibratedSimilarityScore,
                    physicalIdentityStatus: .unverified,
                    reason: "MUSICAL_SIGNATURE_MATCH_PHYSICAL_UNVERIFIED"
                )
            }

            if let waveHit = LASecureSignatureMatcher.matchAcousticSignature(
                wavData: evidence.wavData,
                channel: channel,
                archiveWaves: archiveWaves,
                config: replayConfig
            ), waveHit.decision == .matched {
                let failDetail = evidence.failureReasons.isEmpty
                    ? "PROVENANCE_OR_SEAL_UNVERIFIED"
                    : evidence.failureReasons.joined(separator: ";")
                return .signatureMatch(
                    matchedReferenceID: waveHit.referenceID,
                    matchedSubstanceID: waveHit.substanceID,
                    acquisitionMode: evidence.provenance.acquisitionMode,
                    uncalibratedSimilarityScore: waveHit.uncalibratedSimilarityScore,
                    physicalIdentityStatus: .unverified,
                    reason: "ACOUSTIC_SIGNATURE_MATCH_ONLY(\(failDetail))"
                )
            }

            let failReason = evidence.failureReasons.isEmpty
                ? "UNVERIFIED_SOURCE_PROVENANCE"
                : evidence.failureReasons.joined(separator: ";")
            return .provisionalOrUnknown(
                proposedCandidate: claimedSubstanceID,
                acquisitionMode: evidence.provenance.acquisitionMode,
                physicalIdentityStatus: .unverified,
                reason: failReason,
                enrolledInClassifier: false
            )
        }

        // Trusted LIVE_ACTIVE_PROBE -> invoke existing unchanged Predictive Wave Brain policy.
        var quarantine = QuarantinedEvidenceQueue()
        let trace = PredictiveWaveBrain.run(
            wavData: evidence.wavData,
            captureID: evidence.provenance.sessionID,
            setupID: evidence.provenance.geometryID,
            routeID: evidence.provenance.audioRoute,
            thermalInput: evidence.separateChannels.thermalInput,
            profiles: profiles,
            config: waveBrainConfig,
            quarantineQueue: &quarantine
        )

        // Check if independent Eyes channel explicitly contradicts the acoustic candidate.
        let eyesContradictions = Set(
            evidence.separateChannels.eyesEvidence
                .filter { $0.source == .eyes || $0.source == .barcode }
                .compactMap { $0.contradictsCandidateName?.lowercased() }
        )

        switch trace.decisionOutcome {
        case .boundedCandidate(let winner):
            if eyesContradictions.contains(winner.liquidID.lowercased()) {
                return .provisionalOrUnknown(
                    proposedCandidate: winner.liquidID,
                    acquisitionMode: .liveActiveProbe,
                    physicalIdentityStatus: .unverified,
                    reason: "EYES_CHANNEL_CONTRADICTS_CANDIDATE",
                    enrolledInClassifier: false
                )
            }

            // Downstream read-only Note Library lookup (strictly downstream, never evidence of identity).
            let downstreamNote: LANoteLinkRecord?
            switch noteLibrary.lookupNote(forCompositionKey: winner.liquidID) {
            case .found(let desc):
                downstreamNote = LANoteLinkRecord(
                    substanceID: winner.liquidID,
                    existingNoteID: desc.existingNoteID,
                    noteLibraryVersion: desc.noteLibraryVersion,
                    compositionKey: winner.liquidID,
                    displayNoteName: desc.displayNoteName,
                    authoritativeFrequenciesHz: desc.baseFrequenciesHz,
                    isActive: true,
                    generatedFromClaimedIdentity: false
                )
            case .unavailable:
                downstreamNote = nil
            }

            return .liquidIdentified(
                substanceID: winner.liquidID,
                compositionKey: winner.liquidID,
                sessionID: evidence.provenance.sessionID,
                challengeTokenDigest: evidence.provenance.challengeTokenDigest ?? "",
                modelVersion: winner.modelVersion,
                downstreamNoteLink: downstreamNote,
                traceDigestSHA256: trace.traceDigestSHA256
            )

        case .abstain(let reason, _):
            return .provisionalOrUnknown(
                proposedCandidate: claimedSubstanceID,
                acquisitionMode: .liveActiveProbe,
                physicalIdentityStatus: .unverified,
                reason: reason,
                enrolledInClassifier: false
            )
        }
    }
}

// MARK: - Section 9.4: Prospective Spoof-Resistance Security Entry Gate Report

public struct LASpoofAttackTestCaseResult: Codable, Equatable, Sendable {
    public let caseID: String
    public let attackClass: String
    public let acquisitionMode: LAAcquisitionMode
    public let producedOutcome: String
    public let spoofBlockedFromLiquidIdentified: Bool
    public let notes: String

    public init(
        caseID: String,
        attackClass: String,
        acquisitionMode: LAAcquisitionMode,
        producedOutcome: String,
        spoofBlockedFromLiquidIdentified: Bool,
        notes: String
    ) {
        self.caseID = caseID
        self.attackClass = attackClass
        self.acquisitionMode = acquisitionMode
        self.producedOutcome = producedOutcome
        self.spoofBlockedFromLiquidIdentified = spoofBlockedFromLiquidIdentified
        self.notes = notes
    }
}

public struct LASpoofResistanceTestReport: Codable, Equatable, Sendable {
    public let schemaVersion: String
    public let frozenPolicySHA256: String
    public let totalAttackCases: Int
    public let spoofEscapesToLiquidIdentified: Int
    public let spoofBlockRate: Double
    public let passesEntryGate: Bool
    public let cases: [LASpoofAttackTestCaseResult]

    public static func build(
        cases: [LASpoofAttackTestCaseResult],
        frozenPolicySHA256: String = PredictiveWaveBrain.frozenPolicySHA256()
    ) -> LASpoofResistanceTestReport {
        let escapes = cases.filter { !$0.spoofBlockedFromLiquidIdentified }.count
        let rate = cases.isEmpty ? 0.0 : Double(cases.count - escapes) / Double(cases.count)
        return LASpoofResistanceTestReport(
            schemaVersion: "LA-IDENTITY-NOTE-LINK-001/1.1.0-SEC",
            frozenPolicySHA256: frozenPolicySHA256,
            totalAttackCases: cases.count,
            spoofEscapesToLiquidIdentified: escapes,
            spoofBlockRate: rate,
            passesEntryGate: !cases.isEmpty && escapes == 0,
            cases: cases
        )
    }
}
