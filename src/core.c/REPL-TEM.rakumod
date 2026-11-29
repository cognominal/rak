# REPL-TEM.rakumod — irak's terminal editor mode (rak-plans/features/tem.md)
#
# TEM draws the irak transcript and the input below it as a full screen.
# This class is the model: it lays the transcript out as screen rows, edits
# the input and moves through the transcript, one key at a time. It never
# touches the terminal: REPL.rakumod reads the keys, gives them to it by
# name and draws its frames, and tests do the same on no terminal at all.
#
# Keys come as Terminal::LineEditor names them: a printable character as
# itself, else `Ctrl-M`, `Backspace`, `CursorUp`, `Alt-CursorUp`, `Alt-\r`
# (Alt-Enter), `PageUp`, … The mouse comes as `click` (a screen row) and
# `wheel`; `mouse` says whether the terminal should report it, which Alt-m
# toggles.
#
# Below the input, the feedback lines (rak-plans/features/irak-feedback.md):
# the stages line, a field under each pipeline stage of the cursor's line,
# and the expr line, about the token under the cursor. In color, a field is
# a dim rule in its syntax's color (blue shell, green plain), its label set
# in it. &.feedback computes
# them; Alt-f hides them, and they need 12 rows.
#
# The bottom row is the status line, never hidden: the working directory and
# its git branch, &.status gives them; then the next submission's number,
# the modes that are not the default, and the last exit status, or how long
# the running submission has run.
#
# Widths are terminal columns: an East Asian wide or fullwidth character, or
# an emoji, takes two; a lone combining mark or format character, none.
# RakTable still counts characters.

# The columns a grapheme takes on a terminal.
my %REPL-TEM-WIDTH;
my sub tem-width(Str:D $g --> Int:D) {
    %REPL-TEM-WIDTH{$g} //= do {
        my $o = $g.ord;
        uniprop($o, 'General_Category') eq 'Mn' | 'Me' | 'Cf' ?? 0
          !! uniprop($o, 'East_Asian_Width') eq 'W' | 'F'
             || $g.ords.first(0xFE0F) ?? 2
          !! 1
    }
}

class REPL::TEM {
    has $.transcript is required;
    # The text of a value, laid out for a width: value, format, width.
    has &.value-text = -> Mu $value, $format, $width { $value.gist };
    # Tab: line, cursor -> the completed lines, each a (line, cursor)
    # List. One replaces the line; Tab cycles through several.
    has &.complete;
    # Ctrl-R: the input -> the history entry chosen, or Nil.
    has &.search;
    # The feedback lines: input, cursor offset -> a Map of stages (Maps of
    # from, to, syntax, in, out) and expr (a Str).
    has &.feedback;
    has Bool $.show-feedback = True;
    # The status line: -> a Map of cwd and branch (Nil outside git).
    has &.status;
    # without color, the stages line marks shell syntax ‾ and plain _
    has Bool $.color = !%*ENV<NO_COLOR>;
    has      $!feedback-key;
    has      $!feedback-cache;
    # Past submissions, oldest first; the REPL adds to it.
    has $.history = [];
    has Int $.rows is rw = 24;
    has Int $.cols is rw = 80;
    # An output of more than $.fold lines folds, showing its first
    # $.fold-show lines.
    has Int $.fold      = 12;
    has Int $.fold-show = 5;

    # the input
    has Str  $!prompt  = '';
    has Bool $.editing = False;  # an input is being edited
    has Bool $!pending = False;  # it continues an incomplete submission
    has      @!buf     = '';     # its lines
    has Int  $!row     = 0;      # the cursor, in @!buf
    has Int  $!col     = 0;
    has Int  $!hist;             # where Up and Down are in the history
    has Str  $!draft;            # the input before browsing the history
    has      @!cands;            # the completions Tab cycles through
    has Int  $!cand;
    has Bool $!cancelled = False;
    has Str  $!page;             # an output to show in the pager
    has Str  $!copy;             # an output to copy (OSC 52)
    has Bool $.mouse = True;     # the terminal reports the mouse
    has      @!row-index;        # the submission on each screen row, or Nil

