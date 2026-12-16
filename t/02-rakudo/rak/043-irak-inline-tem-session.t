use Test;

# Inline TEM's driver (rak-plans/features/inline-tem.md, step 2): a real
# session, typed into `script`, whose output a small terminal emulator plays
# back. The tests compare its scrollback and screen as text, never the
# escapes: each submission committed once, in order, no stray row left by
# the live region, and the OSC 133 marks a shell sends. irak starts in TEM
# unless IRAK_TEM=0 or the irak config file turns it off.

my $root = $*PROGRAM.absolute.IO.parent(4);
plan :skip-all('rak-pty is not built') unless $root.add('rak-pty').x;
plan 10;

# an irak config directory of the tests' own, not the user's
my $config = $*TMPDIR.add("irak-inline-tem-{$*PID}");
$config.add('rak').mkdir;
END { try .unlink for $config.add('rak').dir; try $config.add('rak').rmdir; try $config.rmdir }
sub irak-toml(Str $toml) {
    my $file = $config.add('rak/irak.toml');
    $toml.defined ?? $file.spurt($toml) !! (try $file.unlink);
}

# A terminal of $rows by $cols: what inline TEM writes on the normal screen
# (CR, LF, CSI A to D, G, K and J, SGR, synchronized output), with a
# scrollback. Escapes it does not know change nothing; the alternate screen
# is noted and what is written there dropped, the cursor restored as it ends.
class Screen {
    has Int $.rows;
    has Int $.cols;
    has @.screen;
    has @.scrollback;
    has @.marks;            # the OSC 133 marks, in order
    has Bool $.alt-seen = False;
    has Bool $.cleared  = False;  # CSI 2 J or 3 J
    has @.frames;           # the text at the end of each synchronized write
    has Int $!r = 0;
    has Int $!c = 0;
    has Bool $!wrap = False;    # a row was filled: the next character wraps
    has Bool $!alt  = False;
    has Str  $.alt-text = '';   # what was written on the alternate screen
    has      @!saved;           # the cursor, saved as the alternate screen starts

    submethod TWEAK() { @!screen = (^$!rows).map({ self!blank }) }
    method !blank() { [' ' xx $!cols] }
    method !lf() {
        if $!r == $!rows - 1 {
            @!scrollback.push: @!screen.shift.join.trim-trailing;
            @!screen.push: self!blank;
        }
        else { $!r++ }
    }

    method feed(Str:D $s --> Nil) {
        for $s.comb(/ \e '[' <[\x30..\x3F]>* <[\x20..\x2F]>* <[\x40..\x7E]>
                    | \e ']' .*? [ \x07 | \e '\\' ]
                    | \e .
                    | . /) -> $t {
            if $t.starts-with("\e[") {
                my $p = $t.substr(2, *-1);
                given $t.substr(*-1) {
                    when 'h' | 'l' {
                        if $p eq '?1049' {
                            $!alt = $_ eq 'h';
                            $!alt ?? (@!saved = $!r, $!c) !! (($!r, $!c) = @!saved);
                            $!alt-seen ||= $!alt;
                        }
                        @!frames.push: self.text if $p eq '?2026' && $_ eq 'l' && !$!alt;
                    }
                    next if $!alt;
                    when 'A' { $!r = 0 max $!r - ($p || 1); $!wrap = False }
                    when 'B' { $!r = $!rows - 1 min $!r + ($p || 1); $!wrap = False }
                    when 'C' { $!c = $!cols - 1 min $!c + ($p || 1); $!wrap = False }
                    when 'D' { $!c = 0 max $!c - ($p || 1); $!wrap = False }
                    when 'G' { $!c = $!cols - 1 min ($p || 1) - 1; $!wrap = False }
                    when 'K' { @!screen[$!r][$_] = ' ' for $!c ..^ $!cols }
                    when 'J' {
                        if $p eq '2' | '3' { $!cleared = True; next }
                        @!screen[$!r][$_] = ' ' for $!c ..^ $!cols;
                        @!screen[$_] = self!blank for $!r + 1 ..^ $!rows;
                    }
                }
            }
            elsif $t.starts-with("\e]133;") {
                @!marks.push: $t.substr(6).subst(/ [ \x07 | \e '\\' ] $ /, '');
            }
            elsif $!alt { $!alt-text ~= $t unless $t.starts-with("\e") }
            elsif $t.starts-with("\e") { }
            elsif $t eq "\r" { $!c = 0; $!wrap = False }
            elsif $t eq "\n" { self!lf; $!wrap = False }
            elsif $t eq "\r\n" { $!c = 0; self!lf; $!wrap = False }  # one grapheme
            elsif $t.ord < 32 { }
            else {
                if $!wrap { $!c = 0; self!lf; $!wrap = False }
                @!screen[$!r][$!c] = $t;
                $!c == $!cols - 1 ?? ($!wrap = True) !! $!c++;
            }
        }
    }

