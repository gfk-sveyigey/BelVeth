"""Reject partial, missing, failed or skipped UI sessions after evidence export."""
import json
from pathlib import Path
import re
import sys


def verify(evidence: Path) -> dict:
    source = Path(__file__).parents[1] / "FrameLabelerUITests/FrameLabelerUITests.swift"
    methods = re.findall(r"\bfunc (test\w+)\(", source.read_text(encoding="utf-8"))
    activity = "testLiveActivityDisplaySample"
    if methods.count(activity) != 1 or len(set(methods)) != len(methods):
        raise ValueError("UI test methods must be unique and include the activity test")
    expected = {"activity-test-summary.json": 1, "test-summary.json": len(methods) - 1}
    sessions = {}
    for filename, count in expected.items():
        summary = json.loads((evidence / filename).read_text(encoding="utf-8"))
        if not (summary["totalTestCount"] == summary["passedTests"] == count
                and summary["failedTests"] == summary["skippedTests"] == 0
                and summary["expectedFailures"] == 0 and summary["result"] == "Passed"):
            raise ValueError(f"{filename}: expected {count} tests actually passed without skips")
        sessions[filename] = {key: summary[key] for key in
                              ("totalTestCount", "passedTests", "failedTests", "skippedTests")}
    return {"expectedMethods": methods, "sessions": sessions, "passedTests": len(methods)}


if __name__ == "__main__":
    evidence = Path(sys.argv[1])
    result = verify(evidence)
    (evidence / "ui-verification.json").write_text(
        json.dumps(result, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")
    print(f"Both UI sessions passed all {result['passedTests']} tests without skips.")
