# SPDX-License-Identifier: MIT
"""Build the modding guide from its Markdown chapters and the API reference."""
import argparse
from html import escape
from pathlib import Path
import re
from urllib.parse import quote, urlsplit

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[1]
SOURCE = "https://github.com/thorelvin/living-fellows"
HEADING = re.compile(r"^(#{1,3}) (.+)$")
INLINE = re.compile(r"\[([^\]\n]+)\]\(([^)\s]+)\)|\x60([^\x60\n]+)\x60|\*\*([^*\n]+)\*\*")
FENCE = chr(96) * 3
LANGUAGES = {"lua": "Lua", "ini": "mod.info", "json": "JSON", "powershell": "PowerShell", "text": "Files"}
LUA = re.compile(r"""(?P<c>--[^\n]*)|(?P<s>"(?:\\.|[^"\\\n])*"|'(?:\\.|[^'\\\n])*')"""
                 r"""|\b(?P<k>and|break|do|else|elseif|end|false|for|function|if|in|local|nil|not|or|repeat|return|then|true|until|while)\b"""
                 r"""|(?P<f>\b(?:lf|API)(?:\.\w+)+)|(?P<n>\b\d+(?:\.\d+)?\b)""")
PARTS = ((1, "Start here"), (4, "Build"), (13, "Finish and share"), (17, "Look it up"))


def slug(title):
    return re.sub(r"[^\w -]", "", title.lower()).replace(" ", "-")


def headings(markdown):
    """Read headings outside code fences and give duplicates distinct anchors."""
    anchors = set()
    in_code = False
    for index, line in enumerate(markdown.splitlines()):
        if line.startswith(FENCE):
            in_code = not in_code
        if in_code or not (match := HEADING.fullmatch(line)):
            continue
        marks, title = match.groups()
        base = slug(title)
        anchor = base
        suffix = 0
        while anchor in anchors:
            suffix += 1
            anchor = f"{base}-{suffix}"
        anchors.add(anchor)
        yield index, len(marks), title, anchor
    if in_code:
        raise ValueError("unclosed code fence")


def highlight(code):
    """Colour Lua without changing its text."""
    pieces = []
    offset = 0
    for match in LUA.finditer(code):
        pieces.append(escape(code[offset:match.start()]))
        pieces.append(f'<span class="{match.lastgroup}">{escape(match[0])}</span>')
        offset = match.end()
    return "".join(pieces) + escape(code[offset:])


def render(markdown, outline, link):
    """Render the block styles used by the guide and generated reference."""
    def inline(value):
        pieces = []
        offset = 0
        for match in INLINE.finditer(value):
            pieces.append(escape(value[offset:match.start()]))
            label, href, code, strong = match.groups()
            if href:
                pieces.append(f'<a href="{escape(link(href), quote=True)}">{inline(label)}</a>')
            elif code:
                pieces.append(f"<code>{escape(code)}</code>")
            else:
                pieces.append(f"<strong>{escape(strong)}</strong>")
            offset = match.end()
        pieces.append(escape(value[offset:]))
        return "".join(pieces)

    lines = iter(enumerate(markdown.splitlines() + [""]))
    heading_rows = {index: (level, title, anchor) for index, level, title, anchor in outline}
    output = []
    paragraph = []
    listing = None
    table = False
    for index, line in lines:
        row = line.startswith("| ") and line.endswith(" |")
        if table and not row:
            output.append("</tbody></table></div>")
            table = False
        list_item = re.fullmatch(r"(-|\d+\.) (.+)", line)
        kind = ("ul" if list_item[1] == "-" else "ol") if list_item else None
        if listing and listing != kind:
            output.append(f"</{listing}>")
            listing = None
        if paragraph and (not line or row or list_item or index in heading_rows or line.startswith(FENCE)):
            output.append(f"<p>{inline(' '.join(paragraph))}</p>")
            paragraph.clear()
        if row:
            cells = line[2:-2].split(" | ")
            tag = "td" if table else "th"
            scope = ' scope="col"' if tag == "th" else ""
            html_row = "<tr>" + "".join(f"<{tag}{scope}>{inline(cell)}</{tag}>" for cell in cells) + "</tr>"
            if table:
                if len(cells) != columns:
                    raise ValueError("table row has the wrong number of cells")
                output.append(html_row)
            else:
                columns = len(cells)
                _, separator = next(lines)
                if separator != "| " + " | ".join(["---"] * columns) + " |":
                    raise ValueError("table must have a header separator")
                output.append(f"<div class=\"scroll\"><table><thead>{html_row}</thead><tbody>")
                table = True
        elif line.startswith(FENCE):
            code_lines = []
            language = line[len(FENCE):]
            for _, code_line in lines:
                if code_line == FENCE:
                    break
                code_lines.append(code_line)
            code = chr(10).join(code_lines)
            label = f"<figcaption>{LANGUAGES[language]}</figcaption>" if language else ""
            code = highlight(code) if language == "lua" else escape(code)
            output.append(f'<figure class="code">{label}<pre tabindex="0"><code>{code}</code></pre></figure>')
        elif index in heading_rows:
            level, title, anchor = heading_rows[index]
            output.append(f'<h{level} id="{anchor}">{inline(title)}</h{level}>')
        elif list_item:
            if not listing:
                listing = kind
                output.append(f"<{listing}>")
            output.append(f"<li>{inline(list_item[2])}</li>")
        elif line:
            paragraph.append(line)
    return "\n".join(output)


