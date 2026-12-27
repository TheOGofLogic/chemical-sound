import Foundation
import SwiftUI

/// Display temperature unit for the Test Mode Parameters form.
/// All persisted and exported values are converted to canonical degrees Celsius (`°C`).
public enum TemperatureDisplayUnit: String, Codable, CaseIterable, Identifiable, Sendable {
    case fahrenheit = "F"
    case celsius = "C"

    public var id: String { rawValue }

    public var symbol: String {
        switch self {
        case .fahrenheit: return "°F"
        case .celsius: return "°C"
        }
    }

    public func toCelsius(_ displayValue: Double) -> Double {
        switch self {
        case .fahrenheit: return (displayValue - 32.0) * (5.0 / 9.0)
        case .celsius: return displayValue
        }
    }

    public func fromCelsius(_ celsiusValue: Double) -> Double {
        switch self {
        case .fahrenheit: return (celsiusValue * 9.0 / 5.0) + 32.0
        case .celsius: return celsiusValue
        }
    }
}

/// Operator-recorded thermometer source for ambient or liquid measurements.
public enum ThermometerSourceOption: String, Codable, CaseIterable, Identifiable, Sendable {
    case counterProbe = "COUNTER_PROBE"
    case wallThermostat = "WALL_THERMOSTAT"
    case infraredNonContact = "IR_THERMOMETER"
    case other = "OTHER"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .counterProbe: return "Counter Probe"
        case .wallThermostat: return "Wall Thermostat"
        case .infraredNonContact: return "IR Thermometer"
        case .other: return "Other"
        }
    }
}

/// Distinguishes which 20× Test Mode trial the operator is configuring.
public enum TestModeTrialKind: String, Codable, Equatable, Sendable {
    case repeatability20x = "REPEATABILITY_20X"
    case trainSubstance20x = "TRAIN_SUBSTANCE_20X"
}

/// Operator-logged environmental, fixture, and gravimetric metadata for Test Mode runs.
///
/// Strictly metadata-only (`OPERATOR_LOGGED_METADATA`): never alters frozen `LSL-1.0` classifier
/// thresholds, Brain abstention rules, or calibrated sensor state (`Thermal = NOT CALIBRATED`).
public struct TestModeParameters: Codable, Equatable, Sendable {
    public static let defaultProvenanceTag = "OPERATOR_LOGGED_METADATA"

    public var provenanceTag: String
    public var temperatureUnit: TemperatureDisplayUnit
    public var ambientTempC: Double?
    public var ambientThermometerSource: ThermometerSourceOption
    public var relativeHumidityPercent: Double?
    public var liquidTempC: Double?
    public var speakerToCupDistanceMM: Double?
    public var standBookHeightMM: Double?
    public var vesselID: String
    public var placementID: String
    public var fillVolumeML: Double
    public var dryCupMassGrams: Double?
    public var grossMassGrams: Double?
    public var cupMarkerIntact: Bool
    public var sampleNotes: String

    public init(
        provenanceTag: String = TestModeParameters.defaultProvenanceTag,
        temperatureUnit: TemperatureDisplayUnit = .fahrenheit,
        ambientTempC: Double? = nil,
        ambientThermometerSource: ThermometerSourceOption = .counterProbe,
        relativeHumidityPercent: Double? = nil,
        liquidTempC: Double? = nil,
        speakerToCupDistanceMM: Double? = nil,
        standBookHeightMM: Double? = nil,
        vesselID: String = "CUP_01",
        placementID: String = "P1",
        fillVolumeML: Double = 0.0,
        dryCupMassGrams: Double? = nil,
        grossMassGrams: Double? = nil,
        cupMarkerIntact: Bool = true,
        sampleNotes: String = ""
    ) {
        self.provenanceTag = provenanceTag
        self.temperatureUnit = temperatureUnit
        self.ambientTempC = ambientTempC
        self.ambientThermometerSource = ambientThermometerSource
        self.relativeHumidityPercent = relativeHumidityPercent
        self.liquidTempC = liquidTempC
        self.speakerToCupDistanceMM = speakerToCupDistanceMM
        self.standBookHeightMM = standBookHeightMM
        self.vesselID = vesselID
        self.placementID = placementID
        self.fillVolumeML = fillVolumeML
        self.dryCupMassGrams = dryCupMassGrams
        self.grossMassGrams = grossMassGrams
        self.cupMarkerIntact = cupMarkerIntact
        self.sampleNotes = sampleNotes
    }

