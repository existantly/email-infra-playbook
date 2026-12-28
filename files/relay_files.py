"""Sets up many domains on a relay in one run. Reads JSON on stdin:

{"keys":   {"a.com": "<private key>"},      signing keys, on a child relay
 "parent": "1.2.3.4",                       the relay that sends to this one
 "routes": {"a.com": "[1.2.3.4]:25"},       where the main relay sends a domain
 "pages":  {"a.com": {"url": "https://x.com", "company": "X"}},  {} = blank page
 "index": "...", "vhost": "..."}            the templates for the pages

Prints RESULT <base64 of {"a.com": "ok" or what went wrong}> END
One bad domain never keeps the others from being set up.
"""
import base64
import grp
import html
import json
import os
import pwd
import re
import subprocess
import sys

ROOT = os.environ.get("RELAY_ROOT", "")  # only set by the test
NAME = re.compile(r"^[a-z0-9]([a-z0-9-]*[a-z0-9])?(\.[a-z0-9-]+)+$")
KEYS, DKIM = ROOT + "/var/lib/opendkim/keys", ROOT + "/etc/opendkim/"
MAP = ROOT + "/etc/postfix/relay_by_sender"
WWW, LIVE = ROOT + "/var/www", ROOT + "/etc/letsencrypt/live"
AVAILABLE, ENABLED = ROOT + "/etc/nginx/sites-available", ROOT + "/etc/nginx/sites-enabled"
BLANK = '<!DOCTYPE html><html lang="en"><head><meta charset="utf-8"><title></title></head><body></body></html>'


def run(*command):
    if ROOT:
        command = (os.environ["RELAY_FAKE"], *command)
    done = subprocess.run(command, capture_output=True, text=True)
    if done.returncode:
        raise RuntimeError((done.stderr or done.stdout).strip()[-300:] or f"{command[0]} failed")


def owner(path, user):
    if not ROOT:
        os.chown(path, pwd.getpwnam(user).pw_uid, grp.getgrnam(user).gr_gid)


def read(path):
    if not os.path.exists(path):
        return []
    with open(path) as f:
        return f.read().splitlines()


def write(path, text, mode=0o644, user=None):
    """Swaps the file in one go, so nothing ever reads half of it."""
    temp = path + ".new"
    with open(temp, "w") as f:
        f.write(text)
    if os.path.exists(path):
        old = os.stat(path)
        os.chown(temp, old.st_uid, old.st_gid)
        mode = old.st_mode & 0o777
    elif user:
        owner(temp, user)
    os.chmod(temp, mode)
    os.replace(temp, path)


def put_lines(path, wanted, name_of):
    """Exactly one line for each wanted domain. Every other line stays."""
    old = read(path)
    new, seen = [], set()
    for line in old:
        name = name_of(line)
        if name not in wanted:
            new.append(line)
        elif name not in seen:
            seen.add(name)
            new.append(wanted[name])
    new += [line for name, line in wanted.items() if name not in seen]
    if new != old:
        write(path, "\n".join(new) + "\n")
    return new != old


def first(line):
    return line.split()[0] if line.split() else ""


def set_keys(keys, parent, result):
    if not (os.path.exists(DKIM + "KeyTable") and os.path.exists(DKIM + "SigningTable")):
        for d in keys:
            result[d] = "relay is new"
        return
    for d, key in keys.items():
        os.makedirs(f"{KEYS}/{d}", mode=0o700, exist_ok=True)
        owner(f"{KEYS}/{d}", "opendkim")
        write(f"{KEYS}/{d}/node.private", key, 0o600, "opendkim")
    put_lines(
        DKIM + "KeyTable",
        {d: f"node._domainkey.{d} {d}:node:/var/lib/opendkim/keys/{d}/node.private" for d in keys},
        lambda l: first(l).partition("._domainkey.")[2],
    )
    put_lines(
        DKIM + "SigningTable",
        {d: f"*@{d} node._domainkey.{d}" for d in keys},
        lambda l: first(l).rpartition("@")[2],
    )
    hosts = read(DKIM + "TrustedHosts")
    added = [ip for ip in ("127.0.0.1", "::1", parent) if ip and ip not in hosts]
    for d in keys:
        if f"# BEGIN ANSIBLE MANAGED BLOCK {d}" not in hosts:
            added += [f"# BEGIN ANSIBLE MANAGED BLOCK {d}", d, f"*.{d}", f"# END ANSIBLE MANAGED BLOCK {d}"]
    if added:
        write(DKIM + "TrustedHosts", "\n".join(hosts + added) + "\n")
    run("systemctl", "reload-or-restart", "opendkim")
    for d in keys:
        result[d] = "ok"


