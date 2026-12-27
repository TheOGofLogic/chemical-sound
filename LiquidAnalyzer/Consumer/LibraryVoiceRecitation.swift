import Foundation

/// Stage 3 post-analysis musical note representation derived strictly from a scan's measured acoustic peak.
public struct SignalMusicalNote: Equatable, Sendable {
    public let noteName: String
    public let spokenNoteName: String
    public let foldedFrequencyHz: Double
    public let sourcePeakHz: Double
    public let centsOffset: Int

    public init(
        noteName: String,
        spokenNoteName: String,
        foldedFrequencyHz: Double,
        sourcePeakHz: Double,
        centsOffset: Int
    ) {
        self.noteName = noteName
        self.spokenNoteName = spokenNoteName
        self.foldedFrequencyHz = foldedFrequencyHz
        self.sourcePeakHz = sourcePeakHz
        self.centsOffset = centsOffset
    }

    /// Compact pill label such as `"D#5 • 622 Hz"`.
    public var summaryBadgeText: String {
        String(format: "%@ • %.0f Hz", noteName, foldedFrequencyHz)
    }

    /// Explanatory subtitle shown on the Musical Note / Chemical Tune player.
    public var detailLine: String {
        let sign = centsOffset >= 0 ? "+" : ""
        return String(
            format: "Signal note %@ (%.1f Hz, %@%d¢) mapped from %.1f Hz acoustic peak",
            noteName,
            foldedFrequencyHz,
            sign,
            centsOffset,
            sourcePeakHz
        )
    }

    private static let pitchClasses = [
        "C", "C#", "D", "D#", "E", "F", "F#", "G", "G#", "A", "A#", "B"
    ]
    private static let spokenPitchClasses = [
        "C", "C sharp", "D", "D sharp", "E", "F", "F sharp", "G", "G sharp", "A", "A sharp", "B"
    ]

    /// Maps a measured scan to a comfortable musical listening note in `[C4, B5]` (`261.63–987.77 Hz`)
    /// using exact octave folding and 12-TET pitch quantization (`A4 = 440 Hz`).
    public static func from(item: ConsumerScanItem) -> SignalMusicalNote {
        let fallbackHz = item.tuneProfile.baseFrequenciesHz.first ?? 440.0
        return from(peakHz: item.measuredPeakHz, fallbackHz: fallbackHz)
    }

    public static func from(peakHz: Double, fallbackHz: Double = 440.0) -> SignalMusicalNote {
        let rawHz = (peakHz.isFinite && peakHz > 20.0) ? peakHz : max(60.0, fallbackHz)
        var folded = rawHz
        // Fold into comfortable musical listening window [C4 (261.6256 Hz), C6 (1046.5023 Hz))
        while folded >= 1_046.5023 {
            folded *= 0.5
        }
        while folded < 261.6256 {
            folded *= 2.0
        }

        let midiExact = 69.0 + 12.0 * log2(folded / 440.0)
        let midiNearest = Int(round(midiExact))
        let cents = max(-50, min(50, Int(round((midiExact - Double(midiNearest)) * 100.0))))
        let pcIndex = ((midiNearest % 12) + 12) % 12
        let octave = (midiNearest / 12) - 1

        let name = "\(pitchClasses[pcIndex])\(octave)"
        let spoken = "\(spokenPitchClasses[pcIndex]) \(octave)"
        return SignalMusicalNote(
            noteName: name,
            spokenNoteName: spoken,
            foldedFrequencyHz: folded,
            sourcePeakHz: rawHz,
            centsOffset: cents
        )
    }
}

/// Stage 3 library voice recitation formatter (`v0.8.0`).
///
/// Recites the matched library entry's name and its stored library reference formula
/// strictly downstream of Stage 1 + Stage 2 classification—never inventing a chemical formula
/// on `AMBIGUOUS`, `UNKNOWN`, or `INVALID` results—and prompts the optional Musical Note playback.
public enum LibraryVoiceRecitationFormatter {
    private static let subscriptDigits: [Character: Character] = [
        "₀": "0", "₁": "1", "₂": "2", "₃": "3", "₄": "4",
        "₅": "5", "₆": "6", "₇": "7", "₈": "8", "₉": "9"
    ]

    private static let standaloneChemicalSymbols: Set<String> = [
        "H", "C", "O", "N", "P", "S", "F", "K",
        "Na", "Cl", "Ca", "Mg", "Fe", "Zn", "Cu", "Al", "Si"
    ]

    /// Converts chemical formula strings (including Unicode subscripts) into clear spoken English
    /// for `AVSpeechSynthesizer`, e.g. `"H₂O + CH₃COOH"` -> `"H 2 O plus C H 3 C O O H"`.
    public static func spokenChemicalFormula(from rawFormula: String) -> String {
        let trimmed = rawFormula.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }

