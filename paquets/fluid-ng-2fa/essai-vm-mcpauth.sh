#!/bin/bash
# SPDX-License-Identifier: AGPL-3.0-or-later
# Test on a Zimbra 10.1.21 VM that carries fluid-ng-2fa with patch 0006 (McpAuth): the MCP gateway's access
# without an application password, for an account with or without two-factor authentication.
#
# Run as a user with sudo, on the VM, after "zmmailboxdctl restart". It creates throwaway accounts
# (mcpa1, mcpa2 and mcpa3 in the given domain) and deletes them; it reads the domain's test accounts from a file of
# "name [address] password" lines (the account with two-factor authentication: "avec2fa", its TOTP secret "avec2fa_secret_TOTP")
# without ever showing them. No secret, no token, no password is written to the output.
#
#   essai-vm-mcpauth.sh <domain> <test accounts file>
set -u
DOMAIN=${1:?usage: essai-vm-mcpauth.sh domain test-accounts-file}
ACCOUNTS=${2:?usage: essai-vm-mcpauth.sh domain test-accounts-file}
W=$(mktemp -d)
trap 'rm -rf "${W:?}"' EXIT
Z='sudo su - zimbra -c'
failed=0
echo "installed jar: $(sudo sha256sum /usr/lib/fluid-ng-2fa/zetatwofactorauth.jar | cut -d' ' -f1)"
ok() { echo "ok: $*"; }
ko() { echo "FAIL: $*"; failed=1; }
zm() { $Z "$1" 2>&1; }
ADMIN_SOAP=https://127.0.0.1:7073/service/admin/soap/
USER_SOAP=https://127.0.0.1/service/soap
IP=$(hostname -I | awk '{print $1}')

soap() { # soap <url> <json>: HTTP code, response in $W/rep.json
  curl -sk --max-time 25 -o "$W/rep.json" -w '%{http_code}' -H 'Content-Type: application/json' -d "$2" "$1"
}
jget() { # jget <python expr on d>: on $W/rep.json
  python3 -c "
import json,sys
d=json.load(open('$W/rep.json')); b=d['Body']
$1" 2>/dev/null
}
fault() { jget "f=b.get('Fault'); print(f['Detail']['Error']['Code'] if f else 'none')"; }
password_of() { python3 - "$ACCOUNTS" "$1" <<'PY'
import sys
for line in open(sys.argv[1]):
    k=line.split()
    if len(k)>=2 and k[0]==sys.argv[2]: print(k[-1]); break
PY
}
totp() { python3 - "$1" <<'PY'
import base64,hmac,hashlib,struct,sys,time
s=sys.argv[1].replace(' ','').upper(); s+='='*(-len(s)%8)
h=hmac.new(base64.b32decode(s),struct.pack('>Q',int(time.time())//30),hashlib.sha1).digest()
o=h[-1]&15; print('%06d'%((struct.unpack('>I',h[o:o+4])[0]&0x7fffffff)%1000000))
PY
}
login() { # login <account> <password> [TOTP secret]: session token in $W/session, or nothing
  : >"$W/session"
  soap $USER_SOAP "{\"Body\":{\"AuthRequest\":{\"_jsns\":\"urn:zimbraAccount\",\"account\":{\"by\":\"name\",\"_content\":\"$1\"},\"password\":{\"_content\":\"$2\"}}}}" >/dev/null
  if [ -n "${3:-}" ]; then
    local tfa
    tfa=$(jget "print(b['AuthResponse']['authToken'][0]['_content'])")
    soap $USER_SOAP "{\"Body\":{\"AuthRequest\":{\"_jsns\":\"urn:zimbraAccount\",\"account\":{\"by\":\"name\",\"_content\":\"$1\"},\"authToken\":{\"_content\":\"$tfa\"},\"twoFactorCode\":{\"_content\":\"$(totp "$3")\"}}}}" >/dev/null
  fi
  jget "print(b['AuthResponse']['authToken'][0]['_content'])" >"$W/session"
}
withsession() { # withsession <token> <json body of the request>
  soap $USER_SOAP "{\"Header\":{\"context\":{\"_jsns\":\"urn:zimbra\",\"authToken\":\"$1\"}},\"Body\":$2}"
}
create_secret() { # create_secret <token> <name>: the secret in $W/secret, the refusal code on stdout
  : >"$W/secret"
  withsession "$1" "{\"CreateMcpSecretRequest\":{\"_jsns\":\"urn:zimbraAccount\",\"name\":\"$2\"}}" >/dev/null
  jget "print(b['CreateMcpSecretResponse']['secret'][0]['_content'])" >"$W/secret"
  cat "$W/secret" >>"$W/allsecrets"; echo >>"$W/allsecrets"
  fault
}
mcpauth() { # mcpauth <url> <account> <name> <secret>: the HTTP code, the token in $W/mcptoken
  : >"$W/mcptoken"
  local code
  code=$(soap "$1" "{\"Header\":{\"context\":{\"_jsns\":\"urn:zimbra\"}},\"Body\":{\"McpAuthRequest\":{\"_jsns\":\"urn:zimbraAccount\",\"account\":\"$2\",\"name\":\"$3\",\"secret\":\"$4\"}}}")
  jget "print(b['McpAuthResponse']['authToken'][0]['_content'])" >"$W/mcptoken"
  echo "$code"
}
newaccount() { zm "zmprov ca $1@$DOMAIN '$2'" >/dev/null; }
NAME="MCP — test"

echo "== an account without two-factor authentication"
A=mcpa1@$DOMAIN; PW1=$(openssl rand -hex 12)A1
newaccount mcpa1 "$PW1"
login "$A" "$PW1"
[ -s "$W/session" ] && ok "account session" || ko "no session"
r=$(create_secret "$(cat "$W/session")" "$NAME")
[ -s "$W/secret" ] && ok "CreateMcpSecret: a secret, without two-factor authentication, without a class that offers it ($r)" || ko "CreateMcpSecret refused: $r"
SECRET=$(cat "$W/secret")
[ "${#SECRET}" -eq 48 ] && ok "the secret is 192 bits long (48 hexadecimal digits)" || ko "length ${#SECRET}"
r=$(create_secret "$(cat "$W/session")" "$NAME"); [ ! -s "$W/secret" ] && ok "the same name a second time: refused ($r)" || ko "the same name was accepted"
withsession "$(cat "$W/session")" '{"ListMcpSecretsRequest":{"_jsns":"urn:zimbraAccount"}}' >/dev/null
l=$(jget "print(json.dumps(b['ListMcpSecretsResponse']))")
n=$(jget "print(len(b['ListMcpSecretsResponse']['secret']))")
case "$l" in *"$SECRET"*) ko "the list shows the secret" ;; *) [ "$n" = 1 ] && ok "ListMcpSecrets: the name, never the secret" || ko "list: $n entries" ;; esac

