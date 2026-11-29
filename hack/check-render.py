#!/usr/bin/env python3
"""Assert facts about a rendered chart (read on stdin). Used by hack/validate.sh.

usage: check-render.py ASSERTION... < rendered.yaml

  env:<component>:<VAR>=<value>   the main container of the component's workload sets VAR to value
  noenv:<component>:<VAR>         ... does not set VAR
  secretenv:<component>:<VAR>=<secret>/<key>   ... takes VAR from that Secret key
  mount:<component>=<path>        the main container mounts a volume at path, read-only
  nomount:<component>=<path>      ... does not mount path
  containers:<component>=<a,b>    the workload's containers, by name and in order
  initcontainers:<component>=<a,b>  ... its init containers
  sa:<component>=<name>           the workload runs as that ServiceAccount
  config:<component>~<text>       a ConfigMap of the component holds text (spaces as %20)
  noconfig:<component>~<text>     no ConfigMap of the component holds text
  has:<Kind>:<component>          a resource of that kind and component is rendered
  no:<Kind>:<component>           ... is not rendered
  mem:<component>=<quantity>      the main container requests that much memory
  image:<component>=<reference>   the main container runs exactly this image
  npfrom:<component>=<a,b|*>      the component's NetworkPolicy admits exactly these components
                                  (by podSelector), or anyone (*) when it lists no peers
  requests<=<MiB>                 the memory requests of all workloads (times replicas) stay at or
                                  below MiB; prints the totals either way

<component> is the label app.kubernetes.io/component. The main container is the first one.
"""
import re
import sys
import yaml

UNITS = {"Ki": 1 / 1024, "Mi": 1, "Gi": 1024, "": 1 / (1024 * 1024)}


def mib(q):
    m = re.fullmatch(r"(\d+(?:\.\d+)?)(Ki|Mi|Gi|)", str(q))
    if not m:
        raise SystemExit(f"check-render: cannot read the quantity {q!r}")
    return float(m.group(1)) * UNITS[m.group(2)]


def millicores(q):
    q = str(q)
    return float(q[:-1]) if q.endswith("m") else float(q) * 1000


def component(doc):
    return ((doc.get("metadata") or {}).get("labels") or {}).get("app.kubernetes.io/component")


def main(argv):
    docs = [d for d in yaml.safe_load_all(sys.stdin.read()) if d]
    workloads = {component(d): d for d in docs if d.get("kind") in ("Deployment", "StatefulSet")}

    def main_container(comp):
        if comp not in workloads:
            raise SystemExit(f"check-render: no workload for component {comp!r}")
        return workloads[comp]["spec"]["template"]["spec"]["containers"][0]

    def env_of(comp):
        return {e["name"]: e.get("value") for e in main_container(comp).get("env") or []}

    errors = []
    for a in argv:
        kind, _, rest = a.partition(":")
        if kind == "env":
            comp, _, assign = rest.partition(":")
            var, _, want = assign.partition("=")
            got = env_of(comp).get(var)
            if got != want:
                errors.append(f"{comp} {var}: want {want!r}, got {got!r}")
        elif kind == "noenv":
            comp, _, var = rest.partition(":")
            if var in env_of(comp):
                errors.append(f"{comp} sets {var}, but it must not")
        elif kind == "secretenv":
            comp, _, assign = rest.partition(":")
            var, _, want = assign.partition("=")
            envs = {e["name"]: e for e in main_container(comp).get("env") or []}
            ref = ((envs.get(var) or {}).get("valueFrom") or {}).get("secretKeyRef") or {}
            got = f"{ref.get('name')}/{ref.get('key')}" if ref else None
            if got != want:
                errors.append(f"{comp} {var}: want the Secret key {want!r}, got {got!r}")
        elif kind == "mount":
            comp, _, path = rest.partition("=")
            mounts = [m for m in main_container(comp).get("volumeMounts") or [] if m.get("mountPath") == path]
            if not mounts or not mounts[0].get("readOnly"):
                errors.append(f"{comp} has no read-only mount at {path!r}")
        elif kind == "nomount":
            comp, _, path = rest.partition("=")
            if any(m.get("mountPath") == path for m in main_container(comp).get("volumeMounts") or []):
                errors.append(f"{comp} mounts {path!r}")
        elif kind in ("config", "noconfig"):
            comp, _, text = rest.partition("~")
            text = text.replace("%20", " ")
            found = any(text in v for d in docs if d.get("kind") == "ConfigMap" and component(d) == comp
                        for v in (d.get("data") or {}).values())
            if found != (kind == "config"):
                errors.append(f"{'no' if kind == 'config' else 'a'} ConfigMap of {comp!r} holds {text!r}")
        elif kind in ("containers", "initcontainers", "sa"):
            comp, _, want = rest.partition("=")
            if comp not in workloads:
                raise SystemExit(f"check-render: no workload for component {comp!r}")
            pod = workloads[comp]["spec"]["template"]["spec"]
            if kind == "sa":
                got = pod.get("serviceAccountName", "")
            else:
                got = ",".join(c["name"] for c in pod.get(kind.replace("initc", "initC")) or [])
            if got != want:
                errors.append(f"{comp} {kind}: want {want!r}, got {got!r}")
        elif kind in ("has", "no"):
            k, _, comp = rest.partition(":")
            found = any(d.get("kind") == k and component(d) == comp for d in docs)
            if found != (kind == "has"):
                errors.append(f"{k} of component {comp!r} is {'missing' if kind == 'has' else 'rendered'}")
        elif kind == "image":
            comp, _, want = rest.partition("=")
            got = main_container(comp).get("image")
            if got != want:
                errors.append(f"{comp} image: want {want!r}, got {got!r}")
        elif kind == "npfrom":
            comp, _, want = rest.partition("=")
            pols = [d for d in docs if d.get("kind") == "NetworkPolicy" and component(d) == comp]
            if not pols:
                errors.append(f"no NetworkPolicy for component {comp!r}")
                continue
            peers = []
            for rule in pols[0]["spec"].get("ingress") or []:
                for peer in rule.get("from") or []:
                    labels = (peer.get("podSelector") or {}).get("matchLabels") or {}
                    peers.append(labels.get("app.kubernetes.io/component", "other"))
            got = ",".join(sorted(peers)) or "*"
            if got != ",".join(sorted(want.split(","))):
                errors.append(f"{comp} NetworkPolicy admits {got!r}, want {want!r}")
        elif kind == "mem":
            comp, _, want = rest.partition("=")
            got = ((main_container(comp).get("resources") or {}).get("requests") or {}).get("memory")
            if got != want:
                errors.append(f"{comp} memory request: want {want!r}, got {got!r}")
        elif a.startswith("requests<="):
            limit = float(a.split("<=", 1)[1])
            mem = cpu = 0.0
            for d in workloads.values():
                replicas = d["spec"].get("replicas", 1)
                for c in d["spec"]["template"]["spec"]["containers"]:
                    req = (c.get("resources") or {}).get("requests") or {}
                    mem += replicas * mib(req.get("memory", "0"))
                    cpu += replicas * millicores(req.get("cpu", "0"))
            print(f"   requests: memory {mem:.0f}Mi, cpu {cpu:.0f}m")
            if mem > limit:
                errors.append(f"memory requests {mem:.0f}Mi exceed {limit:.0f}Mi")
        else:
            raise SystemExit(f"check-render: unknown assertion {a!r}")

    for e in errors:
        print("check-render:", e, file=sys.stderr)
    return 1 if errors else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