    # The scrollback, then the screen, without trailing blanks.
    method text(--> Str:D) {
        (|@!scrollback, |@!screen.map(*.join.trim-trailing)).join("\n").subst(/ \n+ $ /, '')
    }
}

# Keys sent as they are, without Enter.
class Raw { has Str $.keys }
sub raw(Str:D $keys) { Raw.new(:$keys) }

# Typed into a real session on a terminal of $rows by $cols: each item is
# typed, then Enter, or for raw() sent as it is; then ^D. %env adds to the
# environment, which has no IRAK_TEM unless it says so.
sub session(Int $rows, Int $cols, *@typed, :$pause = 2.5, :%env) {
    my sub sh-quote(Str:D $s) { "'" ~ $s.subst("'", q['\''], :g) ~ "'" }
    my $keys = 'sleep 4; ' ~ @typed.map(-> $t {
        $t ~~ Raw
          ?? "printf '%s' {sh-quote $t.keys}; sleep $pause; "
          !! "printf '%s\\r' {sh-quote $t}; sleep $pause; "
    }).join ~ "printf '\\004'; sleep 1.5";
    my $rak = $root.add('rak');
    my %e = %*ENV;
    %e<IRAK_TEM>:delete;
    %e<RAK_PAGER XDG_CONFIG_HOME> = '', ~$config;
    %e{.key} = .value for %env;
    my $p = run 'sh', '-c',
      "($keys) | timeout 90 script -qec 'stty rows $rows cols $cols; $rak' /dev/null",
      :out, :bin, :err, :env(%e);
    my $out = $p.out.slurp(:close).decode; # no newline translation
    $p.err.slurp(:close);
    my $screen = Screen.new(:$rows, :$cols);
    $screen.feed($out);
    $screen
}

subtest 'submissions are committed once each, in order' => {
    my $s = session 15, 40, 'say "hi"', '1 + 2', 'for 1..2 {', 'say $_ }',
      'die "oops"', 'say (1..30).join("\n")';
    nok $s.alt-seen, 'no alternate screen';
    nok $s.cleared, 'never a CSI 2 J or 3 J';
    my @lines = $s.text.lines;
    my @expected = '[0] > say "hi"', 'hi', '[0] > 1 + 2', '3', '[1] > for 1..2 {',
      '      say $_ }', '1', '2', '[1] > die "oops"';
    my $at = @lines.first('[0] > say "hi"', :k);
    ok $at.defined, 'the first submission';
    is @lines[$at ..^ $at + @expected].join("\n"), @expected.join("\n"),
      'then the others, each once';
    is @lines.grep(* eq '[0] > say "hi"').elems, 1, 'the first is in it once';
    like @lines[$at + @expected], / 'oops' /, 'the error under its submission';
    is @lines.tail(7).join("\n"),
      "[1] > say (1..30).join(\"\\n\")\n1\n2\n3\n4\n5\n… 25 more lines (Alt-k)",
      'a long output folded, and the live region gone after ^D';
    nok @lines.first(/ 'exit ' \d+ $ /), 'no status line left';
}

subtest 'the OSC 133 marks' => {
    my $s = session 15, 40, 'say 1', 'die "x"';
    my @d = $s.marks.grep(*.starts-with('D'));
    is @d.join(' '), 'D;0 D;1', 'one D for each submission, with its status';
    is $s.marks.grep(* ne 'A' | 'B').join(' '), 'C D;0 C D;1', 'C before each output';
    ok $s.marks.grep('A').elems >= 2, 'A before the prompts';
}

