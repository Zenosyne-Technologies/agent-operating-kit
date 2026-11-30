#!/usr/bin/env python3
"""build_docs.py - the Marvin docs-site generator (AOS-299). Stdlib only, Python 3.10+.

This module owns (AOS-300) the markdown SUBSET renderer: RenderError, split_front_matter, render_markdown,
and (AOS-301) the site build: Page, load_registry, build, check, the generator dispatch table GENERATORS and
the CLI `[--check] [--root DIR] [--render FILE]`.

The subset: ATX headings, paragraphs (hard-wrapped), **bold**, *italic*, `code`, links, fenced code,
unordered (`-`) and ordered (`1.`) lists nested to any depth, GFM pipe tables, blockquotes, horizontal rules.
HTML in a source is escaped, never passed through. Anything the renderer cannot classify FAILS with
`file:line: message` - it never degrades silently. Output is LF, UTF-8, deterministic.

Every rule that raises carries a trailing `# GUARD:<name>` comment; scripts/test-build-docs.sh copies this
module with that line neutralised and asserts the named fixture then fails.
"""
from __future__ import annotations

import html
import json
import posixpath
import re
import sys
from dataclasses import dataclass
from pathlib import Path
from typing import Callable


class RenderError(Exception):
    """A source line the renderer will not guess at. str() is `src:line: msg`."""

    def __init__(self, src: str, line: int, msg: str) -> None:
        super().__init__(f"{src}:{line}: {msg}")
        self.src, self.line, self.msg = src, line, msg


# ---------------------------------------------------------------- front matter

_HDR_KEY = re.compile(r"^[A-Za-z_][\w-]*:(?:\s.*)?$")
_HDR_CONT = re.compile(r"^(?:\s+\S.*|- .*)$")
_HDR_PARSE = re.compile(r"^([A-Za-z_][\w-]*):\s*(.*)$")


def _norm(text: str) -> str:
    if text.startswith("﻿"):
        text = text[1:]
    return text.replace("\r\n", "\n").replace("\r", "\n")


def split_front_matter(text: str) -> tuple[dict[str, str], str]:
    """Split a leading `---` ... `---` YAML header (document-standard) from the body.

    The header must open on the very first line and every line in it must be `key: value`, an indented
    continuation or a `- item`; anything else means the opening `---` was a horizontal rule, not a header.
    No header -> ({}, text) (text returned unchanged). Keys map to their raw string values.
    """
    t = _norm(text)
    if not t.startswith("---\n"):
        return {}, text
    lines = t.split("\n")
    for end in range(1, len(lines)):
        if lines[end].rstrip() == "---":
            break
    else:
        return {}, text
    keys: dict[str, str] = {}
    for ln in lines[1:end]:
        if not ln.strip():
            continue
        m = _HDR_PARSE.match(ln)
        if m and _HDR_KEY.match(ln):
            keys[m.group(1)] = m.group(2).strip()
        elif _HDR_CONT.match(ln):
            continue
        else:
            return {}, text
    return keys, "\n".join(lines[end + 1:])


# ---------------------------------------------------------------- guards

def _unknown(src: str, line: int, msg: str) -> None:
    raise RenderError(src, line, msg)  # GUARD:md-unknown


def _raw_html(src: str, line: int, msg: str) -> None:
    raise RenderError(src, line, msg)  # GUARD:md-raw-html


def _bad_scheme(src: str, line: int, href: str) -> None:
    raise RenderError(src, line, f"link scheme not allowed: {href}")  # GUARD:md-link-scheme


# ---------------------------------------------------------------- inline pass

_INLINE = re.compile(
    r"""
    (?P<code>(?<!`)(?P<tick>`+)(?!`)(?P<c>.+?)(?<!`)(?P=tick)(?!`))
  | (?P<esc>\\(?P<ch>[\\`*_{}\[\]()#+\-.!|<>~]))
  | (?P<link>\[(?P<lt>[^\[\]]+)\]\((?P<href>[^()\s]*(?:\([^()\s]*\)[^()\s]*)*)(?:\s+"(?P<title>[^"]*)")?\))
  | (?P<bold>\*\*(?=\S)(?P<b>.+?)(?<=\S)\*\*)
  | (?P<ital>\*(?=[^\s*])(?P<i>.+?)(?<=[^\s*])\*)
  | (?P<ubold>(?<!\w)__(?=\S)(?P<ub>.+?)(?<=\S)__(?!\w))
  | (?P<uital>(?<!\w)_(?=[^\s_])(?P<ui>.+?)(?<=[^\s_])_(?!\w))
    """,
    re.X | re.S,
)
_CTRL = re.compile(r"[\x00-\x20\x7f]")
_OK_SCHEMES = ("http:", "https:", "mailto:")


def _href_ok(href: str) -> bool:
    """Allowlist for the value that lands in the attribute: a fragment, a scheme-less relative URL, http(s), mailto."""
    if _CTRL.search(href):
        return False
    if href.startswith("#"):
        return True
    if ":" in re.split(r"[/?#]", href, maxsplit=1)[0]:  # a scheme (or something that parses like one)
        return href.lower().startswith(_OK_SCHEMES)
    return True


def _esc(s: str) -> str:
    return html.escape(s, quote=False)


def _inline(text: str, src: str, line: int, link_map: Callable[[str], str]) -> str:
    out: list[str] = []
    pos = 0
    for m in _INLINE.finditer(text):
        out.append(_esc(text[pos:m.start()]))
        pos = m.end()
        if m.group("code") is not None:
            c = m.group("c").replace("\n", " ")
            if len(c) > 2 and c[0] == " " and c[-1] == " " and c.strip():
                c = c[1:-1]
            out.append("<code>" + _esc(c) + "</code>")
        elif m.group("esc") is not None:
            out.append(_esc(m.group("ch")))
        elif m.group("link") is not None:
            href = m.group("href")
            mapped = link_map(href)
            if not _href_ok(mapped):
                _bad_scheme(src, line, mapped)
            attrs = html.escape(mapped, quote=True)
            title = m.group("title")
            tattr = f' title="{html.escape(title, quote=True)}"' if title is not None else ""
            out.append(f'<a href="{attrs}"{tattr}>' + _inline(m.group("lt"), src, line, link_map) + "</a>")
        elif m.group("bold") is not None:
            out.append("<strong>" + _inline(m.group("b"), src, line, link_map) + "</strong>")
        elif m.group("ital") is not None:
            out.append("<em>" + _inline(m.group("i"), src, line, link_map) + "</em>")
        elif m.group("ubold") is not None:
            out.append("<strong>" + _inline(m.group("ub"), src, line, link_map) + "</strong>")
        else:
            out.append("<em>" + _inline(m.group("ui"), src, line, link_map) + "</em>")
    out.append(_esc(text[pos:]))
    return "".join(out)


# ---------------------------------------------------------------- block pass

_FENCE = re.compile(r"^ {0,3}(`{3,}|~{3,})[ \t]*([^`]*?)[ \t]*$")
_HEADING = re.compile(r"^ {0,3}(#{1,6})[ \t]+(.+?)(?:[ \t]+#+)?[ \t]*$")
_HR = re.compile(r"^ {0,3}([-*_])(?:[ \t]*\1){2,}[ \t]*$")
_QUOTE = re.compile(r"^ {0,3}>")
_ITEM = re.compile(r"^([ \t]*)(-|\d{1,9}[.)])([ \t]+)(\S.*)$")
_BAD_BULLET = re.compile(r"^[ \t]*[*+][ \t]+\S")
_TABLE_SEP = re.compile(r"^[ \t]*\|?[ \t]*:?-+:?[ \t]*(?:\|[ \t]*:?-+:?[ \t]*)*\|?[ \t]*$")
_SETEXT = re.compile(r"^ {0,3}(?:=+|-+)[ \t]*$")
_REFDEF = re.compile(r"^ {0,3}\[[^\]]+\]:[ \t]*\S")
_IMAGE = re.compile(r"!\[[^\]]*\]\(")
_BLOCK_TAGS = (
    "address|article|aside|blockquote|body|br|center|dd|details|dialog|div|dl|dt|fieldset|figcaption|figure|"
    "footer|form|h[1-6]|head|header|hr|html|iframe|img|li|link|main|meta|nav|ol|p|pre|script|section|style|"
    "summary|svg|table|tbody|td|tfoot|th|thead|title|tr|ul|video"
)
_HTML_BLOCK = re.compile(rf"^ {{0,3}}<(?:/?(?:{_BLOCK_TAGS})(?=[\s/>]|$)|!|\?)", re.I)

Line = tuple[int, str]


def _indent(s: str) -> int:
    n = 0
    for ch in s:
        if ch == " ":
            n += 1
        elif ch == "\t":
            n += 4
        else:
            break
    return n


def _dedent(s: str, n: int) -> str:
    cols = 0
    i = 0
    while i < len(s) and cols < n:
        if s[i] == " ":
            cols += 1
        elif s[i] == "\t":
            if cols + 4 > n:
                break
            cols += 4
        else:
            break
        i += 1
    return s[i:]


def _slug(text: str) -> str:
    return re.sub(r"[^a-z0-9]+", "-", text.lower()).strip("-") or "section"


class _Ctx:
    def __init__(self, src: str, link_map: Callable[[str], str]) -> None:
        self.src, self.link_map = src, link_map
        self.ids: set[str] = set()

    def heading_id(self, rendered: str) -> str:
        base = _slug(html.unescape(re.sub(r"<[^>]+>", "", rendered)))
        cand, n = base, 1
        while cand in self.ids:
            n += 1
            cand = f"{base}-{n}"
        self.ids.add(cand)
        return cand

    def inline(self, text: str, line: int) -> str:
        return _inline(text, self.src, line, self.link_map)