    /// Auto-calculated net liquid mass (`Gross − Dry Cup`) when both gram weights are entered.
    public var netLiquidMassGrams: Double? {
        guard let dry = dryCupMassGrams, let gross = grossMassGrams,
              dry.isFinite, gross.isFinite, gross >= dry else {
            return nil
        }
        return gross - dry
    }

    /// Compact 1-line summary for the Scan screen badge.
    public var compactSummary: String {
        var parts: [String] = []
        let cleanVessel = vesselID.trimmingCharacters(in: .whitespacesAndNewlines)
        if !cleanVessel.isEmpty {
            parts.append(cleanVessel)
        }
        parts.append(String(format: "%.0f mL", max(0.0, fillVolumeML)))
        if let dist = speakerToCupDistanceMM, dist.isFinite {
            parts.append(String(format: "%.1f mm gap", dist))
        }
        if let ambC = ambientTempC, ambC.isFinite {
            let disp = temperatureUnit.fromCelsius(ambC)
            parts.append(String(format: "%.1f %@", disp, temperatureUnit.symbol))
        }
        if let rh = relativeHumidityPercent, rh.isFinite {
            parts.append(String(format: "%.0f%% RH", rh))
        }
        return parts.joined(separator: " • ")
    }
}

/// Persists operator Test Mode parameters across app launches so values only need updating when changed.
public final class TestModeParametersStore: @unchecked Sendable {
    public let fileURL: URL
    private let lock = NSLock()

    public init(fileURL: URL? = nil) {
        if let fileURL {
            self.fileURL = fileURL
        } else {
            let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
                ?? FileManager.default.temporaryDirectory
            self.fileURL = docs
                .appendingPathComponent("LiquidAnalyzerSessions", isDirectory: true)
                .appendingPathComponent("test_mode_parameters.json")
        }
    }

    public func load() -> TestModeParameters {
        lock.lock()
        defer { lock.unlock() }
        guard FileManager.default.fileExists(atPath: fileURL.path),
              let data = try? Data(contentsOf: fileURL) else {
            return TestModeParameters()
        }
        let decoder = JSONDecoder()
        return (try? decoder.decode(TestModeParameters.self, from: data)) ?? TestModeParameters()
    }

    public func save(_ params: TestModeParameters) {
        lock.lock()
        defer { lock.unlock() }
        let dir = fileURL.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let data = try? encoder.encode(params) {
            try? data.write(to: fileURL, options: .atomic)
        }
    }
}

// MARK: - Guided Test Mode (20×) Parameters Sheet

/// Sticky 1-tap Test Mode setup form used by both `RUN 20× REPEATABILITY BATCH` and `TRAIN SUBSTANCE (20×)`.
public struct TestModeSetupSheet: View {
    @ObservedObject var coordinator: ConsumerScanCoordinator
    let mode: TestModeTrialKind
    let onDismiss: () -> Void

    @State private var selectedChemicalID: String = "EMPTY_VESSEL_CTRL"
    @State private var showAddCustomSubstance: Bool = false
    @State private var customSubstanceName: String = ""
    @State private var customSubstanceFormula: String = ""
    @State private var customSubstanceError: String? = nil
    @State private var customSubstanceConfirmation: String? = nil
    @State private var temperatureUnit: TemperatureDisplayUnit = .fahrenheit
    @State private var ambientTempText: String = ""
    @State private var thermometerSource: ThermometerSourceOption = .counterProbe
    @State private var humidityText: String = ""
    @State private var liquidTempText: String = ""
    @State private var distanceMMText: String = ""
    @State private var standHeightMMText: String = ""
    @State private var vesselIDText: String = "CUP_01"
    @State private var placementIDText: String = "P1"
    @State private var fillVolumeText: String = "0"
    @State private var dryCupMassText: String = ""
    @State private var grossMassText: String = ""
    @State private var cupMarkerIntact: Bool = true
    @State private var notesText: String = ""

    public init(
        coordinator: ConsumerScanCoordinator,
        mode: TestModeTrialKind,
        onDismiss: @escaping () -> Void
    ) {
        self.coordinator = coordinator
        self.mode = mode
        self.onDismiss = onDismiss
    }

    private var quickPickIDs: [(id: String, label: String)] {
        [
            ("EMPTY_VESSEL_CTRL", "Empty Cup"),
            ("H2O_TAP", "Tap Water"),
            ("OIL_VEG_SOY", "Cooking Oil")
        ]
    }

    private var parsedNetLiquidMassGrams: Double? {
        guard let dry = parseOptionalDouble(dryCupMassText),
              let gross = parseOptionalDouble(grossMassText),
              gross >= dry else {
            return nil
        }
        return gross - dry
    }

