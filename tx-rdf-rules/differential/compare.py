"""Differential check: Jena and tx-rdf-rules over corpus shapes x graphs.

For every (shape file, data graph) pair the rows (shape, focus, value,
severity, message) Jena reports are compared, as multisets, with the rows
taken from the library's report value. Jena's report is reduced to rows
with rdflib, which shares no code with the library.

Blank-node labels are not stable across parsers, so a pair whose graph
holds blank nodes is compared twice. First as written: the two row sets are
each relabelled consistently, from how their rows use the labels, so two
distinct nodes never compare equal. Then with identity fixed by the data
graph: Jena reads the graph with each blank node replaced by an IRI named
after the library's label for it, and the library's labels are mapped the
same way, so a result naming the wrong node is a difference.

Two smaller legs use the same reducer: the library's rendered report must
read back as the same rows, and the library's Turtle reader must read the
corpus and the emitter's golden graphs as the graphs rdflib reads.
"""

import argparse
import hashlib
import json
import logging
import re
import subprocess
import sys
import tempfile
from collections import Counter
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

import rdflib
from rdflib.compare import isomorphic

# Lexical forms are part of what is compared: "01" is not "1".
rdflib.NORMALIZE_LITERALS = False
# rdflib logs a traceback for an ill-formed literal; the corpus has one on
# purpose.
logging.getLogger("rdflib.term").setLevel(logging.CRITICAL)

SH = rdflib.Namespace("http://www.w3.org/ns/shacl#")
XSD_STRING = "http://www.w3.org/2001/XMLSchema#string"
SKOLEM = "urn:skolem:"
LANG_STRING = "http://www.w3.org/1999/02/22-rdf-syntax-ns#langString"
BLANK_IN_MESSAGE = re.compile(r"_:[A-Za-z0-9_.\-]*[A-Za-z0-9_\-]")


class Failure(Exception):
    pass


def run(command):
    done = subprocess.run(command, capture_output=True, check=False)
    if done.returncode != 0:
        raise Failure(
            f"{' '.join(map(str, command))} exited {done.returncode}:\n"
            f"{done.stderr.decode(errors='replace')}"
        )
    return done.stdout.decode()


def term(node):
    """An rdflib term in the shape the library driver prints."""
    if node is None:
        return None
    if isinstance(node, rdflib.URIRef):
        return ("iri", str(node))
    if isinstance(node, rdflib.BNode):
        return ("bnode", str(node))
    if node.language:
        return ("literal", str(node), LANG_STRING, node.language.lower())
    return ("literal", str(node), str(node.datatype or XSD_STRING), None)


def report_rows(report, syntax="turtle"):
    graph = rdflib.Graph()
    graph.parse(data=report, format=syntax)
    reports = list(graph.subjects(rdflib.RDF.type, SH.ValidationReport))
    if len(reports) != 1:
        raise Failure(f"expected one validation report, got:\n{report}")
    rows = []
    for result in graph.objects(reports[0], SH.result):
        severity = str(graph.value(result, SH.resultSeverity))
        rows.append(
            (
                term(graph.value(result, SH.sourceShape)),
                term(graph.value(result, SH.focusNode)),
                term(graph.value(result, SH.value)),
                severity.removeprefix(str(SH)),
                str(graph.value(result, SH.resultMessage)),
            )
        )
    conforms = str(graph.value(reports[0], SH.conforms))
    if conforms != ("false" if rows else "true"):
        raise Failure(f"sh:conforms {conforms} with {len(rows)} results")
    return rows


def normalize(rows):
    """The rows as a multiset, blank nodes relabelled consistently.

    A label is replaced by one that depends only on the rows it occurs in,
    refined until distinct uses have distinct labels. Labels inside messages
    are written alike here: Jena's differ from those of its report.
    """
    rows = [
        (*row[:4], BLANK_IN_MESSAGE.sub("_:b", row[4])) for row in rows
    ]

    def labels(row):
        return {node[1] for node in row[:3] if node and node[0] == "bnode"}

    blanks = sorted(set().union(*map(labels, rows))) if rows else []
    colour = dict.fromkeys(blanks, "")

    def seen_by(row, me):
        def mark(node):
            if node and node[0] == "bnode":
                return ("self",) if node[1] == me else colour[node[1]]
            return node

        return json.dumps([*map(mark, row[:3]), *row[3:]])

    for _ in blanks:
        colour = {
            blank: hashlib.sha256(
                json.dumps(
                    [
                        colour[blank],
                        sorted(
                            seen_by(row, blank)
                            for row in rows
                            if blank in labels(row)
                        ),
                    ]
                ).encode()
            ).hexdigest()
            for blank in blanks
        }
    name = {
        blank: f"b{index}"
        for index, blank in enumerate(sorted(blanks, key=colour.get))
    }

    def renamed(node):
        if node and node[0] == "bnode":
            return ("bnode", name[node[1]])
        return node

    return Counter((*map(renamed, row[:3]), *row[3:]) for row in rows)


