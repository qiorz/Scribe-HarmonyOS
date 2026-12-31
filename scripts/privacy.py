"""Generate the in-app text and optional static policy from the same Chinese source."""
from pathlib import Path
import argparse, html, re

ROOT = Path(__file__).resolve().parents[1]
TARGET = ROOT / "entry/src/main/resources/rawfile/privacy.txt"
WEBSITE = ROOT / "docs/privacy-policy.html"


def render():
    rows = []
    for line in (ROOT / "PRIVACY.md").read_text("utf-8").splitlines():
        line = re.sub(r"^#+ ", "", line).replace("**", "")
        line = re.sub(r"\[([^\]]+)\]\((https:[^)]+)\)", r"\1（\2）", line)
        if line.startswith(("| 选择 |", "| ---")):
            continue
        if line.startswith("|"):
            key, value = line.strip("|").split("|")
            line = f"• {key.strip()}：{value.strip()}"
        rows.append(re.sub(r"^- ", "• ", line))
    return "\n".join(rows) + "\n"


def website(text):
    body = []
    for i, line in enumerate(text.splitlines()):
        if not line:
            continue
        tag = "h1" if i == 0 else "h2" if re.match(r"^\d+\. ", line) else "p"
        body.append(f"<{tag}>{html.escape(line)}</{tag}>")
    return "\n".join([
        '<!doctype html><html lang="zh-CN"><head><meta charset="utf-8">',
        '<meta name="viewport" content="width=device-width,initial-scale=1">',
        f"<title>{html.escape(text.splitlines()[0])}</title><style>",
        "body{max-width:44rem;margin:auto;padding:3vw 6vw 5rem;line-height:1.8;font-family:sans-serif;",
        "color:#183b40;overflow-wrap:anywhere}h1,h2{line-height:1.4;color:#0d444b}",
        "h2{margin-top:1.8em;font-size:1.24em}h1{border-top:6px solid #0a806e;padding-top:1em}",
        "</style></head><body><main>", *body, "</main></body></html>", "",
    ])


if __name__ == "__main__":
    cli = argparse.ArgumentParser()
    cli.add_argument("--check", action="store_true")
    cli.add_argument("--html", type=Path, help="Write a NEW standalone draft for hosting")
    args = cli.parse_args()
    text = render()
    if args.check:
        if TARGET.read_bytes() != text.encode("utf-8"):
            raise SystemExit("Refresh privacy.txt first")
        if not WEBSITE.exists() or WEBSITE.read_bytes() != website(text).encode("utf-8"):
            raise SystemExit("Refresh docs/privacy-policy.html first")
    else:
        TARGET.write_bytes(text.encode("utf-8"))
        WEBSITE.write_bytes(website(text).encode("utf-8"))
    if args.html:
        with args.html.open("x", encoding="utf-8", newline="\n") as page:
            page.write(website(text))
