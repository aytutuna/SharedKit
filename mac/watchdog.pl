#!/usr/bin/perl
# Runs a command in its own process group and kills it if it runs past the limit or this process is told to stop,
# so a hung job cannot hold the Mac's lock. Test runners start workers that leave the group, so every process the
# command starts is remembered (with its start time, so a reused pid is never hit) and killed too, also after a
# normal exit.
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

# A reader that is gone must not stop the kills below, and nothing is printed before them.
$SIG{PIPE} = 'IGNORE';

my %seen;    # pid => start time

sub processes {
    my %list;
    open(my $ps, '-|', 'ps', '-axo', 'pid=,ppid=,lstart=') or return;
    while (<$ps>) {
        $list{$1} = [$2, $3] if /^\s*(\d+)\s+(\d+)\s+(.+?)\s*$/;
    }
    close $ps;
    return %list;
}

sub remember {
    my %list = processes();
    my %children;
    push @{ $children{ $list{$_}[0] } }, $_ for keys %list;
    my @todo = ($pid);
    while (@todo) {
        my $p = shift @todo;
        $seen{$p} = $list{$p}[1] if $list{$p};
        push @todo, @{ $children{$p} || [] };
    }
}

sub kill_seen {
    my ($sig) = @_;
    my %list = processes();
    for my $p (keys %seen) {
        kill $sig, $p if $p != $$ && $list{$p} && $list{$p}[1] eq $seen{$p};
    }
}

# Asks the job to stop, waits for the command to go, then kills whatever is left of it.
sub stop_job {
    remember();
    kill 'TERM', -$pid;
    kill_seen('TERM');
    for (1 .. $grace) {
        last if waitpid($pid, WNOHANG) == $pid;
        sleep 1;
    }
    kill 'KILL', -$pid;
    kill_seen('KILL');
    waitpid($pid, WNOHANG);
}

# After a normal exit only the leftovers go.
sub sweep {
    kill 'TERM', -$pid;
    kill_seen('TERM');
    sleep 2;
    kill 'KILL', -$pid;
    kill_seen('KILL');
}

for my $sig (qw(HUP TERM INT)) {
    $SIG{$sig} = sub { stop_job(); exit 143 };
}

my $end = time + $limit;
my $next = 0;
while (1) {
    if (time >= $next) {
        remember();
        $next = time + 5;
    }
    if (waitpid($pid, WNOHANG) == $pid) {
        my $rc = $? & 127 ? 128 + ($? & 127) : $? >> 8;
        sweep();
        exit $rc;
    }
    if (time >= $end) {
        stop_job();
        print STDERR "watchdog: stopped after $limit seconds\n";
        exit 124;
    }
    select(undef, undef, undef, 1);
}
