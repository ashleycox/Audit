#!/usr/bin/env python3

import argparse
from dataclasses import dataclass, field
from html import escape
import json
from pathlib import Path
import re
from urllib.parse import quote, unquote, urlsplit

from markdown_it import MarkdownIt
from markdown_it.token import Token


HELP = Path(__file__).resolve().parent
MANUAL = HELP.parent / "docs" / "manual.md"
IMAGES = MANUAL.parent / "images"
BOOK = HELP / "AUdit.help"
LOCALIZATION = BOOK / "Contents" / "Resources" / "en.lproj"
SCREENSHOT_EXTENSIONS = {".png", ".jpg", ".jpeg", ".webp"}

TOPIC_GROUPS = {
    "Get started": (
        "start-here",
        "open-a-sound-or-a-project",
        "file-and-window-commands",
        "arrange-the-waveform-window",
        "find-commands-and-customise-shortcuts",
        "check-the-edit-status-and-use-voiceover",
    ),
    "Edit a waveform": (
        "trim-a-passage-by-ear",
        "review-edits-by-ear",
        "navigate-the-waveform",
        "transport-and-playback-ranges",
        "mark-recall-and-measure-a-selection",
        "markers-and-zoom",
        "use-the-audio-clipboard",
        "work-on-one-stereo-channel",
        "find-audio-insert-silence-and-audition-loops",
        "browse-and-restore-edit-history",
    ),
    "Record audio": (
        "record-hardware-or-mac-audio",
        "start-a-quick-recording",
        "set-up-a-multitrack-recording",
        "audio-devices-recording-defaults-and-recovery",
    ),
    "Arrange and mix a project": (
        "start-with-a-sound-or-project-template",
        "arrange-multiple-tracks",
        "edit-clips-and-mix-a-project",
        "combine-two-recordings-with-a-crossfade",
    ),
    "Generate audio": (
        "generate-a-tone",
        "generate-noise",
        "insert-silence",
        "generate-text-to-speech",
        "expression-evaluator",
    ),
    "Apply effects and process files": (
        "apply-and-compare-effects",
        "volume-filters-and-stereo-effects",
        "processing-effects",
        "more-effects",
        "chain-built-in-effects-and-plug-ins",
        "process-a-folder-of-recordings",
        "split-a-batch-of-recordings",
        "assemble-an-album-or-restore-a-transfer",
        "join-files-split-chapters-and-read-cds",
    ),
    "Analyse audio": (
        "measure-levels-and-compare-files",
        "set-playback-speed-and-measure-wow-and-flutter",
        "find-hear-and-edit-passages-with-audio-analysis",
        "work-through-the-analysis-window",
        "type-a-voice-track-or-transcribe-a-waveform",
    ),
    "Save, export and share": (
        "save-and-export",
        "export-one-or-more-formats",
        "set-encoder-defaults-for-new-files-and-exports",
        "share-and-work-from-finder",
    ),
    "Workflows and reference": (
        "common-editing-and-delivery-workflows",
        "settings-reference",
        "default-keyboard-shortcuts",
        "factory-effect-preset-index",
        "support-audit",
    ),
}


@dataclass
class Topic:
    title: str
    slug: str
    tokens: list[Token]
    sections: list[tuple[str, str]] = field(default_factory=list)


def heading_text(token: Token) -> str:
    return "".join(
        child.content for child in token.children or []
        if child.type in {"text", "code_inline"}
    )


def heading_slug(title: str) -> str:
    text = re.sub(r"[^\w\s-]", "", title.lower())
    return "-".join(text.split())


