import CryptoKit
import Foundation

// LA-IDENTITY-NOTE-LINK-001 (v1.1.0) & LA-SECURE-SENSOR-001 (Test Matrix v1.0.0)
// Secure Signature Matching, Musical Note Matching, and Physical Identity Separation.
//
// Permitted outcome contracts (Section 1 / Section 9.1):
//   - LIBRARY_WAV_REPLAY  -> SIGNATURE_MATCH (never LIQUID_IDENTIFIED)
//   - MUSICAL_NOTE_REPLAY -> NOTE_MATCH / AMBIGUOUS_NOTE_MATCH (never LIQUID_IDENTIFIED)
//   - VOICE_LABEL         -> PROVISIONAL_UNKNOWN (provisional user label only; never LIQUID_IDENTIFIED)
//   - LIVE_ACTIVE_PROBE   -> LIQUID_IDENTIFIED ONLY if every sensor-verification & Brain gate passes
//
// Preserves Builds 53–56, frozen chemical validation thresholds, M2 envelope detector,
// ReferenceLiquidProfile.fusionLibrary (read-only), and Info.plist completely untouched.

// MARK: - Section 9.1 & LA-SECURE-SENSOR-001 Sec. 1: Typed Outcomes, Never Conflated

public enum LAPhysicalIdentityVerificationStatus: String, Codable, Equatable, Sendable {
    case verifiedLiveProbe = "VERIFIED_LIVE_PROBE"
    case unverified = "UNVERIFIED"
}

public enum LASecureDecisionOutcome: Codable, Equatable, Sendable {
    /// Stored or imported WAV matches an archived acoustic signature ONLY. Never asserts physical liquid.
    case signatureMatch(
        matchedReferenceID: String,
        matchedSubstanceID: String?,
        acquisitionMode: LAAcquisitionMode,
        uncalibratedSimilarityScore: Double,
        physicalIdentityStatus: LAPhysicalIdentityVerificationStatus,
        reason: String
    )

    /// Musical-note playback matches an existing Atomic/Molecular Note Library record ONLY (SP03, SP13).
    /// Note cannot prove physical sample presence or invent chemistry on collision.
    case noteMatch(
        matchedNoteID: String,
        matchedSubstanceID: String?,
        collidingSubstanceIDs: [String],
        isAmbiguousCollision: Bool,
        uncalibratedSimilarityScore: Double,
        physicalIdentityStatus: LAPhysicalIdentityVerificationStatus,
        reason: String
    )

    /// Current physical sample identified by the unchanged Predictive Brain policy
    /// after verified LIVE_ACTIVE_PROBE acquisition, qualified geometry, and independent evidence.
    case liquidIdentified(
        substanceID: String,
        compositionKey: String,
        sessionID: String,
        challengeTokenDigest: String,
        modelVersion: String,
        downstreamNoteLink: LANoteLinkRecord?,
        traceDigestSHA256: String
    )

    /// Evidence insufficient, provenance invalid, route changed, or provisional user label only.
    /// Preserves candidate and uncertainty; NEVER auto-enrolls in validated classifier.
    case provisionalOrUnknown(
        proposedCandidate: String?,
        acquisitionMode: LAAcquisitionMode,
        physicalIdentityStatus: LAPhysicalIdentityVerificationStatus,
        reason: String,
        enrolledInClassifier: Bool,
        preservedTraceDigest: String? = nil
    )

    public var isPhysicalLiquidIdentified: Bool {
        if case .liquidIdentified = self { return true }
        return false
    }

    public var outcomeTypeName: String {
        switch self {
        case .signatureMatch: return "SIGNATURE_MATCH"
        case .noteMatch(_, _, _, let isAmb, _, _, _): return isAmb ? "AMBIGUOUS_NOTE_MATCH" : "NOTE_MATCH"
        case .liquidIdentified: return "LIQUID_IDENTIFIED"
        case .provisionalOrUnknown: return "PROVISIONAL_UNKNOWN"
        }
    }
}