echo "== McpAuth"
[ "$(mcpauth $ADMIN_SOAP "$A" "$NAME" "$SECRET")" = 200 ] && [ -s "$W/mcptoken" ] && ok "right secret on 7073: a token" || ko "right secret refused: $(fault)"
MCP=$(cat "$W/mcptoken")
withsession "$MCP" '{"GetInfoRequest":{"_jsns":"urn:zimbraAccount"}}' >/dev/null
[ "$(jget "print(b['GetInfoResponse']['name'])")" = "$A" ] && ok "the token opens the account (GetInfo)" || ko "GetInfo: $(fault)"
withsession "$MCP" '{"GetFolderRequest":{"_jsns":"urn:zimbraMail"}}' >/dev/null; [ "$(fault)" = none ] && ok "the token reads the folders" || ko "GetFolder: $(fault)"
withsession "$MCP" '{"GetAllAccountsRequest":{"_jsns":"urn:zimbraAdmin"}}' >/dev/null
soap https://127.0.0.1:7071/service/admin/soap/ "{\"Header\":{\"context\":{\"_jsns\":\"urn:zimbra\",\"authToken\":\"$MCP\"}},\"Body\":{\"GetAllAccountsRequest\":{\"_jsns\":\"urn:zimbraAdmin\"}}}" >/dev/null
[ "$(fault)" = service.PERM_DENIED ] && ok "the token does not open administration (PERM_DENIED)" || ko "administration: $(fault)"
exp=$(python3 - "$MCP" <<'PY'
import sys,time
t=bytes.fromhex(sys.argv[1].split('_')[2]).decode()
d={}
for x in t.strip(';').split(';'):
    if '=' in x:
        k,v=x.split('=',1); d[k]=v.split(':',1)[1] if ':' in v and v.split(':',1)[0].isdigit() else v
print(int((int(d['exp'])-time.time()*1000)/1000))
PY
)
[ "${exp:-0}" -gt 200 ] && [ "${exp:-0}" -le 300 ] && ok "the token lasts 5 minutes (${exp} s left)" || ko "token lifetime: ${exp:-?} s"
r=$(create_secret "$MCP" "MCP — other"); [ ! -s "$W/secret" ] && [ "$r" = service.PERM_DENIED ] && ok "a session made by McpAuth does not make a secret ($r)" || ko "a McpAuth token made a secret ($r)"

