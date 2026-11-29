# Run by the build through ./rak: loads the modules irak loads at startup,
# so that they are precompiled for this build's compiler id now rather than
# on the first irak start (some 12 seconds). Each build changes the id, since
# it includes a digest of the sources. Once they are precompiled this takes
# a fraction of a second.

my $start = BEGIN now;   # before the uses, which run at compile time

use Terminal::LineEditor;
use Terminal::LineEditor::RawTerminalInput;

my $took = now - $start;
note "    Precompiled irak's line editor in {$took.round(0.1)} seconds" if $took > 1;
