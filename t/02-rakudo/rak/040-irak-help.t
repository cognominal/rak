use Test;
use nqp;

# Help from the command palette (rak-plans/features/help.md): the cursor
# path, the suggested help entry, and Alt-h. No terminal.

plan 4;

%*ENV<RAKUDO_LINE_EDITOR> = 'none';   # keep the history file alone
my $repl = REPL.new(nqp::getcomp('Raku'), {}, True);
sub path($text, $pos) { $repl.irak-cursor-path($text, $pos) }

subtest 'the cursor path' => {
    my @p = path('my $a; $a = 1', 7);
    is @p.head, 'sigil', 'on $: the sigil first';
    ok @p.first('variable', :k) < @p.first('EXPR', :k), 'then the variable, then the assignment';
    is path('$a = 1', 0).head, 'sigil', 'an undeclared variable too';
    is path('my $a; $a = 1', 8).head, 'identifier', 'on the name: not the sigil';
    ok path('ls | grep foo', 7).grep('rak-pipeline'), 'in a pipe stage';
    is path('my ~who = "x"', 3).head, 'sigil', 'a rak sigil';
    is path('say 1', 5).head, path('say 1', 4).head, 'at the end: the token before';
    is-deeply path('$a = (', 0), <sigil variable>, 'no parse: the variable rule';
    is-deeply path('x ~who (', 4), <identifier name longname desigilname variable>,
      'no parse: inside a rak-sigiled name';
    nok path('# x', 0).grep('variable' | 'sigil'), 'a comment is no variable';
    is-deeply path('ls | (', 3), ('rak-pipe-sep',), 'no parse: the pipe rule';
    is-deeply path('BEGIN $x', 6), <sigil variable>, 'code that would run is not parsed';
    is-deeply path('  ', 1), (), 'nothing';
}

subtest 'the help sections' => {
    is-deeply REPL::Help.sections.map(*<name>).List, <pipes sigils>, 'pipes, sigils';
    like REPL::Help.text('sigils', 'en'), /^ 'Sigils' /, 'the sigils text';
    is REPL::Help.text('sigils', 'fr'), REPL::Help.text('sigils', 'en'), 'English when untranslated';
    nok REPL::Help.text('nope', 'en').defined, 'an unknown section';
}

subtest 'the suggested entry' => {
    is REPL::Help.suggest(path('my $a; $a = 1', 7)), 1, 'on a sigil: sigils';
    is REPL::Help.suggest(path('ls | grep foo', 7)), 0, 'in a pipe: pipes';
    is REPL::Help.suggest(path('@a | sort', 0)), 1, 'the innermost wins: sigils';
    is REPL::Help.suggest(path('ls | (', 3)), 0, 'on a pipe that does not parse: pipes';
    nok REPL::Help.suggest(path('say 1', 0)).defined, 'none';
}

subtest 'Alt-h asks for the help palette' => {
    my $tem = REPL::TEM.new(:transcript(REPL::Transcript.new));
    $tem.begin(:prompt('[0] > '));
    $tem.key('Alt-h');
    is $tem.take-palette, 'help', 'Alt-h';
    $tem.key('Alt-x');
    is $tem.take-palette, 'all', 'Alt-x';
    $tem.key($_) for <a b>;
    is $tem.offset, 2, 'the cursor offset';
}
