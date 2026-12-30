#!/usr/bin/env python3
"""macOS: python3 Tests/run_update_regression.py

Compile the production code of the updater and let it install a small signed test app. No network, app launch or third-party dependencies are required.
"""
from pathlib import Path
import subprocess
import tempfile

root = Path(__file__).resolve().parents[1]
with tempfile.TemporaryDirectory(prefix='foldervision-update-tests-') as directory:
    directory = Path(directory)
    source = directory / 'main.swift'
    source.write_text((root / 'FlowVision/Sources/Common/UpdateEngine.swift').read_text() + (root / 'Tests/UpdateRegression.swift').read_text())
    executable = directory / 'update-regression'
    subprocess.run(['xcrun', 'swiftc', '-swift-version', '5', '-module-cache-path', str(directory / 'ModuleCache'), str(source), '-o', str(executable)], check=True)
    subprocess.run([str(executable), str(directory)], check=True)
