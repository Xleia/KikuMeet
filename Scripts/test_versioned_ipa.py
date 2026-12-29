import hashlib
import os
from pathlib import Path
import plistlib
import subprocess
import sys
import tempfile
import unittest
import zipfile

from test_validate_ipa import macho
from validate_ipa import publish_ipa


class VersionedIpaTests(unittest.TestCase):
    bundle = 'com.asakai.practice'

    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.folder = Path(temp.name)
        self.source = self.folder / 'fixture.zip'

    def fixture(self, version='0.3.1', build='10', platform=2):
        info = dict(CFBundleIdentifier=self.bundle, CFBundleExecutable='Asakai',
                    CFBundlePackageType='APPL', MinimumOSVersion='26.0',
                    DTPlatformName='iphoneos', CFBundleSupportedPlatforms=['iPhoneOS'],
                    NSMicrophoneUsageDescription='Fixture', CFBundleShortVersionString=version,
                    CFBundleVersion=build)
        with zipfile.ZipFile(self.source, 'w') as archive:
            archive.writestr('Payload/Asakai.app/', b'')
            archive.writestr('Payload/Asakai.app/Info.plist', plistlib.dumps(info))
            archive.writestr('Payload/Asakai.app/Asakai', macho(platform=platform))

    def test_workflow_output_name_and_checksum(self):
        self.fixture()
        outputs = self.folder / 'outputs'
        script = Path(__file__).with_name('validate_ipa.py')
        subprocess.run([sys.executable, '-B', str(script), str(self.source), self.bundle,
                        '--output-dir', str(self.folder)], capture_output=True, check=True,
                       env={**os.environ, 'GITHUB_OUTPUT': str(outputs)})
        name = 'KikuMeet-v0.3.1.ipa'
        self.assertEqual(outputs.read_text().strip(), 'ipa=' + name)
        self.assertEqual((self.folder / name).read_bytes(), self.source.read_bytes())
        digest = hashlib.sha256(self.source.read_bytes()).hexdigest()
        self.assertEqual((self.folder / (name + '.sha256')).read_text().split(), [digest, name])

    def test_next_version_uses_plist(self):
        self.fixture(version='0.4.1', build='13')
        self.assertEqual(publish_ipa(self.source, self.bundle, self.folder), 'KikuMeet-v0.4.1.ipa')

    def test_no_output_for_simulator_or_invalid_filename(self):
        for kwargs in [{'version': '../bad'}, {'version': '0.3'}, {'build': ''}, {'platform': 7}]:
            with self.subTest(kwargs=kwargs):
                self.fixture(**kwargs)
                with self.assertRaises(ValueError):
                    publish_ipa(self.source, self.bundle, self.folder)
                self.assertEqual(list(self.folder.glob('*.ipa*')), [])
