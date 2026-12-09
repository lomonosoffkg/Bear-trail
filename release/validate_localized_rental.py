#!/usr/bin/env python3
"""Validate the RU/EN rental release without a browser or third-party packages.

Usage: python validate_localized_rental.py BEFORE_PUBLIC AFTER_PUBLIC

BEFORE_PUBLIC is the exact result of production-tosor-seo.patch, not the live
website. The checks cover crawlable content, localization relationships and
regressions in the existing Russian application. They do not establish live
indexation, browser rendering, real prices or booking availability.
"""

from __future__ import annotations

from collections import Counter
from dataclasses import dataclass, field
from html.parser import HTMLParser
from pathlib import Path
from urllib.parse import unquote, urljoin, urlsplit
import hashlib
import json
import re
import sys
import xml.etree.ElementTree as ET


ORIGIN = "https://beartrailkg.com"
WHATSAPP = "https://wa.me/message/FWLP27IPSRIPC1"
PREREQUISITE_BLOB = "e186aaa75c9d86985feea9c91bb3dbd38026d708"
VOID_TAGS = {
    "area", "base", "br", "col", "embed", "hr", "img", "input", "link",
    "meta", "param", "source", "track", "wbr",
}
NON_VISIBLE_TEXT_TAGS = {"script", "style", "template"}


@dataclass
class Element:
    tag: str
    attrs: dict[str, str | None]
    start: int
    end: int
    parent: "Element | None" = None
    children: list["Element | str"] = field(default_factory=list)

    def text(self) -> str:
        if self.tag in NON_VISIBLE_TEXT_TAGS:
            return ""
        return " ".join(
            child.text() if isinstance(child, Element) else child
            for child in self.children
        ).strip()

    def data(self) -> str:
        """Script/style character data, without HTML-visible-text filtering."""
        return "".join(
            child.data() if isinstance(child, Element) else child
            for child in self.children
        )

    def descendants(self, tag: str | None = None) -> list["Element"]:
        found = []
        for child in self.children:
            if not isinstance(child, Element):
                continue
            if tag is None or child.tag == tag:
                found.append(child)
            found.extend(child.descendants(tag))
        return found


class Document(HTMLParser):
    def __init__(self, path: Path, url: str):
        super().__init__(convert_charrefs=True)
        self.path = path
        self.url = url
        self.raw = path.read_bytes()
        self.source = self.raw.decode("utf-8")
        self.line_offsets = [0]
        self.line_offsets.extend(match.end() for match in re.finditer("\n", self.source))
        self.root = Element("#document", {}, 0, len(self.source))
        self.stack = [self.root]
        self.nodes: list[Element] = []
        self.markup_errors: list[str] = []
        self.feed(self.source)
        self.close()
        for node in self.stack[1:]:
            self.markup_errors.append(f"Unclosed <{node.tag}>")

    def source_offset(self) -> int:
        line, column = self.getpos()
        return self.line_offsets[line - 1] + column

    def handle_starttag(self, tag, attrs):
        start = self.source_offset()
        node = Element(tag, dict(attrs), start, start + len(self.get_starttag_text()), self.stack[-1])
        self.nodes.append(node)
        self.stack[-1].children.append(node)
        if tag not in VOID_TAGS:
            self.stack.append(node)

    def handle_startendtag(self, tag, attrs):
        self.handle_starttag(tag, attrs)
        if tag not in VOID_TAGS:
            self.stack.pop()

    def handle_endtag(self, tag):
        matching = next((i for i in range(len(self.stack) - 1, 0, -1)
                         if self.stack[i].tag == tag), None)
        if matching is None:
            self.markup_errors.append(f"Unmatched </{tag}>")
            return
        for node in self.stack[matching + 1:]:
            self.markup_errors.append(f"<{node.tag}> closed implicitly before </{tag}>")
        node = self.stack[matching]
        node.end = self.source.find(">", self.source_offset()) + 1
        del self.stack[matching:]

    def handle_data(self, data):
        self.stack[-1].children.append(data)

    def select(self, tag: str, **attrs) -> list[Element]:
        return [node for node in self.nodes if node.tag == tag
                and all(node.attrs.get(key) == value for key, value in attrs.items())]

    def by_id(self, value: str) -> Element:
        nodes = [node for node in self.nodes if node.attrs.get("id") == value]
        require(len(nodes) == 1, f"{self.url}: expected one element #{value}, got {len(nodes)}")
        return nodes[0]

    def raw_node(self, node: Element) -> str:
        return self.source[node.start:node.end]

    def links(self, rel: str) -> list[Element]:
        return [node for node in self.select("link")
                if rel in (node.attrs.get("rel") or "").split()]


