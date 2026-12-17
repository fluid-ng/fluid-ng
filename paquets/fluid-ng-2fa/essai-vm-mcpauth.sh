#!/bin/bash
# SPDX-License-Identifier: AGPL-3.0-or-later
# Essai sur une VM Zimbra 10.1.21 qui porte fluid-ng-2fa avec le correctif 0006 (McpAuth) : l'accès de la passerelle MCP
# sans mot de passe d'application, pour un compte avec ou sans double authentification.
#
# À lancer en tant qu'utilisateur avec sudo, sur la VM, après « zmmailboxdctl restart ». Il crée des comptes jetables
# (mcpa1, mcpa2 et mcpa3 dans le domaine donné) et les supprime ; il lit les comptes d'essai du domaine dans un fichier
# « nom [adresse] mot-de-passe » (le compte avec double authentification : « avec2fa », son secret TOTP « avec2fa_secret_TOTP »)
# sans jamais les afficher. Aucun secret, aucun jeton, aucun mot de passe n'est écrit dans la sortie.
#
#   essai-vm-mcpauth.sh <domaine> <fichier des comptes d'essai>
set -u
DOMAIN=${1:?usage : essai-vm-mcpauth.sh domaine fichier-des-comptes-dessai}
ACCOUNTS=${2:?usage : essai-vm-mcpauth.sh domaine fichier-des-comptes-dessai}
W=$(mktemp -d)
trap 'rm -rf "${W:?}"' EXIT
Z='sudo su - zimbra -c'
failed=0
echo "jar installé : $(sudo sha256sum /usr/lib/fluid-ng-2fa/zetatwofactorauth.jar | cut -d' ' -f1)"
ok() { echo "ok : $*"; }
ko() { echo "ÉCHEC : $*"; failed=1; }
zm() { $Z "$1" 2>&1; }
ADMIN_SOAP=https://127.0.0.1:7073/service/admin/soap/
USER_SOAP=https://127.0.0.1/service/soap
IP=$(hostname -I | awk '{print $1}')

soap() { # soap <url> <json> : code HTTP, réponse dans $W/rep.json
  curl -sk --max-time 25 -o "$W/rep.json" -w '%{http_code}' -H 'Content-Type: application/json' -d "$2" "$1"
}
jget() { # jget <python expr sur d> : sur $W/rep.json
  python3 -c "
import json,sys
d=json.load(open('$W/rep.json')); b=d['Body']
$1" 2>/dev/null
}
fault() { jget "f=b.get('Fault'); print(f['Detail']['Error']['Code'] if f else 'aucun')"; }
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
login() { # login <compte> <mot de passe> [secret TOTP] : jeton de session dans $W/session, ou rien
  : >"$W/session"
  soap $USER_SOAP "{\"Body\":{\"AuthRequest\":{\"_jsns\":\"urn:zimbraAccount\",\"account\":{\"by\":\"name\",\"_content\":\"$1\"},\"password\":{\"_content\":\"$2\"}}}}" >/dev/null
  if [ -n "${3:-}" ]; then
    local tfa
    tfa=$(jget "print(b['AuthResponse']['authToken'][0]['_content'])")
    soap $USER_SOAP "{\"Body\":{\"AuthRequest\":{\"_jsns\":\"urn:zimbraAccount\",\"account\":{\"by\":\"name\",\"_content\":\"$1\"},\"authToken\":{\"_content\":\"$tfa\"},\"twoFactorCode\":{\"_content\":\"$(totp "$3")\"}}}}" >/dev/null
  fi
  jget "print(b['AuthResponse']['authToken'][0]['_content'])" >"$W/session"
}
withsession() { # withsession <jeton> <corps json de la demande>
  soap $USER_SOAP "{\"Header\":{\"context\":{\"_jsns\":\"urn:zimbra\",\"authToken\":\"$1\"}},\"Body\":$2}"
}
create_secret() { # create_secret <jeton> <nom> : le secret sur $W/secret, le code de refus sur stdout
  : >"$W/secret"
  withsession "$1" "{\"CreateMcpSecretRequest\":{\"_jsns\":\"urn:zimbraAccount\",\"name\":\"$2\"}}" >/dev/null
  jget "print(b['CreateMcpSecretResponse']['secret'][0]['_content'])" >"$W/secret"
  cat "$W/secret" >>"$W/allsecrets"; echo >>"$W/allsecrets"
  fault
}
mcpauth() { # mcpauth <url> <compte> <nom> <secret> : le code HTTP, le jeton dans $W/mcptoken
  : >"$W/mcptoken"
  local code
  code=$(soap "$1" "{\"Header\":{\"context\":{\"_jsns\":\"urn:zimbra\"}},\"Body\":{\"McpAuthRequest\":{\"_jsns\":\"urn:zimbraAccount\",\"account\":\"$2\",\"name\":\"$3\",\"secret\":\"$4\"}}}")
  jget "print(b['McpAuthResponse']['authToken'][0]['_content'])" >"$W/mcptoken"
  echo "$code"
}
newaccount() { zm "zmprov ca $1@$DOMAIN '$2'" >/dev/null; }
NAME="MCP — essai"