def home_page(content):
    """Set the front page: a picture from Example 1, then a card for each topic."""
    title, first, rest = content.split("\n", 2)
    hero = f"""<section class="hero"><div>{title}
{first}
<p class="actions"><a class="button" href="02-first-addon.html">Write your first add-on</a>
<a class="button quiet" href="01-introduction.html#play-example-1">Play Example 1</a></p></div>
<figure><img src="example-1.jpg" width="660" height="500" alt="Kate sits on the bedroom floor beside Bob">
<figcaption>Example 1 in the game</figcaption></figure></section>"""

    def topic(match):
        rows = re.findall(r"<tr><td>(.+?)</td><td>(.+?)</td><td>(.+?)</td></tr>", match[3])
        items = "".join(f'<li><span>{want}</span>{call}<small>{chapter}</small></li>' for want, call, chapter in rows)
        return f'<section class="topic"><h3 id="{match[1]}">{match[2]}</h3><ul>{items}</ul></section>'

    rest, count = re.subn(r'<h3 id="([^"]+)">([^<]+)</h3>\n<div class="scroll"><table>(.+?)</table></div>',
                          topic, rest, flags=re.S)
    if not count:
        raise ValueError("index.md: expected a table for each topic")
    start = rest.index('<section class="topic">')
    end = rest.rindex("</section>") + len("</section>")
    return f'{hero}\n{rest[:start]}<div class="topics">{rest[start:end]}</div>{rest[end:]}'


def page(title, content, chapters, navigation=""):
    return f"""<!doctype html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>{escape(title)} | Living Fellows Modding Guide</title>
<link rel="stylesheet" href="guide.css">
</head>
<body>
<a class="skip" href="#main">Skip to content</a>
<header><nav aria-label="Guide">
<a class="brand" href="index.html">Living Fellows <span>Modding Guide</span></a>
<a href="headings.html">Find a heading</a>
<a href="18-reference.html">API reference</a>
<a href="https://thorelvin.github.io/living-fellows/">Field Guide</a>
</nav></header>
<div class="layout">
<aside class="chapter-sidebar">
<nav aria-label="Chapters">{chapters}</nav>
</aside>
<details class="chapter-menu">
<summary>Chapters</summary>
<nav aria-label="Chapters">{chapters}</nav>
</details>
<main id="main">
{content}
{navigation}
</main>
</div>
<script src="guide.js"></script>
</body>
</html>
"""