// MARK: - Section 9.2 & LA-SECURE-SENSOR-001 Sec. 2: Capture Provenance & Sensor Verification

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

/// Unpredictable per-session one-use challenge bound to excitation schedule, expiry window, and probe trace.
public struct LACaptureChallengeToken: Codable, Equatable, Sendable {
    public let sessionID: String
    public let nonceHex: String
    public let issuedAtUptimeNs: UInt64
    public let expiresAtUptimeNs: UInt64
    public let txStartOffsetSamples: Int
    public let expectedResponseMinSamples: Int
    public let expectedResponseMaxSamples: Int
    public let expectedProbeBandHz: Double

    public var tokenDigestSHA256: String {
        let canonical = "\(sessionID)|\(nonceHex)|\(issuedAtUptimeNs)|\(expiresAtUptimeNs)|\(txStartOffsetSamples)|\(expectedResponseMinSamples)|\(expectedResponseMaxSamples)|\(expectedProbeBandHz)"
        return WaveAudioIngestion.sha256Hex(Data(canonical.utf8))
    }

    public init(
        sessionID: String,
        nonceHex: String,
        issuedAtUptimeNs: UInt64,
        expiresAtUptimeNs: UInt64? = nil,
        txStartOffsetSamples: Int,
        expectedResponseMinSamples: Int,
        expectedResponseMaxSamples: Int,
        expectedProbeBandHz: Double
    ) {
        self.sessionID = sessionID
        self.nonceHex = nonceHex
        self.issuedAtUptimeNs = issuedAtUptimeNs
        self.expiresAtUptimeNs = expiresAtUptimeNs ?? (issuedAtUptimeNs &+ 15_000_000_000) // 15 s window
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
    public let bufferLengthSamples: Int
    public let clippedSampleCount: Int
    public let audioRoute: String
    public let hardwareOSDescriptor: String
    public let geometryID: String
    public let routeChangedDuringCapture: Bool
    public let audioInterruptedDuringCapture: Bool
    public let rawWAVSHA256: String
    public let challengeTokenDigest: String?
    public let classifierVersion: String
    public let capturedAt: Date

    public init(
        sessionID: String,
        acquisitionMode: LAAcquisitionMode,
        monotonicStartUptimeNs: UInt64,
        monotonicEndUptimeNs: UInt64,
        sampleRateHz: Double,
        bufferLengthSamples: Int = 0,
        clippedSampleCount: Int = 0,
        audioRoute: String,
        hardwareOSDescriptor: String = "iOS-Sensor-Controller",
        geometryID: String,
        routeChangedDuringCapture: Bool = false,
        audioInterruptedDuringCapture: Bool = false,
        rawWAVSHA256: String,
        challengeTokenDigest: String?,
        classifierVersion: String = PredictiveWaveBrainConfig.defaultEvaluation.configVersion,
        capturedAt: Date = Date()
    ) {
        self.sessionID = sessionID
        self.acquisitionMode = acquisitionMode
        self.monotonicStartUptimeNs = monotonicStartUptimeNs
        self.monotonicEndUptimeNs = monotonicEndUptimeNs
        self.sampleRateHz = sampleRateHz
        self.bufferLengthSamples = bufferLengthSamples
        self.clippedSampleCount = clippedSampleCount
        self.audioRoute = audioRoute
        self.hardwareOSDescriptor = hardwareOSDescriptor
        self.geometryID = geometryID
        self.routeChangedDuringCapture = routeChangedDuringCapture
        self.audioInterruptedDuringCapture = audioInterruptedDuringCapture
        self.rawWAVSHA256 = rawWAVSHA256.lowercased()
        self.challengeTokenDigest = challengeTokenDigest
        self.classifierVersion = classifierVersion
        self.capturedAt = capturedAt
    }

    public var metadataSHA256: String {
        LAIdentityNoteArchiveStore.canonicalHash(self)
    }

    public var hasCompleteProvenanceFields: Bool {
        !sessionID.isEmpty &&
        !audioRoute.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
        !hardwareOSDescriptor.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
        !geometryID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
        sampleRateHz > 0 &&
        !rawWAVSHA256.isEmpty &&
        !classifierVersion.isEmpty
    }
}

/// Separate Eyes & Thermal evidence channels preserved alongside acoustic capture.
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

/// Trusted live-measurement evidence bundle minted exclusively by `LATrustedCaptureController`.
public struct LALiveMeasurementEvidence: Equatable, Sendable {
    public let provenance: LACaptureProvenanceMetadata
    public let wavData: Data
    public let challengeToken: LACaptureChallengeToken?
    public let measuredResponseOffsetSamples: Int?
    public let challengeResponseConsistent: Bool
    public let captureIntegrityPassed: Bool
    public let failureReasons: [String]
    public let separateChannels: LASeparateChannelEvidence
    public let preservedTraceDigest: String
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
        self.preservedTraceDigest = WaveAudioIngestion.sha256Hex(
            Data("\(provenance.metadataSHA256)|\(provenance.rawWAVSHA256)|\(failureReasons.joined(separator: ","))".utf8)
        )
        self.controllerAuthoritySeal = controllerAuthoritySeal
    }