def _starts_block(s: str) -> bool:
    """True when a non-blank line opens a block that interrupts a paragraph."""
    return bool(
        _FENCE.match(s) or _HEADING.match(s) or _HR.match(s) or _QUOTE.match(s) or _ITEM.match(s)
        or _HTML_BLOCK.match(s)
    )


def _split_row(s: str) -> list[str]:
    s = s.strip()
    if s.startswith("|"):
        s = s[1:]
    if s.endswith("|") and not s.endswith("\\|"):
        s = s[:-1]
    return [c.strip().replace("\\|", "|") for c in re.split(r"(?<!\\)\|", s)]


def _table(lines: list[Line], i: int, ctx: _Ctx) -> tuple[str, int]:
    head_no, head = lines[i]
    sep = _split_row(lines[i + 1][1])
    cells = _split_row(head)
    aligns: list[str] = []
    for c in sep:
        left, right = c.startswith(":"), c.endswith(":")
        aligns.append("center" if left and right else "right" if right else "left" if left else "")
    if len(cells) != len(aligns):
        _unknown(ctx.src, head_no, "table header and alignment row differ in column count")
    n = len(cells)

    def row(tag: str, cs: list[str], no: int) -> str:
        if len(cs) > n:
            _unknown(ctx.src, no, f"table row has {len(cs)} cells but the header has {n}")
        cs = cs + [""] * (n - len(cs))
        tds = []
        for k, c in enumerate(cs):
            cls = f' class="align-{aligns[k]}"' if aligns[k] else ""
            tds.append(f"<{tag}{cls}>{ctx.inline(c, no)}</{tag}>")
        return "<tr>" + "".join(tds) + "</tr>"

    parts = ["<table>", "<thead>", row("th", cells, head_no), "</thead>", "<tbody>"]
    j = i + 2
    while j < len(lines) and lines[j][1].strip() and "|" in lines[j][1]:
        parts.append(row("td", _split_row(lines[j][1]), lines[j][0]))
        j += 1
    parts += ["</tbody>", "</table>"]
    return "\n".join(parts), j


def _list(lines: list[Line], i: int, ctx: _Ctx) -> tuple[str, int]:
    m0 = _ITEM.match(lines[i][1])
    assert m0 is not None
    base = _indent(m0.group(1))
    ordered = m0.group(2)[0].isdigit()
    items: list[tuple[int, list[Line]]] = []  # (content offset, lines) per item
    j = i
    n = len(lines)
    while j < n:
        no, s = lines[j]
        if not s.strip():
            k = j
            while k < n and not lines[k][1].strip():
                k += 1
            if k >= n:
                break
            nxt = lines[k][1]
            mi = _ITEM.match(nxt)
            if _indent(nxt) > base or (mi and _indent(mi.group(1)) == base and mi.group(2)[0].isdigit() == ordered):
                if items:
                    items[-1][1].extend((x, "") for x, _ in lines[j:k])
                j = k
                continue
            break
        mi = _ITEM.match(s)
        if mi and _indent(mi.group(1)) == base:
            if mi.group(2)[0].isdigit() != ordered:
                break
            width = base + len(mi.group(2)) + len(mi.group(3).replace("\t", "    "))
            items.append((width, [(no, mi.group(4))]))
            j += 1
            continue
        if mi and _indent(mi.group(1)) < base:
            break
        if not items:
            break
        prev_blank = not lines[j - 1][1].strip()
        if _indent(s) <= base and (prev_blank or _starts_block(s)):
            break
        items[-1][1].append((no, s))
        j += 1
    out = []
    for width, item in items:
        body: list[Line] = [item[0]] + [(no, _dedent(s, width)) for no, s in item[1:]]
        out.append(_item_html(body, ctx))
    tag = "ol" if ordered else "ul"
    start = ""
    if ordered:
        num = int(re.match(r"\d+", m0.group(2)).group(0))  # type: ignore[union-attr]
        start = f' start="{num}"' if num != 1 else ""
    return f"<{tag}{start}>\n" + "\n".join(out) + f"\n</{tag}>", j


def _item_html(body: list[Line], ctx: _Ctx) -> str:
    blocks = _blocks(body, ctx)
    paras = sum(1 for k, _ in blocks if k == "p")
    parts = [(h if paras == 1 else f"<p>{h}</p>") if k == "p" else h for k, h in blocks]
    return "<li>" + "\n".join(parts) + "</li>"


def _blocks(lines: list[Line], ctx: _Ctx) -> list[tuple[str, str]]:
    """Classify and render a block region. Returns (kind, html); kind 'p' html is the bare inline text."""
    out: list[tuple[str, str]] = []
    i, n = 0, len(lines)
    while i < n:
        no, s = lines[i]
        if not s.strip():
            i += 1
            continue
        m = _FENCE.match(s)
        if m:
            fence, info = m.group(1), m.group(2)
            body: list[str] = []
            i += 1
            closed = False
            while i < n:
                t = lines[i][1]
                if re.match(rf"^ {{0,3}}{re.escape(fence[0])}{{{len(fence)},}}[ \t]*$", t):
                    closed = True
                    i += 1
                    break
                body.append(t)
                i += 1
            if not closed:
                _unknown(ctx.src, no, "fenced code block is never closed")
            lang = re.sub(r"[^A-Za-z0-9_+-]", "", info.split()[0]) if info.split() else ""
            cls = f' class="lang-{lang}"' if lang else ""
            out.append(("pre", f"<pre><code{cls}>" + _esc("\n".join(body) + ("\n" if body else "")) + "</code></pre>"))
            continue
        m = _HEADING.match(s)
        if m:
            level = len(m.group(1))
            rendered = ctx.inline(m.group(2), no)
            out.append(("h", f'<h{level} id="{ctx.heading_id(rendered)}">{rendered}</h{level}>'))
            i += 1
            continue
        if _HR.match(s):
            out.append(("hr", "<hr>"))
            i += 1
            continue
        if _QUOTE.match(s):
            inner: list[Line] = []
            while i < n and lines[i][1].strip() and _QUOTE.match(lines[i][1]):
                inner.append((lines[i][0], re.sub(r"^ {0,3}> ?", "", lines[i][1])))
                i += 1
            sub = _blocks(inner, ctx)
            out.append(("quote", "<blockquote>\n" + "\n".join(h if k != "p" else f"<p>{h}</p>" for k, h in sub) + "\n</blockquote>"))
            continue
        if "|" in s and i + 1 < n and _TABLE_SEP.match(lines[i + 1][1]) and "-" in lines[i + 1][1]:
            h, i = _table(lines, i, ctx)
            out.append(("table", h))
            continue
        if s.lstrip().startswith("|"):
            _unknown(ctx.src, no, "table row without an alignment row beneath the header")
        if _ITEM.match(s):
            h, i = _list(lines, i, ctx)
            out.append(("list", h))
            continue
        if _HTML_BLOCK.match(s):
            _raw_html(ctx.src, no, "block-level HTML is not supported (write markdown, or add the construct to the subset)")
        if _BAD_BULLET.match(s):
            _unknown(ctx.src, no, "'*' and '+' bullets are not supported; use '-'")
        if _indent(s) >= 4:
            _unknown(ctx.src, no, "indented code blocks are not supported; use a fence")
        if _REFDEF.match(s):
            _unknown(ctx.src, no, "reference-style link definitions are not supported")
        # paragraph
        para: list[Line] = []
        while i < n and lines[i][1].strip():
            t = lines[i][1]
            if para and _SETEXT.match(t):
                _unknown(ctx.src, lines[i][0], "setext headings are not supported; use '#'")
            if para and _starts_block(t):
                break
            if _IMAGE.search(t):
                _unknown(ctx.src, lines[i][0], "images are not supported")
            para.append(lines[i])
            i += 1
        if not para:  # the line itself is a block start already rejected above; never loop
            para.append(lines[i])
            i += 1
        text = "\n".join(t.strip() for _, t in para)
        out.append(("p", ctx.inline(text, para[0][0])))
    return out


_YAML_LEAK = re.compile(r"(?m)^(?:<p>)?doc: ")
_PRE = re.compile(r"<pre>.*?</pre>", re.S)


def render_markdown(text: str, src: str, link_map: Callable[[str], str]) -> str:
    """Render the markdown subset to an HTML fragment (LF, trailing newline). Raises RenderError."""
    t = _norm(text)
    _, body = split_front_matter(t)
    offset = t.count("\n") - body.count("\n")
    lines = [(offset + k + 1, ln) for k, ln in enumerate(body.split("\n"))]
    ctx = _Ctx(src, link_map)
    parts = [h if k != "p" else f"<p>{h}</p>" for k, h in _blocks(lines, ctx)]
    out = "\n".join(parts) + ("\n" if parts else "")
    if _YAML_LEAK.search(_PRE.sub("", out)):
        raise RenderError(src, 1, "a YAML header leaked into the page (is it the first thing in the file?)")  # GUARD:md-header-leak
    return out


# ---------------------------------------------------------------- site build (AOS-301)

class BuildError(Exception):
    """Any rule violation in the site build; the message names the file."""


class OrphanOutput(Exception):
    """build() wrote the site but docs/ holds files it does not own; each line is `ORPHAN docs/<rel>`. Exit 1."""


def _junk(name: str) -> bool:
    return name in OS_JUNK or name.startswith("._")


