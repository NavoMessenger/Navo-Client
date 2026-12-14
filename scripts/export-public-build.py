#!/usr/bin/env python3
"""Export the tracked client build inputs into a history-free archive."""

import argparse
import os
from pathlib import Path, PurePosixPath
import shutil
import subprocess
import sys
import tempfile

REPO_ROOT = Path(__file__).resolve().parent.parent

CLIENT_DIRECTORIES = frozenset({
    ".github", "android", "assets", "buildscripts", "ci_scripts", "darwin",
    "ios", "lib", "macos", "native", "packages", "scripts", "test",
    "third_party", "tool", "windows",
})
ROOT_FILES = frozenset({
    ".env.example", ".gitignore", ".metadata", "README.md",
    "README.zh-CN.md", "README.ru.md", "README.es.md", "README.pt-BR.md",
    "README.ar.md", "README.fa.md", "README.tr.md", "README.id.md", "README.ja.md",
    "analysis_options.yaml", "pubspec.lock", "pubspec.yaml", "setup.dart",
})
PUBLIC_DOCS = frozenset({
    "docs/BUILD.zh-CN.md", "docs/BUILD.ru.md", "docs/BUILD.es.md",
    "docs/BUILD.pt-BR.md", "docs/BUILD.ar.md", "docs/BUILD.fa.md",
    "docs/BUILD.tr.md", "docs/BUILD.id.md", "docs/BUILD.ja.md",
    "docs/BUILD.md", "docs/PUBLIC_BUILD.md", "docs/TDLIB_DIAGNOSTICS.md",
    "docs/client-report-audit.json", "docs/images/banner.png",
    "docs/tdlib-read-audit.json",
})
PRIVATE_PATHS = frozenset({
    "android/app/google-services.json",
    "android/key.properties",
    "ios/Runner/GoogleService-Info.plist",
    "lib/config/secrets.dart",
    "macos/Runner/Configs/CodeSign.local.xcconfig",
    "macos/Runner/GoogleService-Info.plist",
    "scripts/test-badge-downloads.mjs",
    "test/community_passport_test.dart",
})
LOCAL_DIRECTORIES = frozenset({
    ".dart_tool", ".gradle", ".idea", ".tdlib-build", "__pycache__", "build",
    "coverage", "ephemeral", "node_modules", "Pods", "private_ci",
    "review_code_relay", "xcuserdata",
})
PRIVATE_EXTENSIONS = frozenset({
    ".bak", ".jks", ".keystore", ".log", ".mobileprovision", ".p12", ".p8",
    ".pem", ".pfx", ".provisionprofile",
})


def include_file(name):
    path = PurePosixPath(name)
    if name in ROOT_FILES or name in PUBLIC_DOCS:
        return True
    if path.parts[0] not in CLIENT_DIRECTORIES and not name.startswith("docs/legal/"):
        return False
    if name in PRIVATE_PATHS or name.startswith("test/failures/"):
        return False
    if path.parts[0] == "packages" and "example" in path.parts[2:]:
        return False
    return not (
        LOCAL_DIRECTORIES.intersection(path.parts)
        or path.name.startswith(".env")
        or path.name in {".DS_Store", "sentry.properties"}
        or path.suffix.lower() in PRIVATE_EXTENSIONS
    )


def git(*args, **kwargs):
    return subprocess.run(
        ["git", "--literal-pathspecs", *args], cwd=REPO_ROOT, check=True, **kwargs
    )


def client_files(tree):
    entries = git("ls-tree", "-r", "-z", tree, capture_output=True).stdout
    files = []
    for entry in entries.split(b"\0"):
        if not entry:
            continue
        metadata, name = entry.split(b"\t", 1)
        name = name.decode("utf-8")
        if name == "lib/summary/summary_builtin_secrets.dart":
            raise SystemExit("Export a revision that removes the built-in NVIDIA credential.")
        if include_file(name):
            if metadata.split()[0] not in {b"100644", b"100755"}:
                raise SystemExit(f"Review non-regular entry before export: {name}")
            files.append(name)
    return files


def filtered_tree(tree, files):
    entries = git("ls-tree", "-r", "-z", tree, capture_output=True).stdout
    keep = set(files)
    with tempfile.TemporaryDirectory(prefix="navo-snapshot-index-") as work:
        env = dict(os.environ, GIT_INDEX_FILE=str(Path(work) / "index"))
        git("read-tree", "--empty", env=env)
        selected = b"".join(
            entry + b"\0"
            for entry in entries.split(b"\0")
            if entry and entry.partition(b"\t")[2].decode("utf-8") in keep
        )
        git("update-index", "-z", "--index-info", input=selected, env=env)
        snapshot = git("write-tree", env=env, capture_output=True, text=True).stdout.strip()
    if set(client_files(snapshot)) != keep:
        raise SystemExit("Filtered tree does not match the approved build file list.")
    return snapshot


