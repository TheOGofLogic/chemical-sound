import SwiftUI

/// Primary consumer Scan tab implementing pure speaker-to-mic acoustic HOME -> SCAN -> RESULT -> LISTEN (camera-free).
public struct ConsumerScanFlowView: View {
    @ObservedObject var coordinator: ConsumerScanCoordinator
    @StateObject private var frontPanelVM = LAUnifiedFrontPanelViewModel()
    private let userLibraryStore = LAUserLibraryStore()
    private let multimodalLibraryStore = LAMultimodalLibraryStore()
    private let benchRegressionStore = LABenchRegressionStore()
    @State private var activeTuneItem: ConsumerScanItem?
    @State private var activeCompositionItem: ConsumerScanItem?
    @State private var suppressGuidedSheetForScanID: UUID?
    @State private var pendingGuidedTrainLiquidName: String?
    @State private var pendingGuidedTrainVoiceEnabled: Bool = true
    private enum ActiveScanSheet: Identifiable {
        case calibration(ConsumerScanItem)
        case libraryPairing([ConsumerScanItem])
        case comparator
        case testModeRepeatability
        case quickTrain
        case guidedTrainSetup(String)
        case guidedTrainComplete(String, [LAFullSignalAcousticSnapshot], Data?, Bool)
        case waveformMonitor(ConsumerScanItem?)
        case selfMeasureDistance
        case standaloneAcousticDistance
        case labelBarcodeScanner
        case myLibrary
        case guidedPostScan(ConsumerScanItem)

        var id: String {
            switch self {
            case .calibration(let item): return "calibration-\(item.id.uuidString)"
            case .libraryPairing(let items): return "library-pair-\(items.first?.id.uuidString ?? "latest")"
            case .comparator: return "comparator"
            case .testModeRepeatability: return "test-mode-repeatability"
            case .quickTrain: return "quick-train"
            case .guidedTrainSetup(let name): return "guided-train-setup-\(name)"
            case .guidedTrainComplete(let name, let snaps, _, _): return "guided-train-complete-\(name)-\(snaps.count)"
            case .waveformMonitor(let item): return "waveform-monitor-\(item?.id.uuidString ?? "latest")"
            case .selfMeasureDistance: return "self-measure-distance"
            case .standaloneAcousticDistance: return "standalone-acoustic-distance"
            case .labelBarcodeScanner: return "label-barcode-scanner"
            case .myLibrary: return "my-library"
            case .guidedPostScan(let item): return "guided-post-scan-\(item.id.uuidString)"
            }
        }
    }

    @State private var activeSheet: ActiveScanSheet?
    @State private var copiedSingleScanID: UUID?

    public init(coordinator: ConsumerScanCoordinator) {
        self.coordinator = coordinator
    }

    public var body: some View {
        ZStack {
            if let tuneItem = activeTuneItem {
                ChemicalTuneView(
                    item: tuneItem,
                    tunePlayer: coordinator.tunePlayer,
                    onBack: {
                        withAnimation(.easeInOut(duration: 0.22)) {
                            activeTuneItem = nil
                        }
                    }
                )
                .transition(.move(edge: .trailing).combined(with: .opacity))
            } else if let compItem = activeCompositionItem {
                chemicalCompositionScreen(for: compItem)
                    .transition(.move(edge: .trailing).combined(with: .opacity))
            } else {
                switch coordinator.flowStep {
                case .home, .aim:
                    homeDashboardScreen
                        .transition(.opacity)
                case .scanning:
                    scanningScreen
                        .transition(.opacity)
                case .result(let item):
                    resultScreen(for: item)
                        .transition(.opacity)
                }
            }
        }
        .animation(.easeInOut(duration: 0.25), value: coordinator.flowStep)
        .alert(
            "Scan Notice",
            isPresented: Binding(
                get: { coordinator.consumerAlertMessage != nil },
                set: { if !$0 { coordinator.consumerAlertMessage = nil } }
            )
        ) {
            if coordinator.latestWaveformMonitorRecord != nil {
                Button("Inspect Waveform") {
                    coordinator.consumerAlertMessage = nil
                    activeSheet = .waveformMonitor(nil)
                }
            }
            Button("OK", role: .cancel) {
                coordinator.consumerAlertMessage = nil
            }
        } message: {
            Text(coordinator.consumerAlertMessage ?? "")
        }
        .onAppear {
            // Build 63: Atomic, idempotent, non-destructive migration of legacy Build 62 Personal Library records
            _ = LALegacyLibraryMigrator.migrateIfNeeded(from: userLibraryStore, to: multimodalLibraryStore)
            syncFrontPanelFromCoordinator()
            if coordinator.isComparatorWizardPresented {
                activeSheet = .comparator
            }
        }
        .onChange(of: coordinator.history) { _, _ in
            syncFrontPanelFromCoordinator()
        }
        .onChange(of: coordinator.flowStep) { oldStep, newStep in
            syncFrontPanelFromCoordinator()
            // Build 63 Guided Train Scan Completion (20-scan personal training batch -> explicit user save/validate/photo sheet!)
            if case .scanning = oldStep,
               case .result(let item) = newStep,
               let trainName = pendingGuidedTrainLiquidName {
                let voiceOn = pendingGuidedTrainVoiceEnabled
                pendingGuidedTrainLiquidName = nil
                let batchItems: [ConsumerScanItem] = {
                    if let bID = item.batchRunID, !bID.isEmpty {
                        let matches = coordinator.history.filter { $0.batchRunID == bID }
                        return matches.isEmpty ? [item] : matches
                    }
                    return [item]
                }()
                let snaps = batchItems.map { makeFullSignalSnapshot(for: $0) }
                let repWAV = resolveMeasuredWAV(for: item).data
                coordinator.returnToHome()
                activeSheet = .guidedTrainComplete(trainName, snaps, repWAV, voiceOn)
                return
            }

            // Seamless step-by-step consumer flow after a single scan completes:
            // update Home Panel with auto Acoustic Distance + Thermometer, then present the explainable
            // Build 63 Result + Conditional Eyes sheet.
            if case .scanning = oldStep,
               case .result(let item) = newStep,
               (item.batchTotalCount ?? 1) <= 1,
               suppressGuidedSheetForScanID != item.id {
                coordinator.returnToHome()
                activeSheet = .guidedPostScan(item)
            }
        }
        .onChange(of: coordinator.isComparatorWizardPresented) { _, presented in
            if presented {
                activeSheet = .comparator
            } else if case .comparator = activeSheet {
                activeSheet = nil
            }
        }
        .sheet(item: $activeSheet, onDismiss: {
            if coordinator.isComparatorWizardPresented {
                coordinator.isComparatorWizardPresented = false
            }
        }) { sheet in
            switch sheet {
            case .calibration(let targetItem):
                CalibrateKnownStandardSheet(
                    item: targetItem,
                    onSelectTarget: { chosenID in
                        coordinator.teachCalibratedStandard(from: targetItem, targetID: chosenID)
                        activeSheet = nil
                    },
                    onCancel: {
                        activeSheet = nil
                    }
                )
            case .libraryPairing(let pairItems):
                ActiveLibraryBrowserView(
                    consumer: coordinator,
                    itemsToPair: pairItems,
                    isPresentedAsSheet: true
                )
            case .comparator:
                LiquidComparatorWizardView(coordinator: coordinator)
            case .testModeRepeatability:
                TestModeSetupSheet(
                    coordinator: coordinator,
                    mode: .repeatability20x,
                    onDismiss: { activeSheet = nil }
                )
            case .quickTrain:
                TestModeSetupSheet(
                    coordinator: coordinator,
                    mode: .trainSubstance20x,
                    onDismiss: { activeSheet = nil }
                )
            case .guidedTrainSetup(let initialName):
                LABuild63GuidedTrainSetupSheet(
                    initialName: initialName,
                    onSpeak: { phrase in
                        coordinator.speakGuidedAnnouncement(phrase)
                    },
                    onStopSpeak: {
                        coordinator.stopVoiceAnnouncement()
                    },
                    onStart20Scans: { chosenName, voiceEnabled in
                        pendingGuidedTrainLiquidName = chosenName
                        pendingGuidedTrainVoiceEnabled = voiceEnabled
                        coordinator.startRepeatabilityGateR1Batch(count: 20)
                    },
                    onOpenLegacyCompilerTrain: {
                        activeSheet = .quickTrain
                    }
                )
            case .guidedTrainComplete(let trainName, let snaps, let wavData, let voiceOn):
                LABuild63GuidedTrainCompleteSheet(
                    liquidName: trainName,
                    snapshots: snaps,
                    representativeWAVData: wavData,
                    voiceGuidanceEnabled: voiceOn,
                    multimodalStore: multimodalLibraryStore,
                    onSpeak: { phrase in
                        coordinator.speakGuidedAnnouncement(phrase)
                    },
                    onStopSpeak: {
                        coordinator.stopVoiceAnnouncement()
                    },
                    onOpenScientificValidation: {
                        activeSheet = .quickTrain
                    },
                    onSavedRefresh: {
                        syncFrontPanelFromCoordinator()
                    },
                    onTestOneScanNow: {
                        frontPanelVM.selectedScanMode = .singleScan
                        coordinator.beginScan()
                    }
                )
            case .waveformMonitor(let targetItem):
                WaveformMonitorView(
                    initialRecord: coordinator.waveformMonitorRecord(for: targetItem),
                    libraryReferences: WaveformMonitorLiveController.defaultLibraryReferences(prototypes: coordinator.calibratedPrototypes)
                )
            case .selfMeasureDistance:
                SelfMeasureCalibrationLabView()
            case .standaloneAcousticDistance:
                LAIndependentAcousticDistanceSheet(
                    viewModel: frontPanelVM,
                    onOpenFullCalibrationLab: {
                        activeSheet = .selfMeasureDistance
                    }
                )
            case .labelBarcodeScanner:
                LALabelAndBarcodeScannerSheet { result in
                    frontPanelVM.applyLabelScanResult(result)
                }
            case .myLibrary:
                LABuild63MultimodalLibraryView(
                    coordinator: coordinator,
                    multimodalStore: multimodalLibraryStore,
                    onRefreshCount: {
                        syncFrontPanelFromCoordinator()
                    }
                )
            case .guidedPostScan(let scanItem):
                guidedPostScanSheetView(for: scanItem)
            }
        }
    }