echo "== the refusals are all the same"
codes=""
for t in "wrong secret|$A|$NAME|wrong" "wrong name|$A|other|$SECRET" "unknown account|nobody-$(openssl rand -hex 6)@$DOMAIN|$NAME|$SECRET"; do
  IFS='|' read -r what who nm sec <<<"$t"
  c=$(mcpauth $ADMIN_SOAP "$who" "$nm" "$sec"); f=$(fault); codes="$codes $f"
  [ "$c" = 500 ] && [ "$f" = account.AUTH_FAILED ] && ok "$what: AUTH_FAILED" || ko "$what: $c $f"
done
echo "== port and address"
c=$(mcpauth $USER_SOAP "$A" "$NAME" "$SECRET"); [ ! -s "$W/mcptoken" ] && ok "through the proxy (443): refused ($(fault))" || ko "443 accepted"
c=$(mcpauth https://127.0.0.1:7071/service/admin/soap/ "$A" "$NAME" "$SECRET"); [ ! -s "$W/mcptoken" ] && ok "through the administration port (7071): refused ($(fault))" || ko "7071 accepted"
c=$(mcpauth https://$IP:7073/service/admin/soap/ "$A" "$NAME" "$SECRET"); [ ! -s "$W/mcptoken" ] && ok "on 7073 through the server's address, not loopback: refused ($(fault))" || ko "server's address accepted"
echo "== the secret is a password nowhere"
soap $USER_SOAP "{\"Body\":{\"AuthRequest\":{\"_jsns\":\"urn:zimbraAccount\",\"account\":{\"by\":\"name\",\"_content\":\"$A\"},\"password\":{\"_content\":\"$SECRET\"}}}}" >/dev/null; [ "$(fault)" = account.AUTH_FAILED ] && ok "AuthRequest (443)" || ko "AuthRequest 443: $(fault)"
soap $ADMIN_SOAP "{\"Body\":{\"AuthRequest\":{\"_jsns\":\"urn:zimbraAccount\",\"account\":{\"by\":\"name\",\"_content\":\"$A\"},\"password\":{\"_content\":\"$SECRET\"}}}}" >/dev/null; [ "$(fault)" = account.AUTH_FAILED ] && ok "AuthRequest on 7073, the SMTP path" || ko "AuthRequest 7073: $(fault)"
imap=$(printf 'a1 LOGIN %s %s\r\na2 LOGOUT\r\n' "$A" "$SECRET" | timeout 15 openssl s_client -quiet -connect 127.0.0.1:993 2>/dev/null | grep -E '^a1' | cut -c1-12)
case "$imap" in "a1 NO"*) ok "IMAP" ;; *) ko "IMAP: $imap" ;; esac
smtp=$(python3 - "$A" "$SECRET" <<'PY'
import smtplib,ssl,sys
try:
    s=smtplib.SMTP('127.0.0.1',587,timeout=15); s.ehlo(); s.starttls(context=ssl._create_unverified_context()); s.ehlo(); s.login(sys.argv[1],sys.argv[2]); print('ACCEPTED')
except smtplib.SMTPAuthenticationError as e: print(e.smtp_code)
except Exception as e: print(type(e).__name__)
PY
)
[ "$smtp" = 535 ] && ok "SMTP (587): 535" || ko "SMTP: $smtp"

echo "== revocation"
withsession "$(cat "$W/session")" "{\"RevokeMcpSecretRequest\":{\"_jsns\":\"urn:zimbraAccount\",\"name\":\"$NAME\"}}" >/dev/null
[ "$(jget "print(b['RevokeMcpSecretResponse']['removed'])")" = True ] && ok "RevokeMcpSecret: removed" || ko "revocation: $(fault)"
mcpauth $ADMIN_SOAP "$A" "$NAME" "$SECRET" >/dev/null; [ ! -s "$W/mcptoken" ] && ok "the revoked secret is refused" || ko "the revoked secret still works"

echo "== a password changed by the administrator (zmprov sp)"
r=$(create_secret "$(cat "$W/session")" "$NAME"); SECRET=$(cat "$W/secret")
mcpauth $ADMIN_SOAP "$A" "$NAME" "$SECRET" >/dev/null; [ -s "$W/mcptoken" ] && ok "before: accepted" || ko "before: refused ($r)"
PW1=$(openssl rand -hex 12)B2; zm "zmprov sp $A '$PW1'" >/dev/null
mcpauth $ADMIN_SOAP "$A" "$NAME" "$SECRET" >/dev/null; [ ! -s "$W/mcptoken" ] && ok "after: refused" || ko "after zmprov sp: accepted"

