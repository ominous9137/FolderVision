#!/usr/bin/env python3
"""macOS: python3 Tests/run_slideshow_regression.py

Compile the production slideshow window and play a few generated pictures and a damaged one. It covers the screen for some seconds. No third-party dependencies are required.
"""
from pathlib import Path
import subprocess
import tempfile

root = Path(__file__).resolve().parents[1]
with tempfile.TemporaryDirectory(prefix='foldervision-slideshow-tests-') as directory:
    directory = Path(directory)
    source = directory / 'main.swift'
    source.write_text((root / 'FlowVision/Sources/Views/SlideshowWindow.swift').read_text() + (root / 'Tests/SlideshowRegression.swift').read_text())
    executable = directory / 'slideshow-regression'
    subprocess.run(['xcrun', 'swiftc', '-swift-version', '5', '-module-cache-path', str(directory / 'ModuleCache'), str(source), '-o', str(executable)], check=True)
    subprocess.run([str(executable), str(directory)], check=True)
