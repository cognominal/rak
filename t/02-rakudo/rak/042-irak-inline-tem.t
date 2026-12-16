use Test;

# Inline TEM's model (rak-plans/features/inline-tem.md, step 1): REPL::TEM
# gives the rows to commit for a finished submission, and the live region
# for a screen size, cut to fit. The tests compare them as text.

plan 9;

sub transcript() {
    my $t = REPL::Transcript.new;
    $t.start(:prompt('[0] > '), :source('say "hi"')); $t.output("hi\n"); $t.finish(0);
    $t.start(:prompt('[0] > '), :source('die')); $t.error('Died'); $t.finish(1);
    $t.start(:prompt('[0] > '), :source('lines'));
    $t.output((1..30).map({ "line $_\n" }).join);
    $t.finish(0);
    $t
}

sub keys($tem, *@k) { $tem.key($_) for @k }
sub plain(@rows) { @rows.map(*.subst(/ \e '[' <[0..9;:]>* 'm' /, '', :g).trim-trailing).List }
sub live($tem)   { plain $tem.live<rows> }

# stages: the spaced pipes cut the input; expr: the offset of the cursor
my &feedback = -> $buffer, $pos {
    my @stages;
    my $from = 0;
    for $buffer.split(/ \h '|' \h /, :v) -> $piece, $pipe? {
        @stages.push: Map.new: (:from(+$from), :to($from + $piece.chars), :syntax<plain>,
          :in(@stages ?? 'values' !! ''), :out<?>);
        $from += $piece.chars + ($pipe // '').chars;
    }
    Map.new: (:@stages, :expr("at $pos"))
}
my %status = cwd => '/';

subtest 'the rows to commit' => {
    my $t   = transcript;
    my $tem = REPL::TEM.new(:transcript($t), :rows(20), :cols(30));
    is plain($tem.commit-rows($t[0])).join("\n"), qq:to/END/.chomp, 'a short output';
        [0] > say "hi"
        hi
        END
    is plain($tem.commit-rows($t[2])).join("\n"), q:to/END/.chomp, 'a long one, folded';
        [0] > lines
        line 1
        line 2
        line 3
        line 4
        line 5
        … 25 more lines (Alt-k)
        END
    is $tem.commit-rows($t[2], :full).elems, 31, 'or whole';
    ok $tem.commit-rows($t[1])[0].starts-with("\e[31m[0] >"), 'a failed prompt is red';
    nok $tem.commit-rows($t[0]).join.contains("\e[31m"), 'not the others';

    keys $tem, 'Alt-k';
    is $tem.selected, 2, 'the last one is selected';
    nok $tem.commit-rows($t[2]).join.contains("\e[7m"), 'but is not committed so';
    keys $tem, 'o';
    is $tem.commit-rows($t[2]).elems, 7, 'nor expanded';

    $tem.bind: { input => { transcript => <alt+b> } };
    is plain($tem.commit-rows($t[2])).tail, '… 25 more lines (Alt-b)',
      'the fold names the key bound';

    my $narrow = REPL::TEM.new(:transcript($t), :rows(20), :cols(8));
    is plain($narrow.commit-rows($t[0])).join("\n"), "[0] > sa\ny \"hi\"\nhi",
      'wrapped at the width';
}

subtest 'the live region while editing' => {
    my $tem = REPL::TEM.new(:transcript(transcript), :&feedback, :status({ %status.Map }),
      :!color, :rows(15), :cols(30));
    $tem.begin(:prompt('[1] > '));
    keys $tem, |'ls | grep'.comb;
    is live($tem).join("\n"), q:to/END/.chomp, 'the input, the feedback lines, the status';
        [1] > ls | grep
              → ? _v ?_
        at 9
        /                 [1] · exit 0
        END
    is-deeply $tem.live<cursor>, (0, 15), 'the cursor, in the region';
    nok live($tem).join.contains('line 30'), 'nothing of the transcript';
    $tem.rows = 14;
    is live($tem).elems, 4, 'the same on 14 rows';
    $tem.rows = 10;
    is live($tem).join("\n"), "[1] > ls | grep\n/                 [1] · exit 0",
      'no feedback lines under 12 rows';
    $tem.rows = 15;
    keys $tem, 'Alt-f';
    is live($tem).elems, 2, 'nor with Alt-f';

    my $bare = REPL::TEM.new(:transcript(REPL::Transcript.new), :rows(15), :cols(30));
    $bare.begin(:prompt('> '));
    is live($bare).join("\n"), '>', 'no status line without a status';
}

subtest 'an input taller than the screen' => {
    my $tem = REPL::TEM.new(:transcript(transcript), :&feedback, :status({ %status.Map }),
      :!color, :rows(5), :cols(30));
    $tem.begin(:prompt('> '));
    for 1..9 { keys $tem, |"l$_".comb, "Alt-\r" }
    keys $tem, |'l10'.comb;
    is live($tem).join("\n"), q:to/END/.chomp, 'the rows around the cursor';
          l7
          l8
          l9
          l10
        /                       exit 0
        END
    is-deeply $tem.live<cursor>, (3, 5), 'the cursor on its row';
    keys $tem, |('CursorUp' xx 9);
    is live($tem).head(2).join("\n"), "> l1\n  l2", 'the cursor at the top';
    is-deeply $tem.live<cursor>, (0, 4), 'and its row with it';
    keys $tem, |('CursorDown' xx 5);
    is live($tem)[3], '  l6', 'moving down brings its row in';
    is-deeply $tem.live<cursor>, (3, 4), 'at the bottom';

    $tem.rows = 15;
    keys $tem, |('CursorDown' xx 4), 'Ctrl-E';
    for 11..15 { keys $tem, "Alt-\r", |"l$_".comb }
    is live($tem).elems, 15, 'no taller than 15 rows';
    is live($tem).tail(2).join("\n"), "  l15\n/                       exit 0",
      'the feedback lines go first';
    $tem.rows = 14;
    is live($tem).elems, 14, 'nor than 14';
}

subtest 'a narrow screen' => {
    my $tem = REPL::TEM.new(:transcript(REPL::Transcript.new), :rows(10), :cols(6));
    $tem.begin(:prompt('> '));
    keys $tem, |'abcdefghij'.comb;
    is live($tem).join("\n"), "> abcd\nefghij\n", 'the input wraps, the cursor on a row of its own';
    is-deeply $tem.live<cursor>, (2, 0), 'the cursor past a full row';
    $tem.rows = 2;
    is live($tem).join("\n"), "efghij\n", 'cut to the rows around the cursor';
}

subtest 'the live region of a running submission' => {
    my %st = cwd => '/';
    my $t = transcript;
    $t.start(:prompt('[1] > '), :source('seq'));
    $t.output((1..100).map({ "n $_\n" }).join);
    my $tem = REPL::TEM.new(:transcript($t), :status({ %st.Map }), :!color,
      :rows(15), :cols(30));
    my @rows = live($tem);
    is @rows.elems, 15, 'it fills the screen';
    is @rows.head, '[1] > seq', 'the submission';
    is @rows[1], 'n 88', 'then the last rows of its output';
    is @rows[*-2], 'n 100', 'down to the last';
    like @rows.tail, / 'running' /, 'then the status line';
    nok $tem.live<cursor>.defined, 'no cursor';
    $tem.rows = 5;
    is live($tem).head(4).join("\n"), "[1] > seq\nn 98\nn 99\nn 100", 'on 5 rows';

    my $short = REPL::Transcript.new;
    $short.start(:prompt('> '), :source('say 1'));
    $short.output("1\n");
    my $s = REPL::TEM.new(:transcript($short), :status({ %st.Map }), :!color,
      :rows(15), :cols(30));
    is live($s).elems, 3, 'a short output, a short region';
}

subtest 'the stages and counts lines of a running submission' => {
    sub stage($from, $to, $in) {
        Map.new: (:$from, :$to, :syntax<plain>, :$in, :out<?>, :key($from))
    }
    my $source = (1..4).map({ "a$_ | b$_" }).join("\n");
    my @stages;
    my $at = 0;
    for $source.lines {
        @stages.push: stage($at, $at + 2, ''), stage($at + 5, $at + 7, 'values');
        $at += .chars + 1;
    }
    my %st = cwd => '/', stages => @stages.List,
      counts => Map.new(@stages.map({ ~.<from> => Map.new((:count(3), :!running)) }));
    my $t = REPL::Transcript.new;
    $t.start(:prompt('> '), :$source);
    $t.output((1..20).map({ "n $_\n" }).join);
    my $tem = REPL::TEM.new(:transcript($t), :status({ %st.Map }), :!color,
      :rows(15), :cols(30));
    my @rows = live($tem);
    is @rows.elems, 15, 'it fills the screen';
    is @rows[0..2].join("\n"), "> a1 | b1\n  → ? v ?\n  _3_ _3_",
      'under each line, its stages and counts lines';
    is @rows[*-2], 'n 20', 'the output tail under the submission';
    $tem.rows = 13;
    is live($tem)[*-2], '  _3_ _3_', 'no room for the tail: it goes first';
    $tem.rows = 12;
    is live($tem).elems, 5, 'too tall: the tail and the feedback lines go';
    is live($tem).head(4).join("\n"), "> a1 | b1\n  a2 | b2\n  a3 | b3\n  a4 | b4",
      'then the feedback lines go';
    $tem.rows = 4;
    is live($tem).join("\n"), "> a1 | b1\n  a2 | b2\n  a3 | b3\n/                   running 0s",
      'then the submission keeps its first rows';
}

subtest 'between submissions' => {
    my $tem = REPL::TEM.new(:transcript(transcript), :status({ %status.Map }), :!color,
      :rows(15), :cols(30));
    is live($tem).join("\n"), '/                       exit 0', 'only the status line';
}

subtest 'the OSC 133 marks, and the rows in two parts' => {
    my $t   = transcript;
    my $tem = REPL::TEM.new(:transcript($t), :rows(20), :cols(30));
    my sub marks(@rows) { @rows.join("\n").subst(/ \e '[' <[0..9;:]>* 'm' /, '', :g)
      .subst(/ \e ']133;' (<-[\e]>*) \e '\\' /, { "<$0>" }, :g) }
    is marks($tem.commit-rows($t[0], :osc133)), "<A>[0] > <B>say \"hi\"\n<C>hi<D;0>",
      'A and B around the prompt, C and D around the output';
    is marks($tem.commit-rows($t[1], :osc133)).lines.tail.ends-with('<D;1>'), True,
      'D has the exit status';
    is marks($tem.commit-rows($t[0], :osc133, :part<source>)), "<A>[0] > <B>say \"hi\"",
      'the source rows alone';
    is marks($tem.commit-rows($t[0], :osc133, :part<body>)), "<C>hi<D;0>",
      'then the body';
    is marks($tem.commit-rows($t[2], :part<body>)).lines.elems, 6, 'folded too';
}

subtest 'the transcript browser: its keys and `/` search' => {
    my $tem = REPL::TEM.new(:transcript(transcript), :status({ %status.Map }), :!color,
      :inline, :rows(15), :cols(30));
    my sub status() { plain($tem.frame<rows>).tail }
    $tem.begin(:prompt('[3] > '));
    keys $tem, 'PageUp';
    is $tem.focus, 'transcript', 'PageUp from the input opens the browser';
    is $tem.selected, 2, 'on the last submission';
    keys $tem, 'q';
    is $tem.focus, 'input', 'q leaves it';
    keys $tem, 'PageDown';
    is $tem.focus, 'input', 'PageDown from the input does not open it';

    keys $tem, 'Alt-k', '/', |'HI'.comb;
    is status(), '/HI', 'the search typed shows on the status line';
    keys $tem, 'Ctrl-M';
    is $tem.selected, 0, 'Enter finds it upward, case aside, in the source or output';
    keys $tem, 'N';
    is $tem.selected, 0, 'N finds nothing below that has it';
    is status(), 'no match: HI', 'and says so';
    keys $tem, 'j', 'j';
    isnt status(), 'no match: HI', 'until the next key';
    keys $tem, '/', |'died'.comb, 'Ctrl-M';
    is $tem.selected, 1, 'an error is searched too';
    keys $tem, '/', |'line 3'.comb, 'Ctrl-M';
    is $tem.selected, 1, 'nothing above has it';
    keys $tem, 'N';
    is $tem.selected, 2, 'N finds it below, in a folded output';
    keys $tem, '/', 'x', 'Escape';
    is $tem.selected, 2, 'Escape gives a search up';
    is $tem.focus, 'transcript', 'and stays in the browser';
    keys $tem, 'k', 'i';
    is $tem.focus, 'input', 'i leaves it';
    is $tem.buffer, 'die', 'with the selected source in the input';
}