SECTIONS = ("home", "start", "concepts", "reference", "mods", "releases")
PROTECTED = ("images", "release-notes", "decisions", "superpowers")  # docs/ dirs the build never writes or removes
PROTECTED_FILES = (".nojekyll",)
OS_JUNK = (".DS_Store", "Thumbs.db", "desktop.ini")  # OS metadata: never content, never an orphan, never published
GENERATOR_META = '<meta name="generator" content="marvin build-docs">'  # site/_shell.html: marks a page the build owns
TEXT_EXT = (".html", ".css", ".js", ".json", ".svg", ".txt", ".md", ".xml")
_TOKENS = re.compile(r"\{\{(TITLE|ROOT|SIDEBAR|BODY)\}\}")
_FEATURE = re.compile(r"^[a-z0-9][a-z0-9-]*$")


@dataclass(frozen=True)
class Page:
    path: str
    title: str
    section: str
    order: int
    source: str
    feature: str | None = None


# Generator dispatch: "generated:<name>" registry entries expand to the pages GENERATORS[name](root) returns,
# {relpath: (title, body_html)}; the generator's own insertion order is the page order inside its section (the
# first entry sorts first, so a generator that returns its index first gets the section's nav link). AOS-303
# registers `releases`; later tasks register `settings`, `skills`, `reference` here.
GENERATORS: dict[str, Callable[[Path], dict[str, tuple[str, str]]]] = {}


def _claim(seen: set[str], path: str) -> None:
    """The one choke point every output path (registry, generated, asset) passes through."""
    segs = path.split("/")
    if not path or "\\" in path or path.startswith("/") or ":" in segs[0] or any(x in ("", ".", "..") for x in segs):
        raise BuildError(f"malformed output path (empty, '.'/'..' segment, backslash, leading '/' or ':'): {path!r}")  # GUARD:path-shape
    if _protected(path):
        raise BuildError(f"output path is under a protected docs/ path (never written by the build): {path}")  # GUARD:registry-protected
    if path in seen:
        raise BuildError(f"duplicate output path: {path}")  # GUARD:registry-dup
    seen.add(path)


def _read_text(p: Path) -> str:
    try:
        return _norm(p.read_bytes().decode("utf-8"))
    except (OSError, UnicodeDecodeError) as exc:
        raise BuildError(f"{p}: {exc}") from exc


def load_registry(root: Path) -> list[Page]:
    """Read site/pages.json: [{path,title,section,order,source,feature?}], validated, in registry order."""
    reg = root / "site" / "pages.json"
    try:
        data = json.loads(_read_text(reg))
    except (BuildError, ValueError) as exc:
        raise BuildError(f"site/pages.json: {exc}") from exc  # GUARD:registry-json
    if not isinstance(data, list):
        raise BuildError("site/pages.json: top level must be a list")  # GUARD:registry-list
    pages: list[Page] = []
    seen: set[str] = set()
    for k, e in enumerate(data):
        where = f"site/pages.json[{k}]"
        if not isinstance(e, dict):
            raise BuildError(f"{where}: entry must be an object")  # GUARD:registry-entry
        for key in ("path", "title", "section", "order", "source"):
            if key not in e:
                raise BuildError(f"{where}: missing '{key}'")  # GUARD:registry-key
        if not all(isinstance(e[x], str) and e[x] for x in ("path", "title", "source")) or not isinstance(e["order"], int):
            raise BuildError(f"{where}: path/title/source must be non-empty strings and order an integer")  # GUARD:registry-types
        if e["section"] not in SECTIONS:
            raise BuildError(f"{where}: unknown section '{e['section']}' (one of {', '.join(SECTIONS)})")  # GUARD:registry-section
        if e["path"].startswith("/") or ".." in e["path"].split("/"):
            raise BuildError(f"{where}: path must be relative and stay inside docs/: {e['path']}")  # GUARD:registry-path
        feat = e.get("feature")
        if feat is not None and not isinstance(feat, str):
            raise BuildError(f"{where}: feature must be a string")  # GUARD:registry-feature-type
        if feat is not None and not _FEATURE.match(feat):
            raise BuildError(f"{where}: feature must be a folder name under docs/images/ (lowercase letters, digits, '-'): {feat!r}")  # GUARD:feature-name
        _claim(seen, e["path"])
        pages.append(Page(e["path"], e["title"], e["section"], e["order"], e["source"], feat))
    return pages


def _expand(root: Path) -> list[tuple[Page, str]]:
    """Registry -> concrete (page, body_html) pairs, generated entries expanded, sorted (section, order, path)."""
    out: list[tuple[Page, str]] = []
    seen: set[str] = set()
    mcache: dict = {}
    registry = load_registry(root)
    errs = image_errors(root, registry)
    if errs:
        raise BuildError("docs/images: " + "; ".join(errs))
    for pg in registry:
        if pg.source == "hand":
            _claim(seen, pg.path)
            body = _markers(root, _read_text(root / "site" / pg.path), pg.path, mcache, pg.feature)
            if pg.feature:
                body = body.rstrip("\n") + "\n" + gallery(root, pg.feature, "../" * pg.path.count("/"))
            out.append((pg, body))
        elif pg.source.startswith("generated:"):
            name = pg.source[len("generated:"):]
            if name not in GENERATORS:
                raise BuildError(f"site/pages.json: no generator named '{name}' ({pg.path})")  # GUARD:registry-generator
            for k, (rel, (title, body)) in enumerate(GENERATORS[name](root).items()):
                _claim(seen, rel)
                out.append((Page(rel, title, pg.section, pg.order + k, pg.source, pg.feature), body))
        else:
            raise BuildError(f"site/pages.json: source must be 'hand' or 'generated:<name>': {pg.source}")  # GUARD:registry-source
    out.sort(key=lambda t: (SECTIONS.index(t[0].section), t[0].order, t[0].path))
    return out


_H2 = re.compile(r'<h2\b[^>]*\bid="([^"<>]+)"[^>]*>(.*?)</h2>', re.S)


def _toc(body: str) -> str:
    """The current page's h2s as the third level of the contents tree (the scroll-spy's targets); "" when it has none."""
    rows = []
    for m in _H2.finditer(body):
        label = html.unescape(re.sub(r"<[^>]*>", "", m.group(2))).strip()
        rows.append(f'<li><a href="#{m.group(1)}">{html.escape(label, quote=False)}</a></li>')
    return '<ul class="tree__headings">' + "".join(rows) + "</ul>" if rows else ""


# The contents tree (AOS-335): every page carries it, in the shell's {{SIDEBAR}} slot. TREE groups the registry
# SECTIONS under their tree labels, in SECTIONS order (scripts/test-build-docs.sh keeps the two in step). Each group
# lists its pages in page order; the current page is marked aria-current and expanded to its h2s. TREE_LIMIT caps a
# group at its first page plus that many more (the current page is added when it is past the cap): Releases shows
# "All releases", the newest five versions and, on an older release, that one. TREE_LABEL renames a section's index
# page in the tree only, so "Mods > Mods" reads "Mods > Overview".
TREE = (("Start", ("home", "start")), ("Concepts", ("concepts",)), ("Reference", ("reference",)),
        ("Mods", ("mods",)), ("Releases", ("releases",)))
TREE_LIMIT = {"releases": 5}
TREE_LABEL = {"mods/index.html": "Overview", "releases/index.html": "All releases"}


def _tree(pages: list[Page], cur: Page, prefix: str, body: str = "") -> str:
    groups = []
    for label, secs in TREE:
        sp = [p for p in pages if p.section in secs]
        if not sp:
            continue
        lim = min((TREE_LIMIT[s] for s in secs if s in TREE_LIMIT), default=None)
        shown = sp if lim is None else sp[:1 + lim] + [p for p in sp[1 + lim:] if p.path == cur.path]
        items = []
        for p in shown:
            here = p.path == cur.path
            text = TREE_LABEL.get(p.path) or (p.title.split(" — ", 1)[0] if p.section == "releases" else p.title)
            mark = ' aria-current="page"' if here else ""
            items.append(f'<li><a href="{prefix}{html.escape(p.path)}"{mark}>{html.escape(text)}</a>{_toc(body) if here else ""}</li>')
        cls = "tree__section is-current" if cur.section in secs else "tree__section"
        groups.append(f'<li class="{cls}"><span class="tree__label">{html.escape(label)}</span>'
                      f'<ul class="tree__pages">{"".join(items)}</ul></li>')
    return ('<aside class="sidebar">\n<details class="toc">\n<summary>Contents</summary>\n<nav aria-label="Contents">\n<ul class="tree">\n'
            + "\n".join(groups) + "\n</ul>\n</nav>\n</details>\n</aside>")


def _assets(root: Path) -> dict[str, bytes]:
    base = root / "site" / "assets"
    out: dict[str, bytes] = {}
    if not base.is_dir():
        return out
    for f in sorted(base.rglob("*")):
        if not f.is_file() or _junk(f.name):
            continue
        rel = "assets/" + f.relative_to(base).as_posix()
        raw = f.read_bytes()
        if f.suffix.lower() in TEXT_EXT:
            try:
                raw = _norm(raw.decode("utf-8")).encode("utf-8")
            except UnicodeDecodeError as exc:
                raise BuildError(f"{rel}: {exc}") from exc
        out[rel] = raw
    return out


_HREF = re.compile(r'\bhref="([^"]*)"')