echo "== a password changed by the user (ChangePasswordRequest)"
login "$A" "$PW1"; r=$(create_secret "$(cat "$W/session")" "$NAME"); SECRET=$(cat "$W/secret")
mcpauth $ADMIN_SOAP "$A" "$NAME" "$SECRET" >/dev/null; [ -s "$W/mcptoken" ] && ok "before: accepted" || ko "before: refused ($r)"
PW2=$(openssl rand -hex 12)C3
withsession "$(cat "$W/session")" "{\"ChangePasswordRequest\":{\"_jsns\":\"urn:zimbraAccount\",\"account\":{\"by\":\"name\",\"_content\":\"$A\"},\"oldPassword\":{\"_content\":\"$PW1\"},\"password\":{\"_content\":\"$PW2\"}}}" >/dev/null
f=$(fault)
if [ "$f" = none ]; then
  mcpauth $ADMIN_SOAP "$A" "$NAME" "$SECRET" >/dev/null; [ ! -s "$W/mcptoken" ] && ok "after the change by the user: refused" || ko "after ChangePasswordRequest: accepted"
else
  ko "ChangePasswordRequest: $f ($(jget "print(b['Fault']['Reason']['Text'][:80])"))"
fi
zm "zmprov da $A" >/dev/null

echo "== a deleted account loses its secrets"
B=mcpa2@$DOMAIN; PW=$(openssl rand -hex 12)A1; newaccount mcpa2 "$PW"; login "$B" "$PW"; create_secret "$(cat "$W/session")" "$NAME" >/dev/null; SECRET=$(cat "$W/secret")
mcpauth $ADMIN_SOAP "$B" "$NAME" "$SECRET" >/dev/null; [ -s "$W/mcptoken" ] && ok "before the deletion: accepted" || ko "before: refused"
zm "zmprov da $B" >/dev/null; newaccount mcpa2 "$PW"
mcpauth $ADMIN_SOAP "$B" "$NAME" "$SECRET" >/dev/null; [ ! -s "$W/mcptoken" ] && ok "the account made again under the same name: the secret is refused" || ko "the secret survived the deletion"
echo "== a mailbox exported then restored (REST tgz), for information"
login "$B" "$PW"; create_secret "$(cat "$W/session")" "$NAME" >/dev/null; SECRET=$(cat "$W/secret")
zm "zmmailbox -z -m $B getRestUrl '//?fmt=tgz' > $W/boite.tgz" >/dev/null; chmod 644 "$W/boite.tgz" 2>/dev/null
zm "zmprov da $B" >/dev/null; newaccount mcpa2 "$PW"
zm "zmmailbox -z -m $B postRestUrl '//?fmt=tgz&resolve=reset' $W/boite.tgz" >/dev/null
mcpauth $ADMIN_SOAP "$B" "$NAME" "$SECRET" >/dev/null
[ -s "$W/mcptoken" ] && echo "info: the mailbox restored by REST tgz KEEPS its secrets" || echo "info: the mailbox restored by REST tgz LOSES its secrets (the mailbox's metadata is not in the archive)"
zm "zmprov da $B" >/dev/null

echo "== an account with two-factor authentication"
C=avec2fa@$DOMAIN; PWC=$(password_of avec2fa); TOTP=$(password_of avec2fa_secret_TOTP)
if [ -n "$PWC" ] && [ -n "$TOTP" ]; then
  login "$C" "$PWC" "$TOTP"
  if [ -s "$W/session" ]; then
    r=$(create_secret "$(cat "$W/session")" "$NAME"); SECRET=$(cat "$W/secret")
    [ -s "$W/secret" ] && ok "CreateMcpSecret after the second factor" || ko "CreateMcpSecret: $r"
    mcpauth $ADMIN_SOAP "$C" "$NAME" "$SECRET" >/dev/null; [ -s "$W/mcptoken" ] && ok "McpAuth for an account with two-factor authentication" || ko "McpAuth: $(fault)"
    withsession "$(cat "$W/session")" "{\"RevokeMcpSecretRequest\":{\"_jsns\":\"urn:zimbraAccount\",\"name\":\"$NAME\"}}" >/dev/null
  else ko "no session for the account with two-factor authentication"; fi
else echo "info: no account with two-factor authentication in the file"; fi