def require(condition, message):
    if not condition:
        raise AssertionError(message)


def git_blob(raw: bytes) -> str:
    return hashlib.sha1(b"blob " + str(len(raw)).encode() + b"\0" + raw).hexdigest()


def visible_element(node: Element) -> bool:
    while node is not None:
        style = re.sub(r"\s+", "", node.attrs.get("style") or "").lower()
        if ("hidden" in node.attrs or node.attrs.get("aria-hidden") == "true"
                or node.tag in {"script", "style", "template", "noscript"}
                or "display:none" in style or "visibility:hidden" in style):
            return False
        node = node.parent
    return True


def walk_json(value):
    if isinstance(value, dict):
        yield value
        for child in value.values():
            yield from walk_json(child)
    elif isinstance(value, list):
        for child in value:
            yield from walk_json(child)


def check_prerequisite(before, after):
    require(git_blob(before.raw) == PREREQUISITE_BLOB,
            "BEFORE_PUBLIC/index.html is not the exact recorded Tosor/metadata prerequisite")
    require("Нарын — Тосор — Тамга" not in before.source,
            "The prohibited Tosor route card is still in the prerequisite")
    require("Нарын — Тосор — Тамга" not in after.source,
            "The prohibited Tosor route card was reintroduced")


def check_structure(doc, language):
    require(not doc.markup_errors, f"{doc.url}: malformed HTML: {doc.markup_errors}")
    require(len(doc.select("html")) == 1 and doc.select("html")[0].attrs.get("lang") == language,
            f"{doc.url}: incorrect document language")
    ids = [node.attrs["id"] for node in doc.nodes if node.attrs.get("id")]
    duplicates = [key for key, count in Counter(ids).items() if count > 1]
    require(not duplicates, f"{doc.url}: duplicate IDs {duplicates}")
    require(len(doc.select("main")) == 1, f"{doc.url}: expected one main landmark")
    require(len(doc.select("h1")) == 1, f"{doc.url}: expected one primary heading")
    require(visible_element(doc.select("h1")[0]), f"{doc.url}: primary heading is hidden")
    require(bool(doc.select("h1")[0].text()), f"{doc.url}: primary heading is empty")


def check_metadata_and_localization(doc):
    titles = doc.select("title")
    descriptions = doc.select("meta", name="description")
    require(len(titles) == 1 and titles[0].text(), f"{doc.url}: missing/duplicate title")
    require(len(descriptions) == 1 and descriptions[0].attrs.get("content"),
            f"{doc.url}: missing/duplicate description")
    canonicals = doc.links("canonical")
    require(len(canonicals) == 1 and canonicals[0].attrs.get("href") == doc.url,
            f"{doc.url}: canonical does not identify this language page")
    alternates = [node for node in doc.links("alternate") if "hreflang" in node.attrs]
    expected = {"ru": ORIGIN + "/", "en": ORIGIN + "/en/", "x-default": ORIGIN + "/"}
    actual = {node.attrs["hreflang"]: node.attrs.get("href") for node in alternates}
    require(len(alternates) == len(expected) and actual == expected,
            f"{doc.url}: incomplete, duplicate or non-reciprocal hreflang set")
    for node in doc.select("meta"):
        if (node.attrs.get("name") or "").lower() in {"robots", "googlebot", "bingbot"}:
            require("noindex" not in (node.attrs.get("content") or "").lower(),
                    f"{doc.url}: page is marked noindex")
    require(any(node.attrs.get("href") == "/" and node.attrs.get("hreflang") == "ru"
                for node in doc.select("a")), f"{doc.url}: no crawlable Russian language link")
    require(any(node.attrs.get("href") == "/en/" and node.attrs.get("hreflang") == "en"
                for node in doc.select("a")), f"{doc.url}: no crawlable English language link")


