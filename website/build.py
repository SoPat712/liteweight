#!/usr/bin/env python3
"""Builds the website: the files in website/ as they are, plus the support and privacy pages from SUPPORT.md and PRIVACY.md.

    python3 website/build.py <output folder> [repository folder]

It knows the Markdown those two files use (headings, paragraphs, lists, bold, code, links) and stops at anything else, so
a page never goes out half converted. No packages needed."""
import html, pathlib, re, shutil, sys

HERE = pathlib.Path(__file__).resolve().parent
OUT = pathlib.Path(sys.argv[1])
REPO = pathlib.Path(sys.argv[2]) if len(sys.argv) > 2 else HERE.parent
SITE = "https://projects.joshpatra.me/liteweight/"
GITHUB = "https://github.com/SoPat712/liteweight"
PAGES = {
    "SUPPORT.md": ("support", "Help with liteweight: moving to a new iPhone, importing from Hevy, Apple Health, backups, and how to get in touch."),
    "PRIVACY.md": ("privacy", "What liteweight stores, where it stays, and the few things it asks other services for."),
}


def link(target):
    if re.match(r"(https?:|mailto:|#)", target):
        return target
    name, _, anchor = target.partition("#")
    anchor = "#" + anchor if anchor else ""
    if name in PAGES:
        return f"../{PAGES[name][0]}/{anchor}"
    if not (REPO / name).is_file():
        sys.exit(f"link to {target} leads nowhere")
    return f"{GITHUB}/blob/main/{name}{anchor}"


def inline(text):
    text = html.escape(text, quote=False)
    text = re.sub(r"`([^`]+)`", r"<code>\1</code>", text)
    text = re.sub(r"\*\*(.+?)\*\*", r"<strong>\1</strong>", text)
    text = re.sub(r"\[([^\]]+)\]\(([^)\s]+)\)", lambda m: f'<a href="{html.escape(link(m[2]))}">{m[1]}</a>', text)
    if re.search(r"\*\*|`|\]\(", text):
        sys.exit(f"can't convert: {text}")
    return text


def convert(source):
    parts, title = [], None
    for block in re.split(r"\n\s*\n", source.strip()):
        lines = block.split("\n")
        heading = re.fullmatch(r"(#{1,3}) (.+)", block)
        if heading:
            level, words = len(heading[1]), heading[2]
            if level == 1:
                title = words
            anchor = re.sub(r"[^\w\s-]", "", words.lower()).strip().replace(" ", "-")
            parts.append(f'<h{level} id="{anchor}">{inline(words)}</h{level}>')
        elif lines[0].startswith("- "):
            items = []
            for line in lines:
                if line.startswith("- "):
                    items.append(line[2:])
                elif line.startswith("  "):
                    items[-1] += " " + line.strip()
                else:
                    sys.exit(f"can't convert: {line}")
            parts.append("<ul>\n" + "\n".join(f"<li>{inline(item)}</li>" for item in items) + "\n</ul>")
        elif re.match(r"[#>|<]|\d+\. |\* |```|!\[", lines[0]):
            sys.exit(f"can't convert: {lines[0]}")
        else:
            parts.append(f"<p>{inline(' '.join(line.strip() for line in lines))}</p>")
    return title, "\n".join(parts)


TEMPLATE = """<!doctype html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>{title} - liteweight</title>
<meta name="description" content="{description}">
<meta name="color-scheme" content="light dark">
<link rel="canonical" href="{site}{folder}/">
<meta property="og:title" content="{title} - liteweight">
<meta property="og:description" content="{description}">
<meta property="og:url" content="{site}{folder}/">
<link rel="icon" href="data:,">
<link rel="stylesheet" href="../site.css">
</head>
<body>
<a class="skip" href="#main">Skip to content</a>
<header class="top wrap">
  <a class="name" href="../">liteweight</a>
  <nav aria-label="Main">
    <a href="../support/"{support}>Support</a>
    <a href="../privacy/"{privacy}>Privacy</a>
    <a href="{github}">Source</a>
  </nav>
</header>
<main id="main" class="wrap prose">
{body}
</main>
<footer class="wrap">
  <p><a href="../">Home</a> <a href="../support/">Support</a> <a href="../privacy/">Privacy</a> <a href="{github}">Source</a> <a href="mailto:liteweight@joshpatra.me">liteweight@joshpatra.me</a></p>
</footer>
</body>
</html>
"""

if OUT.exists():
    shutil.rmtree(OUT)
shutil.copytree(HERE, OUT, ignore=shutil.ignore_patterns("build.py", ".DS_Store"))
for name, (folder, description) in PAGES.items():
    title, body = convert((REPO / name).read_text(encoding="utf-8"))
    here = ' aria-current="page"'
    page = TEMPLATE.format(title=title, description=html.escape(description), site=SITE, folder=folder, github=GITHUB, body=body,
                           support=here if folder == "support" else "", privacy=here if folder == "privacy" else "")
    (OUT / folder).mkdir()
    (OUT / folder / "index.html").write_text(page, encoding="utf-8")
print("built", OUT)
