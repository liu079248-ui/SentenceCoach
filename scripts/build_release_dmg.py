#!/usr/bin/env python3
"""Build a distributable SentenceCoach.dmg with /Applications symlink, SHA-256 checksum,
and optional Developer ID signing + Apple notarization."""

from __future__ import annotations

import argparse
import hashlib
import os
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

FIRST_RUN_README = """写句子（SentenceCoach）安装说明
==================================

1. 将本镜像中的「SentenceCoach.app」拖入右侧的「Applications（应用程序）」文件夹。
2. 首次打开提示处理（仅当下载未公证的开源构建版本时）：
   - 如果 macOS 提示“无法验证开发者”或“已损坏”，请打开终端执行一次：
       xattr -cr /Applications/SentenceCoach.app
     然后即可正常双击打开。
   - 或者使用 Homebrew 一行安装（自动完成免弹窗配置）：
       brew tap liu079248-ui/sentencecoach
       brew install --cask sentencecoach
3. 打开后会自动弹出「新手配置向导」，支持一键下载本地开源模型（支持国内加速镜像）。
"""


def run(cmd: list[str], *, check: bool = True) -> subprocess.CompletedProcess[str]:
    print("+", " ".join(cmd), flush=True)
    return subprocess.run(cmd, check=check, text=True)


def sha256_file(path: Path) -> str:
    digest = hashlib.sha256()
    with path.open("rb") as fh:
        for chunk in iter(lambda: fh.read(1024 * 1024), b""):
            digest.update(chunk)
    return digest.hexdigest()


def build_dmg(
    app_path: Path,
    output_dmg: Path,
    volume_name: str,
    signing_identity: str | None,
    notarize: bool,
) -> Path:
    if not app_path.is_dir():
        raise FileNotFoundError(f"App bundle not found: {app_path}")

    output_dmg = output_dmg.resolve()
    output_dmg.parent.mkdir(parents=True, exist_ok=True)
    if output_dmg.exists():
        output_dmg.unlink()

    with tempfile.TemporaryDirectory(prefix="sentencecoach-dmg-") as tmp:
        stage_dir = Path(tmp) / "stage"
        stage_dir.mkdir(parents=True, exist_ok=True)

        staged_app = stage_dir / app_path.name
        run(["ditto", str(app_path), str(staged_app)])
        os.symlink("/Applications", stage_dir / "Applications")
        (stage_dir / "首次打开说明.txt").write_text(FIRST_RUN_README, encoding="utf-8")

        run(
            [
                "hdiutil",
                "create",
                "-volname",
                volume_name,
                "-srcfolder",
                str(stage_dir),
                "-ov",
                "-format",
                "UDZO",
                "-imagekey",
                "zlib-level=9",
                str(output_dmg),
            ]
        )

    if signing_identity and signing_identity != "-":
        run(["codesign", "--force", "--timestamp", "--sign", signing_identity, str(output_dmg)])
        run(["codesign", "--verify", "--verbose=2", str(output_dmg)])

    if notarize:
        apple_id = os.environ.get("APPLE_NOTARY_APPLE_ID", "")
        team_id = os.environ.get("APPLE_NOTARY_TEAM_ID", "")
        app_password = os.environ.get("APPLE_NOTARY_APP_PASSWORD", "")
        if not (apple_id and team_id and app_password):
            raise RuntimeError("Notarization requested but APPLE_NOTARY_* environment variables are missing")
        run(
            [
                "xcrun",
                "notarytool",
                "submit",
                str(output_dmg),
                "--apple-id",
                apple_id,
                "--team-id",
                team_id,
                "--password",
                app_password,
                "--wait",
            ]
        )
        run(["xcrun", "stapler", "staple", str(output_dmg)])
        run(["xcrun", "stapler", "validate", str(output_dmg)])

    checksum = sha256_file(output_dmg)
    sha_file = output_dmg.with_suffix(output_dmg.suffix + ".sha256")
    sha_file.write_text(f"{checksum}  {output_dmg.name}\n", encoding="utf-8")
    print(f"==> Built DMG: {output_dmg}")
    print(f"==> SHA-256:   {checksum}")
    return output_dmg


def main() -> int:
    parser = argparse.ArgumentParser(description="Package SentenceCoach.app into a release DMG")
    parser.add_argument("--app", type=Path, default=Path("dist/SentenceCoach.app"))
    parser.add_argument("--output", type=Path, default=Path("dist/SentenceCoach.dmg"))
    parser.add_argument("--volume-name", default="SentenceCoach")
    parser.add_argument("--signing-identity", default=os.environ.get("SIGNING_IDENTITY"))
    parser.add_argument("--notarize", action="store_true")
    args = parser.parse_args()

    build_dmg(
        app_path=args.app,
        output_dmg=args.output,
        volume_name=args.volume_name,
        signing_identity=args.signing_identity,
        notarize=args.notarize,
    )
    return 0


if __name__ == "__main__":
    sys.exit(main())
