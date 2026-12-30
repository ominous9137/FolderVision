#!/usr/bin/env python3
"""macOS: python3 Tests/run_shared_copy_regression.py

Compile the production code that erases personal data before sharing and filters by date, and check it on photos and a video made for the test. No app launch or third-party dependencies are required.
"""
from pathlib import Path
import subprocess
import tempfile

root = Path(__file__).resolve().parents[1]
with tempfile.TemporaryDirectory(prefix='foldervision-share-tests-') as directory:
    directory = Path(directory)
    source = directory / 'main.swift'
    common = root / 'FlowVision/Sources/Common'
    source.write_text((common / 'SharedCopy.swift').read_text() + (common / 'MediaDate.swift').read_text()
                      + (root / 'Tests/SharedCopyRegression.swift').read_text())
    executable = directory / 'shared-copy-regression'
    subprocess.run(['xcrun', 'swiftc', '-swift-version', '5', '-suppress-warnings', '-module-cache-path', str(directory / 'ModuleCache'), str(source), '-o', str(executable)], check=True)
    subprocess.run([str(executable), str(directory)], check=True)
