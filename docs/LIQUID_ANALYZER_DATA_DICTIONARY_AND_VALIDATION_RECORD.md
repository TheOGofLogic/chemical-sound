# Liquid Analyzer Data Dictionary & Validation Record Specification (`LA-MDMP-1`)

- **Feature Schema:** [schemas/liquid-acoustic-feature-record-1.0.json](../schemas/liquid-acoustic-feature-record-1.0.json) (`LA-FEATURES/1.0`)
- **Validation Record Schema:** [schemas/liquid-analyzer-validation-record-1.0.json](../schemas/liquid-analyzer-validation-record-1.0.json) (`LA-VALIDATION-RECORD/1.0`)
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
It must NEVER access `true_sample_id` until after `classifier_result` has been frozen and hashed. `AMBIGUOUS`, `NO_MATCH`, and `INSUFFICIENT_DATA` outcomes remain explicitly distinguished from `FAIL`.