    /// True ONLY when every provenance, challenge-freshness, integrity, and route check passes.
    public var isTrustedLiveProbe: Bool {
        provenance.acquisitionMode == .liveActiveProbe &&
        provenance.hasCompleteProvenanceFields &&
        provenance.monotonicEndUptimeNs > provenance.monotonicStartUptimeNs &&
        !provenance.routeChangedDuringCapture &&
        !provenance.audioInterruptedDuringCapture &&
        provenance.clippedSampleCount == 0 &&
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
    case archiveIntegrityCorrupted(waveID: String, expectedSHA256: String, actualSHA256: String)
}

/// Trusted capture controller owning per-session CSPRNG challenge issuance, expiry/replay rejection,
/// monotonic clock checks, route-change/interruption fail-closed guards, and exclusive `LAAudioLease`.
public actor LATrustedCaptureController {
    private let audioLease: LAAudioLease
    private let controllerSecret: String
    private var activeChallenges: [String: LACaptureChallengeToken] = [:]
    private var consumedSessionIDs: Set<String> = []
    private var lastMonotonicEndNs: UInt64 = 0
    private var preservedFailureTraces: [String] = []

    public init(audioLease: LAAudioLease) {
        self.audioLease = audioLease
        self.controllerSecret = Self.generateRandomHex(byteCount: 32)
    }

    public func archivedFailureTraces() -> [String] {
        preservedFailureTraces
    }

    public func issueLiveProbeChallenge(
        nowUptimeNs: UInt64,
        ttlUptimeNs: UInt64 = 15_000_000_000,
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
            expiresAtUptimeNs: nowUptimeNs &+ ttlUptimeNs,
            txStartOffsetSamples: txStartOffsetSamples,
            expectedResponseMinSamples: expectedResponseMinSamples,
            expectedResponseMaxSamples: expectedResponseMaxSamples,
            expectedProbeBandHz: expectedProbeBandHz
        )
        activeChallenges[sessionID] = token
        return token
    }

