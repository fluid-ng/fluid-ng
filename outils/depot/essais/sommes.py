#!/usr/bin/env python3
"""Essays of SHA256SUMS and of interrupted publications in depot.py, on this machine: no container, no dpkg
(faux-deb.py), gpg with throwaway keys, in a new temporary tree under <travail>.
    python3 -I outils/depot/essais/sommes.py <travail> [<depot.py>]
P1: what an interrupted publication leaves (instantanes/.<passe>.tmp, a pool file still named .tmp) is never listed
    in SHA256SUMS; publier refuses while it remains, writes nothing, and prints the commands that move it out of the
    served tree; once they have run, publier goes on.
P2: SHA256SUMS and its signature are written and signed under .tmp names, then renamed, the list first and the
    signature last: the old pair stays whole while gpg runs, and no partial signature is ever visible.
P3: SHA256SUMS is signed before dists/ is switched: dists/ never names a snapshot the list does not hold, even after
    a publication cut in sums(); verifier names the files the list misses; the cut publication, played again, is
    published again.
<depot.py>: the one under test, outils/depot/depot.py by default (an older one shows what these essays catch).
GNUPG_SOCKETS: a short directory for the gpg-agent sockets (default: a new one under /tmp).
"""

import contextlib
import gc
import importlib.util
import io
import os
import subprocess
import sys
import tempfile
import threading

HERE = os.path.dirname(os.path.abspath(__file__))
FAKE_DEB = os.path.join(HERE, "faux-deb.py")
G = ["--batch", "--passphrase", "", "--pinentry-mode", "loopback"]
BEGIN, END = b"-----BEGIN PGP SIGNATURE-----", b"-----END PGP SIGNATURE-----\n"
failed = []


def check(label, ok, detail=""):
    print(("ok    " if ok else "ÉCHEC ") + label, flush=True)
    if not ok:
        failed.append(label)
        for line in str(detail).strip().splitlines()[-14:]:
            print("        " + line)


class Cut(BaseException):
    """An interruption (kill, power cut) in the middle of a publication."""


def gpg_home(t, sockets, name):
    """A GnuPG home whose sockets live under a short directory (a socket path has a length limit)."""
    h, s = os.path.join(t, "gnupg-" + name), os.path.join(sockets, name)
    os.makedirs(h, mode=0o700)
    os.makedirs(s, mode=0o700)
    for n in ("S.gpg-agent", "S.gpg-agent.extra", "S.gpg-agent.browser", "S.gpg-agent.ssh", "S.keyboxd",
              "S.scdaemon", "S.dirmngr"):
        with open(os.path.join(h, n), "w") as f:
            f.write("%%Assuan%%\nsocket=%s/%s\n" % (s, n))
    return h


def run_gpg(home, *args, data=None):
    return subprocess.run(["gpg", "--homedir", home] + G + list(args), input=data, capture_output=True,
                          check=True).stdout


def fingerprint(home, kind):
    """The first fingerprint after a <kind> line (pub: the primary key, sub: the first subkey)."""
    seen = False
    for line in run_gpg(home, "--with-colons", "--list-keys").decode().splitlines():
        f = line.split(":")
        seen = seen or f[0] == kind
        if seen and f[0] == "fpr":
            return f[9]
    raise SystemExit("pas de clé %s dans %s" % (kind, home))


def read(path):
    try:
        with open(path, "rb") as f:
            return f.read()
    except FileNotFoundError:
        return None


@contextlib.contextmanager
def patched(obj, name, factory):
    orig = getattr(obj, name)
    setattr(obj, name, factory(orig))
    try:
        yield
    finally:
        setattr(obj, name, orig)