echo "== the McpAuth token of an account with two-factor authentication opens neither application passwords, nor scratch codes, nor turning it off (r2)"
if [ -n "$PWC" ] && [ -n "$TOTP" ]; then
  login "$C" "$PWC" "$TOTP"; r=$(create_secret "$(cat "$W/session")" "$NAME"); SECRET=$(cat "$W/secret")
  mcpauth $ADMIN_SOAP "$C" "$NAME" "$SECRET" >/dev/null; MCP=$(cat "$W/mcptoken")
  if [ -n "$MCP" ]; then
    for req in "CreateAppSpecificPasswordRequest\":{\"_jsns\":\"urn:zimbraAccount\",\"appName\":\"test-r2\"" "GetScratchCodesRequest\":{\"_jsns\":\"urn:zimbraAccount\"" "GenerateScratchCodesRequest\":{\"_jsns\":\"urn:zimbraAccount\"" "DisableTwoFactorAuthRequest\":{\"_jsns\":\"urn:zimbraAccount\",\"method\":{\"_content\":\"app\"}"; do
      withsession "$MCP" "{\"$req}}" >/dev/null
      f=$(fault); [ "$f" = service.PERM_DENIED ] && ok "${req%%\"*}: refused (PERM_DENIED)" || ko "${req%%\"*}: $f"
    done
    withsession "$MCP" '{"GetInfoRequest":{"_jsns":"urn:zimbraAccount"}}' >/dev/null
    en=$(zm "zmprov -l ga $C zimbraTwoFactorAuthEnabled" | sed -n 's/^zimbraTwoFactorAuthEnabled: //p')
    [ "$en" = TRUE ] && ok "two-factor authentication is still on" || ko "two-factor authentication: $en"
    withsession "$(cat "$W/session")" "{\"RevokeMcpSecretRequest\":{\"_jsns\":\"urn:zimbraAccount\",\"name\":\"$NAME\"}}" >/dev/null
  else ko "no McpAuth token for the account with two-factor authentication"; fi
  # the half-made token (password without the code) does not make a secret
  soap $USER_SOAP "{\"Body\":{\"AuthRequest\":{\"_jsns\":\"urn:zimbraAccount\",\"account\":{\"by\":\"name\",\"_content\":\"$C\"},\"password\":{\"_content\":\"$PWC\"}}}}" >/dev/null
  half=$(jget "print(b['AuthResponse']['authToken'][0]['_content'])")
  if [ -n "$half" ]; then r=$(create_secret "$half" "$NAME"); [ ! -s "$W/secret" ] && ok "the half-made token does not make a secret ($r)" || ko "a half-made token made a secret"; else echo "info: no half-made token"; fi
fi

echo "== loopback is the socket's (r1)"
D=mcpa3@$DOMAIN; PWD3=$(openssl rand -hex 12)A1; newaccount mcpa3 "$PWD3"; login "$D" "$PWD3"; create_secret "$(cat "$W/session")" "$NAME" >/dev/null; SECRET=$(cat "$W/secret")
A="$D"
mcpauth $ADMIN_SOAP "$D" "$NAME" "$SECRET" >/dev/null; [ -s "$W/mcptoken" ] && ok "through loopback: accepted" || ko "through loopback: refused ($(fault))"
body="{\"Header\":{\"context\":{\"_jsns\":\"urn:zimbra\"}},\"Body\":{\"McpAuthRequest\":{\"_jsns\":\"urn:zimbraAccount\",\"account\":\"$D\",\"name\":\"$NAME\",\"secret\":\"$SECRET\"}}}"
curl -sk --max-time 20 -o "$W/rep.json" -w '%{http_code}' -H 'Content-Type: application/json' -d "$body" "https://$IP:7073/service/admin/soap/" >/dev/null
[ "$(fault)" = account.AUTH_FAILED ] && ok "through the server's address: refused" || ko "through the server's address: $(fault)"

echo "== the account status: closed refuses, the other states say \"unavailable\" and revoke nothing"
zm "zmprov ma $D zimbraAccountStatus closed" >/dev/null
mcpauth $ADMIN_SOAP "$D" "$NAME" "$SECRET" >/dev/null; [ "$(fault)" = account.AUTH_FAILED ] && ok "status closed: AUTH_FAILED" || ko "status closed: $(fault)"
for st in maintenance lockout locked pending; do
  zm "zmprov ma $D zimbraAccountStatus $st" >/dev/null
  mcpauth $ADMIN_SOAP "$D" "$NAME" "$SECRET" >/dev/null; [ "$(fault)" = service.FAILURE ] && ok "status $st: service.FAILURE, no revocation" || ko "status $st: $(fault)"
  mcpauth $ADMIN_SOAP "$D" "$NAME" "wrong" >/dev/null; [ "$(fault)" = service.FAILURE ] && ok "status $st, wrong secret: service.FAILURE too" || ko "status $st, wrong secret: $(fault)"