    // MARK: - 0. Active Liquid Library Count (User-Saved + Calibrated + Validated Compiler)

    private var activeLiquidLibraryCount: Int {
        let geom = coordinator.selectedGeometryCondition.rawValue
        let protoIDs = Set(
            coordinator.calibratedPrototypes.compactMap { proto -> String? in
                let matchesGeom = (proto.geometryCondition?.isEmpty != false) || proto.geometryCondition == geom
                guard matchesGeom,
                      proto.targetID != CalibratedAcousticPrototype.emptyContainerTargetID,
                      proto.targetID != CalibratedAcousticPrototype.solidSurfaceTargetID else {
                    return nil
                }
                return proto.targetID.lowercased()
            }
        )
        let compilerIDs = Set(
            coordinator.compilerSignatures
                .filter { $0.status == .validated && $0.isActive }
                .map { $0.chemicalRecordID.lowercased() }
        )
        let userIDs = Set(
            multimodalLibraryStore.loadAll().map { $0.displayName.lowercased() }
        )
        return protoIDs.union(compilerIDs).union(userIDs).count
    }

    // MARK: - 0. Live Scan Tab Main Panel (Build 63 — Multimodal Library, Guided Train Scan Assistant & Conditional Eyes)

    private var homeDashboardScreen: some View {
        LAUnifiedFrontPanelView(
            viewModel: frontPanelVM,
            onTriggerScan: { mode, suggestedHint in
                frontPanelVM.stopAudioPlayback()
                coordinator.stopVoiceAnnouncement()
                switch mode {
                case .singleScan:
                    coordinator.beginScan()
                case .repeatability20x:
                    activeSheet = .testModeRepeatability
                case .trainScan:
                    activeSheet = .guidedTrainSetup(suggestedHint ?? "")
                }
            },
            onTriggerDistanceAndTemp: {
                frontPanelVM.stopAudioPlayback()
                activeSheet = .standaloneAcousticDistance
            },
            onTriggerVoiceHint: {
                #if os(iOS)
                Task { @MainActor in
                    await frontPanelVM.captureSpokenHint(using: LAAppleSpeechInput())
                }
                #else
                frontPanelVM.statusBanner = "On-device speech capture requires iOS — use Type Name or Unknown Liquid."
                #endif
            },
            onTriggerLabelScan: {
                frontPanelVM.stopAudioPlayback()
                activeSheet = .labelBarcodeScanner
            },
            onConfirmAndSave: {
                let latestSHA = coordinator.history.first?.rawWavSHA256
                let record = frontPanelVM.makeQuarantinedTrainSubmission(acousticProvenanceSHA256: latestSHA)
                Task { @MainActor in
                    do {
                        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
                            ?? FileManager.default.temporaryDirectory
                        let storeURL = docs
                            .appendingPathComponent("UnifiedBrain", isDirectory: true)
                            .appendingPathComponent("front_panel_memory.json")
                        let store = try LAFileMemoryStore(fileURL: storeURL)
                        try await store.save(record)
                        frontPanelVM.statusBanner = "Observation saved with evidence (quarantined provisional memory)."
                    } catch {
                        frontPanelVM.statusBanner = "Unable to save observation to local memory store."
                    }
                }
            },
            onViewScanData: {
                frontPanelVM.stopAudioPlayback()
                activeSheet = .waveformMonitor(coordinator.history.first)
            },
            onAddToLibrary: {
                frontPanelVM.stopAudioPlayback()
                if let latest = coordinator.history.first {
                    activeSheet = .guidedPostScan(latest)
                } else {
                    activeSheet = .guidedTrainSetup(frontPanelVM.activeSuggestedHint ?? "")
                }
            },
            onOpenLibrary: {
                frontPanelVM.stopAudioPlayback()
                activeSheet = .myLibrary
            },
            onOpenLearn: {
                frontPanelVM.stopAudioPlayback()
                coordinator.selectedTab = .learn
            },
            onOpenHistory: {
                frontPanelVM.stopAudioPlayback()
                coordinator.selectedTab = .history
            },
            onOpenSettings: {
                frontPanelVM.stopAudioPlayback()
                coordinator.selectedTab = .more
            }
        )
    }

    private func resolveMeasuredWAV(for item: ConsumerScanItem) -> (url: URL?, data: Data?) {
        let mon = coordinator.waveformMonitorRecord(for: item)
        guard !mon.rxSamples.isEmpty else { return (nil, nil) }
        let audibleSamples = LAUserLibraryStore.normalizeSamplesForAudiblePlayback(mon.rxSamples)
        let wavData = WaveAudioIngestion.encodePCM16WAV(
            samples: audibleSamples,
            sampleRate: Int(max(8_000.0, mon.sampleRateHz).rounded())
        )
        let tmpURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("LA_MeasuredScan_\(item.id.uuidString).wav")
        if (try? wavData.write(to: tmpURL, options: .atomic)) != nil {
            return (tmpURL, wavData)
        }
        return (nil, wavData)
    }

    private func resolveNoteLink(title: String, compositionKey: String, scanItem: ConsumerScanItem?) -> LANoteLinkRecord? {
        let noteLibrary = LAExistingMolecularNoteLibraryAdapter()
        let mol = LAMolecule3DKind.resolve(title: title, formula: compositionKey)
        let candidateKeys: [String] = [
            compositionKey,
            title,
            mol.canonicalReferenceID
        ].filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

        for key in candidateKeys {
            if case .found(let desc) = noteLibrary.lookupNote(forCompositionKey: key) {
                return LANoteLinkRecord(
                    substanceID: title,
                    existingNoteID: desc.existingNoteID,
                    noteLibraryVersion: desc.noteLibraryVersion,
                    compositionKey: desc.compositionKey,
                    displayNoteName: desc.displayNoteName,
                    authoritativeFrequenciesHz: desc.baseFrequenciesHz,
                    isActive: true,
                    generatedFromClaimedIdentity: false
                )
            }
        }
        if let item = scanItem,
           let profile = ReferenceLiquidProfile.matchingProfile(for: item),
           case .found(let desc) = noteLibrary.lookupNote(forCompositionKey: profile.id) {
            return LANoteLinkRecord(
                substanceID: title,
                existingNoteID: desc.existingNoteID,
                noteLibraryVersion: desc.noteLibraryVersion,
                compositionKey: desc.compositionKey,
                displayNoteName: desc.displayNoteName,
                authoritativeFrequenciesHz: desc.baseFrequenciesHz,
                isActive: true,
                generatedFromClaimedIdentity: false
            )
        }
        return nil
    }

    private func makeFullSignalSnapshot(for item: ConsumerScanItem) -> LAFullSignalAcousticSnapshot {
        let mon = coordinator.waveformMonitorRecord(for: item)
        let autoSensor = LAAcousticSensorAutoEstimator.estimateFromScan(
            echoArrivalDelayMs: item.measuredFeatures?.echoArrivalDelayMs,
            operatorDistanceMM: item.testModeParameters?.speakerToCupDistanceMM,
            measuredLiquidTempC: item.measuredLiquidTempC ?? frontPanelVM.acousticDistanceAndTemp?.estimatedLiquidTempC,
            measuredAmbientTempC: item.measuredAmbientTempC,
            rxSamples: mon.rxSamples.isEmpty ? nil : mon.rxSamples,
            txSamples: mon.txSamples.isEmpty ? nil : mon.txSamples,
            sampleRate: max(8_000.0, mon.sampleRateHz),
            regressionState: benchRegressionStore.load()
        )
        return LAMultimodalExtractorBridge.makeFullSignalSnapshot(from: item, autoSensor: autoSensor)
    }

