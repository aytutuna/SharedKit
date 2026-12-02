#!/usr/bin/perl
# Runs a command in its own process group and kills the group if it runs past the limit or this process is
# told to stop, so a hung job cannot hold the Mac's lock.
#   watchdog.pl <seconds> <command> [args...]
use strict;
use warnings;
use POSIX qw(setsid WNOHANG);

my $limit = shift @ARGV;
my $pid = fork();
die "fork: $!" unless defined $pid;
if (!$pid) {
    setsid();
    exec @ARGV or die "exec: $!";
}

sub stop_group {
    kill 'TERM', -$pid;
    sleep 10;
    kill 'KILL', -$pid;
    waitpid($pid, 0);
}
for my $sig (qw(HUP TERM INT)) {
    $SIG{$sig} = sub { stop_group(); exit 143 };
}

my $end = time + $limit;
while (1) {
    if (waitpid($pid, WNOHANG) == $pid) {
        exit($? & 127 ? 128 + ($? & 127) : $? >> 8);
    }
    if (time >= $end) {
        print STDERR "watchdog: stopped after $limit seconds\n";
        stop_group();
        exit 124;
    }
    select(undef, undef, undef, 1);
}