echo "== un compte sans double authentification"
A=mcpa1@$DOMAIN; PW1=$(openssl rand -hex 12)A1
newaccount mcpa1 "$PW1"
login "$A" "$PW1"
[ -s "$W/session" ] && ok "session du compte" || ko "pas de session"
r=$(create_secret "$(cat "$W/session")" "$NAME")
[ -s "$W/secret" ] && ok "CreateMcpSecret : un secret, sans double authentification, sans classe qui l'offre ($r)" || ko "CreateMcpSecret refusé : $r"
SECRET=$(cat "$W/secret")
[ "${#SECRET}" -eq 48 ] && ok "le secret fait 192 bits (48 chiffres hexadécimaux)" || ko "longueur ${#SECRET}"
r=$(create_secret "$(cat "$W/session")" "$NAME"); [ ! -s "$W/secret" ] && ok "le même nom une deuxième fois : refusé ($r)" || ko "le même nom a été accepté"
withsession "$(cat "$W/session")" '{"ListMcpSecretsRequest":{"_jsns":"urn:zimbraAccount"}}' >/dev/null
l=$(jget "print(json.dumps(b['ListMcpSecretsResponse']))")
n=$(jget "print(len(b['ListMcpSecretsResponse']['secret']))")
case "$l" in *"$SECRET"*) ko "la liste montre le secret" ;; *) [ "$n" = 1 ] && ok "ListMcpSecrets : le nom, jamais le secret" || ko "liste : $n entrées" ;; esac

echo "== McpAuth"
[ "$(mcpauth $ADMIN_SOAP "$A" "$NAME" "$SECRET")" = 200 ] && [ -s "$W/mcptoken" ] && ok "bon secret sur 7073 : un jeton" || ko "bon secret refusé : $(fault)"
MCP=$(cat "$W/mcptoken")
withsession "$MCP" '{"GetInfoRequest":{"_jsns":"urn:zimbraAccount"}}' >/dev/null
[ "$(jget "print(b['GetInfoResponse']['name'])")" = "$A" ] && ok "le jeton ouvre le compte (GetInfo)" || ko "GetInfo : $(fault)"
withsession "$MCP" '{"GetFolderRequest":{"_jsns":"urn:zimbraMail"}}' >/dev/null; [ "$(fault)" = aucun ] && ok "le jeton lit les dossiers" || ko "GetFolder : $(fault)"
withsession "$MCP" '{"GetAllAccountsRequest":{"_jsns":"urn:zimbraAdmin"}}' >/dev/null
soap https://127.0.0.1:7071/service/admin/soap/ "{\"Header\":{\"context\":{\"_jsns\":\"urn:zimbra\",\"authToken\":\"$MCP\"}},\"Body\":{\"GetAllAccountsRequest\":{\"_jsns\":\"urn:zimbraAdmin\"}}}" >/dev/null
[ "$(fault)" = service.PERM_DENIED ] && ok "le jeton n'ouvre pas l'administration (PERM_DENIED)" || ko "administration : $(fault)"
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
[ "${exp:-0}" -gt 200 ] && [ "${exp:-0}" -le 300 ] && ok "le jeton dure 5 minutes (${exp} s restantes)" || ko "durée du jeton : ${exp:-?} s"
r=$(create_secret "$MCP" "MCP — autre"); [ ! -s "$W/secret" ] && [ "$r" = service.PERM_DENIED ] && ok "une session faite par McpAuth ne fait pas de secret ($r)" || ko "un jeton McpAuth a fait un secret ($r)"

echo "== les refus sont tous les mêmes"
codes=""
for t in "mauvais secret|$A|$NAME|mauvais" "mauvais nom|$A|autre|$SECRET" "compte inconnu|nul@$DOMAIN|$NAME|$SECRET"; do
  IFS='|' read -r what who nm sec <<<"$t"
  c=$(mcpauth $ADMIN_SOAP "$who" "$nm" "$sec"); f=$(fault); codes="$codes $f"
  [ "$c" = 500 ] && [ "$f" = account.AUTH_FAILED ] && ok "$what : AUTH_FAILED" || ko "$what : $c $f"
