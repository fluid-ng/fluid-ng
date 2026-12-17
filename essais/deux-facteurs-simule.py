#!/usr/bin/env python3
"""Runs essais/deux-facteurs.py against a simulated server, on any machine, to exercise every branch before
the real run on the VM (nothing is run, installed or sent: every command and request is answered here):
zmprov, zmmailbox, dpkg, fluid-ng-2fa-config, SOAP (core Auth + Maldua, with or without patch 0001), IMAP.
The simulation encodes the expected behaviour; a second run (--maldua-casse) makes the server wrong in
each tested way, and the script must then report FAIL on those points and on no other: the simulator checks it,
and exits 0 when it is so, 1 otherwise (a point no longer reported, another one failing).
    python3 -I essais/deux-facteurs-simule.py essais/deux-facteurs.py [--maldua-casse]
With --maj, --avant-maj then --apres-maj on the same simulated server, an hour apart; with --maj --sans-extension,
mailboxd comes back from the upgrade without the extension, and --apres-maj must fail and keep the account.
"""
import hashlib, importlib.util, itertools, json, re, sys, types, uuid

path, broken = sys.argv[1], "--maldua-casse" in sys.argv
upgrade, no_extension = "--maj" in sys.argv, "--sans-extension" in sys.argv
sys.argv = [path, "--vm-jetable", "--paquet", "/tmp/fluid-ng-2fa_0.9.5-zcsng1_all.deb", "--temoin", "/tmp/temoin.jar"]
spec = importlib.util.spec_from_file_location("df", path)
df = importlib.util.module_from_spec(spec)
sys.modules["df"] = df
spec.loader.exec_module(df)

clock = [1_800_000_000.0]
df.time = types.SimpleNamespace(time=lambda: clock[0], sleep=lambda s: clock.__setitem__(0, clock[0] + s))
ids = itertools.count(1000)
S = {"installed": False, "link": None, "loaded": False, "starts": 0, "pid": 1, "cos": {}, "acc": {}, "mail": [],
     "tokens": {}, "conf": False, "mismatch": 0}
JAR, CONTROL = df.JAR, df.CONTROL
B32 = "GEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQ"


def restart():
    S["pid"] += 1
    S["loaded"] = S["link"] in (JAR, CONTROL)
    if S["loaded"]:
        S["starts"] += 1


def patched():
    return S["link"] == JAR and not broken


def tok(name, usage="AUTH"):
    t = "tok%d" % next(ids)
    S["tokens"][t] = (name, usage, S["acc"][name]["validity"])
    return t


def valid(t, usage="AUTH"):
    v = S["tokens"].get(t)
    return v and v[1] == usage and v[0] in S["acc"] and S["acc"][v[0]]["validity"] == v[2] and v[0]


def zm(cmd, stdin=None, timeout=900):
    c = " ".join(cmd)
    if c == "zmhostname":
        return 0, "vm.example.org\n"
    if c.startswith("zmprov -l gcf"):
        return 0, ""
    if c.startswith("zmprov -l ga"):
        name = cmd[3]
        a = S["acc"].get(name)
        if not a:
            return 2, "ERROR: account.NO_SUCH_ACCOUNT"
        out = ""
        if a["enabled"]:
            out += "zimbraTwoFactorAuthEnabled: TRUE\n"
        for m in a["methods"]:
            out += "zimbraTwoFactorAuthMethodEnabled: %s\n" % m
        for p in a["app"]:
            out += "zimbraAppSpecificPassword: x\n"
        return 0, out
    if c == "zmprov":
        out = ""
        for line in stdin.splitlines():
            w = line.split()
            if w[0] == "cc":
                cid = str(uuid.uuid4()); S["cos"][w[1]] = {"id": cid, "allowed": ["app"]}; out += cid + "\n"
            elif w[0] == "ca":
                S["acc"][w[1]] = {"pw": w[2], "enabled": False, "methods": [], "secret": None, "scratch": [], "app": [],
                                  "required": "zimbraFeatureTwoFactorAuthRequired" in w, "validity": 0, "code": None}
                out += str(uuid.uuid4()) + "\n"
            elif w[0] == "mc":
                S["cos"][w[1]]["allowed"] = w[3::2]
            elif w[0] == "da":
                S["acc"].pop(w[1], None)
            elif w[0] == "dc":
                S["cos"].pop(w[1], None)
        return 0, out
    if cmd[:2] == ["zmmailbox", "-z"] and cmd[4] == "search":
        return 0, "".join("  %d. %s   mess   x\n" % (i + 1, m[0]) for i, m in enumerate(S["mail"]) if m[1] == cmd[3])
    if cmd[:2] == ["zmmailbox", "-z"] and cmd[4] == "gm":
        m = next(m for m in S["mail"] if m[0] == cmd[5])
        return 0, "From: %s\nSubject: Request for two-factor authentication email address verification by %s\n\n" \
                  "Two-factor authentication email verification code: %s\n" % (m[2], m[2], m[3])
    if cmd[:2] == ["zmmailbox", "-z"] and cmd[4] == "gaf":
        # As on the VM: the first call gives up while mailboxd creates the mailbox (60 s), the next one answers.
        S.setdefault("gaf", {})[cmd[3]] = S.get("gaf", {}).get(cmd[3], 0) + 1
        if S["gaf"][cmd[3]] == 1:
            clock[0] += 60
            return 2, "ERROR: remote.TIMEOUT (https://vm.example.org:7071/service/admin/soap/) (cause: java.net.SocketTimeoutException Read timed out)"
        return (0, "/Inbox\n") if cmd[3] in S["acc"] else (1, "no such account")
    if c == "zmmailboxdctl restart":
        restart(); return 0, ""
    if cmd[:2] == ["sh", "-c"]:
        S["link"] = CONTROL; return 0, ""
    raise AssertionError("unexpected zm: %s" % c)


