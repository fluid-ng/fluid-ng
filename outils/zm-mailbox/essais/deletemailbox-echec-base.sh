#!/bin/bash
# Essai VM : deleteMailbox ne doit effacer AUCUN blob quand la transaction de base échoue.
#
# À lancer en tant que zimbra sur une VM Zimbra/fluid-ng (jamais en production : l'essai crée
# et détruit un compte de test).
#
#   su - zimbra -c '/chemin/deletemailbox-echec-base.sh <domaine>'
#
# Principe. On crée un compte de test, on lui dépose quelques messages (donc des blobs sur
# disque), puis on supprime le compte PENDANT qu'une autre transaction tient un verrou
# exclusif sur la ligne que deleteMailbox écrit en dernier dans zimbra.deleted_account. Le
# REPLACE INTO deleted_account de deleteMailbox bute sur ce verrou et, passé
# innodb_lock_wait_timeout, lève une erreur : la transaction est annulée (success=false).
#
#   - Build CORRIGÉ (0033) : les blobs sont relevés avant la transaction et effacés seulement
#     après le commit. Le commit n'ayant jamais lieu, les .msg sont INTACTS. => RÉUSSITE.
#   - Build AMONT (sans 0033) : les blobs sont effacés avant la transaction de base. Après
#     l'annulation, la ligne mailbox et l'index restent mais les .msg ont DISPARU : courrier
#     perdu. L'assertion « blobs intacts » ÉCHOUE et démasque le défaut.
#
# v3 (2026-11-10), from v2, after its run on the GA.9 (deleteAccount went through after 79 s, the lock released at 76 s):
# - the lock is on the account's row of zimbra.deleted_account, not on its row of zimbra.mailbox. In zm-mailbox
#   (c80d2bb), deleteMailbox runs deleteStore (the blobs, on the upstream build), then clearMailboxContent, then
#   DbMailbox.deleteMailbox, whose first write is « REPLACE INTO deleted_account … » for the account's email: the
#   statement waits on our lock and fails with « marking mailbox <id> as deleted ». Nothing else in mailboxd writes that
#   row while the mailbox exists. The mailbox row, by contrast, is written by other threads under the mailbox's lock
#   (recordLastSoapAccess, updateMailboxStats at commit): one of them waiting on v2's lock held the mailbox lock, so
#   deleteMailbox started late, waited less than its 50 s, and went through when the lock was released. There is no
#   retry in between: none on MySQL in the DB layer (the retry wrappers only match SQLite's BUSY and LOCKED), none in
#   DeleteAccount, none in SoapProvisioning;
# - the failure must be that one: zmprov's error names « marking mailbox <id> as deleted », or mailbox.log does since
#   the call. A failure elsewhere (before deleteStore, it would leave the blobs on any build) stops the essai with
#   neither verdict line;
# - the global innodb_lock_wait_timeout is read, never changed; the lock is held that long plus 120 s, and released as
#   soon as deleteAccount returns;
# - the deleted_account row the essai puts, and the one the clean deletion leaves, are removed on every exit.
set -u

DOMAINE="${1:?domaine jetable attendu en argument}"
LOCAL="essai-deletemailbox-$$"
COMPTE="$LOCAL@$DOMAINE"
EMAIL=$(printf '%s' "$COMPTE" | tr 'A-Z' 'a-z')   # deleteMailbox writes the email lowercased
MARQUE="essai-deletemailbox-$$"     # a literal in the lock's query (the client strips comments), to find its session
MYSQL=/opt/zimbra/bin/mysql
ZMPROV=/opt/zimbra/bin/zmprov
ZMMAILBOX=/opt/zimbra/bin/zmmailbox
MBLOG=/opt/zimbra/log/mailbox.log
LOCK_PID=""
CREE=""
LIGNE=""

note() { printf '[%s] %s\n' "$(date +%H:%M:%S)" "$*"; }
echec() { printf '\n*** ÉCHEC : %s ***\n' "$*"; exit 1; }
arret() { printf '\n*** ARRÊT : %s ***\n' "$*"; exit 2; }