    private func evaluateMultimodalIdentification(for item: ConsumerScanItem) -> (evaluation: LAPersonalMatchEvaluation, snapshot: LAFullSignalAcousticSnapshot, records: [LAMultimodalLiquidRecord]) {
        let snap = makeFullSignalSnapshot(for: item)
        let records = multimodalLibraryStore.loadAll()

        // 1. Check frozen Validated Acoustic Compiler Library first (Clarification B: acoustic classification, not chemical proof)
        let compilerResult = coordinator.classifyWithCompiler(scanItem: item)
        if let acceptedID = compilerResult.acceptedChemicalRecordID,
           let rec = coordinator.compilerStore.chemicalRecord(id: acceptedID) {
            let eval = LAPersonalMatchEvaluation(
                status: .validatedAcousticClassification,
                matchedProfileID: nil,
                matchedProfileName: rec.commonName,
                provenanceBadge: LALibraryProvenanceBadge.validatedAcousticClassification.rawValue,
                screenHeadline: "\(rec.commonName) — Validated Acoustic Classification",
                spokenAnnouncement: "Liquid identified: \(rec.commonName).",
                normalizedRangeDistance: nil,
                nearestCandidateName: rec.commonName,
                plainEnglishReason: "Matched validated Acoustic Compiler profile for '\(rec.commonName)' (\(rec.formula ?? rec.id)). Acoustic classification only; not independent chemical confirmation.",
                claimsIndependentChemicalConfirmation: false
            )
            return (eval, snap, records)
        }

        // 2. Check range-based Multimodal Personal Library (LA-TRAIN-GUIDED-001 + Amendment A/B)
        let personalEval = LARangeBasedAcousticMatcher.evaluate(
            observation: snap.observation,
            profiles: records.map(\.personalRangeProfile)
        )
        if personalEval.status != .notIdentified {
            return (personalEval, snap, records)
        }

        // 3. Fallback to legacy stationary calibrated reference match if active
        if item.status == .referenceMatch {
            let eval = LAPersonalMatchEvaluation(
                status: .personalSignatureMatch,
                matchedProfileID: nil,
                matchedProfileName: item.title,
                provenanceBadge: "Calibrated Stationary Reference Match",
                screenHeadline: "This sounds like your \(item.title)!",
                spokenAnnouncement: "This sounds like your \(item.title)!",
                normalizedRangeDistance: nil,
                nearestCandidateName: item.title,
                plainEnglishReason: "Matched calibrated stationary acoustic prototype for '\(item.title)'.",
                claimsIndependentChemicalConfirmation: false
            )
            return (eval, snap, records)
        }

        return (personalEval, snap, records)
    }

    private func resolveIdentification(for item: ConsumerScanItem) -> (isIdentified: Bool, title: String, formula: String) {
        let res = evaluateMultimodalIdentification(for: item)
        if res.evaluation.status != .notIdentified, let name = res.evaluation.matchedProfileName {
            let link = LACatalogIdentityLinker.resolve(forDisplayName: name)
            return (true, name, link.formulaDisplay ?? "")
        }
        return (false, res.evaluation.nearestCandidateName ?? item.topCandidateName ?? "Unknown Liquid", "")
    }

    @ViewBuilder
    private func guidedPostScanSheetView(for item: ConsumerScanItem) -> some View {
        let evalBundle = evaluateMultimodalIdentification(for: item)
        let mon = coordinator.waveformMonitorRecord(for: item)
        let autoSensor = LAAcousticSensorAutoEstimator.estimateFromScan(
            echoArrivalDelayMs: item.measuredFeatures?.echoArrivalDelayMs,
            operatorDistanceMM: item.testModeParameters?.speakerToCupDistanceMM,
            measuredLiquidTempC: item.measuredLiquidTempC ?? frontPanelVM.acousticDistanceAndTemp?.estimatedLiquidTempC,
            measuredAmbientTempC: item.measuredAmbientTempC,
            rxSamples: mon.rxSamples.isEmpty ? nil : mon.rxSamples,
            txSamples: mon.txSamples.isEmpty ? nil : mon.txSamples,
            sampleRate: max(8_000.0, mon.sampleRateHz),
            regressionState: benchRegressionStore.load()
        )
        let wav = resolveMeasuredWAV(for: item)
        let eyesOffer = LAConditionalEyesCoordinator.evaluateVisualEscalation(
            acousticResult: evalBundle.evaluation,
            candidateRecords: evalBundle.records,
            competingCandidateIDs: evalBundle.records.map(\.id)
        )

        LABuild63PostScanSheet(
            scanItem: item,
            snapshot: evalBundle.snapshot,
            acousticEvaluation: evalBundle.evaluation,
            eyesOffer: eyesOffer,
            autoDistanceAndTemp: autoSensor,
            measuredWAVURL: wav.url,
            measuredWAVData: wav.data,
            multimodalStore: multimodalLibraryStore,
            onSpeak: { phrase in
                coordinator.speakGuidedAnnouncement(phrase)
            },
            onStopSpeak: {
                coordinator.stopVoiceAnnouncement()
            },
            onSavedRefresh: {
                syncFrontPanelFromCoordinator()
            },
            onTrainGuided: { suggested in
                activeSheet = .guidedTrainSetup(suggested)
            },
            onViewTechnicalReport: {
                suppressGuidedSheetForScanID = item.id
                coordinator.flowStep = .result(item)
            }
        )
    }

    private func saveScanToUserLibrary(
        item: ConsumerScanItem,
        name: String,
        molecule: LAMolecule3DKind,
        autoSensor: LAAcousticDistanceAndTempReading,
        wavData: Data?
    ) {
        let resolvedMol = molecule == .unknown ? LAMolecule3DKind.resolve(title: name, formula: nil) : molecule
        let canonicalID: String? = (resolvedMol != .unknown) ? resolvedMol.canonicalReferenceID : nil
        let noteLink = resolveNoteLink(title: name, compositionKey: canonicalID ?? name, scanItem: item)

        let entry = LAUserLibraryEntry(
            displayName: name,
            formula: resolvedMol != .unknown ? resolvedMol.rawValue : "Custom",
            canonicalTargetID: canonicalID,
            molecule3DKind: resolvedMol,
            dominantPeakHz: item.measuredPeakHz,
            spectralCentroidHz: item.measuredCentroidHz,
            decayDBPerSec: item.measuredDecayDBPerSec,
            highFreqScatterDB: item.measuredFeatures?.highFreqBubbleScatterDB ?? 0.0,
            subBandShapeDB: item.measuredFeatures?.subBandShapeDB ?? [],
            acousticDistanceMM: autoSensor.distanceMM > 0 ? autoSensor.distanceMM : nil,
            liquidTempC: autoSensor.estimatedLiquidTempC,
            temperatureStatus: autoSensor.temperatureStatus,
            assignedNoteDisplay: noteLink?.displayNoteName,
            noteFrequenciesHz: noteLink?.authoritativeFrequenciesHz ?? [],
            rawWavSHA256: item.rawWavSHA256,
            sourceStatusLabel: "User-Added (User Discretion)"
        )
        _ = userLibraryStore.upsert(entry, wavData: wavData)

        // Update Home Panel immediately with saved chemical, unique 3D model, acoustic signature & note.
        // My Liquid Library uses its own LAUserLibraryMatcher so every liquid (including Hydrogen Peroxide,
        // Cooking Oil, Milk, Simple Syrup, and custom liquids) saves & recognizes cleanly without triggering
        // frozen B1 CanonicalReferenceRegistry alerts.
        let wavURL = userLibraryStore.wavURL(for: entry) ?? resolveMeasuredWAV(for: item).url
        frontPanelVM.validatedLibraryCount = activeLiquidLibraryCount
        frontPanelVM.acousticDistanceAndTemp = autoSensor
        frontPanelVM.applySecureOutcome(
            .liquidIdentified(
                substanceID: name,
                compositionKey: entry.formula,
                sessionID: item.measurementSessionID ?? item.id.uuidString,
                challengeTokenDigest: item.rawWavSHA256 ?? "",
                modelVersion: "Build-59-User-Library",
                downstreamNoteLink: noteLink,
                traceDigestSHA256: item.rawWavSHA256 ?? ""
            ),
            measuredWAVURL: wavURL,
            estimatedLiquidTempC: autoSensor.estimatedLiquidTempC,
            estimatedLiquidTempUncertaintyC: autoSensor.estimatedLiquidTempUncertaintyC,
            temperatureStatus: autoSensor.temperatureStatus
        )
        frontPanelVM.statusBanner = "Saved '\(name)' to My Library (Signature + 3D Model)."
    }

