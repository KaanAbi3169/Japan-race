"""Read-only check of the Roblox Open Cloud key. Publishes nothing.

The repository and its logs are public: print neither the key nor any account, universe or place id.
"""
import json
import os
import sys
import urllib.error
import urllib.request

CANDIDATES = [
    "ROBLOX_API_KEY", "ROBLOX_APIKEY", "ROBLOX_KEY", "ROBLOX_API", "ROBLOX_OPEN_CLOUD_KEY",
    "ROBLOX_OPEN_CLOUD_API_KEY", "ROBLOX", "API_KEY", "RBX_API_KEY",
]


def main() -> int:
    found = [n for n in CANDIDATES if os.environ.get(n, "").strip()]
    print("secrets found:", ", ".join(found) or "none of " + ", ".join(CANDIDATES))
    for name in ("ROBLOX_PLACE_ID", "ROBLOX_UNIVERSE_ID"):
        value = os.environ.get(name, "").strip()
        print(f"{name}:", "missing" if not value else "set" if value.isdigit() else "set, but NOT a number")
    if not found:
        return 1
    raw = os.environ[found[0]]
    key = raw.strip()
    if raw != key:
        print("note: the secret has surrounding whitespace")
    request = urllib.request.Request(
        "https://apis.roblox.com/api-keys/v1/introspect",
        data=json.dumps({"apiKey": key}).encode(),
        headers={"Content-Type": "application/json"},
        method="POST",
    )
    try:
        with urllib.request.urlopen(request, timeout=30) as response:
            info = json.load(response)
    except urllib.error.HTTPError as error:
        print(f"Roblox rejected the key: HTTP {error.code}")
        return 1
    except urllib.error.URLError as error:
        print(f"Roblox not reachable: {error.reason}")
        return 1
    enabled, expired = info.get("enabled"), info.get("expired")
    print(f"key accepted by Roblox: enabled={enabled} expired={expired}")
    names = set()
    for scope in info.get("scopes", []):
        target = scope.get("name") or scope.get("scopeType") or "?"
        operations = scope.get("operations") or []
        names.update(f"{target}:{op}" for op in operations)
        print(f"scope {target}: {', '.join(operations)}")
    print("publish permission (universe:publish):", "yes" if "universe:publish" in names else "NO")
    return 0 if enabled and not expired else 1


if __name__ == "__main__":
    sys.exit(main())
