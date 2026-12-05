package org.liquidanalyzer.app

import android.content.Context
import org.json.JSONArray
import org.json.JSONObject
import kotlin.math.exp
import kotlin.math.max
import kotlin.math.min
import kotlin.math.pow
import kotlin.math.sqrt

enum class LslStatus {
    MATCH,
    AMBIGUOUS,
    UNKNOWN,
    INVALID
}

enum class LslValidationStatus {
    UNMEASURED_CATALOG_ONLY,
    PROVISIONAL_BENCH,
    VALIDATED_DEPLOYABLE,
    REVOKED
}

data class LslCatalogEntry(
    val entryId: String,
    val displayName: String,
    val familyId: String,
    val entryKind: String,
    val typicalFormula: String,
    val nominalConcentrationNote: String,
    val concentrationRange: String,
    val referenceDisclaimer: String,
    val validationStatus: LslValidationStatus = LslValidationStatus.UNMEASURED_CATALOG_ONLY
)

data class LslCandidateScore(
    val entryId: String,
    val displayName: String,
    val distance: Double,
    val matchThreshold: Double,
    val ambiguousThreshold: Double
)

data class LslKnownReferenceInfo(
    val typicalFormula: String,
    val nominalConcentrationNote: String,
    val disclaimer: String
)

data class LslMeasuredCompositionEstimate(
    val analyteName: String,
    val estimatedValue: Double,
    val uncertaintyPm: Double,
    val unit: String
)

data class LslAnalysisOutcome(
    val status: LslStatus,
    val matchedEntryId: String?,
    val matchedDisplayName: String?,
    val plausibleCandidates: List<LslCandidateScore>,
    val diagnosticRanked: List<LslCandidateScore>,
    val winningDistance: Double?,
    val winningMargin: Double?,
    val reasonCodes: List<String>,
    val knownReferenceDescription: LslKnownReferenceInfo?,
    val measuredCompositionEstimate: LslMeasuredCompositionEstimate?,
    val libraryId: String,
    val activeValidatedCount: Int,
    val totalCatalogCount: Int
)

data class LslAcousticFeatures(
    val dominantPeakHz: Double,
    val spectralCentroidHz: Double,
    val midToHighDb: Double,
    val decayDbPerSec: Double,
    val highScatterDb: Double,
    val tailSnrDb: Double,
    val activeSnrDb: Double,
    val spectralFlatness: Double,
    val peakProminenceDb: Double
) {
    fun toFeatureVector(): DoubleArray = doubleArrayOf(
        dominantPeakHz,
        spectralCentroidHz,
        midToHighDb,
        decayDbPerSec,
        highScatterDb
    )
}

data class LslSonificationResult(
    val frequenciesHz: List<Double>,
    val shimmer: Double,
    val warmthDecay: Double,
    val summary: String
)

/**
 * Versioned Liquid Signature Library (LSL-1.0) for Android.
 *
 * - Loads the bundled 100+ liquid class/family catalog (`assets/catalog_v1_100plus.json`), where every
 *   entry starts as `UNMEASURED_CATALOG_ONLY` with zero fabricated signatures.
 * - Associates chemical identities ONLY through verified physical measurements enrolled under the
 *   active local vessel acquisition configuration (`PHONE_ANDROID_LOCAL_VESSEL_V1`).
 * - Evaluates unknown scans into strictly 4 states: `MATCH`, `AMBIGUOUS`, `UNKNOWN`, or `INVALID`.
 *   Never forces an unknown liquid into the nearest catalog entry.
 */
class AndroidLiquidSignatureLibrary(private val context: Context) {
    companion object {
        const val LIBRARY_ID = "LSL_ANDROID_LOCAL_VESSEL_V1"
        const val CONFIG_ID = "PHONE_ANDROID_LOCAL_VESSEL_V1"
        const val MIN_SAMPLES_TO_VALIDATE = 2
        const val MATCH_THRESHOLD = 1.35
        const val AMBIGUOUS_THRESHOLD = 1.95
        const val MIN_MARGIN = 0.22
        private val FEATURE_FLOOR_SCALES = doubleArrayOf(180.0, 220.0, 2.0, 28.0, 2.2)
    }

    private val prefs = context.getSharedPreferences("lsl_signature_library_v1", Context.MODE_PRIVATE)
    val catalog: List<LslCatalogEntry> = loadBundledCatalog()

