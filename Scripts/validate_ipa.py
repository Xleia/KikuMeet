#!/usr/bin/env python3
"""Cross-platform packaging validation, including Mach-O LC_BUILD_VERSION (iOS=2).
Accept only a thin arm64 executable; simulator arm64 is explicitly rejected.
"""
import hashlib
import os
import re
from pathlib import Path
import argparse, plistlib, struct, zipfile

def verify_macho(blob):
    if len(blob)<32: raise ValueError('truncated Mach-O')
    magic, cpu, subtype, filetype, ncmds, sizeofcmds, flags, reserved=struct.unpack_from('<8I',blob)
    if magic!=0xfeedfacf or cpu!=0x0100000c or filetype!=2: raise ValueError('not thin arm64 MH_EXECUTE')
    if ncmds>10000 or 32+sizeofcmds>len(blob): raise ValueError('invalid load commands')
    off=32; platforms=[]
    for _ in range(ncmds):
        if off+8>32+sizeofcmds: raise ValueError('truncated command')
        cmd,size=struct.unpack_from('<2I',blob,off)
        if size<8 or off+size>32+sizeofcmds: raise ValueError('invalid command size')
        if cmd==0x32:
            if size<24: raise ValueError('invalid LC_BUILD_VERSION')
            platform,minos,sdk,ntools=struct.unpack_from('<4I',blob,off+8)
            platforms.append(platform)
            if minos < (26<<16): raise ValueError('deployment target below iOS 26')
        if cmd==0x1d: raise ValueError('LC_CODE_SIGNATURE present; expected unsigned binary')
        off+=size
    if off!=32+sizeofcmds or platforms!=[2]: raise ValueError(f'expected iOS device platform (2), got {platforms}')
    return 'thin arm64 MH_EXECUTE, iOS device platform, no LC_CODE_SIGNATURE'

def verify_ipa(path,bundle):
    prefix='Payload/Asakai.app/'
    with zipfile.ZipFile(path) as z:
        names=z.namelist()
        if len(names)!=len(set(names)): raise ValueError('duplicate archive members')
        if z.testzip() is not None: raise ValueError('bad ZIP CRC')
        if prefix not in names or any(n!='Payload/' and not n.startswith(prefix) for n in names): raise ValueError('expected one Payload/Asakai.app directory')
        if any('..' in n.split('/') or '\\' in n for n in names): raise ValueError('unsafe ZIP paths')
        if any('/_CodeSignature/' in n or n.endswith('/embedded.mobileprovision') for n in names): raise ValueError('unexpected signature or provisioning profile')
        p=plistlib.loads(z.read(prefix+'Info.plist'))
        expected={'CFBundleIdentifier':bundle,'CFBundleExecutable':'Asakai','CFBundlePackageType':'APPL','MinimumOSVersion':'26.0','DTPlatformName':'iphoneos'}
        for k,v in expected.items():
            if p.get(k)!=v: raise ValueError(f'Info.plist {k}: expected {v}, got {p.get(k)}')
        if p.get('CFBundleSupportedPlatforms')!=['iPhoneOS']: raise ValueError('not iPhoneOS bundle')
        if not p.get('NSMicrophoneUsageDescription'): raise ValueError('microphone purpose missing')
        version = p.get('CFBundleShortVersionString')
        if not isinstance(version, str):
            raise ValueError('invalid KikuMeet version')
        continuous = (re.fullmatch(r'[0-9]+\.[0-9]+\.[0-9]+', version)
                      and (0, 3, 2) <= tuple(map(int, version.split('.'))) < (0, 5, 0))
        if p.get('UIBackgroundModes', []) != (['audio'] if continuous else []):
            raise ValueError('unexpected background modes for this release')
        if p.get('UIRequiredDeviceCapabilities') and 'arm64' not in p['UIRequiredDeviceCapabilities']: print('Note: optional capabilities key present')
        print('Info.plist:',p['CFBundleIdentifier'],p['CFBundleShortVersionString'],p['MinimumOSVersion'],p['DTPlatformName'])
        print(verify_macho(z.read(prefix+'Asakai')))
        print('ZIP structure, CRC, and unsigned Payload/Asakai.app: OK')
    return p


def publish_ipa(path, bundle, output_dir, version_config=None):
    info = verify_ipa(path, bundle)
    version = info['CFBundleShortVersionString']
    build = info.get('CFBundleVersion', '')
    if (not re.fullmatch(r'[0-9]+\.[0-9]+\.[0-9]+', version)
            or not isinstance(build, str) or not re.fullmatch(r'[0-9]+', build)):
        raise ValueError('invalid KikuMeet version or build')
    if version_config is not None:
        config = Path(version_config).read_text(encoding='utf-8')
        for key, expected in [('MARKETING_VERSION', version), ('CURRENT_PROJECT_VERSION', build)]:
            values = re.findall(rf'^[ \t]*{key}[ \t]*=[ \t]*([^/\s]+)[ \t]*(?://.*)?$', config, re.M)
            if values != [expected]:
                raise ValueError(f'{key} does not match release configuration')
    name = f'KikuMeet-v{version}.ipa'
    data = Path(path).read_bytes()
    digest = hashlib.sha256(data).hexdigest()
    dest = Path(output_dir) / name
    dest.write_bytes(data)
    dest.with_suffix('.ipa.sha256').write_text(f'{digest}  {name}\n', encoding='ascii')
    print(f'Version: {version} ({build})')
    print(f'IPA: {name}')
    return name


if __name__=='__main__':
    parser=argparse.ArgumentParser(); parser.add_argument('ipa'); parser.add_argument('bundle')
    parser.add_argument('--output-dir')
    parser.add_argument('--version-config')
    a = parser.parse_args()
    if a.version_config and not a.output_dir:
        parser.error('--version-config requires --output-dir')
    if a.output_dir:
        name = publish_ipa(a.ipa, a.bundle, a.output_dir, a.version_config)
        if os.environ.get('GITHUB_OUTPUT'):
            with open(os.environ['GITHUB_OUTPUT'], 'a', encoding='utf-8') as outputs:
                outputs.write(f'ipa={name}\n')
    else:
        verify_ipa(a.ipa, a.bundle)
