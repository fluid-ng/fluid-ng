#!/usr/bin/perl
# Minimal static HTTP server for the essays where python3 is absent (noble build image): GET and HEAD,
# files under one directory (symbolic links followed, but never out of it), 127.0.0.1 only.
#   perl serveur.pl <répertoire> <port>
use strict;
use warnings;
use IO::Socket::INET;
use Cwd qw(realpath);

my ($root, $port) = @ARGV;
$root = realpath($root) or die "répertoire introuvable\n";
my $server = IO::Socket::INET->new(LocalAddr => '127.0.0.1', LocalPort => $port, Listen => 16, ReuseAddr => 1)
    or die "écoute impossible : $!\n";
$SIG{CHLD} = 'IGNORE';
$| = 1;
while (my $c = $server->accept) {
    next if fork;  # the child serves, the parent goes back to accept
    $c->autoflush(1);
    my $line = <$c> // '';
    while (my $h = <$c>) { last if $h =~ /^\r?\n$/ }
    my ($method, $path) = $line =~ m{^(GET|HEAD) (/[^ ?#]*)};
    if (!$method) { print $c "HTTP/1.0 400 Bad Request\r\nContent-Length: 0\r\n\r\n"; exit 0 }
    $path =~ s/%([0-9A-Fa-f]{2})/chr(hex($1))/ge;
    my $file = realpath("$root$path");
    if (!defined $file || index($file, "$root/") != 0 || !-f $file) {
        print $c "HTTP/1.0 404 Not Found\r\nContent-Length: 0\r\n\r\n";
        exit 0;
    }
    open(my $fh, '<:raw', $file) or do { print $c "HTTP/1.0 403 Forbidden\r\nContent-Length: 0\r\n\r\n"; exit 0 };
    printf $c "HTTP/1.0 200 OK\r\nContent-Length: %d\r\nContent-Type: application/octet-stream\r\n\r\n", -s $file;
    if ($method eq 'GET') { local $/ = \65536; while (my $b = <$fh>) { print $c $b } }
    exit 0;
}