subtest 'a commit taller than the screen' => {
    my $s = session 6, 40, 'say (1..30).join("\n")', 'say "after"';
    my @lines = $s.text.lines;
    my $at = @lines.first(/ ^ '[0] > say (1..30)' /, :k);
    ok $at.defined, 'the submission';
    is @lines[$at ^.. $at + 6].join("\n"), "1\n2\n3\n4\n5\n… 25 more lines (Alt-k)",
      'all its rows reach the scrollback';
    is @lines.tail(2).join("\n"), "[0] > say \"after\"\nafter", 'the next one under it';
}

subtest '`tem` leaves inline TEM' => {
    my $s = session 15, 40, 'say 1', 'tem', 'say 2';
    my @lines = $s.text.lines;
    my $at = @lines.first('[0] > say 1', :k);
    ok $at.defined, 'the first submission';
    is @lines[$at .. $at + 3].join("\n"), "[0] > say 1\n1\n[0] > tem\nirak: TEM off",
      'then the one that turned TEM off, committed';
    nok @lines.first(/ 'exit ' \d+ $ /), 'no status line left';
}

subtest 'the output tail of a running submission' => {
    my $s = session 15, 40, :pause(5),
      q[for 1..20 { say "line $_"; sleep 0.15 }], q[say 'done'];
    my $tail = $s.frames.first({
        .contains('line 5') && .lines.tail.contains('rak/')
          && !.lines.grep(* eq 'line 1')
    });
    ok $tail.defined, 'the tail follows the last lines, over the status line';
    my @lines = $s.text.lines;
    my $at = @lines.first(/ ^ '[0] > for 1..20' /, :k);
    ok $at.defined, 'the submission is committed';
    my $out = @lines.first('line 1', :k, :end);
    is @lines[$out ..^ $out + 6].join("\n"),
      "line 1\nline 2\nline 3\nline 4\nline 5\n… 15 more lines (Alt-k)",
      'once, folded';
    is @lines.grep(/ ^ '[0] > for 1..20' /).elems, 1, 'and only once';
    is @lines.tail(2).join("\n"), "[0] > say 'done'\ndone", 'the next one under it';
}

subtest 'a full-screen program' => {
    my $s = session 15, 40, :pause(4), q[say 'before'],
      q「/bin/sh -c 'printf "\033[?1049h%s" DRA""WN; sleep 0.5; printf "\033[?1049l"; echo after'」,
      q[say 'next'];
    ok $s.alt-seen, 'it took the alternate screen';
    my @lines = $s.text.lines;
    nok @lines.first(*.contains('DRAWN')), 'what it drew there is gone';
    is @lines.grep(* eq "[0] > say 'before'").elems, 1, 'the rows above it, once';
    is @lines.grep(/ ^ '[0] > /bin/sh' /).elems, 1, 'its source rows, once';
    my $at = @lines.first(/ ^ '[0] > /bin/sh' /, :k);
    like @lines[$at ^.. *].join("\n"), / ^ [ .* \n ]? 'after' \n '(full screen)' \n /,
      'then what it printed on the normal screen, and the note';
    is @lines.tail(2).join("\n"), "[0] > say 'next'\nnext", 'TEM goes on under it';
}

subtest 'the transcript browser' => {
    my $s = session 15, 40, 'say "hi"', raw("\ek"), raw("\e"), 'say 2',
      raw("\ek"), raw('k'), raw('i'), '';
    ok $s.alt-seen, 'Alt-k opens it on the alternate screen';
    ok $s.alt-text.contains('say "hi"'), 'which shows the transcript';
    nok $s.cleared, 'the normal screen is never cleared';
    my @lines = $s.text.lines;
    my $at = @lines.first(/ '> say "hi"' $ /, :k);
    is @lines[$at ..^ $at + 6].map(*.subst(/ ^ '[' \d+ '] ' /, '')).join("\n"),
      qq:to/END/.chomp, 'Escape comes back to the input, i with a source in it';
        > say "hi"
        hi
        > say 2
        2
        > say "hi"
        hi
        END
    is @lines.grep(/ '> say 2' $ /).elems, 1, 'nothing drawn twice';
}