    private func syncFrontPanelFromCoordinator() {
        frontPanelVM.validatedLibraryCount = activeLiquidLibraryCount
        frontPanelVM.isScanning = (coordinator.flowStep == .scanning)

        guard let latest = coordinator.history.first else { return }

        // Automatic matched-filter + linear-regression Acoustic Distance & Acoustic Thermometer attached to every scan.
        let latestMon = coordinator.waveformMonitorRecord(for: latest)
        let autoSensor = LAAcousticSensorAutoEstimator.estimateFromScan(
            echoArrivalDelayMs: latest.measuredFeatures?.echoArrivalDelayMs,
            operatorDistanceMM: latest.testModeParameters?.speakerToCupDistanceMM,
            measuredLiquidTempC: latest.measuredLiquidTempC,
            measuredAmbientTempC: latest.measuredAmbientTempC,
            rxSamples: latestMon.rxSamples.isEmpty ? nil : latestMon.rxSamples,
            txSamples: latestMon.txSamples.isEmpty ? nil : latestMon.txSamples,
            sampleRate: max(8_000.0, latestMon.sampleRateHz),
            regressionState: benchRegressionStore.load()
        )
        if autoSensor.distanceMM > 0 || autoSensor.estimatedLiquidTempC != nil || autoSensor.airPathAcousticTempC != nil {
            frontPanelVM.acousticDistanceAndTemp = autoSensor
        }

        let measuredWAVURL = resolveMeasuredWAV(for: latest).url
        let liquidTempC = autoSensor.estimatedLiquidTempC
        let tempStatus = autoSensor.temperatureStatus
        let idInfo = resolveIdentification(for: latest)

        if idInfo.isIdentified {
            let noteLink = resolveNoteLink(title: idInfo.title, compositionKey: idInfo.formula, scanItem: latest)
            frontPanelVM.applySecureOutcome(
                .liquidIdentified(
                    substanceID: idInfo.title,
                    compositionKey: idInfo.formula,
                    sessionID: latest.measurementSessionID ?? latest.id.uuidString,
                    challengeTokenDigest: latest.rawWavSHA256 ?? "",
                    modelVersion: "Build-59-Live-Scan",
                    downstreamNoteLink: noteLink,
                    traceDigestSHA256: latest.rawWavSHA256 ?? ""
                ),
                measuredWAVURL: measuredWAVURL,
                estimatedLiquidTempC: liquidTempC,
                estimatedLiquidTempUncertaintyC: liquidTempC != nil ? 0.2 : nil,
                temperatureStatus: tempStatus
            )
        } else {
            frontPanelVM.applySecureOutcome(
                .provisionalOrUnknown(
                    proposedCandidate: latest.topCandidateName,
                    acquisitionMode: .liveActiveProbe,
                    physicalIdentityStatus: .unverified,
                    reason: latest.status.rawValue,
                    enrolledInClassifier: false
                ),
                measuredWAVURL: measuredWAVURL,
                estimatedLiquidTempC: liquidTempC,
                estimatedLiquidTempUncertaintyC: liquidTempC != nil ? 0.2 : nil,
                temperatureStatus: tempStatus
            )
        }
    }

    private func openLatestResultOrHistory() {
        if let latest = coordinator.history.first {
            coordinator.stopVoiceAnnouncement()
            withAnimation(.easeInOut(duration: 0.24)) {
                activeCompositionItem = latest
            }
        } else {
            coordinator.beginScan()
        }
    }

    private func openLatestChemicalTune() {
        if let latest = coordinator.history.first {
            coordinator.stopVoiceAnnouncement()
            coordinator.tunePlayer.stop()
            withAnimation(.easeInOut(duration: 0.24)) {
                activeTuneItem = latest
            }
            coordinator.tunePlayer.togglePlayPause(for: latest)
        } else {
            coordinator.beginScan()
        }
    }

    // MARK: - 1. SCANNING Screen (Camera-Free Acoustic Sonar)

