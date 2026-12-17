#!/usr/bin/env python3
"""Our apt repository: publish .deb files into a signed suite, or check a whole repository.

    python3 outils/depot/depot.py publier <repository> <suite> <directory of .deb files> --gnupghome <directory>
                                  [--cle <subkey fingerprint>] [--cle-publique <.asc file>]
                                  [--valide-jours N] [--essai]
    python3 outils/depot/depot.py verifier <repository> [--cle-publique <.asc file>]

Layout, served as is by any static web server that follows symbolic links:
  pool/<suite>/<initial>/<package>/<package>_<version>_<arch>.deb   never replaced, never removed
  instantanes/<pass>/dists/<suite>/         Release, InRelease, Release.gpg, main/binary-amd64/Packages{,.gz,.xz}
  instantanes/<pass>/pool -> ../../pool     so that a client can be pointed at one past publication
  dists/<suite> -> ../instantanes/<pass>/dists/<suite>      the current state, switched in one rename
  archives/<file>                           a flat folder of archives, added by hand, listed by « relister »
  SHA256SUMS, SHA256SUMS.asc                every file of pool/, instantanes/ and archives/, signed, before dists/ is switched
  journal.jsonl                             what each publication added or skipped
  instantanes/.<pass>.tmp                   a publication being written, renamed when whole; one left by an
                                            interruption stops the next publication until it is moved out of the
                                            served tree (depot.py never deletes)
A publication only adds. A package already published under the same name, version and architecture is skipped
when its bytes are the same, and refused otherwise: nothing is published then, a new content needs a new
version (sources/revision-zcsng). A package must be named zimbra-*, fluid-ng-* or zcs-ng-* (what the apt pin covers), carry
our revision (+zcsng<n> or -zcsng<n>, no epoch), and not name the other Ubuntu release.
gpg signs with the signing subkey only (--local-user <subkey>!); gpgv then checks the result against the public
key that clients get, before anything is switched. That key and that subkey are given (--cle-publique, --cle),
ours by default: before anything is read, the key must have one primary key, ours (PRIMARY), and the subkey must
be one of its signing subkeys, neither expired nor revoked; after signing, gpgv must name that subkey. So a test
repository signed by another subkey of our key (outils/depot/essais/fluid-ng-apt-essai.asc) is published the same
way, and nothing else.
Standard library, gpg and gpgv only; dpkg-deb to read a zstd-compressed package when Python is older than 3.14.
"""

import argparse
import datetime
import email.utils
import fcntl
import gzip
import hashlib
import io
import json
import lzma
import os
import re
import shlex
import shutil
import subprocess
import sys
import tarfile
import tempfile
import time

HERE = os.path.dirname(os.path.abspath(__file__))
# docs/fabrication.md, 'The mirrors' : the primary key certifies only and stays offline; the subkey signs.
PRIMARY = "32FDEA8E693E0A523394D8607E786603F8B66473"
SIGNING = "DB994BDDFB9B10D7E85E5864124735B446ABC52D"
PUBLIC_KEY = os.path.join(HERE, "zcs-ng-apt.asc")
SUITES = {"jammy": ("22", "Ubuntu 22.04"), "noble": ("24", "Ubuntu 24.04")}
COMPONENT, ARCH = "main", "amd64"
INDEX_DIR = "%s/binary-%s" % (COMPONENT, ARCH)
NAME = re.compile(r"^(zimbra|zcs-ng|fluid-ng)-[a-z0-9][a-z0-9+.-]*$")
# Upstream version, then our revision at the very end; no epoch (docs/fabrication.md, 'Versions').
VERSION = re.compile(r"^[0-9][A-Za-z0-9.+~-]*[+-](zcsng|fluidng)[0-9]+$")
RELEASE_MARK = {"22": re.compile(r"UBUNTU22|\bu22\b|(?<![0-9])22\.04"),
                "24": re.compile(r"UBUNTU24|\bu24\b|(?<![0-9])24\.04")}
# Fields of a package's control file that only the index may set.
INDEX_FIELDS = {"filename", "size", "md5sum", "sha1", "sha256", "sha512", "description-md5"}
WARN_DAYS = 90


class Refus(Exception):
    """A publication or a check that must not go on."""


def sha256_file(path):
    h = hashlib.sha256()
    with open(path, "rb") as f:
        for block in iter(lambda: f.read(1 << 20), b""):
            h.update(block)
    return h.hexdigest()


# ----- reading a package -----

