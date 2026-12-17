#!/bin/bash
# VM test: deleteMailbox must delete NO blob when the database transaction fails.
#
# Run as zimbra on a Zimbra/fluid-ng VM (never in production: the test creates
# and destroys a test account).
#
#   su - zimbra -c '/path/deletemailbox-echec-base.sh <domain>'
#
# Principle. We create a test account, deliver a few messages to it (so blobs on
# disk), then delete the account WHILE another transaction holds an exclusive
# lock on the row that deleteMailbox writes last in zimbra.deleted_account. The
# REPLACE INTO deleted_account of deleteMailbox runs into that lock and, after
# innodb_lock_wait_timeout, raises an error: the transaction is rolled back (success=false).
#
#   - FIXED build (0033): the blobs are listed before the transaction and deleted only
#     after the commit. Since the commit never happens, the .msg files are INTACT. => SUCCESS.
#   - UPSTREAM build (without 0033): the blobs are deleted before the database transaction. After
#     the rollback, the mailbox row and the index stay but the .msg files are GONE: mail
#     lost. The "blobs intact" assertion FAILS and exposes the defect.
#
# v3 (2026-11-10), from v2, after its run on the GA.9 (deleteAccount went through after 79 s, the lock released at 76 s):
# - the lock is on the account's row of zimbra.deleted_account, not on its row of zimbra.mailbox. In zm-mailbox
#   (c80d2bb), deleteMailbox runs deleteStore (the blobs, on the upstream build), then clearMailboxContent, then
#   DbMailbox.deleteMailbox, whose first write is "REPLACE INTO deleted_account …" for the account's email: the
#   statement waits on our lock and fails with "marking mailbox <id> as deleted". Nothing else in mailboxd writes that
#   row while the mailbox exists. The mailbox row, by contrast, is written by other threads under the mailbox's lock
#   (recordLastSoapAccess, updateMailboxStats at commit): one of them waiting on v2's lock held the mailbox lock, so
#   deleteMailbox started late, waited less than its 50 s, and went through when the lock was released. There is no
#   retry in between: none on MySQL in the DB layer (the retry wrappers only match SQLite's BUSY and LOCKED), none in
#   DeleteAccount, none in SoapProvisioning;
# - the failure must be that one: zmprov's error names "marking mailbox <id> as deleted", or mailbox.log does since
#   the call. A failure elsewhere (before deleteStore, it would leave the blobs on any build) stops the test with
#   neither verdict line;
# - the global innodb_lock_wait_timeout is read, never changed; the lock is held that long plus 120 s, and released as
#   soon as deleteAccount returns;
# - the deleted_account row the test puts, and the one the clean deletion leaves, are removed on every exit.
set -u

DOMAINE="${1:?throwaway domain expected as argument}"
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
echec() { printf '\n*** FAIL: %s ***\n' "$*"; exit 1; }
arret() { printf '\n*** STOP: %s ***\n' "$*"; exit 2; }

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
            && note "   account $COMPTE deleted at cleanup" \
            || note "   (warning) account $COMPTE not deleted at cleanup"
    fi
    CREE=""
    if [ -n "$LIGNE" ]; then
        "$MYSQL" -e "DELETE FROM zimbra.deleted_account WHERE email='$EMAIL';" 2>/dev/null \
            && note "   deleted_account row of $EMAIL removed at cleanup" \
            || note "   (warning) deleted_account row of $EMAIL not removed"
        LIGNE=""
    fi
    rm -f "/tmp/$LOCAL.del" "/tmp/$LOCAL.del2"
}
trap nettoyer EXIT

command -v "$ZMPROV" >/dev/null || arret "zmprov not found: run on a Zimbra VM."
[ "$(id -un)" = zimbra ] || arret "run as zimbra (su - zimbra)."

# ---------------------------------------------------------------------------
note "1. Creating the test account $COMPTE (no password: it never logs in)"
"$ZMPROV" ca "$COMPTE" '' >/dev/null || arret "account creation."
CREE=1

note "2. Delivering three messages (to create blobs)"
for i in 1 2 3; do
    eml=$(mktemp /tmp/$LOCAL.eml.XXXXXX)
    printf 'From: exp%d@%s\r\nTo: %s\r\nSubject: test blob %d\r\n\r\nbody %d\r\n' \
        "$i" "$DOMAINE" "$COMPTE" "$i" "$i" > "$eml"
    "$ZMMAILBOX" -z -m "$COMPTE" addMessage /Inbox "$eml" >/dev/null 2>&1 \
        || { rm -f "$eml"; arret "delivery of message $i."; }
    rm -f "$eml"
done

MBOXID=$("$MYSQL" -N -B -e \
    "SELECT id FROM zimbra.mailbox WHERE comment='$COMPTE';" 2>/dev/null | head -n1)
[ -n "$MBOXID" ] || arret "mailbox id not found for $COMPTE."
note "   mailbox id=$MBOXID"

