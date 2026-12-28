#!/usr/bin/env python3
import json
import os
import re
import subprocess

version = os.environ.get("XCODE_VERSION", "26.6")
targets = {"26.6": (26, "iPhone 17 Pro Max"), "27.2": (27, "iPhone 18 Pro Max")}
if version not in targets:
    raise SystemExit(f"Unsupported Xcode version: {version}")
major, model = targets[version]
raw = subprocess.check_output(["xcrun", "simctl", "list", "devices", "available", "-j"], text=True)
choices = []
for runtime, entries in json.loads(raw)["devices"].items():
    match = re.fullmatch(r"com\.apple\.CoreSimulator\.SimRuntime\.iOS-(\d+(?:-\d+)+)", runtime)
    if not match:
        continue
    release = tuple(map(int, match.group(1).split("-")))
    if release[0] != major:
        continue
    for device in entries:
        if device.get("isAvailable", True) and device["name"] == model:
            choices.append((release, device["udid"]))
if not choices:
    raise SystemExit(f"No available {model} iOS {major} simulator. Check simctl list and runner image.")
print(max(choices)[1])
