"""Compare the portable C call engine header with dumpbin /exports output."""
import re
import sys
from pathlib import Path


def check_exports(header, listing):
    # Exclude examples in comments and function-like macros.
    header = re.sub(r"/\*.*?\*/|//[^\n]*", "", header, flags=re.S)
    header = re.sub(r"^\s*#.*$", "", header, flags=re.M)
    expected = set(re.findall(r"\b(call_engine_\w+)\s*\(", header))
    if not expected:
        raise ValueError("No call_engine functions found in call_engine.h")
    actual = set(re.findall(r"^\s*\d+\s+[0-9a-fA-F]+\s+[0-9a-fA-F]+\s+(\S+)", listing, re.M))
    if actual != expected:
        raise ValueError(f"Missing exports: {sorted(expected - actual)}. Unexpected exports: {sorted(actual - expected)}.")
    return len(actual)


if __name__ == "__main__":
    try:
        count = check_exports(Path(sys.argv[1]).read_text(encoding="utf-8"), sys.stdin.read())
    except ValueError as error:
        sys.exit(str(error))
    print(f"Verified {count} call engine exports")