relacher() {
    # Kill the lock's session (KILL rolls its transaction back), then the client.
    local id
    for id in $("$MYSQL" -N -B -e "SELECT id FROM information_schema.processlist WHERE info LIKE '%$MARQUE%' AND id <> CONNECTION_ID();" 2>/dev/null); do
        "$MYSQL" -e "KILL $id;" 2>/dev/null
    done
    if [ -n "$LOCK_PID" ]; then
        kill "$LOCK_PID" 2>/dev/null
        wait "$LOCK_PID" 2>/dev/null
        LOCK_PID=""
    fi
}

nettoyer() {
    relacher
    if [ -n "$CREE" ] && "$ZMPROV" ga "$COMPTE" zimbraId >/dev/null 2>&1; then
        "$ZMPROV" deleteAccount "$COMPTE" >/dev/null 2>&1 \
            && note "   compte $COMPTE supprimé au ménage" \
            || note "   (avertissement) compte $COMPTE pas supprimé au ménage"
    fi
    CREE=""
    if [ -n "$LIGNE" ]; then
        "$MYSQL" -e "DELETE FROM zimbra.deleted_account WHERE email='$EMAIL';" 2>/dev/null \
            && note "   ligne deleted_account de $EMAIL retirée au ménage" \
            || note "   (avertissement) ligne deleted_account de $EMAIL pas retirée"
        LIGNE=""
    fi
    rm -f "/tmp/$LOCAL.del" "/tmp/$LOCAL.del2"
}
trap nettoyer EXIT

command -v "$ZMPROV" >/dev/null || arret "zmprov introuvable : à lancer sur une VM Zimbra."
[ "$(id -un)" = zimbra ] || arret "à lancer en tant que zimbra (su - zimbra)."

# ---------------------------------------------------------------------------
note "1. Création du compte de test $COMPTE (sans mot de passe : il ne se connecte jamais)"
"$ZMPROV" ca "$COMPTE" '' >/dev/null || arret "création du compte."
CREE=1

note "2. Dépôt de trois messages (pour créer des blobs)"
for i in 1 2 3; do
    eml=$(mktemp /tmp/$LOCAL.eml.XXXXXX)
    printf 'From: exp%d@%s\r\nTo: %s\r\nSubject: essai blob %d\r\n\r\ncorps %d\r\n' \
        "$i" "$DOMAINE" "$COMPTE" "$i" "$i" > "$eml"
    "$ZMMAILBOX" -z -m "$COMPTE" addMessage /Inbox "$eml" >/dev/null 2>&1 \
        || { rm -f "$eml"; arret "dépôt du message $i."; }
    rm -f "$eml"
done

MBOXID=$("$MYSQL" -N -B -e \
    "SELECT id FROM zimbra.mailbox WHERE comment='$COMPTE';" 2>/dev/null | head -n1)
[ -n "$MBOXID" ] || arret "identifiant de boîte introuvable pour $COMPTE."
note "   boîte id=$MBOXID"

# Répertoire des blobs : la hiérarchie du store contient l'id de la boîte comme composant.
STOREDIR=$(find /opt/zimbra/store* -type d -name "$MBOXID" 2>/dev/null | head -n1)
[ -n "$STOREDIR" ] || arret "répertoire des blobs introuvable (store de la boîte $MBOXID)."
NB_AVANT=$(find "$STOREDIR" -type f -name '*.msg' | wc -l | tr -d ' ')
note "   blobs avant : $NB_AVANT (.msg sous $STOREDIR)"
[ "$NB_AVANT" -ge 1 ] || arret "aucun blob créé ; l'essai ne prouverait rien."