def read_topics(tokens: list[Token]) -> list[Topic]:
    if not tokens or tokens[0].type != "heading_open" or tokens[0].tag != "h1":
        raise ValueError("Start the manual with a level-one heading.")

    topics: list[Topic] = []
    # The first three tokens belong to the manual title. Scan the remaining tokens for the level-two
    # boundaries that create topic pages.
    for index, token in enumerate(tokens[3:], start=3):
        if token.type == "heading_open" and token.level == 0:
            if token.tag == "h2":
                title = heading_text(tokens[index + 1])
                topics.append(Topic(title, heading_slug(title), []))
            elif token.tag == "h1":
                raise ValueError("Use level-two headings for manual topics.")
        if not topics:
            raise ValueError("Put the manual's text under a level-two heading.")
        topics[-1].tokens.append(token)
    if not topics:
        raise ValueError("Add a topic to the manual.")
    return topics


def prepare_screenshot(image: Token, topic: Topic) -> tuple[Path, Path]:
    source = image.attrGet("src")
    url = urlsplit(source)
    path = Path(unquote(url.path))
    if (url.scheme or url.netloc or url.query or url.fragment or
            path.parent != Path("images") or path.suffix.lower() not in SCREENSHOT_EXTENSIONS):
        raise ValueError(f"Use a local image from docs/images in {topic.title}: {source}")
    # Require usable alternative text before bundling a screenshot. Help readers can follow the
    # instructions without relying on the image.
    if not heading_text(image).strip():
        raise ValueError(f"Add alternative text to {source} in {topic.title}.")

    original = IMAGES / path.name
    if not original.is_file() or original.resolve().parent != IMAGES.resolve():
        raise ValueError(f"Missing screenshot in {topic.title}: {source}")
    image.attrSet("src", f"../images/{quote(path.name)}")
    image.attrSet("loading", "lazy")
    image.attrSet("decoding", "async")
    return LOCALIZATION / path, original


def prepare_topics(topics: list[Topic]) -> dict[Path, Path]:
    destinations: dict[str, Topic] = {}
    for topic in topics:
        heading = topic.slug
        first_cell = False
        row_header = False
        for index, token in enumerate(topic.tokens):
            if token.type == "heading_open":
                title = heading_text(topic.tokens[index + 1])
                heading = heading_slug(title)
                if not heading or heading in destinations:
                    raise ValueError(f"Missing or duplicate heading anchor in {topic.title}: {heading!r}")
                destinations[heading] = topic
                token.attrSet("id", heading)
                if token.tag == "h3" and token.level == 0:
                    topic.sections.append((title, heading))
            if token.type in {"heading_open", "heading_close"}:
                token.tag = f"h{int(token.tag[1]) - 1}"
            elif token.type == "table_open":
                token.attrSet("aria-labelledby", heading)
            elif token.type == "tr_open":
                first_cell = True
            elif token.type == "th_open":
                token.attrSet("scope", "col")
                first_cell = False
            elif token.type == "td_open" and first_cell:
                token.tag = "th"
                token.attrSet("scope", "row")
                first_cell = False
                row_header = True
            elif token.type == "td_close" and row_header:
                token.tag = "th"
                row_header = False

    screenshots: dict[Path, Path] = {}
    for topic in topics:
        for index, token in enumerate(topic.tokens):
            # Each manual screenshot becomes a figure with a full-size
            # link. A missing blank line after a list makes Markdown treat
            # the image as part of the preceding item instead.
            is_figure = (token.type == "inline" and len(token.children or []) == 1 and
                         token.children[0].type == "image" and topic.tokens[index - 1].type == "paragraph_open")
            for child in token.children or []:
                if child.type == "image":
                    if not is_figure:
                        raise ValueError(f"Put the screenshot in its own paragraph in {topic.title} ({child.attrGet('src')})")
                    destination, original = prepare_screenshot(child, topic)
                    screenshots[destination] = original
                    continue
                if child.type != "link_open":
                    continue
                href = child.attrGet("href")
                url = urlsplit(href)
                if url.scheme or url.netloc:
                    continue
                anchor = unquote(url.fragment)
                destination = destinations.get(anchor)
                if url.path not in {"", MANUAL.name} or url.query or destination is None:
                    raise ValueError(f"Unresolved help link in {topic.title}: {href}")
                prefix = "" if destination is topic else f"{destination.slug}.html"
                child.attrSet("href", f"{prefix}#{url.fragment}")
            if is_figure:
                for edge in (topic.tokens[index - 1], topic.tokens[index + 1]):
                    edge.tag = "figure"
                    edge.hidden = False
                image = token.children[0]
                link = Token("link_open", "a", 1, attrs={
                    "href": image.attrGet("src"),
                    "class": "screenshot-link",
                    "aria-label": f"View full size. {heading_text(image)}",
                })
                token.children = [link, image, Token("link_close", "a", -1)]
    return screenshots


