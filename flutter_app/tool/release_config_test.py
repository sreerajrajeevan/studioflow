import unittest
from release_config import FIREBASE_FIELDS, SIGNING_FIELDS, build_settings


class ReleaseConfigurationTest(unittest.TestCase):
    def valid(self):
        return {key: "configured" for key in FIREBASE_FIELDS + SIGNING_FIELDS}

    def test_rollout_uses_firebase_even_with_a_legacy_server_variable(self):
        environment = self.valid()
        environment["STUDIOFLOW_API_URL"] = "https://legacy.example.com"
        result = build_settings(environment, require_release=True)
        self.assertEqual(result["STUDIOFLOW_API_URL"], "firestore://default")
        self.assertEqual(result["WHATSAPP_ENABLED"], "false")
        self.assertEqual(result["SALARY_PHONE_PUSH_ENABLED"], "false")
        self.assertNotIn("STUDIOFLOW_KEYSTORE_PASSWORD", result)

    def test_rollout_refuses_each_missing_setting(self):
        for key in FIREBASE_FIELDS + SIGNING_FIELDS:
            with self.subTest(key=key):
                environment = self.valid()
                environment[key] = "  "
                with self.assertRaisesRegex(ValueError, key):
                    build_settings(environment, require_release=True)

    def test_debug_build_can_be_offline_and_keeps_custom_endpoint(self):
        result = build_settings({"STUDIOFLOW_API_URL": "https://test.example.com"})
        self.assertEqual(result["STUDIOFLOW_API_URL"], "https://test.example.com")
        self.assertEqual(result["FIREBASE_PROJECT_ID"], "")
        self.assertNotIn("GOOGLE_WEB_CLIENT_ID", result)


if __name__ == "__main__":
    unittest.main()
