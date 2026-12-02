#!/usr/bin/env python3
"""
File overview:
Remote server release manifest generator & retention pruner for SentenceCoach.

Executed over SSH on the Ubuntu VPS by both local `scripts/deploy.sh` and
GitHub Actions `.github/workflows/release.yml`. Atomically updates
`/releases/latest`, prunes older version directories beyond `keep_count`,
and writes `/releases/latest.json` with retained release history.
"""

import base64
import datetime
import json
import os
import re
import shutil
import sys


def ver_key(tag: str):
    clean = tag.lstrip("vV")
    nums = [int(p) for p in re.findall(r"\d+", clean)]
    return nums or [0]


def main() -> None:
    if len(sys.argv) < 5:
        print(
            "Usage: update_remote_manifest.py <releases_dir> <active_tag> <notes_b64> <keep_count>",
            file=sys.stderr,
        )
        sys.exit(1)

    releases_dir = sys.argv[1]
    active_tag = sys.argv[2]
    notes = base64.b64decode(sys.argv[3]).decode("utf-8") if sys.argv[3] else ""
    keep_count = max(1, int(sys.argv[4]))

    version_dirs = [
        d
        for d in os.listdir(releases_dir)
        if d.startswith("v")
        and os.path.isdir(os.path.join(releases_dir, d))
        and os.path.isfile(os.path.join(releases_dir, d, "SentenceCoach.dmg"))
    ]
    version_dirs.sort(key=ver_key, reverse=True)

    if active_tag not in version_dirs:
        print(
            f"Error: release directory {active_tag} with SentenceCoach.dmg not found on server.",
            file=sys.stderr,
        )
        sys.exit(1)

    # Prune older releases while never deleting active_tag
    kept = []
    for tag in version_dirs:
        if tag == active_tag or len(kept) < keep_count:
            kept.append(tag)
        else:
            shutil.rmtree(os.path.join(releases_dir, tag), ignore_errors=True)
            print(f"==> Pruned old release: {tag}")

    # Atomically update releases/latest symlink
    tmp_link = os.path.join(releases_dir, ".latest.tmp")
    final_link = os.path.join(releases_dir, "latest")
    if os.path.lexists(tmp_link):
        os.unlink(tmp_link)
    os.symlink(active_tag, tmp_link)
    os.replace(tmp_link, final_link)

    def read_release_meta(tag: str) -> dict:
        folder = os.path.join(releases_dir, tag)
        dmg = os.path.join(folder, "SentenceCoach.dmg")
        sha_file = os.path.join(folder, "SentenceCoach.dmg.sha256")
        meta_file = os.path.join(folder, "meta.json")
        sha = ""
        if os.path.isfile(sha_file):
            with open(sha_file, "r", encoding="utf-8") as fh:
                parts = fh.read().strip().split()
                sha = parts[0] if parts else ""
        stored = {}
        if os.path.isfile(meta_file):
            try:
                with open(meta_file, "r", encoding="utf-8") as fh:
                    stored = json.load(fh)
            except Exception:
                stored = {}
        size_bytes = os.path.getsize(dmg)
        published_at = stored.get("published_at") or datetime.datetime.fromtimestamp(
            os.path.getmtime(dmg), tz=datetime.timezone.utc
        ).strftime("%Y-%m-%dT%H:%M:%SZ")
        item_notes = stored.get("notes", "")
        return {
            "version": tag.lstrip("vV"),
            "tag": tag,
            "published_at": published_at,
            "dmg_url": f"/releases/{tag}/SentenceCoach.dmg",
            "sha256_url": f"/releases/{tag}/SentenceCoach.dmg.sha256",
            "sha256": sha,
            "size_bytes": size_bytes,
            "min_macos": "14.0",
            "notes": item_notes,
        }

    active_meta = read_release_meta(active_tag)
    if notes:
        active_meta["notes"] = notes
        with open(
            os.path.join(releases_dir, active_tag, "meta.json"), "w", encoding="utf-8"
        ) as fh:
            json.dump(
                {"published_at": active_meta["published_at"], "notes": notes},
                fh,
                ensure_ascii=False,
                indent=2,
            )

    history = [read_release_meta(t) for t in kept]
    manifest = dict(active_meta)
    manifest["latest_dmg_url"] = "/releases/latest/SentenceCoach.dmg"
    manifest["history"] = [
        {
            "tag": h["tag"],
            "version": h["version"],
            "published_at": h["published_at"],
            "dmg_url": h["dmg_url"],
            "sha256": h["sha256"],
            "size_bytes": h["size_bytes"],
        }
        for h in history
    ]

    tmp_json = os.path.join(releases_dir, ".latest.json.tmp")
    final_json = os.path.join(releases_dir, "latest.json")
    with open(tmp_json, "w", encoding="utf-8") as fh:
        json.dump(manifest, fh, ensure_ascii=False, indent=2)
    os.replace(tmp_json, final_json)
    print(f"==> Live release is now {active_tag} (retained: {', '.join(kept)})")


if __name__ == "__main__":
    main()