def page(title: str, body: str, *, group: str = "") -> str:
    topic = bool(group)
    stylesheet = "../help.css" if topic else "help.css"
    metadata = "" if topic else '  <meta name="AppleTitle" content="AUdit Help">\n  <meta name="ROBOTS" content="NOINDEX">\n'
    navigation = ""
    if topic:
        group_slug = heading_slug(group)
        navigation = (
            '<nav class="breadcrumbs" aria-label="Help navigation">'
            '<a href="../index.html">Contents</a>'
            f'<a href="../index.html#{group_slug}">{escape(group)}</a></nav>\n'
        )
    # Foundation's HTML reader needs the full content type to decode UTF-8
    # punctuation in command names, preset names and keyboard shortcuts.
    return f"""<!doctype html>
<html lang="en">
<head>
  <meta http-equiv="Content-Type" content="text/html; charset=utf-8">
  <meta name="viewport" content="width=device-width, initial-scale=1">
  <meta name="color-scheme" content="light dark">
{metadata}  <title>{escape(title)}</title>
  <link rel="stylesheet" href="{stylesheet}">
</head>
<body>
{navigation}<main>
{body}</main>
</body>
</html>
"""


def group_topics(topics: list[Topic]) -> dict[str, list[Topic]]:
    remaining = {topic.slug: topic for topic in topics}
    groups = {}
    for title, slugs in TOPIC_GROUPS.items():
        group = []
        for slug in slugs:
            if slug not in remaining:
                raise ValueError(f"Missing or duplicate topic in the Help contents: {slug}")
            group.append(remaining.pop(slug))
        groups[title] = group
    if remaining:
        raise ValueError(f"Add these topics to the Help contents: {', '.join(remaining)}")
    return groups


def render_contents(groups: dict[str, list[Topic]]) -> str:
    sections = []
    for group, topics in groups.items():
        slug = heading_slug(group)
        entries = "".join(
            f'      <li><a href="topics/{topic.slug}.html">{escape(topic.title)}</a></li>\n'
            for topic in topics
        )
        sections.append(
            f'  <section aria-labelledby="{slug}">\n'
            f'    <h2 id="{slug}">{escape(group)}</h2>\n'
            f"    <ul>\n{entries}    </ul>\n  </section>\n"
        )
    return f'<h1>AUdit Help</h1>\n<nav class="contents" aria-label="Contents">\n{"".join(sections)}</nav>\n'


def render_topic(markdown: MarkdownIt, topic: Topic) -> str:
    tokens = topic.tokens
    if not topic.sections:
        return markdown.renderer.render(tokens, markdown.options, {})

    links = "".join(
        f'    <li><a href="#{slug}">{escape(title)}</a></li>\n'
        for title, slug in topic.sections
    )
    return (
        markdown.renderer.render(tokens[:3], markdown.options, {}) +
        '<nav class="topic-contents" aria-labelledby="topic-contents-heading">\n'
        '  <p id="topic-contents-heading">On this page</p>\n'
        f"  <ul>\n{links}  </ul>\n</nav>\n" +
        markdown.renderer.render(tokens[3:], markdown.options, {})
    )


