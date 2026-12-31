"""Generate the in-app EULA text and public agreement page from AGREEMENT.md."""
from pathlib import Path
import argparse, html, re

ROOT = Path(__file__).resolve().parents[1]
SOURCE = ROOT / "AGREEMENT.md"
RAW = ROOT / "entry/src/main/resources/rawfile/agreement.txt"
PAGE = ROOT / "docs/user-agreement.html"

STYLE = (
    ":root{color-scheme:light}body{max-width:50rem;margin:0 auto;padding:3rem 1.4rem 5rem;"
    "line-height:1.85;font-family:-apple-system,BlinkMacSystemFont,'Segoe UI','Microsoft YaHei',sans-serif;"
    "color:#17353d;background:#f7fbfa}h1{font-size:1.9rem;line-height:1.35;border-top:6px solid #0a806e;"
    "padding-top:1.1rem}h2{font-size:1.25rem;margin-top:2rem;color:#0d444b}p,li{font-size:1rem}"
    "blockquote{margin:1.2rem 0;padding:.6rem 1rem;border-left:4px solid #0a806e;background:#eaf7f4}"
    "pre{white-space:pre-wrap;background:#eef4f3;padding:1rem;border-radius:8px;overflow-wrap:anywhere}"
    "code{font-family:ui-monospace,Consolas,monospace}a{color:#006e62}.meta{color:#56717a;font-size:.95rem}"
    "@media(max-width:600px){body{padding:1.6rem 1rem 3rem}h1{font-size:1.55rem}}"
)


def plain_line(line):
    line = re.sub(r"\[([^\]]+)\]\(mailto:([^)]+)\)", r"\1", line)
    line = re.sub(r"\[([^\]]+)\]\((https?://[^)]+)\)", r"\1（\2）", line)
    return re.sub(r"`([^`]+)`", r"\1", line)


def inline_html(line):
    line = html.escape(line, quote=False)
    line = re.sub(r"\[([^\]]+)\]\(mailto:([^)]+)\)",
                  r'<a href="mailto:\2">\1</a>', line)
    line = re.sub(r"\[([^\]]+)\]\((https?://[^)]+)\)",
                  r'<a href="\2">\1</a>', line)
    return re.sub(r"`([^`]+)`", r"<code>\1</code>", line)


def render_text(lines):
    out, in_code = [], False
    for line in lines:
        if line.strip().startswith("```"):
            in_code = not in_code
            continue
        if in_code:
            out.append(line)
            continue
        if not line.strip():
            out.append("")
            continue
        text = line
        for marker in ("# ", "## ", "### "):
            if text.startswith(marker):
                text = text[len(marker):]
                break
        if text.startswith("> "):
            text = text[2:]
        if text.startswith("- "):
            text = "• " + text[2:]
        out.append(plain_line(text).rstrip())
    while out and not out[-1]:
        out.pop()
    return "\n".join(out) + "\n"


def render_html(lines):
    body, i = [], 0
    while i < len(lines):
        line = lines[i]
        if not line.strip():
            i += 1
        elif line.startswith("### "):
            body.append(f"<h3>{inline_html(line[4:])}</h3>"); i += 1
        elif line.startswith("## "):
            body.append(f"<h2>{inline_html(line[3:])}</h2>"); i += 1
        elif line.startswith("# "):
            body.append(f"<h1>{inline_html(line[2:])}</h1>"); i += 1
        elif line.startswith("> "):
            quote = []
            while i < len(lines) and lines[i].startswith("> "):
                quote.append(lines[i][2:]); i += 1
            text = " ".join(quote)
            if text.startswith("服务提供者："):
                body.append(f'<p class="meta">{inline_html(text)}</p>')
            else:
                body.append(f"<blockquote>{inline_html(text)}</blockquote>")
        elif line.startswith("```"):
            i += 1; code = []
            while i < len(lines) and not lines[i].startswith("```"):
                code.append(lines[i]); i += 1
            i += 1
            body.append("<pre>" + html.escape("\n".join(code), quote=False) + "</pre>")
        elif line.startswith("- "):
            items = []
            while i < len(lines) and lines[i].startswith("- "):
                items.append(f"<li>{inline_html(lines[i][2:])}</li>"); i += 1
            body.append("<ul>" + "".join(items) + "</ul>")
        else:
            para = []
            while i < len(lines) and lines[i].strip() and not lines[i].startswith(("#", "> ", "- ", "```")):
                para.append(lines[i]); i += 1
            body.append("<p>" + inline_html(" ".join(para)) + "</p>")
    title = re.sub(r"^#+ ", "", lines[0])
    return "\n".join([
        "<!doctype html>",
        '<html lang="zh-CN">',
        "<head>",
        '<meta charset="utf-8">',
        '<meta name="viewport" content="width=device-width, initial-scale=1">',
        f"<title>{html.escape(title)}</title>",
        "<style>", STYLE, "</style>",
        "</head>",
        "<body>", *body, "</body>",
        "</html>",
        "",
    ])


if __name__ == "__main__":
    cli = argparse.ArgumentParser()
    cli.add_argument("--check", action="store_true")
    args = cli.parse_args()
    lines = SOURCE.read_text("utf-8").splitlines()
    raw = render_text(lines).encode("utf-8")
    page = render_html(lines).encode("utf-8")
    if args.check:
        if not RAW.exists() or RAW.read_bytes() != raw:
            raise SystemExit("Refresh agreement.txt first")
        if not PAGE.exists() or PAGE.read_bytes() != page:
            raise SystemExit("Refresh user-agreement.html first")
    else:
        RAW.write_bytes(raw)
        PAGE.write_bytes(page)