    # the transcript
    has      $.selected;         # the selected submission's index, or Nil
    has Str  $.focus = 'input';  # input or transcript
    has Int  $!scroll = 0;       # rows scrolled up from the bottom
    has Bool $!reveal = False;   # bring the selection into view
    has      %!expanded;         # folding outputs that were expanded
    has      %!value-cache;      # value texts, by index and width

    # A new input at $prompt. $pending is the incomplete submission it
    # continues, which the input starts with.
    method begin(Str() :$prompt = '', Str :$pending --> Nil) {
        $!prompt   = $prompt;
        $!editing  = True;
        $!focus    = 'input';
        $!selected = Nil;
        $!scroll   = 0;
        $!hist     = Nil;
        @!cands    = ();
        with $pending {
            @!buf     = |.chomp.split("\n"), '';
            $!pending = True;
        }
        else {
            @!buf     = '';
            $!pending = False;
        }
        $!row = @!buf.end;
        $!col = @!buf[$!row].chars;
    }

    method buffer(--> Str:D) { @!buf.join("\n") }
    method cursor() { ($!row, $!col) }

    # Whether Ctrl-C dropped an incomplete submission, once.
    method take-cancelled(--> Bool:D) {
        my $c = $!cancelled;
        $!cancelled = False;
        $c
    }

    # The text that a key asked to page, once.
    method take-page() {
        my $p = $!page;
        $!page = Str;
        $p
    }

    # The text that a key asked to copy, once.
    method take-copy() {
        my $c = $!copy;
        $!copy = Str;
        $c
    }

    # A click on a screen row: it selects the submission there, and on the
    # selected one, folds or expands it. On the input, the focus goes back
    # there.
    method click(Int:D $row --> Nil) {
        my $i = @!row-index[$row];
        if !$i.defined           { self!to-input if $!focus eq 'transcript' }
        elsif $!selected.defined && $i == $!selected { self!toggle }
        else {
            $!selected = $i;
            $!focus    = 'transcript';
        }
    }

    # The wheel: $d notches, up when negative.
    method wheel(Int:D $d --> Nil) { self!scroll-by(-3 * $d) }

    method add-history(Str:D $entry --> Nil) {
        $!history.push: $entry
          if $entry ~~ /\S/ && !($!history && $!history[*-1] eq $entry);
    }

    # One key. Nil to go on, the input as a Str:D when it is submitted, or
    # False at the end of input (Ctrl-D on an empty input).
    method key(Str:D $k) {
        @!cands = () unless $k eq 'Ctrl-I' && $!focus eq 'input';
        given $k {
            when 'Alt-CursorUp'   { self!select(-1); return Nil }
            when 'Alt-CursorDown' { self!select(+1); return Nil }
            when 'PageUp'         { self!scroll-by(+($!rows - 1)); return Nil }
            when 'PageDown'       { self!scroll-by(-($!rows - 1)); return Nil }
            when 'Alt-y'          { self!copy-selected; return Nil }
            when 'Alt-m'          { $!mouse = !$!mouse; return Nil }
            when 'Alt-f'          { $!show-feedback = !$!show-feedback; return Nil }
        }
        $!focus eq 'transcript' ?? self!transcript-key($k) !! self!input-key($k)
    }

    method !transcript-key(Str:D $k) {
        given $k {
            when 'k'                      { self!select(-1) }
            when 'j'                      { self!select(+1) }
            when 'o' | 'Ctrl-I' | 'Ctrl-M' | 'Ctrl-J' { self!toggle }
            when 'i' | "Alt-\r" | "Alt-\n" { self!pull }
            when 'p' | 'Alt-p'            { self!page-selected }
            when 'y'                      { self!copy-selected }
            when 'Ctrl-B'                 { self!scroll-by(+($!rows - 1)) }
            when 'Ctrl-F'                 { self!scroll-by(-($!rows - 1)) }
            when 'Ctrl-U'                 { self!scroll-by(+($!rows div 2)) }
            when 'Ctrl-D'                 { self!scroll-by(-($!rows div 2)) }
            when 'Ctrl-[' | 'Escape'      { self!to-input }
            when 'Ctrl-C'                 { self!to-input }
            default {
                # typing goes back to the input
                if self!printable($k) {
                    self!to-input;
                    return self!input-key($k);
                }
            }
        }
        Nil
    }

