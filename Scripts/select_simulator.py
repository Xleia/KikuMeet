#!/usr/bin/env python3
import json, subprocess, re
raw = subprocess.check_output(['xcrun','simctl','list','devices','available','-j'],text=True)
devices = json.loads(raw)['devices']
choices = []
for runtime, entries in devices.items():
    match = re.fullmatch(r'com\.apple\.CoreSimulator\.SimRuntime\.iOS-(26(?:-\d+)+)',runtime)
    if not match: continue
    version = tuple(map(int,match.group(1).split('-')))
    for device in entries:
        if device.get('isAvailable',True) and device['name']=='iPhone 17 Pro Max':
            choices.append((version,device['udid']))
if not choices: raise SystemExit('No available iPhone 17 Pro Max iOS 26 simulator. Check simctl list and runner image.')
print(max(choices)[1])
