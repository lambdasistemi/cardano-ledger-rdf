"""make-fixtures.py TREASURY_TRANSACTIONS

Writes the fixtures beside this file. TREASURY_TRANSACTIONS is
transactions/2026 of the amaru-treasury-tx repository.

The transactions are two mainnet disbursements with one change: the four
treasury owners' keys are test keys, in the required signers and in the
owners' datum, so that approvals can be made here. The transaction holding
that datum gets a new id, and so do the transactions that refer to it.
Everything else is as on chain. Signatures are made with pycardano; cq-rdf
does not use it. Run with the Python of
specs/transaction-definitions/experiment-approved-intent/run.sh.
"""

import hashlib
import io
import json
import pathlib
import shutil
import sys

import cbor2

here = pathlib.Path(__file__).resolve().parent
specs = here.parents[3] / "specs" / "transaction-definitions"
sys.path.insert(0, str(specs / "experiment-approved-intent"))
sys.dont_write_bytecode = True

from intent_format import INT, canonical, identity, payload  # noqa: E402
from pycardano import PaymentSigningKey  # noqa: E402
from pycardano.cip.cip8 import sign  # noqa: E402
from rdflib import BNode, Graph, Literal, URIRef  # noqa: E402
from rdflib.namespace import RDF  # noqa: E402

OWNERS = {
    "a": "7095faf3d48d582fbae8b3f2e726670d7a35e2400c783d992bbdeffb",
    "b": "f3ab64b0f97dcf0f91232754603283df5d75a1201337432c04d23e2e",
    "c": "8bd03209d227956aaf9670751e0aa2057b51c1537a43f155b24fb1c1",
    "d": "97e0f6d6c86dbebf15cc8fdf0981f939b2f2b70928a46511edd49df2",
}
SCOPES = "11ace24a7b0caad4a68a38ef2fff18185dc9ea604e84425dab487cae94e4cf54"
CASES = {
    "contingency": (
        "contingency/18d57a4f104df4cc776104ce626958e2110122392e4c4c7671edc8861b48452e",
        "experiment-contingency",
        ["a", "b", "c", "d", "stranger"],
    ),
    "usdm": (
        "network_compliance/4f64f292d2b8d74f9bade3bdcafb92302b79b6589208147c995e55057b7696b4",
        "experiment-disburse",
        ["b", "c", "d"],
    ),
}


def key(name):
    seed = hashlib.sha256(b"transaction-definitions test owner " + name.encode())
    return PaymentSigningKey(seed.digest())


def key_hash(name):
    return key(name).to_verification_key().hash().payload


def read_tx(path):
    data = path.read_bytes()
    try:
        return bytes.fromhex(data.decode().strip())
    except ValueError:
        return data


def tx_id(tx):
    stream = io.BytesIO(tx)
    stream.read(1)
    cbor2.CBORDecoder(stream).decode()
    return hashlib.blake2b(tx[1 : stream.tell()], digest_size=32).hexdigest()


def with_test_owners(tx):
    # 581c: a 28-byte string on its own, not the hash inside an address
    for name, owner in OWNERS.items():
        tx = tx.replace(bytes.fromhex("581c" + owner), b"\x58\x1c" + key_hash(name))
    return tx


def write_hex(path, tx):
    path.write_text(tx.hex() + "\n")


def approvals(intent, names, directory):
    directory.mkdir()
    for name in names:
        approval = sign(payload(intent), key(name), attach_cose_key=True)
        (directory / f"{name}.json").write_text(json.dumps(approval, indent=1) + "\n")


def approved_form(source):
    """The hand-written intent of an experiment, in the form owners sign."""
    graph = Graph().parse(source, format="turtle")
    (payment,) = {s for s in graph.subjects() if isinstance(s, BNode)}
    named = Graph()
    for triple in graph:
        named.add(
            tuple(URIRef(INT + "payment-1") if t == payment else t for t in triple)
        )
    (intent,) = named.subjects(RDF.type, URIRef(INT + "Disburse"))
    for name, value in [
        ("network", "mainnet"),
        ("rules", identity(here / "definition")),
        ("context", identity(here / "context")),
    ]:
        named.add((intent, URIRef(INT + name), Literal(value)))
    return canonical(named)


treasury = pathlib.Path(sys.argv[1])
scopes = with_test_owners(
    read_tx(treasury / CASES["contingency"][0] / "inputs" / f"{SCOPES}.cbor")
)
new_scopes = tx_id(scopes)

context = (specs / "experiment-disburse" / "context.ttl").read_text()
context = context[context.index("@prefix") :].replace(SCOPES, new_scopes)
context = "\n".join(l for l in context.splitlines() if "ctx:output" not in l) + "\n"
(here / "context" / "context.ttl").write_text(
    "# Facts about the 2026 Amaru treasury, with the test owners' scopes UTxO:\n"
    "# see experiment-disburse/context.ttl for where they come from.\n" + context
)

for case, (directory, experiment, signers) in CASES.items():
    source = treasury / directory
    target = here / case
    shutil.rmtree(target, ignore_errors=True)
    (target / "producers").mkdir(parents=True)
    old_id = source.name
    tx = read_tx(source / "tx.cbor")
    assert tx_id(tx) == old_id
    tx = with_test_owners(tx).replace(bytes.fromhex(SCOPES), bytes.fromhex(new_scopes))
    write_hex(target / "tx.hex", tx)
    for producer in sorted((source / "inputs").glob("*.cbor")):
        if producer.stem == SCOPES:
            write_hex(target / "producers" / f"{new_scopes}.hex", scopes)
        else:
            assert tx_id(read_tx(producer)) == producer.stem
            write_hex(target / "producers" / f"{producer.stem}.hex", read_tx(producer))
    witness = (specs / experiment / "witness.ttl").read_text()
    witness = witness.replace(old_id, tx_id(tx)).replace(SCOPES, new_scopes)
    for name, owner in OWNERS.items():
        witness = witness.replace(owner, key_hash(name).hex())
    (target / "witness.ttl").write_text(witness)
    intent = approved_form(specs / experiment / "intent.ttl")
    (target / "intent.nt").write_bytes(intent)
    approvals(intent, signers, target / "approvals")