def _reachable(pages: list[Page], files: dict[str, bytes]) -> None:
    """Every page but Home is linked from another page (its contents tree or body); an unlinked page is a BuildError."""
    linked: set[str] = set()
    for pg in pages:
        base = posixpath.dirname(pg.path)
        for href in _HREF.findall(files[pg.path].decode("utf-8")):
            href = html.unescape(href).split("#", 1)[0].split("?", 1)[0]
            if not href or _SCHEME.match(href):
                continue
            target = posixpath.normpath(posixpath.join(base, href))
            if target != posixpath.normpath(pg.path):
                linked.add(target)
    for pg in pages:  # compared normalised: path shape is _claim's job, not this guard's
        if pg.path != "index.html" and posixpath.normpath(pg.path) not in linked:
            raise BuildError(f"{pg.path}: no other page links to it; the contents tree lists every page except those past a capped group's limit ({', '.join(f'{s}: first page + {n}' for s, n in TREE_LIMIT.items())}), so link it from a page")  # GUARD:page-unreachable


def render_site(root: Path) -> dict[str, bytes]:
    """The whole site as {relpath under docs/: bytes}. Pure and deterministic; writes nothing."""
    shell = _read_text(root / "site" / "_shell.html")
    expanded = _expand(root)
    pages = [p for p, _ in expanded]
    files: dict[str, bytes] = {}
    seen: set[str] = set()
    for pg, body in expanded:
        _claim(seen, pg.path)
        prefix = "../" * pg.path.count("/")
        vals = {"TITLE": html.escape(pg.title), "ROOT": prefix, "SIDEBAR": _tree(pages, pg, prefix, body), "BODY": body}
        page_html = _TOKENS.sub(lambda m: vals[m.group(1)], shell)
        if 'href="/' in page_html or 'src="/' in page_html:
            raise BuildError(f"{pg.path}: root-absolute href/src (the site lives under a project URL; use a relative link)")  # GUARD:abs-link
        files[pg.path] = page_html.encode("utf-8")
    _reachable(pages, files)
    for rel, raw in _assets(root).items():
        _claim(seen, rel)
        files[rel] = raw
    return files


def _protected(rel: str) -> bool:
    first = rel.split("/", 1)[0].casefold()  # case-folded: a case-insensitive filesystem would alias Images/ to images/
    return first in PROTECTED or rel.casefold() in PROTECTED_FILES


def _existing(docs: Path) -> list[str]:
    """Every file under docs/ except OS metadata (.DS_Store, ._*, ...), which is never content."""
    if not docs.is_dir():
        return []
    return sorted(f.relative_to(docs).as_posix() for f in docs.rglob("*") if f.is_file() and not _junk(f.name))


def _owned(out: Path, rel: str) -> bool:
    """A file the build provably wrote: anything under assets/, or a page carrying the shell's generator meta."""
    if rel.startswith("assets/"):
        return True
    if not rel.endswith(".html"):
        return False
    try:
        return GENERATOR_META.encode("utf-8") in (out / rel).read_bytes()
    except OSError:
        return False


def build(root: Path, out: Path) -> list[str]:
    """Write the site into `out`. A stale output the build owns is removed and printed; any other file the registry does
    not produce (never the protected paths) is left in place and reported, and the build then fails (OrphanOutput)."""
    files = render_site(root)
    for rel, raw in sorted(files.items()):
        dest = out / rel
        dest.parent.mkdir(parents=True, exist_ok=True)
        dest.write_bytes(raw)
    orphans: list[str] = []
    for rel in _existing(out):
        if rel in files or _protected(rel):
            continue
        if _owned(out, rel):
            (out / rel).unlink()
            print(f"removed docs/{rel}")
        else:
            orphans.append(f"ORPHAN docs/{rel}")
    for d in sorted((p for p in out.rglob("*") if p.is_dir()), key=lambda p: len(p.parts), reverse=True):
        if not any(d.iterdir()) and not _protected(d.relative_to(out).as_posix() + "/x"):
            d.rmdir()
    if orphans:
        raise OrphanOutput("\n".join(orphans))  # GUARD:build-orphan
    return sorted(files)


def check(root: Path) -> int:
    """0 = docs/ is fresh; 1 = stale/missing/orphan (printed); 2 = BuildError/RenderError (printed)."""
    docs = root / "docs"
    try:
        files = render_site(root)  # in memory: nothing is written, so the comparison cannot touch docs/
    except (BuildError, RenderError) as exc:
        print(str(exc), file=sys.stderr)
        return 2
    problems: list[str] = []
    for rel, raw in sorted(files.items()):
        f = docs / rel
        if not f.is_file():
            problems.append(f"MISSING docs/{rel}")  # GUARD:missing
        elif f.read_bytes() != raw:
            problems.append(f"STALE docs/{rel}")  # GUARD:stale
    for rel in _existing(docs):
        if rel not in files and not _protected(rel):
            problems.append(f"ORPHAN docs/{rel}")  # GUARD:orphan-output
    for line in problems:
        print(line)
    if problems:
        print("docs/ is out of date: run `bash scripts/build-docs.sh` and commit the result", file=sys.stderr)
    return 1 if problems else 0


# ---------------------------------------------------------------- generated Releases (AOS-303)
# releases/index.html, releases/v<ver>.html per version found in ANY of docs/release-notes/v<ver>.md (header stripped),
# upgrades/v<ver>.md and the CHANGELOG `## [<ver>]` sections, and releases/earlier.html for the `## [≤0.21.x]` catch-all.

GH_BLOB = "https://github.com/Zenosyne-Technologies/agent-operating-kit/blob/main/"
_REPO_DIRS = ("upgrades/", "templates/", "scripts/", "skills/", "agents/", "commands/", "hooks/", ".claude-plugin/")
_ROOT_FILES = ("CHANGELOG.md", "README.md", "CLAUDE.md", "AGENTS.md", "BOOTSTRAP.md", "LICENSE")
_REL_NOTE = re.compile(r"^docs/release-notes/v(\d+\.\d+\.\d+)\.md(#.*)?$")
_SCHEME = re.compile(r"^[A-Za-z][A-Za-z0-9+.-]*:")
_VER_FILE = re.compile(r"^v(\d+\.\d+\.\d+)\.md$")
_VER = re.compile(r"^\d+\.\d+\.\d+$")
_CL_HEAD = re.compile(r"^## \[([^\]]+)\](?:[ \t]+—[ \t]+(\S.*?))?[ \t]*$")
_EARLIER = "≤0.21.x"
_H1 = re.compile(r'<h1 id="[^"]*">(.*?)</h1>', re.S)


def _semver(v: str) -> tuple[int, int, int]:
    a, b, c = v.split(".")
    return int(a), int(b), int(c)


def _release_link_map(known: set[str], frag_prefix: str) -> Callable[[str], str]:
    """Repo paths -> the GitHub blob on main; a note link -> its sibling page; fragments land on the block's ids."""
    def mapper(href: str) -> str:
        if href.startswith("#"):
            return "#" + frag_prefix + href[1:]
        if not href or _SCHEME.match(href):
            return href
        m = _REL_NOTE.match(href)
        if m and m.group(1) in known:
            return f"v{m.group(1)}.html{m.group(2) or ''}"
        if href.startswith(_REPO_DIRS) or href.split("#", 1)[0] in _ROOT_FILES or m:
            return GH_BLOB + href
        return href
    return mapper


def _scope_ids(h: str, prefix: str) -> str:
    return re.sub(r'(<h[1-6] id=")', lambda m: m.group(1) + prefix, h)


def _changelog(root: Path) -> dict[str, tuple[str | None, str]]:
    """{version-or-'≤0.21.x': (date, body)}; the body is left-padded with blank lines so render errors cite CHANGELOG.md lines."""
    p = root / "CHANGELOG.md"
    if not p.is_file():
        return {}
    out: dict[str, tuple[str | None, str]] = {}
    cur: tuple[str, str | None, int] | None = None
    buf: list[str] = []

    def flush() -> None:
        if cur is not None:
            out[cur[0]] = (cur[1], "\n" * cur[2] + "\n".join(buf))
    for no, line in enumerate(_read_text(p).split("\n")):
        m = _CL_HEAD.match(line)
        if not m and line.startswith("## ["):
            raise BuildError(f"CHANGELOG.md:{no + 1}: unparseable release heading (want `## [<version>] — <date>`): {line}")  # GUARD:changelog-heading
        if m or line.startswith("## "):
            flush()
            cur, buf = ((m.group(1), m.group(2), no + 1) if m else None), []
        elif cur is not None:
            buf.append(line)
    flush()
    return out


def _action_needed(body: str) -> bool:
    """True when the `### Action needed` category holds something other than a line starting 'None'."""
    lines, on = [], False
    for ln in body.split("\n"):
        if ln.startswith("### "):
            on = ln[4:].strip().lower() == "action needed"
        elif on and ln.strip():
            lines.append(re.sub(r"^\s*(?:[-*+]|\d+[.)])\s+", "", ln).strip())
    return any(not t.startswith("None") for t in lines)


def _strip_h1(text: str) -> str:
    """Blank the leading H1 (the block heading replaces it); line numbers stay put."""
    _, body = split_front_matter(text)
    lines = _norm(text).split("\n")
    start = len(lines) - len(body.split("\n"))
    for k in range(start, len(lines)):
        if lines[k].strip():
            if re.match(r"^# \S", lines[k]):
                lines[k] = ""
            break
    return "\n".join(lines)


