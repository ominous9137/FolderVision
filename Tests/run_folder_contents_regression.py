#!/usr/bin/env python3
"""macOS: python3 Tests/run_folder_contents_regression.py

Compile the production count of folder contents and check it with generated files. No app launch or third-party dependencies are required.
"""
from pathlib import Path
import subprocess
import tempfile

root = Path(__file__).resolve().parents[1]
with tempfile.TemporaryDirectory(prefix='foldervision-contents-tests-') as directory:
    directory = Path(directory)
    source = directory / 'main.swift'
    source.write_text((root / 'FlowVision/Sources/Common/FolderContents.swift').read_text()
                      + (root / 'Tests/FolderContentsRegression.swift').read_text())
    executable = directory / 'folder-contents-regression'
    subprocess.run(['xcrun', 'swiftc', '-swift-version', '5', '-module-cache-path', str(directory / 'ModuleCache'), str(source), '-o', str(executable)], check=True)
    subprocess.run([str(executable), str(directory)], check=True)
