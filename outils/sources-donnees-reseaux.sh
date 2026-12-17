#!/bin/bash
# Lecture seule : les sources de données CalDAV et les sources dont le SMTP est actif dont l'hôte se résout en adresse
# locale ou privée. Depuis le patch 0085 (GA 135), ces sources tombent comme POP3 et IMAP depuis 0030, sauf si le réseau
# est dans zimbra_data_source_target_whitelist. Ne change rien : zmprov lit (gaa, ga, gds), zmlocalconfig lit, la
# résolution des noms est celle de la machine. Aucun mot de passe n'est lu ni écrit : la sortie de gds passe par un
# filtre qui ne garde que le nom, le type, l'hôte, l'état et l'hôte SMTP.
# Usage, en root sur le serveur de courrier :   bash sources-donnees-reseaux.sh
# Sortie : une ligne par source à traiter, puis « à traiter : N sur M source(s) de M compte(s) ». Code 0 quand la
# lecture est complète ; 2 quand elle ne l'est pas (pas root, pas de zmprov, aucun compte, liste noire lue vide,
# zmprov -f qui s'arrête ou qui rend moins de comptes que gaa) : jamais « à traiter : 0 » sur une lecture qui a échoué.
set -u
[ "$(id -u)" = 0 ] || { echo "arrêt : à lancer en root"; exit 2; }
[ -x /opt/zimbra/bin/zmprov ] || { echo "arrêt : /opt/zimbra/bin/zmprov absent"; exit 2; }
T=$(mktemp -d /tmp/sources-reseaux.XXXXXX) || exit 2
trap 'rm -rf "$T"' EXIT
chmod 755 "$T"
# un seul zmprov pour tous les comptes (une JVM) ; « -l » reste DANS la chaîne de -c (su le prendrait pour le sien sinon)
su - zimbra -c 'zmprov -l gaa' 2> /dev/null | grep -v '^$' > "$T/comptes" || true
n=$(wc -l < "$T/comptes")
[ "$n" -gt 0 ] || { echo "arrêt : aucun compte lu par zmprov gaa"; exit 2; }
# par compte : « ga <compte> zimbraId » ouvre un bloc « # name <compte> », puis « gds <compte> » rend ses sources
: > "$T/commandes"
while IFS= read -r compte; do
    printf 'ga %s zimbraId\ngds %s\n' "$compte" "$compte" >> "$T/commandes"
done < "$T/comptes"
chmod 644 "$T/commandes"
lc() { su - zimbra -c "zmlocalconfig -m nokey $1" 2> /dev/null | head -n 1; }
BL=$(lc zimbra_data_source_target_blacklist); WL=$(lc zimbra_data_source_target_whitelist)
# sa valeur par défaut est remplie : une liste noire lue vide est une lecture ratée, pas un réseau sans interdit
[ -n "$BL" ] || { echo "arrêt : zimbra_data_source_target_blacklist lue vide (zmlocalconfig a échoué ?)"; exit 2; }
su - zimbra -c "zmprov -l -f $T/commandes" > "$T/lecture" 2> "$T/erreurs"
rc=$?
[ "$rc" = 0 ] || { echo "arrêt : zmprov -f a rendu le code $rc ; $(head -n 1 "$T/erreurs" | cut -c1-160)"; exit 2; }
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
            why = why or "boucle locale (%s)" % a
        elif a.is_link_local or a.is_multicast:
            why = why or "lien local ou multicast (%s)" % a
        elif any(a in n for n in BL):
            why = why or "réseau privé (%s)" % a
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
    for quoi, h in (("hôte", b.get("zimbraDataSourceHost")), ("SMTP", b.get("zimbraDataSourceSmtpHost") if b.get("zimbraDataSourceSmtpEnabled", "").upper() == "TRUE" else None)):
        if not h:
            continue
        if quoi == "hôte" and typ not in ("caldav",):
            continue
        c = classe(h)
        if c:
            flagged.append((compte, b["name"], typ, quoi, h, c, b.get("zimbraDataSourceEnabled", "")))
if lus != ncomptes:
    print("arrêt : %d compte(s) lus sur %d (zmprov -f incomplet) : aucune conclusion tirée" % (lus, ncomptes))
    sys.exit(2)
for compte, nom, typ, quoi, h, c, etat in flagged:
    print("%s | %s | %s | %s %s | %s%s" % (compte, nom, typ, quoi, h, "ne se résout pas" if c == "?" else c, "" if etat.upper() == "TRUE" else " | source désactivée"))
print("à traiter : %d sur %d source(s) de %d compte(s)" % (len(flagged), total, ncomptes))
' "$BL" "${WL:-}" "$n" < "$T/lecture"
exit $?