def gen_releases(root: Path) -> dict[str, tuple[str, str]]:
    cl = _changelog(root)
    ups: dict[str, Path] = {}
    notes: dict[str, Path] = {}
    for d, into in ((root / "upgrades", ups), (root / "docs" / "release-notes", notes)):
        if d.is_dir():
            for f in sorted(d.iterdir()):
                m = _VER_FILE.match(f.name)
                if m and f.is_file():
                    into[m.group(1)] = f
    versions = {v for v in cl if _VER.match(v)} | set(ups) | set(notes)
    order = sorted(versions, key=_semver, reverse=True)
    pages: dict[str, tuple[str, str]] = {}
    info: dict[str, dict[str, object]] = {}
    known = set(order)
    built: set[str] = set()
    for ver in order:
        date, cbody = cl.get(ver, (None, ""))
        blocks: list[str] = []
        note_h1, note_html = "", ""
        if ver in notes:
            hdr, _ = split_front_matter(_read_text(notes[ver]))
            date = date or hdr.get("date") or hdr.get("created")
            note_html = render_markdown(_read_text(notes[ver]), f"docs/release-notes/{notes[ver].name}", _release_link_map(known, ""))
            m = _H1.search(note_html)
            note_h1 = html.unescape(re.sub(r"<[^>]+>", "", m.group(1))).strip() if m else ""
        if ver in ups:
            up = render_markdown(_strip_h1(_read_text(ups[ver])), f"upgrades/{ups[ver].name}", _release_link_map(known, "upgrade-"))
            if up.strip():
                blocks.append('<section class="release-block release-block--upgrade">\n<h2 id="release-upgrade">Upgrade</h2>\n'
                              + _scope_ids(up, "upgrade-") + "</section>\n")
        if cbody.strip():
            ch = render_markdown(cbody, "CHANGELOG.md", _release_link_map(known, "changes-"))
            if ch.strip():
                blocks.append('<section class="release-block release-block--changes">\n<h2 id="release-changes">Changes</h2>\n'
                              + _scope_ids(ch, "changes-") + "</section>\n")
        if not note_html.strip() and not blocks:
            continue  # nothing to show; the release-missing guard below reports it
        head = "" if _H1.search(note_html) else f"<h1>v{html.escape(ver)}</h1>\n"
        title = f"v{ver}" if not note_h1 else (note_h1 if note_h1.startswith(f"v{ver}") else f"v{ver} — {note_h1}")
        pages[f"releases/v{ver}.html"] = (title, head + note_html + "".join(blocks))
        built.add(ver)
        sub = note_h1[len(f"v{ver}"):].lstrip(" —-:") if note_h1.startswith(f"v{ver}") else note_h1
        info[ver] = {"date": date, "sub": sub, "action": _action_needed(cbody)}
    missing = sorted(versions - built, key=_semver)
    if missing:
        raise BuildError(f"release(s) found in a source but no page could be built: {', '.join(missing)}")  # GUARD:release-missing
    old = [v for v in order if _semver(v) < (0, 22, 0)]
    rows = []
    for ver in order:
        i = info[ver]
        badge = ' <span class="badge badge--action">Action needed</span>' if i["action"] else ""
        rows.append(f'<tr><td><a href="v{ver}.html">v{ver}</a></td><td>{html.escape(str(i["date"] or ""))}</td>'
                    f'<td>{html.escape(str(i["sub"]))}{badge}</td></tr>')
    has_earlier = bool(old) or _EARLIER in cl
    index = ('<h1>Releases</h1>\n<p class="lede">Every release, newest first. <span class="badge badge--action">Action needed</span> marks one '
             'with a step to take after upgrading.</p>\n'
             '<table class="release-index">\n<thead><tr><th>Version</th><th>Date</th><th>Release</th></tr></thead>\n<tbody>\n' + "\n".join(rows) + "\n</tbody>\n</table>\n")
    if has_earlier:
        index += '<p><a href="earlier.html">Earlier releases (before v0.22.0)</a></p>\n'
    out = {"releases/index.html": ("Releases", index)}
    out.update(pages)
    if has_earlier:
        body = "<h1>Earlier releases</h1>\n"
        if _EARLIER in cl and cl[_EARLIER][1].strip():
            body += render_markdown(cl[_EARLIER][1], "CHANGELOG.md", _release_link_map(known, ""))
        if old:
            body += "<ul>\n" + "\n".join(f'<li><a href="v{v}.html">v{v}</a></li>' for v in old) + "\n</ul>\n"
        out["releases/earlier.html"] = ("Earlier releases (≤0.21.x)", body)
    return out


GENERATORS["releases"] = gen_releases


# ---------------------------------------------------------------- generated Settings, Skills, Reference, model data (AOS-304)
# settings.html: every `templates/marvin/PROJECT-INFO.md` frontmatter key. Keys with a literal default are "Behaviour"
# (described by the template body bullet that names them in backticks); keys with a `{{PLACEHOLDER}}` value are "Set at
# install" (described by site/settings-install.md). skills.html: skills/*/SKILL.md + commands/*.md frontmatter.
# reference.html: every templates/marvin/agents/**/*.md reduced doc header. profile_data(): the tier/persona/Codex data
# the hand pages embed through the `<!-- data: profiles -->` / `<!-- table: profiles -->` / `<!-- table: codex -->` markers.
# AOS-335 condenses the three pages to one line per item (_one_line, _setting_line); the depth stays on GitHub, linked.

GH_AGENTS = GH_BLOB + "templates/marvin/agents/"
_PI_KEY = re.compile(r"^(#[ \t]+)?([a-z][a-z0-9_]*):[ \t]*(.*?)[ \t]*$")
_INSTALL_LINE = re.compile(r"^- `([a-z][a-z0-9_]*)`:[ \t]+(\S.*?)[ \t]*$")
_AGENT_REF = re.compile(r"\.marvin/agents/([A-Za-z0-9_/-]+)\.md")
_PLACEHOLDER = re.compile(r"\{\{[^}]*\}\}")
_TIERS = (("orchestrator", "orch"), ("heavy worker", "heavy"), ("small worker", "small"), ("micro", "micro"), ("frontier", "frontier"))
_TIER_SLUG = dict(_TIERS)
_TIER_LABEL = {s: n for n, s in _TIERS}


def _unq(v: str) -> str:
    v = v.strip()
    if len(v) >= 2 and v[0] == v[-1] == "'":
        return v[1:-1].replace("''", "'")
    if len(v) >= 2 and v[0] == v[-1] == '"':
        return v[1:-1].replace('\\"', '"').replace("\\\\", "\\")
    return v


def _fm(p: Path) -> dict[str, str]:
    return split_front_matter(_read_text(p))[0]


def _inl(text: str, src: str) -> str:
    return _inline(text, src, 1, _identity)


# ---- one-line shortening (AOS-335): every generated row carries one short sentence; the depth stays on GitHub.

ONE_LINE_WORDS = 16  # a first sentence longer than this is cut again at its first top-level " — " with a 3-word head
_LINK_MD = re.compile(r"\[([^\[\]]*)\]\([^()\s]*\)")
_EMPH_MD = re.compile(r"(?<![\w*])\*{1,2}(?=\S)([^*]+?)(?<=\S)\*{1,2}(?![\w*])")
_DANGLING = re.compile(r"(?:,|\b(?:and|or|of|for|to|the|a|an|with))\s*$", re.I)


def _top_level(text: str) -> list[int]:
    """Indexes of text outside backtick code spans and parentheses (where a cut may fall)."""
    out, depth, code = [], 0, False
    for i, ch in enumerate(text):
        if ch == "`":
            code = not code
        elif not code:
            depth += (ch == "(") - (ch == ")" and depth > 0)
        if not code and depth == 0:
            out.append(i)
    return out


def _one_line(text: str, src: str) -> str:
    """One short markdown sentence: links reduced to their text, emphasis dropped, cut at the first sentence boundary
    (". " followed by an uppercase letter, or the end); a first sentence over ONE_LINE_WORDS words is cut again at the
    first top-level " — " whose head (a trailing ", or"/"and" dropped) has three words or more. Never cuts mid-word;
    nothing left is a BuildError."""
    t = _EMPH_MD.sub(r"\1", _LINK_MD.sub(r"\1", " ".join(text.split())))
    top = set(_top_level(t))
    end = next((i for i in sorted(top) if t[i] == "." and (i + 1 == len(t) or (t[i + 1] == " " and i + 2 < len(t) and t[i + 2].isupper()))), None)
    if end is not None:
        t = t[:end]
    if len(t.replace(" — ", " ").split()) > ONE_LINE_WORDS:
        for i in sorted(top):
            if t.startswith(" — ", i):
                head = _DANGLING.sub("", t[:i]).rstrip(" ,")
                if len(head.split()) >= 3:
                    t = head
                    break
    t = t.strip().rstrip(".;:,— ").strip()
    if not t:
        raise BuildError(f"{src}: nothing is left of the description once it is shortened to one line; write a sentence")  # GUARD:one-line-empty
    return t[0].upper() + t[1:] + "."


_GUIDE_REF = r"`(?:\.marvin/agents/)?[A-Za-z0-9_/-]+\.md`(?:\s+\*[^*]+\*)?"
_GUIDE_REFS = rf"{_GUIDE_REF}(?:\s*(?:/|,|and)\s*{_GUIDE_REF})*"
_SUBJ_ITEM = re.compile(r"`([a-z][a-z0-9_]*)`(?:\s*\(([^()]*)\))?")
_SUBJ_SEP = re.compile(r"\s*,\s*and\s+|\s*,\s*|\s+and\s+")


