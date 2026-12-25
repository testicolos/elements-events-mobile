"""Offline iOS source checks. Run alongside the actual Swift/Xcode tests, never in their place."""
import os
import plistlib
import re
import shutil
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
APP = ROOT / "ElementsCustomer"


def read(name):
    return (APP / name).read_text(encoding="utf-8")


class BoothChecks(unittest.TestCase):
    def test_signing_opt_in(self):
        standard = plistlib.loads((APP / "SignIn.entitlements").read_bytes())
        opted_in = plistlib.loads((APP / "BoothPush.entitlements").read_bytes())
        self.assertNotIn("aps-environment", standard)
        self.assertEqual(opted_in, dict(standard, **{"aps-environment": "production"}))
        self.assertEqual(opted_in["com.apple.developer.applesignin"], ["Default"])
        settings = read("BoothPush.xcconfig")
        self.assertIn("CODE_SIGN_ENTITLEMENTS[sdk=iphoneos*] = ElementsCustomer/BoothPush.entitlements", settings)
        self.assertIn("SWIFT_ACTIVE_COMPILATION_CONDITIONS[sdk=iphoneos*] = $(inherited) ELEMENTS_BOOTH_PUSH", settings)
        self.assertIn("#if ELEMENTS_BOOTH_PUSH && !targetEnvironment(simulator)", read("BoothAlerts.swift"))
        project = (ROOT / "ElementsCustomer.xcodeproj/project.pbxproj").read_text(encoding="utf-8")
        self.assertEqual(set(re.findall(r"PRODUCT_BUNDLE_IDENTIFIER = ([^;]+);", project)), {"com.shiptavio.elements"})
        self.assertNotIn("ELEMENTS_BOOTH_PUSH", project)

    def test_transport(self):
        transport = read("Tickets.swift")
        self.assertIn('"https://elements.com.qa/events/api/booth-approvals/?ios=1"', transport)
        self.assertIn("pushAvailable: count.push_available == true", transport)
        method = transport.split("static func registerBoothAlerts(", 1)[1].split("private struct LogoutResponse", 1)[0]
        for marker in ['LiveLinks.page("api/mobile/v1/booth-notifications")', 'request.httpMethod = "POST"',
                       'request.setValue("1", forHTTPHeaderField: "X-Elements-Booth")',
                       'request.setValue("application/json", forHTTPHeaderField: "Content-Type")',
                       'BoothRegistration.Request(token: token, arabic: arabic, enabled: enabled)',
                       "try await send(request, cookie: cookie)", "http.statusCode == 200",
                       "decode(RegistrationReply.self, from: data).success"]:
            self.assertIn(marker, method)
        for marker in ["completionHandler(nil)", "config.httpCookieStorage = nil",
                       "http.url == input.url", "http.mimeType == mime", "cookie.value == verifiedSession"]:
            self.assertIn(marker, transport)
        body = read("CustomerState.swift").split("struct Request: Encodable {", 1)[1].split("init(", 1)[0]
        self.assertEqual(re.findall(r"let ([a-zA-Z]+): (\w+)", body),
                         [("token", "String"), ("language", "String"), ("enabled", "Bool")])

    def test_permission_and_removal(self):
        push = read("BoothAlerts.swift")
        self.assertEqual(push.count("requestAuthorization("), 1)
        self.assertIn("requestAuthorization(", push.split("func toggle(", 1)[1].split("func sync(", 1)[0])
        self.assertIn("refreshed && session.booths.pushAvailable", push)
        self.assertIn("unregisterForRemoteNotifications()", push)
        self.assertNotIn("UserDefaults.standard.set(token", push)
        self.assertNotIn("UserDefaults.standard.set(cookie", read("Tickets.swift"))
        logout = read("Tickets.swift").split("func signOut(push:", 1)[1].split("// No redirects", 1)[0]
        self.assertIn("cookie.value == verifiedSession", logout)
        self.assertIn("try? await TicketTransport.registerBoothAlerts(cookie, token: token, arabic: arabic, enabled: false)", logout)
        self.assertIn("try await TicketTransport.signOut(cookie)", logout)
        self.assertEqual(read("ElementsCustomerApp.swift").count("session.signOut(push: boothPush, arabic: arabic)"), 2)

    def test_cold_account_reconciliation(self):
        session = read("Tickets.swift")
        self.assertIn("stored == key || stored == BoothRegistration.removal(key)", session)
        self.assertIn("signedIn = true\n                reconcileStoredConsent()", session)
        self.assertIn("reconcileStoredConsent()\n        let guestCount", session)
        self.assertIn("UserDefaults.standard.removeObject(forKey: BoothPush.preference)", session)

    def test_no_payload_urls(self):
        push = read("BoothAlerts.swift")
        delegates = push.split("nonisolated func userNotificationCenter", 1)[1].split("func consumeTap", 1)[0]
        self.assertEqual(re.findall(r'userInfo\["(.*?)"\]', delegates), ["elements", "elements"])
        self.assertEqual(delegates.count("is UNPushNotificationTrigger"), 2)
        self.assertIn("UNNotificationDefaultActionIdentifier", delegates)
        self.assertNotIn("URL(", delegates)
        self.assertIn("return []", delegates)
        active = read("ElementsCustomerApp.swift").split(".task(id: boothContext)", 1)[1].split("await boothPush.sync", 1)[0]
        self.assertIn("if refreshed, boothPush.consumeTap(for: session.boothConsentKey)", active)
        self.assertIn("session.booths.count > 0, web == nil", active)
        self.assertIn('open(LiveLinks.page("booth-requests/"))', active)

    def test_fixture_injection_into_disposable_copy(self):
        # Exercise the same isolated fixture transformation that precedes XCUITest.
        with tempfile.TemporaryDirectory(dir=ROOT / "Tests") as scratch:
            destination = Path(scratch) / "ElementsCustomer"
            destination.mkdir()
            for source in APP.glob("*.swift"):
                shutil.copyfile(source, destination / source.name)
            subprocess.run([sys.executable, "-X", "utf8", str(ROOT / "Tests/SimulatedMember.py")],
                           cwd=scratch, check=True, env=dict(os.environ, ELEMENTS_TEMP_PROJECT=scratch))
            fixture = (destination / "Tickets.swift").read_text(encoding="utf-8")
            self.assertIn('"push_available":true', fixture)
            self.assertIn('"push_available":false', fixture)
            self.assertIn('test.contains("-TestAccepted")', fixture)
            self.assertIn('test.contains("-TestDeclined")', fixture)
            self.assertNotIn("-TestMember", read("Tickets.swift"))


if __name__ == "__main__":
    unittest.main(verbosity=2)
