"""Validate the bundled version-1 catalog using only the standard library."""
import json
import re
from pathlib import Path

CATALOG = Path(__file__).resolve().parents[1] / "workouts" / "catalog.json"


def positive(value):
    return type(value) is int and value > 0


def validate(catalog):
    if not isinstance(catalog, dict) or type(catalog.get("schema_version")) is not int or catalog["schema_version"] != 1:
        raise ValueError("expected schema version 1")
    workouts = catalog.get("workouts")
    if not isinstance(workouts, list) or not workouts:
        raise ValueError("workouts must be a nonempty list")
    ids = set()
    for workout in workouts:
        if not isinstance(workout, dict):
            raise ValueError("each workout must be an object")
        name = workout.get("id")
        if not isinstance(name, str) or not re.fullmatch(r"[a-z0-9]+(?:-[a-z0-9]+)*", name) or name in ids:
            raise ValueError(f"invalid or repeated workout ID: {name!r}")
        ids.add(name)
        if workout.get("unit") not in ("watts", "percent_ftp") or not positive(workout.get("revision")):
            raise ValueError(f"{name}: invalid unit or revision")
        steps = workout.get("steps")
        if not isinstance(steps, list) or not steps:
            raise ValueError(f"{name}: expected at least one step")
        for index, step in enumerate(steps, 1):
            if not isinstance(step, dict) or not all(positive(step.get(k)) for k in ("seconds", "target")):
                raise ValueError(f"{name}: invalid duration or target in step {index}")
        if not positive(workout.get("duration_seconds")) or sum(step["seconds"] for step in steps) != workout["duration_seconds"]:
            raise ValueError(f"{name}: steps do not add up to the advertised duration")
    return len(ids)


if __name__ == "__main__":
    try:
        count = validate(json.loads(CATALOG.read_text(encoding="utf-8")))
    except (OSError, ValueError) as error:
        raise SystemExit(str(error))
    print(f"Validated {count} workouts.")