def _setting_line(key: str, clause: str, src: str) -> str:
    """A behaviour key's body clause as one line: the key list it opens with and every guide reference dropped, each
    parenthesis cut to its first `;` part, the key's own value list kept: "Sets the Codex handover (`off` | `ask`)."""
    pos, own = 0, None
    while (m := _SUBJ_ITEM.match(clause, pos)) is not None:
        if m.group(1) == key:
            own = m.group(2)
        pos = m.end()
        sep = _SUBJ_SEP.match(clause, pos)
        if not sep or not _SUBJ_ITEM.match(clause, sep.end()):
            break
        pos = sep.end()
    pred = clause[pos:].strip()
    pred = re.sub(rf"\s+(?:for|in|see)\s+`(?:\.marvin/agents/)?([A-Za-z0-9_-]+)\.md`(?:\s+\*[^*]+\*)?(?:\s*(?:/|,|and)\s*{_GUIDE_REF})*",
                  lambda m: " for " + m.group(1).replace("-", " "), pred)
    pred = re.sub(rf"\s*[—–]\s*{_GUIDE_REFS}", "", pred)
    pred = re.sub(rf"\s*[,;]?\s*{_GUIDE_REFS}", "", pred)
    pred = re.sub(r"\(([^()]*?)\s*;[^()]*\)", r"(\1)", pred)
    pred = re.sub(r"\s*\(\s*\)", "", pred)
    words = pred.split(" ", 1)
    if words[0] in ("set", "sets"):
        pred = "sets" + ("" if len(words) == 1 else " " + words[1])
    elif words[0] in ("is", "are") and len(words) == 2:
        pred = words[1]
    if own:
        own = own.split(";", 1)[0].strip()
        if own and own not in pred:
            pred = pred.rstrip(". ") + f" ({own})"
    return _one_line(pred, src)


# ---- guides (shared by Reference and the Settings links)

def _guides(root: Path) -> list[dict[str, str]]:
    """Every templates/marvin/agents/**/*.md as {rel, anchor, doc, summary}, sorted by rel."""
    base = root / "templates" / "marvin" / "agents"
    out: list[dict[str, str]] = []
    ids: dict[str, str] = {}
    for f in sorted(base.rglob("*.md")) if base.is_dir() else []:
        rel = f.relative_to(base).as_posix()
        anchor = rel[:-3].replace("/", "-")
        hdr = _fm(f)
        if not hdr.get("doc") or not hdr.get("summary"):
            raise BuildError(f"templates/marvin/agents/{rel}: the reduced doc header needs `doc:` and `summary:`")  # GUARD:reference-header
        if anchor in ids:
            raise BuildError(f"reference anchor '{anchor}' is claimed by both {ids[anchor]} and {rel}")  # GUARD:anchor-collision
        ids[anchor] = rel
        out.append({"rel": rel, "anchor": anchor, "doc": _unq(hdr["doc"]), "summary": _unq(hdr["summary"])})
    return out


def _clauses(bullet: str) -> list[str]:
    """Split a bullet at its top-level `; ` (never inside parentheses)."""
    out, depth, cur = [], 0, ""
    for i, ch in enumerate(bullet):
        depth += (ch == "(") - (ch == ")" and depth > 0)
        if ch == ";" and depth == 0 and bullet[i + 1:i + 2] == " ":
            out.append(cur.strip())
            cur = ""
        else:
            cur += ch
    out.append(cur.strip())
    return out


# ---- Settings

def _project_info(root: Path) -> tuple[list[tuple[str, str, bool]], list[str], int]:
    p = root / "templates" / "marvin" / "PROJECT-INFO.md"
    lines = _read_text(p).split("\n")
    if not lines or lines[0].rstrip() != "---":
        raise BuildError("templates/marvin/PROJECT-INFO.md: no YAML frontmatter")  # GUARD:pi-frontmatter-missing
    end = next((i for i in range(1, len(lines)) if lines[i].rstrip() == "---"), None)
    if end is None:
        raise BuildError("templates/marvin/PROJECT-INFO.md: unterminated YAML frontmatter")  # GUARD:pi-frontmatter-unterminated
    keys: list[tuple[str, str, bool]] = []
    for ln in lines[1:end]:
        m = _PI_KEY.match(ln)
        if m:
            keys.append((m.group(2), _unq(m.group(3)), bool(m.group(1))))
    return keys, lines[end + 1:], end + 2  # the body, and its first line's 1-based number


def _install_lines(root: Path) -> dict[str, str]:
    p = root / "site" / "settings-install.md"
    if not p.is_file():
        raise BuildError("site/settings-install.md: missing (one `- `key`: description` line per install-time key)")  # GUARD:install-file-missing
    out: dict[str, str] = {}
    for no, ln in enumerate(_read_text(p).split("\n"), 1):
        if not ln.strip():
            continue
        m = _INSTALL_LINE.match(ln)
        if not m:
            raise BuildError(f"site/settings-install.md:{no}: expected `- `key`: description`")  # GUARD:install-line-shape
        if m.group(1) in out:
            raise BuildError(f"site/settings-install.md:{no}: `{m.group(1)}` is described twice")  # GUARD:settings-install-dup
        out[m.group(1)] = m.group(2)
    return out


def gen_settings(root: Path) -> dict[str, tuple[str, str]]:
    keys, body, first = _project_info(root)
    bullets: list[str] = []
    after_bullet = False
    for no, ln in enumerate(body, first):  # one bullet per line: a wrapped bullet would lose its tail silently
        if ln.startswith("- "):
            bullets.append(ln[2:])
            after_bullet = True
        elif not ln.strip():
            after_bullet = False
        elif after_bullet:
            raise BuildError(f"templates/marvin/PROJECT-INFO.md:{no}: a body bullet continues on this line; keep each bullet on one line")  # GUARD:settings-bullet-wrap
    install = _install_lines(root)
    install_keys = [k for k, v, _ in keys if _PLACEHOLDER.search(v)]
    for k in install_keys:
        if k not in install:
            raise BuildError(f"site/settings-install.md: no line for the install-time key `{k}`")  # GUARD:settings-install-missing
    for k in install:
        if k not in install_keys:
            raise BuildError(f"site/settings-install.md: `{k}` is not an install-time (placeholder) key of PROJECT-INFO.md")  # GUARD:settings-install-extra
    beh: list[str] = []
    inst: list[str] = []
    for k, v, opt in keys:
        badge = ' <span class="badge badge--optional">optional</span>' if opt else ""
        if k in install_keys:
            line = _inl(_one_line(install[k], f"site/settings-install.md: `{k}`"), "site/settings-install.md")
            inst.append(f'<tr id="{k}"><td><code>{k}</code>{badge}</td><td>set at install</td><td>{line}</td></tr>')
            continue
        bullet = next((b for b in bullets if f"`{k}`" in b), None)
        if bullet is None:
            raise BuildError(f"templates/marvin/PROJECT-INFO.md: behaviour key `{k}` has no body bullet naming it in backticks")  # GUARD:settings-behaviour
        mine = next(c for c in _clauses(bullet) if f"`{k}`" in c)  # a bullet shared by several keys: the clause naming this one
        line = _inl(_setting_line(k, mine, f"templates/marvin/PROJECT-INFO.md: `{k}`"), "templates/marvin/PROJECT-INFO.md")
        beh.append(f'<tr id="{k}"><td><code>{k}</code>{badge}</td><td><code>{html.escape(v, quote=False)}</code></td><td>{line}</td></tr>')

    def table(rows: list[str]) -> str:
        return ('<table class="settings-table">\n<thead><tr><th>Key</th><th>Default</th><th>What it does</th></tr></thead>\n<tbody>\n'
                + "\n".join(rows) + "\n</tbody>\n</table>\n")
    page = ('<h1>Settings</h1>\n<p class="lede">Every key in <code>.marvin/PROJECT-INFO.md</code>, one line each. An optional key ships '
            'commented out. Full detail: <a href="' + GH_BLOB + 'templates/marvin/PROJECT-INFO.md">the PROJECT-INFO template on GitHub</a>.</p>\n'
            '<h2 id="behaviour">Behaviour</h2>\n' + table(beh)
            + '<h2 id="install">Set at install</h2>\n' + table(inst))
    return {"settings.html": ("Settings", page)}


GENERATORS["settings"] = gen_settings


# ---- Skills & commands

def gen_skills(root: Path) -> dict[str, tuple[str, str]]:
    """skills/*/SKILL.md, then commands/*.md: one row each, /marvin:<name> linked to its source on GitHub, one sentence."""
    groups = []
    for gid, title, srcs in (("skills", "Skills", [(d / "SKILL.md", d.name) for d in sorted((root / "skills").glob("*")) if (d / "SKILL.md").is_file()]),
                             ("commands", "Commands", [(f, f.stem) for f in sorted((root / "commands").glob("*.md"))])):
        items: list[tuple[str, str, str]] = []
        for f, stem in srcs:
            rel = f.relative_to(root).as_posix()
            hdr = _fm(f)
            desc = _unq(hdr.get("description", ""))
            if not desc:
                raise BuildError(f"{rel}: frontmatter needs a `description:`")  # GUARD:skill-description
            items.append((_unq(hdr.get("name", "")) or stem, rel, _one_line(desc, rel)))
        if not items:
            continue
        items.sort(key=lambda it: it[0])
        rows = [f'<tr id="{html.escape(name)}"><td><a href="{GH_BLOB}{html.escape(rel)}"><code>/marvin:{html.escape(name, quote=False)}</code></a></td>'
                f'<td>{_inl(line, rel)}</td></tr>' for name, rel, line in items]
        groups.append(f'<h2 id="group-{gid}">{title}</h2>\n<table class="oneline-table">\n<thead><tr><th>Command</th><th>What it does</th></tr></thead>\n<tbody>\n'
                      + "\n".join(rows) + "\n</tbody>\n</table>\n")
    page = ('<h1>Skills &amp; commands</h1>\n<p class="lede">Everything the Marvin plugin adds to Claude Code, one line each. '
            'Each name links to its source on GitHub, with the arguments and the full behaviour.</p>\n' + "".join(groups))
    return {"skills.html": ("Skills & commands", page)}