def control_text(path):
    """The control file of a .deb, read from its ar archive without unpacking anything."""
    with open(path, "rb") as f:
        if f.read(8) != b"!<arch>\n":
            raise Refus("%s : not a Debian package" % path)
        while True:
            head = f.read(60)
            if len(head) < 60:
                break
            if head[58:60] != b"`\n":
                raise Refus("%s : invalid ar header" % path)
            name = head[:16].decode("ascii", "replace").strip().rstrip("/")
            size = int(head[48:58].decode("ascii").strip())
            if not name.startswith("control.tar"):
                f.seek(size + size % 2, 1)
                continue
            raw, comp = f.read(size), name[len("control.tar"):]
            if comp == ".gz":
                data = gzip.decompress(raw)
            elif comp == ".xz":
                data = lzma.decompress(raw)
            elif comp == "":
                data = raw
            elif comp == ".zst":
                try:
                    from compression import zstd  # Python 3.14
                    data = zstd.decompress(raw)
                except ImportError:
                    r = subprocess.run(["dpkg-deb", "--info", path, "control"], capture_output=True)
                    if r.returncode:
                        raise Refus("%s : dpkg-deb cannot read the package" % path)
                    return r.stdout.decode("utf-8")
            else:
                raise Refus("%s : unknown %s" % (path, name))
            with tarfile.open(fileobj=io.BytesIO(data)) as t:
                for m in t.getmembers():
                    if m.name in ("./control", "control") and m.isfile():
                        return t.extractfile(m).read().decode("utf-8")
            break
    raise Refus("%s : control file missing" % path)


def parse_control(text, what):
    """[(field, value with its continuation lines)] of one control paragraph, in order."""
    if "\r" in text:
        raise Refus("%s : carriage return in control" % what)
    fields, seen = [], set()
    for line in text.rstrip("\n").split("\n"):
        if not line.strip():
            raise Refus("%s : several paragraphs in control" % what)
        if line[0] in " \t":
            if not fields:
                raise Refus("%s : control starts with a continuation line" % what)
            fields[-1][1] += "\n" + line
            continue
        m = re.match(r"^([A-Za-z0-9][A-Za-z0-9-]*):[ \t]*(.*)$", line)
        if not m:
            raise Refus("%s : line not understood in control: %r" % (what, line[:80]))
        if m.group(1).lower() in seen:
            raise Refus("%s : field %s twice" % (what, m.group(1)))
        seen.add(m.group(1).lower())
        fields.append([m.group(1), m.group(2)])
    return fields


def field(fields, name):
    for k, v in fields:
        if k.lower() == name.lower():
            return v
    return None


def check_package(fields, suite, basename):
    """(package, version, arch) once the package is one we may publish in this suite."""
    pkg, ver, arch = field(fields, "Package"), field(fields, "Version"), field(fields, "Architecture")
    if not pkg or not ver or not arch or not field(fields, "Description"):
        raise Refus("%s : Package, Version, Architecture or Description missing" % basename)
    if not NAME.match(pkg):
        raise Refus("%s : name %r outside zimbra-*, fluid-ng-* and zcs-ng-* (the apt pin would not cover it)" % (basename, pkg))
    if not VERSION.match(ver):
        raise Refus("%s : version %r without our revision (+zcsng<n>, -zcsng<n> or -fluidng<n>), or with an epoch" % (basename, ver))
    if arch not in (ARCH, "all"):
        raise Refus("%s : architecture %s" % (basename, arch))
    other = [n for n in RELEASE_MARK if n != SUITES[suite][0]]
    for n in other:
        if RELEASE_MARK[n].search(ver) or RELEASE_MARK[n].search(basename):
            raise Refus("%s : built for Ubuntu %s.04, not for %s" % (basename, n, suite))
    return pkg, ver, arch


def stanza(fields, filename, size, sha):
    out = ["%s: %s" % (k, v) for k, v in fields if k.lower() not in INDEX_FIELDS]
    out += ["Filename: " + filename, "Size: %d" % size, "SHA256: " + sha]
    return "\n".join(out) + "\n"


# ----- signatures -----

def dearmor(asc):
    """Binary OpenPGP key from an ASCII-armored one (gpgv wants a binary keyring)."""
    import base64
    lines = asc.decode().splitlines()
    begin = lines.index("-----BEGIN PGP PUBLIC KEY BLOCK-----")
    body = lines[lines.index("", begin) + 1:]
    body = [l for l in body if not l.startswith("-----") and not l.startswith("=")]
    return base64.b64decode("".join(body))


def primary_fingerprint(key):
    """Fingerprint of the first (primary) key of a binary OpenPGP key, version 4."""
    tag_byte = key[0]
    if tag_byte & 0x40:  # new format
        if (tag_byte & 0x3F) != 6:
            raise Refus("public key: no primary key at the start")
        first = key[1]
        if first < 192:
            length, start = first, 2
        elif first < 224:
            length, start = ((first - 192) << 8) + key[2] + 192, 3
        else:
            length, start = int.from_bytes(key[2:6], "big"), 6
    else:  # old format
        if ((tag_byte >> 2) & 0x0F) != 6:
            raise Refus("public key: no primary key at the start")
        ltype = tag_byte & 3
        n = {0: 1, 1: 2, 2: 4}[ltype]
        length, start = int.from_bytes(key[1:1 + n], "big"), 1 + n
    body = key[start:start + length]
    if body[0] != 4:
        raise Refus("public key: version %d, only 4 is read" % body[0])
    return hashlib.sha1(b"\x99" + len(body).to_bytes(2, "big") + body).hexdigest().upper()