def context_anchors(topics: list[Topic]) -> dict[str, str]:
    """Give Help Viewer a named destination for each topic and setting.

    A label can occur in several panes. Keep the pane in its key and
    prefer the first explanation over later cross-references.
    """
    index: dict[str, str] = {}

    def identifier(value: str) -> str:
        return "".join(char for char in value.lower() if char.isalnum())

    def named(anchor: str) -> Token:
        link = Token("html_inline", "", 0)
        link.content = f'<a name="{escape(anchor)}"></a>'
        return link

    for topic in topics:
        pane = ""
        for position, token in enumerate(topic.tokens):
            if token.type != "inline" or not token.children:
                continue
            opening = topic.tokens[position - 1]
            if opening.type == "heading_open":
                slug = opening.attrGet("id")
                token.children.insert(0, named(slug))
                index[slug] = slug
                # Each secondary form has its own search and shortcut
                # scope, even though it shares a category in the sidebar.
                section = identifier(heading_text(token))
                secondary = opening.tag == "h3" and section in {"newdocuments", "analysis", "storage", "generators"}
                if topic.slug == "settings-reference" and (opening.tag == "h2" or secondary):
                    pane = section
                    index["pane." + pane] = slug
                continue
            if not pane:
                continue
            links = []
            for start, child in enumerate(token.children):
                if child.type != "strong_open":
                    continue
                words = []
                for word in token.children[start + 1:]:
                    if word.type == "strong_close":
                        break
                    if word.type == "text":
                        words.append(word.content)
                label = identifier("".join(words))
                key = f"setting.{pane}.{label}"
                if len(label) < 3 or key in index:
                    continue
                anchor = f"setting-{pane}-{label}"
                links.append(named(anchor))
                index[key] = anchor
            token.children[:0] = links
    return index


def render_help() -> dict[Path, bytes]:
    markdown = MarkdownIt("commonmark", {"html": False}).enable("table")
    topics = read_topics(markdown.parse(MANUAL.read_text(encoding="utf-8")))
    screenshots = prepare_topics(topics)
    groups = group_topics(topics)
    destinations = context_anchors(topics)

    pages = {LOCALIZATION / "index.html": page("AUdit Help", render_contents(groups))}
    for group, topics_in_group in groups.items():
        for topic in topics_in_group:
            body = render_topic(markdown, topic)
            pages[LOCALIZATION / "topics" / f"{topic.slug}.html"] = page(topic.title, body, group=group)
    return {
        LOCALIZATION / "topics.json": (json.dumps({t.slug: t.title for t in topics}, ensure_ascii=False, sort_keys=True, indent=2) + "\n").encode("utf-8"),
        LOCALIZATION / "destinations.json": (json.dumps(destinations, sort_keys=True, indent=2) + "\n").encode("utf-8"),
        **{path: html.encode("utf-8") for path, html in pages.items()},
        **{path: source.read_bytes() for path, source in screenshots.items()},
    }


def main() -> int:
    parser = argparse.ArgumentParser(description="Generate the Apple Help topics and screenshots from the AUdit manual.")
    parser.add_argument("--check", action="store_true", help="Check the bundled topics and screenshots against the manual.")
    options = parser.parse_args()
    try:
        resources = render_help()
    except ValueError as error:
        parser.exit(1, f"{error}\n")

    bundled = set((LOCALIZATION / "topics").glob("*.html"))
    bundled.update(path for path in (LOCALIZATION / "images").glob("*")
                   if path.is_file() and path.suffix.lower() in SCREENSHOT_EXTENSIONS)
    obsolete = bundled - resources.keys()
    changed = [path for path, content in resources.items()
               if not path.is_file() or path.read_bytes() != content]
    # Check both generated content and orphaned resources without writing to the Help book.
    if options.check:
        for path in sorted([*changed, *obsolete]):
            print(f"Out of date: {path.relative_to(HELP.parent)}")
        return int(bool(changed or obsolete))

    for path in changed:
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_bytes(resources[path])
    for path in obsolete:
        path.unlink()
    if changed or obsolete:
        # Finder shows the package directory's modification date.
        BOOK.touch()
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
