"""Offline App Store Connect readback checks. No credentials or uploads."""
import unittest

from mac_testflight_verification import verify_distribution


class DistributionTests(unittest.TestCase):
    expected = {"zh-Hans": "测试", "zh-Hant": "測試", "en-US": "Test"}

    def setUp(self):
        self.notes = self.expected.copy()
        self.linked = True
        self.states = iter(["IN_BETA_TESTING"])

    def request(self, method, resource):
        self.assertEqual(method, "GET")
        if resource == "builds/b/betaBuildLocalizations":
            return {"data": [{"attributes": {"locale": locale, "whatsNew": note}}
                             for locale, note in self.notes.items()]}
        if resource == "betaGroups/g/relationships/builds":
            return {"data": [{"id": "other", "type": "builds"}],
                    "links": {"next": "https://api.appstoreconnect.apple.com/v1/groups?page=2"}}
        if resource == "groups?page=2":
            return {"data": [{"id": "b", "type": "builds"}] if self.linked else []}
        self.assertEqual(resource, "builds/b/buildBetaDetail")
        return {"data": {"attributes": {"internalBuildState": next(self.states)}}}

    def verify(self, attempts=1):
        return verify_distribution(self.request, "b", "g", self.expected, attempts=attempts, delay=0)

    def test_paginated_membership_and_delayed_state(self):
        self.states = iter(["READY_FOR_BETA_TESTING", "IN_BETA_TESTING"])
        self.assertEqual(self.verify(2), (self.expected, "IN_BETA_TESTING"))

    def test_stale_note(self):
        self.notes["zh-Hant"] = "old"
        with self.assertRaisesRegex(RuntimeError, "zh-Hant"):
            self.verify()

    def test_missing_group_membership(self):
        self.linked = False
        with self.assertRaisesRegex(RuntimeError, "linked=False"):
            self.verify()

    def test_not_distributed(self):
        self.states = iter(["READY_FOR_BETA_TESTING"])
        with self.assertRaisesRegex(RuntimeError, "READY_FOR_BETA_TESTING"):
            self.verify()


if __name__ == "__main__":
    unittest.main()