    private fun loadBundledCatalog(): List<LslCatalogEntry> {
        return runCatching {
            val text = context.assets.open("catalog_v1_100plus.json").bufferedReader().use { it.readText() }
            val root = JSONObject(text)
            val arr = root.getJSONArray("entries")
            val list = ArrayList<LslCatalogEntry>(arr.length())
            for (i in 0 until arr.length()) {
                val obj = arr.getJSONObject(i)
                val ref = obj.getJSONObject("known_reference_description")
                list.add(
                    LslCatalogEntry(
                        entryId = obj.getString("entry_id"),
                        displayName = obj.getString("display_name"),
                        familyId = obj.getString("family_id"),
                        entryKind = obj.getString("entry_kind"),
                        typicalFormula = ref.getString("typical_formula"),
                        nominalConcentrationNote = ref.getString("nominal_concentration_note"),
                        concentrationRange = obj.getString("concentration_range"),
                        referenceDisclaimer = ref.getString("disclaimer"),
                        validationStatus = LslValidationStatus.UNMEASURED_CATALOG_ONLY
                    )
                )
            }
            list
        }.getOrElse {
            // Minimal fallback if asset missing in unit tests (still strictly UNMEASURED_CATALOG_ONLY)
            listOf(
                LslCatalogEntry(
                    entryId = "H2O_DIST",
                    displayName = "Distilled / Deionized Water",
                    familyId = "AQUEOUS_WATER",
                    entryKind = "PURE_SUBSTANCE",
                    typicalFormula = "H2O",
                    nominalConcentrationNote = "99.9%+ H2O",
                    concentrationRange = "99.9%+ H2O",
                    referenceDisclaimer = "Reference description only; not directly measured."
                ),
                LslCatalogEntry(
                    entryId = "NACL_AQ_SEAWATER",
                    displayName = "Seawater / 3.5% NaCl Family",
                    familyId = "AQUEOUS_ELECTROLYTES",
                    entryKind = "CONCENTRATION_FAMILY",
                    typicalFormula = "H2O + NaCl",
                    nominalConcentrationNote = "3.0-4.0% salinity",
                    concentrationRange = "3.0-4.0% salinity",
                    referenceDisclaimer = "Reference description only; not directly measured."
                ),
                LslCatalogEntry(
                    entryId = "VIN_WHITE_5PCT",
                    displayName = "Distilled White Vinegar (5% Acetic)",
                    familyId = "ORGANIC_ACIDS_VINEGARS",
                    entryKind = "CONCENTRATION_FAMILY",
                    typicalFormula = "H2O + CH3COOH",
                    nominalConcentrationNote = "4.5-5.5% acetic acid",
                    concentrationRange = "4.5-5.5% acetic acid",
                    referenceDisclaimer = "Reference description only; not directly measured."
                ),
                LslCatalogEntry(
                    entryId = "ETOH_PURE",
                    displayName = "Anhydrous / 99%+ Ethanol",
                    familyId = "ALCOHOLS_AND_MIXTURES",
                    entryKind = "MIXTURE_FAMILY",
                    typicalFormula = "C2H5OH",
                    nominalConcentrationNote = "99-100% v/v ethanol",
                    concentrationRange = "99-100% v/v ethanol",
                    referenceDisclaimer = "Reference description only; not directly measured."
                )
            )
        }
    }

    private fun loadEnrolledRawMap(): MutableMap<String, MutableList<DoubleArray>> {
        val raw = prefs.getString("enrolled_samples_json", null) ?: return mutableMapOf()
        val out = mutableMapOf<String, MutableList<DoubleArray>>()
        runCatching {
            val root = JSONObject(raw)
            val keys = root.keys()
            while (keys.hasNext()) {
                val entryId = keys.next()
                val arr = root.getJSONArray(entryId)
                val vectors = mutableListOf<DoubleArray>()
                for (i in 0 until arr.length()) {
                    val vecJson = arr.getJSONArray(i)
                    val vec = DoubleArray(vecJson.length()) { idx -> vecJson.getDouble(idx) }
                    vectors.add(vec)
                }
                if (vectors.isNotEmpty()) {
                    out[entryId] = vectors
                }
            }
        }
        return out
    }

    private fun saveEnrolledRawMap(map: Map<String, List<DoubleArray>>) {
        val root = JSONObject()
        for ((entryId, vectors) in map) {
            val arr = JSONArray()
            for (v in vectors) {
                val vecJson = JSONArray()
                for (x in v) vecJson.put(x)
                arr.put(vecJson)
            }
            root.put(entryId, arr)
        }
        prefs.edit().putString("enrolled_samples_json", root.toString()).apply()
    }

    /** Stage 1: Enroll a verified physical sample measurement under the locked vessel config. */
    fun enrollVerifiedSample(entryId: String, features: LslAcousticFeatures): Int {
        val map = loadEnrolledRawMap()
        val list = map.getOrPut(entryId) { mutableListOf() }
        list.add(features.toFeatureVector())
        saveEnrolledRawMap(map)
        return list.size
    }