done
echo "== port et adresse"
c=$(mcpauth $USER_SOAP "$A" "$NAME" "$SECRET"); [ ! -s "$W/mcptoken" ] && ok "par le proxy (443) : refusé ($(fault))" || ko "443 accepté"
c=$(mcpauth https://127.0.0.1:7071/service/admin/soap/ "$A" "$NAME" "$SECRET"); [ ! -s "$W/mcptoken" ] && ok "par le port d'administration (7071) : refusé ($(fault))" || ko "7071 accepté"
c=$(mcpauth https://$IP:7073/service/admin/soap/ "$A" "$NAME" "$SECRET"); [ ! -s "$W/mcptoken" ] && ok "sur 7073 par l'adresse du serveur, pas la boucle : refusé ($(fault))" || ko "adresse du serveur acceptée"
echo "== le secret n'est un mot de passe nulle part"
soap $USER_SOAP "{\"Body\":{\"AuthRequest\":{\"_jsns\":\"urn:zimbraAccount\",\"account\":{\"by\":\"name\",\"_content\":\"$A\"},\"password\":{\"_content\":\"$SECRET\"}}}}" >/dev/null; [ "$(fault)" = account.AUTH_FAILED ] && ok "AuthRequest (443)" || ko "AuthRequest 443 : $(fault)"
soap $ADMIN_SOAP "{\"Body\":{\"AuthRequest\":{\"_jsns\":\"urn:zimbraAccount\",\"account\":{\"by\":\"name\",\"_content\":\"$A\"},\"password\":{\"_content\":\"$SECRET\"}}}}" >/dev/null; [ "$(fault)" = account.AUTH_FAILED ] && ok "AuthRequest sur 7073, le chemin de SMTP" || ko "AuthRequest 7073 : $(fault)"
imap=$(printf 'a1 LOGIN %s %s\r\na2 LOGOUT\r\n' "$A" "$SECRET" | timeout 15 openssl s_client -quiet -connect 127.0.0.1:993 2>/dev/null | grep -E '^a1' | cut -c1-12)
case "$imap" in "a1 NO"*) ok "IMAP" ;; *) ko "IMAP : $imap" ;; esac
smtp=$(python3 - "$A" "$SECRET" <<'PY'
import smtplib,ssl,sys
try:
    s=smtplib.SMTP('127.0.0.1',587,timeout=15); s.ehlo(); s.starttls(context=ssl._create_unverified_context()); s.ehlo(); s.login(sys.argv[1],sys.argv[2]); print('ACCEPTÉ')
except smtplib.SMTPAuthenticationError as e: print(e.smtp_code)
except Exception as e: print(type(e).__name__)
PY
)
[ "$smtp" = 535 ] && ok "SMTP (587) : 535" || ko "SMTP : $smtp"

echo "== la révocation"
withsession "$(cat "$W/session")" "{\"RevokeMcpSecretRequest\":{\"_jsns\":\"urn:zimbraAccount\",\"name\":\"$NAME\"}}" >/dev/null
[ "$(jget "print(b['RevokeMcpSecretResponse']['removed'])")" = True ] && ok "RevokeMcpSecret : retiré" || ko "révocation : $(fault)"
mcpauth $ADMIN_SOAP "$A" "$NAME" "$SECRET" >/dev/null; [ ! -s "$W/mcptoken" ] && ok "le secret révoqué est refusé" || ko "le secret révoqué sert encore"

echo "== un mot de passe changé par l'administrateur (zmprov sp)"
r=$(create_secret "$(cat "$W/session")" "$NAME"); SECRET=$(cat "$W/secret")
mcpauth $ADMIN_SOAP "$A" "$NAME" "$SECRET" >/dev/null; [ -s "$W/mcptoken" ] && ok "avant : accepté" || ko "avant : refusé ($r)"
PW1=$(openssl rand -hex 12)B2; zm "zmprov sp $A '$PW1'" >/dev/null
mcpauth $ADMIN_SOAP "$A" "$NAME" "$SECRET" >/dev/null; [ ! -s "$W/mcptoken" ] && ok "après : refusé" || ko "après zmprov sp : accepté"

