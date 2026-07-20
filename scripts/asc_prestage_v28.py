#!/usr/bin/env python3
"""Pre-stage MovieMaker v2.8 in App Store Connect (NO submit).

  1. Create the 2.8 appStoreVersion (releaseType AFTER_APPROVAL) if missing.
  2. Set en-US "What's New" (fresh 2.8 notes).
  3. Upload iPhone 6.9" (APP_IPHONE_67) + iPad 12.9" (APP_IPAD_PRO_3GEN_129)
     screenshot sets, replacing any carried-over screenshots.

Stops before reviewSubmission — the build is uploaded separately in Xcode.
"""
import hashlib, json, sys, time, urllib.request, urllib.error
from pathlib import Path
import jwt

KEY_ID = "V8FBWK55MT"
ISSUER_ID = "196f43aa-4520-4178-a7df-68db3cf7ee76"
P8 = Path.home() / ".appstoreconnect" / "private_keys" / f"AuthKey_{KEY_ID}.p8"
API = "https://api.appstoreconnect.apple.com"
APP_ID = "6755254508"
NEW_VER = "2.8"

WHATS_NEW = """What's new in 2.8:

• Slow-mo is back — drag the handles to slow just the moment you want.
• Simpler setup — pick one aspect ratio for the whole movie with a tap.
• Photos and videos now fit your chosen shape instead of getting cropped.
• A cleaner photo grid and a faster path from pick to export.
• Extra free coins to help new users make their first movie."""

IPHONE_DIR = Path("/Users/christian/dev/MovieMaker/promo/appstore/iphone-6.9")
IPAD_DIR = Path("/Users/christian/dev/MovieMaker/promo/appstore/ipad-13")
ORDER = ["01-home.png", "02-combine.png", "03-format.png", "04-editor.png", "05-rewards.png"]
SETS = [
    ("APP_IPHONE_67", IPHONE_DIR),
    ("APP_IPAD_PRO_3GEN_129", IPAD_DIR),
]


def token():
    now = int(time.time())
    return jwt.encode({"iss": ISSUER_ID, "iat": now, "exp": now + 900, "aud": "appstoreconnect-v1"},
                      P8.read_text(), algorithm="ES256", headers={"kid": KEY_ID, "typ": "JWT"})


def call(method, path, tok, body=None):
    data = json.dumps(body).encode() if body is not None else None
    headers = {"Authorization": f"Bearer {tok}"}
    if data:
        headers["Content-Type"] = "application/json"
    req = urllib.request.Request(f"{API}{path}", method=method, data=data, headers=headers)
    try:
        with urllib.request.urlopen(req, timeout=40) as r:
            raw = r.read()
            return r.status, (json.loads(raw) if raw else {})
    except urllib.error.HTTPError as e:
        try:
            return e.code, json.loads(e.read())
        except Exception:
            return e.code, {"raw": e.read().decode()[:600]}


def get(path, tok):
    _, resp = call("GET", path, tok)
    return resp


def get_or_create_version(tok):
    versions = get(f"/v1/apps/{APP_ID}/appStoreVersions?limit=20", tok)
    for v in versions.get("data", []):
        if v["attributes"].get("versionString") == NEW_VER:
            print(f"✓ v{NEW_VER} already exists → {v['id']} ({v['attributes']['appStoreState']})")
            return v["id"]
    body = {"data": {
        "type": "appStoreVersions",
        "attributes": {"platform": "IOS", "versionString": NEW_VER, "releaseType": "AFTER_APPROVAL"},
        "relationships": {"app": {"data": {"type": "apps", "id": APP_ID}}},
    }}
    code, resp = call("POST", "/v1/appStoreVersions", tok, body)
    if code not in (200, 201):
        sys.exit(f"✗ version create failed HTTP {code} — {json.dumps(resp)[:500]}")
    vid = resp["data"]["id"]
    print(f"✓ created v{NEW_VER} → {vid}")
    return vid


