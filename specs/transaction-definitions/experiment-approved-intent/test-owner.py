"""Throwaway owners for the experiment. TEST KEYS: derived from public text.

test-owner.py hash NAME...                 key hash of each owner, one per line
test-owner.py sign INTENT.nt SIGNER...     JSON list of CIP-8 approvals

A SIGNER is NAME, or NAME@OTHER: signed by NAME, with OTHER's address in the
header. Signing uses pycardano, which verify-approvals.py does not.
"""

import hashlib
import json
import sys

import cbor2
from nacl.signing import SigningKey
from pycardano import PaymentSigningKey
from pycardano.cip.cip8 import sign

from intent_format import payload


def key(name):
    seed = hashlib.sha256(b"transaction-definitions test owner " + name.encode())
    return PaymentSigningKey(seed.digest())


def key_hash(name):
    return key(name).to_verification_key().hash().payload


def approve(message, signer):
    name, _, other = signer.partition("@")
    approval = sign(message, key(name), attach_cose_key=True)
    if other:
        _, unprotected, body, _ = cbor2.loads(bytes.fromhex(approval["signature"]))
        header = cbor2.dumps({1: -8, "address": b"\x61" + key_hash(other)})
        signed = cbor2.dumps(["Signature1", header, b"", body])
        signature = SigningKey(key(name).payload).sign(signed).signature
        cose = cbor2.dumps([header, unprotected, body, signature])
        approval["signature"] = cose.hex()
    return approval


command, *args = sys.argv[1:]
if command == "hash":
    print("\n".join(key_hash(name).hex() for name in args))
elif command == "sign":
    with open(args[0], "rb") as handle:
        message = payload(handle.read())
    print(json.dumps([approve(message, signer) for signer in args[1:]], indent=1))
else:
    sys.exit(2)
