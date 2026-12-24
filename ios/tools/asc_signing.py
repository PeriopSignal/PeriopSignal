#!/usr/bin/env python3
"""Which entitlements an uploaded build was signed with, as App Store Connect recorded them. Reads only; prints names, not values.

Env: ASC_KEY_ID, ASC_ISSUER_ID, ASC_KEY_P8. Usage: asc_signing.py BUILD [BUILD ...]
"""
import sys
from asc_distribute import BUNDLE_ID, call, err, fail


def signed(app_id, build):
    """{bundle ID: set of entitlement names} of one build number."""
    st, d = call("GET", "/builds", params={"filter[app]": app_id, "filter[version]": build, "include": "buildBundles", "limit": 1})
    if st != 200 or not d.get("data"):
        fail(f"Cannot read build {build} ({st}: {err(d)})")
    out = {}
    for b in d.get("included", []):
        if b.get("type") == "buildBundles":
            a = b.get("attributes") or {}
            out[a.get("bundleId")] = {k for e in (a.get("entitlements") or {}).values() for k in (e or {})}
    return out


def app():
    st, d = call("GET", "/apps", params={"filter[bundleId]": BUNDLE_ID, "fields[apps]": "bundleId"})
    if st != 200 or not d.get("data"):
        fail(f"No app with bundle id {BUNDLE_ID} ({st}: {err(d)})")
    return d["data"][0]["id"]


if __name__ == "__main__":
    i = app()
    for n in sys.argv[1:]:
        for bundle, names in sorted(signed(i, n).items()):
            print(f"build {n} {bundle}: " + (", ".join(sorted(names)) or "no entitlements recorded"))