def sudo(*cmd, timeout=1800):
    c = " ".join(cmd)
    if cmd[0] == "dpkg" and cmd[1] == "-i":
        S["installed"] = True; S["conf"] = True
        if S["link"] == JAR:
            restart()
        return 0, ""
    if cmd[0] == "env" and cmd[2:4] == ("dpkg", "-i"):
        return 0, ""
    if cmd[:2] == ("dpkg", "--purge"):
        S["installed"] = S["conf"] = False; S["link"] = None; restart(); return 0, ""
    if cmd[0] == df.CONFIG:
        if cmd[1] == "install":
            S["link"] = JAR; restart(); return 0, "fluid-ng-2fa: active: extension loaded by mailboxd"
        if cmd[1] == "remove":
            S["link"] = None; restart()
            return 0, ("fluid-ng-2fa: removed: without the extension, Zimbra no longer asks for a second factor;"
                       " the enrollments stay in LDAP")
        if cmd[1] == "status":
            link = "oui" if S["link"] == JAR else "non"
            loaded = "oui" if S["loaded"] else "non"
            rc = 0 if link + loaded == "ouioui" else 3 if link == "non" and loaded != "oui" else 1
            return rc, "lien=%s\nautre=non\nmailboxd=oui\nchargee=%s\n" % (link, loaded)
    if cmd[:3] == ("grep", "-c", "-F"):
        return 0, "%d\n" % (S["mismatch"] if "match the named account" in cmd[3] else 0)
    if cmd[:2] == ("grep", "-c"):
        return 0, "%d\n" % S["starts"]
    if cmd[0] == "grep":
        return 0, "x INFO Initialized extension twofactorauth: com.btactic.twofactorauth.TwoFactorAuthExtension\n"
    if cmd[0] == "stat":
        return 0, "zimbra\n" if len(cmd) == 4 else "root:root 644\nroot:root 755\n"
    if cmd[0] == "readlink":
        return (0, S["link"] + "\n") if S["link"] else (1, "")
    if cmd[0] == "cat":
        return (0, "%d\n" % S["pid"]) if cmd[1].endswith("zmmailboxd_java.pid") else (1, "")
    if cmd[0] == "test":
        target = cmd[-1]
        exists = {"/etc/fluid-ng-2fa": S["conf"], JAR: S["installed"]}.get(target, False)
        return (0 if exists else 1), ""
    if cmd[0] == "sh" and "ecartes" in c:
        return 1, ""
    if cmd[0] in ("install", "rm", "sh") or cmd[0].endswith("zmfixperms"):
        return 0, ""
    raise AssertionError("unexpected sudo: %s" % c)


def sh(cmd, stdin=None, timeout=1800):
    if cmd[0] == "dpkg-query":
        return 0, "install ok installed" if S["installed"] else ""
    return 1, ""


def fault(code, why=""):
    return None, code, why