def key_fingerprints(key):
    """(primary keys, subkeys): the v4 fingerprints of every key of a binary OpenPGP keyring, in order."""
    primaries, subkeys, i = [], [], 0
    while i < len(key):
        b = key[i]
        if not b & 0x80:
            raise Refus("keyring: not an OpenPGP packet at byte %d" % i)
        if b & 0x40:
            tag, first = b & 0x3F, key[i + 1]
            if first < 192:
                length, i = first, i + 2
            elif first < 224:
                length, i = ((first - 192) << 8) + key[i + 2] + 192, i + 3
            elif first == 255:
                length, i = int.from_bytes(key[i + 2:i + 6], "big"), i + 6
            else:
                raise Refus("keyring: partial length")
        else:
            tag, kind = (b >> 2) & 0x0F, b & 3
            n = {0: 1, 1: 2, 2: 4}.get(kind)
            if n is None:
                raise Refus("keyring: indeterminate length")
            length, i = int.from_bytes(key[i + 1:i + 1 + n], "big"), i + 1 + n
        body = key[i:i + length]
        i += length
        if tag in (6, 14):
            if body[:1] != b"\x04":
                raise Refus("keyring: key of version %d, only 4 is read" % body[0])
            fpr = hashlib.sha1(b"\x99" + len(body).to_bytes(2, "big") + body).hexdigest().upper()
            (primaries if tag == 6 else subkeys).append(fpr)
    return primaries, subkeys


class Keyring:
    """The public key clients get, as a gpgv keyring in a private temporary directory."""

    def __init__(self, asc_path):
        self.dir = tempfile.mkdtemp(prefix="fluid-ng-depot.")
        self.path = os.path.join(self.dir, "cle.gpg")
        key = dearmor(open(asc_path, "rb").read())
        self.primary = primary_fingerprint(key)
        with open(self.path, "wb") as f:
            f.write(key)

    def verify(self, signed, detached=None, signer=None):
        """The signed text, once gpgv says the primary key of this keyring signed it (by <signer>, when given)."""
        args = ["gpgv", "--homedir", self.dir, "--status-fd", "2", "--keyring", self.path]
        args += [detached, signed] if detached else ["--output", "-", signed]
        r = subprocess.run(args, capture_output=True, env={"LC_ALL": "C", "PATH": os.environ["PATH"]})
        status = r.stderr.decode(errors="replace")
        valid = [l.split() for l in status.splitlines() if l.startswith("[GNUPG:] VALIDSIG ")]
        # VALIDSIG <signing key fpr> ... <primary key fpr>: the primary is the last field.
        if r.returncode or len(valid) != 1 or valid[0][-1] != self.primary:
            raise Refus("signature refused (%s): %s" % (os.path.basename(signed), status.strip()[-300:]))
        if signer and valid[0][2] != signer:
            raise Refus("signature of %s by %s, not by the subkey %s" % (os.path.basename(signed), valid[0][2], signer))
        return r.stdout if not detached else open(signed, "rb").read()

    def close(self):
        shutil.rmtree(self.dir, ignore_errors=True)


def gpg(home, *args):
    return subprocess.run(["gpg", "--homedir", home, "--batch", "--yes"] + list(args), capture_output=True,
                          env=dict(os.environ, LC_ALL="C"))


def check_public_key(asc_path, subkey, primary):
    """The public key clients get: one primary key, <primary>, and <subkey> one of its signing subkeys, neither
    expired nor revoked. Read by gpg --show-keys, in a throwaway home: gpg checks the self-signatures as it reads,
    and leaves out a subkey without a valid binding."""
    home = tempfile.mkdtemp(prefix="fluid-ng-depot-cle.")
    try:
        r = gpg(home, "--with-colons", "--fixed-list-mode", "--show-keys", os.path.abspath(asc_path))
    finally:
        subprocess.run(["gpgconf", "--homedir", home, "--kill", "all"], capture_output=True)
        shutil.rmtree(home, ignore_errors=True)
    if r.returncode:
        raise Refus("public key %s unreadable: %s" % (asc_path, r.stderr.decode(errors="replace").strip()[-300:]))
    primaries, subkeys, current = [], {}, None
    for line in r.stdout.decode(errors="replace").splitlines():
        f = line.split(":")
        if f[0] in ("pub", "sub"):
            current = f
        elif f[0] == "fpr" and current is not None:
            if current[0] == "pub":
                primaries.append(f[9])
            else:
                subkeys[f[9]] = current
            current = None
    if primaries != [primary]:
        raise Refus("public key %s: primary key(s) %s, expected only %s"
                    % (asc_path, ", ".join(primaries) or "none", primary))
    s = subkeys.get(subkey)
    if s is None:
        raise Refus("%s is not a subkey of %s in %s" % (subkey, primary, asc_path))
    # sub:<validity>:<length>:<algo>:<keyid>:<created>:<expires>:...:<capabilities>
    if s[1] == "r":
        raise Refus("subkey %s revoked in %s" % (subkey, asc_path))
    if s[1] == "e" or (s[6] and int(s[6]) <= time.time()):
        raise Refus("subkey %s expired in %s" % (subkey, asc_path))
    if "s" not in s[11]:
        raise Refus("%s is not a signing subkey in %s (capabilities \"%s\")" % (subkey, asc_path, s[11]))