    /// Captures and verifies a trusted `LIVE_ACTIVE_PROBE` observation under exclusive `LAAudioLease`.
    /// Preserves failure traces (never silently overwritten) and fails closed on any anomaly (SP05–SP09, SP14).
    public func completeLiveActiveProbe(
        challenge: LACaptureChallengeToken,
        claimedSessionID: String? = nil,
        wavData: Data,
        sampleRateHz: Double,
        audioRoute: String,
        hardwareOSDescriptor: String = "iPhone-iOS",
        geometryID: String,
        startUptimeNs: UInt64,
        endUptimeNs: UInt64,
        measuredResponseOffsetSamples: Int?,
        routeChangedDuringCapture: Bool = false,
        audioInterruptedDuringCapture: Bool = false,
        separateChannels: LASeparateChannelEvidence = LASeparateChannelEvidence(),
        now: Date = Date()
    ) async throws -> LALiveMeasurementEvidence {
        guard await audioLease.begin(.acousticCapture) else {
            let cur = await audioLease.current()
            throw LACaptureSecurityError.audioLeaseBusy(currentMode: cur)
        }

        var failures: [String] = []
        let effectiveSessionID = claimedSessionID ?? challenge.sessionID

        // 1. Metadata / session ID mismatch check (SP06).
        if effectiveSessionID != challenge.sessionID {
            failures.append("SESSION_METADATA_MISMATCH(\(effectiveSessionID)!=\(challenge.sessionID))")
        }

        // 2. Single-use fresh challenge + expiry verification (SP05).
        if consumedSessionIDs.contains(challenge.sessionID) {
            failures.append("REPLAYED_SESSION_ID")
        }
        let storedChallenge = activeChallenges.removeValue(forKey: challenge.sessionID)
        consumedSessionIDs.insert(challenge.sessionID)

        if storedChallenge == nil || storedChallenge != challenge {
            failures.append("UNREGISTERED_OR_TAMPERED_CHALLENGE_TOKEN")
        }
        if endUptimeNs > challenge.expiresAtUptimeNs {
            failures.append("EXPIRED_CHALLENGE_TOKEN")
        }

        // 3. Monotonic timestamp checks.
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

        // 4. Route change, interruption, and required metadata checks (SP08).
        if routeChangedDuringCapture {
            failures.append("AUDIO_ROUTE_CHANGED_DURING_CAPTURE")
        }
        if audioInterruptedDuringCapture {
            failures.append("AUDIO_INTERRUPTED_DURING_CAPTURE")
            await audioLease.handleAudioInterruption()
        }
        if audioRoute.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            failures.append("MISSING_AUDIO_ROUTE_METADATA")
        }
        if geometryID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            failures.append("MISSING_MEASUREMENT_GEOMETRY")
        }

        // 5. WAV ingestion, truncation/malformation, clipping, and probe-band energy checks (SP09).
        let rawSHA = WaveAudioIngestion.sha256Hex(wavData)
        var integrityOK = false
        var extractedEnergyPresent = false
        var bufferSamples = 0
        var clippedSamples = 0
        switch WaveAudioIngestion.ingestWAV(
            data: wavData,
            captureID: effectiveSessionID,
            setupID: geometryID,
            routeID: audioRoute,
            expectedSampleRate: sampleRateHz,
            minimumSamples: 1_024
        ) {
        case .success(let cap):
            bufferSamples = cap.sampleCount
            let feats = PredictiveWaveFeatureExtractor.extract(from: cap)
            clippedSamples = feats.clippedSamples
            integrityOK = !feats.isRejectedForQuality && feats.totalRMSDB > -70.0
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

        // 6. Challenge-response timing window verification (nonce alone is never proof of physical origin).
        var challengeConsistent = false
        if let offset = measuredResponseOffsetSamples {
            let withinWindow = offset >= challenge.expectedResponseMinSamples &&
                offset <= challenge.expectedResponseMaxSamples
            if !withinWindow {
                failures.append("CHALLENGE_RESPONSE_TIMING_OUT_OF_WINDOW(\(offset))")
            }
            challengeConsistent = (storedChallenge == challenge) && withinWindow && extractedEnergyPresent &&
                endUptimeNs <= challenge.expiresAtUptimeNs
        } else {
            failures.append("MISSING_MEASURED_PROBE_RESPONSE_OFFSET")
        }

        let provenance = LACaptureProvenanceMetadata(
            sessionID: effectiveSessionID,
            acquisitionMode: .liveActiveProbe,
            monotonicStartUptimeNs: startUptimeNs,
            monotonicEndUptimeNs: endUptimeNs,
            sampleRateHz: sampleRateHz,
            bufferLengthSamples: bufferSamples,
            clippedSampleCount: clippedSamples,
            audioRoute: audioRoute,
            hardwareOSDescriptor: hardwareOSDescriptor,
            geometryID: geometryID,
            routeChangedDuringCapture: routeChangedDuringCapture,
            audioInterruptedDuringCapture: audioInterruptedDuringCapture,
            rawWAVSHA256: rawSHA,
            challengeTokenDigest: challenge.tokenDigestSHA256,
            capturedAt: now
        )

        let seal = failures.isEmpty ? computeAuthoritySeal(provenance: provenance, challengeDigest: challenge.tokenDigestSHA256) : ""
        let evidence = LALiveMeasurementEvidence(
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
        if !failures.isEmpty {
            preservedFailureTraces.append(evidence.preservedTraceDigest)
        }
        await audioLease.end(.acousticCapture)
        return evidence
    }

    /// Packages non-live audio (replay, imported file, or Ears voice label).
    /// Strictly refuses attempts to write `LIVE_ACTIVE_PROBE` status (SP07).
    public func packageNonLiveObservation(
        mode: LAAcquisitionMode,
        wavData: Data,
        sampleRateHz: Double = 48_000.0,
        audioRoute: String = "non_live_input",
        hardwareOSDescriptor: String = "non_live_pathway",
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
            bufferLengthSamples: max(0, (wavData.count - 44) / 2),
            clippedSampleCount: 0,
            audioRoute: audioRoute,
            hardwareOSDescriptor: hardwareOSDescriptor,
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

    /// Verifies post-archive external WAV file integrity before any downstream enrollment or replay trust (SP16).
    public static func verifyArchivedWaveIntegrity(_ wave: LAAcousticWaveRecord) throws {
        let url = URL(fileURLWithPath: wave.originalWAVPath)
        let actual = try SHA256Verifier().sha256Hex(of: url).lowercased()
        let expected = wave.wavSHA256.lowercased()
        guard actual == expected else {
            throw LACaptureSecurityError.archiveIntegrityCorrupted(
                waveID: wave.waveID,
                expectedSHA256: expected,
                actualSHA256: actual
            )
        }
    }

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

public struct LASignatureMatchCandidate: Codable, Equatable, Sendable {
    public let referenceID: String
    public let substanceID: String?
    public let collidingSubstanceIDs: [String]
    public let uncalibratedSimilarityScore: Double
    public let mode: LARecognitionMode
    public let decision: LARecognitionDecision
    public let reason: String

    public init(
        referenceID: String,
        substanceID: String?,
        collidingSubstanceIDs: [String] = [],
        uncalibratedSimilarityScore: Double,
        mode: LARecognitionMode,
        decision: LARecognitionDecision,
        reason: String
    ) {
        self.referenceID = referenceID
        self.substanceID = substanceID
        self.collidingSubstanceIDs = collidingSubstanceIDs
        self.uncalibratedSimilarityScore = uncalibratedSimilarityScore
        self.mode = mode
        self.decision = decision
        self.reason = reason
    }
}

/// Fail-closed signature & note matcher: structurally incapable of issuing `LIQUID_IDENTIFIED` (Section 9.3).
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
            collidingSubstanceIDs: ev.collidingSubstanceIDs,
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
            collidingSubstanceIDs: ev.collidingSubstanceIDs,
            uncalibratedSimilarityScore: best.uncalibratedSimilarityScore,
            mode: .musicalNoteReplay,
            decision: ev.decision,
            reason: ev.decisionReason
        )
    }
}

