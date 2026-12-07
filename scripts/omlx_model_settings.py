#!/usr/bin/env python3
"""Merge per-model settings into oMLX's model_settings.json.

Standard library only. This lets the Makefile configure a model before the
server starts, without overwriting settings for other models.
"""
import argparse
import json
import os
from pathlib import Path
import tempfile

SETTINGS_VERSION = 3  # oMLX 0.8.5


def parse_value(raw: str):
    """Parse JSON scalars/objects, falling back to a plain string."""
    try:
        return json.loads(raw)
    except json.JSONDecodeError:
        return raw


def settings_path() -> Path:
    base = os.environ.get("OMLX_BASE_PATH")
    if base:
        return Path(base).expanduser() / "model_settings.json"
    return Path.home() / ".omlx" / "model_settings.json"


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--model-id", required=True, help="oMLX route-safe model ID")
    parser.add_argument(
        "--set",
        action="append",
        default=[],
        dest="settings",
        metavar="KEY=VALUE",
        help="setting to merge; VALUE is parsed as JSON when possible",
    )
    parser.add_argument(
        "--settings-file",
        type=Path,
        help=argparse.SUPPRESS,
    )
    args = parser.parse_args()

    path = args.settings_file or settings_path()
    path.parent.mkdir(parents=True, exist_ok=True)

    if path.exists():
        with path.open(encoding="utf-8") as f:
            data = json.load(f)
        if not isinstance(data, dict):
            raise SystemExit(f"Invalid oMLX settings file: {path}")
        version = data.get("version", 1)
        if version != SETTINGS_VERSION:
            raise SystemExit(
                f"Unsupported oMLX settings version {version} in {path}; "
                "update scripts/omlx_model_settings.py"
            )
    else:
        data = {"version": SETTINGS_VERSION, "models": {}}

    models = data.setdefault("models", {})
    current = models.setdefault(args.model_id, {})
    for item in args.settings:
        key, sep, raw = item.partition("=")
        if not sep or not key:
            raise SystemExit(f"Expected KEY=VALUE, got: {item!r}")
        current[key] = parse_value(raw)

    # Atomic replace: do not leave a half-written settings file if interrupted.
    fd, tmp_name = tempfile.mkstemp(prefix=path.name + ".", dir=path.parent)
    try:
        with os.fdopen(fd, "w", encoding="utf-8") as f:
            json.dump(data, f, indent=2, sort_keys=True)
            f.write("\n")
        os.replace(tmp_name, path)
    except BaseException:
        try:
            os.unlink(tmp_name)
        except FileNotFoundError:
            pass
        raise

    print(f"Configured {args.model_id} in {path}")


if __name__ == "__main__":
    main()