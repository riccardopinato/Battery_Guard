"""Battery Guard release versionCode floor policy (Python standard library).

A pass checks numeric monotonicity only. It never establishes signer, package,
distribution history completeness, provenance, or physical update continuity.
"""
from __future__ import annotations

import argparse
import json
import re
from dataclasses import asdict, dataclass

MAX_VERSION_CODE = 2_100_000_000


def validate_code(value: object, label: str) -> int:
    if type(value) is not int or not 1 <= value <= MAX_VERSION_CODE:
        raise ValueError(f"{label} must be an integer in [1, {MAX_VERSION_CODE}]")
    return value


def parse_code(raw: str) -> int:
    if re.fullmatch(r"[1-9][0-9]{0,9}", raw) is None:
        raise argparse.ArgumentTypeError("expected a positive decimal integer")
    try:
        return validate_code(int(raw), "versionCode")
    except ValueError as exc:
        raise argparse.ArgumentTypeError(str(exc)) from exc


@dataclass(frozen=True)
class VersionCodeDecision:
    candidate: int
    floor: int
    minimum_next: int
    scope: str
    installed_code_checked: bool
    play_floor_checked: bool


def check_version_code(
    candidate: int,
    *,
    source_code: int,
    reviewed_history_floor: int,
    scope: str,
    installed_code: int | None = None,
    play_floor: int | None = None,
) -> VersionCodeDecision:
    if scope not in ("internal", "play"):
        raise ValueError("scope must be internal or play")
    candidate = validate_code(candidate, "candidate")
    codes = {
        "source": validate_code(source_code, "source"),
        "reviewed history": validate_code(reviewed_history_floor, "reviewed history"),
    }
    if installed_code is not None:
        codes["installed"] = validate_code(installed_code, "installed")
    if play_floor is not None:
        codes["Play"] = validate_code(play_floor, "Play")
    if scope == "play" and play_floor is None:
        raise ValueError("Play scope requires the verified Play Console maximum")
    floor = max(codes.values())
    if floor == MAX_VERSION_CODE:
        raise ValueError("versionCode space exhausted; no higher valid candidate")
    if candidate <= floor:
        controlling = ", ".join(name for name, value in codes.items() if value == floor)
        raise ValueError(
            f"candidate {candidate} must exceed floor {floor} ({controlling}); "
            f"minimum next is {floor + 1}"
        )
    return VersionCodeDecision(
        candidate,
        floor,
        floor + 1,
        scope,
        installed_code is not None,
        play_floor is not None,
    )


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--scope", required=True, choices=["internal", "play"])
    parser.add_argument("--candidate", required=True, type=parse_code)
    parser.add_argument("--source-code", required=True, type=parse_code)
    parser.add_argument("--reviewed-history-floor", required=True, type=parse_code)
    parser.add_argument("--installed-code", type=parse_code)
    parser.add_argument("--play-floor", type=parse_code)
    args = parser.parse_args(argv)
    try:
        decision = check_version_code(**vars(args))
    except ValueError as exc:
        parser.error(str(exc))
    print(json.dumps(asdict(decision), sort_keys=True))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
