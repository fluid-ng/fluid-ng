#!/usr/bin/env python3
"""Essai de CHARGEMENT des droits : aucun droit setAttrs ne doit lister un attribut interdit.

C'est le contrôle que fait le démarrage de mailboxd, celui qu'admin-delegue-groupe.py ne peut pas atteindre :
celui-ci appelle l'admin SOAP, donc il exige un mailboxd DÉJÀ démarré — il ne voit jamais un échec
AU démarrage. Or RightManager charge toutes les définitions de droits au démarrage ; pour un droit
`type="setAttrs"`, AttrRight.addAttr appelle HardRules.checkForbiddenAttr sur chaque attribut, et un
attribut interdit y fait échouer le chargement, donc le démarrage (Jetty tombe, « permission denied:
delegated admin is not allowed to modify <attr> »).

Cet essai modélise ce contrôle SANS mailboxd : il lit l'ensemble interdit dans HardRules.java (la
source de vérité) et parcourt tous les droits livrés (store-conf/conf/rights/*.xml). Il signale tout
attribut interdit présent dans un droit setAttrs — ce que le démarrage refuserait. Les droits
`getAttrs` (lecture) ne sont pas concernés : addAttr n'y appelle pas le contrôle.

  python3 -I droits-chargement.py [<arbre zm-mailbox> | <dossier de droits installés>]

Deux modes :
- ARBRE : on lui donne un arbre zm-mailbox. L'ensemble interdit est lu dans HardRules.java (la source
  de vérité), les droits dans store-conf/conf/rights. C'est l'usage du CI, sur l'arbre construit,
  avant d'en faire une GA : il repère zimbraIsAdminGroup listé dans un droit setAttrs, ce que 0031 retire.
- INSTALLÉ : sans argument (défaut /opt/zimbra/conf/rights) ou avec un dossier de droits. Sur une VM,
  HardRules est compilé (pas un fichier), donc l'ensemble interdit est pris CONNU : zimbraIsAdminAccount
  et zimbraIsAdminGroup (après 0031). Sur une cible corrigée : CONFORME. Sur un témoin GA.7 : ÉCART,
  car la GA.7 liste encore l'attribut dans un droit setAttrs (elle ne l'interdit pas, donc elle démarre
  quand même — c'est l'état d'avant que 0031 ferme).

Sort 0 si aucun droit setAttrs ne liste un attribut interdit, 1 sinon, en nommant le droit et
l'attribut.
"""
import pathlib
import re
import sys

HARDRULES = "store/src/java/com/zimbra/cs/account/accesscontrol/HardRules.java"
ARBRE_RIGHTS = "store-conf/conf/rights"
# Après 0031 (HardRules est compilé sur une VM, on ne peut pas l'y lire).
FORBIDDEN_CONNU = {"zimbraisadminaccount", "zimbraisadmingroup"}
DEFAUT_INSTALLE = "/opt/zimbra/conf/rights"


def forbidden_attrs(arbre):
    """Ensemble interdit, lu dans HardRules.java (forbiddenAttr.add(Provisioning.A_<nom>...))."""
    text = (arbre / HARDRULES).read_text(encoding="utf-8")
    names = re.findall(r"forbiddenAttr\.add\(\s*Provisioning\.A_(\w+)\s*\.toLowerCase\(\)\s*\)", text)
    if not names:
        raise SystemExit("HardRules.java : aucun attribut interdit trouvé (format inattendu)")
    return {n.lower() for n in names}


def resolve(path):
    """-> (dossier de droits, ensemble interdit, nom du mode). Accepte un arbre ou un dossier de droits."""
    p = pathlib.Path(path).resolve()
    if (p / HARDRULES).exists() and (p / ARBRE_RIGHTS).is_dir():
        return p / ARBRE_RIGHTS, forbidden_attrs(p), "arbre"
    for sous in ("", ARBRE_RIGHTS, "conf/rights", "rights"):
        d = p / sous if sous else p
        if d.is_dir() and list(d.glob("*.xml")):
            return d, set(FORBIDDEN_CONNU), "installé"
    raise SystemExit("%s : ni arbre zm-mailbox ni dossier de droits (*.xml)" % p)


def setattrs_violations(rights_dir, forbidden):
    """Pour chaque droit type=setAttrs, les attributs listés qui sont interdits."""
    viol = []
    for xml in sorted(rights_dir.glob("*.xml")):
        name, rtype = None, None
        for line in xml.read_text(encoding="utf-8").splitlines():
            m = re.search(r'<right\s+name="([^"]+)"[^>]*\btype="([^"]+)"', line)
            if m:
                name, rtype = m.group(1), m.group(2)
            if "</right>" in line:
                name, rtype = None, None
            a = re.search(r'<a\s+n="([^"]+)"', line)
            if a and rtype == "setAttrs" and a.group(1).lower() in forbidden:
                viol.append((xml.name, name, a.group(1)))
    return viol


def main():
    path = sys.argv[1] if len(sys.argv) > 1 else DEFAUT_INSTALLE
    rights_dir, forbidden, mode = resolve(path)
    print("mode %s (%s) ; attributs interdits : %s" % (mode, rights_dir, ", ".join(sorted(forbidden))))
    viol = setattrs_violations(rights_dir, forbidden)
    if not viol:
        print("CONFORME  aucun droit setAttrs ne liste un attribut interdit ; mailboxd chargerait les droits")
        return 0
    print("ÉCART     %d droit(s) setAttrs listent un attribut interdit (mailboxd NE démarrerait PAS) :" % len(viol))
    for fichier, droit, attr in viol:
        print("  %s : droit « %s » liste « %s »" % (fichier, droit, attr))
    return 1


if __name__ == "__main__":
    sys.exit(main())