echo "== un mot de passe changé par l'usager (ChangePasswordRequest)"
login "$A" "$PW1"; r=$(create_secret "$(cat "$W/session")" "$NAME"); SECRET=$(cat "$W/secret")
mcpauth $ADMIN_SOAP "$A" "$NAME" "$SECRET" >/dev/null; [ -s "$W/mcptoken" ] && ok "avant : accepté" || ko "avant : refusé ($r)"
PW2=$(openssl rand -hex 12)C3
withsession "$(cat "$W/session")" "{\"ChangePasswordRequest\":{\"_jsns\":\"urn:zimbraAccount\",\"account\":{\"by\":\"name\",\"_content\":\"$A\"},\"oldPassword\":{\"_content\":\"$PW1\"},\"password\":{\"_content\":\"$PW2\"}}}" >/dev/null
f=$(fault)
if [ "$f" = aucun ]; then
  mcpauth $ADMIN_SOAP "$A" "$NAME" "$SECRET" >/dev/null; [ ! -s "$W/mcptoken" ] && ok "après le changement par l'usager : refusé" || ko "après ChangePasswordRequest : accepté"
else
  ko "ChangePasswordRequest : $f ($(jget "print(b['Fault']['Reason']['Text'][:80])"))"
fi
zm "zmprov da $A" >/dev/null

echo "== un compte supprimé perd ses secrets"
B=mcpa2@$DOMAIN; PW=$(openssl rand -hex 12)A1; newaccount mcpa2 "$PW"; login "$B" "$PW"; create_secret "$(cat "$W/session")" "$NAME" >/dev/null; SECRET=$(cat "$W/secret")
mcpauth $ADMIN_SOAP "$B" "$NAME" "$SECRET" >/dev/null; [ -s "$W/mcptoken" ] && ok "avant la suppression : accepté" || ko "avant : refusé"
zm "zmprov da $B" >/dev/null; newaccount mcpa2 "$PW"
mcpauth $ADMIN_SOAP "$B" "$NAME" "$SECRET" >/dev/null; [ ! -s "$W/mcptoken" ] && ok "le compte refait sous le même nom : le secret est refusé" || ko "le secret a survécu à la suppression"
echo "== une boîte exportée puis restaurée (REST tgz), information"
login "$B" "$PW"; create_secret "$(cat "$W/session")" "$NAME" >/dev/null; SECRET=$(cat "$W/secret")
zm "zmmailbox -z -m $B getRestUrl '//?fmt=tgz' > $W/boite.tgz" >/dev/null; chmod 644 "$W/boite.tgz" 2>/dev/null
zm "zmprov da $B" >/dev/null; newaccount mcpa2 "$PW"
zm "zmmailbox -z -m $B postRestUrl '//?fmt=tgz&resolve=reset' $W/boite.tgz" >/dev/null
mcpauth $ADMIN_SOAP "$B" "$NAME" "$SECRET" >/dev/null
[ -s "$W/mcptoken" ] && echo "info : la boîte restaurée par REST tgz GARDE ses secrets" || echo "info : la boîte restaurée par REST tgz PERD ses secrets (les métadonnées de la boîte ne sont pas dans l'archive)"
zm "zmprov da $B" >/dev/null

echo "== un compte avec double authentification"
C=avec2fa@$DOMAIN; PWC=$(password_of avec2fa); TOTP=$(password_of avec2fa_secret_TOTP)
if [ -n "$PWC" ] && [ -n "$TOTP" ]; then
  login "$C" "$PWC" "$TOTP"
  if [ -s "$W/session" ]; then
    r=$(create_secret "$(cat "$W/session")" "$NAME"); SECRET=$(cat "$W/secret")
    [ -s "$W/secret" ] && ok "CreateMcpSecret après le second facteur" || ko "CreateMcpSecret : $r"
    mcpauth $ADMIN_SOAP "$C" "$NAME" "$SECRET" >/dev/null; [ -s "$W/mcptoken" ] && ok "McpAuth pour un compte avec double authentification" || ko "McpAuth : $(fault)"
    withsession "$(cat "$W/session")" "{\"RevokeMcpSecretRequest\":{\"_jsns\":\"urn:zimbraAccount\",\"name\":\"$NAME\"}}" >/dev/null
  else ko "pas de session pour le compte avec double authentification"; fi
else echo "info : pas de compte avec double authentification dans le fichier"; fi


