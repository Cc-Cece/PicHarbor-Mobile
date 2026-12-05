"""Cross-platform checks for LiveLink two-step Bonjour plist and device code identity."""
import plistlib
from pathlib import Path
import unittest

ROOT = Path(__file__).resolve().parents[1]


class LiveLinkTwoStepConfigTests(unittest.TestCase):
    def test_background_plist_declares_picharbor_bonjour_service(self):
        plist = plistlib.loads((ROOT / 'Resources/Background.plist').read_bytes())
        services = plist.get('NSBonjourServices', [])
        self.assertIn('_picharbor._tcp', services)
        self.assertTrue(plist.get('NSLocalNetworkUsageDescription'))

    def test_livelink_sources_exist_and_have_no_deletion_api(self):
        for rel in [
            'Sources/Core/LiveLinkConnectionState.swift',
            'Sources/Core/LiveLinkDiscovery.swift',
            'Sources/Core/LiveLinkIdentityFile.swift',
            'Sources/Features/LiveLinkView.swift',
        ]:
            text = (ROOT / rel).read_text(encoding='utf-8')
            self.assertNotIn('deleteAssets', text)
            self.assertNotIn('PHAssetChangeRequest.deleteAssets', text)