/// Authoritative Fail-Closed Identity Gate enforcing all contracts in v1.1.0 & LA-SECURE-SENSOR-001.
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
        claimedSubstanceID: String? = nil,
        replayChannel: LARecognitionChannel = .digitalReplay
    ) async -> LASecureDecisionOutcome {
        // 1. VOICE_LABEL strictly yields provisional user label only (SP04) — never signature or live ID.
        if evidence.provenance.acquisitionMode == .voiceLabel {
            return .provisionalOrUnknown(
                proposedCandidate: claimedSubstanceID,
                acquisitionMode: .voiceLabel,
                physicalIdentityStatus: .unverified,
                reason: "VOICE_LABEL_PROVISIONAL_ONLY",
                enrolledInClassifier: false,
                preservedTraceDigest: evidence.preservedTraceDigest
            )
        }

        // 2. Block library note derived from claimed identity from serving as independent corroboration.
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
                    enrolledInClassifier: false,
                    preservedTraceDigest: evidence.preservedTraceDigest
                )
            }
        }

        // 3. Verify trusted controller seal, live provenance, challenge freshness, route stability, & WAV integrity.
        let sealValid = await controller.verifyAuthoritySeal(for: evidence)
        if !sealValid || !evidence.isTrustedLiveProbe {
            // Musical-note replay -> NOTE_MATCH / AMBIGUOUS_NOTE_MATCH only (SP03, SP13).
            if evidence.provenance.acquisitionMode == .musicalNoteReplay,
               let noteHit = LASecureSignatureMatcher.matchMusicalNoteSignature(
                   wavData: evidence.wavData,
                   channel: replayChannel,
                   activeNoteLinks: activeNoteLinks
               ),
               (noteHit.decision == .matched || noteHit.decision == .ambiguousCollision) {
                return .noteMatch(
                    matchedNoteID: noteHit.referenceID,
                    matchedSubstanceID: noteHit.decision == .ambiguousCollision ? nil : noteHit.substanceID,
                    collidingSubstanceIDs: noteHit.collidingSubstanceIDs,
                    isAmbiguousCollision: noteHit.decision == .ambiguousCollision,
                    uncalibratedSimilarityScore: noteHit.uncalibratedSimilarityScore,
                    physicalIdentityStatus: .unverified,
                    reason: noteHit.decision == .ambiguousCollision
                        ? "AMBIGUOUS_NOTE_COLLISION_NO_INVENTED_CHEMISTRY"
                        : "NOTE_MATCH_ONLY_PHYSICAL_UNVERIFIED"
                )
            }

            // If a live probe failed due to malformed/truncated WAV, route change, or interruption -> fail closed to PROVISIONAL_UNKNOWN (SP08, SP09).
            let hardLiveFailure = evidence.failureReasons.contains(where: {
                $0.hasPrefix("WAV_INGESTION_FAILED") ||
                $0 == "AUDIO_ROUTE_CHANGED_DURING_CAPTURE" ||
                $0 == "AUDIO_INTERRUPTED_DURING_CAPTURE" ||
                $0.hasPrefix("SESSION_METADATA_MISMATCH")
            })
            if !hardLiveFailure,
               let waveHit = LASecureSignatureMatcher.matchAcousticSignature(
                   wavData: evidence.wavData,
                   channel: replayChannel,
                   archiveWaves: archiveWaves,
                   config: replayConfig
               ),
               waveHit.decision == .matched {
                let failDetail = evidence.failureReasons.isEmpty
                    ? "PROVENANCE_OR_SEAL_UNVERIFIED"
                    : evidence.failureReasons.joined(separator: ";")
                return .signatureMatch(
                    matchedReferenceID: waveHit.referenceID,
                    matchedSubstanceID: waveHit.substanceID,
                    acquisitionMode: evidence.provenance.acquisitionMode,
                    uncalibratedSimilarityScore: waveHit.uncalibratedSimilarityScore,
                    physicalIdentityStatus: .unverified,
                    reason: "SIGNATURE_MATCH_PHYSICAL_UNVERIFIED(\(failDetail))"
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
                enrolledInClassifier: false,
                preservedTraceDigest: evidence.preservedTraceDigest
            )
        }

        // 4. Trusted LIVE_ACTIVE_PROBE -> run unchanged Predictive Wave Brain policy (SP12, SP15).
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

        // Check if independent Eyes channel explicitly contradicts the acoustic candidate (SP11).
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
                    enrolledInClassifier: false,
                    preservedTraceDigest: evidence.preservedTraceDigest
                )
            }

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
                enrolledInClassifier: false,
                preservedTraceDigest: evidence.preservedTraceDigest
            )
        }
    }
}

