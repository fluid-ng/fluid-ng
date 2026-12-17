#!/usr/bin/perl
# Test of the cache fingerprint (fluid-ng, reproducibility mechanism A), WITHOUT a full build.
# Extracts the zcsng_cachebust function from the PREPARED pkg-builder.pl (the one that will run) and exercises it on
# synthetic "stages". Checks:
#   1. REPRODUCIBILITY: same served content -> same fingerprint, even if jetty_base/work (JSP) differs;
#   2. SENSITIVITY: a translation that changes -> different fingerprint (the browsers' cache drops);
#   3. INJECTION: the split web.xml and the .in carry the SAME fingerprint, and no @@ZCSNG_CACHEBUST@@ is left;
#   5. JARS: two jars of the same content but different internal timestamps -> same fingerprint, because
#      zcsng_cachebust runs the File::StripNondeterminism normalizer (dh's own library, at
#      SOURCE_DATE_EPOCH) before hashing. Needs libfile-stripnondeterminism-perl (pulled by debhelper,
#      via dh-strip-nondeterminism) and zip -- both present on the build image.
#
# Scope: the fingerprint only covers the BUILT content (webapps/<zimbra|zimbraAdmin>). A customization
# made by hand on the server (a skin added afterwards) does not enter the cache-buster -- exactly
# like the build date today; this is not a regression.
#
# Usage: perl repro-empreinte.pl <path to a prepared pkg-builder.pl (zm-web-client or zm-admin-console)>
use strict;
use warnings;
use File::Path qw(make_path remove_tree);
use File::Basename qw(dirname);

my $pkgb = shift or die "usage: repro-empreinte.pl <pkg-builder.pl>\n";
open(my $fh, "<:raw", $pkgb) or die "reading $pkgb: $!\n";
local $/; my $src = <$fh>; close($fh);

my ($sub) = $src =~ /(sub zcsng_cachebust\(\$\$\$\).*?\n   return \$fp;\n\})/s;
die "zcsng_cachebust not found in $pkgb (patch not applied?)\n" unless $sub;

# the function calls Die(...); we provide it.
sub Die { die "Die: @_\n" }
eval "$sub; 1" or die "eval of zcsng_cachebust: $@\n";

# zcsng_cachebust normalizes jar/zip files with the File::StripNondeterminism normalizer at a canonical time;
# without SOURCE_DATE_EPOCH it stops (as in a real build, where dpkg-buildpackage exports it). We set it
# for all cases, not only case 5.
$ENV{SOURCE_DATE_EPOCH} = 1700000000;

my $T = "/tmp/repro-empreinte.$$"; remove_tree($T); make_path($T);
END { remove_tree($T) if $T && -d $T }

sub w { my ($p, $c) = @_; make_path(dirname($p)); open(my $f, ">:raw", $p) or die "$p: $!"; print $f $c; close($f); }
sub slurp { open(my $f, "<:raw", $_[0]) or return ""; local $/; my $c = <$f>; close($f); $c }

# creates a jar (zip) at a given path, whose entry carries the timestamp $epoch -- to simulate two
# ant builds that stamp the same content at different dates.
sub jar {
   my ($path, $epoch) = @_;
   make_path(dirname($path));
   my $d = "$T/jarsrc.$epoch"; remove_tree($d); make_path($d);
   w("$d/pareil.txt", "same content in both jars\n");
   utime($epoch, $epoch, "$d/pareil.txt") or die "utime: $!";
   system("cd \"$d\" && zip -X -q \"$path\" pareil.txt") == 0 or die "zip unavailable or failed: $?\n";
   remove_tree($d);
}

# builds a synthetic webclient stage; $work = content of the precompiled JSP (excluded), $msg = a translation,
# $link (optional) = content of the target of a symlink placed in the webapp (must be IGNORED, like find -type f)
sub stage {
   my ($name, $work, $msg, $link) = @_;
   my $base = "$T/$name/zimbra-mbox-webclient-war";
   my $wa   = "$base/opt/zimbra/jetty_base/webapps/zimbra";
   w("$wa/WEB-INF/web.xml", "<web><param-value>\@\@ZCSNG_CACHEBUST\@\@</param-value>"
                          . "<param-value>\@\@ZCSNG_CACHEBUST\@\@</param-value></web>");
   w("$wa/js/Startup_all.js", "var x=1; // CLIENT_RELEASE 20261109140000\n");
   w("$wa/messages/I18nMsg.properties", $msg);
   w("$wa/WEB-INF/work/jsp/_login.class", $work);           # precompiled JSP: must be IGNORED
   if (defined $link) {
      my $target = "$T/$name/cible-hors-webapp.txt";        # target not packaged as is
      w($target, $link);
      symlink($target, "$wa/js/lien-skin.js") or die "symlink: $!";  # the .deb keeps the link, not the target
   }
   w("$base/opt/zimbra/jetty_base/etc/zimbra.web.xml.in", "<web>%%VAR%% <param-value>\@\@ZCSNG_CACHEBUST\@\@</param-value></web>");
   return $base;
}