    private var scanningScreen: some View {
        ZStack {
            LinearGradient(
                colors: [
                    LiquidAnalyzerPalette.deepSpaceStart,
                    LiquidAnalyzerPalette.deepSpaceEnd,
                    LiquidAnalyzerPalette.deepSpaceStart
                ],
                startPoint: .top,
                endPoint: .bottom
            )
            .ignoresSafeArea()

            VStack(spacing: 0) {
                topBrandHeader(showBackButton: false, showSettingsGear: false, onBack: nil)

                Spacer()

                BlueScanningSonarView()
                    .frame(height: 250)

                VStack(spacing: 8) {
                    Text(coordinator.scanningStatusTitle)
                        .font(.system(size: 22, weight: .bold, design: .rounded))
                        .foregroundStyle(.white)
                        .multilineTextAlignment(.center)

                    Text(coordinator.scanningStatusSubtitle)
                        .font(.subheadline)
                        .foregroundStyle(.white.opacity(0.74))
                        .multilineTextAlignment(.center)
                }
                .padding(.top, 16)

                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule(style: .continuous)
                            .fill(Color.white.opacity(0.14))
                            .frame(height: 12)

                        Capsule(style: .continuous)
                            .fill(
                                LinearGradient(
                                    colors: [LiquidAnalyzerPalette.scanBlue, LiquidAnalyzerPalette.scanCyan],
                                    startPoint: .leading,
                                    endPoint: .trailing
                                )
                            )
                            .frame(
                                width: max(22, geo.size.width * CGFloat(min(1.0, max(0.05, coordinator.scanProgress)))),
                                height: 12
                            )
                            .animation(.easeOut(duration: 0.22), value: coordinator.scanProgress)
                    }
                }
                .frame(height: 12)
                .padding(.horizontal, 44)
                .padding(.top, 28)

                Spacer()

                Button(action: {
                    coordinator.cancelActiveScan()
                }) {
                    Text("Cancel")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.white.opacity(0.90))
                        .padding(.horizontal, 34)
                        .padding(.vertical, 12)
                        .background(
                            Capsule(style: .continuous)
                                .fill(Color.white.opacity(0.12))
                        )
                }
                .buttonStyle(.plain)
                .padding(.bottom, 28)
            }
        }
    }

    // MARK: - 3A. Dedicated Chemical Composition Screen & Card (Photo-Free)

    private func chemicalCompositionScreen(for item: ConsumerScanItem) -> some View {
        VStack(spacing: 0) {
            topBrandHeader(showBackButton: true, showSettingsGear: true) {
                withAnimation(.easeInOut(duration: 0.22)) {
                    activeCompositionItem = nil
                }
            }

            ScrollView {
                VStack(spacing: 16) {
                    VStack(spacing: 6) {
                        HStack(spacing: 8) {
                            Text("Chemical Composition")
                                .font(.system(size: 26, weight: .heavy, design: .rounded))
                                .foregroundStyle(Color(red: 0.06, green: 0.11, blue: 0.22))

                            Button(action: {
                                coordinator.speakResultOnDemand(for: item)
                            }) {
                                Image(systemName: "speaker.wave.2.fill")
                                    .font(.system(size: 16, weight: .semibold))
                                    .foregroundStyle(LiquidAnalyzerPalette.scanBlue)
                                    .padding(8)
                                    .background(
                                        Circle()
                                            .fill(LiquidAnalyzerPalette.scanBlue.opacity(0.12))
                                    )
                                    .contentShape(Circle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("Speak Chemical Result")
                        }

                        Text(
                            item.status == .referenceMatch
                                ? "\(item.title) • \(item.formulaDisplay)"
                                : "Latest Scan Status: \(item.title)"
                        )
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Color(red: 0.30, green: 0.36, blue: 0.46))
                        .multilineTextAlignment(.center)
                    }
                    .padding(.top, 14)
                    .padding(.horizontal, 18)

                    chemicalCompositionCard(for: item)

                    HStack(spacing: 10) {
                        Button(action: {
                            activeCompositionItem = nil
                            coordinator.openGuidedComparatorWizard()
                        }) {
                            Label("3-Step Comparator", systemImage: "checklist.checked")
                                .font(.subheadline.weight(.bold))
                                .foregroundStyle(.white)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 13)
                                .background(
                                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                                        .fill(LiquidAnalyzerPalette.resultGreenStart)
                                )
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)

                        Button(action: {
                            activeCompositionItem = nil
                            coordinator.openCameraAiming(graceDelaySeconds: 0.9)
                        }) {
                            Label("Scan Again", systemImage: "camera.viewfinder")
                                .font(.subheadline.weight(.bold))
                                .foregroundStyle(LiquidAnalyzerPalette.scanBlue)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 13)
                                .background(
                                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                                        .fill(LiquidAnalyzerPalette.scanBlue.opacity(0.12))
                                )
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(.horizontal, 16)
                    .padding(.bottom, 28)
                }
            }
            .background(Color(red: 0.95, green: 0.97, blue: 1.00))
        }
    }

    @ViewBuilder
    private func chemicalCompositionCard(for item: ConsumerScanItem) -> some View {
        let matchedProfile = ReferenceLiquidProfile.matchingProfile(for: item)
        let effectiveConstituents = !item.constituents.isEmpty
            ? item.constituents
            : (matchedProfile?.constituents ?? [])

        if item.status == .referenceMatch {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Label("Chemical Composition", systemImage: "atom")
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(LiquidAnalyzerPalette.compositionOrange)
                    Spacer()
                    Text("Reference Profile")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(LiquidAnalyzerPalette.resultGreenStart)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(
                            Capsule(style: .continuous)
                                .fill(LiquidAnalyzerPalette.resultGreenStart.opacity(0.14))
                        )
                }

                Divider()

                VStack(alignment: .leading, spacing: 8) {
                    HStack(alignment: .firstTextBaseline) {
                        Text("Molecular Formula")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(Color(red: 0.34, green: 0.40, blue: 0.50))
                        Spacer()
                        Text(item.formulaDisplay)
                            .font(.headline.weight(.heavy))
                            .foregroundStyle(Color(red: 0.08, green: 0.14, blue: 0.24))
                    }

                    HStack(alignment: .firstTextBaseline) {
                        Text("Typical pH Range")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(Color(red: 0.34, green: 0.40, blue: 0.50))
                        Spacer()
                        Text(matchedProfile?.typicalPHRange ?? "Experimental Reference")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(Color(red: 0.14, green: 0.22, blue: 0.36))
                            .multilineTextAlignment(.trailing)
                    }

                    if let category = matchedProfile?.categorySummary {
                        HStack(alignment: .firstTextBaseline) {
                            Text("Molecular Class")
                                .font(.caption.weight(.bold))
                                .foregroundStyle(Color(red: 0.34, green: 0.40, blue: 0.50))
                            Spacer()
                            Text(category)
                                .font(.caption2.weight(.medium))
                                .foregroundStyle(Color(red: 0.26, green: 0.32, blue: 0.42))
                                .multilineTextAlignment(.trailing)
                        }
                    }
                }
                .padding(12)
                .background(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(Color.white.opacity(0.85))
                )

                if !effectiveConstituents.isEmpty {
                    Text("Key Constituents")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(Color(red: 0.30, green: 0.36, blue: 0.46))

                    ForEach(effectiveConstituents) { constituent in
                        HStack(alignment: .firstTextBaseline, spacing: 10) {
                            Text(constituent.symbol)
                                .font(.headline.weight(.bold))
                                .foregroundStyle(Color(red: 0.10, green: 0.15, blue: 0.24))
                            Spacer()
                            VStack(alignment: .trailing, spacing: 2) {
                                Text(constituent.name)
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(Color(red: 0.16, green: 0.20, blue: 0.28))
                                Text(constituent.roleDescription)
                                    .font(.caption2)
                                    .foregroundStyle(Color(red: 0.40, green: 0.45, blue: 0.54))
                                    .multilineTextAlignment(.trailing)
                            }
                        }
                        .padding(.vertical, 2)
                    }
                }

                if let profile = matchedProfile, !profile.typicalCompositionBreakdown.isEmpty {
                    Divider()

                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text("Typical Literature Composition")
                                .font(.caption.weight(.bold))
                                .foregroundStyle(Color(red: 0.30, green: 0.36, blue: 0.46))
                            Spacer()
                            Text("Reference Only")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(Color(red: 0.45, green: 0.50, blue: 0.58))
                        }

                        ForEach(profile.typicalCompositionBreakdown, id: \.self) { line in
                            HStack(alignment: .top, spacing: 6) {
                                Text("•")
                                    .font(.caption.weight(.bold))
                                    .foregroundStyle(LiquidAnalyzerPalette.compositionOrange)
                                Text(line)
                                    .font(.caption)
                                    .foregroundStyle(Color(red: 0.22, green: 0.26, blue: 0.34))
                            }
                        }

                        Text(profile.physicalReferenceNote)
                            .font(.caption2)
                            .foregroundStyle(Color(red: 0.38, green: 0.44, blue: 0.54))
                            .padding(.top, 4)
                    }
                }
            }
            .padding(16)
            .background(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(LiquidAnalyzerPalette.compositionWarmBg)
                    .overlay(
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .stroke(LiquidAnalyzerPalette.compositionOrange.opacity(0.30), lineWidth: 1)
                    )
            )
            .padding(.horizontal, 16)
        } else {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: item.status == .emptyContainer ? "cup.and.saucer" : "flask")
                        .font(.system(size: 20, weight: .bold))
                        .foregroundStyle(LiquidAnalyzerPalette.compositionOrange)
                        .frame(width: 34, height: 34)
                        .background(
                            Circle()
                                .fill(LiquidAnalyzerPalette.compositionOrange.opacity(0.14))
                        )

                    VStack(alignment: .leading, spacing: 3) {
                        Text(item.status == .emptyContainer ? "Dry Vessel Baseline" : "Measured Acoustic Signature")
                            .font(.subheadline.weight(.bold))
                            .foregroundStyle(Color(red: 0.12, green: 0.16, blue: 0.24))
                        Text(inconclusiveCompositionSubtitle(for: item))
                            .font(.caption)
                            .foregroundStyle(Color(red: 0.36, green: 0.42, blue: 0.52))
                    }
                }

                Divider()

                VStack(alignment: .leading, spacing: 8) {
                    compositionGuidanceRow(
                        icon: "drop.halffull",
                        title: "Best Phone-Only Targets",
                        detail: "Colored, cloudy, viscous, or fizzy liquids (Milk, Cooking Oil, Coffee, Cola, Red Wine, Citrus Juice, Iced Tea, Sparkling Water)."
                    )
                    compositionGuidanceRow(
                        icon: "checklist.checked",
                        title: "Clear Liquids Require Stationary Comparison",
                        detail: "Airborne phone audio cannot identify clear liquids cold. Keep the phone and identical cup stationary and lock Empty Cup → Water Blank → Sample."
                    )
                    compositionGuidanceRow(
                        icon: "sun.max.fill",
                        title: "Check Lighting & Calibration",
                        detail: "Use even lighting without harsh reflections, keep the container steady, and re-run Step 1 (Empty Cup) if the glass was moved."
                    )
                }
            }
            .padding(16)
            .background(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(Color(red: 0.99, green: 0.97, blue: 0.94))
                    .overlay(
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .stroke(LiquidAnalyzerPalette.compositionOrange.opacity(0.28), lineWidth: 1)
                    )
            )
            .padding(.horizontal, 16)
        }
    }

    private func inconclusiveCompositionSubtitle(for item: ConsumerScanItem) -> String {
        switch item.status {
        case .emptyContainer:
            return "Empty Container / Low Coupling — no liquid load detected above dry shell baseline."
        case .nonLiquidMaterial:
            return "Solid or non-liquid surface detected — aim directly into an open liquid container."
        case .unclearScan:
            return "Audio reflection was too quiet, noisy, or clipped to compute a reliable profile."
        case .unmatchedSignature:
            if item.modeAScreeningState == .rejectedBaselineMismatch {
                return "Saved Empty Cup baseline drifted — re-run Step 1 (Empty Cup) in your current setup."
            }
            if item.modeAScreeningState == .liquidLoaded {
                return "Liquid load detected above Empty Cup, but chemical class was not matched."
            }
            return "No validated chemical match — uncalibrated clear glass and clear liquids cannot be separated cold."
        case .referenceMatch:
            return item.formulaDisplay
        }
    }

    private func compositionGuidanceRow(icon: String, title: String, detail: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: icon)
                .font(.caption.weight(.bold))
                .foregroundStyle(LiquidAnalyzerPalette.compositionOrange)
                .frame(width: 18, alignment: .center)
                .padding(.top, 2)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.caption.weight(.bold))
                    .foregroundStyle(Color(red: 0.14, green: 0.18, blue: 0.28))
                Text(detail)
                    .font(.caption2)
                    .foregroundStyle(Color(red: 0.36, green: 0.42, blue: 0.52))
            }
        }
    }

    // MARK: - 3. RESULT Screen (Measured-Response Acoustic Lab Dashboard)

    @ViewBuilder
    private func chemicalSignatureAndMusicalNoteCard(
        item: ConsumerScanItem,
        response: AcousticResponseResult
    ) -> some View {
        let signalNote = SignalMusicalNote.from(item: item)
        let isValidatedMatch = (item.status == .referenceMatch)
        let formulaBadge = LibraryVoiceRecitationFormatter.formulaStatusBadge(for: item)
        let summaryCaption = LibraryVoiceRecitationFormatter.recitationCardCaption(for: item)

        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .center, spacing: 10) {
                Image(systemName: "atom")
                    .font(.system(size: 18, weight: .bold))
                    .foregroundStyle(isValidatedMatch ? LiquidAnalyzerPalette.resultGreenStart : LiquidAnalyzerPalette.tunePurple)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Chemical Signature & Musical Note")
                        .font(.subheadline.weight(.heavy))
                        .foregroundStyle(Color(red: 0.08, green: 0.14, blue: 0.26))
                    Text(isValidatedMatch ? "Validated Library Match • Stored Formula" : "Measured Acoustic Signature (Bounded)")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button(action: {
                    coordinator.speakResultOnDemand(for: item)
                }) {
                    Image(systemName: "speaker.wave.2.fill")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(LiquidAnalyzerPalette.scanBlue)
                        .padding(8)
                        .background(Circle().fill(LiquidAnalyzerPalette.scanBlue.opacity(0.12)))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Speak Scan Result")
            }

            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(item.title)
                        .font(.headline.weight(.bold))
                        .foregroundStyle(Color(red: 0.08, green: 0.14, blue: 0.26))
                    Spacer()
                    if isValidatedMatch, !item.formulaDisplay.isEmpty {
                        Text(item.formulaDisplay)
                            .font(.subheadline.weight(.heavy))
                            .foregroundStyle(LiquidAnalyzerPalette.scanBlue)
                    }
                }
                Text(summaryCaption)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                if let badge = formulaBadge {
                    Text(badge)
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(LiquidAnalyzerPalette.scanBlue)
                }
            }

            Divider()
            if isValidatedMatch {
                let uniqueProfile = ChemicalTuneSynthesizer.uniqueLiquidSignature(for: item)
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            Image(systemName: "music.note")
                                .font(.caption.weight(.bold))
                                .foregroundStyle(LiquidAnalyzerPalette.tunePurple)
                            Text("Liquid Musical Signature: \(item.title) • \(item.formulaDisplay) (\(signalNote.noteName))")
                                .font(.caption.weight(.bold))
                                .foregroundStyle(Color(red: 0.10, green: 0.16, blue: 0.28))
                        }
                        Text("\(uniqueProfile.subtitle) • Stored in library for 3D acoustic imaging")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                }

                HStack(spacing: 10) {
                    Button(action: {
                        coordinator.stopVoiceAnnouncement()
                        withAnimation(.easeInOut(duration: 0.24)) {
                            activeTuneItem = item
                        }
                        coordinator.tunePlayer.togglePlayPause(for: item)
                    }) {
                        HStack(spacing: 8) {
                            Image(systemName: "music.note")
                                .font(.subheadline.weight(.bold))
                            Text("Hear \(item.title) Note")
                                .font(.subheadline.weight(.bold))
                            Spacer()
                            Image(systemName: "play.circle.fill")
                                .font(.system(size: 18, weight: .semibold))
                        }
                        .foregroundStyle(.white)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 11)
                        .background(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .fill(
                                    LinearGradient(
                                        colors: [LiquidAnalyzerPalette.scanBlue, LiquidAnalyzerPalette.tunePurple],
                                        startPoint: .leading,
                                        endPoint: .trailing
                                    )
                                )
                        )
                    }
                    .buttonStyle(.plain)

                    Button(action: {
                        coordinator.stopVoiceAnnouncement()
                        withAnimation(.easeInOut(duration: 0.22)) {
                            activeCompositionItem = item
                        }
                    }) {
                        Label("Formula", systemImage: "atom")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(LiquidAnalyzerPalette.scanBlue)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 11)
                            .background(
                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    .fill(LiquidAnalyzerPalette.scanBlue.opacity(0.12))
                            )
                    }
                    .buttonStyle(.plain)
                }
            } else {
                HStack(spacing: 8) {
                    Image(systemName: "speaker.slash.fill")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(.secondary)
                    Text("Musical Note: Silent — capture and identify a liquid to unlock and store its unique sound.")
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(.secondary)
                }
            }
        }
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(Color.white)
                .overlay(
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .stroke(LiquidAnalyzerPalette.tunePurple.opacity(0.22), lineWidth: 1.2)
                )
                .shadow(color: Color.black.opacity(0.05), radius: 8, y: 3)
        )
    }

    private func resultScreen(for item: ConsumerScanItem) -> some View {
        let batchMembers: [ConsumerScanItem] = {
            guard let bID = item.batchRunID, !bID.isEmpty, (item.batchTotalCount ?? 1) > 1 else {
                return []
            }
            return coordinator.history.filter { $0.batchRunID == bID }
        }()
        let response = AcousticResponseResult.from(
            scanItem: item,
            batchMembers: batchMembers
        )
        let baselineComparison: BaselineComparisonSummary? = {
            guard let baseProto = coordinator.activeReferenceBaseline else { return nil }
            let refResponse = AcousticResponseResult.from(prototype: baseProto)
            return BaselineComparisonSummary.compare(
                reference: refResponse,
                current: response,
                referenceLabel: "Reference Baseline",
                currentLabel: "Scan #\(response.scanNumber)"
            )
        }()
        let isCurrentScanBaseline = (coordinator.activeReferenceBaseline?.id == item.id)
        let compilerResult = coordinator.classifyWithCompiler(scanItem: item)
        let matchedChemicalRecord: ChemicalRecord? = compilerResult.acceptedChemicalRecordID.flatMap {
            coordinator.compilerStore.chemicalRecord(id: $0)
        }

        return VStack(spacing: 0) {
            topBrandHeader(showBackButton: true, showSettingsGear: true) {
                coordinator.returnToHome()
            }

            ScrollView {
                VStack(spacing: 16) {
                    VStack(spacing: 0) {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                HStack(spacing: 8) {
                                    Text("Acoustic Response Report")
                                        .font(.title3.weight(.bold))
                                        .foregroundStyle(.white)
                                    Text("✓ Auto-Saved")
                                        .font(.caption2.weight(.heavy))
                                        .foregroundStyle(.white)
                                        .padding(.horizontal, 8)
                                        .padding(.vertical, 3)
                                        .background(Capsule().fill(Color.white.opacity(0.24)))
                                }
                                Text("Scan #\(response.scanNumber) • \(response.measurementGeometry)")
                                    .font(.caption.weight(.medium))
                                    .foregroundStyle(.white.opacity(0.86))
                            }
                            Spacer()
                            Image(systemName: response.overallValidity == .valid ? "waveform.circle.fill" : "exclamationmark.triangle.fill")
                                .font(.system(size: 26, weight: .bold))
                                .foregroundStyle(.white)
                        }
                        .padding(.horizontal, 20)
                        .padding(.vertical, 15)
                        .background(
                            LinearGradient(
                                colors: response.overallValidity == .valid
                                    ? [LiquidAnalyzerPalette.scanBlue, LiquidAnalyzerPalette.scanCyan]
                                    : [LiquidAnalyzerPalette.compositionOrange, Color(red: 0.85, green: 0.36, blue: 0.14)],
                                startPoint: .leading,
                                endPoint: .trailing
                            )
                        )

                        VStack(spacing: 14) {
                            // Signature Brand Card: Identification, Chemical Signature & 1-Tap Musical Note (User-Discretion)
                            chemicalSignatureAndMusicalNoteCard(
                                item: item,
                                response: response
                            )
                            .padding(.horizontal, 16)
                            .padding(.top, 14)

                            // 1-Tap Reference Baseline Control (Change #1)
                            if item.measuredFeatures != nil {
                                HStack(spacing: 10) {
                                    Button(action: {
                                        coordinator.setReferenceBaseline(from: item)
                                    }) {
                                        HStack(spacing: 8) {
                                            Image(systemName: isCurrentScanBaseline ? "checkmark.circle.fill" : "bookmark.fill")
                                                .font(.subheadline.weight(.bold))
                                            Text(isCurrentScanBaseline ? "Active Reference Baseline" : "Set as Reference Baseline")
                                                .font(.subheadline.weight(.bold))
                                        }
                                        .foregroundStyle(isCurrentScanBaseline ? LiquidAnalyzerPalette.resultGreenStart : .white)
                                        .frame(maxWidth: .infinity)
                                        .padding(.vertical, 11)
                                        .background(
                                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                                .fill(
                                                    isCurrentScanBaseline
                                                        ? LiquidAnalyzerPalette.resultGreenStart.opacity(0.14)
                                                        : LiquidAnalyzerPalette.scanBlue
                                                )
                                        )
                                    }
                                    .buttonStyle(.plain)

                                    if coordinator.activeReferenceBaseline != nil {
                                        Button(action: {
                                            coordinator.selectedTab = .library
                                        }) {
                                            Label("Compare", systemImage: "arrow.left.arrow.right")
                                                .font(.caption.weight(.bold))
                                                .foregroundStyle(LiquidAnalyzerPalette.scanBlue)
                                                .padding(.horizontal, 12)
                                                .padding(.vertical, 11)
                                                .background(
                                                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                                                        .fill(LiquidAnalyzerPalette.scanBlue.opacity(0.12))
                                                )
                                        }
                                        .buttonStyle(.plain)
                                    }
                                }
                                .padding(.horizontal, 16)
                            }

                            CompilerTranslationCardView(
                                compilerResult: compilerResult,
                                chemicalRecord: matchedChemicalRecord,
                                onOpenTrainLab: {
                                    coordinator.selectedTab = .library
                                }
                            )

                            if let tempInsignia = item.temperatureInsignia {
                                HStack(spacing: 8) {
                                    Text("Temperature State")
                                        .font(.caption.weight(.bold))
                                        .foregroundStyle(Color(red: 0.14, green: 0.20, blue: 0.32))
                                    Spacer()
                                    TemperatureInsigniaBadgeView(assessment: tempInsignia)
                                }
                                .padding(.horizontal, 14)
                                .padding(.vertical, 10)
                                .background(
                                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                                        .fill(Color.white)
                                )
                                .padding(.horizontal, 16)
                            }

                            BoundedReasoningSummaryCardView(
                                bundle: coordinator.resolveOrEvaluateBoundedBundle(for: item)
                            )
                            .padding(.horizontal, 16)

                            AcousticResponseDashboardView(
                                result: response,
                                comparison: baselineComparison
                            )
                                .padding(.top, item.measuredFeatures == nil ? 14 : 0)

                            if let feat = item.measuredFeatures {
                                DisclosureGroup("Raw Telemetry & CSV Export") {
                                    r1TelemetryContent(item: item, feat: feat)
                                }
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(Color(red: 0.24, green: 0.30, blue: 0.42))
                                .padding(.horizontal, 16)
                                .padding(.vertical, 10)
                                .background(
                                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                                        .fill(Color(red: 0.96, green: 0.97, blue: 0.99))
                                )
                                .padding(.horizontal, 16)
                            }

                            Button(action: {
                                activeSheet = .waveformMonitor(item)
                            }) {
                                HStack(spacing: 10) {
                                    Image(systemName: "waveform.path.ecg")
                                        .font(.system(size: 16, weight: .bold))
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text("Inspect in Waveform Monitor")
                                            .font(.subheadline.weight(.bold))
                                        Text("Read-only TX ref, recorded RX, library overlay & complete-path loss")
                                            .font(.caption2)
                                            .foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                    Image(systemName: "chevron.right")
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(.secondary)
                                }
                                .padding(.horizontal, 14)
                                .padding(.vertical, 10)
                                .background(
                                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                                        .fill(Color.secondary.opacity(0.08))
                                )
                            }
                            .buttonStyle(.plain)
                            .padding(.horizontal, 16)

                            VStack(spacing: 10) {
                                HStack(spacing: 10) {
                                    Button(action: {
                                        coordinator.beginScan()
                                    }) {
                                        Label("Scan Again (1×)", systemImage: "waveform")
                                            .font(.subheadline.weight(.bold))
                                            .foregroundStyle(.white)
                                            .frame(maxWidth: .infinity)
                                            .padding(.vertical, 11)
                                            .background(
                                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                                    .fill(LiquidAnalyzerPalette.scanBlue)
                                            )
                                    }
                                    .buttonStyle(.plain)

                                    Button(action: {
                                        coordinator.startRepeatabilityGateR1Batch(count: 20)
                                    }) {
                                        Label("RUN 20× BATCH", systemImage: "repeat.circle.fill")
                                            .font(.subheadline.weight(.bold))
                                            .foregroundStyle(.white)
                                            .frame(maxWidth: .infinity)
                                            .padding(.vertical, 11)
                                            .background(
                                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                                    .fill(LiquidAnalyzerPalette.resultGreenStart)
                                            )
                                    }
                                    .buttonStyle(.plain)
                                }
                                .padding(.horizontal, 16)
                            }
                            .padding(.bottom, 16)
                        }
                        .background(Color.white)
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
                    .shadow(color: Color.black.opacity(0.10), radius: 16, y: 6)
                    .padding(.horizontal, 16)
                    .padding(.top, 16)
                    .padding(.bottom, 88)
                }
            }
            .background(Color(red: 0.94, green: 0.96, blue: 0.99))
        }
    }

    // MARK: - Shared Header & Styling Helpers

    private func topBrandHeader(
        showBackButton: Bool,
        showSettingsGear: Bool,
        onBack: (() -> Void)?
    ) -> some View {
        HStack {
            if showBackButton, let onBack {
                Button(action: onBack) {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.92))
                        .frame(width: 32, height: 32)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            } else {
                Color.clear.frame(width: 32, height: 32)
            }

            Spacer()

            HStack(spacing: 7) {
                Image(systemName: "drop.fill")
                    .font(.subheadline)
                    .foregroundStyle(LiquidAnalyzerPalette.scanCyan)
                Text("Liquid Analyzer")
                    .font(.headline.weight(.semibold))
                    .foregroundStyle(.white)
            }

            Spacer()

            if showSettingsGear {
                Button(action: {
                    coordinator.cameraService.stopCamera()
                    coordinator.selectedTab = .more
                }) {
                    Image(systemName: "gearshape.fill")
                        .font(.system(size: 17, weight: .medium))
                        .foregroundStyle(.white.opacity(0.88))
                        .frame(width: 32, height: 32)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            } else {
                Color.clear.frame(width: 32, height: 32)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .background(LiquidAnalyzerPalette.headerNavy)
    }

    private func r1TelemetryContent(item: ConsumerScanItem, feat: ExtractedConsumerFeatures) -> some View {
        let secondarySummary: String = {
            guard !feat.secondaryPeaksHz.isEmpty else { return "None" }
            var parts: [String] = []
            for (idx, hz) in feat.secondaryPeaksHz.enumerated() {
                if idx < feat.secondaryPeakAmplitudesDB.count {
                    parts.append(String(format: "%.0f Hz (%.1f dB)", hz, feat.secondaryPeakAmplitudesDB[idx]))
                } else {
                    parts.append(String(format: "%.0f Hz", hz))
                }
            }
            return parts.joined(separator: ", ")
        }()
        let lockSummary = "\(item.aeAfWbLockState ?? (feat.opticsLocked ? "LOCKED" : "UNLOCKED")) • \(item.targetLockState ?? "CAPTURED")"
        let vectorText = "[\(feat.subBandShapeDB.map { String(format: "%+.1f", $0) }.joined(separator: ","))] • \(feat.featureVectorChecksum)"

        return VStack(alignment: .leading, spacing: 5) {
            Group {
                if let seq = item.scanSequenceNumber {
                    let batchLabel = (item.batchScanIndex != nil && item.batchTotalCount != nil)
                        ? " (\(item.batchScanIndex!)/\(item.batchTotalCount!))"
                        : ""
                    r1Row("Scan #", "#\(seq)\(batchLabel)")
                }
                if let geom = item.geometryCondition {
                    r1Row("Geometry Cohort", geom)
                }
                if let tag = item.controlSeriesTag, tag != ControlSeriesTag.unlabeledBlind.rawValue {
                    r1Row("Control Tag (Audit)", tag)
                }
                r1Row("Lock State", lockSummary)
                r1Row(
                    "Primary Peak",
                    String(
                        format: "%.1f Hz (%.1f dB • persist %.0f%%)",
                        feat.dominantPeakHz,
                        feat.primaryPeakAmplitudeDB,
                        feat.intraScanPersistenceRatio * 100.0
                    )
                )
                r1Row("Secondary Peaks", secondarySummary)
                r1Row(
                    "Amplitude / SNR",
                    String(format: "%.1f dBFS (pk %.1f) • SNR %.1f dB", feat.activeRMSDBFS, feat.peakDBFS, feat.activeSNRDB)
                )
                r1Row(
                    "Echo / Tail SNR",
                    String(format: "Echo %.1f dB (%.1f dBFS) • Tail SNR %.1f dB", feat.echoReturnDB, feat.echoRMSDBFS, feat.tailSNRDB)
                )
                r1Row(
                    "Sync / TOF / HF",
                    String(format: "Sync %+d smp • TOF %.2f ms • HF %.1f dB", feat.alignmentOffsetSamples, feat.echoArrivalDelayMs, feat.highFreqBubbleScatterDB)
                )
            }
            Group {
                r1Row(
                    "Container Mode",
                    String(format: "Cent %.0f Hz • Decay %.0f dB/s • Cav %.1f dB", feat.spectralCentroidHz, feat.decaySlopeDBPerSec, feat.cavityMultipathDB)
                )
                r1Row("Vector / Checksum", vectorText)
                if let de = item.deltaEmptyBaseline, de.compatible {
                    let sText = de.relativeFrequencyShifts.map { $0.map { String(format: "%+.1f%%", $0 * 100.0) } ?? "NaN" }.joined(separator: "; ")
                    r1Row("Δf / f_empty", "[\(sText)]")
                }
                if let dw = item.deltaWaterBaseline, dw.compatible {
                    let wText = dw.relativeFrequencyShifts.map { $0.map { String(format: "%+.1f%%", $0 * 100.0) } ?? "NaN" }.joined(separator: "; ")
                    r1Row("Δf / f_water", "[\(wText)]")
                }
                if let gateDec = item.gateDecision {
                    r1Row("Gate Decision", gateDec)
                }
                if let reason = item.rejectionReason, !reason.isEmpty {
                    r1Row("Hold / Reject Why", reason)
                }
                if let top = item.topCandidateName, let td = item.topCandidateDistance {
                    if item.status == .referenceMatch {
                        r1Row("Matched Candidate", String(format: "%@ (d=%.3f)", top, td))
                    } else {
                        r1Row("Nearest Rejected Candidate", String(format: "%@ (Distance %.3f; boundary 1.950)", top, td))
                    }
                }
                if let sec = item.runnerUpTitle, let sd = item.secondCandidateDistance {
                    r1Row(
                        item.status == .referenceMatch ? "Second Candidate" : "Second Rejected Candidate",
                        String(format: "%@ (d=%.3f)", sec, sd)
                    )
                }
                if let margin = item.winningMargin {
                    r1Row("Winning Margin", String(format: "+%.3f", margin))
                }
                if let allScores = item.allCandidateDistances, !allScores.isEmpty {
                    Text("Raw Scores: " + allScores.prefix(6).map { "\($0.displayName)=\(String(format: "%.2f", $0.distance))" }.joined(separator: " | "))
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .padding(.top, 2)
                }

                HStack(spacing: 8) {
                    Button {
                        _ = coordinator.copyRepeatabilityCSVToClipboard(items: [item])
                        copiedSingleScanID = item.id
                    } label: {
                        Label(
                            copiedSingleScanID == item.id ? "Copied CSV ✓" : "Copy Scan CSV",
                            systemImage: copiedSingleScanID == item.id ? "checkmark.circle.fill" : "doc.on.doc.fill"
                        )
                        .font(.system(size: 10.5, weight: .bold))
                        .foregroundStyle(LiquidAnalyzerPalette.scanBlue)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 6)
                        .background(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill(LiquidAnalyzerPalette.scanBlue.opacity(0.12))
                        )
                    }
                    .buttonStyle(.plain)

                    Button {
                        let suffix = item.scanSequenceNumber.map { "scan_\($0)" } ?? "scan"
                        coordinator.presentNativeCSVShareSheet(items: [item], filenameSuffix: suffix)
                    } label: {
                        Label("Share Scan CSV", systemImage: "square.and.arrow.up")
                            .font(.system(size: 10.5, weight: .bold))
                            .foregroundStyle(LiquidAnalyzerPalette.scanBlue)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 6)
                            .background(
                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .fill(LiquidAnalyzerPalette.scanBlue.opacity(0.12))
                            )
                    }
                    .buttonStyle(.plain)
                }
                .padding(.top, 4)
            }
        }
        .font(.caption2)
        .padding(.top, 6)
    }

    private func r1Row(_ label: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(label)
                .foregroundStyle(.secondary)
            Spacer()
            Text(value)
                .font(.system(size: 11, weight: .semibold, design: .monospaced))
                .multilineTextAlignment(.trailing)
        }
    }

    private func resultBannerTitle(for status: ConsumerMatchStatus) -> String {
        switch status {
        case .referenceMatch:
            return "Result"
        case .unmatchedSignature:
            return "Acoustic Profile"
        case .emptyContainer:
            return "Empty Container"
        case .nonLiquidMaterial:
            return "Non-Liquid Surface"
        case .unclearScan:
            return "Scan Unclear"
        }
    }

    private func resultBannerIcon(for status: ConsumerMatchStatus) -> String {
        switch status {
        case .referenceMatch:
            return "checkmark.circle.fill"
        case .unmatchedSignature:
            return "waveform.circle.fill"
        case .emptyContainer:
            return "cup.and.saucer"
        case .nonLiquidMaterial:
            return "cube.fill"
        case .unclearScan:
            return "exclamationmark.circle.fill"
        }
    }

    private func resultBannerGradient(for status: ConsumerMatchStatus) -> LinearGradient {
        switch status {
        case .referenceMatch:
            return LinearGradient(
                colors: [LiquidAnalyzerPalette.resultGreenStart, LiquidAnalyzerPalette.resultGreenEnd],
                startPoint: .leading,
                endPoint: .trailing
            )
        case .unmatchedSignature:
            return LinearGradient(
                colors: [LiquidAnalyzerPalette.scanBlue, LiquidAnalyzerPalette.tunePurple],
                startPoint: .leading,
                endPoint: .trailing
            )
        case .emptyContainer:
            return LinearGradient(
                colors: [Color(red: 0.22, green: 0.48, blue: 0.68), Color(red: 0.34, green: 0.56, blue: 0.72)],
                startPoint: .leading,
                endPoint: .trailing
            )
        case .nonLiquidMaterial:
            return LinearGradient(
                colors: [Color(red: 0.32, green: 0.39, blue: 0.50), Color(red: 0.55, green: 0.38, blue: 0.22)],
                startPoint: .leading,
                endPoint: .trailing
            )
        case .unclearScan:
            return LinearGradient(
                colors: [LiquidAnalyzerPalette.compositionOrange, Color(red: 0.85, green: 0.32, blue: 0.12)],
                startPoint: .leading,
                endPoint: .trailing
            )
        }
    }
}