def named(rows):
    """Library rows with each blank node replaced by the IRI of its label."""

    def node(value):
        if value and value[0] == "bnode":
            return ("iri", SKOLEM + value[1])
        return value

    def message(text):
        return BLANK_IN_MESSAGE.sub(
            lambda found: f"<{SKOLEM}{found.group()[2:]}>", text
        )

    return Counter(
        (*map(node, row[:3]), row[3], message(row[4])) for row in rows
    )


def jena_rows(shapes, data, scratch):
    """Jena's rows. Its report is rewritten as N-Triples by Jena itself,
    because rdflib's Turtle parser changes the lexical form of numbers."""
    out = run(["shacl", "validate", "--shapes", shapes, "--data", data])
    scratch.write_text(out)
    lines = run(["riot", "--syntax=turtle", "--output=ntriples", scratch])
    return report_rows(lines, "nt")


def library_rows(rows_exe, shapes, data, report):
    """The rows of the report value, and the rendered report's text."""
    out = run([rows_exe, "rows", shapes, data, report])
    rows = []
    for line in out.splitlines():
        shape, focus, value, severity, message = json.loads(line)
        rows.append(
            (
                tuple(shape),
                tuple(focus),
                None if value is None else tuple(value),
                severity,
                message,
            )
        )
    return rows, Path(report).read_text()


def show(rows):
    lines = [
        f"    {count} x {json.dumps(row)}" for row, count in rows.items()
    ]
    return "\n".join(sorted(lines)) or "    (no rows)"


def disagreement(what, left_name, left, right_name, right):
    return (
        f"DISAGREEMENT {what}\n"
        f"  only {left_name}:\n{show(left - right)}\n"
        f"  only {right_name}:\n{show(right - left)}\n"
        f"  all {left_name}:\n{show(left)}\n"
        f"  all {right_name}:\n{show(right)}"
    )


def compare_pair(rows_exe, shapes, data, identified, what, report):
    """Compare one pair; return (problems, Jena's rows).

    identified is the data graph with its blank nodes named, or None when
    it has none.
    """
    try:
        answer = report.with_suffix(".jena.ttl")
        jena = jena_rows(shapes, data, answer)
        library, rendered = library_rows(rows_exe, shapes, data, report)
        problems = []
        if normalize(jena) != normalize(library):
            problems.append(
                disagreement(
                    what, "jena", normalize(jena), "library", normalize(library)
                )
            )
        if identified:
            exact = Counter(jena_rows(shapes, identified, answer))
            if exact != named(library):
                problems.append(
                    disagreement(
                        f"{what} (blank nodes identified)",
                        "jena",
                        exact,
                        "library",
                        named(library),
                    )
                )
        read_back = report_rows(rendered) if rendered else []
        if normalize(read_back) != normalize(library):
            problems.append(
                disagreement(
                    f"{what} (rendered report)",
                    "rendered",
                    normalize(read_back),
                    "report value",
                    normalize(library),
                )
            )
        return problems, jena
    except Failure as failure:
        return [f"FAILED {what}: {failure}"], []


def library_triples(rows_exe, path):
    """The statements the library's reader reads, terms still encoded."""
    return [
        [tuple(part) for part in json.loads(line)]
        for line in run([rows_exe, "triples", path]).splitlines()
    ]


def rdf_term(encoded, blank):
    """An encoded term as an rdflib term; blank maps a label to a node."""
    kind, *rest = encoded
    if kind == "iri":
        return rdflib.URIRef(rest[0])
    if kind == "bnode":
        return blank(rest[0])
    lexical, datatype, language = rest
    if language:
        return rdflib.Literal(lexical, lang=language)
    if datatype == XSD_STRING:
        return rdflib.Literal(lexical)
    return rdflib.Literal(lexical, datatype=rdflib.URIRef(datatype))