echo "== le jeton de McpAuth d'un compte avec double authentification n'ouvre ni mot de passe d'application, ni codes de secours, ni la coupure (r2)"
if [ -n "$PWC" ] && [ -n "$TOTP" ]; then
  login "$C" "$PWC" "$TOTP"; r=$(create_secret "$(cat "$W/session")" "$NAME"); SECRET=$(cat "$W/secret")
  mcpauth $ADMIN_SOAP "$C" "$NAME" "$SECRET" >/dev/null; MCP=$(cat "$W/mcptoken")
  if [ -n "$MCP" ]; then
    for req in "CreateAppSpecificPasswordRequest\":{\"_jsns\":\"urn:zimbraAccount\",\"appName\":\"essai-r2\"" "GetScratchCodesRequest\":{\"_jsns\":\"urn:zimbraAccount\"" "GenerateScratchCodesRequest\":{\"_jsns\":\"urn:zimbraAccount\"" "DisableTwoFactorAuthRequest\":{\"_jsns\":\"urn:zimbraAccount\",\"method\":{\"_content\":\"app\"}"; do
      withsession "$MCP" "{\"$req}}" >/dev/null
      f=$(fault); [ "$f" = service.PERM_DENIED ] && ok "${req%%\"*} : refusé (PERM_DENIED)" || ko "${req%%\"*} : $f"
    done
    withsession "$MCP" '{"GetInfoRequest":{"_jsns":"urn:zimbraAccount"}}' >/dev/null
    en=$(zm "zmprov -l ga $C zimbraTwoFactorAuthEnabled" | sed -n 's/^zimbraTwoFactorAuthEnabled: //p')
    [ "$en" = TRUE ] && ok "la double authentification est toujours active" || ko "la double authentification : $en"
    withsession "$(cat "$W/session")" "{\"RevokeMcpSecretRequest\":{\"_jsns\":\"urn:zimbraAccount\",\"name\":\"$NAME\"}}" >/dev/null
  else ko "pas de jeton McpAuth pour le compte avec double authentification"; fi
  # le jeton à moitié fait (mot de passe sans le code) ne fait pas de secret
  soap $USER_SOAP "{\"Body\":{\"AuthRequest\":{\"_jsns\":\"urn:zimbraAccount\",\"account\":{\"by\":\"name\",\"_content\":\"$C\"},\"password\":{\"_content\":\"$PWC\"}}}}" >/dev/null
  half=$(jget "print(b['AuthResponse']['authToken'][0]['_content'])")
  if [ -n "$half" ]; then r=$(create_secret "$half" "$NAME"); [ ! -s "$W/secret" ] && ok "le jeton à moitié fait ne fait pas de secret ($r)" || ko "un jeton à moitié fait a fait un secret"; else echo "info : pas de jeton à moitié fait"; fi
fi

echo "== la boucle locale est celle de la socket (r1)"
D=mcpa3@$DOMAIN; PWD3=$(openssl rand -hex 12)A1; newaccount mcpa3 "$PWD3"; login "$D" "$PWD3"; create_secret "$(cat "$W/session")" "$NAME" >/dev/null; SECRET=$(cat "$W/secret")
A="$D"
mcpauth $ADMIN_SOAP "$D" "$NAME" "$SECRET" >/dev/null; [ -s "$W/mcptoken" ] && ok "par la boucle : accepté" || ko "par la boucle : refusé ($(fault))"
body="{\"Header\":{\"context\":{\"_jsns\":\"urn:zimbra\"}},\"Body\":{\"McpAuthRequest\":{\"_jsns\":\"urn:zimbraAccount\",\"account\":\"$D\",\"name\":\"$NAME\",\"secret\":\"$SECRET\"}}}"
curl -sk --max-time 20 -o "$W/rep.json" -w '%{http_code}' -H 'Content-Type: application/json' -d "$body" "https://$IP:7073/service/admin/soap/" >/dev/null
[ "$(fault)" = account.AUTH_FAILED ] && ok "par l'adresse du serveur : refusé" || ko "par l'adresse du serveur : $(fault)"

echo "== le statut du compte : fermé refuse, les autres états disent « indisponible » et ne révoquent rien"
zm "zmprov ma $D zimbraAccountStatus closed" >/dev/null
mcpauth $ADMIN_SOAP "$D" "$NAME" "$SECRET" >/dev/null; [ "$(fault)" = account.AUTH_FAILED ] && ok "statut closed : AUTH_FAILED" || ko "statut closed : $(fault)"
for st in maintenance lockout locked pending; do
  zm "zmprov ma $D zimbraAccountStatus $st" >/dev/null
  mcpauth $ADMIN_SOAP "$D" "$NAME" "$SECRET" >/dev/null; [ "$(fault)" = service.FAILURE ] && ok "statut $st : service.FAILURE, pas de révocation" || ko "statut $st : $(fault)"
  mcpauth $ADMIN_SOAP "$D" "$NAME" "mauvais" >/dev/null; [ "$(fault)" = service.FAILURE ] && ok "statut $st, mauvais secret : service.FAILURE aussi" || ko "statut $st, mauvais secret : $(fault)"
