"""Signs Flutterman messages after checking them. Python 3.8+, needs `cryptography`."""

import base64
import json

from cryptography.hazmat.primitives import hashes, serialization
from cryptography.hazmat.primitives.asymmetric import padding


def sign_flutterman(message, *, origin, private_key,
                    allowed_calls=("printers.list", "print"), allowed_hashes=None):
    """Return the base64 signature, or None when the message must be refused.

    message:        the raw request body, as bytes
    origin:         this web app, e.g. "https://app.example.com" (no trailing slash)
    private_key:    PEM bytes
    allowed_hashes: optional, lowercase SHA-256 of the documents this user may print
    """
    try:
        prefix, kind, text = message.decode("utf-8").split("\n")
        payload = json.loads(text)
    except (AttributeError, ValueError):
        return None
    if prefix != "FLUTTERMAN-V1" or not isinstance(payload, dict):
        return None

    if kind == "AUTH":
        if not origin or payload.get("origin") != origin:
            return None
    elif kind == "CALL":
        if payload.get("call") not in tuple(allowed_calls):
            return None
        if allowed_hashes is not None:
            digests = payload.get("attachments") or []
            if not isinstance(digests, list) or any(d not in allowed_hashes for d in digests):
                return None
    else:
        return None

    key = serialization.load_pem_private_key(private_key, password=None)
    return base64.b64encode(key.sign(message, padding.PKCS1v15(), hashes.SHA256())).decode()