        var ascii = String(trimmed.map { subscriptDigits[$0] ?? $0 })
        ascii = ascii.replacingOccurrences(of: "(aq)", with: "")
        ascii = ascii.replacingOccurrences(of: "(l)", with: "")
        ascii = ascii.replacingOccurrences(of: "(s)", with: "")
        ascii = ascii.replacingOccurrences(of: "C · H · O", with: "C, H, O")
        ascii = ascii.replacingOccurrences(of: " + ", with: " plus ")
        ascii = ascii.replacingOccurrences(of: "+", with: " plus ")
        ascii = ascii.replacingOccurrences(of: " · ", with: " and ")
        ascii = ascii.replacingOccurrences(of: "·", with: " and ")
        ascii = ascii.replacingOccurrences(of: "•", with: " ")

        let rawTokens = ascii.split(whereSeparator: { $0.isWhitespace }).map(String.init)
        var spokenTokens: [String] = []
        for token in rawTokens {
            spokenTokens.append(speakToken(token))
        }
        return spokenTokens
            .joined(separator: " ")
            .replacingOccurrences(of: "  ", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Builds the full Stage 3 voice recitation phrase for a scan result.
    public static func recitationText(
        for item: ConsumerScanItem,
        autoSavedTargetID: String? = nil
    ) -> String {
        if autoSavedTargetID == CalibratedAcousticPrototype.emptyContainerTargetID {
            return "Empty cup saved. Next, pour plain water."
        }
        if autoSavedTargetID == CalibratedAcousticPrototype.waterReferenceTargetID {
            return "Plain water saved. Ready for your test liquid."
        }

        switch item.status {
        case .referenceMatch:
            if let meta = LiquidLibraryMVPMatcher.metadata(for: item) {
                return "\(meta.recitation) Tap Hear Musical Note if you would like to hear its musical note."
            }
            let spokenName = cleanDisplayName(item.title)
            let spokenFormula = spokenChemicalFormula(from: item.formulaDisplay)
            let ignoredPlaceholders: Set<String> = [
                "", "library reference", "unknown", "ambiguous", "invalid", "empty_vessel"
            ]
            if !ignoredPlaceholders.contains(spokenFormula.lowercased()) {
                return "Closest library match: \(spokenName). Library description: \(spokenFormula). Tap Hear Musical Note if you would like to hear its musical note."
            }
            return "Closest library match: \(spokenName). Tap Hear Musical Note if you would like to hear its musical note."

        case .emptyContainer:
            return "Empty cup. Dry container, no liquid detected."

        case .nonLiquidMaterial:
            return "Non-liquid surface detected."

        case .unclearScan:
            return "Invalid measurement. Please run a new scan."

        case .unmatchedSignature:
            let isAmbiguous = (item.gateDecision == "LSL_AMBIGUOUS")
                || item.title.localizedCaseInsensitiveContains("ambiguous")
            if isAmbiguous {
                return "Ambiguous result. No validated library composition is available."
            }

            switch item.modeAScreeningState {
            case .rejectedBaselineMismatch:
                return "Container shifted. Please recalibrate empty cup."
            case .rejectedSignalQuality:
                return "Invalid measurement. Please run a new scan."
            case .emptyContainer:
                return "Empty cup. Dry container, no liquid detected."
            case .nonstandardSurfaceResponse:
                return "Non-liquid surface detected."
            case .liquidLoaded, .bubbleScatterDetected, .calibratedClassCandidate, .noValidatedMatch, .none:
                return "Material unknown. No validated library composition is available."
            }
        }
    }

    /// Builds the spoken completion announcement for a 1× or N× scan / repeatability batch.
    /// For multi-scan batches (`batchCount > 1`) without a baseline auto-save prompt, prefixes the
    /// bounded result with the completed scan count so the operator hears clear batch completion.
    public static func batchResultRecitationText(
        for item: ConsumerScanItem,
        batchCount: Int,
        autoSavedTargetID: String? = nil
    ) -> String {
        let base = recitationText(for: item, autoSavedTargetID: autoSavedTargetID)
        guard batchCount > 1, autoSavedTargetID == nil else {
            return base
        }
        return "\(batchCount) scan batch complete. \(base)"
    }

    /// Builds the pre-scan spoken announcement when entering a 20× Test Mode trial.
    /// Spoken and awaited BEFORE audio capture begins so zero speech leaks into sweep #1.
    public static func testModeStartText(
        mode: TestModeTrialKind,
        scanCount: Int,
        substanceName: String? = nil
    ) -> String {
        switch mode {
        case .repeatability20x:
            return "Test mode active. Starting \(scanCount) scan repeatability trial. Keep container still."
        case .trainSubstance20x:
            let cleanName = cleanDisplayName(substanceName ?? "selected sample")
            return "Test mode active. Starting \(scanCount) scan training trial for \(cleanName). Keep container still."
        }
    }

    /// Builds a strictly bounded spoken completion announcement for `TRAIN SUBSTANCE (20×)` (`LA-BUG-VOICE-049`).
    /// Explicitly reports `validation pending` (not active) or insufficient accepted scans and
    /// never claims a validated chemical identification.
    public static func compilerTrainingCompletionText(
        substanceName: String,
        acceptedCount: Int,
        totalCount: Int,
        compiledToPending: Bool,
        errorMessage: String? = nil
    ) -> String {
        let cleanName = cleanDisplayName(substanceName)
        let batchPrefix = totalCount > 0 ? "\(totalCount) scan training batch complete" : "Training batch complete"
        if compiledToPending {
            return "\(batchPrefix) for \(cleanName). \(acceptedCount) of \(totalCount) scans accepted. Signature saved as validation pending. Not yet active."
        }
        if let err = errorMessage,
           err.localizedCaseInsensitiveContains("holdout") || err.localizedCaseInsensitiveContains("excluded") {
            return "\(batchPrefix). \(cleanName) is reserved as a held-out test control and was not compiled."
        }
        return "\(batchPrefix) for \(cleanName). \(acceptedCount) of \(totalCount) scans accepted. Insufficient accepted scans to compile a signature."
    }

    /// Distinguishes stored pure-compound molecular formulas from mixture composition descriptions.
    public static func formulaStatusBadge(for item: ConsumerScanItem) -> String? {
        guard let meta = LiquidLibraryMVPMatcher.metadata(for: item) else { return nil }
        if item.status == .emptyContainer {
            return "Dry Vessel Baseline"
        }
        switch meta.formulaStatus {
        case .pureCompound:
            return "Pure Compound Formula (Library Metadata)"
        case .mixtureDescription:
            return "Mixture Description (Library Metadata)"
        case .formulationUnknown:
            return "Library Reference Metadata"
        }
    }

    /// Short human-readable summary shown inside the Result screen's Voice Recitation card.
    public static func recitationCardCaption(for item: ConsumerScanItem) -> String {
        switch item.status {
        case .referenceMatch:
            if let meta = LiquidLibraryMVPMatcher.metadata(for: item) {
                return "\(meta.displayName) — \(meta.formula)"
            }
            let spokenFormula = spokenChemicalFormula(from: item.formulaDisplay)
            return spokenFormula.isEmpty
                ? "Closest Library Match: \(item.title)"
                : "Closest Library Match: \(item.title) • \(spokenFormula)"
        case .emptyContainer:
            return "Empty Container — Dry vessel baseline (no liquid present)"
        case .unmatchedSignature:
            let isAmbiguous = (item.gateDecision == "LSL_AMBIGUOUS")
                || item.title.localizedCaseInsensitiveContains("ambiguous")
            if isAmbiguous {
                return "Ambiguous Result — No validated chemical composition available (candidates in Technical Details)"
            }
            return "Material Unknown — No validated library composition available"
        case .nonLiquidMaterial:
            return "Non-Liquid Surface"
        case .unclearScan:
            return "Scan Unclear — Hold Steady & Retry"
        }
    }

    private static func cleanDisplayName(_ raw: String) -> String {
        raw.replacingOccurrences(of: " / ", with: " or ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func speakToken(_ token: String) -> String {
        let stripped = token.trimmingCharacters(in: CharacterSet(charactersIn: ",.;:"))
        guard !stripped.isEmpty else { return token }

        let hasDigit = stripped.contains(where: { $0.isNumber })
        let uppercaseCount = stripped.filter({ $0.isUppercase }).count
        let isFormulaToken = hasDigit
            || uppercaseCount >= 2
            || standaloneChemicalSymbols.contains(stripped)

        guard isFormulaToken else { return token }

        // Split letters and multi-digit counts into naturally pronounced segments:
        // e.g. "C12H22O11" -> "C 12 H 22 O 11", "NaCl" -> "N a C l", "H2O" -> "H 2 O"
        var parts: [String] = []
        var numberBuffer = ""
        for ch in stripped {
            if ch.isNumber {
                numberBuffer.append(ch)
            } else {
                if !numberBuffer.isEmpty {
                    parts.append(numberBuffer)
                    numberBuffer = ""
                }
                if ch.isLetter {
                    parts.append(String(ch))
                }
            }
        }
        if !numberBuffer.isEmpty {
            parts.append(numberBuffer)
        }
        let trailingPunct = token.dropFirst(stripped.count)
        return parts.joined(separator: " ") + String(trailingPunct)
    }
}