def soap(req, payload, token=None, **kw):
    t = lambda k: (payload.get(k) or {}).get("_content") if isinstance(payload.get(k), dict) else payload.get(k)
    if not S["loaded"] and req != "AuthRequest" and req != "GetInfoRequest":
        return fault("service.UNKNOWN_DOCUMENT")
    if req == "AuthRequest":
        name = payload["account"]["_content"]; a = S["acc"].get(name)
        required = S["loaded"] and a and (a["enabled"] or a["required"])
        if t("password") is not None:
            if t("password") != a["pw"]:
                return fault("account.AUTH_FAILED")
            if not required:
                return {"authToken": [{"_content": tok(name)}]}, None, None
            if not a["enabled"]:
                return fault("account.TWO_FACTOR_SETUP_REQUIRED")
            return {"authToken": [{"_content": tok(name, "2FA")}], "twoFactorAuthRequired": {"_content": True}}, None, None
        if valid(t("authToken"), "2FA") != name:
            return fault("account.AUTH_FAILED")
        code = t("twoFactorCode")
        ok = code in a["scratch"] or code == df.totp(a["secret"], int(clock[0]) // 30)
        if not ok:
            return fault("account.AUTH_FAILED", "invalid code")
        if code in a["scratch"] and not broken:
            a["scratch"].remove(code)
        return {"authToken": [{"_content": tok(name)}]}, None, None
    if req == "GetInfoRequest":
        n = valid(token)
        return ({"attrs": {"_attrs": {"name": "piege"}}, "name": n}, None, None) if n else fault("service.AUTH_REQUIRED")
    if req == "EnableTwoFactorAuthRequest":
        name, method = t("name"), t("method"); a = S["acc"][name]
        session = valid(token) if token else None
        if method == "email":
            if patched() and session != name:
                if not session:
                    return fault("service.AUTH_REQUIRED")
                S["mismatch"] += 1  # the reason goes to mailbox.log, the fault only says this:
                return fault("account.AUTH_FAILED", "authentication failed for []")
            sess = S["acc"][session]
            if t("password") is not None:
                sess["code"] = "C%011d" % next(ids)
                S["mail"].append((str(next(ids)), t("email"), session, sess["code"]))
                return {}, None, None
            if t("twoFactorCode") != sess["code"]:
                return fault("service.FAILURE", "Cannot validate the code")
            if not a["enabled"]:
                a["enabled"], a["secret"] = True, B32
            a["methods"].append("email")
            return {"authToken": [{"_content": tok(name)}]}, None, None
        if t("twoFactorCode") is None:
            if t("password") != a["pw"]:
                return fault("account.AUTH_FAILED")
            if patched() and a["enabled"] and session != name:
                return fault("service.AUTH_REQUIRED")
            a["secret"] = a["secret"] or B32
            return {"secret": [{"_content": a["secret"]}], "authToken": [{"_content": tok(name, "ENABLE")}]}, None, None
        if valid(t("authToken"), "ENABLE") != name or t("twoFactorCode") != df.totp(a["secret"], int(clock[0]) // 30):
            return fault("account.AUTH_FAILED")
        a["enabled"] = True; a["methods"].append("app"); a["validity"] += 1
        a["scratch"] = ["%08d" % next(ids) for _ in range(10)]
        return {"scratchCodes": [{"scratchCode": [{"_content": c} for c in a["scratch"]]}],
                "authToken": [{"_content": tok(name)}]}, None, None
    if req == "CreateAppSpecificPasswordRequest":
        n = valid(token); S["acc"][n]["app"].append("A%d" % next(ids))
        return {"pw": S["acc"][n]["app"][-1]}, None, None  # an attribute, as CreateAppSpecificPasswordResponse
    if req == "DisableTwoFactorAuthRequest":
        n = valid(token); a = S["acc"][n]
        if not n:
            return fault("service.AUTH_REQUIRED")
        if a["required"] and a["methods"] == ["app"] and not broken:
            return fault("account.AUTH_FAILED", "two-factor authentication is required")
        a["methods"].remove("app"); a["enabled"] = bool(a["methods"]); a["app"] = []
        return {}, None, None
    raise AssertionError("unexpected soap: %s" % req)


def imap_login(name, pw):
    a = S["acc"][name]
    if a["enabled"] and S["loaded"]:
        return None if pw in a["app"] or (broken and pw == a["pw"]) else "refused (AUTHENTICATIONFAILED)"
    return None if pw == a["pw"] else "refused"


def request(host, addr, p, method="GET", headers=None, body=None, port=443, tls=None, timeout=30):
    return 500, {}, b"service.AUTH_REQUIRED" if S["loaded"] else b"service.UNKNOWN_DOCUMENT"


real_soap, answers = df.soap, [
    (504, {"content-type": "text/html"}, b"<html><head><title>504 Gateway Time-out</title></head></html>"),
    (500, {"content-type": "application/json; charset=utf-8"},
     json.dumps({"Body": {"Fault": {"Reason": {"Text": "authentication failed for []"},
                                    "Detail": {"Error": {"Code": "account.AUTH_FAILED"}}}}}).encode()),
    (200, {"content-type": "application/json; charset=utf-8"},
     json.dumps({"Body": {"CreateAppSpecificPasswordResponse": {"pw": "x"}}}).encode())]
df.request = lambda *a, **k: answers.pop(0)
for want in (("HTTP 504", "text/html"), ("account.AUTH_FAILED", "authentication failed"), (None, None)):
    res, code, why = real_soap("CreateAppSpecificPasswordRequest", {})
    assert code == want[0] and (want[1] is None or want[1] in why), (code, why)
    assert want[0] or df.first(res, "pw") == "x"
print("soap(): non-JSON proxy answer, JSON fault with HTTP 500, JSON response: as expected")
df.zm, df.sudo, df.sh, df.soap, df.imap_login, df.request = zm, sudo, sh, soap, imap_login, request
df.ca_file = lambda: None
df.tls_context = lambda ca: None
if upgrade:
    import os, tempfile
    S.update(installed=True, link=JAR, loaded=True)
    state = os.path.join(tempfile.mkdtemp(), "enrolement-2fa.json")
    sys.argv = [path, "--vm-jetable", "--avant-maj", state]
    assert df.main() == 0, "--avant-maj failed"
    assert os.stat(state).st_mode & 0o777 == 0o600 and len(S["acc"]) == 1 and len(S["cos"]) == 1, "nothing kept"
    print("--avant-maj: account and class of service kept, state file in 0600")
    try:
        sys.argv = [path, "--vm-jetable", "--avant-maj", state]
        df.main()
        raise AssertionError("--avant-maj overwrote a state file")
    except SystemExit as e:
        assert "already exists" in str(e)
    clock[0] += 3600
    if no_extension:
        S["loaded"] = False
    df.results.clear()
    sys.argv = [path, "--vm-jetable", "--apres-maj", state]
    rc = df.main()
    if no_extension:
        assert rc == 1 and os.path.exists(state) and len(S["acc"]) == 1, "without the extension, --apres-maj must fail and keep all"
        assert df.results.count(False) >= 4, "without the extension: only %d FAIL" % df.results.count(False)
        print("--apres-maj without the extension: FAIL, account and state file kept: as expected")
    else:
        assert rc == 0 and not os.path.exists(state) and not S["acc"] and not S["cos"], "--apres-maj: nothing deleted"
        print("--apres-maj: same secret, scratch code, application password; all deleted afterwards: as expected")
    sys.exit(0)
df.hashlib = types.SimpleNamespace(sha256=lambda b=b"": hashlib.sha256(b"x"), sha1=hashlib.sha1, sha512=hashlib.sha512)
df.open = lambda *a, **k: types.SimpleNamespace(read=lambda: b"x")
df.os = types.SimpleNamespace(path=df.os.path, access=lambda *a: True, R_OK=4)
if not broken:
    sys.exit(df.main())
# The points the broken server makes wrong (patched(), the scratch code, Required, the main password on IMAP): the
# script must fail on each of them, and on nothing else.
BROKEN = sorted(["3 scratch code replayed", "3 main password refused on IMAP",
                 "3 Required: last method cannot be disabled", "5 defect 1 [package]", "5 defect 2 [package]"])
failed = []


def note(name, ok, detail, note=df.note):
    if not ok:
        failed.append(name)
    note(name, ok, detail)


df.note = note
rc = df.main()
if rc == 1 and sorted(failed) == BROKEN and not df.harnessed:
    print("--maldua-casse: FAIL on the %d points the server breaks, and on no other: as expected" % len(BROKEN))
    sys.exit(0)
print("--maldua-casse: NOT as expected: code %d; FAIL on %s; expected on %s; harness: %s"
      % (rc, sorted(failed), BROKEN, df.harnessed or "none"))
sys.exit(1)