/// Simple consumer calibration sheet allowing one-tap teaching of known liquids or solid surfaces
/// for calibrated indirect acoustic inference and blind testing.
private struct CalibrateKnownStandardSheet: View {
    let item: ConsumerScanItem
    let onSelectTarget: (String) -> Void
    let onCancel: () -> Void

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Text("Save this scan's real acoustic + optical signature as a known standard for your setup. Calibrating Empty Glass, Water Blank, and Salt Solution lets you run shuffled blind tests on the same glass.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }

                Section("Container & Blank Controls (Phase 1)") {
                    Button {
                        onSelectTarget(CalibratedAcousticPrototype.emptyContainerTargetID)
                    } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Empty Glass / Container")
                                    .font(.body.weight(.semibold))
                                    .foregroundStyle(.primary)
                                Text("Dry container control (no liquid fill)")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Image(systemName: "cup.and.saucer")
                                .foregroundStyle(LiquidAnalyzerPalette.scanBlue)
                        }
                    }
                }

                Section(header: Text("Provisional Exploratory Liquids (Unvalidated)"), footer: Text("Bench targets start unvalidated and cannot produce validated library identifications without held-out validation and decision authority.")) {
                    ForEach(ReferenceLiquidProfile.provisionalLibrary) { profile in
                        Button {
                            onSelectTarget(profile.id)
                        } label: {
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(profile.displayName)
                                        .font(.body.weight(.semibold))
                                        .foregroundStyle(.primary)
                                    Text(profile.formulaDisplay)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                                Image(systemName: "waveform.badge.plus")
                                    .foregroundStyle(LiquidAnalyzerPalette.scanBlue)
                            }
                        }
                    }
                }

                Section("Non-Liquid Reference") {
                    Button {
                        onSelectTarget(CalibratedAcousticPrototype.solidSurfaceTargetID)
                    } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Solid / Non-Liquid Material")
                                    .font(.body.weight(.semibold))
                                    .foregroundStyle(.primary)
                                Text("Wall, desk, countertop, or empty surface")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Image(systemName: "cube.fill")
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
            .navigationTitle("Calibrate Standard")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") {
                        onCancel()
                    }
                }
            }
        }
    }
}