def build(output, source_ref):
    chapters = sorted(HERE.glob("[0-9][0-9]-*.md"))
    pages = {}
    included = {}
    for path in chapters:
        markdown = path.read_text(encoding="utf-8").strip()
        if include := re.search(r"\n!include (\.\./api/[\w-]+\.md)$", markdown):
            source = (path.parent / include[1]).read_text(encoding="utf-8")
            included[(path.parent / include[1]).resolve()] = path
            title_line = re.search(r"^# .+\n", source, re.M)
            if not title_line:
                raise ValueError(f"{include[1]}: expected a document title")
            excerpt = source[title_line.end():]
            excerpt = re.sub(r"(?<=\]\()(?![a-z]+:|/|#)", "../api/", excerpt)
            markdown = markdown[:include.start()] + "\n" + excerpt
        outline = list(headings(markdown))
        if not outline or outline[0][0:2] != (0, 1):
            raise ValueError(f"{path.name}: begin the chapter with a title")
        pages[path] = (markdown, outline)

    def title(path):
        return pages[path][1][0][2]

    def html_name(path):
        return path.with_suffix(".html").name

    def chapter_link(path, current=None):
        marker = ' aria-current="page"' if path == current else ""
        return f'<a href="{html_name(path)}"{marker}>{escape(title(path))}</a>'

    def chapter_list(current=None):
        names = dict(PARTS)
        output = []
        for number, path in enumerate(chapters, 1):
            if number in names:
                output.append(("</ol>" if output else "") + f'<h2>{names[number]}</h2><ol start="{number}">')
            output.append(f"<li>{chapter_link(path, current)}</li>")
        return "".join(output) + "</ol>"

    def resolve(path, href):
        parts = urlsplit(href)
        if parts.scheme in ("https", "http") and parts.netloc:
            return href
        if parts.scheme or parts.netloc or parts.query:
            raise ValueError(f"{path.name}: unsupported link {href}")
        target = (path.parent / parts.path).resolve() if parts.path else path
        # A chapter that prints an API page stands in for it, except in its own link to the source.
        if included.get(target, path) != path:
            target = included[target]
        if not target.is_relative_to(ROOT) or not target.exists():
            raise ValueError(f"{path.name}: missing link target {href}")
        if parts.fragment:
            rows = pages[target][1] if target in pages else headings(target.read_text(encoding="utf-8"))
            if not any(anchor == parts.fragment for _, _, _, anchor in rows):
                raise ValueError(f"{path.name}: missing heading {href}")
        fragment = f"#{parts.fragment}" if parts.fragment else ""
        if target in pages:
            return html_name(target) + fragment
        kind = "tree" if target.is_dir() else "blob"
        relative = quote(target.relative_to(ROOT).as_posix())
        return f"{SOURCE}/{kind}/{quote(source_ref)}/{relative}{fragment}"

    rendered = {}
    index_sections = []
    for index, path in enumerate(chapters):
        markdown, outline = pages[path]
        neighbors = []
        if index:
            neighbors.append(f"<span>Previous</span> {chapter_link(chapters[index - 1])}")
        if index + 1 < len(chapters):
            neighbors.append(f"<span>Next</span> {chapter_link(chapters[index + 1])}")
        section_links = [
            (level, f'<li><a href="{html_name(path)}#{anchor}">{escape(heading.strip(chr(96)))}</a></li>')
            for _, level, heading, anchor in outline if level > 1
        ]
        here = "".join(item.replace(f'{html_name(path)}#', '#', 1) for level, item in section_links if level == 2)
        navigation = ""
        if here:
            navigation = f'<nav class="contents" aria-label="On this page"><details open><summary>On this page</summary><ul>{here}</ul></details></nav>'
        rendered_chapter = render(markdown, outline, lambda href: resolve(path, href))
        # A label and its one short answer share a line, as in "Type: string".
        rendered_chapter = re.sub(r"<p><strong>([^<]+)</strong></p>\n<p>", r"<p><strong>\1:</strong> ", rendered_chapter)
        rendered_chapter = re.sub(r"<p><strong>([^<]+)</strong></p>", r'<p class="label">\1</p>', rendered_chapter)
        # A list of nothing but short names reads better side by side.
        rendered_chapter = re.sub(r"<ul>(?=\n(?:<li><code>\w+</code></li>\n)+</ul>)", '<ul class="names">', rendered_chapter)
        first_line, _, rest = rendered_chapter.partition("\n")
        content = "\n".join((first_line, navigation, rest))
        footer = '<nav class="neighbors" aria-label="Adjacent chapters">' + "".join(
            f"<p>{neighbor}</p>" for neighbor in neighbors) + "</nav>"
        rendered[html_name(path)] = page(title(path), content, chapter_list(path), footer)
        index_sections.append(f'<section class="headings"><h2>{chapter_link(path)}</h2><ul>'
                              + "".join(item for _, item in section_links) + "</ul></section>")

    home = HERE / "index.md"
    markdown = home.read_text(encoding="utf-8")
    content = render(markdown, list(headings(markdown)), lambda href: resolve(home, href))
    rendered["index.html"] = page("Contents", home_page(content), chapter_list())
    rendered["headings.html"] = page(
        "Heading index", "<h1>Find a heading</h1><p>Every chapter and API heading. Type below or use your browser's Find command.</p>"
        + "\n".join(index_sections), chapter_list()
    )

    output.mkdir(parents=True, exist_ok=True)
    for name in ("guide.css", "guide.js"):
        rendered[name] = (HERE / name).read_text(encoding="utf-8")
    (output / "example-1.jpg").write_bytes((HERE / "example-1.jpg").read_bytes())
    for filename, contents in rendered.items():
        (output / filename).write_text(contents, encoding="utf-8", newline="\n")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("output", type=Path, help="destination directory for the static site")
    version = (ROOT / "VERSION.txt").read_text(encoding="utf-8").split()[0]
    parser.add_argument("--source-ref", default=f"living_fellows/{version}",
                        help="published Living Fellows branch, tag or commit for source links")
    args = parser.parse_args()
    try:
        build(args.output, args.source_ref)
    except (OSError, ValueError) as error:
        parser.exit(1, f"Guide build failed: {error}\n")


if __name__ == "__main__":
    main()