my $code = 0;
my $b1 = stage("a", "TIMESTAMP-1", "hello=bonjour\n");
my $fp1 = zcsng_cachebust($b1, "zimbra", "zimbra.web.xml.in");

my $b2 = stage("b", "TIMESTAMP-2-ALL-DIFFERENT", "hello=bonjour\n");  # different work/, same served content
my $fp2 = zcsng_cachebust($b2, "zimbra", "zimbra.web.xml.in");

my $b3 = stage("c", "TIMESTAMP-1", "hello=hi\n");                      # a translation changed
my $fp3 = zcsng_cachebust($b3, "zimbra", "zimbra.web.xml.in");

print "1. reproducibility (different work/) : $fp1 vs $fp2 -> ", ($fp1 eq $fp2 ? "IDENTICAL, OK" : "DIFFERS, FAIL"), "\n";
$code = 1 if $fp1 ne $fp2;
print "2. sensitivity (translation changed)   : $fp1 vs $fp3 -> ", ($fp1 ne $fp3 ? "DIFFERS, OK" : "IDENTICAL, FAIL"), "\n";
$code = 1 if $fp1 eq $fp3;

# 4. a symlink in the webapp, whose target varies: the fingerprint must NOT move (the .deb
#    keeps the link, not the target content; pkg-build.pl packs `find -type f`, which excludes links).
my $b4a = stage("d", "TIMESTAMP-1", "hello=bonjour\n", "TARGET-A");
my $fp4a = zcsng_cachebust($b4a, "zimbra", "zimbra.web.xml.in");
my $b4b = stage("e", "TIMESTAMP-1", "hello=bonjour\n", "TARGET-B-QUITE-DIFFERENT");
my $fp4b = zcsng_cachebust($b4b, "zimbra", "zimbra.web.xml.in");
print "4. symlink (variable target, excluded)  : $fp4a vs $fp4b -> ", ($fp4a eq $fp4b ? "IDENTICAL, OK" : "DIFFERS, FAIL"), "\n";
$code = 1 if $fp4a ne $fp4b;
print "   (and identical to the case without link: ", ($fp4a eq $fp1 ? "yes" : "NO"), ")\n";
$code = 1 if $fp4a ne $fp1;

# 5. two jars of the SAME content but different internal timestamps (two ant builds): the fingerprint
#    must NOT move, because zcsng_cachebust runs the File::StripNondeterminism normalizer (at
#    SOURCE_DATE_EPOCH, set at the top) before hashing. Without this pass, the bytes of the
#    jars differ and the fingerprint moves.
my $b5a = stage("f", "TIMESTAMP-1", "hello=bonjour\n");
my $b5b = stage("g", "TIMESTAMP-1", "hello=bonjour\n");
jar("$b5a/opt/zimbra/jetty_base/webapps/zimbra/WEB-INF/lib/zm-x.jar", 1700001000);
jar("$b5b/opt/zimbra/jetty_base/webapps/zimbra/WEB-INF/lib/zm-x.jar", 1700002000);
my $fp5a = zcsng_cachebust($b5a, "zimbra", "zimbra.web.xml.in");
my $fp5b = zcsng_cachebust($b5b, "zimbra", "zimbra.web.xml.in");
print "5. jar with different internal timestamps (normalized) : $fp5a vs $fp5b -> ",
      ($fp5a eq $fp5b ? "IDENTICAL, OK" : "DIFFERS, FAIL"), "\n";
$code = 1 if $fp5a ne $fp5b;

my $wx = slurp("$b1/opt/zimbra/jetty_base/webapps/zimbra/WEB-INF/web.xml");
my $in = slurp("$b1/opt/zimbra/jetty_base/etc/zimbra.web.xml.in");
my $both = ($wx =~ /\Q$fp1\E/ && $in =~ /\Q$fp1\E/);
my $none = ($wx !~ /ZCSNG_CACHEBUST/ && $in !~ /ZCSNG_CACHEBUST/);
print "3. injection (web.xml == .in, no @@) : ", ($both && $none ? "OK" : "FAIL"), "\n";
$code = 1 unless $both && $none;

print $code == 0 ? "FINGERPRINT: pass\n" : "FINGERPRINT: fail\n";
exit $code;