# Blob directory: the store hierarchy holds the mailbox id as a component.
STOREDIR=$(find /opt/zimbra/store* -type d -name "$MBOXID" 2>/dev/null | head -n1)
[ -n "$STOREDIR" ] || arret "blob directory not found (store of mailbox $MBOXID)."
NB_AVANT=$(find "$STOREDIR" -type f -name '*.msg' | wc -l | tr -d ' ')
note "   blobs before: $NB_AVANT (.msg under $STOREDIR)"
[ "$NB_AVANT" -ge 1 ] || arret "no blob created; the test would prove nothing."

# ---------------------------------------------------------------------------
note "3. Exclusive lock on the account's deleted_account row, which deleteMailbox writes last"
ATTENTE=$("$MYSQL" -N -B -e "SELECT @@GLOBAL.innodb_lock_wait_timeout;" 2>/dev/null)
case $ATTENTE in ''|*[!0-9]*) arret "global innodb_lock_wait_timeout unreadable." ;; esac
TENUE=$((ATTENTE + 120))
note "   global innodb_lock_wait_timeout $ATTENTE s (read, not changed); lock held at most $TENUE s"
# The row deleteMailbox will REPLACE: put now (the mailbox exists, so mailboxd no longer touches it), then locked.
LIGNE=1
n=$("$MYSQL" -N -B -e "INSERT INTO zimbra.deleted_account (email, account_id, mailbox_id, deleted_at)
    SELECT '$EMAIL', account_id, id, UNIX_TIMESTAMP() FROM zimbra.mailbox WHERE id=$MBOXID;
    SELECT ROW_COUNT();" 2>&1 | tail -n 1)
[ "$n" = 1 ] || arret "deleted_account row of $EMAIL not put (\"$n\")."
"$MYSQL" <<SQL >/dev/null &
START TRANSACTION;
SELECT email FROM zimbra.deleted_account WHERE email='$EMAIL' FOR UPDATE;
SELECT '$MARQUE', SLEEP($TENUE);
ROLLBACK;
SQL
LOCK_PID=$!
sleep 2   # let the lock settle
w=$("$MYSQL" -N -B -e "SELECT COUNT(*) FROM information_schema.processlist WHERE info LIKE '%$MARQUE%' AND id <> CONNECTION_ID();" 2>/dev/null)
[ "$w" = 1 ] || arret "the lock's session is not there (\"$w\")."

# ---------------------------------------------------------------------------
note "4. Deleting the account through mailboxd during the lock (must FAIL on deleted_account)"
L0=$(wc -l < "$MBLOG" 2>/dev/null || echo 0)
t0=$(date +%s)
if "$ZMPROV" deleteAccount "$COMPTE" >/tmp/$LOCAL.del 2>&1; then
    arret "deleteAccount SUCCEEDED despite the lock ($(( $(date +%s) - t0 )) s, lock held $TENUE s): mailboxd's wait outlasted the lock; the test proves nothing."
fi
d=$(( $(date +%s) - t0 ))
relacher
note "   deleteAccount failed after $d s: $(tr '\n' ' ' < /tmp/$LOCAL.del | cut -c1-200)"
if grep -q "marking mailbox $MBOXID as deleted" /tmp/$LOCAL.del; then
    note "   the failure is the expected one (zmprov): marking mailbox $MBOXID as deleted"
elif tail -n +"$((L0 + 1))" "$MBLOG" 2>/dev/null | grep -q "marking mailbox $MBOXID as deleted"; then
    note "   the failure is the expected one (mailbox.log): marking mailbox $MBOXID as deleted"
else
    arret "deleteAccount failed somewhere other than on deleted_account: a failure before deleteStore would keep the blobs on any GA, the test proves nothing."
fi
tail -n +"$((L0 + 1))" "$MBLOG" 2>/dev/null | grep -m 2 -E 'Lock wait timeout|marking mailbox' | cut -c1-200 | sed 's/^/   mailbox.log: /'

# ---------------------------------------------------------------------------
note "5. Check: no blob deleted, mailbox row intact"
NB_APRES=$(find "$STOREDIR" -type f -name '*.msg' 2>/dev/null | wc -l | tr -d ' ')
ROW=$("$MYSQL" -N -B -e "SELECT COUNT(*) FROM zimbra.mailbox WHERE id=$MBOXID;" 2>/dev/null)
note "   blobs after the failure: $NB_APRES (were $NB_AVANT); mailbox rows: $ROW"
[ "$NB_APRES" = "$NB_AVANT" ] \
    || echec "blobs disappeared despite the rollback ($NB_AVANT -> $NB_APRES): MAIL LOSS (unfixed build?)."
[ "$ROW" = 1 ] || echec "the mailbox row changed although the transaction was rolled back."
note "   OK: the blobs survived the database failure."

# ---------------------------------------------------------------------------
note "6. Clean deletion through mailboxd, lock released"
if ! "$ZMPROV" deleteAccount "$COMPTE" >/tmp/$LOCAL.del2 2>&1; then
    arret "clean deleteAccount failed; the cleanup retries it."
fi
CREE=""
sleep 1
NB_FIN=$(find "$STOREDIR" -type f -name '*.msg' 2>/dev/null | wc -l | tr -d ' ')
note "   after clean deletion: $NB_FIN blob(s) left"
[ "$NB_FIN" = 0 ] || note "   (warning) .msg files remain under $STOREDIR; check."

printf '\n=== SUCCESS: the rolled-back transaction deleted no blob ===\n'
