import Accelerate
import Foundation

// MARK: - Read-Only Waveform Monitor DSP Engine (`Accelerate / vDSP`)
// Computes time-domain envelopes, Hann-windowed vDSP spectra capped strictly at Nyquist,
// complete-path insertion loss = 20 * log10(A_TX(f) / A_RX(f)), and fail-closed diagnostic metrics.
// Strictly read-only: never modifies `WaveformMonitorCaptureRecord` or library definitions.

public enum WaveformMonitorDSP {

    public static let clippingThresholdFS: Float = 0.999
    public static let minimumFFTBufferFrames: Int = 64
    public static let maximumFFTSize: Int = 4_096
    public static let minimumMagnitudeFloor: Double = 1e-7
    public static let defaultAnalysisBandHz: ClosedRange<Double> = 500.0...22_000.0

    public static func analyze(
        record: WaveformMonitorCaptureRecord,
        libraryReference: WaveformLibraryReference? = nil,
        displayScale: WaveformDisplayScaleMode = .rawFullScale,
        alignMode: WaveformAlignMode = .txStart,
        maxDisplayBins: Int = 240,
        analysisBandHz: ClosedRange<Double> = defaultAnalysisBandHz,
        binFloorMagnitude: Double = minimumMagnitudeFloor
    ) -> WaveformMonitorAnalysisSnapshot {
        let fs = record.sampleRateHz > 0 && record.sampleRateHz.isFinite ? record.sampleRateHz : 48_000.0
        let nyquist = fs / 2.0
        let clippedCount = record.rxSamples.reduce(into: 0) { count, sample in
            if !sample.isFinite || abs(sample) >= clippingThresholdFS {
                count += 1
            }
        }
        let rxCount = record.rxSamples.count
        let clippingFraction = rxCount > 0 ? Double(clippedCount) / Double(rxCount) : 0.0
        let isRXClipped = clippedCount > 0

        let txPeak = peakAmplitude(record.txSamples)
        let txRMS = rmsAmplitude(record.txSamples)
        let rxPeak = peakAmplitude(record.rxSamples)
        let rxRMS = rmsAmplitude(record.rxSamples)

        let relativeLevelDB: Double?
        if let txR = txRMS, let rxR = rxRMS, txR > 1e-12, rxR > 1e-12 {
            let db = 20.0 * log10(rxR / txR)
            relativeLevelDB = db.isFinite ? db : nil
        } else {
            relativeLevelDB = nil
        }

        let snrDB = computeSNRDB(rxSamples: record.rxSamples, preRollFrames: record.preRollFrames)
        let durationMs = (Double(rxCount) / fs) * 1_000.0

        let rxAllZero = rxCount == 0 || (rxPeak ?? 0.0) <= 1e-12
        let rxUnavailableReason: String?
        if record.txBufferProvenance == .unavailableMissingRawCapture {
            rxUnavailableReason = "PAIRED_RAW_BUFFERS_UNAVAILABLE_NO_SUBSTITUTION"
        } else if !record.verifyPairIntegrity() {
            rxUnavailableReason = "TX_RX_PAIR_INTEGRITY_MISMATCH"
        } else if rxCount == 0 {
            rxUnavailableReason = "NO_RX_SAMPLES_CAPTURED"
        } else if rxAllZero {
            rxUnavailableReason = "ZERO_AMPLITUDE_RX_BUFFER"
        } else if record.rxSamples.contains(where: { !$0.isFinite }) {
            rxUnavailableReason = "NON_FINITE_RX_SAMPLES"
        } else {
            rxUnavailableReason = nil
        }

        let fftSize = selectFFTSize(txCount: record.txSamples.count, rxCount: rxCount)
        let spectrumUnavailableReason: String?
        let txSpectrum: [SpectrumBin]
        let rxSpectrum: [SpectrumBin]
        let insertionLossCurve: [InsertionLossBin]

        if rxUnavailableReason == "PAIRED_RAW_BUFFERS_UNAVAILABLE_NO_SUBSTITUTION" || rxUnavailableReason == "TX_RX_PAIR_INTEGRITY_MISMATCH" {
            spectrumUnavailableReason = rxUnavailableReason
            txSpectrum = []
            rxSpectrum = []
            insertionLossCurve = []
        } else if fftSize == 0 || rxCount < minimumFFTBufferFrames || rxAllZero {
            spectrumUnavailableReason = rxUnavailableReason ?? "INSUFFICIENT_BUFFER_FOR_FFT"
            txSpectrum = record.txSamples.count >= minimumFFTBufferFrames
                ? computeSpectrum(samples: record.txSamples, sampleRateHz: fs, fftSize: largestPowerOfTwo(atMost: min(maximumFFTSize, record.txSamples.count)), floorMagnitude: binFloorMagnitude)
                : []
            rxSpectrum = []
            insertionLossCurve = []
        } else {
            spectrumUnavailableReason = nil
            txSpectrum = computeSpectrum(
                samples: record.txSamples,
                sampleRateHz: fs,
                fftSize: fftSize,
                floorMagnitude: binFloorMagnitude
            )
            rxSpectrum = computeSpectrum(
                samples: record.rxSamples,
                sampleRateHz: fs,
                fftSize: fftSize,
                floorMagnitude: binFloorMagnitude
            )
            insertionLossCurve = computeInsertionLossCurve(
                txSpectrum: txSpectrum,
                rxSpectrum: rxSpectrum,
                libraryReference: libraryReference,
                nyquistHz: nyquist,
                bandHz: analysisBandHz,
                floorMagnitude: binFloorMagnitude
            )
        }

        let totalBins = insertionLossCurve.count
        let usableBins = insertionLossCurve.filter { $0.isUsable && $0.insertionLossDB != nil }.count
        let usablePercent = totalBins > 0 ? (Double(usableBins) / Double(totalBins)) * 100.0 : 0.0

        let landmarkOffset = (alignMode == .peakCorrelationLandmark && !record.txSamples.isEmpty && !record.rxSamples.isEmpty && !rxAllZero)
            ? correlationPeakLag(tx: record.txSamples, rx: record.rxSamples)
            : 0

        let txDisplayRaw = record.txSamples.map { Double($0) }
        let rxDisplayRaw = record.rxSamples.map { Double($0) }
        let txNormFactor = (displayScale == .displayNormalized) ? max(1e-9, txPeak ?? 1.0) : 1.0
        let rxNormFactor = (displayScale == .displayNormalized) ? max(1e-9, rxPeak ?? 1.0) : 1.0

        let txSeries = decimateTimeSeries(
            samples: txDisplayRaw.map { $0 / txNormFactor },
            sampleRateHz: fs,
            maxBins: maxDisplayBins,
            clipThreshold: Double(clippingThresholdFS) / txNormFactor
        )
        let rxSeries = decimateTimeSeries(
            samples: rxDisplayRaw.map { $0 / rxNormFactor },
            sampleRateHz: fs,
            maxBins: maxDisplayBins,
            clipThreshold: (displayScale == .displayNormalized) ? Double.infinity : Double(clippingThresholdFS),
            offsetFrames: -landmarkOffset
        )

        let (libSeries, libUpper, libLower, libSpectrum, alignmentIssue) = buildLibraryOverlays(
            library: libraryReference,
            rxSampleRateHz: fs,
            rxDurationMs: durationMs,
            displayScale: displayScale,
            maxDisplayBins: maxDisplayBins
        )

        let comparison = buildDiagnosticComparison(
            record: record,
            library: libraryReference,
            alignmentIssue: alignmentIssue,
            rxDisplayRaw: rxDisplayRaw,
            rxRMS: rxRMS,
            txRMS: txRMS,
            insertionLossCurve: insertionLossCurve,
            isRXClipped: isRXClipped,
            rxUnavailableReason: rxUnavailableReason
        )

        let metrics = WaveformSignalMetrics(
            digitalTXPeakFS: txPeak,
            digitalTXRMSFS: txRMS,
            recordedRXPeakFS: rxPeak,
            recordedRXRMSFS: rxRMS,
            relativeRXToTXLevelDB: relativeLevelDB,
            snrDB: snrDB,
            rxClippingFraction: clippingFraction,
            rxClippedSampleCount: clippedCount,
            isRXClipped: isRXClipped,
            usableBinCount: usableBins,
            totalBinCount: totalBins,
            usableBinPercentage: usablePercent,
            sampleRateHz: fs,
            nyquistHz: nyquist,
            channelCount: record.channelCount,
            rxFrameCount: rxCount,
            captureDurationMs: durationMs,
            fftSize: fftSize,
            windowName: fftSize > 0 ? "Hann" : "Unavailable"
        )

        let (rxBoundaryComparison, rxCapturedBoundarySeries, rxAnalyzedBoundarySeries, rxDifferenceBoundarySeries) = buildRXBoundaryComparison(
            record: record,
            displayScale: displayScale,
            maxDisplayBins: maxDisplayBins
        )

        return WaveformMonitorAnalysisSnapshot(
            metrics: metrics,
            txTimeSeries: txSeries,
            rxTimeSeries: rxSeries,
            libraryTimeSeries: libSeries,
            libraryVariabilityUpper: libUpper,
            libraryVariabilityLower: libLower,
            txSpectrum: txSpectrum,
            rxSpectrum: rxSpectrum,
            librarySpectrum: libSpectrum,
            insertionLossCurve: insertionLossCurve,
            diagnosticComparison: comparison,
            correlationLandmarkOffsetFrames: landmarkOffset,
            rxUnavailableReason: rxUnavailableReason,
            spectrumUnavailableReason: spectrumUnavailableReason,
            displayScaleApplied: displayScale,
            alignModeApplied: alignMode,
            preservedRXSHA256: record.rxSamplesSHA256,
            rxCapturedBoundarySeries: rxCapturedBoundarySeries,
            rxAnalyzedBoundarySeries: rxAnalyzedBoundarySeries,
            rxDifferenceBoundarySeries: rxDifferenceBoundarySeries,
            rxBoundaryComparison: rxBoundaryComparison
        )
    }