def main():
    if len(sys.argv) not in (2, 3):
        raise SystemExit(__doc__.split("\n\n")[0] + "\n" + __doc__.split("\n")[2])
    work = os.path.abspath(sys.argv[1])
    os.makedirs(work, exist_ok=True)
    path = os.path.abspath(sys.argv[2] if len(sys.argv) == 3 else os.path.join(HERE, "..", "depot.py"))
    spec = importlib.util.spec_from_file_location("depot_essai", path)
    depot = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(depot)
    t = tempfile.mkdtemp(prefix="sommes.", dir=work)
    sockets = os.environ.get("GNUPG_SOCKETS") or tempfile.mkdtemp(prefix="fluidng-gpg.", dir="/tmp")
    print("depot.py essayé : %s\ntravail : %s" % (path, t), flush=True)

    complete, signer = gpg_home(t, sockets, "complete"), gpg_home(t, sockets, "signe")
    run_gpg(complete, "--quick-gen-key", "fluid-ng essai jetable <essai@localhost>", "ed25519", "cert", "7d")
    primary = fingerprint(complete, "pub")
    run_gpg(complete, "--quick-add-key", primary, "ed25519", "sign", "7d")
    sub = fingerprint(complete, "sub")
    pub = os.path.join(t, "pub.asc")
    with open(pub, "wb") as f:
        f.write(run_gpg(complete, "--armor", "--export", primary))
    run_gpg(signer, "--import", data=run_gpg(complete, "--export-secret-subkeys", sub + "!"))

    repo = os.path.join(t, "depot")
    sums, asc = os.path.join(repo, "SHA256SUMS"), os.path.join(repo, "SHA256SUMS.asc")
    quarantine = repo + ".quarantaine"
    passes = [0]

    def debs(name):
        d = os.path.join(t, "debs-" + name)
        os.makedirs(d)
        pkg, ver = "fluid-ng-" + name, "1.0-zcsng1"
        subprocess.run([sys.executable, "-I", FAKE_DEB, os.path.join(d, "%s_%s_amd64.deb" % (pkg, ver)), pkg, ver],
                       check=True)
        return d

    def depot_main(*argv):
        out = io.StringIO()
        sys.argv = ["depot.py"] + list(argv)
        with contextlib.redirect_stdout(out), contextlib.redirect_stderr(out):
            rc = depot.main()
        return rc, out.getvalue()

    def publier(d, *extra):
        rc, out = depot_main("publier", repo, "jammy", d, "--gnupghome", signer, "--cle", sub, "--cle-publique", pub,
                             "--primaire", primary, *extra)
        if rc == 0 and "--essai" not in extra:
            passes[0] += 1
        return rc, out

    def interrupted(d, obj, name):
        """A publication cut in the middle of <obj>.<name>, as a kill would."""
        def factory(orig):
            def cut(*a, **k):
                if name == "copyfile":
                    orig(*a, **k)
                raise Cut()
            return cut
        try:
            with patched(obj, name, factory):
                publier(d)
        except Cut:
            pass
        gc.collect()  # the lock's file, held by the interrupted frame

    def state():
        """Each path of the repository, with its size, mtime and link target; the lock file aside."""
        r = {}
        for base, dirs, files in os.walk(repo):
            for n in dirs + files:
                p = os.path.join(base, n)
                if p == os.path.join(repo, ".verrou"):
                    continue
                st = os.lstat(p)
                r[os.path.relpath(p, repo)] = (st.st_size, st.st_mtime_ns, os.readlink(p) if os.path.islink(p) else "")
        return r

    def dotted():
        return [l for l in (read(sums) or b"").decode().splitlines()
                if any(c.startswith(".") for c in l.partition("  ")[2].split("/"))]

    def pair_ok():
        kr = depot.Keyring(pub)
        try:
            kr.verify(sums, asc, signer=sub)
            return True, ""
        except depot.Refus as e:
            return False, str(e)
        finally:
            kr.close()

    def refused_then_moved(label, leftover, d):
        """publier refuses while <leftover> remains, writes nothing, and its commands move it out of the tree."""
        before = state()
        rc, out = publier(d)
        rel = os.path.relpath(leftover, repo)
        check("%s : publier refuse (code 1), nomme le reste" % label,
              rc == 1 and "reste d'une publication interrompue" in out and rel in out, out)
        check("%s : rien n'est écrit pendant le refus" % label, state() == before,
              "\n".join(sorted(set(state()) ^ set(before))) or "mêmes chemins, tailles ou dates changées")
        rc, out_e = publier(d, "--essai")
        check("%s : --essai refuse aussi, et dit qu'il ne prend pas le verrou" % label,
              rc == 1 and "ou en cours" in out_e, out_e)
        cmds = [l.strip() for l in out.splitlines() if l.startswith("  mkdir -p ")]
        check("%s : une commande mkdir + mv, vers <dépôt>.quarantaine/, hors de l'arborescence servie" % label,
              len(cmds) == 1 and " mv " in cmds[0] and " rm " not in cmds[0]
              and (quarantine + "/") in cmds[0] and not quarantine.startswith(repo + os.sep), out)
        for c in cmds:
            subprocess.run(["/bin/sh", "-c", c], check=True)
        moved = [os.path.join(b, n) for b, ds, fs in os.walk(quarantine) for n in ds + fs
                 if n == os.path.basename(leftover)]
        check("%s : après la commande, le reste est en quarantaine et n'est plus servi" % label,
              not os.path.lexists(leftover) and len(moved) == 1, "quarantaine : %s" % moved)
        rc, out = publier(d)
        check("%s : publier reprend ensuite (code 0)" % label, rc == 0, out)

    # Pass 1: the old pair that P2 must keep whole while gpg signs the next one.
    rc, out = publier(debs("alpha"))
    check("première publication (code 0)", rc == 0, out)
    old = (read(sums), read(asc))

    # P2, white box: what gpg writes, what is on disk while it runs, and the order of the renames.
    events, renames = [], []

    def gpg_factory(orig):
        def gpg(home, *args):
            if "--detach-sign" in args and os.path.basename(args[-1]).startswith("SHA256SUMS"):
                events.append(("sortie", os.path.basename(args[args.index("--output") + 1]),
                               "signé", os.path.basename(args[-1])))
                during = (read(sums), read(asc))
                r = orig(home, *args)
                events.append(("paire d'avant entière avant gpg", during == old,
                               "après gpg", (read(sums), read(asc)) == old))
                return r
            return orig(home, *args)
        return gpg

    def replace_factory(orig):
        def replace(src, dst, *a, **k):
            r = orig(src, dst, *a, **k)
            if os.path.dirname(os.path.abspath(dst)) == repo and os.path.basename(dst) in ("SHA256SUMS",
                                                                                         "SHA256SUMS.asc"):
                s = read(asc) or b""
                renames.append((os.path.basename(dst), s.startswith(BEGIN) and s.endswith(END)))
            return r
        return replace

    with patched(depot, "gpg", gpg_factory), patched(os, "replace", replace_factory):
        rc, out = publier(debs("beta"))
    check("P2 : publication sous observation (code 0)", rc == 0, out)
    check("P2 : gpg signe SHA256SUMS.tmp vers SHA256SUMS.asc.tmp, jamais SHA256SUMS.asc en place",
          events[:1] == [("sortie", "SHA256SUMS.asc.tmp", "signé", "SHA256SUMS.tmp")], events)
    check("P2 : pendant que gpg tourne, SHA256SUMS et SHA256SUMS.asc sont la paire d'avant, entière",
          len(events) == 2 and events[1][1] and events[1][3], events)
    check("P2 : renommages dans l'ordre SHA256SUMS puis SHA256SUMS.asc, signature entière à chacun",
          [r[0] for r in renames] == ["SHA256SUMS", "SHA256SUMS.asc"] and all(r[1] for r in renames), renames)
    ok, why = pair_ok()
    check("P2 : la nouvelle paire est valide (gpgv, la sous-clé)", ok, why)
    left = [n for n in os.listdir(repo) if n.startswith("SHA256SUMS") and n.endswith(".tmp")]
    check("P2 : aucun SHA256SUMS*.tmp ne reste", not left, left)

    # P2, black box: a reader polls SHA256SUMS.asc during three publications; each read must be a whole signature.
    seen = {"entière": 0, "partielle": 0, "absente": 0}
    stop = threading.Event()

    def poll():
        while not stop.is_set():
            s = read(asc)
            seen["absente" if s is None else "entière" if s.startswith(BEGIN) and s.endswith(END) else "partielle"] += 1

    th = threading.Thread(target=poll)
    th.start()
    try:
        for name in ("gamma", "delta", "epsilon"):
            rc, out = publier(debs(name))
            check("P2 : publication %s pendant la lecture continue (code 0)" % name, rc == 0, out)
    finally:
        stop.set()
        th.join()
    check("P2 : lecteur continu, %d lectures de SHA256SUMS.asc : %d partielle(s), %d absente(s)"
          % (sum(seen.values()), seen["partielle"], seen["absente"]), seen["partielle"] == seen["absente"] == 0, seen)

    # One publication per second at most: every pass has its own snapshot.
    snaps = [n for n in os.listdir(os.path.join(repo, "instantanes")) if not n.startswith(".")]
    check("%d publications d'affilée, %d instantanés distincts" % (passes[0], len(snaps)), len(snaps) == passes[0])

    # P1, pool: a copy cut before its rename leaves pool/…/<deb>.tmp.
    interrupted(debs("zeta"), depot.shutil, "copyfile")
    pool_left = [os.path.join(b, f) for b, ds, fs in os.walk(os.path.join(repo, "pool")) for f in fs
                 if f.endswith(".tmp")]
    check("P1 : une copie coupée laisse un .tmp dans le pool", len(pool_left) == 1, pool_left)
    if len(pool_left) == 1:
        refused_then_moved("P1 pool", pool_left[0], os.path.join(t, "debs-zeta"))

    # P1, snapshot: a publication cut at its signature leaves instantanes/.<passe>.tmp.
    interrupted(debs("eta"), depot, "sign")
    snap_left = [os.path.join(repo, "instantanes", n) for n in os.listdir(os.path.join(repo, "instantanes"))
                 if n.startswith(".")]
    check("P1 : une publication coupée à la signature laisse instantanes/.<passe>.tmp",
          len(snap_left) == 1 and snap_left[0].endswith(".tmp")
          and os.path.isfile(os.path.join(snap_left[0], "dists", "jammy", "Release")), snap_left)
    kr = depot.Keyring(pub)
    try:
        depot.sums(repo, signer, sub, kr)
    finally:
        kr.close()
    check("P1 (a) : sums() avec ce reste en place ne liste aucun chemin dont un élément commence par « . »",
          not dotted(), "\n".join(dotted()[:5]))
    if len(snap_left) == 1:
        refused_then_moved("P1 instantané", snap_left[0], os.path.join(t, "debs-eta"))
    # P3, the list before the switch: dists/ never names a snapshot that SHA256SUMS does not hold, during a
    # publication or after one cut in sums(); verifier names what the list misses; the cut publication played again
    # is published again.
    def names():
        return {l.partition("  ")[2] for l in (read(sums) or b"").decode().splitlines()}

    def served():
        """What SHA256SUMS must hold, walked here and not by depot.py: files of pool/ and instantanes/ but links,
        .tmp files and anything under a name in « . »."""
        out = set()
        for top in ("pool", "instantanes"):
            for b, ds, fs in os.walk(os.path.join(repo, top)):
                ds[:] = [x for x in ds if not x.startswith(".")]
                out |= {os.path.relpath(os.path.join(b, f), repo) for f in fs if not (
                    f.startswith(".") or f.endswith(".tmp") or os.path.islink(os.path.join(b, f)))}
        return out

    def current_release():
        target = os.readlink(os.path.join(repo, "dists", "jammy"))
        return os.path.normpath(os.path.join("dists", target, "Release"))

    at_switch = []

    def switch_factory(orig):
        def replace(src, dst, *a, **k):
            if os.path.abspath(dst) == os.path.join(repo, "dists", "jammy"):
                rel = os.path.normpath(os.path.join("dists", os.readlink(src), "Release"))
                at_switch.append((rel, rel in names()))
            return orig(src, dst, *a, **k)
        return replace

    with patched(os, "replace", switch_factory):
        rc, out = publier(debs("iota"))
    check("P3 : publication sous observation (code 0)", rc == 0, out)
    check("P3 : à la bascule de dists/jammy, l'instantané qu'il nomme est déjà dans SHA256SUMS",
          len(at_switch) == 1 and at_switch[0][1], at_switch)
    interrupted(debs("kappa"), depot, "sums")
    check("P3 : après une coupure dans sums(), dists/jammy nomme un instantané listé",
          current_release() in names(), current_release())
    rc, out = depot_main("verifier", repo, "--cle-publique", pub)
    check("P3 : verifier signale les fichiers non listés (code 1)", rc == 1 and "non listé dans SHA256SUMS" in out, out)
    rc, out = publier(os.path.join(t, "debs-kappa"))
    check("P3 : la publication coupée, rejouée, est publiée de nouveau (code 0)",
          rc == 0 and "à publier    fluid-ng-kappa" in out and "publié : jammy" in out, out)
    missing = sorted(served() - names())
    check("P3 : plus rien de servi hors de SHA256SUMS, dists/jammy compris", not missing
          and current_release() in names(), "\n".join(missing[:5]))
    check("P1 : SHA256SUMS final sans chemin en « . »", not dotted(), "\n".join(dotted()[:5]))
    rc, out = depot_main("verifier", repo, "--cle-publique", pub)
    check("verifier sur le dépôt final (code 0)", rc == 0, out)
    print(out.strip().splitlines()[-1] if out.strip() else "", flush=True)

    for h in (complete, signer):
        subprocess.run(["gpgconf", "--homedir", h, "--kill", "all"], capture_output=True)
    print("ESSAIS SOMMES : %s" % ("conformes" if not failed else "%d en échec" % len(failed)), flush=True)
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