done
zm "zmprov ma $D zimbraAccountStatus active" >/dev/null
mcpauth $ADMIN_SOAP "$D" "$NAME" "$SECRET" >/dev/null; [ -s "$W/mcptoken" ] && ok "reopened: the secret still works" || ko "reopened: refused ($(fault))"
echo "== a lockout caused by bad IMAP passwords revokes nothing"
zm "zmprov ma $D zimbraPasswordLockoutEnabled TRUE zimbraPasswordLockoutMaxFailures 3 zimbraPasswordLockoutDuration 1h zimbraPasswordLockoutFailureLifetime 1h" >/dev/null
for i in 1 2 3 4; do printf 'a1 LOGIN %s %s\r\na2 LOGOUT\r\n' "$D" "bad-$i" | timeout 15 openssl s_client -quiet -connect 127.0.0.1:993 >/dev/null 2>&1; done
st=$(zm "zmprov -l ga $D zimbraAccountStatus" | sed -n 's/^zimbraAccountStatus: //p')
mcpauth $ADMIN_SOAP "$D" "$NAME" "$SECRET" >/dev/null; f=$(fault)
if [ "$st" = lockout ]; then [ "$f" = service.FAILURE ] && ok "account locked by bad IMAP passwords: service.FAILURE, not AUTH_FAILED" || ko "locked: $f"; else echo "info: the account did not go into lockout ($st): the lockout test proves nothing"; fi
zm "zmprov ma $D zimbraAccountStatus active" >/dev/null
mcpauth $ADMIN_SOAP "$D" "$NAME" "$SECRET" >/dev/null; [ -s "$W/mcptoken" ] && ok "unlocked: the same secret works, nothing was revoked" || ko "unlocked: refused ($(fault))"
echo "== an unreadable mailbox (the mailbox's server is another one): service.FAILURE, with the right secret as with a wrong one"
HOSTREAL=$(zm "zmprov -l ga $D zimbraMailHost" | sed -n 's/^zimbraMailHost: //p')
zm "zmprov cs fake.$DOMAIN zimbraServiceEnabled mailbox" >/dev/null
zm "zmprov ma $D zimbraMailHost fake.$DOMAIN" >/dev/null
mcpauth $ADMIN_SOAP "$D" "$NAME" "$SECRET" >/dev/null; [ "$(fault)" = service.FAILURE ] && ok "mailbox on another server, right secret: service.FAILURE" || ko "other server, right secret: $(fault)"
mcpauth $ADMIN_SOAP "$D" "$NAME" "wrong" >/dev/null; [ "$(fault)" = service.FAILURE ] && ok "mailbox on another server, wrong secret: service.FAILURE" || ko "other server, wrong secret: $(fault)"
zm "zmprov ma $D zimbraMailHost $HOSTREAL" >/dev/null; zm "zmprov ds fake.$DOMAIN" >/dev/null
mcpauth $ADMIN_SOAP "$D" "$NAME" "$SECRET" >/dev/null; [ -s "$W/mcptoken" ] && ok "the real server put back: the secret works" || ko "server put back: refused ($(fault))"
zm "zmprov ma $D zimbraPasswordLockoutEnabled FALSE" >/dev/null
echo "== a password that must be changed refuses"
zm "zmprov ma $D zimbraPasswordMustChange TRUE" >/dev/null
mcpauth $ADMIN_SOAP "$D" "$NAME" "$SECRET" >/dev/null; [ ! -s "$W/mcptoken" ] && [ "$(fault)" = account.AUTH_FAILED ] && ok "password that must be changed (zimbraPasswordMustChange): refused (account.AUTH_FAILED)" || ko "password that must be changed: accepted, or another refusal ($(fault))"
zm "zmprov ma $D zimbraPasswordMustChange FALSE" >/dev/null
mcpauth $ADMIN_SOAP "$D" "$NAME" "$SECRET" >/dev/null; [ -s "$W/mcptoken" ] && ok "password no longer to be changed: accepted" || ko "after FALSE: refused"