    // MARK: - Core Signal Metrics

    public static func peakAmplitude(_ samples: [Float]) -> Double? {
        guard !samples.isEmpty else { return nil }
        var peak: Double = 0.0
        for s in samples where s.isFinite {
            let mag = abs(Double(s))
            if mag > peak { peak = mag }
        }
        return peak
    }

    public static func rmsAmplitude(_ samples: [Float]) -> Double? {
        let valid = samples.filter { $0.isFinite }
        guard !valid.isEmpty else { return nil }
        var meanSquare: Float = 0.0
        valid.withUnsafeBufferPointer { buf in
            vDSP_measqv(buf.baseAddress!, 1, &meanSquare, vDSP_Length(buf.count))
        }
        let rms = sqrt(Double(max(0.0, meanSquare)))
        return rms.isFinite ? rms : nil
    }

    public static func computeSNRDB(rxSamples: [Float], preRollFrames: Int) -> Double? {
        guard rxSamples.count >= 16, !rxSamples.contains(where: { !$0.isFinite }) else {
            return nil
        }
        guard let overallPeak = peakAmplitude(rxSamples), overallPeak > 1e-12 else {
            return nil
        }

        let activeStart = min(max(0, preRollFrames), max(0, rxSamples.count - 8))
        let activeSlice = Array(rxSamples[activeStart..<rxSamples.count])
        guard let sigRMS = rmsAmplitude(activeSlice), sigRMS > 1e-12 else {
            return nil
        }

        let noiseRMS: Double
        if preRollFrames >= 16, preRollFrames < rxSamples.count,
           let preRMS = rmsAmplitude(Array(rxSamples[0..<preRollFrames])), preRMS > 1e-12 {
            noiseRMS = preRMS
        } else {
            // Deterministic tail-quartile quiet-frame estimator when no explicit pre-roll exists
            let sortedMags = activeSlice.map { abs(Double($0)) }.sorted()
            let lowerCount = max(4, sortedMags.count / 10)
            let floorSlice = sortedMags.prefix(lowerCount)
            let sqMean = floorSlice.reduce(0.0) { $0 + $1 * $1 } / Double(lowerCount)
            noiseRMS = sqrt(sqMean)
        }

        guard noiseRMS > 1e-12 else { return nil }
        let snr = 20.0 * log10(sigRMS / noiseRMS)
        return snr.isFinite ? snr : nil
    }