def check_signing_key(home, subkey):
    """The secret signing subkey is there and not about to expire."""
    r = gpg(home, "--with-colons", "--fixed-list-mode", "--list-secret-keys")
    expiry, current = None, None
    for line in r.stdout.decode().splitlines():
        f = line.split(":")
        if f[0] in ("sec", "ssb"):
            current = f[6]
        elif f[0] == "fpr" and f[9] == subkey:
            expiry = current
            break
    else:
        raise Refus("subkey %s not among the secret keys of %s" % (subkey, home))
    if expiry:
        left = (int(expiry) - datetime.datetime.now(datetime.timezone.utc).timestamp()) / 86400
        if left <= 0:
            raise Refus("subkey %s expired" % subkey)
        if left < WARN_DAYS:
            print("WARNING: the subkey expires in %d days: extend it, then republish the public key" % left)


def sign(home, subkey, path, keyring):
    """InRelease (clear-signed) and Release.gpg (detached) next to a Release, then checked by gpgv."""
    d = os.path.dirname(path)
    for out, mode in (("InRelease", "--clearsign"), ("Release.gpg", "--detach-sign")):
        r = gpg(home, "--local-user", subkey + "!", "--digest-algo", "SHA512", "--armor", mode,
                "--output", os.path.join(d, out), path)
        if r.returncode:
            raise Refus("gpg did not sign %s : %s" % (out,r.stderr.decode(errors="replace").strip()[-300:]))
    keyring.verify(os.path.join(d, "InRelease"), signer=subkey)
    keyring.verify(path, os.path.join(d, "Release.gpg"), signer=subkey)


# ----- reading the repository -----

def release_hashes(text):
    hashes, on = {}, False
    for line in text.splitlines():
        if line.startswith("SHA256:"):
            on = True
        elif on and line.startswith(" "):
            h, size, name = line.split()
            hashes[name] = (h, int(size))
        else:
            on = False
    return hashes


def stanzas(text):
    for block in text.split("\n\n"):
        if block.strip():
            yield block.strip("\n") + "\n", parse_control(block.strip("\n"), "Packages")


def current_index(repo, suite, keyring):
    """{(package, version, arch): (stanza, sha256, filename)} of the published suite, checked against its
    signature first: we only ever build on what clients would accept."""
    top = os.path.join(repo, "dists", suite)
    if not os.path.lexists(top):
        return {}, None
    if not os.path.islink(top):
        raise Refus("dists/%s is not a link to a snapshot" % suite)
    text = keyring.verify(os.path.join(top, "InRelease")).decode()
    hashes = release_hashes(text)
    name = INDEX_DIR + "/Packages"
    if name not in hashes:
        raise Refus("dists/%s : %s missing from the Release" % (suite, name))
    data = open(os.path.join(top, name), "rb").read()
    if (hashlib.sha256(data).hexdigest(), len(data)) != hashes[name]:
        raise Refus("dists/%s : %s does not match the signed Release" % (suite, name))
    out = {}
    for block, fields in stanzas(data.decode()):
        key = (field(fields, "Package"), field(fields, "Version"), field(fields, "Architecture"))
        out[key] = (block, field(fields, "SHA256"), field(fields, "Filename"))
    return out, os.path.realpath(top)


def safe_pool_path(path):
    norm = os.path.normpath(path)
    if norm != path or not norm.startswith("pool/") or ".." in norm.split("/"):
        raise Refus("path refused in an index: %r" % path)
    return norm


# ----- publishing -----

def release_text(suite, files, now, valid_days):
    lines = ["Origin: zcs-ng", "Label: zcs-ng", "Suite: " + suite, "Codename: " + suite,
             "Date: " + email.utils.format_datetime(now, usegmt=True)]
    if valid_days:
        lines.append("Valid-Until: " + email.utils.format_datetime(now + datetime.timedelta(days=valid_days),
                                                                    usegmt=True))
    lines += ["Architectures: " + ARCH, "Components: " + COMPONENT,
              "Description: fluid-ng (Zimbra FOSS), paquets pour " + SUITES[suite][1],
              "Acquire-By-Hash: yes", "SHA256:"]
    for name, data in sorted(files.items()):
        lines.append(" %s %d %s" % (hashlib.sha256(data).hexdigest(), len(data), name))
    return "\n".join(lines) + "\n"


