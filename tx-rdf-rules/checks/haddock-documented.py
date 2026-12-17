"""Fail when a rendered Haddock page lists an export without documentation.

Haddock renders each export as <div class="top">, and its documentation as a
<div class="doc"> child of it.
"""

import sys
from html.parser import HTMLParser
from pathlib import Path

VOID = {"br", "img", "meta", "link", "hr", "input", "wbr", "col", "area", "base"}


class Exports(HTMLParser):
    def __init__(self):
        super().__init__()
        self.stack = []
        self.exports = []

    def handle_starttag(self, tag, attrs):
        if tag in VOID:
            return
        attributes = dict(attrs)
        classes = (attributes.get("class") or "").split()
        parent = self.stack[-1] if self.stack else None
        if tag == "div" and "top" in classes:
            export = {"names": [], "documented": False}
            self.exports.append(export)
            self.stack.append(("top", export))
            return
        if parent and parent[0] == "top" and tag == "div" and "doc" in classes:
            parent[1]["documented"] = True
        if tag == "a" and "def" in classes:
            for kind, export in reversed(self.stack):
                if kind == "top":
                    export["names"].append(attributes.get("id", "?"))
                    break
        self.stack.append((tag, None))

    def handle_endtag(self, tag):
        if tag not in VOID and self.stack:
            self.stack.pop()


def main(root):
    missing, total = [], 0
    pages = sorted(Path(root).glob("Cardano-*.html"))
    for page in pages:
        parser = Exports()
        parser.feed(page.read_text())
        for export in parser.exports:
            total += 1
            if not export["documented"]:
                name = export["names"][0] if export["names"] else "?"
                missing.append(f"{page.name}: {name}")
    if not total:
        sys.exit(f"no export found in {root}: the check saw nothing")
    if missing:
        sys.exit("undocumented exports:\n  " + "\n  ".join(missing))
    print(f"{total} exports documented on {len(pages)} pages")


if __name__ == "__main__":
    main(sys.argv[1])
