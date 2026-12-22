"""verify-approvals.py INTENT.nt APPROVALS.json RULES_DIR CONTEXT_DIR NETWORK

The step outside the rule engine (decision 12). Checks that the intent is
canonical, names this network and these rules and context, and that every
approval is a valid CIP-8 signature (as CIP-30 signData returns it) over this
intent. Prints one fact per approving key:

    <intent> apr:approvedBy "<key hash>" .

Whether those keys are enough is for the rules to decide.
Exit 0: facts printed; 3: refused; anything else: unusable input or a crash
(Python itself exits 1 when it cannot start the script, so 1 is no refusal).
"""

import hashlib
import json
import sys
import traceback

import cbor2
from nacl.exceptions import BadSignatureError
from nacl.signing import VerifyKey
from rdflib import Literal, URIRef
from rdflib.namespace import RDF

from intent_format import INT, identity, parse_canonical, payload

APPROVED_BY = "https://example.test/approval#approvedBy"
NETWORK_ID = {"mainnet": 1, "preprod": 0, "preview": 0}


class Refused(Exception):
    pass


def require(condition, message):
    if not condition:
        raise Refused(message)


def approving_key(approval, message, network):
    """The key hash that made this approval, or Refused."""
    try:
        protected, unprotected, body, signature = cbor2.loads(
            bytes.fromhex(approval["signature"])
        )
        header = cbor2.loads(protected)
        cose_key = cbor2.loads(bytes.fromhex(approval["key"]))
        address = header["address"]
        public = cose_key[-2]
        algorithm = header[1]
        kind = (cose_key[1], cose_key[-1])
        hashed = unprotected.get("hashed", False)
    except Exception as error:
        raise Refused(f"malformed approval: {error!r}") from error
    require(algorithm == -8 and kind == (1, 6), "approval is not Ed25519")
    require(hashed is False, "approval signs a hashed payload")
    require(body == message.encode(), "approval is for another intent")
    signed = cbor2.dumps(["Signature1", protected, b"", body])
    try:
        VerifyKey(public).verify(signed, signature)
    except (BadSignatureError, ValueError, TypeError) as error:
        raise Refused("approval signature is invalid") from error
    owner = hashlib.blake2b(public, digest_size=28).digest()
    # Payment-key addresses only: types 0, 2, 4 and 6.
    require(address[0] >> 4 in (0, 2, 4, 6), "approval address has no payment key")
    require(address[0] & 15 == NETWORK_ID[network], "approval address: other network")
    require(address[1:29] == owner, "approval address does not belong to the key")
    return owner.hex()


def main(intent_file, approvals_file, rules, context, network):
    with open(intent_file, "rb") as handle:
        data = handle.read()
    try:
        graph = parse_canonical(data)
    except Exception as error:
        raise Refused(str(error)) from error
    subjects = list(graph.subjects(RDF.type, URIRef(INT + "Disburse")))
    require(len(subjects) == 1, "not exactly one intent")
    for name, value in [
        ("network", network),
        ("rules", identity(rules)),
        ("context", identity(context)),
    ]:
        stated = list(graph.objects(subjects[0], URIRef(INT + name)))
        require(stated == [Literal(value)], f"the intent was approved for other {name}")
    with open(approvals_file, encoding="utf-8") as handle:
        approvals = json.load(handle)
    message = payload(data)
    for owner in sorted({approving_key(a, message, network) for a in approvals}):
        print(f'<{subjects[0]}> <{APPROVED_BY}> "{owner}" .')


try:
    main(*sys.argv[1:])
except Refused as refusal:
    print(refusal, file=sys.stderr)
    sys.exit(3)
except Exception:
    traceback.print_exc()
    sys.exit(2)
