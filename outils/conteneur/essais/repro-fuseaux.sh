#!/bin/bash
# Essai du correctif de reproductibilité des fuseaux (zm-timezones, GenerateData.java).
# À lancer dans le conteneur de construction (JDK 8). GenerateData est autonome (seulement java.*),
# on le compile seul, sans ant. L'arbre passé en argument est la copie PRÉPARÉE de zm-timezones
# (branche zcsng/<V>, deux commits : base + notre patch), donc :
#   HEAD   = version corrigée ;  HEAD~1 = version d'origine (tag de base).
#
# Deux contrôles :
#   1. REPRODUCTIBILITÉ : le générateur corrigé, lancé DEUX fois avec le même SOURCE_DATE_EPOCH à des
#      heures d'horloge différentes, donne un AjxTimezoneData.js identique au bit près.
#   2. JUSTESSE : par rapport à l'origine, seule la ligne d'en-tête « Generated at » change ;
#      TRANSITION_YEAR et TIMEZONE_RULES sont identiques pour une même année (on fixe l'origine sur
#      l'horloge et le corrigé sur SOURCE_DATE_EPOCH=maintenant, donc même année -> même sortie).
#
# Usage : repro-fuseaux.sh <arbre zm-timezones préparé (branche zcsng/…)>
set -u
TZ_TREE=$(cd "${1:?usage: repro-fuseaux.sh <arbre zm-timezones (branche zcsng)>}" && pwd)
REL=src/java/com/zimbra/kabuki/tools/tz/GenerateData.java
PKG=com/zimbra/kabuki/tools/tz
ICS="$TZ_TREE/conf/timezones.ics"
[ -f "$ICS" ] || { echo "entrée introuvable : $ICS" >&2; exit 1; }
command -v javac >/dev/null || { echo "javac absent (lancer dans le conteneur de construction)" >&2; exit 1; }
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
code=0

prepare() {  # $1 = ref git (HEAD corrigé | HEAD~1 origine), $2 = sous-dossier
  mkdir -p "$T/$2/$PKG"
  git -C "$TZ_TREE" show "$1:$REL" > "$T/$2/$PKG/GenerateData.java" || return 1
  ( cd "$T/$2" && javac "$PKG/GenerateData.java" ) || return 1
}
gen() {  # $1 = sous-dossier, $2 = SOURCE_DATE_EPOCH (vide = horloge), $3 = sortie, $4 = TZ (optionnel)
  ( cd "$T/$1" && TZ="${4:-}" SOURCE_DATE_EPOCH="$2" java -cp . com.zimbra.kabuki.tools.tz.GenerateData -i "$ICS" -o "$3" )
}
regles() { grep -v 'Generated at' "$1"; }  # enlève la seule ligne qui porte l'instant de génération

prepare HEAD   corrige || { echo "compilation de la version corrigée en échec" >&2; exit 1; }
prepare HEAD~1 origine || { echo "compilation de la version d'origine en échec" >&2; exit 1; }

EPOCH=$(date +%s)
echo "== 1. reproductibilité (même SOURCE_DATE_EPOCH=$EPOCH, deux heures d'horloge) =="
gen corrige "$EPOCH" "$T/a.js"
sleep 2
gen corrige "$EPOCH" "$T/b.js"
if cmp -s "$T/a.js" "$T/b.js"; then
  echo "OK : les deux sorties sont identiques au bit près"
else
  echo "ÉCHEC : elles diffèrent"; diff "$T/a.js" "$T/b.js" | head; code=1
fi

echo "== 2. justesse (transitions inchangées vs origine, sous plusieurs fuseaux) =="
# le correctif force now en UTC ; on vérifie que les transitions ne bougent pas même quand le
# conteneur n'est PAS en UTC (origine à l'horloge dans le fuseau $Z, corrigé sur SOURCE_DATE_EPOCH).
for Z in UTC Europe/Paris; do
  gen origine ""       "$T/o.js" "$Z"   # origine : horloge, dans le fuseau $Z
  gen corrige "$EPOCH" "$T/c.js" "$Z"   # corrigé  : SOURCE_DATE_EPOCH (force UTC en interne)
  if diff <(regles "$T/o.js") <(regles "$T/c.js") >/dev/null; then
    echo "   TZ=$Z : OK (TRANSITION_YEAR + TIMEZONE_RULES identiques ; seul l'en-tête change)"
  else
    echo "   TZ=$Z : ÉCHEC, différences hors en-tête :"; diff <(regles "$T/o.js") <(regles "$T/c.js") | head -20; code=1
  fi
done
echo "   en-tête origine : $(grep 'Generated at' "$T/o.js" | sed 's/^[[:space:]]*//')"
echo "   en-tête corrigé : $(grep 'Generated at' "$T/c.js" | sed 's/^[[:space:]]*//')"

[ "$code" -eq 0 ] && echo "FUSEAUX : conforme" || echo "FUSEAUX : NON conforme"
exit $code