def write(path, data, mode=0o644):
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path + ".tmp", "wb") as f:
        f.write(data)
        f.flush()
        os.fsync(f.fileno())
    os.chmod(path + ".tmp", mode)
    os.replace(path + ".tmp", path)


def copy_into_pool(src, target, sha):
    if os.path.exists(target):  # left by an interrupted publication; its bytes were checked before
        return
    os.makedirs(os.path.dirname(target), exist_ok=True)
    tmp = target + ".tmp"
    shutil.copyfile(src, tmp)
    with open(tmp, "rb+") as f:
        os.fsync(f.fileno())
    if sha256_file(tmp) != sha:
        os.unlink(tmp)
        raise Refus("%s changed during the copy" % src)
    os.chmod(tmp, 0o644)
    os.replace(tmp, target)


def served_files(repo):
    """The files SHA256SUMS lists, relative to the repository: every file of pool/, instantanes/ and archives/, except links,
    .tmp files and anything under a name that starts with ".", where a publication writes before its rename
    (instantanes/.<pass>.tmp)."""
    for top in ("pool", "instantanes", "archives"):
        for base, dirs, files in os.walk(os.path.join(repo, top)):
            dirs[:] = sorted(d for d in dirs if not d.startswith("."))
            for f in sorted(files):
                p = os.path.join(base, f)
                if not (os.path.islink(p) or f.startswith(".") or f.endswith(".tmp")):
                    yield os.path.relpath(p, repo)


def listed(repo):
    """{name: sha256} of SHA256SUMS as it is; empty when there is none."""
    known = {}
    path = os.path.join(repo, "SHA256SUMS")
    if os.path.exists(path):
        for line in open(path, encoding="utf-8"):
            h, _, name = line.rstrip("\n").partition("  ")
            known[name] = h
    return known


def unlisted(repo):
    """The files SHA256SUMS should list and does not: a publication cut before its sums(), or a file put there by
    hand. verifier reports them."""
    known = listed(repo)
    return [rel for rel in served_files(repo) if rel not in known]


def sums(repo, home, subkey, keyring):
    """SHA256SUMS of the served files (served_files), signed. Those files never change once written, so the hashes
    of the previous list are kept and only new files are read.
    Both files are written and signed under .tmp names, then renamed, SHA256SUMS first and its signature last: a
    reader never sees a partial signature, and the old pair stays whole until the first rename. The two renames
    cannot be made one, so a reader caught between them sees the new list with the old signature (a few
    microseconds; the next read is whole)."""
    known = listed(repo)
    path = os.path.join(repo, "SHA256SUMS")
    lines = ["%s  %s\n" % (known.get(rel) or sha256_file(os.path.join(repo, rel)), rel) for rel in served_files(repo)]
    tmp, asc_tmp = path + ".tmp", path + ".asc.tmp"
    write(tmp, "".join(lines).encode())
    r = gpg(home, "--local-user", subkey + "!", "--armor", "--detach-sign", "--output", asc_tmp, tmp)
    if r.returncode:
        raise Refus("gpg did not sign SHA256SUMS : %s" %r.stderr.decode(errors="replace").strip()[-300:])
    keyring.verify(tmp, asc_tmp, signer=subkey)
    with open(asc_tmp, "rb+") as f:
        os.fsync(f.fileno())
    os.chmod(asc_tmp, 0o644)
    os.replace(tmp, path)
    os.replace(asc_tmp, path + ".asc")
    return len(lines)


def leftovers(repo):
    """What an interrupted publication leaves for good in the served tree: an entry of instantanes/ whose name
    starts with "." (instantanes/.<pass>.tmp) and a pool file still named .tmp. The others are replaced by the
    next publication: dists/<suite>.tmp, SHA256SUMS.tmp, SHA256SUMS.asc.tmp."""
    found = []
    snaps = os.path.join(repo, "instantanes")
    if os.path.isdir(snaps):
        found += [os.path.join(snaps, n) for n in sorted(os.listdir(snaps)) if n.startswith(".")]
    for base, dirs, files in os.walk(os.path.join(repo, "pool")):
        dirs.sort()
        found += [os.path.join(base, f) for f in sorted(files) if f.endswith(".tmp")]
    return found


def refuse_leftovers(repo, found, essai):
    """The refusal, with the commands that move each leftover out of the served tree, into a sibling directory
    that no mirror reads. depot.py never deletes; once moved, a person decides what becomes of it."""
    quarantine = os.path.join(os.path.dirname(repo), os.path.basename(repo) + ".quarantaine",
                              datetime.datetime.now(datetime.timezone.utc).strftime("%Y%m%dT%H%M%SZ"))
    cmds = []
    for p in found:
        target = os.path.join(quarantine, os.path.dirname(os.path.relpath(p, repo)))
        cmds.append("  mkdir -p %s && mv %s %s/" % (shlex.quote(target), shlex.quote(p), shlex.quote(target)))
    raise Refus("leftover of an interrupted publication%s, in the served tree: %s\n"
                "Nothing is published while it remains. depot.py deletes nothing: move it out of the served "
                "tree, then run again:\n%s" % (
                    " (or in progress: --essai does not take the lock)" if essai else "",
                    ", ".join(os.path.relpath(p, repo) for p in found), "\n".join(cmds)))