done
zm "zmprov ma $D zimbraAccountStatus active" >/dev/null
mcpauth $ADMIN_SOAP "$D" "$NAME" "$SECRET" >/dev/null; [ -s "$W/mcptoken" ] && ok "rouvert : le secret sert encore" || ko "rouvert : refusé ($(fault))"
echo "== un verrouillage provoqué par de faux mots de passe IMAP ne révoque rien"
zm "zmprov ma $D zimbraPasswordLockoutEnabled TRUE zimbraPasswordLockoutMaxFailures 3 zimbraPasswordLockoutDuration 1h zimbraPasswordLockoutFailureLifetime 1h" >/dev/null
for i in 1 2 3 4; do printf 'a1 LOGIN %s %s\r\na2 LOGOUT\r\n' "$D" "faux-$i" | timeout 15 openssl s_client -quiet -connect 127.0.0.1:993 >/dev/null 2>&1; done
st=$(zm "zmprov -l ga $D zimbraAccountStatus" | sed -n 's/^zimbraAccountStatus: //p')
mcpauth $ADMIN_SOAP "$D" "$NAME" "$SECRET" >/dev/null; f=$(fault)
if [ "$st" = lockout ]; then [ "$f" = service.FAILURE ] && ok "compte verrouillé par de faux mots de passe IMAP : service.FAILURE, pas AUTH_FAILED" || ko "verrouillé : $f"; else echo "info : le compte n'est pas passé en lockout ($st) : l'essai du verrou ne prouve rien"; fi
zm "zmprov ma $D zimbraAccountStatus active" >/dev/null
mcpauth $ADMIN_SOAP "$D" "$NAME" "$SECRET" >/dev/null; [ -s "$W/mcptoken" ] && ok "déverrouillé : le même secret sert, rien n'a été révoqué" || ko "déverrouillé : refusé ($(fault))"
echo "== une boîte illisible (le serveur de la boîte est un autre) : service.FAILURE, avec le bon secret comme avec un mauvais"
HOSTREAL=$(zm "zmprov -l ga $D zimbraMailHost" | sed -n 's/^zimbraMailHost: //p')
zm "zmprov cs faux.$DOMAIN zimbraServiceEnabled mailbox" >/dev/null
zm "zmprov ma $D zimbraMailHost faux.$DOMAIN" >/dev/null
mcpauth $ADMIN_SOAP "$D" "$NAME" "$SECRET" >/dev/null; [ "$(fault)" = service.FAILURE ] && ok "boîte sur un autre serveur, bon secret : service.FAILURE" || ko "autre serveur, bon secret : $(fault)"
mcpauth $ADMIN_SOAP "$D" "$NAME" "mauvais" >/dev/null; [ "$(fault)" = service.FAILURE ] && ok "boîte sur un autre serveur, mauvais secret : service.FAILURE" || ko "autre serveur, mauvais secret : $(fault)"
zm "zmprov ma $D zimbraMailHost $HOSTREAL" >/dev/null; zm "zmprov ds faux.$DOMAIN" >/dev/null
mcpauth $ADMIN_SOAP "$D" "$NAME" "$SECRET" >/dev/null; [ -s "$W/mcptoken" ] && ok "le vrai serveur remis : le secret sert" || ko "serveur remis : refusé ($(fault))"
zm "zmprov ma $D zimbraPasswordLockoutEnabled FALSE" >/dev/null
echo "== un mot de passe à changer refuse"
zm "zmprov ma $D zimbraPasswordMustChange TRUE" >/dev/null
mcpauth $ADMIN_SOAP "$D" "$NAME" "$SECRET" >/dev/null; [ ! -s "$W/mcptoken" ] && [ "$(fault)" = account.AUTH_FAILED ] && ok "mot de passe à changer (zimbraPasswordMustChange) : refusé (account.AUTH_FAILED)" || ko "mot de passe à changer : accepté, ou autre refus ($(fault))"
zm "zmprov ma $D zimbraPasswordMustChange FALSE" >/dev/null
mcpauth $ADMIN_SOAP "$D" "$NAME" "$SECRET" >/dev/null; [ -s "$W/mcptoken" ] && ok "mot de passe plus à changer : accepté" || ko "après FALSE : refusé"