def set_routes(routes, result):
    changed = put_lines(
        MAP,
        {d: f"@{d}\t{to}" for d, to in routes.items()},
        lambda l: first(l)[1:] if first(l).startswith("@") else "",
    )
    if changed or not os.path.exists(MAP + ".db"):
        run("postmap", MAP)
        run("systemctl", "reload", "postfix")
    for d in routes:
        result[d] = "ok"


def set_pages(pages, index, vhost, result):
    if not os.path.isdir(AVAILABLE):  # no web server on it yet
        for d in pages:
            result[d] = "relay is new"
        return
    todo = {}
    for d, page in pages.items():
        has_page = os.path.exists(f"{WWW}/{d}/index.html")
        has_cert = os.path.exists(f"{LIVE}/{d}/fullchain.pem")
        if not page and has_page and has_cert:
            result[d] = "ok"  # a blank page never replaces a real one
            continue
        if page:
            url = page["url"].replace('"', "%22").replace("<", "%3C").replace(">", "%3E")
            text = index.replace("DESTINATION_URL", url)
            text = text.replace("COMPANY_NAME", html.escape(page.get("company") or "", quote=False))
        else:
            text = BLANK
        os.makedirs(f"{WWW}/{d}", mode=0o755, exist_ok=True)
        owner(f"{WWW}/{d}", "www-data")
        final = vhost.replace("TEMPLATE_DOMAIN", d)
        up = os.path.lexists(f"{ENABLED}/{d}") and "\n".join(read(f"{AVAILABLE}/{d}")) == final.rstrip("\n")
        todo[d] = (final, has_cert, up)
        if page or not has_page:
            write(f"{WWW}/{d}/index.html", text, user="www-data")
        if has_cert and up:
            result[d] = "ok"  # only the page changed, nothing to reload

    todo = {d: v for d, v in todo.items() if d not in result}
    if not todo:
        return

    def enable(d, text):
        write(f"{AVAILABLE}/{d}", text)
        if not os.path.lexists(f"{ENABLED}/{d}"):
            os.symlink(f"/etc/nginx/sites-available/{d}", f"{ENABLED}/{d}")

    def disable(d):
        for folder in (ENABLED, AVAILABLE):
            if os.path.lexists(f"{folder}/{d}"):
                os.remove(f"{folder}/{d}")

    # Plain page first, Let's Encrypt looks at it before it gives a certificate
    new = [d for d, (_, has_cert, _) in todo.items() if not has_cert]
    for d in new:
        enable(d, f"server {{\n    listen 80;\n    server_name {d};\n    root /var/www/{d};\n"
                  "    location /.well-known/acme-challenge/ { allow all; }\n}\n")
    if new:
        run("nginx", "-t")
        run("systemctl", "reload", "nginx")
    for d in new:
        try:
            run("certbot", "certonly", "--webroot", "-w", f"/var/www/{d}", "-d", d, "--cert-name", d,
                "--keep-until-expiring", "--non-interactive", "--agree-tos", "--email", f"admin@{d}")
        except RuntimeError as e:
            result[d] = f"certificate: {e}"
            disable(d)
    good = [d for d in todo if d not in result]
    for d in good:
        enable(d, todo[d][0])
    run("nginx", "-t")
    run("systemctl", "reload", "nginx")
    for d in good:
        result[d] = "ok"


def main():
    order = json.load(sys.stdin)
    result = {}

    def valid(part):
        for d in part:
            if not NAME.match(d):
                result[d] = "not a plain domain name"
        return {d: v for d, v in part.items() if NAME.match(d)}

    parts = [
        (valid(order.get("keys") or {}), lambda p: set_keys(p, order.get("parent"), result)),
        (valid(order.get("routes") or {}), lambda p: set_routes(p, result)),
        (valid(order.get("pages") or {}), lambda p: set_pages(p, order["index"], order["vhost"], result)),
    ]
    for part, action in parts:
        if not part:
            continue
        try:
            action(part)
        except Exception as e:  # say so for each domain that didn't get done
            for d in part:
                result.setdefault(d, f"{type(e).__name__}: {e}"[:300])
    print("RESULT", base64.b64encode(json.dumps(result).encode()).decode(), "END")


main()
