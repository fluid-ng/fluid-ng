#!/bin/bash
# Read-only: the CalDAV data sources, and the sources with SMTP enabled, whose host resolves to a local or private
# address. Since patch 0085 (GA 135), these sources fail as POP3 and IMAP have since 0030, unless the network
# is in zimbra_data_source_target_whitelist. Changes nothing: zmprov reads (gaa, ga, gds), zmlocalconfig reads, name
# resolution is the machine's. No password is read or written: the output of gds goes through a
# filter that keeps only the name, the type, the host, the state and the SMTP host.
# Usage, as root on the mail server:   bash sources-donnees-reseaux.sh
# Output: one line per source to handle, then "to handle: N of M source(s) of M account(s)". Code 0 when the
# read is complete; 2 when it is not (not root, no zmprov, no account, blacklist read empty,
# zmprov -f that stops or returns fewer accounts than gaa): never "to handle: 0" on a read that failed.
set -u
[ "$(id -u)" = 0 ] || { echo "stop: run as root"; exit 2; }
[ -x /opt/zimbra/bin/zmprov ] || { echo "stop: /opt/zimbra/bin/zmprov missing"; exit 2; }
T=$(mktemp -d /tmp/sources-reseaux.XXXXXX) || exit 2
trap 'rm -rf "$T"' EXIT
chmod 755 "$T"
# one zmprov for all accounts (one JVM); "-l" stays IN the -c string (otherwise su would take it as its own)
su - zimbra -c 'zmprov -l gaa' 2> /dev/null | grep -v '^$' > "$T/comptes" || true
n=$(wc -l < "$T/comptes")
[ "$n" -gt 0 ] || { echo "stop: no account read by zmprov gaa"; exit 2; }
# per account: "ga <account> zimbraId" opens a "# name <account>" block, then "gds <account>" returns its sources
: > "$T/commandes"
while IFS= read -r compte; do
    printf 'ga %s zimbraId\ngds %s\n' "$compte" "$compte" >> "$T/commandes"
done < "$T/comptes"
chmod 644 "$T/commandes"
lc() { su - zimbra -c "zmlocalconfig -m nokey $1" 2> /dev/null | head -n 1; }
BL=$(lc zimbra_data_source_target_blacklist); WL=$(lc zimbra_data_source_target_whitelist)
# its default value is filled: a blacklist read empty is a failed read, not a network with nothing forbidden
[ -n "$BL" ] || { echo "stop: zimbra_data_source_target_blacklist read empty (did zmlocalconfig fail?)"; exit 2; }
su - zimbra -c "zmprov -l -f $T/commandes" > "$T/lecture" 2> "$T/erreurs"
rc=$?
[ "$rc" = 0 ] || { echo "stop: zmprov -f returned code $rc; $(head -n 1 "$T/erreurs" | cut -c1-160)"; exit 2; }
python3 -I -c '
import ipaddress, re, socket, sys
bl, wl, ncomptes = sys.argv[1], sys.argv[2], int(sys.argv[3])
def ranges(v):
    out = []
    for r in v.split(","):
        r = r.strip()
        if r:
            try:
                out.append(ipaddress.ip_network(r, strict=False))
            except ValueError:
                pass
    return out
BL, WL = ranges(bl), ranges(wl)
def classe(h):
    """Why the host is refused, or None, or "?" when it does not resolve (the same rule as the check of 0030)."""
    try:
        infos = socket.getaddrinfo(h, None)
    except OSError:
        return "?"
    why = None
    for inf in infos:
        a = ipaddress.ip_address(inf[4][0])
        if any(a in n for n in WL):
            continue
        if a.is_unspecified or a.is_loopback:
            why = why or "loopback (%s)" % a
        elif a.is_link_local or a.is_multicast:
            why = why or "link-local or multicast (%s)" % a
        elif any(a in n for n in BL):
            why = why or "private network (%s)" % a
    return why
blocks, cur = [], None
for line in sys.stdin.read().splitlines():
    line = re.sub(r"^(prov> )+", "", line)
    if line.startswith("# name "):
        cur = {"name": line[7:].strip()}
        blocks.append(cur)
    elif cur is not None and ":" in line and not line.startswith("#"):
        k, v = line.split(":", 1)
        if k in ("zimbraDataSourceType", "zimbraDataSourceHost", "zimbraDataSourceEnabled", "zimbraDataSourceSmtpEnabled", "zimbraDataSourceSmtpHost", "zimbraId"):
            cur[k] = v.strip()
    elif cur is not None and line.startswith("# type "):
        cur["type"] = line[7:].strip()
compte, total, flagged, lus = "", 0, [], 0
for b in blocks:
    if "zimbraId" in b and "type" not in b and "zimbraDataSourceType" not in b:
        compte = b["name"]
        lus += 1
        continue
    total += 1
    typ = b.get("zimbraDataSourceType") or b.get("type", "?")
    for quoi, h in (("host", b.get("zimbraDataSourceHost")), ("SMTP", b.get("zimbraDataSourceSmtpHost") if b.get("zimbraDataSourceSmtpEnabled", "").upper() == "TRUE" else None)):
        if not h:
            continue
        if quoi == "host" and typ not in ("caldav",):
            continue
        c = classe(h)
        if c:
            flagged.append((compte, b["name"], typ, quoi, h, c, b.get("zimbraDataSourceEnabled", "")))
if lus != ncomptes:
    print("stop: %d account(s) read out of %d (zmprov -f incomplete): no conclusion drawn" % (lus, ncomptes))
    sys.exit(2)
for compte, nom, typ, quoi, h, c, etat in flagged:
    print("%s | %s | %s | %s %s | %s%s" % (compte, nom, typ, quoi, h, "does not resolve" if c == "?" else c, "" if etat.upper() == "TRUE" else " | source disabled"))
print("to handle: %d of %d source(s) of %d account(s)" % (len(flagged), total, ncomptes))
' "$BL" "${WL:-}" "$n" < "$T/lecture"
exit $?