echo "== two-factor authentication turned on after the secret cuts it off (through the user's flow)"
COS=$(zm "zmprov gc essai-353 zimbraId" | sed -n 's/^zimbraId: //p')
zm "zmprov ma $D zimbraCOSId $COS" >/dev/null
create_secret "$(cat "$W/session")" "other" >/dev/null; SECRET=$(cat "$W/secret")
mcpauth $ADMIN_SOAP "$D" "other" "$SECRET" >/dev/null; [ -s "$W/mcptoken" ] && ok "before: a secret works" || ko "before: refused ($(fault))"
soap $USER_SOAP "{\"Body\":{\"EnableTwoFactorAuthRequest\":{\"_jsns\":\"urn:zimbraAccount\",\"name\":{\"_content\":\"$D\"},\"password\":{\"_content\":\"$PWD3\"},\"method\":{\"_content\":\"app\"}}}}" >/dev/null
tfs=$(jget "print(b['EnableTwoFactorAuthResponse']['secret'][0]['_content'])"); etok=$(jget "print(b['EnableTwoFactorAuthResponse']['authToken'][0]['_content'])")
if [ -n "$tfs" ] && [ -n "$etok" ]; then
  soap $USER_SOAP "{\"Body\":{\"EnableTwoFactorAuthRequest\":{\"_jsns\":\"urn:zimbraAccount\",\"name\":{\"_content\":\"$D\"},\"twoFactorCode\":{\"_content\":\"$(totp "$tfs")\"},\"authToken\":{\"_content\":\"$etok\"},\"method\":{\"_content\":\"app\"}}}}" >/dev/null
  en=$(zm "zmprov -l ga $D zimbraTwoFactorAuthEnabled" | sed -n 's/^zimbraTwoFactorAuthEnabled: //p')
  [ "$en" = TRUE ] && ok "two-factor authentication is on" || ko "two-factor authentication: $en ($(fault))"
  mcpauth $ADMIN_SOAP "$D" "other" "$SECRET" >/dev/null; [ ! -s "$W/mcptoken" ] && ok "after turning it on: the secret no longer works" || ko "after turning it on: accepted"
  # n1: the secrets removed when it is turned on, and the marker alone when the removal does not happen
  login "$D" "$PWD3" "$tfs"
  withsession "$(cat "$W/session")" '{"ListMcpSecretsRequest":{"_jsns":"urn:zimbraAccount"}}' >/dev/null
  [ "$(jget "print(len(b['ListMcpSecretsResponse'].get('secret',[])))")" = 0 ] && ok "after the user turned it on: no secret listed" || ko "turning it on leaves secrets"
  zm "zmprov ma $D zimbraTwoFactorAuthEnabled FALSE" >/dev/null
  login "$D" "$PWD3"; create_secret "$(cat "$W/session")" "marker" >/dev/null; SECRET=$(cat "$W/secret")
  mcpauth $ADMIN_SOAP "$D" "marker" "$SECRET" >/dev/null; [ -s "$W/mcptoken" ] && ok "a secret made without 2FA works, the account being without 2FA" || ko "secret without 2FA refused ($(fault))"
  out=$(zm "zmprov ma $D zimbraTwoFactorAuthEnabled TRUE")
  en=$(zm "zmprov -l ga $D zimbraTwoFactorAuthEnabled" | sed -n 's/^zimbraTwoFactorAuthEnabled: //p')
  if [ "$en" = TRUE ]; then
    # The secret is there: the refusal that follows is the marker's, not that of a missing secret.
    login "$D" "$PWD3" "$tfs"
    withsession "$(cat "$W/session")" '{"ListMcpSecretsRequest":{"_jsns":"urn:zimbraAccount"}}' >/dev/null
    [ "$(jget "print(len(b['ListMcpSecretsResponse'].get('secret',[])))")" = 1 ] && ok "the \"marker\" secret is still in the account" || ko "the secret is no longer listed: the refusal does not prove the marker"
    mcpauth $ADMIN_SOAP "$D" "marker" "$SECRET" >/dev/null
    [ ! -s "$W/mcptoken" ] && [ "$(fault)" = account.AUTH_FAILED ] && ok "2FA set without the removal: the marker refuses the secret (account.AUTH_FAILED)" || ko "the marker did not refuse ($(fault))"
  else ko "two-factor authentication could not be set again by zmprov: $(echo "$out" | head -1 | cut -c1-120)"; fi
else ko "EnableTwoFactorAuth, first step: $(fault)"; fi
zm "zmprov da $D" >/dev/null

