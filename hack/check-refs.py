#!/usr/bin/env python3
"""Check that a rendered chart does not reference Secrets that nobody provides.

Reads the rendered manifests on stdin. Every Secret a pod uses (secretKeyRef, secretRef,
secret volumes, imagePullSecrets) must either be rendered in the same output, with the
referenced key, or be named in one of the values files given on the command line (as an
`existingSecret`, a `secretKeyRef` or an image pull secret): those the user creates.
This is the check that catches a template that silently was not committed.

usage: check-refs.py [--expect-secret NAME]... VALUES_FILE... < rendered.yaml
"""
import sys
import yaml


def walk(node):
    """Yield every dict in a nested structure."""
    if isinstance(node, dict):
        yield node
        for v in node.values():
            yield from walk(v)
    elif isinstance(node, list):
        for v in node:
            yield from walk(v)


def user_provided(values_docs):
    names = set()
    for doc in values_docs:
        for d in walk(doc):
            for key in ("existingSecret",):
                if isinstance(d.get(key), str) and d[key]:
                    names.add(d[key])
            ref = d.get("secretKeyRef")
            if isinstance(ref, dict) and ref.get("name"):
                names.add(ref["name"])
            pulls = d.get("imagePullSecrets")
            if isinstance(pulls, list):
                names.update(p["name"] for p in pulls if isinstance(p, dict) and "name" in p)
    return names


def main(argv):
    expect = []
    files = []
    it = iter(argv)
    for a in it:
        if a == "--expect-secret":
            expect.append(next(it))
        else:
            files.append(a)

    docs = [d for d in yaml.safe_load_all(sys.stdin.read()) if d]
    values_docs = [yaml.safe_load(open(f)) for f in files]
    provided = user_provided(values_docs)

    secrets = {}
    for d in docs:
        if d.get("kind") == "Secret":
            keys = set((d.get("data") or {}).keys()) | set((d.get("stringData") or {}).keys())
            secrets[d["metadata"]["name"]] = keys

    errors = []
    for name in expect:
        if name not in secrets:
            errors.append(f"expected Secret {name!r} is not rendered")

    def check(owner, name, key=None):
        if name in secrets:
            if key and key not in secrets[name]:
                errors.append(f"{owner}: Secret {name!r} is rendered without the key {key!r}")
        elif name not in provided:
            errors.append(f"{owner}: Secret {name!r} is neither rendered nor provided by the values")

    for d in docs:
        if d.get("kind") not in ("Deployment", "StatefulSet"):
            continue
        owner = f"{d['kind']}/{d['metadata']['name']}"
        spec = d["spec"]["template"]["spec"]
        for pod in spec.get("imagePullSecrets") or []:
            check(owner, pod["name"])
        for vol in spec.get("volumes") or []:
            if "secret" in vol:
                check(owner, vol["secret"]["secretName"])
        for c in (spec.get("containers") or []) + (spec.get("initContainers") or []):
            for env in c.get("env") or []:
                ref = (env.get("valueFrom") or {}).get("secretKeyRef")
                if ref:
                    check(f"{owner}/{c['name']}", ref["name"], ref.get("key"))
            for src in c.get("envFrom") or []:
                if "secretRef" in src:
                    check(f"{owner}/{c['name']}", src["secretRef"]["name"])

    for e in errors:
        print("check-refs:", e, file=sys.stderr)
    return 1 if errors else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