GENERATORS["skills"] = gen_skills


# ---- Reference

def gen_reference(root: Path) -> dict[str, tuple[str, str]]:
    guides = _guides(root)
    by_rel = {g["rel"]: g for g in guides}
    core = root / "templates" / "marvin" / "CLAUDE.marvin.md"
    order: list[str] = []
    if core.is_file():
        for m in _AGENT_REF.finditer(_read_text(core)):
            rel = m.group(1) + ".md"
            if rel in by_rel and "/" not in rel and rel not in order:
                order.append(rel)
    groups = [("Rules cascade", "cascade", [by_rel[r] for r in order]),
              ("Other guides", "other", sorted((g for g in guides if "/" not in g["rel"] and g["rel"] not in order), key=lambda g: g["rel"])),
              ("Codex lanes", "codex-lanes", sorted((g for g in guides if "/" in g["rel"]), key=lambda g: g["rel"]))]
    parts = ['<h1>Reference</h1>\n<p class="lede">Every guide install copies to <code>.marvin/agents/</code>, one line each. '
             'The rules cascade comes in the order the kit core points an agent at it; each name opens the guide on GitHub.</p>\n']
    for title, gid, items in groups:
        if not items:
            continue
        rows = []
        for g in items:
            src = f"templates/marvin/agents/{g['rel']}"
            rows.append(f'<tr id="{g["anchor"]}"><td><a href="{GH_AGENTS}{html.escape(g["rel"])}">{html.escape(g["doc"], quote=False)}</a></td>'
                        f'<td>{_inl(_one_line(g["summary"], src), src)}</td></tr>')
        parts.append(f'<h2 id="group-{gid}">{title}</h2>\n<table class="oneline-table">\n<thead><tr><th>Guide</th><th>What it covers</th></tr></thead>\n<tbody>\n'
                     + "\n".join(rows) + "\n</tbody>\n</table>\n")
    return {"reference.html": ("Reference", "".join(parts))}


GENERATORS["reference"] = gen_reference


# ---- tier and persona data

def _cells(row: str) -> list[str]:
    return [c.strip() for c in row.strip().strip("|").split("|")]


def _tables(text: str, src: str) -> list[tuple[str, list[dict[str, str]]]]:
    """[(heading text, rows)] for every pipe table, rows keyed by lower-cased header name; the heading is the last `#` line above."""
    out: list[tuple[str, list[dict[str, str]]]] = []
    lines = text.split("\n")
    head, i = "", 0
    while i < len(lines):
        ln = lines[i]
        if ln.startswith("#"):
            head = ln.lstrip("#").strip()
        if ln.startswith("|") and i + 1 < len(lines) and re.match(r"^\|[\s:|-]+\|?\s*$", lines[i + 1]):
            cols = [c.lower() for c in _cells(ln)]
            rows, i = [], i + 2
            while i < len(lines) and lines[i].startswith("|"):
                cs = _cells(lines[i])
                if len(cs) != len(cols):
                    raise BuildError(f"{src}:{i + 1}: table row has {len(cs)} cells, header has {len(cols)}")  # GUARD:table-row-width
                rows.append(dict(zip(cols, cs)))
                i += 1
            out.append((head, rows))
            continue
        i += 1
    return out


def _plain(cell: str) -> str:
    c = cell.strip()
    return "" if c.lower() in ("", "none", "—", "-", "n/a") else c


def _effort(cell: str) -> str:
    m = re.search(r"`([^`]+)`", cell)
    if m:
        return m.group(1)
    return _plain(re.split(r"\s*[(;]", cell, maxsplit=1)[0])


def profile_data(root: Path) -> dict:
    src = "templates/marvin/agents/model-profile.md"
    text = _read_text(root / src)
    profiles: dict[str, dict[str, dict[str, str]]] = {}
    persona_cells: dict[str, dict[str, str]] = {}
    default = ""
    for head, rows in _tables(text, src):
        m = re.match(r"^Profile:\s*(\S+)(.*)$", head)
        if not m:
            continue
        name = m.group(1)
        if "(default)" in m.group(2):
            default = name
        prof: dict[str, dict[str, str]] = {}
        pcell: dict[str, str] = {}
        for r in rows:
            if "tier" not in r or "model" not in r or not any("effort" in k for k in r):
                raise BuildError(f"{src}: the `{name}` profile table needs Tier, Model and an effort column")  # GUARD:profile-parse
            slug = _TIER_SLUG.get(r["tier"].lower())
            if slug is None:
                raise BuildError(f"{src}: unknown tier '{r['tier']}' in the `{name}` profile (known: {', '.join(_TIER_SLUG)})")  # GUARD:profile-tier
            eff = next(v for k, v in r.items() if "effort" in k)
            prof[slug] = {"model": _plain(r["model"]), "effort": _effort(eff)}
            pcell[slug] = r.get("personas", "")
        profiles[name] = prof
        persona_cells[name] = pcell
    if not profiles or not default:
        raise BuildError(f"{src}: needs `## Profile: <name>` tables and exactly one marked `(default)`")  # GUARD:profile-default
    # persona -> tier: named in the default profile's Personas column (`as in <p>` borrows that profile's cell)
    named: dict[str, str] = {}
    for slug, cell in persona_cells[default].items():
        mm = re.match(r"^as in `?([\w-]+)`?\s*$", cell)
        if mm and mm.group(1) in persona_cells:
            cell = persona_cells[mm.group(1)].get(slug, "")
        for p in re.findall(r"`marvin:([\w-]+)`", cell):
            named[p] = slug
    agents: dict[str, tuple[str, dict[str, str]]] = {}
    for f in sorted((root / "agents").glob("*.md")):
        fm = _fm(f)
        agents[f.stem] = (_unq(fm.get("model", "")), fm)
    # a persona the column does not name takes the tier of the named personas that share its model alias
    alias_tier: dict[str, str] = {}
    for p, slug in named.items():
        if p in agents:
            al = agents[p][0]
            if alias_tier.setdefault(al, slug) != slug:
                raise BuildError(f"agents/{p}.md: model alias '{al}' maps to two tiers in the default profile")  # GUARD:persona-alias
    personas: dict[str, dict[str, str]] = {}
    for p in sorted(agents):
        al, hdr = agents[p]
        slug = named.get(p) or alias_tier.get(al) or ("orch" if al == "inherit" else None)
        if slug is None or slug not in profiles[default]:
            raise BuildError(f"agents/{p}.md: cannot place the persona in a tier (model '{al}' is not one the default profile's Personas column names)")  # GUARD:persona-tier
        tier = profiles[default][slug]
        personas[p] = {"tier": slug, "model": tier["model"], "effort": _unq(hdr.get("effort", "")) or tier["effort"],
                       "description": _unq(hdr.get("description", ""))}
    csrc = "templates/marvin/agents/model-profile-codex.md"
    codex: list[dict[str, str]] = []
    for _h, rows in _tables(_read_text(root / csrc), csrc):
        if rows and "lane" in rows[0] and "model" in rows[0]:
            for r in rows:
                codex.append({"lane": r["lane"], "tier": r.get("tier", ""), "model": _plain(r["model"]), "effort": _plain(r.get("effort", ""))})
    return {"default": default, "profiles": profiles, "personas": personas, "codex": codex}


# ---- hand-page markers

_MARKER = re.compile(r"<!--\s*(data|table):\s*([A-Za-z0-9_-]*)\s*-->")
_SHOT = re.compile(r"<!--\s*shot:\s*([^\s>]*?)\s*-->")


def _table_profiles(d: dict, prefix: str) -> str:
    names = [d["default"]] + [n for n in d["profiles"] if n != d["default"]]
    slugs = [s for _n, s in _TIERS if any(s in d["profiles"][n] for n in names)]
    head = "".join(f"<th>{html.escape(n)}{' <small>default</small>' if n == d['default'] else ''}</th>" for n in names)
    rows = []
    for s in slugs:
        cells = []
        for n in names:
            t = d["profiles"][n].get(s)
            if not t or not t["model"]:
                cells.append("<td>none</td>")
            else:
                cells.append(f"<td>{html.escape(t['model'])}" + (f"<br><small>{html.escape(t['effort'])}</small>" if t["effort"] else "") + "</td>")
        rows.append(f'<tr><td><span data-tier="{s}"><span class="dot"></span>{_TIER_LABEL[s]}</span></td>{"".join(cells)}</tr>')
    return ('<div class="tier-legend">\n<table>\n<thead><tr><th>Tier</th>' + head + '</tr></thead>\n<tbody>\n' + "\n".join(rows) + "\n</tbody>\n</table>\n</div>\n"
            f'<p>A project runs one profile, set by <a href="{prefix}settings.html#model_profile"><code>model_profile</code></a>. '
            f'The profiles are declared in <a href="{GH_AGENTS}model-profile.md"><code>model-profile.md</code></a>.</p>\n')


def _table_codex(d: dict) -> str:
    rows = "\n".join(f"<tr><td><code>{html.escape(c['lane'])}</code></td><td>{html.escape(c['tier'])}</td><td>{html.escape(c['model'])}</td><td>{html.escape(c['effort'])}</td></tr>"
                     for c in d["codex"])
    return ('<table>\n<thead><tr><th>Lane</th><th>Tier</th><th>Model</th><th>Effort</th></tr></thead>\n<tbody>\n' + rows + "\n</tbody>\n</table>\n"
            f'<p>The Codex lanes read their model and effort from <a href="{GH_AGENTS}model-profile-codex.md"><code>model-profile-codex.md</code></a>.</p>\n')


