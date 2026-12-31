#!/usr/bin/env python3
"""Check out pinned official sources and apply the iOS port without a fork."""

import argparse
import hashlib
import json
from pathlib import Path
import shutil
import subprocess
import sys

ROOT = Path(__file__).resolve().parent.parent


def git(repo, *args, quiet=False):
    return subprocess.run(
        ["git", "-C", str(repo), *args],
        check=not quiet,
        text=True,
        stdout=subprocess.PIPE,
        stderr=subprocess.PIPE if quiet else None,
    )


def clone_pinned(url, commit, destination, tag=None):
    if not (destination / ".git").exists():
        if destination.exists() and any(destination.iterdir()):
            raise ValueError(f"refusing to use nonempty directory: {destination}")
        destination.mkdir(parents=True, exist_ok=True)
        git(destination, "init", "-q")
        git(destination, "remote", "add", "origin", url)
        ref = f"refs/tags/{tag}:refs/tags/{tag}" if tag else commit
        git(destination, "fetch", "--depth", "1", "--no-tags", "origin", ref)
        git(destination, "checkout", "-q", "--detach", commit)
    actual = git(destination, "rev-parse", "HEAD").stdout.strip()
    if actual != commit:
        raise ValueError(f"{destination}: expected {commit}, found {actual}; use a new --work-dir")
    if tag:
        resolved = git(destination, "rev-parse", "--verify", f"refs/tags/{tag}^{{commit}}", quiet=True)
        if resolved.returncode != 0:
            git(destination, "fetch", "--depth", "1", "--no-tags", url, f"refs/tags/{tag}:refs/tags/{tag}")
            resolved = git(destination, "rev-parse", "--verify", f"refs/tags/{tag}^{{commit}}")
        if resolved.stdout.strip() != commit:
            raise ValueError(f"{destination}: official tag {tag} differs from the locked commit")


def series(name):
    directory = ROOT / "patches" / name
    return [
        directory / line.strip()
        for line in (directory / "series").read_text().splitlines()
        if line.strip() and not line.lstrip().startswith("#")
    ]


def overlay_files():
    return sorted(path for path in (ROOT / "overlay").rglob("*") if path.is_file())


def check_changes(repo, patches, overlay=()):
    allowed = {str(path.relative_to(ROOT / "overlay")) for path in overlay}
    for patch in patches:
        for line in git(repo, "apply", "--numstat", str(patch)).stdout.splitlines():
            allowed.add(line.split("\t", 2)[2])
    modified = set(git(repo, "diff", "--name-only", "--ignore-submodules=dirty", "HEAD").stdout.splitlines())
    modified.update(git(repo, "ls-files", "--others", "--exclude-standard").stdout.splitlines())
    unexpected = modified - allowed
    if unexpected:
        raise ValueError(f"{repo}: unrelated local changes: {', '.join(sorted(unexpected))}")


def apply_series(repo, patches):
    for patch in patches:
        if git(repo, "apply", "--reverse", "--check", str(patch), quiet=True).returncode == 0:
            print(f"Already applied: {patch.relative_to(ROOT)}")
            continue
        git(repo, "apply", "--check", str(patch))
        git(repo, "apply", str(patch))
        print(f"Applied: {patch.relative_to(ROOT)}")


def source_url(value):
    path = Path(value).expanduser()
    return str(path.resolve()) if path.exists() else value


def main():
    lock = json.loads((ROOT / "sources.lock.json").read_text())
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--work-dir", type=Path, default=ROOT / ".work" / "koreader")
    parser.add_argument("--upstream", default=lock["koreader"]["url"], help="official source URL or local checkout")
    parser.add_argument("--base", default=lock["base"]["url"], help="official base URL or local checkout")
    parser.add_argument("--source-only", action="store_true", help="verify patches without fetching fonts, translations or base dependencies")
    args = parser.parse_args()
    source = args.work_dir.expanduser().resolve()
    base = source / "base"
    clone_pinned(source_url(args.upstream), lock["koreader"]["commit"], source, lock["koreader"]["version"])
    clone_pinned(source_url(args.base), lock["base"]["commit"], base)
    base_gitlink = git(source, "rev-parse", "HEAD:base").stdout.strip()
    if base_gitlink != lock["base"]["commit"]:
        raise ValueError("base pin differs from the official main repository's gitlink")

    main_patches, base_patches = series("koreader"), series("base")
    files = overlay_files()
    check_changes(source, main_patches, files)
    check_changes(base, base_patches)
    # Validate every existing overlay file before copying any of them.
    for path in files:
        target = source / path.relative_to(ROOT / "overlay")
        if target.exists() and (target.is_symlink() or target.read_bytes() != path.read_bytes()):
            raise ValueError(f"refusing to overwrite a different overlay file: {target}")
    apply_series(source, main_patches)
    apply_series(base, base_patches)
    for path in files:
        target = source / path.relative_to(ROOT / "overlay")
        target.parent.mkdir(parents=True, exist_ok=True)
        shutil.copy2(path, target)
    if not args.source_only:
        git(base, "submodule", "update", "--init", "--recursive", "--depth", "1")
        git(source, "submodule", "update", "--init", "--depth", "1", "l10n", "resources/fonts")
    git(source, "diff", "--check", "HEAD")
    git(base, "diff", "--check", "HEAD")
    manifest = dict(lock)
    manifest["files_sha256"] = {
        str(path.relative_to(ROOT)): hashlib.sha256(path.read_bytes()).hexdigest()
        for path in [*main_patches, *base_patches, *files]
    }
    (source.parent / f"{source.name}-manifest.json").write_text(json.dumps(manifest, indent=2) + "\n")
    print(f"Prepared official KOReader {lock['koreader']['version']} for iOS 12: {source}")


if __name__ == "__main__":
    try:
        main()
    except (ValueError, subprocess.CalledProcessError) as error:
        print(f"prepare failed: {error}", file=sys.stderr)
        sys.exit(1)
