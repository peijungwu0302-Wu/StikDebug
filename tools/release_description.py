"""Read the bilingual summaries used by both GitHub and SideStore."""
import re
import sys
from pathlib import Path


def description(version, notes):
    if not re.fullmatch(r"\d+\.\d+\.\d+", version) or not notes.startswith(f"# RouteLocation v{version}\n"):
        raise ValueError("Missing or mismatched release identity")
    summaries = []
    for heading in ("繁體中文", "English"):
        parts = notes.split(f"\n## {heading}\n")
        if len(parts) != 2:
            raise ValueError(f"Expected one {heading} section")
        summary = " ".join(parts[1].split("\n## ", 1)[0].split())
        if not summary:
            raise ValueError("Empty release summary")
        summaries.append(summary)
    return f"RouteLocation v{version} " + " / ".join(summaries)


if __name__ == "__main__":
    print(description(sys.argv[1], Path(sys.argv[2]).read_text(encoding="utf-8")))
