#!/usr/bin/env python3
"""Writes what goes with a published build: notes.md, and apps.json, the source SideStore reads.

Usage: release.py iRich.ipa <build number>. Prints the version inside the IPA.
"""
import datetime, hashlib, json, os, plistlib, re, subprocess, sys, zipfile

REPOSITORY = "https://github.com/HKL95/iRich"


def git(*arguments):
    return subprocess.run(["git", *arguments], capture_output=True, text=True, check=True).stdout


def changes():
    """One line for each change since the build before, taken from pull request titles and commits."""
    tags = [t for t in git("tag", "--list", "build-*", "--merged", "HEAD").split() if t[6:].isdigit()]
    since = [max(tags, key=lambda t: int(t[6:])) + "..HEAD"] if tags else ["-1"]
    lines = []
    for commit in git("log", "--first-parent", "--format=%s%x1f%b%x1e", *since).split("\x1e"):
        subject, _, body = commit.strip().partition("\x1f")
        if subject.startswith("Merge pull request"):
            subject = next((l for l in body.splitlines() if l.strip()), "")
        elif subject.startswith("Merge "):
            continue
        bullets = [l[2:].strip() for l in body.splitlines() if l.startswith("- ")]
        if bullets and not subject.startswith("Merge "):
            # A commit that joins several changes lists them itself.
            lines += [b for b in bullets if b not in lines]
            continue
        subject = re.sub(r" \(#\d+\)$", "", subject.strip())
        if subject and subject not in lines:
            lines.append(subject)
    if not lines:
        lines = git("log", "--no-merges", "--format=%s", *since).splitlines()
    return "\n".join("- " + l for l in lines) or "- Small changes"


def main(path, build):
    with zipfile.ZipFile(path) as ipa:
        info = plistlib.loads(ipa.read("Payload/iRich.app/Info.plist"))
    if info["CFBundleVersion"] != build:
        raise SystemExit(f"The IPA is build {info['CFBundleVersion']}, not {build}")
    notes = changes()
    with open(path, "rb") as f:
        digest = hashlib.sha256(f.read()).hexdigest()
    icon = "https://raw.githubusercontent.com/HKL95/iRich/main/App/Assets.xcassets/AppIcon.appiconset/icon.png"
    source = {
        "name": "iRich",
        "subtitle": "A private money manager",
        "iconURL": icon,
        "website": REPOSITORY,
        "apps": [{
            "name": "iRich",
            "bundleIdentifier": info["CFBundleIdentifier"],
            "developerName": "HKL95",
            "subtitle": "A private money manager",
            "localizedDescription": "Track spending, budgets, accounts and savings. Records stay on your iPhone.",
            "iconURL": icon,
            "category": "utilities",
            "versions": [{
                "version": info["CFBundleShortVersionString"],
                "buildVersion": build,
                "date": datetime.datetime.now(datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ"),
                "localizedDescription": notes,
                "downloadURL": f"{REPOSITORY}/releases/download/build-{build}/iRich.ipa",
                "size": os.path.getsize(path),
                "sha256": digest,
                "minOSVersion": info["MinimumOSVersion"],
            }],
            "appPermissions": {
                "entitlements": ["com.apple.security.application-groups"],
                "privacy": {k: v for k, v in info.items() if k.endswith("UsageDescription")},
            },
        }],
    }
    with open("apps.json", "w", encoding="utf-8") as f:
        json.dump(source, f, ensure_ascii=False, indent=1)
    with open("notes.md", "w", encoding="utf-8") as f:
        f.write(notes + "\n")
    print(info["CFBundleShortVersionString"])


main(*sys.argv[1:])
