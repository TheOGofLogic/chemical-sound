import json
import math
from pathlib import Path

OUTCOMES = {"MATCH", "AMBIGUOUS", "UNKNOWN", "INVALID"}
VALID_FORMULA_STATUSES = {
    "PURE_COMPOUND",
    "MIXTURE_DESCRIPTION",
    "FORMULATION_UNKNOWN",
}
VALID_PROVENANCES = {
    "EMPIRICALLY_TRAINED",
    "PHYSICS_SEEDED",
    "CALIBRATED",
    "VALIDATED_FOR_TEST_SCOPE",
    "RESEARCH_ONLY",
}


def validate_library(library):
    """Validates a Liquid Analyzer Recognition Library dict against LA-LIB-1.0 schema rules."""
    if not isinstance(library, dict):
        raise ValueError("Library must be a JSON object")
    if library.get("schema_version") != "1.0":
        raise ValueError("schema_version must equal '1.0'")
    if not isinstance(library.get("library_version"), str) or not library["library_version"]:
        raise ValueError("library_version must be a non-empty string")
    decision = library.get("decision")
    if not isinstance(decision, dict):
        raise ValueError("decision must be an object")
    if float(decision.get("accept_distance", 0.0)) <= 0.0:
        raise ValueError("decision.accept_distance must be > 0")
    if float(decision.get("minimum_margin", -1.0)) < 0.0:
        raise ValueError("decision.minimum_margin must be >= 0")
    entries = library.get("entries")
    if not isinstance(entries, list) or not entries:
        raise ValueError("entries must be a non-empty list")
    for entry in entries:
        for req in ("entry_id", "display_name", "formula", "recitation", "parameters"):
            if req not in entry:
                raise ValueError(f"Entry missing required field '{req}'")
        if "formula_status" in entry and entry["formula_status"] not in VALID_FORMULA_STATUSES:
            raise ValueError(f"Invalid formula_status: {entry['formula_status']}")
        if "provenance" in entry and entry["provenance"] not in VALID_PROVENANCES:
            raise ValueError(f"Invalid provenance: {entry['provenance']}")
        params = entry["parameters"]
        if not isinstance(params, list) or not params:
            raise ValueError(f"Entry '{entry['entry_id']}' must define at least one parameter")
        for p in params:
            if float(p["tolerance"]) <= 0.0:
                raise ValueError(f"Parameter '{p['id']}' tolerance must be > 0")
            if float(p.get("weight", 1.0)) < 0.0:
                raise ValueError(f"Parameter '{p['id']}' weight must be >= 0")
    return True


def _distance(features, entry):
    total = 0.0
    weight_sum = 0.0
    details = []
    for p in entry["parameters"]:
        pid = p["id"]
        if pid not in features:
            return math.inf, [{"parameter": pid, "status": "MISSING"}]
        val = float(features[pid])
        if not math.isfinite(val):
            return math.inf, [{"parameter": pid, "status": "NON_FINITE"}]
        tol = max(float(p["tolerance"]), 1e-12)
        z = abs(val - float(p["center"])) / tol
        w = float(p.get("weight", 1.0))
        total += w * z * z
        weight_sum += w
        details.append({"parameter": pid, "normalized_miss": z, "within_tolerance": z <= 1.0})
    return math.sqrt(total / max(weight_sum, 1e-12)), details


def identify(features, library):
    if not isinstance(features, dict) or not features:
        return {"outcome": "INVALID", "reason": "Missing feature vector"}
    ranked = []
    for entry in library["entries"]:
        d, details = _distance(features, entry)
        ranked.append(
            {
                "entry_id": entry["entry_id"],
                "display_name": entry["display_name"],
                "distance": d,
                "details": details,
                "formula": entry["formula"],
                "formula_status": entry.get("formula_status", "FORMULATION_UNKNOWN"),
                "provenance": entry.get("provenance", "RESEARCH_ONLY"),
                "physics_ref_id": entry.get("physics_ref_id"),
                "recitation": entry["recitation"],
            }
        )
    ranked.sort(key=lambda x: x["distance"])
    best = ranked[0]
    second = ranked[1] if len(ranked) > 1 else None
    threshold = float(library["decision"]["accept_distance"])
    margin = float(library["decision"]["minimum_margin"])
    if not math.isfinite(best["distance"]) or best["distance"] > threshold:
        return {
            "outcome": "UNKNOWN",
            "best_candidate": best,
            "ranking": ranked,
            "reason": "No library entry passed the frozen acceptance distance",
        }
    if second and (second["distance"] - best["distance"]) < margin:
        return {
            "outcome": "AMBIGUOUS",
            "best_candidate": best,
            "second_candidate": second,
            "ranking": ranked,
            "reason": "Best and second-best entries are too close",
        }
    return {
        "outcome": "MATCH",
        "entry_id": best["entry_id"],
        "display_name": best["display_name"],
        "formula": best["formula"],
        "formula_status": best["formula_status"],
        "provenance": best["provenance"],
        "physics_ref_id": best["physics_ref_id"],
        "recitation": best["recitation"],
        "distance": best["distance"],
        "parameter_breakdown": best["details"],
        "ranking": ranked,
    }


def main():
    import argparse

    ap = argparse.ArgumentParser(description="Liquid Library Matcher MVP (LA-LIB-1.0)")
    ap.add_argument("library", help="Path to LA-LIB-1.0 JSON library")
    ap.add_argument("features", help="Path to JSON feature vector")
    args = ap.parse_args()
    library = json.loads(Path(args.library).read_text(encoding="utf-8"))
    validate_library(library)
    features = json.loads(Path(args.features).read_text(encoding="utf-8"))
    print(json.dumps(identify(features, library), indent=2))


if __name__ == "__main__":
    main()
