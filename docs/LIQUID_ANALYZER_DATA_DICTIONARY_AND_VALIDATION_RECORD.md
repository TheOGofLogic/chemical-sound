# Liquid Analyzer Data Dictionary & Validation Record Specification (`LA-MDMP-1`)

- **Feature Schema:** [schemas/liquid-acoustic-feature-record-1.0.json](../schemas/liquid-acoustic-feature-record-1.0.json) (`LA-FEATURES/1.0`)
- **Validation Record Schema (Summary / Legacy):** [schemas/liquid-analyzer-validation-record-1.0.json](../schemas/liquid-analyzer-validation-record-1.0.json) (`LA-VALIDATION-RECORD/1.0`)
- **Strict Blind Validation Record Schema (Provisional Engineering Criteria):** [schemas/blind-validation-record.schema.json](../schemas/blind-validation-record.schema.json) (`blind-validation-record.schema.json`)
- **Governing Rule:** Chemical formulas (`chemical_formula`, e.g., `H2O`) and literature constants (`REFERENCE_ONLY`) are strictly library metadata retrieved *after* a validated empirical match. Uncalibrated physical fields remain `CALIBRATION_REQUIRED`; unsupported fields remain `NOT_MEASURED`.

---

## 1. Data Dictionary

### Sample Identity Fields
- `sample_id`: Unique identifier for the physical sample or reference liquid (e.g. `WATER_001` / `H2O_DIST`).
- `sample_name`: Human-readable name assigned to the known reference substance (e.g. `Distilled Water`).
- `chemical_formula`: Known chemical formula stored strictly as reference metadata (never inferred directly from phone audio).
- `library_class`: Category organizing samples in the reference library (e.g. `water`, `milk`, `empty_container`).
- `reference_status`: `known` | `blind` | `unknown`.

### Acquisition Fields
- `acquisition_id`, `training_group_id`, `run_number`, `device_model`, `setup_type` (`dry` | `direct_contact` | `3_inch`), `temperature_f`, `placement_id`.
- **Placement Rule:** Individual acquisitions and `placement_id` values must always be preserved rather than collapsed into a single average, so placement variability remains measurable.

### Measured Feature Fields
- `feature_id`, `feature_value`, `unit`, `feature_min`, `feature_max`, `feature_center`, `feature_spread`, `feature_weight`.

### Matching & Decision Fields
- `query_value`, `difference`, `normalized_difference`, `tolerance_level`, `within_tolerance`, `feature_match_score`, `matched_feature_count`, `usable_feature_count`, `overall_match_score`, `candidate_rank`.
- `decision`: `MATCH` | `POSSIBLE_MATCH` | `AMBIGUOUS` | `NO_MATCH` | `INSUFFICIENT_DATA`.
- `matched_sample_id`, `runner_up_sample_id`, `confidence_margin`.
- `validation_status`: `PASS` | `FAIL` | `AMBIGUOUS` | `NO_MATCH` | `INSUFFICIENT_DATA` | `NOT_EVALUATED`.

### Ground-Truth Fields (Post-Freeze Reveal Only)
- `true_sample_id`, `prediction_correct`, `blind_test`, `notes` (must never alter numerical classification after prediction freeze).

---

## 2. Critical Validation Separation Rule
The classifier accesses strictly:
```
unknown measurements -> trained library parameters -> matching algorithm -> frozen prediction (prediction_sha256)
```
It must NEVER access `true_sample_id` until after `classifier_result` / `frozen_prediction` has been frozen. `INCONCLUSIVE_AMBIGUOUS`, `INCONCLUSIVE_INSUFFICIENT_DATA`, and `INCONCLUSIVE_POSSIBLE_MATCH` outcomes remain explicitly distinguished from confident identification failures (`FAIL_WRONG_IDENTIFICATION`, `FAIL_FALSE_MATCH`, `FAIL_MISSED_IDENTIFICATION`).

---

## 3. Provisional Blind Validation Thresholds & Decision Hierarchy (`STRICT_V1`)

> These conservative engineering thresholds must be frozen **before** examining blind-test identities or results. They are engineering acceptance criteria, not experimentally established performance claims.

### Decision Logic Hierarchy
```text
IF usable_feature_count < minimum_usable_features (6)
   OR feature_coverage < minimum_feature_coverage (0.75):
    decision = INSUFFICIENT_DATA

ELSE IF best_match_score < minimum_possible_match_score (0.75)
   OR match_ratio < 0.65:
    decision = NO_MATCH

ELSE IF best_match_score >= minimum_match_score (0.85)
   AND match_ratio >= minimum_match_ratio (0.80)
   AND hard_feature_failures <= maximum_hard_feature_failures (1)
   AND critical_feature_failure == false
   AND confidence_margin < minimum_confidence_margin (0.08):
    decision = AMBIGUOUS

ELSE IF best_match_score >= minimum_match_score (0.85)
   AND match_ratio >= minimum_match_ratio (0.80)
   AND hard_feature_failures <= maximum_hard_feature_failures (1)
   AND critical_feature_failure == false
   AND confidence_margin >= minimum_confidence_margin (0.08):
    decision = MATCH

ELSE:
    decision = POSSIBLE_MATCH
```

### Blind Validation Outcomes
- `PASS` (`counts_as_success = true`, `counts_as_failure = false`): `IN_LIBRARY` + `MATCH` equals `true_sample_id`, or `OUT_OF_LIBRARY` + `NO_MATCH`.
- `FAIL_WRONG_IDENTIFICATION` (`counts_as_failure = true`): `IN_LIBRARY` + `MATCH` predicts the wrong sample.
- `FAIL_FALSE_MATCH` (`counts_as_failure = true`): `OUT_OF_LIBRARY` sample receives `MATCH`.
- `FAIL_MISSED_IDENTIFICATION` (`counts_as_failure = true`): valid `IN_LIBRARY` sample receives `NO_MATCH`.
- `INCONCLUSIVE_AMBIGUOUS` / `INCONCLUSIVE_INSUFFICIENT_DATA` / `INCONCLUSIVE_POSSIBLE_MATCH` (`counts_as_success = false`, `counts_as_failure = false`): never collapsed into wrong-identification failures, and never counted as successful identifications.

### Whole-Study Acceptance Thresholds (All 8 Required for Study `PASS`)
1. Correct-identification rate `>= 90%`
2. Wrong-identification rate `<= 5%`
3. Out-of-library false-match rate `<= 5%`
4. Inconclusive rate `<= 15%`
5. Every library liquid appears in the blind set
6. Zero test acquisitions used to train their own reference profile
7. No threshold changed after blind-test identities or results were examined
8. Every prediction chronologically frozen before ground truth disclosure (`ground_truth.revealed_at >= prediction_frozen_at`)

### Structural Pass vs. Scientific Pass
JSON Schema validation verifies **structure only**. Every blind validation record MUST subsequently pass the dedicated **semantic validator** (`validate_blind_record_semantics` in Python / `LABlindSemanticValidator.validate` in Swift), which independently recalculates `feature_coverage`, `match_ratio`, `confidence_margin`, `hard_feature_failures`, `critical_feature_failure`, dynamic `threshold_checks`, chronological freeze order, and `validation_result`.