def set_whats_new(tok, version_id):
    locs = get(f"/v1/appStoreVersions/{version_id}/appStoreVersionLocalizations?limit=50", tok)
    all_locales = [l["attributes"]["locale"] for l in locs["data"]]
    print(f"  localizations on version: {', '.join(all_locales)}")
    en = next((l for l in locs["data"] if l["attributes"]["locale"] == "en-US"), None)
    if not en:
        sys.exit("✗ no en-US localization on version")
    body = {"data": {"type": "appStoreVersionLocalizations", "id": en["id"],
                     "attributes": {"whatsNew": WHATS_NEW}}}
    code, resp = call("PATCH", f"/v1/appStoreVersionLocalizations/{en['id']}", tok, body)
    if code not in (200, 204):
        sys.exit(f"✗ whatsNew patch failed HTTP {code} — {json.dumps(resp)[:400]}")
    print(f"✓ en-US whatsNew set ({len(WHATS_NEW)} chars)")
    return en["id"], all_locales


def upload_one(tok, set_id, png, pos):
    data = png.read_bytes()
    md5 = hashlib.md5(data).hexdigest()
    body = {"data": {"type": "appScreenshots",
                     "attributes": {"fileName": png.name, "fileSize": len(data)},
                     "relationships": {"appScreenshotSet": {"data": {"type": "appScreenshotSets", "id": set_id}}}}}
    code, resp = call("POST", "/v1/appScreenshots", tok, body)
    if code not in (200, 201):
        print(f"    ✗ reserve {png.name}: HTTP {code} — {json.dumps(resp)[:300]}")
        return False
    sid = resp["data"]["id"]
    for op in resp["data"]["attributes"].get("uploadOperations") or []:
        headers = {h["name"]: h["value"] for h in op.get("requestHeaders", [])}
        chunk = data[op["offset"]: op["offset"] + op["length"]]
        req = urllib.request.Request(op["url"], method=op["method"], data=chunk, headers=headers)
        with urllib.request.urlopen(req, timeout=90):
            pass
    code, resp = call("PATCH", f"/v1/appScreenshots/{sid}",
                      tok, {"data": {"type": "appScreenshots", "id": sid,
                                     "attributes": {"uploaded": True, "sourceFileChecksum": md5}}})
    if code in (200, 204):
        print(f"    ✓ [{pos}] {png.name} ({len(data):,} B)")
        return True
    print(f"    ✗ finalize {png.name}: HTTP {code} — {json.dumps(resp)[:300]}")
    return False


def do_set(tok, loc_id, display_type, folder):
    print(f"\n▶ {display_type}  ({folder})")
    sets = get(f"/v1/appStoreVersionLocalizations/{loc_id}/appScreenshotSets?limit=20", tok)
    existing = next((s for s in sets["data"]
                     if s["attributes"].get("screenshotDisplayType") == display_type), None)
    if existing:
        set_id = existing["id"]
        # clear any carried-over screenshots so we replace, not append
        cur = get(f"/v1/appScreenshotSets/{set_id}/appScreenshots?limit=20", tok)
        for sc in cur.get("data", []):
            call("DELETE", f"/v1/appScreenshots/{sc['id']}", tok)
        if cur.get("data"):
            print(f"  cleared {len(cur['data'])} existing screenshot(s)")
        print(f"  reusing set {set_id}")
    else:
        code, resp = call("POST", "/v1/appScreenshotSets", tok,
                          {"data": {"type": "appScreenshotSets",
                                    "attributes": {"screenshotDisplayType": display_type},
                                    "relationships": {"appStoreVersionLocalization": {
                                        "data": {"type": "appStoreVersionLocalizations", "id": loc_id}}}}})
        if code not in (200, 201):
            sys.exit(f"✗ set create failed HTTP {code} — {json.dumps(resp)[:400]}")
        set_id = resp["data"]["id"]
        print(f"  created set {set_id}")
    for i, name in enumerate(ORDER, 1):
        p = folder / name
        if not p.exists():
            sys.exit(f"✗ missing {p}")
        if not upload_one(tok, set_id, p, i):
            sys.exit(f"✗ upload failed at {name}")


def main():
    tok = token()
    vid = get_or_create_version(tok)
    loc_id, locales = set_whats_new(tok, vid)
    for display_type, folder in SETS:
        do_set(tok, loc_id, display_type, folder)
    print("\n" + "=" * 56)
    print(f"✓ v{NEW_VER} pre-staged: en-US whatsNew + iPhone & iPad screenshots.")
    non_en = [l for l in locales if l != "en-US"]
    if non_en:
        print(f"NOTE: {len(non_en)} other locale(s) exist ({', '.join(non_en)}).")
        print("      Their 'What's New' is still empty — fill before submitting.")
    print("NOT submitted. Upload build 2.8(9) in Xcode, then submit.")


if __name__ == "__main__":
    main()
