"""Builds the website's extra pages from the repository's own notes, so they stay readable once the code is private.

    python3 tools/site_pages.py _site

Writes cube.html (cube/README.md: setting up the Fox Cube) and extras.html (the Extra tools section of
tools/foxbuddy/README.md), styled like privacy.html, and _redirects (foxbuddy.app/download -> the latest DMG).
Needs the markdown package (pip install markdown).
"""
import re
import sys
from pathlib import Path

import markdown

ROOT = Path(__file__).resolve().parent.parent
DOWNLOADS = "https://downloads.foxbuddy.app"


def style() -> str:
    """privacy.html's look: its fonts and its <style> block."""
    html = (ROOT / "docs/privacy.html").read_text(encoding="utf-8")
    fonts = re.search(r'<link rel="preconnect".*?rel="stylesheet">', html, re.S)
    css = re.search(r"<style>.*?</style>", html, re.S)
    extra = "<style>pre, code { font-size: 14px; } pre { background: var(--raised); border: 1px solid var(--line); border-radius: 8px; padding: 14px 16px; overflow-x: auto; } h3 { font-size: 18px; margin: 28px 0 8px; }</style>"
    return (fonts.group(0) if fonts else "") + "\n" + (css.group(0) if css else "") + "\n" + extra


def section(md: str, heading: str) -> str:
    """One `## heading` section of a markdown file, up to the next `## `."""
    m = re.search(rf"^## {re.escape(heading)}\n(.*?)(?=^## |\Z)", md, re.S | re.M)
    return f"## {heading}\n{m.group(1)}" if m else ""


def page(title: str, lead: str, body_md: str) -> str:
    body = markdown.markdown(body_md, extensions=["fenced_code", "tables"])
    return f"""<!doctype html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>Fox Buddy: {title}</title>
<link rel="icon" href="icon.png">
{style()}
</head>
<body>
<main>
<h1>{title}</h1>
<p class="lead">{lead}</p>
{body}
<footer><a href="/">Fox Buddy</a> · Questions: <a href="mailto:support@foxbuddy.app">support@foxbuddy.app</a></footer>
</main>
</body>
</html>
"""


def main(out: Path) -> None:
    out.mkdir(parents=True, exist_ok=True)
    cube = (ROOT / "cube/README.md").read_text(encoding="utf-8")
    cube = re.sub(r"^# .*\n", "", cube, count=1)
    (out / "cube.html").write_text(page("The Fox Cube", "A little screen for your desk that mirrors the fox.", cube), encoding="utf-8")
    tools = (ROOT / "tools/foxbuddy/README.md").read_text(encoding="utf-8")
    extras = section(tools, "Extra tools")
    (out / "extras.html").write_text(page("Extra tools", "Giving the desktop fox more look-ups and actions of your own.", extras), encoding="utf-8")
    (out / "_redirects").write_text(f"/download {DOWNLOADS}/Fox-Buddy.dmg 302\n", encoding="utf-8")


if __name__ == "__main__":
    main(Path(sys.argv[1] if len(sys.argv) > 1 else "_site"))