echo "== an administrator's \"log in as\" session does not make a secret (m4)"
E=mcpa4@$DOMAIN; PW4=$(openssl rand -hex 12)A1; newaccount mcpa4 "$PW4"
ADM=mcpadm@$DOMAIN; PWA=$(openssl rand -hex 12)A1; zm "zmprov ca $ADM '$PWA' zimbraIsAdminAccount TRUE" >/dev/null
soap https://127.0.0.1:7071/service/admin/soap/ "{\"Body\":{\"AuthRequest\":{\"_jsns\":\"urn:zimbraAdmin\",\"name\":{\"_content\":\"$ADM\"},\"password\":{\"_content\":\"$PWA\"}}}}" >/dev/null
at=$(jget "print(b['AuthResponse']['authToken'][0]['_content'])")
soap https://127.0.0.1:7071/service/admin/soap/ "{\"Header\":{\"context\":{\"_jsns\":\"urn:zimbra\",\"authToken\":\"$at\"}},\"Body\":{\"DelegateAuthRequest\":{\"_jsns\":\"urn:zimbraAdmin\",\"account\":{\"by\":\"name\",\"_content\":\"$E\"}}}}" >/dev/null
dt=$(jget "print(b['DelegateAuthResponse']['authToken'][0]['_content'])")
if [ -n "$dt" ]; then
  r=$(create_secret "$dt" "$NAME"); [ ! -s "$W/secret" ] && ok "CreateMcpSecret with a \"log in as\" session: refused ($r)" || ko "a \"log in as\" session made a secret"
else ko "DelegateAuth: $(fault)"; fi
zm "zmprov da $E" >/dev/null; zm "zmprov da $ADM" >/dev/null

echo "== after each password change, the list is empty (the listener removes the secrets)"
F=mcpa5@$DOMAIN; PW5=$(openssl rand -hex 12)A1; newaccount mcpa5 "$PW5"; login "$F" "$PW5"; create_secret "$(cat "$W/session")" "$NAME" >/dev/null
PW5=$(openssl rand -hex 12)B2; zm "zmprov sp $F '$PW5'" >/dev/null; login "$F" "$PW5"
withsession "$(cat "$W/session")" '{"ListMcpSecretsRequest":{"_jsns":"urn:zimbraAccount"}}' >/dev/null
[ "$(jget "print(len(b['ListMcpSecretsResponse'].get('secret',[])))")" = 0 ] && ok "after zmprov sp: no secret listed" || ko "zmprov sp: secrets remain"
create_secret "$(cat "$W/session")" "$NAME" >/dev/null; PW6=$(openssl rand -hex 12)C3
withsession "$(cat "$W/session")" "{\"ChangePasswordRequest\":{\"_jsns\":\"urn:zimbraAccount\",\"account\":{\"by\":\"name\",\"_content\":\"$F\"},\"oldPassword\":{\"_content\":\"$PW5\"},\"password\":{\"_content\":\"$PW6\"}}}" >/dev/null
login "$F" "$PW6"; withsession "$(cat "$W/session")" '{"ListMcpSecretsRequest":{"_jsns":"urn:zimbraAccount"}}' >/dev/null
[ "$(jget "print(len(b['ListMcpSecretsResponse'].get('secret',[])))")" = 0 ] && ok "after the change by the user: no secret listed" || ko "ChangePasswordRequest: secrets remain"
echo "== no mailbox is made for the occasion (m1)"
G=mcpa6@$DOMAIN; newaccount mcpa6 "$(openssl rand -hex 12)A1"
mcpauth $ADMIN_SOAP "$G" "$NAME" "x" >/dev/null
[ "$(fault)" = account.AUTH_FAILED ] && ok "account without a mailbox: account.AUTH_FAILED" || ko "account without a mailbox: $(fault)"
gid=$(zm "zmprov -l ga $G zimbraId" | sed -n 's/^zimbraId: //p')
n=$(zm "mysql -N -e \"select count(*) from zimbra.mailbox where account_id='$gid'\"" | tail -1)
if [ "$n" = 0 ]; then ok "McpAuth on an account without a mailbox does not make the mailbox"; else ko "a mailbox was made for an account that had none"; fi
zm "zmprov da $G" >/dev/null; zm "zmprov da $F" >/dev/null

echo "== the security log line (m3)"
n=$(sudo grep -c 'cmd=McpAuth' /opt/zimbra/log/audit.log 2>/dev/null || echo 0)
[ "$n" -gt 0 ] && ok "Zimbra's audit log has $n McpAuth lines" || ko "no McpAuth line in the audit log"
leak=0
while read -r sec; do
  [ -n "$sec" ] && sudo grep -q "$sec" /opt/zimbra/log/audit.log && leak=1
done <"$W/allsecrets"
[ "$leak" = 0 ] && ok "never a secret of the test in the log ($(grep -c . "$W/allsecrets") secrets searched)" || ko "a secret is in the log"

[ "$failed" -eq 0 ] && echo "ALL GOOD" || echo "FAILURES"
exit "$failed"