    // MARK: - Hann-Windowed Real FFT (Accelerate / vDSP)

    public static func selectFFTSize(txCount: Int, rxCount: Int) -> Int {
        let minAvailable = min(txCount, rxCount)
        guard minAvailable >= minimumFFTBufferFrames else { return 0 }
        return largestPowerOfTwo(atMost: min(maximumFFTSize, minAvailable))
    }

    public static func largestPowerOfTwo(atMost value: Int) -> Int {
        guard value >= 2 else { return 0 }
        var n = 2
        while n * 2 <= value { n *= 2 }
        return n
    }

    public static func computeSpectrum(
        samples: [Float],
        sampleRateHz: Double,
        fftSize: Int,
        floorMagnitude: Double = minimumMagnitudeFloor
    ) -> [SpectrumBin] {
        guard fftSize >= minimumFFTBufferFrames,
              (fftSize & (fftSize - 1)) == 0,
              samples.count >= fftSize,
              sampleRateHz > 0,
              sampleRateHz.isFinite else {
            return []
        }

        var segment = Array(samples.prefix(fftSize)).map { $0.isFinite ? $0 : 0.0 }
        var window = [Float](repeating: 0.0, count: fftSize)
        vDSP_hann_window(&window, vDSP_Length(fftSize), Int32(vDSP_HANN_NORM))
        vDSP_vmul(segment, 1, window, 1, &segment, 1, vDSP_Length(fftSize))

        let halfN = fftSize / 2
        let log2n = vDSP_Length(log2(Float(fftSize)).rounded())
        guard let fftSetup = vDSP_create_fftsetup(log2n, FFTRadix(kFFTRadix2)) else {
            return []
        }
        defer { vDSP_destroy_fftsetup(fftSetup) }

        var realp = [Float](repeating: 0.0, count: halfN)
        var imagp = [Float](repeating: 0.0, count: halfN)
        var magnitudes = [Double](repeating: 0.0, count: halfN + 1)

        realp.withUnsafeMutableBufferPointer { rBuf in
            imagp.withUnsafeMutableBufferPointer { iBuf in
                var splitComplex = DSPSplitComplex(realp: rBuf.baseAddress!, imagp: iBuf.baseAddress!)
                segment.withUnsafeBufferPointer { sBuf in
                    sBuf.baseAddress!.withMemoryRebound(to: DSPComplex.self, capacity: halfN) { cPtr in
                        vDSP_ctoz(cPtr, 2, &splitComplex, 1, vDSP_Length(halfN))
                    }
                }
                vDSP_fft_zrip(fftSetup, &splitComplex, 1, log2n, FFTDirection(kFFTDirection_Forward))

                // DC (index 0) packed in realp[0], Nyquist (index halfN) packed in imagp[0]
                // Single-sided amplitude scaling with Hann coherent gain (2.0) compensation:
                let dcMag = (abs(Double(splitComplex.realp[0])) * 0.5 / Double(fftSize)) * 2.0
                let nyquistMag = (abs(Double(splitComplex.imagp[0])) * 0.5 / Double(fftSize)) * 2.0
                magnitudes[0] = dcMag
                magnitudes[halfN] = nyquistMag

                for k in 1..<halfN {
                    let re = Double(splitComplex.realp[k]) * 0.5
                    let im = Double(splitComplex.imagp[k]) * 0.5
                    let rawMag = hypot(re, im)
                    magnitudes[k] = (rawMag * 2.0 / Double(fftSize)) * 2.0
                }
            }
        }

        let df = sampleRateHz / Double(fftSize)
        return (0...halfN).map { k in
            let freq = Double(k) * df
            let mag = magnitudes[k]
            let usable = mag.isFinite && mag > floorMagnitude
            let dbfs = mag > 1e-12 ? 20.0 * log10(mag) : -240.0
            return SpectrumBin(
                frequencyHz: freq,
                linearMagnitude: mag,
                magnitudeDBFS: dbfs.isFinite ? dbfs : -240.0,
                isUsable: usable
            )
        }
    }