    method !input-key(Str:D $k) {
        given $k {
            # Enter typed ahead, before raw mode, arrives as Ctrl-J
            when 'Ctrl-M' | 'Ctrl-J' {
                $!editing = False;
                return self.buffer;
            }
            when "Alt-\r" | "Alt-\n" { self!newline }
            when 'Ctrl-C' {
                $!cancelled = True if $!pending;
                @!buf = '';
                ($!row, $!col) = 0, 0;
                if $!pending {
                    $!pending = False;
                    $!editing = False;
                    return '';
                }
            }
            when 'Ctrl-D' {
                return False if !$!pending && self.buffer eq '';
                self!delete-forward;
            }
            when 'Backspace' | 'Ctrl-H' { self!delete-back }
            when 'Delete'               { self!delete-forward }
            when 'CursorLeft'  | 'Ctrl-B' { self!left }
            when 'CursorRight' | 'Ctrl-F' { self!right }
            when 'CursorUp'   { $!row ?? self!line(-1) !! self!history(-1) }
            when 'CursorDown' { $!row < @!buf.end ?? self!line(+1) !! self!history(+1) }
            when 'Ctrl-P' { self!history(-1) }
            when 'Ctrl-N' { self!history(+1) }
            when 'Home' | 'CursorHome' | 'Ctrl-A' { $!col = 0 }
            when 'End'  | 'CursorEnd'  | 'Ctrl-E' { $!col = @!buf[$!row].chars }
            when 'Ctrl-K' { @!buf[$!row] = @!buf[$!row].substr(0, $!col) }
            when 'Ctrl-U' {
                @!buf[$!row] = @!buf[$!row].substr($!col);
                $!col = 0;
            }
            when 'Ctrl-W' {
                my $before = @!buf[$!row].substr(0, $!col);
                my $kept   = $before.subst(/ \S+ \s* $ /, '');
                @!buf[$!row] = $kept ~ @!buf[$!row].substr($!col);
                $!col = $kept.chars;
            }
            when 'Ctrl-I' { self!complete }
            when 'Ctrl-R' {
                if &!search {
                    with &!search(self.buffer) { self!set-buffer($_) }
                }
            }
            default {
                self!insert($k) if self!printable($k);
            }
        }
        Nil
    }

    method !printable(Str:D $k --> Bool:D) {
        $k.chars == 1 && $k.ord >= 32 && $k.ord != 127
    }

    method !insert(Str:D $s --> Nil) {
        my $line = @!buf[$!row];
        # a combining mark joins the character before it
        my $before = $line.substr(0, $!col) ~ $s;
        @!buf[$!row] = $before ~ $line.substr($!col);
        $!col = $before.chars;
    }

    method !newline(--> Nil) {
        my $line = @!buf[$!row];
        @!buf[$!row] = $line.substr(0, $!col);
        @!buf.splice($!row + 1, 0, $line.substr($!col));
        ++$!row;
        $!col = 0;
    }

    method !delete-back(--> Nil) {
        if $!col {
            my $line = @!buf[$!row];
            @!buf[$!row] = $line.substr(0, $!col - 1) ~ $line.substr($!col);
            --$!col;
        }
        elsif $!row {
            $!col = @!buf[$!row - 1].chars;
            @!buf[$!row - 1] ~= @!buf[$!row];
            @!buf.splice($!row, 1);
            --$!row;
        }
    }

    method !delete-forward(--> Nil) {
        my $line = @!buf[$!row];
        if $!col < $line.chars {
            @!buf[$!row] = $line.substr(0, $!col) ~ $line.substr($!col + 1);
        }
        elsif $!row < @!buf.end {
            @!buf[$!row] ~= @!buf[$!row + 1];
            @!buf.splice($!row + 1, 1);
        }
    }

    method !left(--> Nil) {
        if $!col { --$!col }
        elsif $!row { --$!row; $!col = @!buf[$!row].chars }
    }

    method !right(--> Nil) {
        if $!col < @!buf[$!row].chars { ++$!col }
        elsif $!row < @!buf.end { ++$!row; $!col = 0 }
    }