subtest 'the transcript file, and `my` on Enter' => {
    my $json = $*TMPDIR.add("irak-inline-tem-{$*PID}.json");
    LEAVE try $json.unlink;
    my $s = session 15, 40, 'for 1..2 {', 'say $_ }', '$x = 6 * 7', 'say $x',
      :env(RAKUDO_IRAK_TRANSCRIPT => ~$json);
    my @entries = Rakudo::Internals::JSON.from-json($json.slurp);
    is @entries.elems, 3, 'three submissions';
    is @entries[0]<source>, "for 1..2 \{\nsay \$_ }", 'the continued one whole';
    is @entries[1]<source>, 'my $x = 6 * 7', 'Enter declared the variable';
    is @entries[2]<output>, "42\n", 'so the next one sees it';
    my @lines = $s.text.lines;
    is @lines.grep(/ '> my $x = 6 * 7' $ /).elems, 1,
      'the scrollback shows the source that ran';
}

subtest 'IRAK_TEM=0, and `tem`' => {
    # outside TEM, a first Enter shows the feedback and a second one submits
    my $s = session 15, 40, :env(IRAK_TEM => '0'), raw("say 'before'\r\r"),
      raw("tem\r\r"), "say 'inside'", 'tem', raw("say 'after'\r\r");
    my @lines = $s.text.lines;
    my @at = <before inside after>.map(-> $w { @lines.first($w, :k) });
    ok @at.all.defined, 'each output is there';
    ok ([<] @at), 'in order';
    is @lines.grep('before' | 'inside' | 'after').elems, 3, 'each once';
    my $on  = @lines.first('irak: TEM on', :k);
    my $off = @lines.first('irak: TEM off', :k);
    ok $on.defined && $off.defined && @at[0] < $on < @at[1] < $off < @at[2],
      'TEM on around the one inside';
    nok @lines.first(/ 'exit ' \d+ $ /), 'no status line left';
}

subtest 'the irak config file' => {
    LEAVE irak-toml(Str);
    my sub lines(Str:D $toml, *@typed, :%env) {
        irak-toml($toml);
        session(15, 40, |@typed, :%env).text.lines
    }
    my @lines = lines("fold = 3\n", 'say $_ for 1..6');
    my $at = @lines.first('[0] > say $_ for 1..6', :k);
    is @lines[$at ^.. $at + 4].join("\n"), "1\n2\n3\n… 3 more lines (Alt-k)", 'fold = 3';
    @lines = lines("fold = 3\ncommit = 'full'\n", 'say $_ for 1..6');
    $at = @lines.first('[0] > say $_ for 1..6', :k);
    is @lines[$at ^.. $at + 6].join("\n"), "1\n2\n3\n4\n5\n6", "commit = 'full'";

    # in TEM, one Enter runs the input; outside, it shows the feedback
    @lines = lines("tem = false\n", 'say 6 * 7');
    nok @lines.first('42'), 'tem = false';
    @lines = lines("tem = false\n", 'say 6 * 7', :env(IRAK_TEM => '1'));
    ok @lines.first('42'), 'but IRAK_TEM wins';

    @lines = lines("fold = -1\ncommit = 'all'\ntem = 1\nleave = 'none'\nbogus = true\n",
      'say $_ for 1..6');
    # the notes, wrapped at 40 columns, joined again
    my $text = @lines.join;
    ok $text.contains('fold must be'), 'a wrong fold is noted';
    ok $text.contains('commit must be folded or full'), 'a wrong commit';
    ok $text.contains('tem must be true or false'), 'a wrong tem';
    ok $text.contains('unknown setting leave; what TEM commits is `commit`'),
      'leave is gone: the note names commit';
    is $text.comb('unknown setting bogus').elems, 1, 'each noted once';
    ok @lines.first('[0] > say $_ for 1..6'), 'and the session goes on';
}
