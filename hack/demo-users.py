#!/usr/bin/env python3
"""The demo accounts of local.demoUsers: write or check charts/cenodia/files/demo-users.json.

The realm's password policy asks for 12 characters and Keycloak applies it to a plain password in
a realm import, so the short demo passwords are imported as hashes (Keycloak's own export format,
PBKDF2-HMAC-SHA512). The passwords are public either way: the accounts exist in local mode only.

usage: demo-users.py           check that the file holds exactly these accounts and passwords
       demo-users.py --write   write the file with fresh salts
"""
import base64
import hashlib
import json
import os
import pathlib
import sys

FILE = pathlib.Path(__file__).resolve().parent.parent / "charts/cenodia/files/demo-users.json"
ALGORITHM, ITERATIONS, KEY_BYTES = "pbkdf2-sha512", 210000, 64
# username, password, last name, group (the group maps to the gateway role)
USERS = [
    ("admin", "adminpass", "Admin", "/cenodia-owners"),
    ("user", "userpass", "User", "/cenodia-users"),
]


def digest(password, salt):
    return hashlib.pbkdf2_hmac("sha512", password.encode(), salt, ITERATIONS, dklen=KEY_BYTES)


def user(username, password, last_name, group, salt):
    secret = {"value": base64.b64encode(digest(password, salt)).decode(),
              "salt": base64.b64encode(salt).decode(), "additionalParameters": {}}
    data = {"hashIterations": ITERATIONS, "algorithm": ALGORITHM, "additionalParameters": {}}
    return {
        "username": username, "enabled": True, "emailVerified": True,
        "email": f"{username}@cenodia.local", "firstName": "Demo", "lastName": last_name,
        "groups": [group],
        "credentials": [{"type": "password", "secretData": json.dumps(secret),
                         "credentialData": json.dumps(data)}],
    }


def main(argv):
    if argv[1:] == ["--write"]:
        users = [user(*u, salt=os.urandom(16)) for u in USERS]
        FILE.write_text(json.dumps(users, indent=2) + "\n", encoding="utf-8")
        print(f"wrote {FILE}")
        return 0
    if argv[1:]:
        print(__doc__, file=sys.stderr)
        return 2
    have = json.loads(FILE.read_text(encoding="utf-8"))
    salts = [base64.b64decode(json.loads(h["credentials"][0]["secretData"])["salt"]) for h in have]
    want = [user(*u, salt=s) for u, s in zip(USERS, salts)]
    if have != want:
        print(f"{FILE} does not match the demo accounts in {__file__}: run it with --write", file=sys.stderr)
        return 1
    print("demo-users.json matches: " + ", ".join(f"{u[0]} / {u[1]}" for u in USERS))
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