    fun clearLocalLibrary() {
        prefs.edit().remove("enrolled_samples_json").apply()
    }

    fun enrolledSampleCounts(): Map<String, Int> {
        return loadEnrolledRawMap().mapValues { it.value.size }
    }

    fun activeValidatedEntryIds(): Set<String> {
        return loadEnrolledRawMap()
            .filterValues { it.size >= MIN_SAMPLES_TO_VALIDATE }
            .keys
    }

    /** Stage 2: Open-set 4-state evaluation (`MATCH` | `AMBIGUOUS` | `UNKNOWN` | `INVALID`). */
    fun evaluateUnknownScan(
        features: LslAcousticFeatures,
        qcPassed: Boolean,
        qcFailureReasons: List<String> = emptyList()
    ): LslAnalysisOutcome {
        val enrolled = loadEnrolledRawMap()
        val deployable = enrolled.filterValues { it.size >= MIN_SAMPLES_TO_VALIDATE }

        if (!qcPassed) {
            return LslAnalysisOutcome(
                status = LslStatus.INVALID,
                matchedEntryId = null,
                matchedDisplayName = null,
                plausibleCandidates = emptyList(),
                diagnosticRanked = emptyList(),
                winningDistance = null,
                winningMargin = null,
                reasonCodes = qcFailureReasons.ifEmpty { listOf("SIGNAL_QC_FAILED") },
                knownReferenceDescription = null,
                measuredCompositionEstimate = null,
                libraryId = LIBRARY_ID,
                activeValidatedCount = deployable.size,
                totalCatalogCount = catalog.size
            )
        }

        if (deployable.isEmpty()) {
            return LslAnalysisOutcome(
                status = LslStatus.UNKNOWN,
                matchedEntryId = null,
                matchedDisplayName = null,
                plausibleCandidates = emptyList(),
                diagnosticRanked = emptyList(),
                winningDistance = null,
                winningMargin = null,
                reasonCodes = listOf("NO_VALIDATED_MODELS_IN_ACTIVE_LIBRARY"),
                knownReferenceDescription = null,
                measuredCompositionEstimate = null,
                libraryId = LIBRARY_ID,
                activeValidatedCount = 0,
                totalCatalogCount = catalog.size
            )
        }

        val x = features.toFeatureVector()
        val scored = deployable.map { (entryId, vectors) ->
            val d = x.size
            val mu = DoubleArray(d)
            for (v in vectors) {
                for (j in 0 until d) mu[j] += v[j] / vectors.size
            }
            var sumSq = 0.0
            for (j in 0 until d) {
                var varEmp = 0.0
                for (v in vectors) {
                    val diff = v[j] - mu[j]
                    varEmp += diff * diff
                }
                varEmp /= max(1, vectors.size - 1)
                val floorVar = FEATURE_FLOOR_SCALES[j] * FEATURE_FLOOR_SCALES[j]
                val effVar = max(floorVar, varEmp)
                val z = (x[j] - mu[j]) / sqrt(effVar)
                sumSq += z * z
            }
            val dist = sqrt(sumSq / d)
            val cat = catalog.firstOrNull { it.entryId == entryId }
            LslCandidateScore(
                entryId = entryId,
                displayName = cat?.displayName ?: entryId,
                distance = dist,
                matchThreshold = MATCH_THRESHOLD,
                ambiguousThreshold = AMBIGUOUS_THRESHOLD
            )
        }.sortedBy { it.distance }

        val best = scored.first()
        val runnerUp = scored.getOrNull(1)
        val margin = runnerUp?.let { it.distance - best.distance }
        val plausible = scored.filter { it.distance <= it.ambiguousThreshold }

        if (plausible.isEmpty()) {
            return LslAnalysisOutcome(
                status = LslStatus.UNKNOWN,
                matchedEntryId = null,
                matchedDisplayName = null,
                plausibleCandidates = emptyList(),
                diagnosticRanked = scored,
                winningDistance = best.distance,
                winningMargin = margin,
                reasonCodes = listOf("OUTSIDE_ALL_CLASS_BOUNDARIES"),
                knownReferenceDescription = null,
                measuredCompositionEstimate = null,
                libraryId = LIBRARY_ID,
                activeValidatedCount = deployable.size,
                totalCatalogCount = catalog.size
            )
        }

        val withinMatch = scored.filter { it.distance <= it.matchThreshold }
        val passesMatch = best.distance <= best.matchThreshold
        val uniqueMatch = withinMatch.size == 1
        val passesMargin = margin == null || margin >= MIN_MARGIN

        if (passesMatch && uniqueMatch && passesMargin) {
            val cat = catalog.firstOrNull { it.entryId == best.entryId }
            val refInfo = LslKnownReferenceInfo(
                typicalFormula = cat?.typicalFormula ?: best.entryId,
                nominalConcentrationNote = cat?.nominalConcentrationNote ?: "Reference class in local library",
                disclaimer = cat?.referenceDisclaimer
                    ?: "Reference description typically associated with this library class; NOT a direct chemical measurement of this sample."
            )
            return LslAnalysisOutcome(
                status = LslStatus.MATCH,
                matchedEntryId = best.entryId,
                matchedDisplayName = best.displayName,
                plausibleCandidates = listOf(best),
                diagnosticRanked = scored,
                winningDistance = best.distance,
                winningMargin = margin,
                reasonCodes = listOf("WITHIN_VALIDATED_CLASS_BOUNDARY_AND_MARGIN"),
                knownReferenceDescription = refInfo,
                measuredCompositionEstimate = null, // Airborne phone mode does not claim direct quantitative composition
                libraryId = LIBRARY_ID,
                activeValidatedCount = deployable.size,
                totalCatalogCount = catalog.size
            )
        }

        val reasons = mutableListOf<String>()
        if (withinMatch.size > 1) {
            reasons.add("MULTIPLE_PLAUSIBLE_CLASSES_WITHIN_MATCH_BOUNDARY")
        }
        if (!passesMatch) {
            reasons.add("BORDERLINE_CLASS_DISTANCE")
        }
        if (!passesMargin) {
            reasons.add("INSUFFICIENT_CLASS_MARGIN")
        }
        return LslAnalysisOutcome(
            status = LslStatus.AMBIGUOUS,
            matchedEntryId = null,
            matchedDisplayName = null,
            plausibleCandidates = plausible.take(5),
            diagnosticRanked = scored,
            winningDistance = best.distance,
            winningMargin = margin,
            reasonCodes = reasons,
            knownReferenceDescription = null,
            measuredCompositionEstimate = null,
            libraryId = LIBRARY_ID,
            activeValidatedCount = deployable.size,
            totalCatalogCount = catalog.size
        )
    }

