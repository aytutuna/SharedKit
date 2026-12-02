#!/usr/bin/perl
# Runs a command in its own process group and kills the group if it runs past the limit or this process is
# told to stop, so a hung job cannot hold the Mac's lock.
#   watchdog.pl <seconds> <command> [args...]
use strict;
use warnings;
use POSIX qw(setsid WNOHANG);

my $limit = shift @ARGV;
my $grace = 25;
my $pid = fork();
die "fork: $!" unless defined $pid;
if (!$pid) {
    setsid();
    exec @ARGV or die "exec: $!";
}

# A reader that is gone must not stop the kill below, and nothing is printed before it.
$SIG{PIPE} = 'IGNORE';

# Asks the group to stop, waits for the command to go, then kills whatever is left of the group.
sub stop_group {
    kill 'TERM', -$pid;
    kill 'TERM', $pid;
    for (1 .. $grace) {
        last if waitpid($pid, WNOHANG) == $pid;
        sleep 1;
    }
    kill 'KILL', -$pid;
    kill 'KILL', $pid;
    waitpid($pid, WNOHANG);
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
        stop_group();
        print STDERR "watchdog: stopped after $limit seconds\n";
        exit 124;
    }
    select(undef, undef, undef, 1);
}
