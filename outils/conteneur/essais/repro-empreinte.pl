#!/usr/bin/perl
# Essai de l'empreinte de cache (fluid-ng, reproductibilité mécanisme A), SANS construction complète.
# Extrait la fonction zcsng_cachebust du pkg-builder.pl PRÉPARÉ (celui qui sera exécuté) et l'exerce sur
# des « stages » synthétiques. Vérifie :
#   1. REPRODUCTIBILITÉ : même contenu servi -> même empreinte, même si jetty_base/work (JSP) diffère ;
#   2. SENSIBILITÉ : une traduction qui change -> empreinte différente (le cache des navigateurs tombe) ;
#   3. INJECTION : web.xml éclaté et le .in portent la MÊME empreinte, et aucun @@ZCSNG_CACHEBUST@@ ne reste ;
#   5. JARS : deux jars au même contenu mais aux horodatages internes différents -> même empreinte, parce que
#      zcsng_cachebust passe le normaliseur File::StripNondeterminism (la bibliothèque même de dh, à
#      SOURCE_DATE_EPOCH) avant de hacher. Nécessite libfile-stripnondeterminism-perl (tiré par debhelper,
#      via dh-strip-nondeterminism) et zip — tous deux présents sur l'image de construction.
#
# Portée : l'empreinte ne couvre que le contenu CONSTRUIT (webapps/<zimbra|zimbraAdmin>). Une personnalisation
# faite à la main sur le serveur (un skin ajouté après coup) n'entre pas dans le cache-buster — exactement
# comme la date de construction aujourd'hui ; ce n'est pas une régression.
#
# Usage : perl repro-empreinte.pl <chemin vers un pkg-builder.pl préparé (zm-web-client ou zm-admin-console)>
use strict;
use warnings;
use File::Path qw(make_path remove_tree);
use File::Basename qw(dirname);

my $pkgb = shift or die "usage: repro-empreinte.pl <pkg-builder.pl>\n";
open(my $fh, "<:raw", $pkgb) or die "lecture $pkgb: $!\n";
local $/; my $src = <$fh>; close($fh);

my ($sub) = $src =~ /(sub zcsng_cachebust\(\$\$\$\).*?\n   return \$fp;\n\})/s;
die "zcsng_cachebust introuvable dans $pkgb (patch non appliqué ?)\n" unless $sub;

# la fonction appelle Die(...) ; on la fournit.
sub Die { die "Die: @_\n" }
eval "$sub; 1" or die "eval de zcsng_cachebust: $@\n";

# zcsng_cachebust normalise les jar/zip avec le normaliseur File::StripNondeterminism à un temps canonique ;
# sans SOURCE_DATE_EPOCH elle s'arrête (comme en construction réelle, où dpkg-buildpackage l'exporte). On le
# fixe donc pour tous les cas, pas seulement le cas 5.
$ENV{SOURCE_DATE_EPOCH} = 1700000000;

my $T = "/tmp/repro-empreinte.$$"; remove_tree($T); make_path($T);
END { remove_tree($T) if $T && -d $T }

sub w { my ($p, $c) = @_; make_path(dirname($p)); open(my $f, ">:raw", $p) or die "$p: $!"; print $f $c; close($f); }
sub slurp { open(my $f, "<:raw", $_[0]) or return ""; local $/; my $c = <$f>; close($f); $c }

# crée un jar (zip) à un chemin donné, dont l'entrée porte l'horodatage $epoch -- pour simuler deux
# constructions ant qui tamponnent le même contenu à des dates différentes.
sub jar {
   my ($path, $epoch) = @_;
   make_path(dirname($path));
   my $d = "$T/jarsrc.$epoch"; remove_tree($d); make_path($d);
   w("$d/pareil.txt", "contenu identique dans les deux jars\n");
   utime($epoch, $epoch, "$d/pareil.txt") or die "utime: $!";
   system("cd \"$d\" && zip -X -q \"$path\" pareil.txt") == 0 or die "zip indisponible ou en échec: $?\n";
   remove_tree($d);
}

# construit un stage webclient synthétique ; $work = contenu de la JSP précompilée (exclue), $msg = une traduction,
# $link (optionnel) = contenu d'une cible de lien symbolique placé dans le webapp (doit être IGNORÉ, comme find -type f)
sub stage {
   my ($name, $work, $msg, $link) = @_;
   my $base = "$T/$name/zimbra-mbox-webclient-war";
   my $wa   = "$base/opt/zimbra/jetty_base/webapps/zimbra";
   w("$wa/WEB-INF/web.xml", "<web><param-value>\@\@ZCSNG_CACHEBUST\@\@</param-value>"
                          . "<param-value>\@\@ZCSNG_CACHEBUST\@\@</param-value></web>");
   w("$wa/js/Startup_all.js", "var x=1; // CLIENT_RELEASE 20261109140000\n");
   w("$wa/messages/I18nMsg.properties", $msg);
   w("$wa/WEB-INF/work/jsp/_login.class", $work);           # JSP précompilée : doit être IGNORÉE
   if (defined $link) {
      my $target = "$T/$name/cible-hors-webapp.txt";        # cible non empaquetée telle quelle
      w($target, $link);
      symlink($target, "$wa/js/lien-skin.js") or die "symlink: $!";  # le .deb garde le lien, pas la cible
   }
   w("$base/opt/zimbra/jetty_base/etc/zimbra.web.xml.in", "<web>%%VAR%% <param-value>\@\@ZCSNG_CACHEBUST\@\@</param-value></web>");
   return $base;
}

