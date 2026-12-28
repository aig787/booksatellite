"""Build the KOReader release ZIP from a committed Git revision."""

import argparse
from datetime import datetime, timezone
from io import BytesIO
from pathlib import Path, PurePosixPath
import re
import stat
import subprocess
import tarfile
import tempfile
import zipfile


ROOT = Path(__file__).resolve().parents[2]
PLUGIN = "booksatellite.koplugin"
PLUGIN_PATH = f"koreader-plugin/{PLUGIN}"
NOTICES = ("LICENSE", "ADDITIONAL_TERMS.md", "NOTICE", "README.md")
NUMBER = r"(?:0|[1-9][0-9]*)"
VERSION = rf"({NUMBER}\.{NUMBER}\.{NUMBER}(?:-rc\.[1-9][0-9]*)?)"
BUILD_INFO = f"{PLUGIN}/booksatellite/build_info.lua"


def git(*args):
    return subprocess.check_output(("git", *args), cwd=ROOT)


def build(ref, output_dir):
    revision = git("rev-parse", "--verify", "--end-of-options", f"{ref}^{{commit}}").decode().strip()
    commit_time = int(git("show", "-s", "--format=%ct", revision))
    modified = datetime.fromtimestamp(commit_time, timezone.utc)
    archive = git("archive", "--format=tar", revision, PLUGIN_PATH, *NOTICES)
    with tarfile.open(fileobj=BytesIO(archive)) as source:
        for notice in NOTICES:
            if not source.getmember(notice).isfile():
                raise ValueError(f"Release notice must be a regular file: {notice}")
        main = source.extractfile(f"{PLUGIN_PATH}/main.lua").read().decode()
        meta = source.extractfile(f"{PLUGIN_PATH}/_meta.lua").read().decode()
        version = re.search(r'^local PLUGIN_VERSION = "' + VERSION + r'"$', main, re.MULTILINE)
        meta_version = re.search(r'^ +version = "' + VERSION + r'",$', meta, re.MULTILINE)
        if not version or not meta_version or version[1] != meta_version[1]:
            raise ValueError("main.lua and _meta.lua must declare the same X.Y.Z or X.Y.Z-rc.N version")
        tag = re.fullmatch(r"(?:refs/tags/)?v" + VERSION, ref)
        if not tag and (ref.startswith("refs/tags/") or re.match(r"v[0-9]", ref)):
            raise ValueError(f"Invalid release tag: {ref}")
        if tag and tag[1] != version[1]:
            raise ValueError(f"Release tag {ref} does not match plugin version {version[1]}")

        output_dir.mkdir(parents=True, exist_ok=True)
        output = output_dir / f"{PLUGIN}.zip"
        with tempfile.TemporaryDirectory(dir=output_dir) as work:
            candidate = Path(work) / output.name
            with zipfile.ZipFile(candidate, "w") as package:
                for member in source.getmembers():
                    if member.name in NOTICES:
                        target = f"{PLUGIN}/{member.name}"
                    elif member.name == PLUGIN_PATH or member.name.startswith(f"{PLUGIN_PATH}/"):
                        target = member.name.removeprefix("koreader-plugin/")
                    else:
                        continue

                    basename = PurePosixPath(target).name.lower()
                    if basename in (".env", "credentials.lua") or basename.endswith("_provision.lua"):
                        raise ValueError(f"Release tree contains a device configuration file: {member.name}")
                    if target == BUILD_INFO:
                        raise ValueError(f"Release tree contains generated build information: {member.name}")
                    if member.isdir():
                        write_entry(package, f"{target}/", b"", modified, stat.S_IFDIR | 0o755)
                    elif member.isfile():
                        write_entry(package, target, source.extractfile(member).read(), modified, stat.S_IFREG | member.mode)
                    else:
                        raise ValueError(f"Release tree contains an unsupported entry: {member.name}")

                build_info = (
                    f'return {{ revision = "{revision}", '
                    f'modified_date = "{modified.date().isoformat()}" }}\n'
                )
                write_entry(package, BUILD_INFO, build_info.encode(), modified, stat.S_IFREG | 0o644)

            candidate.replace(output)
    return output


def write_entry(package, name, data, modified, mode):
    entry = zipfile.ZipInfo(name, modified.timetuple()[:6])
    entry.create_system = 3
    entry.external_attr = mode << 16
    if stat.S_ISDIR(mode):
        entry.external_attr |= 0x10
    package.writestr(entry, data, compress_type=zipfile.ZIP_DEFLATED)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("ref", nargs="?", default="HEAD", help="Git commit or tag to package")
    parser.add_argument("--output-dir", type=Path, default=ROOT / "dist", help="Directory for the ZIP")
    args = parser.parse_args()
    try:
        print(build(args.ref, args.output_dir))
    except (ValueError, KeyError, OSError, subprocess.CalledProcessError) as error:
        parser.exit(1, f"Could not package BookSatellite: {error}\n")


if __name__ == "__main__":
    main()