    // MARK: - Complete-Path Insertion Loss (`20 * log10(A_TX / A_RX)`)

    public static func computeInsertionLossCurve(
        txSpectrum: [SpectrumBin],
        rxSpectrum: [SpectrumBin],
        libraryReference: WaveformLibraryReference? = nil,
        nyquistHz: Double,
        bandHz: ClosedRange<Double> = defaultAnalysisBandHz,
        floorMagnitude: Double = minimumMagnitudeFloor
    ) -> [InsertionLossBin] {
        let count = min(txSpectrum.count, rxSpectrum.count)
        guard count > 0 else { return [] }

        var result: [InsertionLossBin] = []
        result.reserveCapacity(count)

        for idx in 0..<count {
            let tx = txSpectrum[idx]
            let rx = rxSpectrum[idx]
            guard tx.frequencyHz <= nyquistHz + 1e-6 else { continue }
            guard bandHz.contains(tx.frequencyHz) else { continue }

            let (libMean, libStd) = interpolateLibraryLoss(at: tx.frequencyHz, library: libraryReference)

            if !tx.linearMagnitude.isFinite || !rx.linearMagnitude.isFinite {
                result.append(InsertionLossBin(
                    frequencyHz: tx.frequencyHz,
                    txMagnitude: tx.linearMagnitude,
                    rxMagnitude: rx.linearMagnitude,
                    insertionLossDB: nil,
                    isUsable: false,
                    unusableReason: "NON_FINITE_SPECTRUM_BIN",
                    libraryExpectedLossDB: libMean,
                    libraryLossStdDB: libStd
                ))
                continue
            }

            if tx.linearMagnitude <= floorMagnitude {
                result.append(InsertionLossBin(
                    frequencyHz: tx.frequencyHz,
                    txMagnitude: tx.linearMagnitude,
                    rxMagnitude: rx.linearMagnitude,
                    insertionLossDB: nil,
                    isUsable: false,
                    unusableReason: "TX_BELOW_FLOOR",
                    libraryExpectedLossDB: libMean,
                    libraryLossStdDB: libStd
                ))
                continue
            }

            if rx.linearMagnitude <= floorMagnitude {
                result.append(InsertionLossBin(
                    frequencyHz: tx.frequencyHz,
                    txMagnitude: tx.linearMagnitude,
                    rxMagnitude: rx.linearMagnitude,
                    insertionLossDB: nil,
                    isUsable: false,
                    unusableReason: "RX_BELOW_FLOOR",
                    libraryExpectedLossDB: libMean,
                    libraryLossStdDB: libStd
                ))
                continue
            }

            let ratio = tx.linearMagnitude / rx.linearMagnitude
            let lossDB = 20.0 * log10(ratio)
            if !lossDB.isFinite {
                result.append(InsertionLossBin(
                    frequencyHz: tx.frequencyHz,
                    txMagnitude: tx.linearMagnitude,
                    rxMagnitude: rx.linearMagnitude,
                    insertionLossDB: nil,
                    isUsable: false,
                    unusableReason: "INVALID_LOG_RATIO",
                    libraryExpectedLossDB: libMean,
                    libraryLossStdDB: libStd
                ))
            } else {
                result.append(InsertionLossBin(
                    frequencyHz: tx.frequencyHz,
                    txMagnitude: tx.linearMagnitude,
                    rxMagnitude: rx.linearMagnitude,
                    insertionLossDB: lossDB,
                    isUsable: true,
                    unusableReason: nil,
                    libraryExpectedLossDB: libMean,
                    libraryLossStdDB: libStd
                ))
            }
        }
        return result
    }