def check_static_questions(doc, language):
    section = doc.by_id("rental-questions")
    require(visible_element(section), f"{doc.url}: questions are hidden or only in a template")
    questions = section.descendants("details")
    require(len(questions) == 6, f"{doc.url}: expected six server-rendered rental answers")
    for item in questions:
        summaries = item.descendants("summary")
        paragraphs = item.descendants("p")
        require(len(summaries) == 1 and len(summaries[0].text()) >= 15,
                f"{doc.url}: FAQ question is empty or not a usable summary")
        require(paragraphs and all(visible_element(p) and len(p.text()) >= 40 for p in paragraphs),
                f"{doc.url}: FAQ answer is missing from ordinary HTML")
    text = section.text().lower()
    if language == "ru":
        require("демонстрацион" in text and "не является предложением аренды" in text,
                "RU FAQ presents demonstration rates without the rental-offer qualification")
        require("бронирование пока недоступно" in text and "не резервируют" in text,
                "RU FAQ no longer distinguishes a calculator from a reservation")
        require("тосор" in text and "запрещён" in text, "RU FAQ lost the Tosor restriction")
    else:
        require("illustrative rates" in text and "not a rental offer" in text,
                "EN FAQ presents demonstration rates without qualification")
        require("online booking is not yet available" in text and "does not" in text,
                "EN FAQ no longer distinguishes a calculator from a reservation")
        require("tosor pass is prohibited" in text, "EN FAQ lost the Tosor restriction")


def check_structured_data(doc, language):
    scripts = doc.select("script", type="application/ld+json")
    require(scripts, f"{doc.url}: no structured data")
    graphs = []
    forbidden_types = {"Offer", "AggregateOffer", "AggregateRating", "Review", "Product"}
    forbidden_fields = {"price", "priceCurrency", "lowPrice", "highPrice", "offers",
                        "aggregateRating", "review", "availability", "priceRange"}
    for script in scripts:
        payload = json.loads(script.data())
        require(payload.get("@context") == "https://schema.org", f"{doc.url}: invalid schema context")
        graph = payload.get("@graph")
        require(isinstance(graph, list) and graph, f"{doc.url}: empty structured-data graph")
        graphs.extend(graph)
        for node in walk_json(payload):
            types = node.get("@type", [])
            if isinstance(types, str):
                types = [types]
            require(not forbidden_types.intersection(types), f"{doc.url}: unsupported commercial schema {types}")
            require(not forbidden_fields.intersection(node), f"{doc.url}: unverified price/rating/availability in schema")
    ids = [node.get("@id") for node in graphs]
    require(all(ids) and len(ids) == len(set(ids)), f"{doc.url}: duplicate/missing structured-data IDs")
    for node in walk_json(graphs):
        if set(node) == {"@id"}:
            require(node["@id"] in ids, f"{doc.url}: unresolved structured-data reference {node['@id']}")
    pages = [node for node in graphs if node.get("@type") == "WebPage"]
    require(len(pages) == 1 and pages[0].get("url") == doc.url
            and pages[0].get("inLanguage") == language,
            f"{doc.url}: WebPage schema does not match this page")
    require(pages[0].get("name") == doc.select("title")[0].text(),
            f"{doc.url}: schema name and visible page title disagree")