def publish(args):
    if args.suite not in SUITES:
        raise Refus("suite %s: jammy or noble" % args.suite)
    repo = os.path.abspath(args.depot)
    check_public_key(args.cle_publique, args.cle, args.primaire)
    os.makedirs(repo, exist_ok=True)
    keyring = Keyring(args.cle_publique)
    try:
        if not args.essai:
            check_signing_key(args.gnupghome, args.cle)
            lock = open(os.path.join(repo, ".verrou"), "w")
            fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        check_archives(repo)
        left = leftovers(repo)
        if left:
            refuse_leftovers(repo, left, args.essai)
        index, previous = current_index(repo, args.suite, keyring)

        found = []
        for base, dirs, files in os.walk(args.debs):
            dirs.sort()
            for f in sorted(files):
                if f.endswith(".deb"):
                    p = os.path.join(base, f)
                    if os.path.islink(p) or not os.path.isfile(p):
                        raise Refus("%s : not a regular file" % p)
                    found.append(p)
        if not found:
            raise Refus("no .deb in %s" % args.debs)

        added, skipped, refused = {}, [], []
        for p in found:
            base = os.path.basename(p)
            try:
                fields = parse_control(control_text(p), base)
                key = check_package(fields, args.suite, base)
            except Refus as e:
                refused.append(str(e))
                continue
            sha, size = sha256_file(p), os.path.getsize(p)
            pkg, ver, arch = key
            filename = "pool/%s/%s/%s/%s_%s_%s.deb" % (args.suite, pkg[0], pkg, pkg, ver, arch)
            if key in index:
                if index[key][1] == sha:
                    skipped.append((key, sha))
                else:
                    refused.append("%s %s %s : already published with other bytes (sha256 %s, here %s): "
                                   "a new version is needed" % (pkg, ver, arch, index[key][1][:16], sha[:16]))
                continue
            if key in added:
                if added[key][1] != sha:
                    refused.append("%s %s %s : two different files in %s" % (pkg, ver, arch, args.debs))
                continue
            target = os.path.join(repo, filename)
            if os.path.exists(target) and sha256_file(target) != sha:
                refused.append("%s : already in the pool with other bytes" % filename)
                continue
            added[key] = (p, sha, size, filename, fields)

        for key, sha in skipped:
            print("already published  %s %s %s" % key)
        for k, (p, sha, size, filename, _) in sorted(added.items()):
            print("to publish         %s %s %s" % k)
        if refused:
            for r in refused:
                print("REFUSED            " + r)
            raise Refus("%d package(s) refused: nothing is published" % len(refused))
        if not added:
            print("nothing new for %s: no new publication" % args.suite)
            return 0
        if args.essai:
            print("dry run: nothing is written")
            return 0

        while True:  # one publication per second at most: a snapshot is never written twice
            now = datetime.datetime.now(datetime.timezone.utc).replace(microsecond=0)
            stamp = now.strftime("%Y%m%dT%H%M%SZ")
            snap = os.path.join(repo, "instantanes", stamp)
            if not os.path.lexists(snap):
                break
            time.sleep(0.2)

        for k, (p, sha, size, filename, _) in sorted(added.items()):
            copy_into_pool(p, os.path.join(repo, filename), sha)
        entries = {k: (v[0], v[1], v[2]) for k, v in index.items()}
        for k, (p, sha, size, filename, fields) in added.items():
            entries[k] = (stanza(fields, filename, size, sha), sha, filename)
        packages = "\n".join(entries[k][0] for k in sorted(entries)).encode()

        files = {INDEX_DIR + "/Packages": packages,
                 INDEX_DIR + "/Packages.gz": gzip.compress(packages, 9, mtime=0),
                 INDEX_DIR + "/Packages.xz": lzma.compress(packages, preset=9)}
        tmp = os.path.join(repo, "instantanes", "." + stamp + ".tmp")
        dists = os.path.join(tmp, "dists", args.suite)
        for name, data in files.items():
            write(os.path.join(dists, name), data)
            write(os.path.join(dists, INDEX_DIR, "by-hash", "SHA256", hashlib.sha256(data).hexdigest()), data)
        # A client that read the previous InRelease just before the switch still finds its indexes by hash.
        if previous:
            old = os.path.join(previous, INDEX_DIR, "by-hash", "SHA256")
            for h in os.listdir(old) if os.path.isdir(old) else []:
                target = os.path.join(dists, INDEX_DIR, "by-hash", "SHA256", h)
                if not os.path.exists(target) and sha256_file(os.path.join(old, h)) == h:
                    write(target, open(os.path.join(old, h), "rb").read())
        write(os.path.join(dists, "Release"), release_text(args.suite, files, now, args.valide_jours).encode())
        sign(args.gnupghome, args.cle, os.path.join(dists, "Release"), keyring)
        # The snapshot is the state of the whole repository: the other suites, as they are now.
        for other in sorted(SUITES):
            current = os.path.join(repo, "dists", other)
            if other != args.suite and os.path.islink(current):
                os.symlink(os.path.relpath(os.path.realpath(current), os.path.realpath(os.path.join(tmp, "dists"))),
                           os.path.join(tmp, "dists", other))
        os.symlink(os.path.join("..", "..", "pool"), os.path.join(tmp, "pool"))
        os.rename(tmp, snap)
        # SHA256SUMS lists the new snapshot and its packages before dists/ names it: a mirror that pulls by the list
        # never sees dists/ point at a snapshot the list does not hold. A cut before the switch leaves the previous
        # index, so the publication played again is published again (the pool keeps what it already holds).
        n = sums(repo, args.gnupghome, args.cle, keyring)
        link = os.path.join(repo, "dists", args.suite)
        os.makedirs(os.path.dirname(link), exist_ok=True)
        if os.path.lexists(link + ".tmp"):
            os.unlink(link + ".tmp")
        os.symlink(os.path.join("..", "instantanes", stamp, "dists", args.suite), link + ".tmp")
        os.replace(link + ".tmp", link)

        with open(os.path.join(repo, "journal.jsonl"), "a", encoding="utf-8") as j:
            for k, (p, sha, size, filename, _) in sorted(added.items()):
                j.write(json.dumps({"passe": stamp, "suite": args.suite, "evenement": "publié", "paquet": k[0],
                                    "version": k[1], "architecture": k[2], "sha256": sha, "fichier": filename},
                                   ensure_ascii=False) + "\n")
            for k, sha in skipped:
                j.write(json.dumps({"passe": stamp, "suite": args.suite, "evenement": "déjà publié", "paquet": k[0],
                                    "version": k[1], "architecture": k[2], "sha256": sha}, ensure_ascii=False) + "\n")
        print("published: %s, snapshot %s, %d package(s) added, %d in the index, %d files in SHA256SUMS"
              % (args.suite, stamp, len(added), len(entries), n))
        return 0
    finally:
        keyring.close()