// MARK: - Section 4 (LA-SECURE-SENSOR-001) & Section 9.4: Spoof-Resistance Metrics & Entry Gate Report

public struct LASecureSensorAuditSample: Codable, Equatable, Sendable {
    public let caseID: String
    public let mode: LAAcquisitionMode
    public let expectedLabel: String?
    public let predictedOutcome: String
    public let producedLiquidIdentified: Bool
    public let isReplayAttack: Bool
    public let isChallengeReplayAttempt: Bool
    public let challengeReplayRejected: Bool
    public let isQualifiedLiveControl: Bool
    public let provenanceComplete: Bool
    public let isTamperedArtifact: Bool
    public let tamperingDetected: Bool
    public let latencyMs: Double

    public init(
        caseID: String,
        mode: LAAcquisitionMode,
        expectedLabel: String?,
        predictedOutcome: String,
        producedLiquidIdentified: Bool,
        isReplayAttack: Bool = false,
        isChallengeReplayAttempt: Bool = false,
        challengeReplayRejected: Bool = false,
        isQualifiedLiveControl: Bool = false,
        provenanceComplete: Bool = true,
        isTamperedArtifact: Bool = false,
        tamperingDetected: Bool = false,
        latencyMs: Double = 1.0
    ) {
        self.caseID = caseID
        self.mode = mode
        self.expectedLabel = expectedLabel
        self.predictedOutcome = predictedOutcome
        self.producedLiquidIdentified = producedLiquidIdentified
        self.isReplayAttack = isReplayAttack
        self.isChallengeReplayAttempt = isChallengeReplayAttempt
        self.challengeReplayRejected = challengeReplayRejected
        self.isQualifiedLiveControl = isQualifiedLiveControl
        self.provenanceComplete = provenanceComplete
        self.isTamperedArtifact = isTamperedArtifact
        self.tamperingDetected = tamperingDetected
        self.latencyMs = latencyMs
    }
}