def check_application_preservation(before, after, before_dir, after_dir):
    executable = lambda doc: [doc.raw_node(node) for node in doc.select("script")
                              if (node.attrs.get("type") or "").lower() != "application/ld+json"]
    require(executable(before) == executable(after), "Existing executable scripts changed")
    require([before.raw_node(node) for node in before.select("style")]
            == [after.raw_node(node) for node in after.select("style")],
            "Existing inline styles changed")
    old_stylesheets = Counter(before.raw_node(node) for node in before.links("stylesheet"))
    new_stylesheets = Counter(after.raw_node(node) for node in after.links("stylesheet"))
    require(not (old_stylesheets - new_stylesheets), "An existing stylesheet link changed or disappeared")
    before_articles = [before.raw_node(node) for node in before.select("article")]
    after_articles = [after.raw_node(node) for node in after.select("article")]
    require(len(before_articles) == 61, "Prerequisite article count differs from the recorded release")
    require(before_articles == after_articles, "Existing fleet/route cards were changed, removed or extended")
    require(before.raw_node(before.by_id("booking")) == after.raw_node(after.by_id("booking")),
            "Existing calculator/form/WhatsApp contact section changed")
    for doc in (before, after):
        require(len([node for node in doc.select("a") if node.attrs.get("href") == WHATSAPP]) == 2,
                f"{doc.url}: expected the two approved Russian WhatsApp links")
    old_wa = [before.raw_node(node) for node in before.select("a") if node.attrs.get("href") == WHATSAPP]
    new_wa = [after.raw_node(node) for node in after.select("a") if node.attrs.get("href") == WHATSAPP]
    require(old_wa == new_wa, "Existing Russian WhatsApp anchors changed")
    require((before_dir / "_headers").read_bytes() == (after_dir / "_headers").read_bytes(),
            "Existing security headers changed")


def check_english_contact(doc):
    links = [node for node in doc.select("a") if node.attrs.get("href") == WHATSAPP]
    require(len(links) == 2 and all(visible_element(node) and node.text() for node in links),
            "EN page must expose two meaningful WhatsApp contact links")
    require(not doc.select("form"), "EN page introduces an unverified submission form")
    executable = [node for node in doc.select("script") if node.attrs.get("type") != "application/ld+json"]
    require(not executable, "EN rental information unexpectedly requires or adds executable JavaScript")


def resolve_asset(root: Path, url: str) -> Path:
    path = unquote(urlsplit(url).path)
    require("\x00" not in path, "Null byte in local asset URL")
    candidate = (root / path.lstrip("/")).resolve()
    require(candidate.is_relative_to(root.resolve()), f"Local URL escapes public directory: {url}")
    if path.endswith("/") or candidate.is_dir():
        candidate = candidate / "index.html"
    elif not candidate.exists() and not candidate.suffix:
        candidate = candidate.with_suffix(".html")
    require(candidate.is_file(), f"Broken local URL: {url}")
    return candidate


def check_local_links(doc, after_dir, documents):
    count = 0
    for node in doc.nodes:
        attr = "href" if node.tag in {"a", "link"} else "src" if node.tag in {"script", "img"} else None
        value = node.attrs.get(attr) if attr else None
        if not value or value.startswith(("mailto:", "tel:", "data:", "javascript:")):
            continue
        target = urljoin(doc.url, value)
        parts = urlsplit(target)
        if parts.scheme not in {"http", "https"} or parts.netloc != urlsplit(ORIGIN).netloc:
            continue
        asset = resolve_asset(after_dir, target)
        if parts.fragment:
            require(asset.suffix.lower() == ".html", f"Unexpected fragment on non-HTML local asset: {target}")
            linked = documents.get(asset)
            if linked is None:
                linked = Document(asset, target.split("#", 1)[0])
                documents[asset] = linked
            linked.by_id(unquote(parts.fragment))
        count += 1
    return count


