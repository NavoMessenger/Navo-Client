"""Prepare the separate, offline ARM64 runtime. Never extract a tar into the host."""
from pathlib import Path, PurePosixPath
import hashlib
import subprocess
import tarfile
import zipfile

base = Path(__file__).resolve().parent
out = base / "build/runtime"
url = "https://dl-cdn.alpinelinux.org/alpine/v3.23/releases/aarch64/alpine-minirootfs-3.23.5-aarch64.tar.gz"
digest = "d9a77cb31f715c56afa4f0a5aa42c04cfde813b70ad74a64725902b09c29a6cc"
archive = base / "build" / url.split("/")[-1]
archive.parent.mkdir(exist_ok=True, parents=True)
if not archive.exists() or hashlib.sha256(archive.read_bytes()).hexdigest() != digest:
    subprocess.run(["curl", "--fail", "--location", "--proto", "=https", "--retry", "2",
                    "--max-time", "120", "--output", str(archive), url], check=True)
if hashlib.sha256(archive.read_bytes()).hexdigest() != digest:
    raise ValueError("Alpine checksum mismatch")
assets = out / "assets"
assets.mkdir(exist_ok=True, parents=True)
with tarfile.open(archive) as fs, zipfile.ZipFile(assets / "alpine.zip", "w", zipfile.ZIP_DEFLATED) as root:
    for item in fs:
        path = PurePosixPath(item.name)
        if path.is_absolute() or ".." in path.parts:
            raise ValueError("Invalid Linux rootfs entry")
        if not path.parts:
            continue
        if item.issym():
            root.writestr("link/" + str(path), item.linkname)
        elif item.isdir():
            root.writestr("dir/" + str(path), b"")
        elif item.isfile():
            kind = "bin/" if item.mode & 0o111 else "file/"
            root.writestr(kind + str(path), fs.extractfile(item).read())
        else:
            raise ValueError("Unexpected Linux rootfs entry")
libs = out / "jniLibs" / "arm64-v8a"
libs.mkdir(exist_ok=True, parents=True)
with tarfile.open(base / "proot.tar.xz") as fs:
    for line in (base / "checksums.txt").read_text().splitlines():
        if "/arm64-v8a/" not in line:
            continue
        sha, path = line.split()
        file = Path(path).name
        data = fs.extractfile("arm64-v8a/" + file).read()
        if hashlib.sha256(data).hexdigest() != sha:
            raise ValueError(file + " checksum mismatch")
        (libs / file).write_bytes(data)