def identified_graph(rows_exe, data, target):
    """Write data with each blank node named by the library's label.

    The labels are the ones the library's rows use; that the library reads
    the graph correctly is checked separately, against rdflib. Returns the
    path written, or None when there is no blank node.
    """
    triples = library_triples(rows_exe, data)
    if not any(part[0] == "bnode" for triple in triples for part in triple):
        return None
    out = rdflib.Graph()
    for triple in triples:
        out.add(
            tuple(
                rdf_term(part, lambda label: rdflib.URIRef(SKOLEM + label))
                for part in triple
            )
        )
    out.serialize(target, format="nt", encoding="utf-8")
    return target


def reader_problem(rows_exe, path):
    """The library's reader against rdflib's, as graphs."""
    try:
        ours = rdflib.Graph()
        blanks = {}
        for triple in library_triples(rows_exe, path):
            ours.add(
                tuple(
                    rdf_term(
                        part,
                        lambda label: blanks.setdefault(label, rdflib.BNode()),
                    )
                    for part in triple
                )
            )

        theirs = rdflib.Graph()
        parsed = rdflib.Graph()
        parsed.parse(path, format="turtle")

        def fold(value):
            # rdflib keeps the case of language tags and marks plain
            # strings apart from xsd:string; RDF does neither.
            if isinstance(value, rdflib.Literal):
                if value.language:
                    return rdflib.Literal(
                        str(value), lang=value.language.lower()
                    )
                if str(value.datatype) == XSD_STRING:
                    return rdflib.Literal(str(value))
            return value

        for triple in parsed:
            theirs.add(tuple(fold(part) for part in triple))

        if not isomorphic(ours, theirs):
            return (
                f"DISAGREEMENT reading {path}: library {len(ours)} statements,"
                f" rdflib {len(theirs)}"
            )
        return None
    except Failure as failure:
        return f"FAILED reading {path}: {failure}"


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--rows", required=True, help="library driver")
    parser.add_argument("--corpus", default="tx-rdf-rules/test/corpus")
    parser.add_argument("--fixtures", default="test/fixtures/tx-graph")
    options = parser.parse_args()

    corpus = Path(options.corpus)
    shapes = sorted((corpus / "shapes").glob("*.shacl.ttl"))
    graphs = sorted((corpus / "graphs").glob("*.ttl"))
    goldens = sorted(Path(options.fixtures).glob("*/expected.ttl"))
    if not shapes or not graphs or not goldens:
        sys.exit(
            f"nothing to compare: {len(shapes)} shapes, {len(graphs)} graphs,"
            f" {len(goldens)} golden graphs"
        )

    with tempfile.TemporaryDirectory() as scratch:
        identified = {
            graph: identified_graph(
                options.rows, graph, Path(scratch) / f"named-{graph.stem}.nt"
            )
            for graph in graphs
        }
        jobs = [
            (s, graph, identified[graph], f"{s.name} x {graph.name}")
            for graph in graphs
            for s in shapes
        ]

        with ThreadPoolExecutor(max_workers=8) as pool:
            outcomes = list(
                pool.map(
                    lambda job: compare_pair(
                        options.rows,
                        *job[1],
                        Path(scratch) / f"report-{job[0]}.ttl",
                    ),
                    enumerate(jobs),
                )
            )
            read = list(
                pool.map(
                    lambda path: reader_problem(options.rows, path),
                    [*shapes, *graphs, *goldens],
                )
            )

    problems = [p for found, _ in outcomes for p in found]
    problems += [p for p in read if p]
    rows = [row for _, found in outcomes for row in found]

    # A run that saw nothing of what it exists to compare proves nothing.
    severities = {row[3] for row in rows}
    if not {"Violation", "Warning", "Info"} <= severities:
        problems.append(f"Jena reported only severities {sorted(severities)}")
    if not any(row[1][0] == "bnode" for row in rows):
        problems.append("no result had a blank-node focus")
    if not any(identified.values()):
        problems.append("no graph had a blank node to identify")

    if problems:
        print("\n\n".join(problems))
        sys.exit(f"{len(problems)} problem(s) over {len(jobs)} pairs")
    print(
        f"agreed on {len(jobs)} pairs, {len(rows)} rows,"
        f" and on {len(read)} documents read"
    )


if __name__ == "__main__":
    main()