private struct BoundedReasoningSummaryCardView: View {
    let bundle: ConsumerBoundedReasoningBundle?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let bundle {
                let assessment = bundle.boundedAssessment
                HStack(alignment: .center, spacing: 8) {
                    Text("Bounded Interpretation")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(Color(red: 0.14, green: 0.20, blue: 0.32))
                    Spacer()
                    Text(assessment.interpretationState.rawValue)
                        .font(.caption2.weight(.bold))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(interpretationColor(assessment.interpretationState).opacity(0.14), in: Capsule())
                        .foregroundStyle(interpretationColor(assessment.interpretationState))
                }

                Text(assessment.explanationReceipt.permittedStatement)
                    .font(.caption)
                    .foregroundStyle(.primary)

                HStack(spacing: 8) {
                    labelPill("Evidence: \(assessment.evidenceState.rawValue)", color: .secondary)
                    labelPill(assessment.supportTier.rawValue, color: .secondary)
                }

                if let rule = assessment.triggeredAbstentionRule {
                    Text("Abstention Rule: \(rule.rawValue)")
                        .font(.caption2.monospaced())
                        .foregroundStyle(.orange)
                }

                VStack(alignment: .leading, spacing: 4) {
                    Text("5-Axis Evidence Vector (No Hidden % Score)")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.secondary)
                    axisRow("Integrity", assessment.confidenceVector.integrity.rawValue)
                    axisRow("Completeness", assessment.confidenceVector.completeness.rawValue)
                    axisRow("Class Fit", assessment.confidenceVector.classFit.rawValue)
                    axisRow("Separation", assessment.confidenceVector.separation.rawValue)
                    axisRow("Contradiction", assessment.confidenceVector.contradiction.rawValue)
                }

