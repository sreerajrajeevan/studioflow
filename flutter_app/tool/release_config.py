"""Build settings for the Firebase rollout; no credentials are printed."""
import argparse
import json
import os
from pathlib import Path

FIREBASE_FIELDS = (
    "FIREBASE_API_KEY", "FIREBASE_APP_ID",
    "FIREBASE_SENDER_ID", "FIREBASE_PROJECT_ID",
)
SIGNING_FIELDS = (
    "STUDIOFLOW_KEYSTORE_BASE64", "STUDIOFLOW_KEYSTORE_PASSWORD",
    "STUDIOFLOW_KEY_ALIAS", "STUDIOFLOW_KEY_PASSWORD",
)


def build_settings(environment, *, require_release=False):
    if require_release:
        missing = [key for key in FIREBASE_FIELDS + SIGNING_FIELDS
                   if not environment.get(key, "").strip()]
        if missing:
            raise ValueError("Missing rollout configuration: " + ", ".join(missing))
    settings = {key: environment.get(key, "").strip() for key in FIREBASE_FIELDS}
    # Existing repository variables can still point at the old Render API.
    # A rollout build always chooses the Firebase implementation explicitly.
    settings["STUDIOFLOW_API_URL"] = (
        "firestore://default" if require_release
        else environment.get("STUDIOFLOW_API_URL", "").strip()
    )
    settings["WHATSAPP_ENABLED"] = "false"
    # Spark rollout: inbox works; the optional background sender is not active.
    settings["SALARY_PHONE_PUSH_ENABLED"] = "false"
    if environment.get("GOOGLE_WEB_CLIENT_ID", "").strip():
        settings["GOOGLE_WEB_CLIENT_ID"] = environment["GOOGLE_WEB_CLIENT_ID"].strip()
    return settings


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--output", required=True)
    parser.add_argument("--require-release", action="store_true")
    args = parser.parse_args()
    try:
        settings = build_settings(os.environ, require_release=args.require_release)
    except ValueError as error:
        parser.exit(1, str(error) + "\n")
    Path(args.output).write_text(json.dumps(settings), encoding="utf-8")
    print("Build settings prepared; WhatsApp disabled.")
    if args.require_release:
        print("Firebase rollout configuration and signing inputs are present.")


if __name__ == "__main__":
    main()
