"""Install immutable extension sources in a fresh staging directory."""
import hashlib
import json
import os
from pathlib import Path
import re
import shutil
import stat
import subprocess
import tarfile
import tempfile
import urllib.parse
import urllib.request
import zipfile


def check_url(url):
    u = urllib.parse.urlsplit(url)
    if u.scheme != "https" or not u.hostname or u.username is not None or u.fragment:
        raise ValueError("use an HTTPS URL without embedded authentication")


class SecureRedirect(urllib.request.HTTPRedirectHandler):
    def redirect_request(self, req, fp, code, msg, headers, newurl):
        check_url(newurl)
        return super().redirect_request(req, fp, code, msg, headers, newurl)


def copy_stream(src, dest, limit):
    total = 0
    with dest.open("xb") as out:
        while block := src.read(65536):
            total += len(block)
            if total > limit:
                raise ValueError("extension exceeds size limit")
            out.write(block)
    return total


def extract(path, dest, limit):
    used = 0
    count = 0
    def unpack(name, directory, source):
        nonlocal used, count
        count += 1
        if count > 20000 or name.startswith("/") or "\\" in name or ".." in name.split("/"):
            raise ValueError("invalid archive path or entry count")
        target = dest / name
        if directory:
            target.mkdir(parents=True, exist_ok=True)
        else:
            target.parent.mkdir(parents=True, exist_ok=True)
            with source() as stream:
                used += copy_stream(stream, target, limit - used)

    if zipfile.is_zipfile(path):
        with zipfile.ZipFile(path) as archive:
            for entry in archive.infolist():
                mode = stat.S_IFMT(entry.external_attr >> 16)
                if mode not in (0, stat.S_IFREG, stat.S_IFDIR):
                    raise ValueError("archive link or device rejected")
                unpack(entry.filename, entry.is_dir(), lambda: archive.open(entry))
    else:
        with tarfile.open(path, 'r|gz') as archive:
            for entry in archive:
                if not (entry.isfile() or entry.isdir()):
                    raise ValueError("archive link or device rejected")
                unpack(entry.name, entry.isdir(), lambda: archive.extractfile(entry))


def checkout(spec, dest, credentials):
    ref = spec["ref"].lower()
    if not re.fullmatch('[a-f0-9]{40}', ref):
        raise ValueError("expected a full SHA-1 Git commit")
    check_url(spec["url"])
    env = dict(os.environ, GIT_TERMINAL_PROMPT="0", GIT_ALLOW_PROTOCOL="https",
               GIT_CONFIG_NOSYSTEM="1", GIT_CONFIG_GLOBAL=os.devnull)
    if spec.get("existingSecret"):
        ask = dest.parent / "askpass"
        ask.write_text('#!/bin/sh\ncase "$1" in *Username*) cat "$CREDS/username";; *) cat "$CREDS/password";; esac\n')
        ask.chmod(0o700)
        env.update(GIT_ASKPASS=str(ask), CREDS=str(credentials))

    def git(*args):
        return subprocess.check_output(["git", "-c", "http.followRedirects=false", *args],
                                       cwd=dest, env=env, timeout=180)
    git("init", "--quiet")
    git("fetch", "--quiet", "--no-tags", "--depth=1", spec["url"], ref)
    if git("rev-parse", "FETCH_HEAD").decode().strip() != ref:
        raise ValueError("unexpected Git object")
    git("checkout", "--quiet", "--detach", ref)
    shutil.rmtree(dest / ".git")
    if any(p.is_symlink() for p in dest.rglob("*")):
        raise ValueError("Git symlinks are unsupported")


def install(spec, work=Path("/work"), inbox=Path("/incoming"), keys=Path("/keys")):
    limit = spec["limit"]
    with tempfile.TemporaryDirectory(dir=work) as tmp:
        stage = Path(tmp)
        for group, marker in (("plugins", "init.rb"), ("themes", "stylesheets/application.css")):
            root = stage / group
            root.mkdir()
            for index, item in enumerate(spec[group]):
                name = item["name"]
                if not re.fullmatch('[A-Za-z0-9][A-Za-z0-9_-]*', name) or (root / name).exists():
                    raise ValueError("duplicate or invalid extension name")
                key = f"{group}-{index}"
                credentials = keys / key
                with tempfile.TemporaryDirectory(dir=stage) as folder:
                    dest = Path(folder) / "content"
                    dest.mkdir()
                    if item["type"] == "git":
                        checkout(item, dest, credentials)
                    else:
                        if item["type"] in ("tarball", "archive"):
                            check_url(item["url"])
                            req = urllib.request.Request(item["url"])
                            if item.get("existingSecret"):
                                token = (credentials / "token").read_text().strip()
                                req.add_unredirected_header("Authorization", "Bearer " + token)
                            path = Path(folder) / "archive"
                            with urllib.request.build_opener(SecureRedirect()).open(req, timeout=60) as response:
                                copy_stream(response, path, limit)
                        elif item["type"] in ("s3", "oci"):
                            path = inbox / key
                        else:
                            raise ValueError("unsupported source")
                        if path.stat().st_size > limit:
                            raise ValueError("archive too large")
                        with path.open("rb") as stream:
                            if hashlib.file_digest(stream, "sha256").hexdigest() != item["sha256"]:
                                raise ValueError("archive SHA256 mismatch")
                        extract(path, dest, limit)
                        items = list(dest.iterdir())
                        if len(items) == 1 and items[0].is_dir():
                            dest = items[0]
                    if not (dest / marker).is_file():
                        raise ValueError(f"{name} must contain {marker}")
                    dest.rename(root / name)
                    print(f"Prepared {group}/{name}", flush=True)
        # An init container can be retried with the same emptyDir.
        for group in ("plugins", "themes"):
            if (work / group).exists():
                shutil.rmtree(work / group)
            (stage / group).rename(work / group)


if __name__ == "__main__":
    install(json.loads(os.environ["EXTENSION_SPEC"]))