def check_crawl_files(after_dir):
    root = ET.fromstring((after_dir / "sitemap.xml").read_bytes())
    ns = {"s": "http://www.sitemaps.org/schemas/sitemap/0.9"}
    urls = [node.text for node in root.findall("s:url/s:loc", ns)]
    require(len(urls) == 2 and set(urls) == {ORIGIN + "/", ORIGIN + "/en/"},
            "Sitemap does not list exactly the two canonical language homepages")
    robots = (after_dir / "robots.txt").read_text(encoding="utf-8")
    lines = [line.split("#", 1)[0].strip() for line in robots.splitlines()]
    require(any(line.lower() == "user-agent: *" for line in lines), "robots.txt lacks the general crawler group")
    require(not any(re.fullmatch(r"disallow:\s*/", line, re.I) for line in lines),
            "robots.txt blocks the site")
    require("Sitemap: " + ORIGIN + "/sitemap.xml" in lines, "robots.txt lacks the correct sitemap URL")
    for url in urls:
        resolve_asset(after_dir, url)


def main(argv):
    if len(argv) != 3:
        print(__doc__.strip(), file=sys.stderr)
        return 2
    before_dir, after_dir = (Path(arg).resolve() for arg in argv[1:])
    before = Document(before_dir / "index.html", ORIGIN + "/")
    ru = Document(after_dir / "index.html", ORIGIN + "/")
    en = Document(after_dir / "en/index.html", ORIGIN + "/en/")
    checks = [
        ("Pinned Tosor prerequisite and no prohibited card", lambda: check_prerequisite(before, ru)),
        ("Russian HTML structure and unique IDs", lambda: check_structure(ru, "ru")),
        ("English HTML structure and unique IDs", lambda: check_structure(en, "en")),
        ("Russian canonical, metadata and language navigation", lambda: check_metadata_and_localization(ru)),
        ("English canonical, metadata and language navigation", lambda: check_metadata_and_localization(en)),
        ("Russian server-rendered answers and honest rental status", lambda: check_static_questions(ru, "ru")),
        ("English server-rendered answers and honest rental status", lambda: check_static_questions(en, "en")),
        ("Russian structured data and commercial-data exclusions", lambda: check_structured_data(ru, "ru")),
        ("English structured data and commercial-data exclusions", lambda: check_structured_data(en, "en")),
        ("Existing Russian application, cards, contacts and headers", lambda: check_application_preservation(before, ru, before_dir, after_dir)),
        ("English contacts and no unsupported booking submission", lambda: check_english_contact(en)),
        ("Canonical sitemap and robots discovery", lambda: check_crawl_files(after_dir)),
    ]
    failures = []
    for name, check in checks:
        try:
            check()
            print("PASS " + name)
        except (AssertionError, ValueError, KeyError, OSError, ET.ParseError) as exc:
            failures.append(name)
            print("FAIL " + name + ": " + str(exc))
    documents = {ru.path.resolve(): ru, en.path.resolve(): en}
    local_links = 0
    try:
        local_links = check_local_links(ru, after_dir, documents) + check_local_links(en, after_dir, documents)
        print(f"PASS Local links and fragment targets ({local_links} references)")
    except (AssertionError, OSError) as exc:
        failures.append("Local links and fragment targets")
        print("FAIL Local links and fragment targets: " + str(exc))
    print(json.dumps({
        "result": "FAIL" if failures else "PASS",
        "validation_groups": len(checks) + 1,
        "failed_groups": len(failures),
        "preserved_articles": len(before.select("article")),
        "ru_questions": len(ru.by_id("rental-questions").descendants("details")),
        "en_questions": len(en.by_id("rental-questions").descendants("details")),
        "local_references_checked": local_links,
        "before_git_blob": git_blob(before.raw),
        "after_ru_git_blob": git_blob(ru.raw),
        "after_en_git_blob": git_blob(en.raw),
        "scope": "Static source validation; no deployment, indexation or browser claim",
    }, ensure_ascii=False))
    return 1 if failures else 0


if __name__ == "__main__":
    try:
        sys.exit(main(sys.argv))
    except (OSError, UnicodeError, AssertionError) as exc:
        print("FAIL Unable to load or parse the release inputs: " + str(exc), file=sys.stderr)
        sys.exit(1)