# ---------------------------------------------------------------------------
note "3. Verrou exclusif sur la ligne deleted_account du compte, que deleteMailbox écrit en dernier"
ATTENTE=$("$MYSQL" -N -B -e "SELECT @@GLOBAL.innodb_lock_wait_timeout;" 2>/dev/null)
case $ATTENTE in ''|*[!0-9]*) arret "innodb_lock_wait_timeout global illisible." ;; esac
TENUE=$((ATTENTE + 120))
note "   innodb_lock_wait_timeout global $ATTENTE s (lu, pas changé) ; verrou tenu au plus $TENUE s"
# The row deleteMailbox will REPLACE: put now (the mailbox exists, so mailboxd no longer touches it), then locked.
LIGNE=1
n=$("$MYSQL" -N -B -e "INSERT INTO zimbra.deleted_account (email, account_id, mailbox_id, deleted_at)
    SELECT '$EMAIL', account_id, id, UNIX_TIMESTAMP() FROM zimbra.mailbox WHERE id=$MBOXID;
    SELECT ROW_COUNT();" 2>&1 | tail -n 1)
[ "$n" = 1 ] || arret "ligne deleted_account de $EMAIL non posée (« $n »)."
"$MYSQL" <<SQL >/dev/null &
START TRANSACTION;
SELECT email FROM zimbra.deleted_account WHERE email='$EMAIL' FOR UPDATE;
SELECT '$MARQUE', SLEEP($TENUE);
ROLLBACK;
SQL
LOCK_PID=$!
sleep 2   # laisser le verrou se poser
w=$("$MYSQL" -N -B -e "SELECT COUNT(*) FROM information_schema.processlist WHERE info LIKE '%$MARQUE%' AND id <> CONNECTION_ID();" 2>/dev/null)
[ "$w" = 1 ] || arret "la session du verrou n'est pas là (« $w »)."

# ---------------------------------------------------------------------------
note "4. Suppression du compte par mailboxd pendant le verrou (doit ÉCHOUER sur deleted_account)"
L0=$(wc -l < "$MBLOG" 2>/dev/null || echo 0)
t0=$(date +%s)
if "$ZMPROV" deleteAccount "$COMPTE" >/tmp/$LOCAL.del 2>&1; then
    arret "deleteAccount a RÉUSSI malgré le verrou ($(( $(date +%s) - t0 )) s, verrou tenu $TENUE s) : l'attente de mailboxd a dépassé le verrou ; l'essai ne prouve rien."
fi
d=$(( $(date +%s) - t0 ))
relacher
note "   deleteAccount a échoué après $d s : $(tr '\n' ' ' < /tmp/$LOCAL.del | cut -c1-200)"
if grep -q "marking mailbox $MBOXID as deleted" /tmp/$LOCAL.del; then
    note "   l'échec est celui attendu (zmprov) : marking mailbox $MBOXID as deleted"
elif tail -n +"$((L0 + 1))" "$MBLOG" 2>/dev/null | grep -q "marking mailbox $MBOXID as deleted"; then
    note "   l'échec est celui attendu (mailbox.log) : marking mailbox $MBOXID as deleted"
else
    arret "deleteAccount a échoué ailleurs que sur deleted_account : un échec avant deleteStore garderait les blobs sur toute GA, l'essai ne prouve rien."
fi
tail -n +"$((L0 + 1))" "$MBLOG" 2>/dev/null | grep -m 2 -E 'Lock wait timeout|marking mailbox' | cut -c1-200 | sed 's/^/   mailbox.log : /'

# ---------------------------------------------------------------------------
note "5. Vérification : aucun blob effacé, ligne mailbox intacte"
NB_APRES=$(find "$STOREDIR" -type f -name '*.msg' 2>/dev/null | wc -l | tr -d ' ')
ROW=$("$MYSQL" -N -B -e "SELECT COUNT(*) FROM zimbra.mailbox WHERE id=$MBOXID;" 2>/dev/null)
note "   blobs après l'échec : $NB_APRES (étaient $NB_AVANT) ; lignes mailbox : $ROW"
[ "$NB_APRES" = "$NB_AVANT" ] \
    || echec "des blobs ont disparu malgré l'annulation ($NB_AVANT -> $NB_APRES) : PERTE DE COURRIER (build non corrigé ?)."
[ "$ROW" = 1 ] || echec "la ligne mailbox a changé alors que la transaction a été annulée."
note "   OK : les blobs ont survécu à l'échec de la base."

# ---------------------------------------------------------------------------
note "6. Suppression propre par mailboxd, verrou relâché"
if ! "$ZMPROV" deleteAccount "$COMPTE" >/tmp/$LOCAL.del2 2>&1; then
    arret "deleteAccount propre a échoué ; le ménage le retente."
fi
CREE=""
sleep 1
NB_FIN=$(find "$STOREDIR" -type f -name '*.msg' 2>/dev/null | wc -l | tr -d ' ')
note "   après suppression propre : $NB_FIN blob(s) restant(s)"
[ "$NB_FIN" = 0 ] || note "   (avertissement) des .msg subsistent sous $STOREDIR ; vérifier."

printf '\n=== RÉUSSITE : la transaction annulée n'"'"'a effacé aucun blob ===\n'