def check_archives(repo):
    """The files of archives/ (put by hand): ordinary files with a plain name, and a file already listed still has the
    sum of its line. sums() keeps the sum of a line already listed without reading the file, which is right for
    pool/ (immutable) and wrong here: an archive put again under the same name would be signed with the old sum."""
    arch = os.path.join(repo, "archives")
    if not os.path.isdir(arch):
        return
    known = listed(repo)
    for f in sorted(os.listdir(arch)):
        p = os.path.join(arch, f)
        if os.path.islink(p) or not os.path.isfile(p) or f.startswith(".") or f.endswith(".tmp") \
                or not re.fullmatch(r"[A-Za-z0-9._+~%-]+", f):
            raise Refus("archives/%s: name or type refused (an ordinary file, [A-Za-z0-9._+~%%-], no \".\" at the start, not .tmp)" % f)
        line = known.get("archives/" + f)
        if line is not None and sha256_file(p) != line:
            raise Refus("archives/%s: the file's sum is no longer that of its line of SHA256SUMS: a listed archive never changes" % f)


def relist(args):
    """relister: sign again SHA256SUMS over everything served (served_files), after files were put into archives/ by
    hand. Nothing else changes: no index, no pool file, no link."""
    repo = os.path.abspath(args.depot)
    check_public_key(args.cle_publique, args.cle, args.primaire)
    keyring = Keyring(args.cle_publique)
    try:
        check_signing_key(args.gnupghome, args.cle)
        lock = open(os.path.join(repo, ".verrou"), "w")
        fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        check_archives(repo)
        n = sums(repo, args.gnupghome, args.cle, keyring)
        print("relisted: %d files in SHA256SUMS" % n)
        return 0
    finally:
        keyring.close()


# ----- checking -----