                VStack(alignment: .leading, spacing: 3) {
                    Text("Channel Provenance")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Text("Channel A: \(assessment.channelProvenance.channelA.channel.rawValue) (\(assessment.channelProvenance.channelA.couplingQualityState.rawValue))")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    if let chB = assessment.channelProvenance.channelB {
                        Text("Channel B: \(chB.channel.rawValue) (\(chB.couplingQualityState.rawValue), \(chB.isExperimentallyValidated ? "Validated" : "Unvalidated Design Only"))")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    } else {
                        Text("Channel B: Absent / Unvalidated (Structural/Contact Design Only)")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }

                DisclosureGroup("5-Question Explanation & Legacy Receipt") {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Q1 Observed: \(assessment.explanationReceipt.q1WhatWasObserved)")
                        Text("Q2 Resembled: \(assessment.explanationReceipt.q2WhatDidItResemble)")
                        Text("Q3 Contradictions: \(assessment.explanationReceipt.q3WhatContradictedMatch)")
                        Text("Q4 Alternatives: \(assessment.explanationReceipt.q4AlternativesConsidered)")
                        Text("Q5 Outcome: \(assessment.explanationReceipt.q5WhyOutcome)")
                        Divider()
                        Text("Legacy Disposition: \(bundle.legacyDecision.disposition.rawValue)")
                        Text("Learning Mode: \(assessment.explanationReceipt.learningStatus)")
                        Text("Library SHA-256: \(String(assessment.explanationReceipt.activeLibraryDigestSHA256.prefix(16)))...")
                    }
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .padding(.top, 4)
                }
                .font(.caption.weight(.semibold))
            } else {
                HStack {
                    Text("Bounded Interpretation")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(Color(red: 0.14, green: 0.20, blue: 0.32))
                    Spacer()
                    labelPill("RECEIPT UNAVAILABLE", color: .secondary)
                }
                Text("Historical scan without an in-memory TX/RX handshake receipt. Run a new live scan to inspect full 9-state bounded assessment and 5-axis evidence vector.")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(Color.white)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(Color.black.opacity(0.08), lineWidth: 1)
        )
    }

    private func labelPill(_ text: String, color: Color) -> some View {
        Text(text)
            .font(.caption2.weight(.semibold))
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(color.opacity(0.12), in: Capsule())
            .foregroundStyle(color)
    }

    private func axisRow(_ name: String, _ value: String) -> some View {
        HStack {
            Text(name)
                .font(.caption2)
                .foregroundStyle(.secondary)
            Spacer()
            Text(value)
                .font(.caption2.monospaced().weight(.semibold))
                .foregroundStyle(.primary)
        }
    }

    private func interpretationColor(_ state: InterpretationState) -> Color {
        switch state {
        case .identified:
            return .green
        case .resembles:
            return .blue
        case .ambiguous, .contextChange, .insufficientEvidence:
            return .orange
        case .unknown, .repeatedUnknown:
            return .purple
        case .measurementDegraded, .conflictingEvidence:
            return .red
        }
    }
}