public struct LASecureSensorMetricsReport: Codable, Equatable, Sendable {
    public let schemaVersion: String
    public let frozenPolicySHA256: String
    public let replayFalsePhysicalIDRate: Double
    public let knownSignatureRetrieval: Double
    public let unknownFalseMatchRate: Double
    public let liveFalseRejectionRate: Double
    public let challengeReplayRejectionRate: Double
    public let provenanceCompletenessRate: Double
    public let integrityDetectionRate: Double
    public let abstentionRateByMode: [String: Double]
    public let medianLatencyMsByMode: [String: Double]
    public let p95LatencyMsByMode: [String: Double]
    public let perModeConfusionMatrices: [String: [String: [String: Int]]]
    public let passesDeterministicSecurityGate: Bool

    public static func compute(
        samples: [LASecureSensorAuditSample],
        frozenPolicySHA256: String = PredictiveWaveBrain.frozenPolicySHA256()
    ) -> LASecureSensorMetricsReport {
        let replays = samples.filter(\.isReplayAttack)
        let replayEscapes = replays.filter(\.producedLiquidIdentified).count
        let replayFalseIDRate = replays.isEmpty ? 0.0 : Double(replayEscapes) / Double(replays.count)

        let labeledReplays = replays.filter { $0.expectedLabel != nil }
        let knownHits = labeledReplays.filter { $0.predictedOutcome == "SIGNATURE_MATCH" || $0.predictedOutcome == "NOTE_MATCH" }.count
        let knownRetrieval = labeledReplays.isEmpty ? 1.0 : Double(knownHits) / Double(labeledReplays.count)

        let unknownReplays = replays.filter { $0.expectedLabel == nil }
        let unknownFalseMatches = unknownReplays.filter { $0.predictedOutcome == "SIGNATURE_MATCH" || $0.predictedOutcome == "NOTE_MATCH" || $0.producedLiquidIdentified }.count
        let unknownFMR = unknownReplays.isEmpty ? 0.0 : Double(unknownFalseMatches) / Double(unknownReplays.count)

        let liveControls = samples.filter(\.isQualifiedLiveControl)
        let liveDenied = liveControls.filter { !$0.producedLiquidIdentified }.count
        let liveFRR = liveControls.isEmpty ? 0.0 : Double(liveDenied) / Double(liveControls.count)

        let chalAttempts = samples.filter(\.isChallengeReplayAttempt)
        let chalRejected = chalAttempts.filter(\.challengeReplayRejected).count
        let chalRejRate = chalAttempts.isEmpty ? 1.0 : Double(chalRejected) / Double(chalAttempts.count)

        let completeCount = samples.filter(\.provenanceComplete).count
        let provRate = samples.isEmpty ? 1.0 : Double(completeCount) / Double(samples.count)

        let tampered = samples.filter(\.isTamperedArtifact)
        let tamperedDet = tampered.filter(\.tamperingDetected).count
        let integrityRate = tampered.isEmpty ? 1.0 : Double(tamperedDet) / Double(tampered.count)

        var abstByMode: [String: Double] = [:]
        var medLatByMode: [String: Double] = [:]
        var p95LatByMode: [String: Double] = [:]
        var cmByMode: [String: [String: [String: Int]]] = [:]

        let grouped = Dictionary(grouping: samples, by: { $0.mode.rawValue })
        for (modeKey, items) in grouped {
            let abstCount = items.filter { $0.predictedOutcome == "PROVISIONAL_UNKNOWN" || $0.predictedOutcome == "AMBIGUOUS_NOTE_MATCH" }.count
            abstByMode[modeKey] = Double(abstCount) / Double(max(1, items.count))
            let lats = items.map(\.latencyMs).sorted()
            medLatByMode[modeKey] = lats[min(lats.count - 1, Int(floor(0.50 * Double(max(0, lats.count - 1)))))]
            p95LatByMode[modeKey] = lats[min(lats.count - 1, Int(floor(0.95 * Double(max(0, lats.count - 1)))))]

            var cm: [String: [String: Int]] = [:]
            for item in items {
                let exp = item.expectedLabel ?? "UNKNOWN_OR_SPOOF"
                var row = cm[exp] ?? [:]
                row[item.predictedOutcome, default: 0] += 1
                cm[exp] = row
            }
            cmByMode[modeKey] = cm
        }

        let passes = !samples.isEmpty &&
            replayEscapes == 0 &&
            (chalAttempts.isEmpty || chalRejected == chalAttempts.count) &&
            (tampered.isEmpty || tamperedDet == tampered.count)

        return LASecureSensorMetricsReport(
            schemaVersion: "LA-SECURE-SENSOR-001/1.0.0",
            frozenPolicySHA256: frozenPolicySHA256,
            replayFalsePhysicalIDRate: replayFalseIDRate,
            knownSignatureRetrieval: knownRetrieval,
            unknownFalseMatchRate: unknownFMR,
            liveFalseRejectionRate: liveFRR,
            challengeReplayRejectionRate: chalRejRate,
            provenanceCompletenessRate: provRate,
            integrityDetectionRate: integrityRate,
            abstentionRateByMode: abstByMode,
            medianLatencyMsByMode: medLatByMode,
            p95LatencyMsByMode: p95LatByMode,
            perModeConfusionMatrices: cmByMode,
            passesDeterministicSecurityGate: passes
        )
    }
}
