#!/usr/bin/env python3
"""Resolve current, checksum-verifiable Rime data release assets."""

import argparse
import json
import re
import shlex
import sys
import urllib.error
import urllib.request
from urllib.parse import urlparse

API = "https://api.github.com/repos"
HEADERS = {
    "Accept": "application/vnd.github+json",
    "X-GitHub-Api-Version": "2022-11-28",
    "User-Agent": "Fedora-Atomic-Rime-Asset-Resolver",
}


def fail(message):
    print(f"Rime asset resolution failed: {message}", file=sys.stderr)
    raise SystemExit(1)


def get_json(url):
    request = urllib.request.Request(url, headers=HEADERS)
    try:
        with urllib.request.urlopen(request, timeout=30) as response:
            if response.status != 200:
                fail(f"GitHub API returned HTTP {response.status} for {url}")
            return json.load(response)
    except (urllib.error.URLError, TimeoutError, json.JSONDecodeError) as exc:
        fail(f"cannot read GitHub release metadata: {exc}")


def release_asset(owner, repo, release_selector, asset_name):
    url = f"{API}/{owner}/{repo}/releases/{release_selector}"
    release = get_json(url)
    if release.get("draft") or release.get("prerelease"):
        fail(f"{owner}/{repo} returned a draft or prerelease")
    matches = [
        item for item in release.get("assets", [])
        if item.get("name") == asset_name and item.get("state") == "uploaded"
    ]
    if len(matches) != 1:
        fail(
            f"{owner}/{repo} {release.get('tag_name')!r}: "
            f"expected exactly one uploaded {asset_name!r}, found {len(matches)}"
        )

    asset = matches[0]
    digest = asset.get("digest", "")
    if not re.fullmatch(r"sha256:[0-9a-f]{64}", digest):
        fail(f"{owner}/{repo}/{asset_name} has no valid SHA-256 API digest")

    download_url = asset.get("browser_download_url", "")
    parsed = urlparse(download_url)
    if parsed.scheme != "https" or parsed.netloc != "github.com":
        fail(f"refusing unexpected asset URL: {download_url!r}")
    expected_prefix = f"/{owner}/{repo}/releases/download/"
    if not parsed.path.startswith(expected_prefix):
        fail(f"asset URL does not belong to {owner}/{repo}: {download_url!r}")

    return {
        "tag": release.get("tag_name", ""),
        "url": download_url,
        "sha256": digest.removeprefix("sha256:"),
    }


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--format", choices=("json", "shell"), default="json")
    args = parser.parse_args()

    frost = release_asset(
        "gaboolic", "rime-frost", "latest", "rime-frost-schemas.zip"
    )
    wanxiang = release_asset(
        "amzxyz", "rime-wanxiang-data", "tags/LTS", "wanxiang-lts-zh-hans.gram"
    )

    values = {
        "RIME_FROST_TAG": frost["tag"],
        "RIME_FROST_URL": frost["url"],
        "RIME_FROST_SHA256": frost["sha256"],
        "WANXIANG_TAG": "LTS",
        "WANXIANG_URL": wanxiang["url"],
        "WANXIANG_SHA256": wanxiang["sha256"],
    }

    if not values["RIME_FROST_TAG"]:
        fail("Rime Frost latest release has no tag_name")

    if args.format == "shell":
        for key, value in values.items():
            print(f"{key}={shlex.quote(value)}")
    else:
        print(json.dumps(values, ensure_ascii=False, indent=2))


if __name__ == "__main__":
    main()