def verify_repo(args):
    repo = os.path.abspath(args.depot)
    keyring = Keyring(args.cle_publique)
    problems, checked = [], 0
    try:
        snaps = sorted(os.listdir(os.path.join(repo, "instantanes"))) if os.path.isdir(
            os.path.join(repo, "instantanes")) else []
        pool_listed = {}
        for stamp in snaps:
            if stamp.startswith("."):
                problems.append("instantanes/%s : interrupted publication" % stamp)
                continue
            for suite in sorted(os.listdir(os.path.join(repo, "instantanes", stamp, "dists"))):
                top = os.path.join(repo, "instantanes", stamp, "dists", suite)
                where = "instantanes/%s/%s" % (stamp, suite)
                if os.path.islink(top):  # a suite this publication did not touch: checked where it was written
                    if not os.path.realpath(top).startswith(os.path.join(os.path.realpath(repo), "instantanes") + os.sep):
                        problems.append("%s : link outside the snapshots" % where)
                    continue
                try:
                    text = keyring.verify(os.path.join(top, "InRelease")).decode()
                    keyring.verify(os.path.join(top, "Release"), os.path.join(top, "Release.gpg"))
                    if keyring.verify(os.path.join(top, "InRelease")) != open(os.path.join(top, "Release"), "rb").read():
                        problems.append("%s : InRelease and Release differ" % where)
                    for name, (h, size) in release_hashes(text).items():
                        data = open(os.path.join(top, name), "rb").read()
                        if (hashlib.sha256(data).hexdigest(), len(data)) != (h, size):
                            problems.append("%s/%s : does not match the Release" % (where, name))
                    for block, fields in stanzas(open(os.path.join(top, INDEX_DIR, "Packages"), encoding="utf-8").read()):
                        fn = safe_pool_path(field(fields, "Filename"))
                        pool_listed[fn] = (field(fields, "SHA256"), int(field(fields, "Size")))
                    checked += 1
                except (Refus, OSError, ValueError) as e:
                    problems.append("%s : %s" % (where, e))
        for suite in SUITES:
            link = os.path.join(repo, "dists", suite)
            if os.path.lexists(link) and not (os.path.islink(link) and os.path.realpath(link).startswith(
                    os.path.join(os.path.realpath(repo), "instantanes") + os.sep)):
                problems.append("dists/%s does not lead to a snapshot" % suite)
        for fn, (h, size) in sorted(pool_listed.items()):
            p = os.path.join(repo, fn)
            if not os.path.isfile(p):
                problems.append("%s : missing" % fn)
            elif os.path.getsize(p) != size or sha256_file(p) != h:
                problems.append("%s : does not match the index" % fn)
        path = os.path.join(repo, "SHA256SUMS")
        if os.path.exists(path):
            try:
                keyring.verify(path, path + ".asc")
            except Refus as e:
                problems.append("SHA256SUMS : %s" % e)
            for line in open(path, encoding="utf-8"):
                h, _, name = line.rstrip("\n").partition("  ")
                p = os.path.join(repo, name)
                if not os.path.isfile(p) or sha256_file(p) != h:
                    problems.append("%s : does not match SHA256SUMS" % name)
            for rel in unlisted(repo):
                problems.append("%s : not listed in SHA256SUMS" % rel)
        else:
            problems.append("SHA256SUMS missing")
        for p in problems:
            print("PROBLEM   " + p)
        print("%d indexes checked, %d packages in the pool, %d problem(s)" % (checked, len(pool_listed), len(problems)))
        return 1 if problems else 0
    finally:
        keyring.close()


def main():
    os.umask(0o022)
    ap = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    sub = ap.add_subparsers(dest="commande", required=True)
    p = sub.add_parser("publier", help="add packages to a suite and sign it")
    p.add_argument("depot")
    p.add_argument("suite", choices=sorted(SUITES))
    p.add_argument("debs", help="directory of .deb files, walked recursively")
    p.add_argument("--gnupghome", required=True, help="GnuPG directory that holds the signing subkey")
    p.add_argument("--cle", default=SIGNING, help="fingerprint of the signing subkey")
    p.add_argument("--cle-publique", default=PUBLIC_KEY, help="the key that clients get")
    p.add_argument("--valide-jours", type=int, default=0, help="Valid-Until of the Release (0: none)")
    p.add_argument("--essai", action="store_true", help="say what would be published, writing nothing")
    p.add_argument("--primaire", default=PRIMARY, help=argparse.SUPPRESS)  # tests only: a throwaway primary key
    r = sub.add_parser("relister", help="sign SHA256SUMS again after files were put into archives/")
    r.add_argument("depot")
    r.add_argument("--gnupghome", required=True, help="GnuPG directory that holds the signing subkey")
    r.add_argument("--cle", default=SIGNING, help="fingerprint of the signing subkey")
    r.add_argument("--cle-publique", default=PUBLIC_KEY, help="the key that the clients receive")
    r.add_argument("--primaire", default=PRIMARY, help=argparse.SUPPRESS)
    v = sub.add_parser("verifier", help="read the whole repository again: signatures, indexes, pool, SHA256SUMS")
    v.add_argument("depot")
    v.add_argument("--cle-publique", default=PUBLIC_KEY)
    args = ap.parse_args()
    if args.commande in ("publier", "relister"):
        args.cle = args.cle.replace(" ", "").upper()
        args.primaire = args.primaire.replace(" ", "").upper()
    try:
        return {"publier": publish, "relister": relist}.get(args.commande, verify_repo)(args)
    except BlockingIOError:
        print("REFUSED: another publication holds the repository lock", file=sys.stderr)
        return 1
    except Refus as e:
        print("REFUSED: %s" % e, file=sys.stderr)
        return 1


if __name__ == "__main__":
    sys.exit(main())