    /** Stage 3: Pure post-analysis musical sonification from preserved Stage 1 + Stage 2 outputs. */
    fun buildPostAnalysisTune(
        features: LslAcousticFeatures,
        outcome: LslAnalysisOutcome
    ): LslSonificationResult {
        val pitchNorm = ((features.dominantPeakHz - 800.0) / 4200.0).coerceIn(0.0, 1.0)
        val rootHz = 220.0 * 2.0.pow(pitchNorm * 1.25)
        val decayNorm = ((features.decayDbPerSec - 40.0) / 260.0).coerceIn(0.0, 1.0)
        val decayRate = 1.15 + 1.55 * decayNorm
        val shimmer = 1.28 - 0.50 * decayNorm

        return when (outcome.status) {
            LslStatus.INVALID -> LslSonificationResult(
                frequenciesHz = listOf(rootHz),
                shimmer = 0.65,
                warmthDecay = 2.9,
                summary = "Muted neutral tone encoding an invalid/rejected acoustic scan."
            )
            LslStatus.UNKNOWN -> LslSonificationResult(
                frequenciesHz = listOf(rootHz, rootHz * 1.5, rootHz * 2.0),
                shimmer = shimmer,
                warmthDecay = decayRate,
                summary = "Open neutral fifth derived directly from measured acoustic resonance (UNKNOWN / not in active library)."
            )
            LslStatus.AMBIGUOUS -> LslSonificationResult(
                frequenciesHz = listOf(rootHz, rootHz * 1.12246, rootHz * 1.49831, rootHz * 2.0),
                shimmer = max(0.7, shimmer * 0.92),
                warmthDecay = decayRate,
                summary = "Unresolved suspended voicing representing an AMBIGUOUS match across plausible library classes."
            )
            LslStatus.MATCH -> {
                val dist = outcome.winningDistance ?: 0.0
                val fitBonus = exp(-0.22 * dist)
                LslSonificationResult(
                    frequenciesHz = listOf(rootHz, rootHz * 1.25, rootHz * 1.5, rootHz * 1.875, rootHz * 2.0),
                    shimmer = (shimmer * (0.9 + 0.15 * fitBonus)).coerceIn(0.7, 1.35),
                    warmthDecay = decayRate,
                    summary = "Post-analysis sonification of validated library MATCH (${outcome.matchedDisplayName}) driven by measured acoustic resonance and damping."
                )
            }
        }
    }
}