echo "== la double authentification activée après le secret le coupe (par le parcours de l'usager)"
COS=$(zm "zmprov gc essai-353 zimbraId" | sed -n 's/^zimbraId: //p')
zm "zmprov ma $D zimbraCOSId $COS" >/dev/null
create_secret "$(cat "$W/session")" "autre" >/dev/null; SECRET=$(cat "$W/secret")
mcpauth $ADMIN_SOAP "$D" "autre" "$SECRET" >/dev/null; [ -s "$W/mcptoken" ] && ok "avant : un secret sert" || ko "avant : refusé ($(fault))"
soap $USER_SOAP "{\"Body\":{\"EnableTwoFactorAuthRequest\":{\"_jsns\":\"urn:zimbraAccount\",\"name\":{\"_content\":\"$D\"},\"password\":{\"_content\":\"$PWD3\"},\"method\":{\"_content\":\"app\"}}}}" >/dev/null
tfs=$(jget "print(b['EnableTwoFactorAuthResponse']['secret'][0]['_content'])"); etok=$(jget "print(b['EnableTwoFactorAuthResponse']['authToken'][0]['_content'])")
if [ -n "$tfs" ] && [ -n "$etok" ]; then
  soap $USER_SOAP "{\"Body\":{\"EnableTwoFactorAuthRequest\":{\"_jsns\":\"urn:zimbraAccount\",\"name\":{\"_content\":\"$D\"},\"twoFactorCode\":{\"_content\":\"$(totp "$tfs")\"},\"authToken\":{\"_content\":\"$etok\"},\"method\":{\"_content\":\"app\"}}}}" >/dev/null
  en=$(zm "zmprov -l ga $D zimbraTwoFactorAuthEnabled" | sed -n 's/^zimbraTwoFactorAuthEnabled: //p')
  [ "$en" = TRUE ] && ok "la double authentification est activée" || ko "double authentification : $en ($(fault))"
  mcpauth $ADMIN_SOAP "$D" "autre" "$SECRET" >/dev/null; [ ! -s "$W/mcptoken" ] && ok "après l'activation : le secret ne sert plus" || ko "après l'activation : accepté"
  # n1 : le retrait des secrets à l'activation, et le marqueur seul quand le retrait n'a pas lieu
  login "$D" "$PWD3" "$tfs"
  withsession "$(cat "$W/session")" '{"ListMcpSecretsRequest":{"_jsns":"urn:zimbraAccount"}}' >/dev/null
  [ "$(jget "print(len(b['ListMcpSecretsResponse'].get('secret',[])))")" = 0 ] && ok "après l'activation par l'usager : aucun secret listé" || ko "l'activation laisse des secrets"
  zm "zmprov ma $D zimbraTwoFactorAuthEnabled FALSE" >/dev/null
  login "$D" "$PWD3"; create_secret "$(cat "$W/session")" "marqueur" >/dev/null; SECRET=$(cat "$W/secret")
  mcpauth $ADMIN_SOAP "$D" "marqueur" "$SECRET" >/dev/null; [ -s "$W/mcptoken" ] && ok "un secret fait sans 2FA sert, le compte étant sans 2FA" || ko "secret sans 2FA refusé ($(fault))"
  out=$(zm "zmprov ma $D zimbraTwoFactorAuthEnabled TRUE")
  en=$(zm "zmprov -l ga $D zimbraTwoFactorAuthEnabled" | sed -n 's/^zimbraTwoFactorAuthEnabled: //p')
  if [ "$en" = TRUE ]; then
    # Le secret est bien là : le refus qui suit est celui du marqueur, non d'un secret absent.
    login "$D" "$PWD3" "$tfs"
    withsession "$(cat "$W/session")" '{"ListMcpSecretsRequest":{"_jsns":"urn:zimbraAccount"}}' >/dev/null
    [ "$(jget "print(len(b['ListMcpSecretsResponse'].get('secret',[])))")" = 1 ] && ok "le secret « marqueur » est toujours dans le compte" || ko "le secret n'est plus listé : le refus ne prouve pas le marqueur"
    mcpauth $ADMIN_SOAP "$D" "marqueur" "$SECRET" >/dev/null
    [ ! -s "$W/mcptoken" ] && [ "$(fault)" = account.AUTH_FAILED ] && ok "2FA posée sans le retrait : le marqueur refuse le secret (account.AUTH_FAILED)" || ko "le marqueur n'a pas refusé ($(fault))"
  else ko "la double authentification n'a pas pu être reposée par zmprov : $(echo "$out" | head -1 | cut -c1-120)"; fi
else ko "EnableTwoFactorAuth, première étape : $(fault)"; fi
zm "zmprov da $D" >/dev/null

