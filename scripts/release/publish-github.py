"""Stage matching four-platform packages in both GitHub repositories."""
import hashlib
import json
import os
from pathlib import Path
import re
import subprocess

import update_feed

MIRROR = "NavoMessenger/Navo"
SUFFIXES = (
    "arm64-v8a-release.apk", "armeabi-v7a-release.apk", "release.aab",
    "ios.ipa", "macos-arm64.dmg", "macos-arm64.dmg.sha256", "windows-setup.exe",
)


def packages(directory, version, stamp):
    prefix = f"navo-{version}+{stamp}-"
    assets = {}
    for suffix in SUFFIXES:
        path = directory / (prefix + suffix)
        if not path.is_file() or path.is_symlink() or not path.stat().st_size:
            raise SystemExit(f"Missing or invalid release package: {path}")
        with path.open("rb") as stream:
            assets[path.name] = "sha256:" + hashlib.file_digest(stream, "sha256").hexdigest()
    dmg = prefix + "macos-arm64.dmg"
    if (directory / (dmg + ".sha256")).read_text().split() != [assets[dmg][7:], dmg]:
        raise SystemExit("DMG checksum mismatch")
    return assets


def gh(repo, *args):
    env = os.environ.copy()
    mirror_token = env.pop("NAVO_RELEASES_TOKEN")
    if repo == MIRROR:
        env["GH_TOKEN"] = mirror_token
    return subprocess.check_output(["gh", *args], text=True, env=env)


def api(repo, endpoint, *args):
    return json.loads(gh(repo, "api", f"repos/{repo}/{endpoint}", *args))


def stage(repo, target, tag, title, notes, directory, assets):
    # A failed upload or a partial publication can resume in the same workflow run.
    releases = api(repo, "releases?per_page=100", "--paginate", "--slurp")
    release = next((r for page in releases for r in page if r["tag_name"] == tag), None)
    if release is None:
        refs = api(repo, f"git/matching-refs/tags/{tag}")
        if any(r["ref"] == f"refs/tags/{tag}" for r in refs):
            raise SystemExit(f"{repo}: tag {tag} already exists")
        release = api(repo, "releases", "-f", f"tag_name={tag}", "-f", f"name={title}",
                      "-f", f"target_commitish={target}", "-f", f"body={notes}", "-F", "draft=true")
    if release["body"] != notes:
        raise SystemExit(f"{repo}: refusing to modify another release for {tag}")

    def uploaded(data):
        return {a["name"]: a["digest"] for a in data["assets"] if a["state"] == "uploaded"}

    existing = uploaded(release)
    if len(existing) != len(release["assets"]) or not existing.items() <= assets.items():
        raise SystemExit(f"{repo}: conflicting or incomplete assets in {tag}")
    if release["draft"] and existing != assets:
        missing = [str(directory / name) for name in assets if name not in existing]
        gh(repo, "release", "upload", tag, "--repo", repo, *missing)
        release = api(repo, f"releases/{release['id']}")
    if uploaded(release) != assets or len(release["assets"]) != len(assets):
        raise SystemExit(f"{repo}: uploaded files differ from the build")
    return release


def main():
    source = os.environ["GITHUB_REPOSITORY"]
    stamp = os.environ["BUILD_NUMBER"]
    version = re.search(r"^version:\s*(\d+\.\d+\.\d+)\+", Path("pubspec.yaml").read_text(), re.M)[1]
    directory = Path("release-assets")
    assets = packages(directory, version, stamp)
    summary_text = update_feed.prepare(directory, assets, version, stamp)
    tag = f"v{version}-build.{stamp}"
    title = f"Navo {version} ({stamp})"
    notes = (f"{summary_text}\n\nAndroid · iOS · macOS · Windows\n\n"
             f"<!-- {source} run {os.environ['GITHUB_RUN_ID']} commit {os.environ['GITHUB_SHA']} -->")
    targets = {source: os.environ["GITHUB_SHA"], MIRROR: "main"}
    if len(targets) != 2:
        raise SystemExit("The source and mirror repositories must be different")
    staged = {repo: stage(repo, target, tag, title, notes, directory, assets)
              for repo, target in targets.items()}
    for repo, release in staged.items():
        if release["draft"]:
            release = api(repo, f"releases/{release['id']}", "-X", "PATCH", "-F", "draft=false",
                          "-f", "make_latest=true")
        print(release["html_url"])
        with open(os.environ["GITHUB_STEP_SUMMARY"], "a") as summary:
            print(f"- [{repo} {tag}]({release['html_url']})", file=summary)


if __name__ == "__main__":
    main()