    public var body: some View {
        NavigationStack {
            Form {
                if mode == .trainSubstance20x {
                    Section("1. Known Sample to Train") {
                        HStack(spacing: 8) {
                            ForEach(quickPickIDs, id: \.id) { pick in
                                let isSelected = (selectedChemicalID == pick.id)
                                Button(pick.label) {
                                    selectedChemicalID = pick.id
                                    if pick.id == "EMPTY_VESSEL_CTRL" {
                                        fillVolumeText = "0"
                                        liquidTempText = ""
                                    }
                                }
                                .font(.caption.weight(.bold))
                                .foregroundStyle(isSelected ? .white : LiquidAnalyzerPalette.scanBlue)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 9)
                                .background(
                                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                                        .fill(isSelected ? LiquidAnalyzerPalette.tunePurple : LiquidAnalyzerPalette.scanBlue.opacity(0.12))
                                )
                                .buttonStyle(.plain)
                            }
                        }

                        Picker("All Library Substances (\(coordinator.compilerChemicalRecords.count))", selection: $selectedChemicalID) {
                            ForEach(coordinator.compilerChemicalRecords) { rec in
                                Text(rec.commonName).tag(rec.id)
                            }
                        }

                        Button(action: {
                            withAnimation(.easeInOut(duration: 0.18)) {
                                showAddCustomSubstance.toggle()
                                customSubstanceError = nil
                            }
                        }) {
                            Label(
                                showAddCustomSubstance ? "Hide Custom Substance Form" : "+ Add Custom Substance",
                                systemImage: showAddCustomSubstance ? "chevron.up.circle.fill" : "plus.circle.fill"
                            )
                            .font(.subheadline.weight(.bold))
                            .foregroundStyle(LiquidAnalyzerPalette.tunePurple)
                        }
                        .buttonStyle(.plain)

                        if showAddCustomSubstance {
                            VStack(alignment: .leading, spacing: 10) {
                                TextField("Custom Name (e.g., Butter Lite Syrup)", text: $customSubstanceName)
                                TextField("Formula / Formulation (optional)", text: $customSubstanceFormula)

                                if let err = customSubstanceError {
                                    Text(err)
                                        .font(.caption)
                                        .foregroundStyle(.red)
                                }

                                Button(action: saveAndSelectCustomSubstance) {
                                    HStack {
                                        Spacer()
                                        Label("Save & Select Custom Substance", systemImage: "checkmark.circle.fill")
                                            .font(.subheadline.weight(.bold))
                                            .foregroundStyle(.white)
                                        Spacer()
                                    }
                                    .padding(.vertical, 8)
                                    .background(
                                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                                            .fill(LiquidAnalyzerPalette.tunePurple)
                                    )
                                }
                                .buttonStyle(.plain)
                                .disabled(customSubstanceName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                            }
                            .padding(.vertical, 4)
                        }

                        if let confirm = customSubstanceConfirmation {
                            Text(confirm)
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(LiquidAnalyzerPalette.resultGreenStart)
                        }
                    }
                }

                Section {
                    Picker("Temperature Units", selection: $temperatureUnit) {
                        ForEach(TemperatureDisplayUnit.allCases) { unit in
                            Text(unit.symbol).tag(unit)
                        }
                    }
                    .pickerStyle(.segmented)
                    .onChange(of: temperatureUnit) { oldUnit, newUnit in
                        convertDisplayedTemperatures(from: oldUnit, to: newUnit)
                    }

                    numericRow("Ambient Temp (\(temperatureUnit.symbol))", placeholder: temperatureUnit == .fahrenheit ? "74.6" : "23.7", text: $ambientTempText)

                    Picker("Thermometer Source", selection: $thermometerSource) {
                        ForEach(ThermometerSourceOption.allCases) { src in
                            Text(src.displayName).tag(src)
                        }
                    }

                    numericRow("Relative Humidity (%)", placeholder: "e.g., 42", text: $humidityText)
                    numericRow("Liquid Temp (\(temperatureUnit.symbol))", placeholder: "Blank if dry", text: $liquidTempText)
                } header: {
                    Text(mode == .trainSubstance20x ? "2. Environment & Temperature" : "1. Environment & Temperature")
                } footer: {
                    Text("Saved automatically as operator-logged metadata (stored in °C in CSV; does not alter frozen LSL-1.0 thresholds).")
                }

                Section(mode == .trainSubstance20x ? "3. Fixture & Vessel" : "2. Fixture & Vessel") {
                    textRow("Vessel / Cup ID", placeholder: "CUP_01", text: $vesselIDText)
                    textRow("Placement ID", placeholder: "P1", text: $placementIDText)
                    numericRow("Speaker-to-Cup Distance (mm)", placeholder: "e.g., 10.0", text: $distanceMMText)
                    numericRow("Stand / Book Height (mm)", placeholder: "e.g., 40.0", text: $standHeightMMText)
                    Toggle("Cup Tape & Base Marker Intact", isOn: $cupMarkerIntact)
                }

                Section(mode == .trainSubstance20x ? "4. Volume & Gravimetric Mass" : "3. Volume & Gravimetric Mass") {
                    numericRow("Fill Volume (mL)", placeholder: "0", text: $fillVolumeText)
                    numericRow("Dry Cup Mass (g)", placeholder: "e.g., 97.8", text: $dryCupMassText)
                    numericRow("Gross Mass: Cup + Liquid (g)", placeholder: "Blank if empty", text: $grossMassText)
                    if let net = parsedNetLiquidMassGrams {
                        HStack {
                            Text("Net Liquid Mass (Auto)")
                                .font(.subheadline.weight(.semibold))
                            Spacer()
                            Text(String(format: "%.1f g", net))
                                .font(.subheadline.weight(.bold))
                                .foregroundStyle(LiquidAnalyzerPalette.resultGreenStart)
                        }
                    }
                    textRow("Brand / Lot / Notes", placeholder: "Optional", text: $notesText)
                }

                Section {
                    Button(action: saveAndStart) {
                        HStack {
                            Spacer()
                            Label(
                                mode == .trainSubstance20x ? "SAVE & START 20× TRAINING" : "SAVE & START 20× TEST MODE",
                                systemImage: mode == .trainSubstance20x ? "slider.horizontal.3" : "repeat.circle.fill"
                            )
                            .font(.headline.weight(.bold))
                            .foregroundStyle(.white)
                            Spacer()
                        }
                        .padding(.vertical, 6)
                    }
                    .listRowBackground(
                        mode == .trainSubstance20x
                            ? LiquidAnalyzerPalette.tunePurple
                            : LiquidAnalyzerPalette.resultGreenStart
                    )
                } footer: {
                    Text("Speaks a Test Mode start announcement, waits for silence, records 20 sweeps (~30 s), exports CSV with all parameters attached, and speaks the completion summary.")
                }
            }
            .navigationTitle(mode == .trainSubstance20x ? "Test Mode • Train (20×)" : "Test Mode • 20× Batch")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", action: onDismiss)
                }
            }
            .onAppear(perform: loadSavedValues)
        }
    }

    private func numericRow(_ label: String, placeholder: String, text: Binding<String>) -> some View {
        HStack {
            Text(label)
            Spacer()
            TextField(placeholder, text: text)
                .multilineTextAlignment(.trailing)
                #if os(iOS)
                .keyboardType(.decimalPad)
                #endif
                .frame(maxWidth: 130)
        }
    }

    private func textRow(_ label: String, placeholder: String, text: Binding<String>) -> some View {
        HStack {
            Text(label)
            Spacer()
            TextField(placeholder, text: text)
                .multilineTextAlignment(.trailing)
                .frame(maxWidth: 160)
        }
    }

    private func loadSavedValues() {
        let p = coordinator.testModeParameters
        temperatureUnit = p.temperatureUnit
        ambientTempText = formatOptionalTemp(p.ambientTempC, unit: p.temperatureUnit)
        thermometerSource = p.ambientThermometerSource
        humidityText = formatOptionalDouble(p.relativeHumidityPercent, decimals: 1)
        liquidTempText = formatOptionalTemp(p.liquidTempC, unit: p.temperatureUnit)
        distanceMMText = formatOptionalDouble(p.speakerToCupDistanceMM, decimals: 1)
        standHeightMMText = formatOptionalDouble(p.standBookHeightMM, decimals: 1)
        vesselIDText = p.vesselID.isEmpty ? "CUP_01" : p.vesselID
        placementIDText = p.placementID.isEmpty ? "P1" : p.placementID
        fillVolumeText = String(format: "%.0f", max(0.0, p.fillVolumeML))
        dryCupMassText = formatOptionalDouble(p.dryCupMassGrams, decimals: 1)
        grossMassText = formatOptionalDouble(p.grossMassGrams, decimals: 1)
        cupMarkerIntact = p.cupMarkerIntact
        notesText = p.sampleNotes

        if !coordinator.compilerChemicalRecords.contains(where: { $0.id == selectedChemicalID }),
           let first = coordinator.compilerChemicalRecords.first {
            selectedChemicalID = first.id
        }
    }

    private func convertDisplayedTemperatures(from oldUnit: TemperatureDisplayUnit, to newUnit: TemperatureDisplayUnit) {
        guard oldUnit != newUnit else { return }
        if let ambVal = parseOptionalDouble(ambientTempText) {
            let c = oldUnit.toCelsius(ambVal)
            ambientTempText = String(format: "%.1f", newUnit.fromCelsius(c))
        }
        if let liqVal = parseOptionalDouble(liquidTempText) {
            let c = oldUnit.toCelsius(liqVal)
            liquidTempText = String(format: "%.1f", newUnit.fromCelsius(c))
        }
    }

    private func buildParameters() -> TestModeParameters {
        let ambC = parseOptionalDouble(ambientTempText).map { temperatureUnit.toCelsius($0) }
        let liqC = parseOptionalDouble(liquidTempText).map { temperatureUnit.toCelsius($0) }
        let cleanVessel = vesselIDText.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanPlacement = placementIDText.trimmingCharacters(in: .whitespacesAndNewlines)
        return TestModeParameters(
            provenanceTag: TestModeParameters.defaultProvenanceTag,
            temperatureUnit: temperatureUnit,
            ambientTempC: ambC,
            ambientThermometerSource: thermometerSource,
            relativeHumidityPercent: parseOptionalDouble(humidityText),
            liquidTempC: liqC,
            speakerToCupDistanceMM: parseOptionalDouble(distanceMMText),
            standBookHeightMM: parseOptionalDouble(standHeightMMText),
            vesselID: cleanVessel.isEmpty ? "CUP_01" : cleanVessel,
            placementID: cleanPlacement.isEmpty ? "P1" : cleanPlacement,
            fillVolumeML: max(0.0, parseOptionalDouble(fillVolumeText) ?? 0.0),
            dryCupMassGrams: parseOptionalDouble(dryCupMassText),
            grossMassGrams: parseOptionalDouble(grossMassText),
            cupMarkerIntact: cupMarkerIntact,
            sampleNotes: notesText.trimmingCharacters(in: .whitespacesAndNewlines)
        )
    }

    private func saveAndSelectCustomSubstance() {
        customSubstanceError = nil
        customSubstanceConfirmation = nil
        do {
            let saved = try coordinator.addCustomCompilerSubstance(
                name: customSubstanceName,
                formula: customSubstanceFormula
            )
            selectedChemicalID = saved.id
            customSubstanceName = ""
            customSubstanceFormula = ""
            showAddCustomSubstance = false
            customSubstanceConfirmation = "Added & selected: \(saved.commonName)"
        } catch {
            customSubstanceError = error.localizedDescription
        }
    }

    private func saveAndStart() {
        if mode == .trainSubstance20x,
           showAddCustomSubstance,
           !customSubstanceName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            do {
                let saved = try coordinator.addCustomCompilerSubstance(
                    name: customSubstanceName,
                    formula: customSubstanceFormula
                )
                selectedChemicalID = saved.id
                customSubstanceName = ""
                customSubstanceFormula = ""
                showAddCustomSubstance = false
                customSubstanceError = nil
            } catch {
                customSubstanceError = error.localizedDescription
                return
            }
        }
        let params = buildParameters()
        coordinator.saveTestModeParameters(params)
        onDismiss()
        switch mode {
        case .repeatability20x:
            coordinator.startRepeatabilityGateR1Batch(count: 20, testParameters: params)
        case .trainSubstance20x:
            let effectiveTempC = params.liquidTempC ?? params.ambientTempC ?? 20.0
            coordinator.startCompilerTrainingBatch(
                chemicalRecordID: selectedChemicalID,
                vesselType: params.vesselID,
                fillVolumeML: params.fillVolumeML,
                temperatureC: effectiveTempC,
                placementID: params.placementID,
                count: 20,
                testParameters: params
            )
        }
    }

    private func parseOptionalDouble(_ raw: String) -> Double? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let v = Double(trimmed), v.isFinite else { return nil }
        return v
    }

    private func formatOptionalDouble(_ value: Double?, decimals: Int) -> String {
        guard let value, value.isFinite else { return "" }
        return String(format: "%.\(decimals)f", value)
    }

    private func formatOptionalTemp(_ celsiusValue: Double?, unit: TemperatureDisplayUnit) -> String {
        guard let celsiusValue, celsiusValue.isFinite else { return "" }
        return String(format: "%.1f", unit.fromCelsius(celsiusValue))
    }
}
