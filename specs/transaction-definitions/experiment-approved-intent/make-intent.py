"""make-intent.py INTENT.ttl RULES_DIR CONTEXT_DIR NETWORK > intent.nt

Turns a hand-written intent into the form owners approve: names its payments
and adds the network and the identities of the rules (K) and context (C).
"""

import sys

from rdflib import BNode, Graph, Literal, URIRef
from rdflib.namespace import RDF

from intent_format import INT, canonical, identity

source, rules, context, network = sys.argv[1:]
graph = Graph().parse(source, format="turtle")
nodes = sorted(
    {t for triple in graph for t in triple if isinstance(t, BNode)},
    key=lambda b: sorted((str(p), str(o)) for p, o in graph.predicate_objects(b)),
)
names = {b: URIRef(f"{INT}payment-{i}") for i, b in enumerate(nodes, 1)}
result = Graph()
for triple in graph:
    result.add(tuple(names.get(t, t) for t in triple))
(intent,) = graph.subjects(RDF.type, URIRef(INT + "Disburse"))
for name, value in [
    ("network", network),
    ("rules", identity(rules)),
    ("context", identity(context)),
]:
    result.add((intent, URIRef(INT + name), Literal(value)))
sys.stdout.buffer.write(canonical(result))
