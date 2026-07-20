#!/usr/bin/env python3
"""Upload localized MovieMaker v2.8 screenshots to every ASC locale.

For each of the 6 version localizations, replace the iPhone 6.9"
(APP_IPHONE_67) and iPad 12.9" (APP_IPAD_PRO_3GEN_129) screenshot sets
with the locale-matched renders in promo/appstore/<locale>/.
NO submit.
"""
import hashlib, json, sys, time, urllib.request, urllib.error
from pathlib import Path
import jwt

KEY_ID = "V8FBWK55MT"
ISSUER_ID = "196f43aa-4520-4178-a7df-68db3cf7ee76"
P8 = Path.home() / ".appstoreconnect" / "private_keys" / f"AuthKey_{KEY_ID}.p8"
API = "https://api.appstoreconnect.apple.com"
VID = "0b3483c0-0c44-444e-ae33-969a2f11d78e"  # v2.8
BASE = Path("/Users/christian/dev/MovieMaker/promo/appstore")

# (display_type, filename prefix)
DEVICES = [("APP_IPHONE_67", "iphone"), ("APP_IPAD_PRO_3GEN_129", "ipad")]
LOCALES = ["en-US", "de-DE", "es-MX", "fr-FR", "ja", "pt-BR"]


def token():
    now = int(time.time())
    return jwt.encode({"iss": ISSUER_ID, "iat": now, "exp": now + 1100, "aud": "appstoreconnect-v1"},
                      P8.read_text(), algorithm="ES256", headers={"kid": KEY_ID, "typ": "JWT"})


def call(method, path, tok, body=None):
    data = json.dumps(body).encode() if body is not None else None
    headers = {"Authorization": f"Bearer {tok}"}
    if data:
        headers["Content-Type"] = "application/json"
    req = urllib.request.Request(f"{API}{path}", method=method, data=data, headers=headers)
    try:
        with urllib.request.urlopen(req, timeout=60) as r:
            raw = r.read()
            return r.status, (json.loads(raw) if raw else {})
    except urllib.error.HTTPError as e:
        try:
            return e.code, json.loads(e.read())
        except Exception:
            return e.code, {"raw": e.read().decode()[:500]}


def get(path, tok):
    return call("GET", path, tok)[1]


def upload_one(tok, set_id, png, dest_name, pos):
    data = png.read_bytes()
    md5 = hashlib.md5(data).hexdigest()
    code, resp = call("POST", "/v1/appScreenshots", tok,
                      {"data": {"type": "appScreenshots",
                                "attributes": {"fileName": dest_name, "fileSize": len(data)},
                                "relationships": {"appScreenshotSet": {"data": {"type": "appScreenshotSets", "id": set_id}}}}})
    if code not in (200, 201):
        print(f"      x reserve {dest_name}: {code} {json.dumps(resp)[:200]}"); return False
    sid = resp["data"]["id"]
    for op in resp["data"]["attributes"].get("uploadOperations") or []:
        h = {x["name"]: x["value"] for x in op.get("requestHeaders", [])}
        chunk = data[op["offset"]: op["offset"] + op["length"]]
        with urllib.request.urlopen(urllib.request.Request(op["url"], method=op["method"], data=chunk, headers=h), timeout=120):
            pass
    code, resp = call("PATCH", f"/v1/appScreenshots/{sid}", tok,
                      {"data": {"type": "appScreenshots", "id": sid,
                                "attributes": {"uploaded": True, "sourceFileChecksum": md5}}})
    if code in (200, 204):
        print(f"      ok [{pos}] {dest_name}"); return True
    print(f"      x finalize {dest_name}: {code} {json.dumps(resp)[:200]}"); return False


def do_locale(tok, loc, loc_id):
    folder = BASE / loc
    print(f"\n== {loc} ({folder}) ==")
    if not folder.exists():
        sys.exit(f"missing folder {folder}")
    sets = get(f"/v1/appStoreVersionLocalizations/{loc_id}/appScreenshotSets?limit=20", tok)
    by_type = {s["attributes"]["screenshotDisplayType"]: s["id"] for s in sets["data"]}
    for display_type, prefix in DEVICES:
        set_id = by_type.get(display_type)
        if set_id:
            cur = get(f"/v1/appScreenshotSets/{set_id}/appScreenshots?limit=20", tok)
            for sc in cur.get("data", []):
                call("DELETE", f"/v1/appScreenshots/{sc['id']}", tok)
            print(f"   {display_type}: cleared {len(cur.get('data', []))}, set {set_id}")
        else:
            code, resp = call("POST", "/v1/appScreenshotSets", tok,
                              {"data": {"type": "appScreenshotSets",
                                        "attributes": {"screenshotDisplayType": display_type},
                                        "relationships": {"appStoreVersionLocalization": {
                                            "data": {"type": "appStoreVersionLocalizations", "id": loc_id}}}}})
            if code not in (200, 201):
                sys.exit(f"set create failed {code} {json.dumps(resp)[:300]}")
            set_id = resp["data"]["id"]
            print(f"   {display_type}: created {set_id}")
        for i in range(1, 6):
            p = folder / f"{prefix}_{i}.png"
            if not p.exists():
                sys.exit(f"missing {p}")
            dest = f"{prefix}_{loc.replace('-', '_')}_{i:02d}.png"
            if not upload_one(tok, set_id, p, dest, i):
                sys.exit(f"upload failed {p}")


def main():
    tok = token()
    locs = get(f"/v1/appStoreVersions/{VID}/appStoreVersionLocalizations?limit=50", tok)
    by_loc = {l["attributes"]["locale"]: l["id"] for l in locs["data"]}
    for loc in LOCALES:
        if loc not in by_loc:
            print(f"!! locale {loc} not on version, skipping"); continue
        do_locale(tok, loc, by_loc[loc])
    print("\n" + "=" * 56)
    print("✓ Localized screenshots uploaded for all locales (iPhone + iPad). NOT submitted.")


if __name__ == "__main__":
    main()