my $code = 0;
my $b1 = stage("a", "HORODATAGE-1", "hello=bonjour\n");
my $fp1 = zcsng_cachebust($b1, "zimbra", "zimbra.web.xml.in");

my $b2 = stage("b", "HORODATAGE-2-TOUT-DIFFERENT", "hello=bonjour\n");  # work/ différent, contenu servi identique
my $fp2 = zcsng_cachebust($b2, "zimbra", "zimbra.web.xml.in");

my $b3 = stage("c", "HORODATAGE-1", "hello=hi\n");                      # une traduction changée
my $fp3 = zcsng_cachebust($b3, "zimbra", "zimbra.web.xml.in");

print "1. reproductibilité (work/ différent) : $fp1 vs $fp2 -> ", ($fp1 eq $fp2 ? "IDENTIQUE, OK" : "DIFFÈRE, ÉCHEC"), "\n";
$code = 1 if $fp1 ne $fp2;
print "2. sensibilité (traduction changée)   : $fp1 vs $fp3 -> ", ($fp1 ne $fp3 ? "DIFFÈRE, OK" : "IDENTIQUE, ÉCHEC"), "\n";
$code = 1 if $fp1 eq $fp3;

# 4. un lien symbolique dans le webapp, dont la cible varie : l'empreinte ne doit PAS bouger (le .deb
#    garde le lien, pas le contenu de la cible ; pkg-build.pl empaquette `find -type f`, qui exclut les liens).
my $b4a = stage("d", "HORODATAGE-1", "hello=bonjour\n", "CIBLE-A");
my $fp4a = zcsng_cachebust($b4a, "zimbra", "zimbra.web.xml.in");
my $b4b = stage("e", "HORODATAGE-1", "hello=bonjour\n", "CIBLE-B-TOUT-A-FAIT-DIFFERENTE");
my $fp4b = zcsng_cachebust($b4b, "zimbra", "zimbra.web.xml.in");
print "4. lien symbolique (cible variable, exclue)  : $fp4a vs $fp4b -> ", ($fp4a eq $fp4b ? "IDENTIQUE, OK" : "DIFFÈRE, ÉCHEC"), "\n";
$code = 1 if $fp4a ne $fp4b;
print "   (et identique au cas sans lien : ", ($fp4a eq $fp1 ? "oui" : "NON"), ")\n";
$code = 1 if $fp4a ne $fp1;

# 5. deux jars au MÊME contenu mais aux horodatages internes différents (deux constructions ant) : l'empreinte
#    ne doit PAS bouger, parce que zcsng_cachebust passe le normaliseur File::StripNondeterminism (à
#    SOURCE_DATE_EPOCH, fixé en tête) avant de hacher. Sans ce passage, les octets des
#    jars diffèrent et l'empreinte bouge.
my $b5a = stage("f", "HORODATAGE-1", "hello=bonjour\n");
my $b5b = stage("g", "HORODATAGE-1", "hello=bonjour\n");
jar("$b5a/opt/zimbra/jetty_base/webapps/zimbra/WEB-INF/lib/zm-x.jar", 1700001000);
jar("$b5b/opt/zimbra/jetty_base/webapps/zimbra/WEB-INF/lib/zm-x.jar", 1700002000);
my $fp5a = zcsng_cachebust($b5a, "zimbra", "zimbra.web.xml.in");
my $fp5b = zcsng_cachebust($b5b, "zimbra", "zimbra.web.xml.in");
print "5. jar à horodatages internes différents (normalisé) : $fp5a vs $fp5b -> ",
      ($fp5a eq $fp5b ? "IDENTIQUE, OK" : "DIFFÈRE, ÉCHEC"), "\n";
$code = 1 if $fp5a ne $fp5b;

my $wx = slurp("$b1/opt/zimbra/jetty_base/webapps/zimbra/WEB-INF/web.xml");
my $in = slurp("$b1/opt/zimbra/jetty_base/etc/zimbra.web.xml.in");
my $both = ($wx =~ /\Q$fp1\E/ && $in =~ /\Q$fp1\E/);
my $none = ($wx !~ /ZCSNG_CACHEBUST/ && $in !~ /ZCSNG_CACHEBUST/);
print "3. injection (web.xml == .in, pas de @@) : ", ($both && $none ? "OK" : "ÉCHEC"), "\n";
$code = 1 unless $both && $none;

print $code == 0 ? "EMPREINTE : conforme\n" : "EMPREINTE : NON conforme\n";
exit $code;
