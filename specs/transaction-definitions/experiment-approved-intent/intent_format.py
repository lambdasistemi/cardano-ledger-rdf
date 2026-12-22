"""Byte form of an approved intent, shared by its author, signers and verifier.

An intent is a file of N-Triples: no blank nodes, no comments, one triple per
line, lines sorted by their UTF-8 bytes, no duplicates, final newline. Without
blank nodes this fixes the bytes completely. Owners sign PAYLOAD_PREFIX
followed by the sha256 of those bytes.
"""

import hashlib
import pathlib

from rdflib import BNode, Graph
from rdflib.plugins.serializers.nt import _nt_row

INT = "https://example.test/intent#"
PAYLOAD_PREFIX = "cardano-transaction-intent-approval:v1:"


def canonical(graph):
    """The canonical bytes of an intent graph; ValueError on a blank node."""
    for triple in graph:
        if any(isinstance(term, BNode) for term in triple):
            raise ValueError("the intent contains a blank node")
    rows = {_nt_row(t).strip().encode() for t in graph}
    return b"".join(row + b"\n" for row in sorted(rows))


def parse_canonical(data):
    """The graph of an intent file; ValueError unless its bytes are canonical."""
    graph = Graph().parse(data=data.decode(), format="nt")
    if canonical(graph) != data:
        raise ValueError("the intent is not in canonical form")
    return graph


def payload(data):
    """The text an owner signs to approve the intent with these bytes."""
    return PAYLOAD_PREFIX + "sha256:" + hashlib.sha256(data).hexdigest()


def identity(directory):
    """Identity of a directory, as docs/rule-set-package.md defines it."""
    root = pathlib.Path(directory)
    files = {
        str(f.relative_to(root)).encode(): f.read_bytes()
        for f in root.rglob("*")
        if f.is_file()
    }
    listing = b"".join(
        hashlib.sha256(files[name]).hexdigest().encode() + b"  " + name + b"\n"
        for name in sorted(files)
    )
    return "sha256:" + hashlib.sha256(listing).hexdigest()
