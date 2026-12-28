"""Takes domains we no longer run off a relay: signing key, landing page,
certificate and main relay mapping. Only ever touches the names it is given.

Reads JSON on stdin: {"off": ["a.com"], "apply": false}. Without apply it only
says what is there. Works on the child relays and on the main relay.
"""
import json
import os
import re
import shutil
import subprocess
import sys

ROOT = os.environ.get("RELAY_ROOT", "")  # only set by the test
NAME = re.compile(r"^[a-z0-9]([a-z0-9-]*[a-z0-9])?(\.[a-z0-9-]+)+$")
KEYS, PAGES = ROOT + "/var/lib/opendkim/keys", ROOT + "/var/www"
CERTS = ROOT + "/etc/letsencrypt/renewal"
SITES = [ROOT + "/etc/nginx/sites-enabled", ROOT + "/etc/nginx/sites-available"]
DKIM = ROOT + "/etc/opendkim/"
MAP = ROOT + "/etc/postfix/relay_by_sender"


def run(*command):
    if ROOT:
        print("would run", *command, file=sys.stderr)
        return
    subprocess.run(command, check=True, capture_output=True, text=True)


def listing(folder):
    return set(os.listdir(folder)) if os.path.isdir(folder) else set()


def lines(path):
    if not os.path.exists(path):
        return []
    with open(path) as f:
        return f.readlines()


def write(path, new):
    """Swap the file in one go, with the same owner and rights."""
    stat = os.stat(path)
    temp = path + ".new"
    with open(temp, "w") as f:
        f.writelines(new)
    os.chown(temp, stat.st_uid, stat.st_gid)
    os.chmod(temp, stat.st_mode)
    os.replace(temp, path)


def signing(line):  # *@a.com node._domainkey.a.com
    return line.split()[0].rpartition("@")[2] if line.split() else ""


def key(line):  # node._domainkey.a.com a.com:node:/var/lib/...
    return line.split()[0].partition("._domainkey.")[2] if line.split() else ""


def mapping(line):  # @a.com smtp:[1.2.3.4]:25
    first = line.split()[0] if line.split() else ""
    return first[1:] if first.startswith("@") else ""


def trusted(old):
    """Each domain has its own marked block. Returns names and the block edges."""
    blocks, start = {}, None
    for i, line in enumerate(old):
        words = line.split()
        if words[:4] == ["#", "BEGIN", "ANSIBLE", "MANAGED"] and len(words) == 6:
            start = (words[5], i)
        elif words[:4] == ["#", "END", "ANSIBLE", "MANAGED"] and start:
            if words[-1] == start[0]:
                blocks[start[0]] = (start[1], i)
            start = None
    return blocks


def main():
    order = json.load(sys.stdin)
    off = {d for d in order["off"] if NAME.match(d)}
    if len(off) != len(set(order["off"])):
        sys.exit("a name in the list is not a plain domain name")

    tables = {DKIM + "SigningTable": signing, DKIM + "KeyTable": key, MAP: mapping}
    held = {path: lines(path) for path in tables}
    hosts = lines(DKIM + "TrustedHosts")
    blocks = trusted(hosts)
    found = {
        "keys": listing(KEYS) & off,
        "signing": {signing(l) for l in held[DKIM + "SigningTable"]} & off,
        "key_table": {key(l) for l in held[DKIM + "KeyTable"]} & off,
        "trusted": set(blocks) & off,
        "sites": set().union(*(listing(s) for s in SITES)) & off,
        "pages": listing(PAGES) & off,
        "certs": {n[:-5] for n in listing(CERTS) if n.endswith(".conf")} & off,
        "mapping": {mapping(l) for l in held[MAP]} & off,
    }
    names = sorted(set().union(*found.values()))
    kept = {
        "signing": len([l for l in held[DKIM + "SigningTable"] if signing(l) and signing(l) not in off]),
        "mapping": len([l for l in held[MAP] if mapping(l) and mapping(l) not in off]),
        "sites": len(listing(SITES[1]) - off),
    }
    print(json.dumps({"found": {k: len(v) for k, v in found.items()}, "names": names, "stays": kept}))
    if not order.get("apply") or not names:
        return

    # Mail first. A reload keeps the servers answering, a restart would not.
    for path, name_of in tables.items():
        new = [l for l in held[path] if name_of(l) not in off]
        if len(new) != len(held[path]):
            write(path, new)
    if found["trusted"]:
        gone = {i for d in found["trusted"] for i in range(blocks[d][0], blocks[d][1] + 1)}
        write(DKIM + "TrustedHosts", [l for i, l in enumerate(hosts) if i not in gone])
    if found["mapping"]:
        run("postmap", MAP)
        run("systemctl", "reload", "postfix")
    if found["signing"] or found["key_table"] or found["trusted"]:
        run("systemctl", "reload-or-restart", "opendkim")
    for d in found["keys"]:
        shutil.rmtree(f"{KEYS}/{d}")

    # Then the pages
    for folder in SITES:
        for d in listing(folder) & off:
            os.remove(f"{folder}/{d}")
    if found["sites"] or found["pages"] or found["certs"]:
        run("nginx", "-t")
        run("systemctl", "reload", "nginx")
    for d in found["pages"]:
        shutil.rmtree(f"{PAGES}/{d}")
    for d in found["certs"]:
        run("certbot", "delete", "--cert-name", d, "--non-interactive")


main()
