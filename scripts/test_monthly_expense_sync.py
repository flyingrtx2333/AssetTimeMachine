#!/usr/bin/env python3
"""Run ATMSync SPM unit tests covering MonthlyExpenseSyncStore and SyncedPreferencesMerge."""
from pathlib import Path
import subprocess
import sys

REPO = Path(__file__).resolve().parent.parent
cmd = [
    "swift", "test",
    "--package-path", str(REPO / "Packages" / "ATMSync"),
    "--scratch-path", "/tmp/atm-spm-sync-build",
]
raise SystemExit(subprocess.run(cmd, cwd=REPO).returncode)
