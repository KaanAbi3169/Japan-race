#!/usr/bin/env python3
"""Publish a built place file through the Roblox Assets API. Without --publish nothing is sent.

Reads ROBLOX_API_KEY, ROBLOX_PLACE_ID and ROBLOX_UNIVERSE_ID from the environment. The repository and its logs are
public, therefore neither the key nor any account, universe or place id is printed.
Source: https://create.roblox.com/docs/cloud/guides/usage-place-publishing.md (checked 2026-12-24)
"""
import argparse
import hashlib
import json
import os
import re
import sys
import time
import urllib.error
import urllib.request
import uuid
from pathlib import Path

API = "https://apis.roblox.com/assets/v1"
MAX_BYTES = 104_857_600  # place size limit from the publishing guide
FORMATS = {".rbxl": (b"<roblox!", "application/octet-stream"), ".rbxlx": (b"<roblox ", "application/xml")}


class PublishError(Exception):
    pass


def redact(text, limit=500):
    """Server messages may name account or place ids."""
    return re.sub(r"\d{5,}", "[id]", str(text))[:limit]


class NoRedirect(urllib.request.HTTPRedirectHandler):
    """The API key must never follow a redirect to another host."""

    def redirect_request(self, *args, **kwargs):
        return None


def http(request, timeout=120):
    """Return (status, body text). Raises OSError when no answer arrived."""
    try:
        with urllib.request.build_opener(NoRedirect).open(request, timeout=timeout) as response:
            return response.status, response.read().decode("utf-8", "replace")
    except urllib.error.HTTPError as error:
        with error:
            return error.code, error.read().decode("utf-8", "replace")


def read_place(path):
    path = Path(path)
    if path.suffix not in FORMATS:
        raise PublishError(f"{path.name}: expected .rbxl or .rbxlx")
    if not path.is_file():
        raise PublishError(f"{path} does not exist; run tools/check.sh first")
    magic, mime = FORMATS[path.suffix]
    content = path.read_bytes()
    if not content.startswith(magic):
        raise PublishError(f"{path.name} is not a Roblox place file")
    if len(content) > MAX_BYTES:
        raise PublishError(f"{path.name} has {len(content)} bytes, the limit is {MAX_BYTES}")
    return content, mime


def multipart(place_id, content, mime, filename):
    boundary = uuid.uuid4().hex
    meta = json.dumps({"assetId": int(place_id), "assetType": "Place", "published": True})
    head = (f"--{boundary}\r\nContent-Disposition: form-data; name=\"request\"\r\n\r\n{meta}\r\n"
            f"--{boundary}\r\nContent-Disposition: form-data; name=\"fileContent\"; filename=\"{filename}\"\r\n"
            f"Content-Type: {mime}\r\n\r\n").encode()
    return head + content + f"\r\n--{boundary}--\r\n".encode(), f"multipart/form-data; boundary={boundary}"


def parse(body, what):
    try:
        data = json.loads(body)
    except json.JSONDecodeError:
        data = None
    if not isinstance(data, dict):
        raise PublishError(f"{what}: unexpected answer {redact(body, 200)!r}")
    return data


def upload(place_id, api_key, content, mime, filename, send):
    body, content_type = multipart(place_id, content, mime, filename)
    request = urllib.request.Request(f"{API}/assets/{place_id}", data=body, method="PATCH",
                                     headers={"x-api-key": api_key, "Content-Type": content_type})
    try:
        status, text = send(request)
    except OSError as error:
        # No automatic retry: the upload may have been accepted.
        raise PublishError(f"no answer to the upload ({error}). It may still have been accepted: check the version "
                           "history in the Creator Dashboard before trying again") from error
    if status != 200:
        raise PublishError(f"upload rejected with HTTP {status}: {redact(text)}")
    match = re.fullmatch(r"operations/([A-Za-z0-9_-]+)", str(parse(text, "upload").get("path")))
    if not match:
        raise PublishError(f"upload answer has no operation id: {redact(text, 200)!r}")
    return match[1]


def wait(operation, api_key, send, timeout, interval, clock=time.monotonic, sleep=time.sleep):
    request = urllib.request.Request(f"{API}/operations/{operation}", headers={"x-api-key": api_key})
    deadline = clock() + timeout
    while True:
        try:
            status, text = send(request)
        except OSError:
            status, text = 0, "no connection"
        if status == 200:
            data = parse(text, "operation")
            if data.get("done"):
                if data.get("error") or not data.get("response"):
                    raise PublishError(f"Roblox could not publish the place: {redact(json.dumps(data.get('error')))}")
                if data["response"].get("isPublished") is not True:
                    raise PublishError(f"saved as revision {data['response'].get('revisionId')} but NOT published")
                return data["response"]
        elif status not in (0, 429) and status < 500:
            raise PublishError(f"operation {operation}: HTTP {status}: {redact(text)}")
        if clock() + interval > deadline:
            raise PublishError(f"operation {operation} not finished after {timeout} s; check the Creator Dashboard")
        sleep(interval)


def main(argv=None, env=None, send=http, sleep=time.sleep):
    env = os.environ if env is None else env
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("file", nargs="?", default="build/redline.rbxl")
    mode = parser.add_mutually_exclusive_group()
    mode.add_argument("--dry-run", action="store_true", help="validate only (default)")
    mode.add_argument("--publish", action="store_true", help="really publish; players can join this version")
    parser.add_argument("--timeout", type=float, default=300, help="seconds to wait for the operation")
    args = parser.parse_args(argv)
    try:
        content, mime = read_place(args.file)
        ids = {name: env.get(name, "").strip() for name in ("ROBLOX_PLACE_ID", "ROBLOX_UNIVERSE_ID")}
        bad = [name for name, value in ids.items() if not re.fullmatch(r"[1-9][0-9]*", value)]
        key = env.get("ROBLOX_API_KEY", "").strip()
        print(f"file      {args.file} ({len(content)} bytes, sha256 {hashlib.sha256(content).hexdigest()})")
        print("target    " + ", ".join(f"{name} {'missing' if not value else 'invalid' if name in bad else 'set'}" for name, value in ids.items()))
        print("note      Changes to EditableImage, EditableMesh, PartOperation, SurfaceAppearance or BaseWrap instances stored in "
              "the place are not updated by this API; publish those from Studio.")
        if not args.publish:
            print(f"api key   {'set' if key else 'not set'}")
            print("DRY RUN   file is valid, nothing was sent" + (f"; still missing or invalid: {', '.join(bad)}" if bad else ""))
            return 0
        if bad or not key:
            raise PublishError("missing or invalid: " + ", ".join(bad + ([] if key else ["ROBLOX_API_KEY"])))
        operation = upload(ids["ROBLOX_PLACE_ID"], key, content, mime, Path(args.file).name, send)
        print(f"accepted  operation {operation}", flush=True)
        result = wait(operation, key, send, args.timeout, 3, sleep=sleep)
        print(f"PUBLISHED revision {result.get('revisionId')}")
        return 0
    except PublishError as error:
        print(f"ERROR {error}", file=sys.stderr)
        return 1


if __name__ == "__main__":
    sys.exit(main())