def _data_json(d: dict) -> str:
    blob = json.dumps(d, sort_keys=True).replace("<", "\\u003c")
    return f'<script type="application/json" id="marvin-data">{blob}</script>'


def _markers(root: Path, body: str, path: str, cache: dict, feature: str | None = None) -> str:
    """Replace the generator markers in a hand page body; an unknown marker fails the build."""
    prefix = "../" * path.count("/")

    def sub(m: re.Match) -> str:
        kind, name = m.group(1), m.group(2)
        if (kind, name) not in (("data", "profiles"), ("table", "profiles"), ("table", "codex")):
            raise BuildError(f"{path}: unknown marker <!-- {kind}: {name} --> (known: data: profiles, table: profiles, table: codex)")  # GUARD:marker-unknown
        if "d" not in cache:
            cache["d"] = profile_data(root)
        d = cache["d"]
        return _data_json(d) if kind == "data" else (_table_profiles(d, prefix) if name == "profiles" else _table_codex(d))
    body = _MARKER.sub(sub, body)

    def shot(m: re.Match) -> str:
        if not feature:
            raise BuildError(f"{path}: <!-- shot: {m.group(1)} --> on a page with no `feature` in site/pages.json")  # GUARD:shot-no-feature
        for sh in _shots(root, feature):
            if sh[0] == m.group(1):
                return _figure(feature, sh, prefix, inline=True)
        raise BuildError(f"{path}: <!-- shot: {m.group(1)} --> is not a screenshot in docs/images/{feature}/captions.md")  # GUARD:shot-unknown
    return _SHOT.sub(shot, body)


# ---------------------------------------------------------------- rule-11 screenshot galleries (AOS-305)
# docs/images/<feature>/ holds the PNGs and captions.md (`- <file>.png: <caption>`, one per line, in display order).
# A registry page with `"feature": "<feature>"` ends with a "See it in Claude Code" section of those screenshots; the
# build only READS docs/images/ (it is protected: never written or removed) and points <img src> at it.

_CAPTION = re.compile(r"^- ([A-Za-z0-9][A-Za-z0-9._-]*\.png):[ \t]+(\S.*?)[ \t]*$")
_PNG_SIG = b"\x89PNG\r\n\x1a\n"
IMAGES_ALLOWED = ("README.md", "captions.md")


def _png_size(p: Path) -> tuple[int, int] | None:
    """(width, height) from the IHDR chunk, or None when the file is not a PNG."""
    try:
        with open(p, "rb") as fh:
            head = fh.read(24)
    except OSError:
        return None
    if len(head) < 24 or head[:8] != _PNG_SIG or head[12:16] != b"IHDR":
        return None
    w, h = int.from_bytes(head[16:20], "big"), int.from_bytes(head[20:24], "big")
    return (w, h) if w and h else None


def _captions(root: Path, feature: str) -> tuple[list[tuple[str, str]], list[str]]:
    """([(file, caption)] in display order, shape problems) from docs/images/<feature>/captions.md."""
    f = root / "docs" / "images" / feature / "captions.md"
    if not f.is_file():
        return [], []
    rows: list[tuple[str, str]] = []
    errs: list[str] = []
    for no, line in enumerate(_read_text(f).split("\n"), 1):
        if not line.strip():
            continue
        m = _CAPTION.match(line)
        if not m:
            errs.append(f"{feature}/captions.md:{no}: expected `- <file>.png: <caption>`")  # GUARD:caption-shape
        elif m.group(1) in (r[0] for r in rows):
            errs.append(f"{feature}/captions.md:{no}: {m.group(1)} is captioned twice")  # GUARD:caption-dup
        else:
            rows.append((m.group(1), m.group(2)))
    return rows, errs


def _shots(root: Path, feature: str) -> list[tuple[str, str, int, int]]:
    """[(file, caption, width, height)] in captions order, skipping entries image_errors reports."""
    out = []
    for name, cap in _captions(root, feature)[0]:
        size = _png_size(root / "docs" / "images" / feature / name)
        if size:
            out.append((name, cap, size[0], size[1]))
    return out


def _figure(feature: str, sh: tuple[str, str, int, int], prefix: str, inline: bool) -> str:
    name, cap, w, h = sh
    fid = f"{feature}-{name[:-4]}"
    img = (f'<img loading="lazy" src="{prefix}images/{html.escape(feature)}/{html.escape(name)}" '
           f'width="{w}" height="{h}" alt="{html.escape(cap)}">')
    if inline:  # its own id (ids are unique per page); the link opens the gallery's copy in the :target lightbox
        return (f'<figure class="shot" id="{html.escape(fid)}-inline"><a class="shot__open" href="#{html.escape(fid)}">{img}</a>'
                f"<figcaption>{html.escape(cap)}</figcaption></figure>")
    return (f'<figure class="shot" id="{html.escape(fid)}"><a class="shot__open" href="#{html.escape(fid)}">{img}</a>'
            f'<figcaption>{html.escape(cap)}</figcaption><a class="shot__close" href="#g-{html.escape(feature)}">Close</a></figure>')


def gallery(root: Path, feature: str, prefix: str = "") -> str:
    """The "See it in Claude Code" section for one feature; "" when it has no screenshots."""
    shots = _shots(root, feature)
    if not shots:
        return ""
    figs = "\n".join(_figure(feature, sh, prefix, inline=False) for sh in shots)
    return (f'<section class="shots">\n<h2 id="see-it-in-claude-code">See it in Claude Code</h2>\n'
            f'<div class="gallery" id="g-{html.escape(feature)}">\n{figs}\n</div>\n</section>\n')


def image_errors(root: Path, pages: list[Page]) -> list[str]:
    """Every rule-11 violation under docs/images/ against the registry, as messages (empty = clean)."""
    errs: list[str] = []
    images = root / "docs" / "images"
    claimed: dict[str, str] = {}
    for pg in pages:
        if not pg.feature:
            continue
        if pg.feature in claimed:
            errs.append(f"feature '{pg.feature}' is claimed by both {claimed[pg.feature]} and {pg.path}")  # GUARD:folder-two-pages
        else:
            claimed[pg.feature] = pg.path
        if not (images / pg.feature).is_dir():
            errs.append(f"{pg.path}: feature '{pg.feature}' has no folder docs/images/{pg.feature}/")  # GUARD:feature-no-folder
    entries = sorted((e for e in images.iterdir() if not _junk(e.name)), key=lambda e: e.name) if images.is_dir() else []
    for e in entries:
        if not e.is_dir():
            if e.name != "README.md":
                errs.append(f"docs/images/{e.name}: only README.md may sit beside the feature folders")  # GUARD:non-png
            continue
        if e.name not in claimed:
            errs.append(f"docs/images/{e.name}/ has no page: set \"feature\": \"{e.name}\" on a page in site/pages.json")  # GUARD:folder-no-page
        files = sorted((x for x in e.iterdir() if not _junk(x.name)), key=lambda x: x.name)
        for f in files:
            if f.is_dir() or (not f.name.endswith(".png") and f.name not in IMAGES_ALLOWED):
                errs.append(f"docs/images/{e.name}/{f.name}: not a PNG (only .png files, README.md and captions.md are allowed)")  # GUARD:non-png
            elif f.name.endswith(".png") and _png_size(f) is None:
                errs.append(f"docs/images/{e.name}/{f.name}: not a valid PNG (bad signature or IHDR)")  # GUARD:non-png
        if e.name not in claimed:
            continue
        rows, shape = _captions(root, e.name)
        errs.extend(shape)
        captioned = {r[0] for r in rows}
        for f in files:
            if f.is_file() and f.name.endswith(".png") and f.name not in captioned:
                errs.append(f"docs/images/{e.name}/{f.name}: no caption in captions.md")  # GUARD:png-no-caption
        for name in sorted(captioned):
            if not (e / name).is_file():
                errs.append(f"docs/images/{e.name}/captions.md: {name} is captioned but the file is missing")  # GUARD:caption-no-png
    return errs


# ---------------------------------------------------------------- CLI

def _identity(href: str) -> str:
    return href


def _repo_root() -> Path:
    return Path(__file__).resolve().parent.parent.parent


def main(argv: list[str]) -> int:
    args = argv[1:]
    if len(args) == 2 and args[0] == "--render":
        try:
            with open(args[1], "rb") as fh:
                text = fh.read().decode("utf-8")
            out = render_markdown(text, args[1], _identity)
        except (OSError, UnicodeDecodeError) as exc:
            print(f"{args[1]}: {exc}", file=sys.stderr)
            return 2
        except RenderError as exc:
            print(str(exc), file=sys.stderr)
            return 2
        sys.stdout.buffer.write(out.encode("utf-8"))
        return 0
    do_check, root, k = False, _repo_root(), 0
    while k < len(args):
        if args[k] == "--check":
            do_check = True
        elif args[k] == "--root" and k + 1 < len(args):
            k += 1
            root = Path(args[k])
        else:
            print("usage: build_docs.py [--check] [--root DIR] | --render FILE", file=sys.stderr)
            return 2
        k += 1
    if do_check:
        return check(root)
    try:
        written = build(root, root / "docs")
    except (BuildError, RenderError) as exc:
        print(str(exc), file=sys.stderr)
        return 2
    except OrphanOutput as exc:
        print(str(exc))
        print("build-docs: docs/ holds files the build does not own (listed above); move or delete them, "
              "or add them to site/ so the build produces them", file=sys.stderr)
        return 1
    print(f"build-docs: wrote {len(written)} files to docs/")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
