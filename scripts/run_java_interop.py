#!/usr/bin/env python3
"""Run bidirectional interoperability against a pinned Agrona checkout."""

from __future__ import annotations

import argparse
import os
import pathlib
import shutil
import shlex
import subprocess
import sys
import tempfile


AGRONA_REVISION = "d4a47c67258f85b39910c4999da346ead655b736"


def run(command: list[str], *, cwd: pathlib.Path | None = None) -> None:
    subprocess.run(command, cwd=cwd, check=True)


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("--agrona-root", required=True, type=pathlib.Path)
    parser.add_argument("--julia", default="julia")
    arguments = parser.parse_args()

    agrona_root = arguments.agrona_root.resolve()
    revision = subprocess.run(
        ["git", "rev-parse", "HEAD"],
        cwd=agrona_root,
        check=True,
        capture_output=True,
        text=True,
    ).stdout.strip()
    if revision != AGRONA_REVISION:
        raise SystemExit(
            f"Agrona revision {revision} does not match {AGRONA_REVISION}"
        )

    repository = pathlib.Path(__file__).resolve().parents[1]
    java_source = repository / "test" / "interop" / "AgronaInterop.java"
    julia_script = repository / "test" / "interop" / "julia_interop.jl"

    with tempfile.TemporaryDirectory(prefix="agrona-julia-interop-") as temporary:
        temporary_path = pathlib.Path(temporary)
        build_root = temporary_path / "agrona"
        shutil.copytree(
            agrona_root,
            build_root,
            ignore=shutil.ignore_patterns(
                ".git", ".gradle", "bin", ".idea", ".vscode"
            ),
        )
        run(
            [
                str(build_root / "gradlew"),
                ":agrona:jar",
                "--no-daemon",
                "--rerun-tasks",
            ],
            cwd=build_root,
        )
        jars = [
            path
            for path in (build_root / "agrona" / "build" / "libs").glob(
                "agrona-*.jar"
            )
            if not path.name.endswith(("-sources.jar", "-javadoc.jar"))
        ]
        if len(jars) != 1:
            raise RuntimeError(f"expected one Agrona runtime jar, found {jars}")

        classes = temporary_path / "classes"
        classes.mkdir()
        run(
            [
                "javac",
                "--release",
                "17",
                "-d",
                str(classes),
                "-cp",
                str(jars[0]),
                str(java_source),
            ]
        )

        julia_file = temporary_path / "julia.dat"
        java_file = temporary_path / "java.dat"
        julia_command = [
            *shlex.split(arguments.julia),
            "--startup-file=no",
            f"--project={repository}",
            str(julia_script),
        ]
        classpath = os.pathsep.join((str(classes), str(jars[0])))
        java_command = [
            "java",
            "--add-opens",
            "java.base/jdk.internal.misc=ALL-UNNAMED",
            "-cp",
            classpath,
            "AgronaInterop",
        ]
        byte_order = "LITTLE_ENDIAN" if sys.byteorder == "little" else "BIG_ENDIAN"

        run(julia_command + ["generate", str(julia_file)])
        run(java_command + ["validate", str(julia_file), byte_order])
        run(julia_command + ["validate-mutation", str(julia_file)])

        run(java_command + ["generate", str(java_file), byte_order])
        run(julia_command + ["validate-java", str(java_file)])

    print(
        "Bidirectional interoperability passed against Agrona "
        f"{AGRONA_REVISION}."
    )


if __name__ == "__main__":
    main()