    method !line(Int:D $d --> Nil) {
        $!row += $d;
        $!col min= @!buf[$!row].chars;
    }

    method !set-buffer(Str:D $text --> Nil) {
        @!buf = $text.split("\n");
        $!row = @!buf.end;
        $!col = @!buf[$!row].chars;
    }

    # Up and Down past the input's first and last lines.
    method !history(Int:D $d --> Nil) {
        my $n = $!history.elems;
        return unless $n;
        if $d < 0 {
            without $!hist { $!draft = self.buffer; $!hist = $n }
            return unless $!hist;
            --$!hist;
            self!set-buffer($!history[$!hist]);
        }
        else {
            return without $!hist;
            if ++$!hist >= $n {
                $!hist = Nil;
                self!set-buffer($!draft // '');
            }
            else {
                self!set-buffer($!history[$!hist]);
            }
        }
    }

    # Tab: each Tab puts the next completion of the line in its place.
    method !complete(--> Nil) {
        unless @!cands {
            return unless &!complete;
            @!cands = (&!complete(@!buf[$!row], $!col) // ()).grep(*.defined);
            $!cand  = -1;
            return unless @!cands;
        }
        $!cand = ($!cand + 1) % @!cands;
        (@!buf[$!row], $!col) = @!cands[$!cand][0], @!cands[$!cand][1];
        @!cands = () if @!cands == 1;
    }

    # The submissions on screen: the open one is in the input while it is
    # being continued.
    method !shown() {
        my $open = $!transcript.current;
        $!transcript.entries.grep({ !($!editing && $open && $_ === $open) }).List
    }

    method !select(Int:D $d --> Nil) {
        my @ix = self!shown.map(*.index);
        return unless @ix;
        my $at = $!selected.defined ?? @ix.first($!selected, :k) !! Nil;
        if !$at.defined {
            return if $d > 0;
            $at = @ix.end;
        }
        else {
            $at += $d;
            if $at > @ix.end { self!to-input; return }
            $at max= 0;
        }
        $!selected = @ix[$at];
        $!focus    = 'transcript';
        $!reveal   = True;
    }

    method !to-input(--> Nil) {
        $!selected = Nil;
        $!focus    = 'input';
        $!scroll   = 0;
    }

    method !entry($index) { $!transcript.entries.first(*.index == $index) }

    method !toggle(--> Nil) {
        with $!selected -> $i {
            my $e = self!entry($i);
            %!expanded{$i} = !%!expanded{$i} if $e && self!foldable($e);
            $!reveal = True;
        }
    }

    # Alt-Enter: the selected submission's source becomes the input.
    method !pull(--> Nil) {
        with $!selected -> $i {
            with self!entry($i) {
                self!set-buffer(.source);
                $!hist = Nil;
            }
        }
        self!to-input;
    }

    method !page-selected(--> Nil) {
        with $!selected -> $i {
            with self!entry($i) { $!page = self!body($_).join("\n") ~ "\n" }
        }
    }

    # The selected output, or with none selected the last one, without its
    # SGR codes.
    method !copy-selected(--> Nil) {
        my $e = $!selected.defined ?? self!entry($!selected) !! self!shown.tail;
        with $e {
            $!copy = self!body($_).join("\n").subst(/ \e '[' <[0..9;:]>* 'm' /, '', :g) ~ "\n";
        }
    }

    method !scroll-by(Int:D $n --> Nil) {
        $!scroll = max(0, $!scroll + $n);   # the frame caps it
        $!reveal = False;
    }

    # What a submission shows below its source: its output, the value it
    # showed, its error, and a failed command's exit status.
    method !body($e) {
        my @lines = $e.output.lines;
        @lines.push: "\e[2m… output dropped: too much output in the session\e[0m"
          if $e.cleared;
        if $e.has-value {
            my $key = $e.index ~ ' ' ~ $!cols;
            my $text = %!value-cache{$key} //= (try &!value-text($e.value, $e.format, $!cols))
              // $e.value.gist;
            @lines.append: $text.lines;
        }
        @lines.append: .lines with $e.error;
        @lines.push: "\e[2mexit {$e.status}\e[0m"
          if $e.status && !$e.error.defined;
        @lines
    }

    method !foldable($e --> Bool:D) {
        $e.finished && self!body($e).elems > $!fold
    }

    # The lines of a submission, before they are wrapped to the width.
    method !lines($e, Bool :$plain --> List) {
        my $p    = $e.prompt;
        my $mark = $p.trim-trailing;
        my $sel  = !$plain && $!selected.defined && $e.index == $!selected;
        my $sgr  = ($e.failed ?? "\e[31m" !! '') ~ ($sel ?? "\e[7m" !! '');
        my @src  = $e.source.split("\n");
        my @lines = ($sgr ?? "$sgr$mark\e[0m" ~ $p.substr($mark.chars) !! $p) ~ @src[0];
        @lines.push: (' ' x $p.chars) ~ $_ for @src[1..*];
        my @body = self!body($e);
        if !$plain && self!foldable($e) && !%!expanded{$e.index} {
            my $more = @body - $!fold-show;
            @lines.append: @body[^$!fold-show];
            @lines.push: "\e[2m… $more more line{'s' if $more != 1}\e[0m";
        }
        else {
            @lines.append: @body;
        }
        @lines.List
    }

    # The columns a row takes: its SGR codes take none.
    method !width(Str:D $row --> Int:D) {
        $row.subst(/ \e '[' <[0..9;:]>* 'm' /, '', :g).comb.map(&tem-width).sum
    }

    # A line cut into rows of the width. SGR codes take no room and carry
    # over to the next row; other escapes are dropped, a tab goes to the
    # next multiple of 8, and a carriage return leaves what follows it.
    method !wrap(Str:D $line --> List) {
        my $w    = $!cols max 1;
        my $text = $line.contains("\r")
          ?? ($line.split("\r").grep(*.chars).tail // '')
          !! $line;
        my @rows;
        my $row = '';
        my $n   = 0;
        my $sgr = '';
        for $text.comb(/ \e [ '[' <[\x30..\x3F]>* <[\x20..\x2F]>* <[\x40..\x7E]>
                            | ']' <-[\x07\e]>* [ \x07 | \e '\\' ]?
                            | . ]?
                        | . /) -> $t {
            if $t.starts-with("\e") {
                if $t ~~ / ^ \e '[' <[0..9;:]>* 'm' $ / {
                    $row ~= $t;
                    $sgr = $t eq "\e[0m" | "\e[m" ?? '' !! $sgr ~ $t;
                }
                next;
            }
            my $c = $t eq "\t" ?? ' ' x (8 - $n % 8)
                 !! $t.ord < 32 || $t.ord == 127 ?? ''
                 !! $t;
            for $c.comb -> $ch {
                my $cw = tem-width($ch);
                # a wide character that does not fit starts the next row
                if $n + $cw > $w && $n {
                    @rows.push: $row ~ ($sgr ?? "\e[0m" !! '');
                    $row = $sgr;
                    $n   = 0;
                }
                $row ~= $ch;
                $n += $cw;
            }
        }
        @rows.push: $row ~ ($sgr ?? "\e[0m" !! '');
        @rows.List
    }

    # The stages line and the expr line, for the cursor's line, whose text
    # starts at column $indent.
    method !feedback-rows(Int:D $indent --> List:D) {
        my $buffer = self.buffer;
        my $start  = @!buf[^$!row].map(*.chars + 1).sum;
        my $key    = "$buffer\0{$start + $!col}";
        unless $!feedback-key.defined && $!feedback-key eq $key {
            $!feedback-cache = (try &!feedback($buffer, $start + $!col))
              // Map.new: (:stages(()), :expr(''));
            $!feedback-key = $key;
        }
        my %f    = $!feedback-cache;
        my $line = @!buf[$!row];
        my $end  = $start + $line.chars;
        my $cols = $!cols max 1;
        # each field: [from column, to column, stage]
        my @fields = %f<stages>.grep({ .<to> > $start && .<from> < $end }).map({
            my $a = (.<from> max $start) - $start;
            my $b = (.<to> min $end) - $start;
            [ $indent + self!width($line.substr(0, $a)),
              $indent + self!width($line.substr(0, $b)), $_ ]
        });
        # a field also takes the half of each pipe gap next to it
        for 1 ..^ @fields -> $i {
            my $half = (@fields[$i][0] - @fields[$i - 1][1] - 1) div 2;
            if $half > 0 {
                @fields[$i - 1][1] += $half;
                @fields[$i][0]     -= $half;
            }
        }
        my $row = '';
        my $at  = 0;
        for @fields -> [$from is copy, $to is copy, %st] {
            $to = $to min $cols;
            next if $from >= $to;
            my $w = $to - $from;
            my ($in, $out) = %st<in>, %st<out>;
            my $label = (
              ($in ?? "$in → $out" !! "→ $out"),
              ($in ?? "$in $out" !! $out),
              ($in ?? "{$in.substr(0, 1)} {$out.substr(0, 1)}" !! $out.substr(0, 1)),
              '',
            ).first(*.chars <= $w);
            # in color, a thin rule in the syntax's color, the label set in it
            my $fill  = $!color ?? '─' !! (%st<syntax> eq 'shell' ?? '‾' !! '_');
            $label = " $label " if $!color && $label && $label.chars + 4 <= $w;
            my $left  = ($w - $label.chars) div 2;
            my $field = $fill x $left ~ $label ~ $fill x ($w - $left - $label.chars);
            $row ~= ' ' x ($from - $at);
            $row ~= $!color
              ?? (%st<syntax> eq 'shell' ?? "\e[2;34m" !! "\e[2;32m") ~ $field ~ "\e[0m"
              !! $field;
            $at = $to;
        }
        my $expr = %f<expr> // '';
        $expr = $expr.substr(0, $cols - 1) ~ '…' if $expr.chars > $cols;
        ($row, $!color && $expr ?? "\e[2m$expr\e[0m" !! $expr)
    }

    # The status line: the directory and branch on the left, the session on
    # the right. When it does not fit, the branch goes first, then the
    # modes, then the number; then the directory is cut from the left.
    method !status-row(--> Str:D) {
        my %s    = (try &!status()) // Map.new;
        my $home = ~$*HOME;
        my $cwd  = ~(%s<cwd> // '');
        $cwd = '~' ~ $cwd.substr($home.chars)
          if $home && ($cwd eq $home || $cwd.starts-with($home ~ '/'));
        my $branch = %s<branch> // '';
        my $current = $!transcript.current;
        my $prompt  = !$!editing && $current ?? $current.prompt !! $!prompt;
        my $number  = $prompt ~~ /^ \s* ('[' \d+ ']') / ?? ~$0 !! '';
        my @modes;
        @modes.push: 'mouse off'    unless $!mouse;
        @modes.push: 'feedback off' unless $!show-feedback;
        my ($state, $bad);
        if !$!editing && $current {
            $state = "running {(now - $current.started).Int}s";
        }
        elsif $!transcript.entries.reverse.first(*.finished) -> $last {
            $state = "exit {$last.status}";
            $bad   = so $last.status;
        }
        my $cols = $!cols max 1;
        my sub right() { ($number, |@modes, $state).grep(*.so).join(' · ') }
        my sub left()  { $branch ?? "$cwd  $branch" !! $cwd }
        for { $branch = '' }, { @modes = () }, { $number = '' } -> &drop {
            last if left().chars + right().chars + 2 <= $cols;
            drop;
        }
        my $room = $cols - right().chars - 2;
        $cwd = $room > 1 ?? '…' ~ $cwd.substr(* - ($room - 1)) !! ''
          if $cwd.chars > $room;
        my $l = left();
        my $r = right();
        my $n   = ($cols - $l.chars - $r.chars) max 1;
        return ($l ~ ' ' x $n ~ $r).substr(0, $cols) unless $!color;
        # dim, with a rule across the gap; color only where it tells
        # something: the branch, a failure, a submission still running
        my $gap = $n >= 3 ?? ' ' ~ '─' x ($n - 2) ~ ' ' !! ' ' x $n;
        my $lc  = $branch ?? "$cwd  \e[35m$branch\e[39m" !! $cwd;
        my $rc  = !$state ?? $r
          !! $r.subst($state, $bad ?? "\e[22;31m$state\e[0m"
                            !! $state.starts-with('running') ?? "\e[33m$state\e[39m"
                            !! $state);
        "\e[2m$lc$gap$rc\e[0m"
    }

    # The screen: `rows`, $.rows of them, and `cursor`, the cursor's row
    # and column, or Nil when it is off the screen or nothing is edited.
    method frame(--> Map:D) {
        my @rows;
        my @index;
        my $sel-row;
        for self!shown -> $e {
            $sel-row = @rows.elems
              if $!selected.defined && $e.index == $!selected;
            @rows.append: self!wrap($_) for self!lines($e);
            @index.push: $e.index while @index < @rows;
        }
        my $cursor;
        if $!editing {
            my $indent = self!width($!prompt);
            for @!buf.kv -> $i, $line {
                my $lead = $i ?? ' ' x $indent !! $!prompt;
                if $i == $!row {
                    # where the text before the cursor ends, wrapped; at the
                    # end of a full row, or before a wide character that does
                    # not fit, the cursor starts the next row
                    my @pre  = self!wrap($lead ~ $line.substr(0, $!col));
                    my $at   = self!width(@pre.tail);
                    my $next = $line.substr($!col, 1);
                    $cursor = $at + ($next ?? tem-width($next) !! 1) > ($!cols max 1) && $at
                      ?? (@rows.elems + @pre.elems, 0)
                      !! (@rows.elems + @pre.elems - 1, $at);
                }
                @rows.append: self!wrap($lead ~ $line);
                @rows.push: '' if $i == $!row && $cursor[0] >= @rows.elems;
            }
            @rows.append: self!feedback-rows($indent)
              if &!feedback && $!show-feedback && $!rows >= 12 && $!focus eq 'input';
        }

        my $total = @rows.elems;
        my $h     = &!status && $!rows > 1 ?? $!rows - 1 !! $!rows max 1;
        my $max   = max(0, $total - $h);
        if $!reveal && $sel-row.defined {
            my $top = $total - $h - $!scroll;
            $!scroll = $total - $h - $sel-row if $sel-row < $top;
            $!scroll = $total - $sel-row - 1  if $sel-row >= $top + $h;
            $!reveal = False;
        }
        $!scroll = ($!scroll max 0) min $max;
        my $top  = max(0, $total - $h - $!scroll);
        my @view = @rows[$top ..^ min($total, $top + $h)];
        @view.push: '' while @view < $h;
        @!row-index = @index[$top ..^ ($top + $h)];
        # scrolled up: the bottom row says how much is below, as less does
        my $below = $total - ($top + $h);
        my $shown = $h;
        if $below > 0 && $h > 1 {
            @view[*-1] = "\e[7m ↓ $below more {$below == 1 ?? 'row' !! 'rows'} \e[0m";
            @!row-index[*-1] = Nil;
            --$shown;
        }
        $cursor = $cursor && $top <= $cursor[0] < $top + $shown
          ?? ($cursor[0] - $top, $cursor[1]) !! Nil;
        if &!status && $!rows > 1 {
            @view.push: self!status-row;
            @!row-index.push: Nil;
        }
        Map.new: (rows => @view.List, cursor => $cursor)
    }

    # The screen as text, with no SGR codes and no trailing blanks.
    method text(--> Str:D) {
        self.frame<rows>.map(*.subst(/ \e '[' <[0..9;:]>* 'm' /, '', :g).trim-trailing)
          .join("\n").subst(/ \n+ $ /, '')
    }

    # The transcript as irak would have printed it: unfolded and not
    # wrapped, for the scrollback when TEM ends.
    # :from leaves out the submissions before that index.
    method plain(Int :$from = 0 --> Str:D) {
        $!transcript.entries.grep(*.index >= $from)
          .map({ self!lines($_, :plain).map(* ~ "\n").join }).join
    }
}

# A handle that keeps what is written to it: TEM lays out the text of a
# value that irak prints.
class REPL::TEM::Collect is IO::Handle {
    has Str $.text = '';
    submethod TWEAK() { self.encoding: 'utf8' }
    method WRITE(Blob:D $buf --> True) { $!text ~= $buf.decode('utf8-c8') }
    method t(--> True) { }
    method opened(--> True) { }
    method close(--> True) { }
    method flush(--> True) { }
}

# vim: expandtab shiftwidth=4
