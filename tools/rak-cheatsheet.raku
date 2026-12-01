# Render rak-docs/CHEATSHEET.md for the terminal, with its rak code
# highlighted as irak highlights it (rak-plans/features/highlight.md).
#
#   ./rak tools/rak-cheatsheet.raku rak-docs/CHEATSHEET.md > rak-docs/CHEATSHEET.ans
#   less -R rak-docs/CHEATSHEET.ans
#
# It must run through the ./rak wrapper: the analysis uses the compiler that
# nqp::getcomp('Raku') returns, which is rak's only under the wrapper.

use nqp;

%*ENV<RAKUDO_LINE_EDITOR> = 'none';   # keep the irak history alone
my $repl  = REPL.new(nqp::getcomp('Raku'), {}, True);
my %sgr   = $repl.irak-sgr;
my $reset = "\e[0m";
my $bold  = "\e[1m";

# The highlighting is irak's, shared with the help cards: REPL.irak-doc-spans,
# .irak-doc-paint and .irak-doc-inline.
sub spans-of(Str:D $text)           { $repl.irak-doc-spans($text) }
sub paint(Str:D $text, @spans)      { $repl.irak-doc-paint($text, @spans, :%sgr) }
sub inline-code(Str:D $code --> Str:D) {
    $repl.irak-doc-inline($code, :%sgr, :resume($*BOLD-ON))
}

# The width of a string on screen, without its SGR codes.
sub visible(Str:D $s --> Int:D) { $s.subst(/ \e '[' <[0..9;]>* 'm' /, '', :g).chars }

# Inline Markdown: code is highlighted or bold, bold stays bold, links
# become their text.
sub inline(Str:D $line --> Str) {
    $line.subst(:g, /
        | '`' $<code>=[ <-[`]>+ ] '`'
        | '**'
        | '[' $<link>=[ <-[\]]>+ ] '](' <-[)]>* ')'
    /, {
        $<code> ?? inline-code(~$<code>)
     !! $<link> ?? inline(~$<link>)
     !! bold-toggle()
    })
}

# `**` switches bold on and off, also across lines (a bold phrase may be
# wrapped). After a code span, which ends with a reset, bold is restored.
my $*BOLD-ON = '';
sub bold-toggle(--> Str:D) {
    $*BOLD-ON = $*BOLD-ON ?? '' !! $bold;
    $*BOLD-ON || $reset
}

# A table row: in an aligned table (:pad), each cell keeps the width of its
# source, padded at its end, so the columns stay aligned. A `|` in inline
# code does not end a cell.
sub table-row(Str:D $line, Bool :$pad --> Str) {
    my @cells = '';
    my $code = False;
    for $line.comb -> $c {
        $code = !$code if $c eq '`';
        if $c eq '|' && !$code { @cells.push: '' } else { @cells[*-1] ~= $c }
    }
    @cells.map({
        my $out = inline($_);
        $pad ?? $out ~ ' ' x (.chars - visible($out) max 0) !! $out
    }).join('|')
}

# A session block: what follows a prompt is code, the rest is irak's answer.
my token prompt { ^ [ '[' \d+ '] ' ]? '> ' }

sub MAIN(Str:D $file = 'rak-docs/CHEATSHEET.md') {
    my @block;
    my $fence;        # the language of the open fence, or Nil outside one
    my $aligned;      # whether the table being read is aligned
    for $file.IO.lines -> $line {
        if $line ~~ /^ '```' (\S*) / {
            if $fence.defined {
                my $text = @block.join("\n");
                if $fence eq 'rak' {
                    .say for paint($text, spans-of($text)).map('    ' ~ *);
                }
                else {
                    for @block -> $l {
                        if $l ~~ &prompt {
                            my $code = $l.substr($/.to);
                            say '    ', ~$/, paint($code, spans-of($code)).join;
                        }
                        else { say '    ', $l }
                    }
                }
                @block = ();
                $fence = Nil;
            }
            else { $fence = ~$0 }
        }
        elsif $fence.defined { @block.push: $line }
        elsif $line ~~ /^ ('#'+) \s+ (.*) / {
            say $0.chars <= 2 ?? "\e[1;4m" ~ $1 ~ $reset !! $bold ~ $1 ~ $reset;
        }
        elsif $line.starts-with('|') {
            $aligned = so $line ~~ / '----' / if $line ~~ /^ '|' [ <[\s:-]>+ '|' ]+ \s* $/;
            say table-row($line, :pad(?$aligned));
        }
        else {
            $aligned = False;
            $*BOLD-ON = '' unless $line ~~ /\S/;   # a paragraph ends
            say inline($line);
        }
    }
}

# vim: expandtab shiftwidth=4