    // MARK: - Correlation & Decimation Helpers

    public static func correlationPeakLag(tx: [Float], rx: [Float], maxSearchFrames: Int = 2_048) -> Int {
        let lenTX = min(tx.count, 512)
        let lenRX = min(rx.count, maxSearchFrames)
        guard lenTX >= 16, lenRX >= lenTX else { return 0 }

        var bestLag = 0
        var bestCorr = -Double.infinity
        let limit = lenRX - lenTX
        for lag in 0...limit {
            var dot: Float = 0.0
            tx.withUnsafeBufferPointer { tBuf in
                rx.withUnsafeBufferPointer { rBuf in
                    vDSP_dotpr(tBuf.baseAddress!, 1, rBuf.baseAddress!.advanced(by: lag), 1, &dot, vDSP_Length(lenTX))
                }
            }
            if Double(dot) > bestCorr {
                bestCorr = Double(dot)
                bestLag = lag
            }
        }
        return bestLag
    }

    public static func decimateTimeSeries(
        samples: [Double],
        sampleRateHz: Double,
        maxBins: Int,
        clipThreshold: Double = Double(clippingThresholdFS),
        offsetFrames: Int = 0
    ) -> [TimeSeriesPoint] {
        guard !samples.isEmpty, sampleRateHz > 0, maxBins > 0 else { return [] }
        let total = samples.count
        let binCount = min(maxBins, total)
        let strideSize = max(1, Int(ceil(Double(total) / Double(binCount))))
        var points: [TimeSeriesPoint] = []
        points.reserveCapacity(binCount)

        var start = 0
        while start < total {
            let end = min(total, start + strideSize)
            var minV = Double.infinity
            var maxV = -Double.infinity
            var clipped = false
            for idx in start..<end {
                let v = samples[idx]
                if !v.isFinite {
                    clipped = true
                    continue
                }
                if v < minV { minV = v }
                if v > maxV { maxV = v }
                if abs(v) >= clipThreshold { clipped = true }
            }
            if !minV.isFinite { minV = 0.0 }
            if !maxV.isFinite { maxV = 0.0 }
            let timeMs = (Double(start + offsetFrames) / sampleRateHz) * 1_000.0
            points.append(TimeSeriesPoint(timeMs: timeMs, minVal: minV, maxVal: maxV, isClipped: clipped))
            start = end
        }
        return points
    }

    // MARK: - Library Overlay & Diagnostic Similarity (Read-Only)

    private static func buildLibraryOverlays(
        library: WaveformLibraryReference?,
        rxSampleRateHz: Double,
        rxDurationMs: Double,
        displayScale: WaveformDisplayScaleMode,
        maxDisplayBins: Int
    ) -> (
        meanSeries: [TimeSeriesPoint],
        upperBand: [TimeSeriesPoint],
        lowerBand: [TimeSeriesPoint],
        spectrum: [SpectrumBin],
        alignmentIssue: String?
    ) {
        guard let library else {
            return ([], [], [], [], "NO_LIBRARY_PROFILE_SELECTED")
        }
        guard abs(library.sampleRateHz - rxSampleRateHz) <= 1.0 else {
            return (
                [], [], [], [],
                String(format: "SAMPLE_RATE_MISMATCH (Captured %.0f Hz vs. Library %.0f Hz — no stretching performed)", rxSampleRateHz, library.sampleRateHz)
            )
        }

        let normScale: Double
        if displayScale == .displayNormalized, let libPeak = library.representativeWaveform.map({ abs($0) }).max(), libPeak > 1e-9 {
            normScale = libPeak
        } else {
            normScale = 1.0
        }

        let scaledWave = library.representativeWaveform.map { $0 / normScale }
        let libSeries = decimateTimeSeries(
            samples: scaledWave,
            sampleRateHz: library.sampleRateHz,
            maxBins: maxDisplayBins,
            clipThreshold: Double.infinity
        )

        var upper: [TimeSeriesPoint] = []
        var lower: [TimeSeriesPoint] = []
        if library.waveformVariabilityBand.count == library.representativeWaveform.count, !library.representativeWaveform.isEmpty {
            let upRaw = zip(library.representativeWaveform, library.waveformVariabilityBand).map { ($0 + abs($1)) / normScale }
            let lowRaw = zip(library.representativeWaveform, library.waveformVariabilityBand).map { ($0 - abs($1)) / normScale }
            upper = decimateTimeSeries(samples: upRaw, sampleRateHz: library.sampleRateHz, maxBins: maxDisplayBins, clipThreshold: Double.infinity)
            lower = decimateTimeSeries(samples: lowRaw, sampleRateHz: library.sampleRateHz, maxBins: maxDisplayBins, clipThreshold: Double.infinity)
        }

        let libSpec: [SpectrumBin]
        if library.spectrumFrequenciesHz.count == library.spectrumMeanDBFS.count, !library.spectrumFrequenciesHz.isEmpty {
            libSpec = zip(library.spectrumFrequenciesHz, library.spectrumMeanDBFS).compactMap { f, db in
                guard f.isFinite, db.isFinite, f <= (rxSampleRateHz / 2.0) + 1e-6 else { return nil }
                return SpectrumBin(frequencyHz: f, linearMagnitude: pow(10.0, db / 20.0), magnitudeDBFS: db, isUsable: true)
            }
        } else {
            libSpec = []
        }

        var issue: String?
        if library.representativeWaveform.isEmpty && library.attenuationFrequenciesHz.isEmpty && libSpec.isEmpty {
            issue = "LIBRARY_PROFILE_MISSING_WAVEFORM_AND_SPECTRUM"
        } else if !library.representativeWaveform.isEmpty && rxDurationMs > 0 {
            let libDurMs = (Double(library.representativeWaveform.count) / library.sampleRateHz) * 1_000.0
            if abs(libDurMs - rxDurationMs) > max(10.0, 0.5 * rxDurationMs) {
                issue = String(format: "VECTOR_LENGTH_MISMATCH (Captured %.1f ms vs. Library %.1f ms — unstretched overlay)", rxDurationMs, libDurMs)
            }
        }

        return (libSeries, upper, lower, libSpec, issue)
    }