echo "== une session « se connecter en tant que » d'un administrateur ne fait pas de secret (m4)"
E=mcpa4@$DOMAIN; PW4=$(openssl rand -hex 12)A1; newaccount mcpa4 "$PW4"
ADM=mcpadm@$DOMAIN; PWA=$(openssl rand -hex 12)A1; zm "zmprov ca $ADM '$PWA' zimbraIsAdminAccount TRUE" >/dev/null
soap https://127.0.0.1:7071/service/admin/soap/ "{\"Body\":{\"AuthRequest\":{\"_jsns\":\"urn:zimbraAdmin\",\"name\":{\"_content\":\"$ADM\"},\"password\":{\"_content\":\"$PWA\"}}}}" >/dev/null
at=$(jget "print(b['AuthResponse']['authToken'][0]['_content'])")
soap https://127.0.0.1:7071/service/admin/soap/ "{\"Header\":{\"context\":{\"_jsns\":\"urn:zimbra\",\"authToken\":\"$at\"}},\"Body\":{\"DelegateAuthRequest\":{\"_jsns\":\"urn:zimbraAdmin\",\"account\":{\"by\":\"name\",\"_content\":\"$E\"}}}}" >/dev/null
dt=$(jget "print(b['DelegateAuthResponse']['authToken'][0]['_content'])")
if [ -n "$dt" ]; then
  r=$(create_secret "$dt" "$NAME"); [ ! -s "$W/secret" ] && ok "CreateMcpSecret avec une session « en tant que » : refusé ($r)" || ko "une session « en tant que » a fait un secret"
else ko "DelegateAuth : $(fault)"; fi
zm "zmprov da $E" >/dev/null; zm "zmprov da $ADM" >/dev/null

echo "== après chaque mot de passe changé, la liste est vide (l'écouteur retire les secrets)"
F=mcpa5@$DOMAIN; PW5=$(openssl rand -hex 12)A1; newaccount mcpa5 "$PW5"; login "$F" "$PW5"; create_secret "$(cat "$W/session")" "$NAME" >/dev/null
PW5=$(openssl rand -hex 12)B2; zm "zmprov sp $F '$PW5'" >/dev/null; login "$F" "$PW5"
withsession "$(cat "$W/session")" '{"ListMcpSecretsRequest":{"_jsns":"urn:zimbraAccount"}}' >/dev/null
[ "$(jget "print(len(b['ListMcpSecretsResponse'].get('secret',[])))")" = 0 ] && ok "après zmprov sp : aucun secret listé" || ko "zmprov sp : des secrets restent"
create_secret "$(cat "$W/session")" "$NAME" >/dev/null; PW6=$(openssl rand -hex 12)C3
withsession "$(cat "$W/session")" "{\"ChangePasswordRequest\":{\"_jsns\":\"urn:zimbraAccount\",\"account\":{\"by\":\"name\",\"_content\":\"$F\"},\"oldPassword\":{\"_content\":\"$PW5\"},\"password\":{\"_content\":\"$PW6\"}}}" >/dev/null
login "$F" "$PW6"; withsession "$(cat "$W/session")" '{"ListMcpSecretsRequest":{"_jsns":"urn:zimbraAccount"}}' >/dev/null
[ "$(jget "print(len(b['ListMcpSecretsResponse'].get('secret',[])))")" = 0 ] && ok "après le changement par l'usager : aucun secret listé" || ko "ChangePasswordRequest : des secrets restent"
echo "== aucune boîte n'est faite pour l'occasion (m1)"
G=mcpa6@$DOMAIN; newaccount mcpa6 "$(openssl rand -hex 12)A1"
mcpauth $ADMIN_SOAP "$G" "$NAME" "x" >/dev/null
[ "$(fault)" = account.AUTH_FAILED ] && ok "compte sans boîte : account.AUTH_FAILED" || ko "compte sans boîte : $(fault)"
gid=$(zm "zmprov -l ga $G zimbraId" | sed -n 's/^zimbraId: //p')
n=$(zm "mysql -N -e \"select count(*) from zimbra.mailbox where account_id='$gid'\"" | tail -1)
if [ "$n" = 0 ]; then ok "McpAuth sur un compte sans boîte ne fait pas la boîte"; else ko "une boîte a été faite pour un compte qui n'en avait pas"; fi
zm "zmprov da $G" >/dev/null; zm "zmprov da $F" >/dev/null

echo "== la ligne du journal de sécurité (m3)"
n=$(sudo grep -c 'cmd=McpAuth' /opt/zimbra/log/audit.log 2>/dev/null || echo 0)
[ "$n" -gt 0 ] && ok "le journal d'audit de Zimbra a $n lignes de McpAuth" || ko "aucune ligne McpAuth dans le journal d'audit"
leak=0
while read -r sec; do
  [ -n "$sec" ] && sudo grep -q "$sec" /opt/zimbra/log/audit.log && leak=1
done <"$W/allsecrets"
[ "$leak" = 0 ] && ok "jamais un secret de l'essai dans le journal ($(grep -c . "$W/allsecrets") secrets cherchés)" || ko "un secret est dans le journal"

[ "$failed" -eq 0 ] && echo "TOUT EST BON" || echo "ÉCHECS"
exit "$failed"
