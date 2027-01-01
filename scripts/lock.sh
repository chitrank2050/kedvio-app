# shellcheck shell=sh
# For the scripts that must not run twice at once. install.sh has its own copy, since it runs alone.
# Holds the file $1 for this script. macOS lets go of it when the script ends, however it ends.
take_lock() {
    exec 9> "$1"
    /usr/bin/perl -MFcntl=:flock -e 'open(my $file, ">&=", 9) or exit 1; flock($file, LOCK_EX | LOCK_NB) or exit 1'
}