    private static func interpolateLibraryLoss(
        at freqHz: Double,
        library: WaveformLibraryReference?
    ) -> (Double?, Double?) {
        guard let library,
              library.attenuationFrequenciesHz.count == library.attenuationMeanLossDB.count,
              !library.attenuationFrequenciesHz.isEmpty else {
            return (nil, nil)
        }
        guard let nearest = library.attenuationFrequenciesHz.enumerated().min(by: {
            abs($0.element - freqHz) < abs($1.element - freqHz)
        }) else {
            return (nil, nil)
        }
        guard abs(nearest.element - freqHz) <= 150.0 else {
            return (nil, nil)
        }
        let mean = library.attenuationMeanLossDB[nearest.offset]
        let std = nearest.offset < library.attenuationStdDB.count ? library.attenuationStdDB[nearest.offset] : nil
        return (mean, std)
    }

    private static func buildDiagnosticComparison(
        record: WaveformMonitorCaptureRecord,
        library: WaveformLibraryReference?,
        alignmentIssue: String?,
        rxDisplayRaw: [Double],
        rxRMS: Double?,
        txRMS: Double?,
        insertionLossCurve: [InsertionLossBin],
        isRXClipped: Bool,
        rxUnavailableReason: String?
    ) -> DiagnosticComparisonMetrics {
        let tempState = record.temperatureInsignia?.state ?? .notCalibrated
        var criticalFlags: [String] = []
        if let rxUnavailableReason { criticalFlags.append(rxUnavailableReason) }
        if isRXClipped { criticalFlags.append("RX_CLIPPING_DETECTED") }
        if record.discontinuityFlagged { criticalFlags.append("BUFFER_DISCONTINUITY_DETECTED") }
        if tempState.failsClosed { criticalFlags.append("TEMPERATURE_\(tempState.rawValue.replacingOccurrences(of: " ", with: "_"))") }
        if let alignmentIssue, alignmentIssue != "NO_LIBRARY_PROFILE_SELECTED" {
            criticalFlags.append(alignmentIssue)
        }

        guard let library, rxUnavailableReason == nil else {
            return DiagnosticComparisonMetrics(
                selectedLibraryID: library?.id,
                selectedLibraryName: library?.displayName,
                alignmentStatusMessage: alignmentIssue,
                waveformShapeSimilarity: nil,
                attenuationSpectrumSimilarity: nil,
                normalizedAmplitudeSimilarity: nil,
                timeOfFlightDisplay: record.pickerGateStatus.displayText,
                temperatureInsigniaState: tempState,
                criticalFailureFlags: criticalFlags,
                observationalSummary: rxUnavailableReason != nil ? .unavailable : .unresolved
            )
        }

        // Waveform-shape cosine similarity on overlapping prefix when sample rates match
        var shapeSim: Double?
        if alignmentIssue == nil || !(alignmentIssue?.contains("SAMPLE_RATE_MISMATCH") ?? false),
           !library.representativeWaveform.isEmpty,
           !rxDisplayRaw.isEmpty {
            let n = min(rxDisplayRaw.count, library.representativeWaveform.count)
            if n >= 16 {
                var dot = 0.0, normA = 0.0, normB = 0.0
                for idx in 0..<n {
                    let a = rxDisplayRaw[idx]
                    let b = library.representativeWaveform[idx]
                    dot += a * b
                    normA += a * a
                    normB += b * b
                }
                let denom = sqrt(normA) * sqrt(normB)
                if denom > 1e-12 {
                    shapeSim = max(0.0, min(1.0, abs(dot) / denom))
                }
            }
        }

        // Attenuation-spectrum similarity via frozen Gaussian decay on aligned usable bins (1 feature-family score)
        var specSim: Double?
        let pairedLoss = insertionLossCurve.compactMap { bin -> (obs: Double, mean: Double, std: Double)? in
            guard bin.isUsable, let obs = bin.insertionLossDB, let mean = bin.libraryExpectedLossDB else { return nil }
            return (obs, mean, max(0.25, bin.libraryLossStdDB ?? 1.5))
        }
        if !pairedLoss.isEmpty {
            let meanZSq = pairedLoss.reduce(0.0) { acc, item in
                let z = (item.obs - item.mean) / item.std
                return acc + z * z
            } / Double(pairedLoss.count)
            specSim = exp(-0.5 * meanZSq)
        }

        // Normalized-amplitude similarity (relative RX/TX ratio vs baseline)
        let normAmpSim: Double?
        if let rxR = rxRMS, let txR = txRMS, txR > 1e-12,
           let libRMS = rmsAmplitude(library.representativeWaveform.map { Float($0) }), libRMS > 1e-12 {
            let ratio = rxR / txR
            let z = abs(ratio - libRMS) / max(0.05, libRMS * 0.25)
            normAmpSim = exp(-0.5 * z * z)
        } else {
            normAmpSim = nil
        }

        let summary: WaveformObservationSummaryState
        if tempState.failsClosed || alignmentIssue?.contains("MISMATCH") == true || !criticalFlags.isEmpty {
            summary = isRXClipped ? .unavailable : .unresolved
        } else if let s = specSim, let w = shapeSim {
            summary = (s >= 0.80 && w >= 0.80) ? .consistentRegion : .measurableDifference
        } else if let s = specSim {
            summary = s >= 0.80 ? .consistentRegion : .measurableDifference
        } else if let w = shapeSim {
            summary = w >= 0.80 ? .consistentRegion : .measurableDifference
        } else {
            summary = .unresolved
        }

        return DiagnosticComparisonMetrics(
            selectedLibraryID: library.id,
            selectedLibraryName: library.displayName,
            alignmentStatusMessage: alignmentIssue,
            waveformShapeSimilarity: shapeSim,
            attenuationSpectrumSimilarity: specSim,
            normalizedAmplitudeSimilarity: normAmpSim,
            timeOfFlightDisplay: record.pickerGateStatus.displayText,
            temperatureInsigniaState: tempState,
            criticalFailureFlags: criticalFlags,
            observationalSummary: summary
        )
    }

