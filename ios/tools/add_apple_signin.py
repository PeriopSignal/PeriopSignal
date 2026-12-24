#!/usr/bin/env python3
"""Add the Sign in with Apple entitlement, only once reference.json's "account" says Apple is set up. Before that the App ID has
no such capability, and a release signed with the entitlement would be refused. Run by ios-release.yml before XcodeGen."""
import json, pathlib, plistlib

root = pathlib.Path(__file__).resolve().parents[2]
account = json.loads((root / "reference.json").read_text(encoding="utf-8")).get("account") or {}
if account.get("appleSignIn") is True:
    p = root / "ios/PeriopSignal/Resources/PeriopSignal.entitlements"
    d = plistlib.loads(p.read_bytes())
    d["com.apple.developer.applesignin"] = ["Default"]
    p.write_bytes(plistlib.dumps(d))
    print("Sign in with Apple entitlement added")
else:
    print("Sign in with Apple is not set up; entitlements unchanged")
