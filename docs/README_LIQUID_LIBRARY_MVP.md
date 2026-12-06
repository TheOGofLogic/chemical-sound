# Liquid Library Matcher MVP (`LA-LIB-1.0`)

## Purpose

This MVP does not claim that the sensor directly understands chemistry. It performs four bounded operations:

1. Receive an acoustic feature vector.
2. Compare the vector with trained library entries.
3. Return `MATCH`, `AMBIGUOUS`, `UNKNOWN`, or `INVALID`.
4. On `MATCH`, recite the name, formula/mixture description, and explanatory text stored in the matched library entry.

## Scientific Boundary

The formula is metadata retrieved from the library after classification. It is not measured or derived from the acoustic signal.

For pure compounds (such as distilled water `H2O`, ethanol `C2H6O`, acetic acid `C2H4O2`, hydrogen peroxide `H2O2`), a molecular formula may be stored (`PURE_COMPOUND`). For mixtures such as tap water, milk, vinegar, brine, and vegetable oil, store a composition description (`MIXTURE_DESCRIPTION`) rather than representing the material as one exact molecular formula.

## Files

- `src/liquid_analyzer/liquid_library_matcher.py`: transparent weighted tolerance matcher with rejection and ambiguity handling (Python CLI + library).
- `LiquidAnalyzer/Consumer/LiquidLibraryMVPMatcher.swift`: bit-identical Swift implementation connected directly to the iOS app's extracted acoustic features and Stage 3 voice recitation.
- `Assets/liquid_library.schema.json`: Draft 2020-12 JSON Schema (`schema_version = "1.0"`) for the recognition library.
- `Assets/liquid_library.template.json`: editable starter library with placeholder zero centers.

## Matching Rule

For each parameter:

```text
normalized_miss = abs(input - center) / tolerance
```

The candidate distance is the weighted root-mean-square normalized miss. A match is accepted only when:

- best distance is at or below `accept_distance`; and
- separation from the second-best distance is at least `minimum_margin`.

Otherwise the result is `AMBIGUOUS` or `UNKNOWN`.

## Training Requirement

Replace all zero centers and placeholder tolerances with frozen values derived from the chosen training protocol (`5×4` placement-aware MAD pairing). Blind-test scans must never update the library.

## Unknown-Liquid Workflow Boundary

Automatic creation of new entries from `UNKNOWN` inputs is intentionally out of scope. An `UNKNOWN` scan is preserved in History as an unlabeled observation, and only becomes a named library entry through an explicit, controlled pairing/training step.