    // MARK: - Test 3A: RX Before/After Storage/Reload Handshake Boundary

    public static func buildRXBoundaryComparison(
        record: WaveformMonitorCaptureRecord,
        displayScale: WaveformDisplayScaleMode,
        maxDisplayBins: Int
    ) -> (
        metrics: RXBoundaryComparisonMetrics,
        capturedSeries: [TimeSeriesPoint],
        analyzedSeries: [TimeSeriesPoint],
        differenceSeries: [TimeSeriesPoint]
    ) {
        let fs = (record.sampleRateHz > 0 && record.sampleRateHz.isFinite) ? record.sampleRateHz : 48_000.0
        let captured = record.rxSamples
        let capturedSHA = record.rxSamplesSHA256
        let capturedDurationMs = (Double(captured.count) / fs) * 1_000.0

        let peakA = peakAmplitude(captured) ?? 0.0
        let peakB = record.rxAnalyzedSamples.flatMap { peakAmplitude($0) } ?? 0.0
        let commonPeak = max(1e-9, max(peakA, peakB))
        let abScale = (displayScale == .displayNormalized) ? commonPeak : 1.0

        let capturedSeries = decimateTimeSeries(
            samples: captured.map { Double($0) / abScale },
            sampleRateHz: fs,
            maxBins: maxDisplayBins,
            clipThreshold: (displayScale == .displayNormalized) ? Double.infinity : Double(clippingThresholdFS)
        )

        guard let analyzed = record.rxAnalyzedSamples else {
            let detail = record.rxHandshake.map {
                "RX after storage/reload sample array not attached (Handshake: \($0.status.rawValue))."
            } ?? "RX after storage/reload buffer not attached for this record."
            let metrics = RXBoundaryComparisonMetrics(
                status: .unavailable,
                capturedSampleCount: captured.count,
                analyzedSampleCount: nil,
                sampleRateHz: fs,
                analyzedSampleRateHz: nil,
                capturedSHA256: capturedSHA,
                analyzedSHA256: record.rxHandshake?.rxAnalyzedSHA256,
                firstMismatchSampleIndex: nil,
                maxAbsoluteDifference: nil,
                capturedDurationMs: capturedDurationMs,
                analyzedDurationMs: nil,
                sharedPlotPeakAmplitude: abScale,
                differencePlotPeakAmplitude: 1.0,
                statusDetail: detail
            )
            return (metrics, capturedSeries, [], [])
        }

        let analyzedFS = record.rxAnalyzedSampleRateHz ?? fs
        let effectiveAnalyzedFS = (analyzedFS > 0 && analyzedFS.isFinite) ? analyzedFS : fs
        let analyzedSHA = record.rxAnalyzedSamplesSHA256 ?? WaveformMonitorCaptureRecord.floatArraySHA256(analyzed)
        let analyzedDurationMs = (Double(analyzed.count) / effectiveAnalyzedFS) * 1_000.0

        let analyzedSeries = decimateTimeSeries(
            samples: analyzed.map { Double($0) / abScale },
            sampleRateHz: effectiveAnalyzedFS,
            maxBins: maxDisplayBins,
            clipThreshold: (displayScale == .displayNormalized) ? Double.infinity : Double(clippingThresholdFS)
        )

        let maxCount = max(captured.count, analyzed.count)
        let commonCount = min(captured.count, analyzed.count)
        var firstMismatchIndex: Int? = nil
        var maxAbsDiff: Double = 0.0
        var hasNonFiniteDiff = false
        var diffRaw: [Double] = []
        diffRaw.reserveCapacity(maxCount)

        for idx in 0..<maxCount {
            if idx < commonCount {
                let a = captured[idx]
                let b = analyzed[idx]
                if firstMismatchIndex == nil && a.bitPattern != b.bitPattern {
                    firstMismatchIndex = idx
                }
                if a.isFinite && b.isFinite {
                    let d = Double(b) - Double(a)
                    diffRaw.append(d)
                    let absD = abs(d)
                    if absD > maxAbsDiff { maxAbsDiff = absD }
                } else {
                    hasNonFiniteDiff = true
                    diffRaw.append(0.0)
                }
            } else {
                if firstMismatchIndex == nil {
                    firstMismatchIndex = idx
                }
                let aVal = (idx < captured.count && captured[idx].isFinite) ? Double(captured[idx]) : 0.0
                let bVal = (idx < analyzed.count && analyzed[idx].isFinite) ? Double(analyzed[idx]) : 0.0
                if (idx < captured.count && !captured[idx].isFinite) || (idx < analyzed.count && !analyzed[idx].isFinite) {
                    hasNonFiniteDiff = true
                }
                let d = bVal - aVal
                diffRaw.append(d)
                let absD = abs(d)
                if absD > maxAbsDiff { maxAbsDiff = absD }
            }
        }

        let diffScale = (displayScale == .displayNormalized && maxAbsDiff > 1e-12) ? maxAbsDiff : 1.0
        let diffSeries = decimateTimeSeries(
            samples: diffRaw.map { $0 / diffScale },
            sampleRateHz: fs,
            maxBins: maxDisplayBins,
            clipThreshold: Double.infinity
        )

        let nonEmpty = !captured.isEmpty && !analyzed.isEmpty
        let countsMatch = (captured.count == analyzed.count)
        let ratesMatch = fs.isFinite && effectiveAnalyzedFS.isFinite && abs(fs - effectiveAnalyzedFS) <= 1e-6
        let shaMatch = (capturedSHA == analyzedSHA)
        let handshakeOK = record.rxHandshake?.isVerified ?? true
        let isIdentical = nonEmpty && countsMatch && ratesMatch && shaMatch && !hasNonFiniteDiff && (firstMismatchIndex == nil) && (maxAbsDiff == 0.0) && handshakeOK

        var reasons: [String] = []
        if !nonEmpty { reasons.append("EMPTY_RX_BUFFER") }
        if !countsMatch { reasons.append("COUNT(\(captured.count) vs \(analyzed.count))") }
        if !ratesMatch { reasons.append("RATE(\(Int(fs)) vs \(Int(effectiveAnalyzedFS)))") }
        if !shaMatch { reasons.append("SHA256_MISMATCH") }
        if hasNonFiniteDiff { reasons.append("NON_FINITE_SAMPLE") }
        if let rxH = record.rxHandshake, !rxH.isVerified {
            reasons.append(contentsOf: rxH.failureReasons)
        }

        let statusDetail = isIdentical
            ? "PASS: Trace A (RX Captured) and Trace B (RX Analyzed) are sample-for-sample and SHA-256 identical."
            : "MISMATCH: \(reasons.isEmpty ? "SAMPLE_VALUE_DRIFT" : reasons.joined(separator: ", "))"

        let metrics = RXBoundaryComparisonMetrics(
            status: isIdentical ? .identical : .mismatch,
            capturedSampleCount: captured.count,
            analyzedSampleCount: analyzed.count,
            sampleRateHz: fs,
            analyzedSampleRateHz: effectiveAnalyzedFS,
            capturedSHA256: capturedSHA,
            analyzedSHA256: analyzedSHA,
            firstMismatchSampleIndex: firstMismatchIndex,
            maxAbsoluteDifference: maxAbsDiff,
            capturedDurationMs: capturedDurationMs,
            analyzedDurationMs: analyzedDurationMs,
            sharedPlotPeakAmplitude: abScale,
            differencePlotPeakAmplitude: diffScale,
            statusDetail: statusDetail
        )
        return (metrics, capturedSeries, analyzedSeries, diffSeries)
    }
}
