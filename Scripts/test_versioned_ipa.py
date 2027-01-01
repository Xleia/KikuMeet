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

    def fixture(self, version='0.3.1', build='10', platform=2, modes=None):
        info = dict(CFBundleIdentifier=self.bundle, CFBundleExecutable='Asakai',
                    CFBundlePackageType='APPL', MinimumOSVersion='26.0',
                    DTPlatformName='iphoneos', CFBundleSupportedPlatforms=['iPhoneOS'],
                    NSMicrophoneUsageDescription='Fixture', CFBundleShortVersionString=version,
                    CFBundleVersion=build)
        if modes is not None:
            info['UIBackgroundModes'] = modes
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

    def test_release_config_must_match_before_publication(self):
        config = self.folder / 'Base.xcconfig'
        config.write_text('MARKETING_VERSION = 0.3.3\nCURRENT_PROJECT_VERSION = 12\n', encoding='utf-8')
        for version, build in [('0.3.2', '12'), ('0.3.3', '11')]:
            with self.subTest(version=version, build=build):
                self.fixture(version=version, build=build, modes=['audio'])
                with self.assertRaisesRegex(ValueError, 'release configuration'):
                    publish_ipa(self.source, self.bundle, self.folder, config)
                self.assertEqual(list(self.folder.glob('*.ipa*')), [])
        self.fixture(version='0.3.3', build='12', modes=['audio'])
        self.assertEqual(publish_ipa(self.source, self.bundle, self.folder, config), 'KikuMeet-v0.3.3.ipa')

    def test_invalid_metadata_types_do_not_publish(self):
        for kwargs in [{'version': 123}, {'build': 12}]:
            with self.subTest(kwargs=kwargs):
                self.fixture(**kwargs)
                with self.assertRaises(ValueError):
                    publish_ipa(self.source, self.bundle, self.folder)
                self.assertEqual(list(self.folder.glob('*.ipa*')), [])

    def test_continuous_meeting_requires_audio_only(self):
        self.fixture(version='0.3.2', build='11', modes=['audio'])
        self.assertEqual(publish_ipa(self.source, self.bundle, self.folder), 'KikuMeet-v0.3.2.ipa')

    def test_missing_or_extra_background_modes_rejected(self):
        for modes in (None, [], 'audio', ['location'], ['audio', 'fetch'], ['audio', 'audio']):
            with self.subTest(modes=modes):
                self.fixture(version='0.3.2', build='11', modes=modes)
                with self.assertRaisesRegex(ValueError, 'background modes'):
                    publish_ipa(self.source, self.bundle, self.folder)

    def test_legacy_release_rejects_background_audio(self):
        self.fixture(modes=['audio'])
        with self.assertRaisesRegex(ValueError, 'background modes'):
            publish_ipa(self.source, self.bundle, self.folder)

    def test_foreground_only_starting_with_redesign(self):
        self.fixture(version='0.5.0', build='24', modes=['audio'])
        with self.assertRaisesRegex(ValueError, 'background modes'):
            publish_ipa(self.source, self.bundle, self.folder)
        self.fixture(version='0.5.0', build='24')
        self.assertEqual(publish_ipa(self.source, self.bundle, self.folder), 'KikuMeet-v0.5.0.ipa')

    def test_next_version_uses_plist(self):
        self.fixture(version='0.4.1', build='13', modes=['audio'])
        self.assertEqual(publish_ipa(self.source, self.bundle, self.folder), 'KikuMeet-v0.4.1.ipa')

    def test_no_output_for_simulator_or_invalid_filename(self):
        for kwargs in [{'version': '../bad'}, {'version': '0.3'}, {'build': ''}, {'platform': 7}]:
            with self.subTest(kwargs=kwargs):
                self.fixture(**kwargs)
                with self.assertRaises(ValueError):
                    publish_ipa(self.source, self.bundle, self.folder)
                self.assertEqual(list(self.folder.glob('*.ipa*')), [])
