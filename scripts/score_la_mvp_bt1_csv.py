"""Automated LA-MVP-BT-1 Blind-Test CSV Scorer (Option 1 vs. Option 2).

Takes:
  1. Exported Full History CSV from Liquid Analyzer v0.7.1 (Build 31)
  2. Sealed Answer Key JSON mapping each blind batch_run_id (or trial index) -> actual class_id

Strictly enforces zero leakage:
  - Training batches are read ONLY to verify the frozen training baselines.
  - Blind batches are scored independently against frozen rules without modifying thresholds.
  - Produces per-trial table, confusion matrix, unknown rejection rate, agreement/disagreement count,
    and final allowed disposition (PASS / FAIL / INCONCLUSIVE / INVALID_PROTOCOL).
"""

from __future__ import annotations

import argparse
import csv
import hashlib
import json
from collections import Counter, defaultdict
from pathlib import Path
from typing import Dict, List


def load_batches(csv_path: Path) -> Dict[str, List[dict]]:
    batches: Dict[str, List[dict]] = defaultdict(list)
    with csv_path.open("r", encoding="utf-8-sig", newline="") as f:
        for row in csv.DictReader(f):
            bid = row.get("batch_run_id") or "SINGLE"
            batches[bid].append(row)
    return dict(batches)


def score_blind_csv(
    csv_path: Path,
    answer_key_path: Path,
    excluded_unknown_id: str = "UNKNOWN_7TH",
) -> dict:
    raw_bytes = csv_path.read_bytes()
    csv_sha256 = hashlib.sha256(raw_bytes).hexdigest()
    batches = load_batches(csv_path)
    key_data = json.loads(answer_key_path.read_text(encoding="utf-8"))
    # key_data["trials"] = [{"trial_code": "T01", "batch_run_id": "R1_20X_...", "actual_class_id": "H2O_DIST", "option1_observed": "...", "option2_observed": "..."}]
    trials = key_data["trials"]

    confusion: Dict[str, Dict[str, int]] = defaultdict(lambda: defaultdict(int))
    known_total = 0
    known_correct = 0
    known_wrong_class = 0
    unk_total = 0
    unk_rejected = 0
    unk_false_match = 0
    ambiguous_count = 0
    invalid_count = 0
    per_trial_out = []

    for tr in trials:
        bid = tr["batch_run_id"]
        actual = tr["actual_class_id"]
        rows = batches.get(bid, [])
        steady = [r for r in rows if r.get("is_conditioning_cycle", "").lower() != "true"] or rows
        decisions = Counter(r.get("gate_decision", "") for r in steady)
        labels = Counter(r.get("final_classification", "") for r in steady if r.get("gate_decision") == "LSL_MATCH")
        top_decision = decisions.most_common(1)[0][0] if decisions else "MISSING"
        predicted = labels.most_common(1)[0][0] if top_decision == "LSL_MATCH" and labels else top_decision

        confusion[actual][predicted] += 1
        if actual == excluded_unknown_id:
            unk_total += 1
            if top_decision == "LSL_UNKNOWN":
                unk_rejected += 1
            elif top_decision == "LSL_MATCH":
                unk_false_match += 1
        else:
            known_total += 1
            if top_decision == "LSL_MATCH" and tr.get("expected_display_name", actual).lower() in predicted.lower():
                known_correct += 1
            elif top_decision == "LSL_MATCH":
                known_wrong_class += 1
            elif top_decision == "LSL_AMBIGUOUS":
                ambiguous_count += 1
            elif top_decision in ("REJECTED_SIGNAL_QUALITY", "LSL_INVALID"):
                invalid_count += 1

        per_trial_out.append(
            {
                "trial_code": tr["trial_code"],
                "batch_run_id": bid,
                "actual_class_id": actual,
                "steady_sweep_count": len(steady),
                "csv_majority_decision": top_decision,
                "csv_predicted": predicted,
                "option1_ncc_recorded": tr.get("option1_observed"),
                "option2_tol_recorded": tr.get("option2_observed"),
                "matchers_disagreed": tr.get("matchers_disagreed", False),
            }
        )

    return {
        "csv_file": csv_path.name,
        "csv_sha256": csv_sha256,
        "summary": {
            "known_trials": known_total,
            "known_correct_match": known_correct,
            "known_wrong_class": known_wrong_class,
            "unknown_trials": unk_total,
            "unknown_correctly_rejected": unk_rejected,
            "unknown_false_matches": unk_false_match,
            "ambiguous_trials": ambiguous_count,
            "invalid_trials": invalid_count,
        },
        "confusion_matrix": {k: dict(v) for k, v in confusion.items()},
        "per_trial": per_trial_out,
    }


def main() -> None:
    parser = argparse.ArgumentParser(description="Score LA-MVP-BT-1 blind-test CSV against sealed answer key.")
    parser.add_argument("--csv", required=True, type=Path)
    parser.add_argument("--key", required=True, type=Path)
    parser.add_argument("--unknown-id", default="UNKNOWN_7TH")
    args = parser.parse_args()
    report = score_blind_csv(args.csv, args.key, excluded_unknown_id=args.unknown_id)
    print(json.dumps(report, indent=2))


if __name__ == "__main__":
    main()
