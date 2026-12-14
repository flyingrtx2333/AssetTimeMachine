"""Compile isolated merge scenarios against the production ATMSync module and Swift types."""
from pathlib import Path
import subprocess
import tempfile


def run_cloud_regression(scenarios: str) -> None:
    root = Path(__file__).resolve().parents[1]
    app = root / "AssetTimeMachine"
    source = (app / "ImportExport.swift").read_text()
    payload = source[source.index("nonisolated struct ExportPayload:"):source.index("nonisolated struct VersionedExportPayload:")]
    support = """import Foundation
import ATMSync
enum AssetGroup: String { case financial, physical, liability }
enum SyncDeletedEntityKind: String { case category, item, snapshot, entry }
"""
    with tempfile.TemporaryDirectory(prefix="atm-cloud-") as folder:
        path = Path(folder)
        main = path / "main.swift"
        main.write_text(support + payload + scenarios)
        sources = sorted((root / "Packages/ATMSync/Sources/ATMSync").glob("*.swift"))
        subprocess.run(["swiftc", "-module-name", "ATMSync", "-emit-module", "-emit-library",
                        "-static", *sources, "-o", "libATMSync.a"], cwd=path, check=True)
        subprocess.run(["swiftc", "-I", ".", main, app / "SyncMergeService.swift",
                        "libATMSync.a", "-o", "probe"], cwd=path, check=True)
        subprocess.run([path / "probe"], cwd=path, check=True)
