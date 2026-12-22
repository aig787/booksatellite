"""Generate a ZenPM source from paginated GitHub release JSON on stdin."""

import argparse
from html import escape
from itertools import chain
import json
from pathlib import Path
import re
import sys


PACKAGE_ID = "booksatellite"
PACKAGE_NAME = "BookSatellite"
ASSET_NAME = f"{PACKAGE_ID}.koplugin.zip"
RELEASE_TAG = re.compile(r"v([0-9]+)\.([0-9]+)\.([0-9]+)")


def release_versions(pages):
    versions = []
    for release in chain.from_iterable(pages):
        tag = RELEASE_TAG.fullmatch(release["tag_name"])
        if release["draft"] or release["prerelease"] or not tag:
            continue
        asset = next(
            (item for item in release["assets"] if item["name"] == ASSET_NAME
             and item["state"] == "uploaded" and item["size"] > 0),
            None,
        )
        if asset is None:
            continue
        download = {
            "name": ASSET_NAME,
            "url": asset["browser_download_url"],
            "size": asset["size"],
        }
        if asset.get("digest"):
            download["digest"] = asset["digest"]
        version = {
            "tag_name": release["tag_name"],
            "name": release["name"] or release["tag_name"],
            "prerelease": False,
            "published_at": release["published_at"],
            "assets": [download],
        }
        versions.append((tuple(map(int, tag.groups())), version))
    versions.sort(key=lambda item: item[0], reverse=True)
    return [version for _, version in versions]


def write_source(pages, repository, base_url, output):
    base_url = base_url.rstrip("/") + "/"
    versions = release_versions(pages)
    packages = []
    if versions:
        latest = versions[0]
        packages.append({
            "id": PACKAGE_ID,
            "name": PACKAGE_NAME,
            "description": "An unofficial fork of the BookOrbit plugin for KOReader. Download books and sync progress and highlights both ways.",
            "author": repository.split("/")[0],
            "version": latest["tag_name"][1:],
            "published_at": latest["published_at"],
            "platforms": ["koreader"],
            "category": "utility",
            "plugin_module": PACKAGE_ID,
            "source": f"https://github.com/{repository}",
            "source_type": "release",
            "source_asset": ASSET_NAME,
            "size": str(latest["assets"][0]["size"]),
            "versions_url": "versions.json",
        })

    manifest = {
        "schema_version": "1",
        "repo": {"id": PACKAGE_ID, "name": PACKAGE_NAME, "url": base_url},
        "packages": packages,
    }
    output.mkdir(parents=True, exist_ok=True)
    (output / "manifest.json").write_text(json.dumps(manifest, indent=2) + "\n", encoding="utf-8")
    (output / "versions.json").write_text(json.dumps({"releases": versions}, indent=2) + "\n", encoding="utf-8")
    status = "" if versions else "<p>The first stable release will appear here after it is published.</p>\n"
    (output / "index.html").write_text(
        '<!doctype html><html lang="en"><meta charset="utf-8">\n'
        '<meta name="viewport" content="width=device-width, initial-scale=1">\n'
        f"<title>{PACKAGE_NAME} for ZenPM</title><h1>{PACKAGE_NAME} for ZenPM</h1>\n"
        "<p>In ZenPM, open <strong>Sources → Add Source</strong> and enter the following URL.</p>\n"
        f"<p><code>{escape(base_url)}</code></p>\n"
        "<p>ZenPM may require the trailing slash (<code>/</code>). "
        "If you see “Could not detect repo format”, try copying the URL exactly as shown.</p>\n"
        f"{status}</html>\n",
        encoding="utf-8",
    )


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--repository", required=True, help="GitHub owner/repo")
    parser.add_argument("--base-url", required=True, help="ZenPM source URL")
    parser.add_argument("--output-dir", type=Path, required=True)
    args = parser.parse_args()
    write_source(json.load(sys.stdin), args.repository, args.base_url, args.output_dir)


if __name__ == "__main__":
    main()