BUILD_REFS = ("refs/heads/main", "refs/heads/release")


def remote_heads(remote):
    entries = git(
        "ls-remote", "--heads", "--refs", "--", remote, *BUILD_REFS,
        capture_output=True, text=True,
    ).stdout.splitlines()
    return {ref: sha for sha, ref in (line.split() for line in entries)}


def sync_build_branches(remote, source_tree, files, *, push=False):
    heads = remote_heads(remote)
    if set(heads) != set(BUILD_REFS):
        raise SystemExit("The build remote must already have main and release branches.")

    # Fetch exact destinations without importing tags or changing tracking refs.
    git("fetch", "--no-tags", "--refmap=", "--", remote, *BUILD_REFS)
    if remote_heads(remote) != heads:
        raise SystemExit("The remote build branches changed during preparation. Run again.")
    snapshot = filtered_tree(source_tree, files)
    staged = {}
    new_by_parent = {}
    for ref, parent in heads.items():
        parent_tree = git("rev-parse", f"{parent}^{{tree}}", capture_output=True, text=True).stdout.strip()
        branch = ref.rsplit("/", 1)[-1]
        if parent_tree == snapshot:
            print(f"{branch}: up to date")
            continue
        print(f"{branch}: update tracked tree to {len(files)} build files")
        if not push:
            continue
        if parent not in new_by_parent:
            # Parent only the remote commit. Never attach private source history.
            new_by_parent[parent] = git(
                "commit-tree", snapshot, "-p", parent,
                "-m", "Sync client build snapshot", capture_output=True, text=True,
            ).stdout.strip()
        staged[ref] = new_by_parent[parent]
    if staged:
        if remote_heads(remote) != heads:
            raise SystemExit("The remote build branches changed before push. Run again.")
        git("push", "--atomic", "--", remote, *(f"{sha}:{ref}" for ref, sha in staged.items()))
        actual = remote_heads(remote)
        if any(actual.get(ref) != sha for ref, sha in staged.items()):
            raise SystemExit("Could not verify the new remote build snapshots.")
    elif not push:
        print("Preview only. Add --push to update the existing repository.")

def verify_build_push(lines):
    for line in lines:
        _, candidate, target, parent = line.split()
        if target not in BUILD_REFS or not candidate.strip("0") or not parent.strip("0"):
            raise SystemExit("Use the build snapshot sync for updates to this remote.")
        ancestry = git("rev-list", "--parents", "-1", candidate, capture_output=True, text=True).stdout.split()
        if ancestry[1:] != [parent]:
            raise SystemExit("Refusing to upload development history. Use --sync navo-test --push.")
        tree = git("rev-parse", f"{candidate}^{{tree}}", capture_output=True, text=True).stdout.strip()
        if tree != filtered_tree(tree, client_files(tree)):
            raise SystemExit("Refusing to upload files outside the build snapshot. Use --sync navo-test --push.")

def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("output", nargs="?", type=Path, help="Path to a new .tar.gz archive")
    parser.add_argument("--ref", default="HEAD", help="Git commit or tree to export")
    parser.add_argument("--sync", metavar="REMOTE", help="Prepare main and release on an existing build remote")
    parser.add_argument("--push", action="store_true", help="Apply the build branch updates")
    parser.add_argument("--verify-push", action="store_true", help=argparse.SUPPRESS)
    options = parser.parse_args()
    if options.verify_push:
        verify_build_push(sys.stdin)
        return
    if bool(options.output) == bool(options.sync):
        parser.error("choose an archive output or --sync REMOTE")
    if options.push and not options.sync:
        parser.error("--push requires --sync")
    tree = git(
        "rev-parse", "--verify", "--end-of-options", f"{options.ref}^{{tree}}",
        capture_output=True, text=True,
    ).stdout.strip()
    files = client_files(tree)
    if not files:
        raise SystemExit("No client build files found")
    if options.sync:
        sync_build_branches(options.sync, tree, files, push=options.push)
        return
    with tempfile.TemporaryFile() as archive:
        git("archive", "--format=tar.gz", tree, "--", *files, stdout=archive)
        archive.seek(0)
        with options.output.open("xb") as output:
            shutil.copyfileobj(archive, output)
    print(f"Exported {len(files)} client files to {options.output}")


if __name__ == "__main__":
    main()
