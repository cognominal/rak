my class X::REPL::InvalidEnvironment is Exception {
    has $.reason is required;
    method message() { "Invalid REPL environment: $!reason" }
}

class REPL { ... }

do {
    my sub sorted-set-insert(@values, $value) {
        my $low        = 0;
        my $high       = @values.end;
        my $insert_pos = 0;

        while $low <= $high {
            my $middle = floor($low + ($high - $low) / 2);

            my $middle_elem = @values[$middle];

            if $middle == @values.end {
                if $value eq $middle_elem {
                    return;
                } elsif $value lt $middle_elem {
                    $high = $middle - 1;
                } else {
                    $insert_pos = +@values;
                    last;
                }
            } else {
                my $middle_plus_one_elem = @values[$middle + 1];

                if $value eq $middle_elem || $value eq $middle_plus_one_elem {
                    return;
                } elsif $value lt $middle_elem {
                    $high = $middle - 1;
                } elsif $value gt $middle_plus_one_elem {
                    $low = $middle + 1;
                } else {
                    $insert_pos = $middle + 1;
                    last;
                }
            }
        }

        splice(@values, $insert_pos, 0, $value);
    }

    # The terminal's rows and columns, 24×80 when unknown.
    my sub terminal-size() {
        my $tty = try '/dev/tty'.IO.open;
        my @n = (try run('stty', 'size', :in($tty), :out, :err).out.slurp(:close).words) // ();
        try $tty.close;
        @n == 2 && @n.all > 0 ?? (+@n[0], +@n[1]) !! (24, 80)
    }

    # irak: the keys that irak adds to Terminal::LineEditor, in a role mixed
    # into its CLIInput.
    #
    # Terminal::LineEditor measures the terminal once per prompt. SIGWINCH
    # becomes a `Resize` key that redraws the line at the new width, and
    # that width is kept for the fields the prompt builds afterwards
    # (history up and down).
    #
    # Ctrl-R runs &.atuin-search with the buffer as its query, and the
    # buffer gets the entry that the search returns (see
    # rak-plans/features/atuin.md).
    my role IrakEditor {
        has $!cols;                     # the width after the last resize
        has Str $!prompt = '';
        has &.atuin-search is rw;       # the query to the chosen entry or Nil
        has &.irak-tab is rw;           # line, cursor to the new line and cursor, or Nil

        method special-actions() {
            set(|callsame.keys, 'resize', 'atuin-search', 'irak-complete', 'irak-palette')
        }

        method decoded() {
            Supply.merge: callsame, signal(SIGWINCH).map({ 'Resize' => $_ })
        }

        # While a line is edited, the cursor is a steady bar left of its
        # character, as in nvim's insert mode (DECSCUSR 6). Leaving raw mode,
        # to run a submission, fzf or atuin, restores the terminal's default.
        has Bool $!bar;

        method enter-raw-mode(|) {
            callsame;
            if self.input.t && !$!bar {
                $!bar = True;
                self.output.print("\e[6 q");
                self.output.flush;
            }
        }

        method leave-raw-mode(|) {
            if $!bar {
                $!bar = False;
                self.output.print("\e[0 q");
                self.output.flush;
            }
            callsame
        }

        method prompt(Str:D $prompt = '', |c) {
            $!prompt = $prompt;
            $!cols   = Nil;
            callsame
        }

        method replace-input-field(:$display-width, :$field-start, |c) {
            nextwith
              :display-width($!cols.defined
                ?? max(1, $!cols - $field-start) !! $display-width),
              :$field-start, |c
        }

        method do-edit($action, $insert?) {
            $action eq 'resize'       ?? self!resize
              !! $action eq 'atuin-search' ?? self!atuin-search
              !! $action eq 'irak-complete' ?? self!irak-complete
              !! $action eq 'irak-palette' ?? self!irak-palette
              !! nextsame
        }

        # Parses $bytes as if they were typed: the keys rak-pty took back
        # from a command that did not read them. The parser is stopped while
        # a submission runs, so they come before any key typed later.
        method replay(Blob:D $bytes --> Nil) {
            # a class: a type object, so not defined but Nil when missing
            my $class := self.^mro.first({
                .^attributes(:local).first(*.name eq '$!parse')
            });
            return if nqp::eqaddr($class, Nil);
            my $parse := nqp::getattr(self, nqp::decont($class), '$!parse');
            $parse($_) for ((try $bytes.decode) // $bytes.decode('latin-1')).ords;
        }

        method !resize(--> Nil) {
            my $field = self.input-field or return;
            self!redraw($field.buffer.contents, $field.insert-cursor.pos);
        }

        # The search program gets the terminal in cooked mode. Leaving raw
        # mode stops the editor's input thread, so the program reads all
        # of the keys that the user types.
        method !atuin-search(--> Nil) {
            my $field  = self.input-field or return;
            my &search = &!atuin-search  or return;
            my $query  = $field.buffer.contents;
            self.leave-raw-mode(:!nl);
            my $choice = try search($query);
            self.enter-raw-mode;
            my $content = $choice // $query;
            self!redraw($content, $content.chars);
        }

        # TAB (rak-plans/features/completion.md). fzf gets the terminal in
        # cooked mode, as the atuin search does.
        method !irak-complete(--> Nil) {
            my $field   = self.input-field or return;
            my &tab     = &!irak-tab       or return;
            my $content = $field.buffer.contents;
            my $pos     = $field.insert-cursor.pos;
            self.leave-raw-mode(:!nl);
            my $new = try tab($content, $pos);
            self.enter-raw-mode;
            $new ?? self!redraw($new[0], $new[1]) !! self!redraw($content, $pos);
        }

        # Alt-x outside TEM (rak-plans/features/palette.md): a notice, and the
        # line as it was.
        method !irak-palette(--> Nil) {
            my $field   = self.input-field or return;
            my $content = $field.buffer.contents;
            my $pos     = $field.insert-cursor.pos;
            self.output.print: "\nirak: the command palette needs TEM\n";
            self!redraw($content, $pos);
        }

        # Draws the prompt and a new input field that holds $content, with
        # the cursor at $pos, on the cursor's line.
        method !redraw(Str:D $content, Int:D $pos --> Nil) {
            my $field = self.input-field or return;
            $!cols = terminal-size()[1];
            # Redraw from the start of the line: the old field's own
            # clearing assumes the old width.
            self.clear-input-field;
            self.output.print("\r\e[J" ~ $!prompt);
            self.replace-input-field(:field-start($field.field-start), :$content,
              :display-width(0));
            # Show the line from its start when the cursor allows it.
            self.input-field.insert-cursor.move-to($pos);
            self.input-field.scroll-cursor.move-to(0);
            self.output.print(self.input-field.refresh-string(True));
            self.output.flush;
        }
    }

    my role ReadlineBehavior[$WHO] {
        my $Readline = try { require Readline }
        my $read = $Readline.new;
        if !Rakudo::Internals.IS-WIN {
            $read.read-init-file("/etc/inputrc");
            $read.read-init-file(%*ENV<INPUTRC> // "~/.inputrc");
        }
        method init-line-editor {
            $read.read-history($.history-file);
        }
        method repl-read(Mu \prompt) {
            my $line = $read.readline(prompt);

            if $line.defined && $line.match(/\S/) {
                $read.add-history($line);
                $read.append-history(1, $.history-file);
            }

            $line
        }
    }

    my role LinenoiseBehavior[$WHO] {
        my &linenoise                      = $WHO<&linenoise>;
        my &linenoiseHistoryAdd            = $WHO<&linenoiseHistoryAdd>;
        my &linenoiseSetCompletionCallback = $WHO<&linenoiseSetCompletionCallback>;
        my &linenoiseAddCompletion         = $WHO<&linenoiseAddCompletion>;
        my &linenoiseHistoryLoad           = $WHO<&linenoiseHistoryLoad>;
        my &linenoiseHistorySave           = $WHO<&linenoiseHistorySave>;

        method completions-for-line(Str $line, int $cursor-index) { ... }

        method history-file(--> Str:D) { ... }

        method init-line-editor {
            linenoiseSetCompletionCallback(sub ($line, $c) {
                eager self.completions-for-line($line, $line.chars).map(&linenoiseAddCompletion.assuming($c));
            });
            linenoiseHistoryLoad($.history-file);
        }

        method teardown-line-editor {
            my $err = linenoiseHistorySave($.history-file);
            return if !$err;
            note "Couldn't save your history to $.history-file";
        }

        method repl-read(Mu \prompt) {
            self.update-completions;
            my $line = linenoise(prompt);

            if $line.defined && $line.match(/\S/) {
                linenoiseHistoryAdd($line);
            }

            $line
        }
    }

    # irak: the built-in highlighting codes (rak-plans/features/highlight.md),
    # the colors vim-raku shows for Raku, on the 16 ANSI colors. The cheat
    # sheet uses them as they are (REPL.irak-sgr); the input field uses them
    # overridden by the irak config file's [highlight] table
    # (REPL.irak-highlight), which irak writes with these on its first start.
    my @irak-classes =
      <keyword routine builtin command naked-string string number comment undeclared variable path>;
    my %irak-sgr =
      keyword        => "\e[1;3;95m",
      routine        => "\e[34m",
      builtin        => "\e[1;33m",
      command        => "\e[1;4;33m",
      naked-string   => "\e[32m",
      string         => "\e[32m",
      number         => "\e[31m",
      comment        => "\e[3;90m",
      undeclared     => "\e[4;91m",
      variable       => "\e[3;96m",
      path           => "\e[36m",
    ;

    # irak: a [highlight] value: SGR parameters of the 16 colors and the
    # attributes, joined by ';', or empty (the class is not colored).
    my sub irak-sgr-ok(Str:D $value --> Bool:D) {
        so $value.split(';', :skip-empty).all ~~ /^ [ <[0..9]> | 3 <[0..7 9]> | 4 <[0..7 9]> | 9 <[0..7]> | 10 <[0..7]> ] $/
          and $value !~~ / ';;' | ^ ';' | ';' $ /
    }

    my role TerminalLineEditorBehavior[$WHO] {
        my $cli-input = $WHO<CLIInput>;
        my $cli;

        method completions-for-line(Str $line, int $cursor-index) { ... }

        method history-file(--> Str:D) { ... }

        # irak: the input field colors each word of its buffer as the last
        # Enter read it (irak-colors), while the buffer holds that text.

        # A subclass of ScrollingSingleLineInput::ANSI whose
        # visible-input-field-string wraps each span in SGR codes. Widths and
        # cursor moves are computed from the plain buffer, so the zero-width
        # codes do not disturb them. The scroll logic is the parent's.
        my sub irak-input-class($repl) {
            my $parent := $WHO<ScrollingSingleLineInput>.WHO<ANSI>;
            my &plain  := $parent.^find_method('visible-input-field-string');
            my $class  := Metamodel::ClassHOW.new_type(:name<IrakInputField>);
            $class.^add_parent($parent);
            $class.^add_method('visible-input-field-string', my method () {
                my $contents := self.buffer.contents;
                my $colors   := $repl.irak-colors;
                my %sgr      := $repl.irak-highlight;
                return plain(self)
                  if %*ENV<NO_COLOR> || self.mask.defined
                  || !$colors || $colors<text> ne $contents;

                # The visible part of the buffer, from $scroll-pos to $last
                my $scroll-pos = self.scroll-cursor.pos;
                my $avail      = self.available-width;
                my $last       = self.insert-cursor.pos;
                my $end        = self.insert-cursor.end;
                ++$last while $last < $end
                  && self.substring-width($scroll-pos, $last) < $avail;
                --$last if self.substring-width($scroll-pos, $last) > $avail;

                my $string = $scroll-pos ?? self.left-scroll-mark
                                         !! self.left-no-scroll-mark;
                my $pos = $scroll-pos;
                for $colors<spans>.list {
                    my $from = max(.<from>, $pos);
                    my $to   = min(.<to>, $last);
                    next unless $from < $to && %sgr{.<class>};
                    $string ~= $contents.substr($pos, $from - $pos)
                      ~ %sgr{.<class>} ~ $contents.substr($from, $to - $from)
                      ~ "\e[0m";
                    $pos = $to;
                }
                $string ~= $contents.substr($pos, $last - $pos);
                $string ~= ' ' x ($avail - self.substring-width($scroll-pos, $last));
                $string ~ ($last < $end ?? self.right-scroll-mark
                                        !! self.right-no-scroll-mark)
            });
            $class.^compose;
            $class
        }

        method init-line-editor {
            my sub get-completions($contents, $pos) {
                # irak: `!n` TAB puts submission n's source in the buffer.
                with self.irak-recall($contents) { return ($_,) }
                eager self.completions-for-line($contents, $pos)
            }
            # The role goes in before .new: the object starts its input
            # threads as it is built.
            my $irak  := so %*ENV<RAKUDO_RAK_FRONTEND> && %*ENV<RAKU_RAK_MODE>;
            my $class := $irak ?? $cli-input.^mixin(IrakEditor) !! $cli-input;
            $cli = self.irak-on-finish
              ?? $class.new(:&get-completions, :input-class(irak-input-class(self)))
              !! $class.new(:&get-completions);
            if $irak {
                $cli.bind-key('Resize', 'resize');
                $cli.bind-key('Ctrl-R', 'atuin-search');
                $cli.atuin-search = -> $query { self.irak-atuin-search($query) };
                $cli.bind-key('Ctrl-I', 'irak-complete');
                $cli.irak-tab = -> $line, $pos { self.irak-tab($line, $pos) };
                $cli.bind-key($_, 'irak-palette') for <Alt-x F1 Alt-h>;
            }
            $cli.load-history($.history-file);
        }

        method teardown-line-editor {
            # irak: the history examples are not saved
            self.?irak-drop-examples;
            $cli.save-history($.history-file);
        }

        # irak's TEM reads raw keys from the line editor's terminal input,
        # and shares its history (rak-plans/features/tem.md).
        method irak-raw-input() { $cli }
        method irak-history()   { $cli.history }

        # irak OSC 133 marks may wrap the prompt: this editor prints the
        # prompt verbatim and takes the input field's start column from a
        # cursor-position query, so escapes in the prompt are not counted
        # as width, and edits redraw only the field, never the prompt.
        method osc133-capable(--> True) { }

        method repl-read(Mu \prompt) {
            self.update-completions;
            my $line = $cli.prompt(self.osc133-prompt(prompt.chop),
              :on-finish(self.irak-on-finish));

            if $line.defined && $line.match(/\S/) {
                $cli.add-history($line);
            }

            $line
        }
    }

    my role FallbackBehavior {
        method repl-read(Mu \prompt) {
            print prompt;
            $*IN.get
        }
    }

    my role Completions {
        has @!completions = CORE::.keys.flatmap({
                    /^ "&"? $<word>=[\w* <.lower> \w*] $/ ?? ~$<word> !! []
                }).sort;

        method update-completions(--> Nil) {
            my $context := self.compiler.context;

            return unless $context;

            my $pad := nqp::ctxlexpad($context);
            my $it := nqp::iterator($pad);

            while $it {
                my $k := nqp::iterkey_s(nqp::shift($it));
                my $m = $k ~~ /^ "&"? $<word>=[\w* <.lower> \w*] $/;
                next if !$m;
                my $word = ~$m<word>;
                sorted-set-insert(@!completions, $word);
            }

            my $PACKAGE = self.compiler.eval('$?PACKAGE', :outer_ctx($context));

            for $PACKAGE.WHO.keys -> $k {
                sorted-set-insert(@!completions, $k);
            }
        }

        method extract-last-word(Str $line) {
            my $m = $line ~~ /^ $<prefix>=[.*?] <|w>$<last_word>=[\w*]$/;

            return ( $line, '') unless $m;

            ( ~$m<prefix>, ~$m<last_word> )
        }

        method completions-for-line(Str $line, int $cursor-index) {
            return @!completions unless $line;

            # ignore $cursor-index until we have a backend that provides it
            my ( $prefix, $word-at-cursor ) = self.extract-last-word($line);

            # XXX this could be more efficient if we had a smarter starting index
            gather for @!completions -> $word {
                if $word ~~ /^ "$word-at-cursor" / {
                    take $prefix ~ $word;
                }
            }
        }
    }

    # irak paging (rak-plans/features/paging.md): $*OUT during a submission. It
    # holds what the submission prints, so irak can measure it and page it,
    # until 1 s after the first output or a flush; from then on it lets the
    # output through. A submission that prints nothing while it waits (a
    # load, a slow computation) is still paged when its output is long. It keeps a copy of everything for `!p`.
    my class IrakPage is IO::Handle {
        has $.out;                       # the terminal
        has $.transcript;                # records every byte written
        has $!lock;
        has $!held;                      # bytes not shown yet
        has $!all;                       # every byte written
        has Bool $.wrote    = False;
        has Bool $!released = False;
        has $!timer;
        my $paging = False;              # a pager is running

        my $esc = / \e [ '[' <[\x30..\x3F]>* <[\x20..\x2F]>* <[\x40..\x7E]>
                       | ']' .*? [ \x07 | \e '\\' ] ] /;

        submethod TWEAK() {
            self.encoding: 'utf8';
            $!lock := Lock.new;
            $!held := buf8.new;
            $!all  := buf8.new;
        }

        # A page for this submission, or Nil when irak does not page.
        method for(\out, $transcript?) {
            out.t && self.command ?? self.new(:out(out), :$transcript) !! Nil
        }

        # The pager: RAK_PAGER, else PAGER, else less -R; '' when off.
        method command(--> Str:D) {
            %*ENV<RAK_PAGER>:exists
              ?? ~%*ENV<RAK_PAGER>
              !! (%*ENV<PAGER> || 'less -R')
        }

        method paging(--> Bool:D) { $paging }

        method WRITE(Blob:D $buf --> True) {
            $!lock.protect: {
                $!timer := $*SCHEDULER.cue({ self.release }, :in(1))
                  unless $!wrote;
                $!wrote = True;
                $!all.append: $buf;
                .output($buf) with $!transcript;
                $!released ?? $!out.write($buf) !! $!held.append($buf);
            }
        }

        # Show what is held and let the rest through.
        method release(--> Nil) {
            $!lock.protect: {
                unless $!released {
                    $!released = True;
                    $!out.write($!held) if $!held.elems;
                    $!held := buf8.new;
                    $!out.flush;
                }
            }
        }

        method flush(--> True) { self.release }
        method t()      { $!out.t }
        method opened() { True }
        method close()  { True }
        method tell()   { $!lock.protect: { $!all.elems } }

        # Everything the submission printed.
        method text(--> Str:D) { $!lock.protect: { $!all.decode('utf8-c8') } }

        # The submission is over: page what is held if it is long, else
        # show it.
        method end(:$format --> Nil) {
            .cancel with $!timer;
            my $held;
            $!lock.protect: {
                unless $!released {
                    $!released = True;
                    $held := $!held.decode('utf8-c8');
                    $!held := buf8.new;
                }
            }
            return unless $held && $held.chars;
            self.long($held)
              ?? self.page($held, $format, $!out)
              !! $!out.print($held);
        }

        my sub plain(Str:D $text) { $text.subst($esc, '', :g) }

        # Longer than 5 lines or the terminal, wrapped lines counted.
        method long(Str:D $text --> Bool:D) {
            my @lines = plain($text).lines;
            return True  if @lines > 5;
            return False if @lines.map(*.chars).max <= 40;
            my ($rows, $cols) = terminal-size;
            ([+] @lines.map({ max 1, ceiling(.chars / $cols) })) > min(5, $rows)
        }

        # Show $text in the pager, then its summary.
        method page(Str:D $text, $format, \out --> Nil) {
            my $exit = 127;
            if self.command -> $command {
                $paging = True;
                LEAVE $paging = False;
                my $p = try shell $command, :in;
                if $p.defined {
                    try $p.in.print($text);
                    try $p.in.close;
                    $exit = try $p.exitcode;
                }
            }
            $exit == 127
              ?? out.print($text)        # no pager: show it as it is
              !! out.print(self.summary($text, $format));
        }

        my sub file-format(Str:D $plain --> Str:D) {
            my $f = try {
                my $p = run 'file', '-b', '-', :in, :out, :err;
                try $p.in.print($plain);
                try $p.in.close;
                $p.err.slurp(:close);
                $p.out.slurp(:close).split(',')[0].trim
            };
            $f || 'text'
        }

        my sub size(Int:D $bytes --> Str:D) {
            $bytes < 1000    ?? "$bytes B"
              !! $bytes < 1e6 ?? sprintf('%.1f kB', $bytes / 1e3)
              !! sprintf('%.1f MB', $bytes / 1e6)
        }

        # The first $width columns of $line, escapes kept, … when cut.
        my sub cut(Str:D $line, Int:D $width --> Str:D) {
            return $line if plain($line).chars <= $width;
            my $out  = '';
            my $cols = 0;
            my $pos  = 0;
            my $link = False;
            while $pos < $line.chars && $cols < $width - 1 {
                with $line.match($esc, :p($pos)) -> $m {
                    $out ~= ~$m;
                    $link = True if $m.starts-with("\e]8;");
                    $pos = $m.to;
                }
                else {
                    $out ~= $line.substr($pos, 1);
                    ++$cols;
                    ++$pos;
                }
            }
            $out ~ "…\e[0m" ~ ($link ?? "\e]8;;\e\\" !! '')
        }

        # Line 1, dimmed: format, lines, size. Line 2: the text from its
        # first line that is neither blank nor only box drawing (a table's
        # top border: its header row says more), folded on one line, colors kept: each
        # line break is a dimmed \n, and the lines after the first lose their
        # indentation. It stops at 80 columns, or the terminal's width.
        method summary(Str:D $text, $format --> Str:D) {
            my $plain = plain($text);
            my $n     = $plain.lines.elems;
            my $width = min 80, terminal-size()[1];
            my @lines = $text.lines;
            my $from  = @lines.first({
                plain($_) ~~ / <-[\s \x[2500]..\x[257F]]> /
            }, :k) // 0;
            my $fold  = @lines[$from ..^ min(@lines.elems, $from + $width)]
              .map({ $++ ?? .subst(/^ \h+/, '') !! $_ })
              .join("\e[2m\\n\e[22m");
            "\e[2m{$format // file-format($plain)} · $n line{'s' if $n != 1}"
              ~ " · {size($plain.encode.bytes)}\e[0m\n"
              ~ cut($fold, $width) ~ "\e[0m\n"
        }
    }

    class REPL {
        also does REPL::Completions::Advanced;

        has Mu $.compiler;
        has Bool $!multi-line-enabled;
        has IO::Path $!history-file;

        has $!save_ctx;

        # Unique internal values for out-of-band eval results
        has $!need-more-input = {};
        has $!control-not-allowed = {};

        # The grammar / actions to use
        has $!grammar;
        has $!actions;

        # irak submission store: prompt number => source of the submission
        # made at that prompt, for the `!n` directive. Only the last
        # IRAK-KEEP prompt numbers are kept.
        has %!irak-sources;
        # irak: the last submission's output and its format, for `!p`.
        has $!irak-output;
        # irak: a pinned topic changes only on `! ` or `!!n`; a lone `-`
        # toggles it.
        has Bool $!irak-pinned = False;
        # irak: the last submission failed, so the next prompt is red.
        has Bool $!irak-failed = False;
        my constant IRAK-KEEP = 1000;
        # irak: every submission of the session, as irak showed it
        # (rak-plans/features/tem.md). What irak prints goes into it through
        # a REPL::Transcript::Tee on $*OUT.
        has $.transcript = REPL::Transcript.new;
        # irak: TEM (rak-plans/features/tem.md, inline-tem.md): the model,
        # the line editor's input it reads keys from, the prompt of the
        # submission being continued, and a pending redraw.
        has $!tem;
        has $!tem-in;
        has $!tem-keys;                 # decoded keys, kept between reads
        has Bool $!tem-noecho = False;  # the terminal's echo is off
        has Str $!tem-prompt = '';
        has $!tem-lock = Lock.new;
        has Bool $!tem-due = False;
        has Bool $!tem-full = False;    # a full-screen program has the terminal
        has $!tem-pty;                  # rak-pty, or '' when there is none
        has Int $!tem-from = 0;         # the first submission TEM drew
        has     $!tem-stages = ();   # the running submission's stages
        has Bool $!tem-commit-full = False;  # commit = 'full': never fold
        has %!irak-config-noted;        # the irak config file's reports made
        has $!tem-err;                  # $*ERR and the OSC 133 setting
        has Bool $!tem-osc133;          #   from before TEM
        # TEM draws inline (rak-plans/features/inline-tem.md): the normal
        # screen, a live region under the committed submissions; the
        # transcript browser takes the alternate screen
        has Bool $!tem-browse = False;
        has Int  $!tem-commit = 0;      # the first submission not committed
        has Int  $!tem-at     = 0;      # the cursor's row in the live region
        has Bool $!tem-fresh  = False;  # a new input: its prompt gets A and B
        has Int  $!tem-sourced = -1;    # the submission whose source rows a
                                        #   full-screen program's hand-over wrote
        # irak: rak's config and state folders were looked at this session.
        has Bool $!irak-dirs-made;
        # irak: the history examples in the line editor's history
        # (rak-plans/features/irak-history.md#history-examples).
        has $!irak-examples;
        has $!irak-highlight;

        # irak OSC 133 shell integration (semantic prompt marks): A before
        # the prompt, B after it, C before a submission's output, D;<status>
        # after it. Only with a line editor that tolerates escapes in the
        # prompt (Terminal::LineEditor), on a tty, unless
        # RAKUDO_DISABLE_OSC133 is set. See rak-plans/features/irak.md.
        has Bool $!osc133;          # emit marks in this session
        has Bool $!osc133-fresh;    # the prompt being read starts a submission
        has Bool $!osc133-output;   # C was sent for the current submission
        has Int  $!osc133-bytes;    # bytes of C, not output of the submission
        has      $!osc133-out;      # the terminal: irak points $*OUT at a page

        sub osc133(Str:D $mark --> Str:D) { "\e]133;$mark\e\\" }

        # The prompt to give the line editor: wrapped in A and B when it
        # starts a submission. Continuation prompts stay bare, so a
        # multi-line submission is one command.
        method osc133-prompt(Str:D $prompt --> Str:D) {
            $!osc133 && $!osc133-fresh
              ?? osc133('A') ~ $prompt ~ osc133('B')
              !! $prompt
        }

        # Send C once per submission, before its first output.
        method !osc133-output(--> Nil) {
            if $!osc133 && !$!osc133-output {
                $!osc133-output = True;
                my $before = $!osc133-out.tell;
                $!osc133-out.print: osc133('C');
                $!osc133-out.flush;
                # The REPL shows a value only when nothing was printed.
                $!osc133-bytes += $!osc133-out.tell - $before;
            }
        }

        # Close the submission with D and its status, in the transcript too.
        method !osc133-done(Int:D $status --> Nil) {
            $!transcript.finish($status);
            if $!osc133 {
                self!osc133-output;
                $!osc133-out.print: osc133("D;$status");
                $!osc133-out.flush;
            }
            $!osc133-output = False;
        }

        # irak records each finished submission in atuin's history when
        # `atuin` is on PATH and stdin is a tty, unless RAKUDO_DISABLE_ATUIN
        # is set. See rak-plans/features/atuin.md.
        has Str     $!atuin;        # the atuin executable, when recording
        has         %!atuin-env;    # ATUIN_SESSION and ATUIN_SHELL
        has Promise $!atuin-done;   # the last record: records run in order

        # Find atuin and start an atuin session for this irak session.
        method !atuin-start(--> Nil) {
            return if %*ENV<RAKUDO_DISABLE_ATUIN> || !$*IN.t;
            my $atuin = $*SPEC.path.map(*.IO.add('atuin')).first({ .f && .x })
              or return;
            my $session = try run($atuin, 'uuid', :out, :err).out.slurp(:close).trim;
            return unless $session;
            $!atuin      = $atuin.absolute;
            %!atuin-env  = ATUIN_SESSION => $session, ATUIN_SHELL => 'irak';
            $!atuin-done = Promise.kept;
        }

        # Record a finished submission. $duration is the run time in
        # nanoseconds. The record runs on another thread, so the next
        # prompt does not wait for atuin, and atuin's errors are dropped.
        method !atuin-record(Str:D $command, Int:D $exit, Int:D $duration --> Nil) {
            return without $!atuin;
            my $atuin = $!atuin;
            my $cwd   = $*CWD;
            my %env   = %*ENV, %!atuin-env;
            $!atuin-done = $!atuin-done.then: {
                try {
                    my $id = run($atuin, <history start --hook -->, $command,
                      :$cwd, :%env, :out, :err).out.slurp(:close).trim;
                    run($atuin, <history end --hook --exit>, $exit,
                      '--duration', $duration, '--', $id,
                      :$cwd, :%env, :out, :err).out.slurp(:close)
                      if $id;
                }
            }
        }

        # Give the pending records a few seconds to reach atuin.
        method !atuin-finish(--> Nil) {
            await Promise.anyof($_, Promise.in(5)) with $!atuin-done;
        }

        # irak: the search behind Ctrl-R. Runs `atuin search --interactive`
        # on the terminal with $query as its query. Returns the entry that
        # the user chose, or Nil when the user chose none or irak does not
        # record in atuin.
        method irak-atuin-search(Str:D $query) {
            return Nil without $!atuin;
            my %env = %*ENV, %!atuin-env, ATUIN_QUERY => $query, ATUIN_LOG => 'error';
            # atuin draws on stdout. It writes the chosen entry to stderr,
            # unescaped because stderr is a pipe. The `__atuin_accept__:`
            # prefix asks to run the entry at once: irak leaves that to Enter.
            my $proc   = run($!atuin, <search --interactive>,
              |('--inline-height', ~$_ with $!picker-rows), :err, :%env);
            my $choice = $proc.err.slurp(:close).chomp;
            return Nil unless $proc.exitcode == 0;
            $choice .= subst(/^ '__atuin_accept__:'/, '');
            $choice || Nil
        }

        # irak TAB (rak-plans/features/completion.md): the new line and
        # cursor position once the word under the cursor is completed, or
        # Nil to leave the line as it is.
        method irak-tab(Str:D $line, Int:D $pos) {
            with self.irak-recall($line) { return ($_, .chars) }
            my $c = self.irak-completion($line, $pos) or return Nil;
            my @items = $c<items>.List or return Nil;
            my $i = @items == 1 ?? 0 !! self.irak-fzf($c);
            return Nil without $i;
            my $text = @items[$i]<text>;
            ($line.substr(0, $c<from>) ~ $text ~ $line.substr($c<to>),
             $c<from> + $text.chars)
        }

        # What TAB completes at $pos: Nil, or a Map of
        #   from, to  the range of $line that the chosen text replaces
        #   prefix    the text typed before the cursor, fzf's query
        #   header    fzf's header, or ''
        #   items     Maps of text, and value (data, shown as YAML) or
        #             preview (text) for fzf's preview pane
        # Selectors and `->` methods are completed from the values that
        # the dotty chain left of them leads to, never by running code.
        method irak-completion(Str:D $line, Int:D $pos) {
            my $engine := REPL::Completions::Engine.new;
            # A path: a command's argument comes first, since `ls .gi` is
            # no selector; other paths come after selectors and methods.
            my $path = $engine.path-site($line, $pos, :is-command(&irak-is-command));
            my sub path-completion() {
                my $c = $engine.path-candidates($path<prefix>) or return Nil;
                Map.new: (|$path, |$c, from => $path<from>, to => $path<to>)
            }
            return path-completion() if $path && $path<command>;
            with $engine.selector-site($line, $pos) -> $site {
                my \subject = self!irak-chain($engine, $site);
                return Nil if nqp::istype(subject, Nil);
                my $c = $engine.selector-candidates(subject, $site<prefix>, $site<kind>)
                  or return Nil;
                return Map.new: (|$site, |$c);
            }
            with $engine.method-site($line, $pos) -> $site {
                my \subject = self!irak-chain($engine, $site);
                return Nil if nqp::istype(subject, Nil);
                return Map.new: (|$site,
                  |$engine.method-candidates(subject, $site<prefix>));
            }
            return path-completion() if $path;
            # Other positions: the words the REPL already knows, without a
            # preview. In rak mode a word after `.` is a selector, never a
            # method: a selector that selector-site rejected gets nothing.
            my $site = $engine.parse-at-cursor($line, $pos);
            return Nil if $site.kind eq any(
              REPL::Completions::Engine::SITE-DOT-SUBSCRIPT,
              REPL::Completions::Engine::SITE-DOT-METHOD,
              REPL::Completions::Engine::SITE-COMMENT,
              REPL::Completions::Engine::SITE-EOF,
              REPL::Completions::Engine::SITE-UNKNOWN);
            my $typed = $site.sigil ~ $site.twigil ~ $site.prefix;
            my @words = self.completions-for-line($line, $pos).unique;
            Map.new: (from => $pos - $typed.chars,
                      to => $pos + ($line.substr($pos) ~~ /^ [\w | '-']* /).chars,
                      prefix => $typed, header => '',
                      items => @words.map({ Map.new: (text => ~$_,) }).List)
        }

        # The value the root and steps of $site lead to, or Nil
        method !irak-chain($engine, $site) {
            my $name = $site<root> || '$_';
            my $ctx := $!save_ctx;
            until nqp::isnull($ctx) || nqp::not_i(nqp::isconcrete($ctx)) {
                my $pad := nqp::ctxlexpad($ctx);
                return $engine.walk-selectors(nqp::atkey($pad, $name), $site<steps>)
                  if nqp::existskey($pad, $name);
                $ctx := nqp::ctxouterskipthunks($ctx);
            }
            Nil
        }

        # Lets the user choose among the items of completion $c in fzf.
        # Returns the chosen item's index, or Nil.
        has Str $!fzf;
        # Inline TEM's hand-over (!tem-hand-over): fzf and atuin draw
        # under the input in $!picker-rows rows, or take the alternate
        # screen when it is 0. Undefined outside it: fzf takes 40% of the
        # screen, atuin what its config says.
        has Int $!picker-rows;
        method irak-fzf($c) {
            $!fzf //= run(<sh -c>, 'command -v fzf', :out, :err).out.slurp(:close).trim;
            unless $!fzf {
                print "\nirak: fzf not found\n";
                return Nil;
            }
            my @items = $c<items>.List;
            # :!select-one never runs the only match; :!sort keeps the
            # items' order; :pos highlights the pos-th match, from 1.
            my @opts  = |(('--height=40%', '--min-height=10') unless $!picker-rows === 0),
                        '--layout=reverse', '--exit-0',
                        "--delimiter=\t", '--with-nth=2..', "--query=$c<prefix>";
            @opts.push: '--select-1' unless ($c<select-one>:exists) && !$c<select-one>;
            @opts.push: '--no-sort' if ($c<sort>:exists) && !$c<sort>;
            @opts.push: "--bind=result:pos($c<pos>)+unbind(result)" if $c<pos>;
            @opts.push: "--header=$c<header>" if $c<header>;
            # fzf runs its preview command in a shell, so the previews are
            # files written before it starts.
            my $dir;
            if @items.first({ (.<value>:exists) || (.<preview>:exists) }) {
                $dir = $*TMPDIR.add("irak-complete-$*PID-{(now * 1000).Int}");
                $dir.mkdir;
                my $inspector = REPL::DataInspector.new;
                for @items.kv -> $i, $item {
                    $dir.add(~$i).spurt: ($item<preview>:exists)
                      ?? $item<preview> ~ "\n"
                      !! (try $inspector.preview($item<value>, :max-depth(2)))
                           // "<no preview>\n";
                }
                my $q = "'" ~ $dir.absolute.subst("'", "'\\''", :g) ~ "'";
                @opts.push: '--preview-window=right,60%', "--preview=cat $q/\{1}";
            }
            LEAVE { if $dir { .unlink for $dir.dir; $dir.rmdir } }
            my $proc = run $!fzf, @opts, :in, :out;
            $proc.in.spurt: @items.kv.map(-> $i, $item {
                "$i\t" ~ $item<text>.trans(["\t", "\n"] => ['\t', '\n']) ~ "\n"
            }).join, :close;
            my $choice = $proc.out.slurp(:close);
            return Nil unless $proc.exitcode == 0;
            $choice ~~ /^ (\d+) \t / ?? +$0 !! Nil
        }

        # Whether a word in command position names a command: a rak
        # builtin, or an executable on $PATH (as the Rak grammar decides).
        sub irak-is-command(Str:D $name --> Bool:D) {
            return True if $name eq any(<ls cd type>)
              || (CORE::{"&RAK-BUILTIN-$name"}:exists);
            if $name.contains('/') {    # `./x`, `/bin/x`, `~/x`, `~name/x`
                my $path = $name;
                if $name ~~ /^ '~' $<user>=[<-[/]>*] '/' / {
                    my $home = $<user> ?? REPL::Completions::Engine.homes{~$<user>} !! ~$*HOME;
                    return False without $home;
                    $path = $home ~ $name.substr($/.to - 1);
                }
                return so try { $path.IO.e && !$path.IO.d };
            }
            so (%*ENV<PATH> // '').split(':').first({
                my $f = ($_ || '.').IO.add($name);
                $f.e && !$f.d
            })
        }

        # irak: the REPL of the rak frontend (see GLOSSARY.md).
        sub irak(--> Bool:D) {
            so %*ENV<RAKUDO_RAK_FRONTEND> && %*ENV<RAKU_RAK_MODE>
        }

        # The irak banner: the rak version, repository and HEAD come from
        # the build config (tools/build/gen-rak-build-info.pl).
        sub irak-banner(--> Str:D) {
            my $config := nqp::gethllsym('default', 'SysConfig').rakudo-build-config;
            my str $version = nqp::ifnull(nqp::atkey($config, 'rak-version'), '');
            my str $url  = nqp::ifnull(nqp::atkey($config, 'rak-repo-url'), '');
            my str $head = nqp::ifnull(nqp::atkey($config, 'rak-head'), '');
            my $where = ($url, $head).grep(*.chars).join(' @ ');
            my $line  = ($version ?? "rak v$version" !! '', $where).grep(*.chars).join(', ');
            "Welcome to irak, the rak shell." ~ ($line ?? "\n$line" !! '')
              ~ "\nAlt-x opens the command palette."
        }

        # irak: the source of submission n when $line is exactly `!n`
        # (surrounding whitespace aside), else Nil. Used for `!n` TAB.
        method irak-recall(Str() $line) {
            irak() && $line ~~ /^ \s* '!' (\d+) \s* $/
              ?? %!irak-sources{+$0} // Nil
              !! Nil
        }

        # irak feedback (cognominal/rak#1): before running a submission,
        # irak shows how it reads it. irak-feedback compiles the submission
        # up to its parse, never running it, and returns:
        #   text        the submission with `my` inserted before each
        #               undeclared variable that can be declared
        #   spans       what each word denotes: Maps of from, to (offsets in
        #               text) and class: keyword, routine, command,
        #               naked-string or undeclared
        #   incomplete  True when the submission needs more lines
        # Only offsets from :$from on (the line being edited) get a `my`.
        # Compiling runs BEGIN-time code (BEGIN, use, constant): its output
        # is swallowed, so it does not garble the line being edited.

        # Spans whose first word is a keyword
        my constant IRAK-KEYWORD-NODES = <
          statement-control statement-prefix scope-declarator
          routine-declarator package-declarator multi-declarator
          statement-mod-cond statement-mod-loop sym
        >.Set;

        my class IrakSink is IO::Handle {
            submethod TWEAK { self.encoding: 'utf8' }
            method WRITE(|) { True }
            method opened(--> True) { }
            method t(--> False) { }
        }

        # Parse $code as the next submission would be: the Match, or the
        # exception that stopped the parse.
        method !irak-parse(Str:D $code) is raw {
            CATCH { default { return $_ } }
            CONTROL { when CX::Warn { .resume } }
            my $*OUT = IrakSink.new;
            my $*ERR = IrakSink.new;
            my $*GRAMMAR;
            my %adverbs = :target<parse>, :compunit_ok, :no-worries;
            if nqp::isconcrete($!save_ctx) {
                %adverbs<outer_ctx> := $!save_ctx;
                %adverbs<language_version> :=
                  Rakudo::Internals.LANGUAGE-VERSION-OF-CONTEXT($!save_ctx);
            }
            %adverbs<grammar> := $!grammar unless nqp::isnull($!grammar);
            %adverbs<actions> := $!actions unless nqp::isnull($!actions);
            $!compiler.compile($code, |%adverbs)
        }

        method !irak-keywords() {
            my $grammar := nqp::isnull($!grammar)
              ?? $!compiler.parsegrammar
              !! $!grammar;
            nqp::can($grammar, 'rak-keywords') ?? $grammar.rak-keywords !! {}
        }

        # Where the variable $name the parse stopped at ($pos) starts.
        sub irak-variable-start(Str:D $text, Str:D $name, $pos --> Int) {
            my int $at = ($pos // $text.chars) min $text.chars;
            $at = $at - $name.chars;
            while $at >= 0 {
                my $start := $text.rindex($name, $at);
                return Int unless $start.defined;
                return $start
                  unless $text.substr($start + $name.chars, 2)
                    ~~ /^ [ \w | <[-']> <.alpha> ] /;
                $at = $start - 1;
            }
            Int
        }

        sub irak-occurrences(Str:D $text, Str:D $name) {
            gather {
                my int $at;
                loop {
                    my $start := $text.index($name, $at);
                    last unless $start.defined;
                    take $start
                      unless $text.substr($start + $name.chars, 2)
                        ~~ /^ [ \w | <[-']> <.alpha> ] /;
                    $at = $start + $name.chars;
                }
            }
        }

        # The named children of a Match, and its positional ones: the
        # operands of a list infix (`,`, rak juxtaposition), keyed ''.
        # Sorted, with OPER last: an operator's Match is often also under a
        # more specific key (postcircumfix), which then names it.
        sub irak-match-children(Mu $match) {
            my @children;
            for $match.list -> Mu $child {
                @children.push: '' => $child
                  if nqp::can($child, 'from') && $child.to > $child.from;
            }
            for $match.hash.sort({ .key eq 'OPER', .key }) {
                my $key = .key;
                my Mu $value := .value;
                for nqp::istype($value, Positional) ?? $value.list !! ($value,) -> Mu $child {
                    @children.push: $key => $child
                      if nqp::can($child, 'from') && $child.to > $child.from;
                }
            }
            @children
        }

        # A redirection target is always a path.
        my constant IRAK-PATH-NODES = Map.new: (
          'redir-naked-filename', 1, 'redir-quoted-filename', 1,
          'redir-dquoted-filename', 1, 'redir-url', 1,
        );

        # A command argument is a path when it reads as one: absolute, from
        # home, `.`, `..`, or with a `/` in it. `data.txt` could be anything.
        sub irak-path-like(Str:D $word --> Bool:D) {
            so $word eq '.' | '..' | '~' || $word.starts-with('~/') || $word.contains('/')
        }

        # The spans of the words of a parsed submission, from its Match.
        sub irak-match-spans(Mu $root, Str:D $text, $keywords) {
            my @spans;
            my sub keywords-between(int $from, int $to, @skip) {
                for $text.substr($from, $to - $from).match(
                  / <.alpha> [ \w | <[-']> <.alpha> ]* /, :g) -> $word {
                    my int $start = $from + $word.from;
                    next if $start && $text.substr($start - 1, 1) ~~ / <[\w$@%&.^*!?:'-]> /;
                    next if @skip.first({ .value.from <= $start < .value.to });
                    @spans.push: ($start, $start + $word.chars, 'keyword')
                      if $keywords{~$word}:exists;
                }
            }
            # The Match tree has cycles: a signature's param-sep holds
            # itself. Each node is walked once.
            my %seen;
            my sub walk(Mu $node, Str:D $key, Str:D $parent) {
                return if %seen{nqp::objectid($node)}++;
                my @children = irak-match-children($node);
                my Mu $made := $node.made;
                my $name := nqp::isconcrete($made) ?? $made.^name !! '';
                if $key eq 'rak-command' {
                    with @children.first(*.key eq 'identifier' | 'path' | 'abs') {
                        @spans.push: ($node.from, .value.to, irak-command-class($made));
                    }
                }
                elsif $key eq 'identifier' && $parent eq 'RakuAST::QuotedString' {
                    @spans.push: ($node.from, $node.to, 'naked-string');
                }
                # a quoted string, a word list (`<a b>`), a regex: whole, as
                # the tree has no node inside an interpolating string
                elsif $key eq 'quote'
                  || $key eq 'circumfix' && $name eq 'RakuAST::QuotedString' {
                    @spans.push: ($node.from, $node.to, 'string');
                    return;
                }
                elsif $key eq 'number' {
                    @spans.push: ($node.from, $node.to, 'number');
                    return;
                }
                elsif $key eq 'longname' && $parent.starts-with('RakuAST::Call::Name') {
                    @spans.push: ($node.from, $node.to, 'routine');
                }
                elsif $key eq 'variable' | 'redir-var-filename'
                  # not a contextualizer, `$(…)` or `~(…)`
                  && $text.substr($node.from, $node.to - $node.from) !~~ /^ <[$@%&~#]> '(' / {
                    @spans.push: ($node.from, $node.to, 'variable');
                    return;
                }
                elsif $key eq 'rak-arg' && @children.first(*.key eq 'rak-tilde') {
                    @spans.push: ($node.from, $node.to, 'path');    # `~/…`, `~name/…`
                    return;
                }
                elsif IRAK-PATH-NODES{$key} {
                    @spans.push: ($node.from, $node.to, 'path');
                    return;
                }
                elsif $key eq 'literal'
                  && irak-path-like($text.substr($node.from, $node.to - $node.from)) {
                    @spans.push: ($node.from, $node.to, 'path');
                }
                keywords-between($node.from, $node.to, @children)
                  if IRAK-KEYWORD-NODES{$key};
                walk(.value, .key, $name) for @children;
            }
            walk($root, '', '');
            @spans
        }

        # The class of a command word, from the call its command compiles
        # to (rak-command-ast in src/Rak/Actions.nqp): `builtin` for irak's
        # own (ls, cd, type, the topical builtins), `routine` for a rak
        # routine (a topical user routine, an alias to a routine),
        # `command` for an external program, or an alias to one.
        sub irak-command-class(Mu $made --> Str:D) {
            my Mu $call := $made;
            return 'command' unless nqp::isconcrete($call) && nqp::istype($call, RakuAST::Call::Name);
            my $name = try $call.name.canonicalize;
            if $name eq 'RAK-COUNT' {
                $call := try $call.args.args[1];
                return 'command' unless nqp::isconcrete($call) && nqp::istype($call, RakuAST::Call::Name);
                $name = try $call.name.canonicalize;
            }
            return 'command' unless $name.defined;
            given $name {
                when 'RAK-RUN-COMMAND' | 'RAK-LS-REDIRECTED' { 'command' }
                when 'RAK-CD' | 'RAK-LS' | 'RAK-TYPE'        { 'builtin' }
                when 'RAK-TOPICAL-CALL' {
                    my $f = try $call.args.args[0].name;
                    $f.defined && $f.starts-with('&RAK-BUILTIN-') ?? 'builtin' !! 'routine'
                }
                default { 'routine' }
            }
        }

        # When the parse fails, words can only be told apart from keywords.
        sub irak-keyword-spans(Str:D $text, $keywords) {
            gather for $text.match(/ <.alpha> [ \w | <[-']> <.alpha> ]* /, :g) -> $word {
                next if $word.from && $text.substr($word.from - 1, 1) ~~ / <[\w$@%&.^*!?:'-]> /;
                take ($word.from, $word.to, 'keyword') if $keywords{~$word}:exists;
            }
        }

        method irak-sgr(--> Map:D) { %irak-sgr.Map }

        # Highlighting rak code in documentation: the terminal cheat sheet
        # and the help cards (rak-plans/features/highlight.md). The codes
        # are the built-in ones unless %sgr is given.

        # The examples leave out `my`, so an undeclared variable is shown
        # as a variable, not flagged.
        sub irak-doc-class(Str:D $class --> Str:D) { $class eq 'undeclared' ?? 'variable' !! $class }

        # Where a comment starts on a line: a `#` that is not a rak `#`
        # sigil (one followed by a letter), outside a quoted string.
        sub irak-doc-comment-start(Str:D $line --> Int) {
            my $quote = '';
            for $line.comb.kv -> $i, $c {
                if $quote { $quote = '' if $c eq $quote; next }
                if $c eq '"' | "'" { $quote = $c; next }
                next unless $c eq '#';
                next if $i && $line.substr($i - 1, 1) ~~ /\S/;
                next if $line.substr($i + 1, 1) ~~ /<.alpha>/;
                return $i;
            }
            Int
        }

        # A line with a `;` after its code, unless it ends with a comma.
        sub irak-doc-terminated(Str:D $line --> Str:D) {
            my $end  = irak-doc-comment-start($line) // $line.chars;
            my $code = $line.substr(0, $end);
            $code ~~ / [ ',' | ';' ] \s* $ / || $code !~~ /\S/
              ?? $line
              !! $code ~ ';' ~ $line.substr($end)
        }

        # The analysis of $code, which follows $context (lines already
        # analyzed, for their declarations): its spans, offsets in $code,
        # or Nil when it does not parse.
        method !irak-doc-analyze(Str:D $code, Str:D $context = '') {
            my $joint = $context ?? "\n" !! '';
            my %fb = self.irak-feedback($context ~ $joint ~ $code, :!declare);
            return Nil unless %fb<parsed>;
            my $skip = $context.chars + $joint.chars;
            %fb<spans>.grep({ .<from> >= $skip })
              .map({ %( from => .<from> - $skip, to => .<to> - $skip,
                        class => irak-doc-class(.<class>) ) }).List
        }

        # The spans of a block of code. A block often gathers one-line
        # examples with no `;` between them, so it is analyzed as written,
        # then with a `;` after each line, then line by line, each line
        # after the lines before it that parsed.
        method irak-doc-spans(Str:D $text) {
            with self!irak-doc-analyze($text) { return $_ }
            my @lines = $text.split("\n");
            my @shift;            # where each line starts, in $text and with `;`
            my ($at, $at-t) = 0, 0;
            for @lines -> $line {
                @shift.push: (+$at, +$at-t);
                $at   += $line.chars + 1;
                $at-t += irak-doc-terminated($line).chars + 1;
            }
            with self!irak-doc-analyze(@lines.map(&irak-doc-terminated).join("\n")) -> @spans {
                # A span keeps its offset within its line: the `;` comes after it.
                return @spans.map(-> %s {
                    my $i = @shift.first({ .[1] <= %s<from> }, :end, :k);
                    my $d = @shift[$i][1] - @shift[$i][0];
                    %( from => %s<from> - $d, to => %s<to> - $d, class => %s<class> )
                }).List;
            }
            my @spans;
            my $context = '';
            for @lines.kv -> $i, $line {
                # A line that clashes with the ones before it (a `sub`
                # declared again) is analyzed alone.
                with self!irak-doc-analyze($line, $context) // self!irak-doc-analyze($line) {
                    @spans.append: .map({ %( from => .<from> + @shift[$i][0],
                                             to   => .<to>   + @shift[$i][0],
                                             class => .<class> ) });
                    $context ~= ($context ?? "\n" !! '') ~ irak-doc-terminated($line);
                }
            }
            @spans
        }

        # A text with its spans, a line at a time, comments in the comment
        # class.
        method irak-doc-paint(Str:D $text, @spans, :%sgr = %irak-sgr --> Seq) {
            my $offset = 0;
            gather for $text.split("\n") -> $line {
                my $end      = $offset + $line.chars;
                my $comment  = irak-doc-comment-start($line);
                my $code-end = $comment.defined ?? $offset + $comment !! $end;
                my $out = '';
                my $pos = $offset;
                for @spans.grep({ .<from> >= $offset && .<to> <= $code-end }).sort(*.<from>) {
                    next if .<from> < $pos;
                    $out ~= $text.substr($pos, .<from> - $pos)
                          ~ %sgr{.<class>} ~ $text.substr(.<from>, .<to> - .<from>) ~ "\e[0m";
                    $pos = .<to>;
                }
                $out ~= $text.substr($pos, $code-end - $pos);
                $out ~= %sgr<comment> ~ $line.substr($comment) ~ "\e[0m" if $comment.defined;
                take $out;
                $offset = $end + 1;
            }
        }

        # A help card (REPL::Help) with its code highlighted as the input
        # field is. A card shows code in indented columns, two spaces or
        # more apart: "  @a | sort   a variable starts it". Each cell is
        # highlighted when it parses as more than naked strings and
        # keywords, so a cell of prose ("a list, with keys") or a
        # placeholder (`name args`) stays plain, and so does a lone sigil.
        # A card is painted once per session (each cell is a parse).
        method irak-help-paint(Str:D $text, :%sgr = self.irak-highlight --> Str:D) {
            return $text if %*ENV<NO_COLOR>;
            state %painted;
            %painted{$text} //= $text.split("\n").map(-> $line {
                $line ~~ /^ '  ' \S/
                  ?? $line.split(/ \s ** 2..* /, :v).map(-> $cell {
                         $cell ~~ /\S/ ?? self!irak-help-cell(~$cell, %sgr) !! ~$cell
                     }).join
                  !! $line
            }).join("\n")
        }

        method !irak-help-cell(Str:D $code, %sgr --> Str:D) {
            return $code unless $code ~~ /<.alnum>/;
            my @spans = (try self!irak-doc-analyze($code)) // ();
            @spans = @spans.grep({
                .<class> ne 'naked-string'
                  || $code.substr(.<from>, .<to> - .<from>) !~~ /^ <:Lu>+ $/
            });
            @spans.first(*.<class> ne 'naked-string' | 'keyword')
              ?? self.irak-doc-paint($code, @spans, :%sgr).join
              !! $code
        }

        # Inline code: a phrase (code with a space, such as `ls -l`) is
        # highlighted when it parses and reads as more than naked strings;
        # anything else is bold. Out of context, a lone word would mislead
        # (`NO_COLOR` would be a naked string), and so would a placeholder
        # (`name args`, `{ block }`). An all-caps word (`STMT`, `LVALUE`) is
        # a placeholder, not a naked string. With :statement, the code is a
        # whole statement, as in an example, so a lone word is read as one.
        # $resume follows each reset (the bold of the text around).
        method irak-doc-inline(Str:D $code, :%sgr = %irak-sgr, Str:D :$resume = '',
                               Bool:D :$statement = False --> Str:D) {
            if $statement || $code ~~ /\s/ {
                with self!irak-doc-analyze($code) -> @all {
                    my @spans = @all.grep({
                        .<class> ne 'naked-string'
                          || $code.substr(.<from>, .<to> - .<from>) !~~ /^ <:Lu>+ $/
                    });
                    return self.irak-doc-paint($code, @spans, :%sgr).join ~ $resume
                      if @spans.first(*.<class> ne 'naked-string');
                }
            }
            # A lone word that can only be a variable, or only a path.
            return %sgr<variable> ~ $code ~ "\e[0m" ~ $resume
              if $code ~~ /^ <[$@%&]> <[*?!.^]>? [ <.alpha> <[\w-]>* | <[_/!]> ] $/;
            return %sgr<path> ~ $code ~ "\e[0m" ~ $resume
              if $code ~~ /^ [ '/' | './' | '../' | '~/' ] <[\w.\-]> \S* $/;
            "\e[1m" ~ $code ~ "\e[0m" ~ $resume
        }

        # With :!declare, the text is only colored, never rewritten (the
        # highlighted cheat sheet shows its examples as written).
        method irak-feedback(Str() $submission, Int() :$from = 0, Bool:D :$declare = True,
                             Bool:D :$nested = False --> Map:D) {
            my str $text = $submission;
            my @hidden;          # undeclared, declared only for the analysis
            my Mu $match := Nil;
            my Mu $tentative := Nil;   # the rules open at the error
            my Bool $incomplete = False;
            my int $prefix;
            my $error;           # why it does not parse, unless incomplete

            # `my` goes before the first occurrence of an undeclared variable,
            # wherever it can stand. Whether it can is found by trying: the
            # insertion is undone (and the variable only hidden) when the
            # next round fails on something else than another undeclared
            # variable, or when the variable is still undeclared, as in a
            # string ("my $x" is then just text).
            my $tried;           # the last insertion: name, text before it
            # Each round declares, inserts or undoes for one variable, so the
            # rounds are bounded.
            for ^(2 * $text.comb(/<[$@%~#]>/).elems + 2) {
                my $declarations = @hidden.map({ "my $_;" }).join;
                $prefix = $declarations.chars;
                my $code = $declarations ~ $text ~ "\n";
                # the grammar fills it at the first error
                $tentative := nqp::hash();
                my Mu $result;
                {
                    my $*TENTATIVE-PARSE := nqp::decont($tentative);
                    $result := self!irak-parse($code);
                }
                unless nqp::istype($result, Exception) {
                    $match := $result;
                    last;
                }
                my $undeclared = $result ~~ X::Undeclared
                  && $result.symbol ~~ /^ <[$@%~#]> <.alpha> /;
                if $tried && (!$undeclared || $result.symbol eq $tried<name>) {
                    $text = $tried<text>;
                    @hidden.push: $tried<name>;
                    $tried = Nil;
                    next;
                }
                $tried = Nil;
                if $undeclared && !@hidden.grep(* eq $result.symbol) {
                    my $name  = $result.symbol;
                    my $start = irak-variable-start($text, $name,
                      $result.pos.defined ?? $result.pos - $prefix !! Nil);
                    if $declare && $start.defined && $start >= $from && !$result.suggestions {
                        $tried = { :$name, :$text };
                        $text = $text.substr(0, $start) ~ 'my ' ~ $text.substr($start);
                    }
                    else {
                        @hidden.push: $name;
                    }
                    next;
                }
                $incomplete = $!multi-line-enabled && wants-more-input($result, $code);
                $error = $result unless $incomplete;
                last;
            }

            # The grammar's tentative parse as Raku data: a Map of pos and
            # nodes, each node a Map of name, from and children (Pairs of a
            # name and a Match). Done here: passed to a sub, the VM hash
            # would become a Raku Hash.
            my $tentative-map;
            if !nqp::isconcrete($match) && nqp::isconcrete($tentative)
              && nqp::existskey($tentative, 'nodes') {
                my Mu $nodes := nqp::atkey($tentative, 'nodes');
                my @nodes;
                for ^nqp::elems($nodes) -> $i {
                    my Mu $node := nqp::atpos($nodes, $i);
                    my Mu $children := nqp::atkey($node, 'children');
                    my @children;
                    for ^nqp::elems($children) -> $j {
                        my Mu $pair := nqp::atpos($children, $j);
                        @children.push: nqp::atpos($pair, 0) => nqp::atpos($pair, 1);
                    }
                    @nodes.push: Map.new: (:name(nqp::atkey($node, 'name')),
                      :from(nqp::atkey($node, 'from')), :children(@children.List));
                }
                $tentative-map = Map.new: (:pos(nqp::atkey($tentative, 'pos')), :nodes(@nodes.List));
            }

            my $keywords := self!irak-keywords;
            my @spans = nqp::isconcrete($match)
              ?? irak-match-spans($match, $prefix ?? ' ' x $prefix ~ $text !! $text, $keywords)
                   .map({ (.[0] - $prefix, .[1] - $prefix, .[2]) }).grep(*.[0] >= 0)
              !! irak-keyword-spans($text, $keywords);
            @spans.append: self!irak-comment-spans($text, @spans) if nqp::isconcrete($match);
            for @hidden -> $name {
                for irak-occurrences($text, $name) -> $at {
                    # undeclared, rather than variable
                    @spans = @spans.grep({ !(.[0] == $at && .[2] eq 'variable') });
                    @spans.push: ($at, $at + $name.chars, 'undeclared');
                }
            }

            Map.new: (
              :$text,
              :spans(@spans.unique(:as(*.join(','))).sort(*.[0]).map({
                  Map.new: (:from(.[0]), :to(.[1]), :class(.[2]))
              }).List),
              :$incomplete,
              :parsed(so nqp::isconcrete($match)),
              :stages(nqp::isconcrete($match)
                ?? self!irak-stages($match, $prefix, :$nested)
                !! irak-text-stages($text)),
              :error($error.defined ?? irak-error($error, $prefix) !! Nil),
              :match(nqp::isconcrete($match) ?? $match !! Nil),
              :tentative(!nqp::isconcrete($match) && nqp::isconcrete($tentative)
                && nqp::existskey($tentative, 'nodes') ?? $tentative-map !! Nil),
              :$prefix,
            )
        }

        # The parse error as a line, and where in the text it is (or Nil).
        sub irak-error($e, int $prefix --> Map:D) {
            my $x = $e ~~ X::Comp::Group ?? ($e.sorrows.head // $e.panic // $e) !! $e;
            my $message = (try $x.message) // ~$x;
            $message = $message.subst(/^ '===SORRY!===' \N* \n /, '').lines.head // '';
            my $pos = try $x.pos;
            Map.new: (:$message, :pos($pos.defined ?? (($pos - $prefix) max 0) !! Nil))
        }

        # irak feedback, the stages line (rak-plans/features/irak-feedback.md):
        # the pipeline stages of each statement of the parse, as Maps of from,
        # to (offsets in the text), syntax (shell or plain), in and out
        # (bytes, lines, values, a format, table or ?; in is '' for a stage
        # that reads nothing). A statement that is no pipeline is one stage;
        # with :nested, it is none, and the pipelines inside it (in parens, in
        # its blocks) give theirs, as TEM's counts want.
        method !irak-stages(Mu $root, int $prefix, Bool:D :$nested = False --> List:D) {
            my @stages;
            my %seen;
            my sub stage(Mu $node, Str:D $key, Bool:D $first) {
                my @children = irak-match-children($node);
                my $text = $node.Str.trim-trailing;
                my ($syntax, $in, $out) = 'plain', ($first ?? '' !! 'values'), '?';
                if $key eq 'load' {
                    ($syntax, $in, $out) = 'shell', '', 'values';
                }
                elsif $key eq 'rak-command' {
                    ($syntax, $in, $out) = 'shell', |self!irak-command-io($text.words.head // '', $first);
                }
                elsif $key eq 'rak-stage' {
                    with @children.first(*.key eq 'rak-command') {
                        return stage(.value, 'rak-command', $first);
                    }
                    if $text ~~ /^ 'from-' (\w+) / {
                        ($syntax, $in, $out) = 'shell', ~$0, 'values';
                    }
                    elsif $text ~~ /^ 'to-' (\w+) / {
                        ($syntax, $in, $out) = 'shell', 'values', ~$0 eq 'text' ?? 'lines' !! ~$0;
                    }
                    elsif $text eq '.' {
                        ($syntax, $in, $out) = 'shell', 'values', 'json';
                    }
                }
                @stages.push: Map.new: (:from($node.from - $prefix), :to($node.from - $prefix + $text.chars),
                  :$syntax, :$in, :$out);
            }
            my sub walk(Mu $node, Str:D $key) {
                return if %seen{nqp::objectid($node)}++;
                my @children = irak-match-children($node);
                if $key eq 'rak-pipeline' {
                    my $first = True;
                    for @children.grep(*.key eq 'load' | 'rak-command' | 'first' | 'rak-stage')
                                 .sort(*.value.from) {
                        stage(.value, .key, $first);
                        $first = False;
                    }
                    return;
                }
                if $key eq 'statement' {
                    my $start = $node.from + ($node.Str ~~ /^ \s* /).chars;
                    with @children.first({ .key eq 'rak-command' && .value.from == $start }) {
                        stage(.value, 'rak-command', True);
                        return;
                    }
                    unless $nested || @children.first(*.key eq 'rak-pipeline') {
                        # a plain statement; its blocks are not stages
                        stage($node, 'statement', True) if $node.Str.trim;
                        return;
                    }
                }
                walk(.value, .key) for @children;
            }
            walk($root, '');
            # where an external command meets a rak stage, bytes become lines
            for 1 ..^ @stages -> $i {
                if @stages[$i - 1]<out> eq 'bytes' && @stages[$i]<in> eq 'values' {
                    @stages[$i] = Map.new: (|@stages[$i], :in<lines>);
                }
            }
            @stages.grep(*<from> >= 0).sort(*<from>).List
        }

        # What a command stage named $word reads and outputs: an external
        # command bytes, a rak one values.
        method !irak-command-io(Str:D $word, Bool:D $first --> List:D) {
            my $kind = self.irak-command-kind($word)<kind>;
            $kind eq 'external'
              ?? (($first ?? '' !! 'bytes'), 'bytes')
              !! (($first ?? '' !! 'values'), $word eq 'ls' ?? 'table' !! '?')
        }

        # When the submission does not parse: its stages as its spaced pipes
        # cut them, outside quotes and brackets, each in plain syntax unless
        # it starts with a command.
        sub irak-text-stages(Str:D $text --> List:D) {
            my @stages;
            my int $start = 0;
            my int $depth = 0;
            my $quote = '';
            my int $i = 0;
            my int $n = $text.chars;
            my sub close-stage(int $to) {
                my $piece = $text.substr($start, $to - $start);
                my $lead  = ($piece ~~ /^ \s* /).chars;
                my $body  = $piece.trim;
                if $body {
                    my $word = ($body ~~ /^ '^'? (<[\w\-./~]>+) /) ?? ~$0 !! '';
                    my $shell = $body.starts-with('^') || $word && irak-is-command($word);
                    @stages.push: Map.new: (:from($start + $lead), :to($start + $lead + $body.chars),
                      :syntax($shell ?? 'shell' !! 'plain'), :in(@stages ?? '?' !! ''), :out<?>);
                }
            }
            while $i < $n {
                my $c = $text.substr($i, 1);
                if $quote { $quote = '' if $c eq $quote }
                elsif $c eq "'" | '"' { $quote = $c }
                elsif $c eq '(' | '[' | '{' { $depth++ }
                elsif $c eq ')' | ']' | '}' { $depth-- if $depth }
                elsif $depth == 0 && $c eq ';' | "\n" {
                    close-stage($i); $start = $i + 1;
                }
                elsif $depth == 0 && $c eq '|' && $i && $text.substr($i - 1, 1) ~~ /\s/ {
                    my $len = $text.substr($i + 1, 1) eq '-' ?? 2 !! 1;
                    if $i + $len >= $n || $text.substr($i + $len, 1) ~~ /\s/ {
                        close-stage($i); $start = $i + $len; $i += $len - 1;
                    }
                }
                $i++;
            }
            close-stage($n);
            @stages.List
        }

        # What a word in command position names: kind (alias, routine,
        # builtin, external or unknown) and what it resolves to.
        method irak-command-kind(Str:D $word --> Map:D) {
            if $word.starts-with('^') {
                my $path = irak-which($word.substr(1));
                return Map.new: (:kind($path ?? 'external' !! 'unknown'), :what($path // $word.substr(1)));
            }
            with self!irak-lexical("RAK-ALIAS $word") {
                return Map.new: (:kind<alias>, :what(.Str.split("\0").head));
            }
            return Map.new: (:kind<builtin>, :what($word))
              if $word eq any(<ls cd type>) || (CORE::{"&RAK-BUILTIN-$word"}:exists);
            return Map.new: (:kind<routine>, :what($word))
              if self!irak-lexical("&$word").defined;
            my $path = irak-which($word);
            Map.new: (:kind($path ?? 'external' !! 'unknown'), :what($path // $word))
        }

        # The value of the lexical $name the session sees, or Nil.
        method !irak-lexical(Str:D $name) {
            my $ctx := $!save_ctx;
            until nqp::isnull($ctx) || nqp::not_i(nqp::isconcrete($ctx)) {
                my $pad := nqp::ctxlexpad($ctx);
                return nqp::atkey($pad, $name) if nqp::existskey($pad, $name);
                $ctx := nqp::ctxouterskipthunks($ctx);
            }
            CORE::{$name}:exists ?? CORE::{$name} !! Nil
        }

        # The first executable called $name on $PATH, or Nil.
        sub irak-which(Str:D $name) {
            return ($name.IO.e && !$name.IO.d ?? $name.IO.absolute !! Nil) if $name.contains('/');
            my $found = (%*ENV<PATH> // '').split(':').map({ ($_ || '.').IO.add($name) })
              .first({ .e && !.d });
            $found ?? $found.absolute !! Nil
        }

        # irak feedback, the expr line: what the token at $pos of the
        # feedback %f is, and what it resolves to; the parse error once the
        # cursor is at or past it; '' otherwise.
        method irak-expr(%f, Int:D $pos --> Str:D) {
            my $text = %f<text>;
            my $span = %f<spans>.first({ .<from> <= $pos < .<to> })
                    // %f<spans>.first({ .<to> == $pos });
            with $span {
                my $word = $text.substr(.<from>, .<to> - .<from>);
                given .<class> {
                    when 'command' | 'builtin' {
                        my %k = self.irak-command-kind($word.words.head // $word);
                        return do given %k<kind> {
                            when 'alias'    { "alias {$word.words.head} → %k<what>" }
                            when 'external' { "external command %k<what>" }
                            when 'unknown'  { "command %k<what>, not found" }
                            default         { "%k<kind> %k<what>" }
                        }
                    }
                    when 'routine' {
                        return "routine $word" ~ (CORE::{"&$word"}:exists ?? ' (core)' !! '');
                    }
                    when 'naked-string' { return "naked string \"$word\"" }
                    when 'string'  { return 'string' }
                    when 'number'  { return "number $word" ~ ((try $word.Numeric.^name) andthen ", $_" orelse '') }
                    when 'comment' { return 'comment' }
                    when 'variable' {
                        my $v := self!irak-lexical($word);
                        return "variable $word" ~ ($v.defined || nqp::isconcrete($v) ?? ", {$v.^name}" !! '');
                    }
                    when 'undeclared' { return "undeclared variable $word" }
                    when 'keyword'    { return "keyword $word" }
                    when 'path' {
                        my $p = $word ~~ /^ '~' ['/' | $] / ?? $*HOME ~ $word.substr(1) !! $word;
                        my $io = $p.IO;
                        return "path $word, " ~ ($io.d ?? 'a directory' !! $io.e ?? 'a file' !! 'not found');
                    }
                }
            }
            # an argument of a command
            with %f<stages>.first({ .<syntax> eq 'shell' && .<from> <= $pos <= .<to> }) -> %st {
                my $stage = $text.substr(%st<from>, %st<to> - %st<from>);
                for $stage.match(/ \S+ /, :g).skip -> $arg {
                    return "argument \"$arg\""
                      if %st<from> + $arg.from <= $pos <= %st<from> + $arg.to;
                }
            }
            with %f<error> -> %e {
                return "\c[WARNING SIGN] %e<message>"
                  if !%e<pos>.defined || $pos >= %e<pos> || $pos >= $text.trim-trailing.chars;
            }
            ''
        }

        # The cursor path of $text at $pos: the grammar rules of the parse's
        # nodes holding the cursor, innermost first. The parse is the
        # feedback's, so it never runs anything. When the input does not
        # parse, the path comes from the tentative parse: the rules still
        # open at the error, and the children they had finished
        # (docs/adr/0013-the-tentative-parse.md). Past the error, or when
        # the input would run code, the grammar's token rules alone are
        # tried at the cursor's token: a variable, or a pipe.
        method irak-cursor-path(Str:D $text, Int:D $pos --> List:D) {
            my %f = irak-runs-code($text) ?? Map.new !! self.irak-feedback($text, :!declare);
            self!irak-cursor-nodes(%f, $text, $pos)<nodes>.map(*[0]).List
        }

        # The help section to suggest for the cursor at $pos of $text
        # (REPL::Help.suggest): from the cursor path, and from the name of
        # the innermost command holding the cursor.
        method irak-help-suggest(Str:D $text, Int:D $pos) {
            my %f = irak-runs-code($text) ?? Map.new !! self.irak-feedback($text, :!declare);
            my @nodes = self!irak-cursor-nodes(%f, $text, $pos)<nodes>.list;
            my $node    = @nodes.first(*[0] eq 'rak-command');
            my $command = $node ?? $text.substr($node[1]).words.head // Str !! Str;
            REPL::Help.suggest(@nodes.map(*[0]).List, :$command)
        }

        # The cursor path of $text at $pos, given its feedback %f: nodes
        # (name, from, to) innermost first, offsets in $text, `to` undefined
        # for a rule still open at the error; and whether it reaches the
        # root, which the token rules alone do not.
        method !irak-cursor-nodes(%f, Str:D $text, Int:D $pos --> Map:D) {
            # the character under the cursor, else the one before it, but
            # not a blank
            my $at = ($pos, $pos - 1).first({ 0 <= $_ < $text.chars && $text.substr($_, 1) ~~ /\S/ });
            return Map.new: (:nodes(()), :rooted) without $at;
            my $prefix = %f<prefix> // 0;
            my &shift = -> ($name, $from, $to) {
                ($name, 0 max $from - $prefix, $to.defined ?? $to - $prefix !! Int)
            };
            my Mu $root := %f<match>;
            if nqp::isconcrete($root) {
                my @nodes = irak-match-nodes($root, $at + $prefix);
                return Map.new: (:nodes((|@nodes, ('comp-unit', $root.from, $root.to)).map(&shift).List), :rooted)
                  if @nodes;
            }
            with %f<tentative> -> $tentative {
                my @nodes = irak-tentative-nodes($tentative, $at + $prefix);
                return Map.new: (:nodes(@nodes.map(&shift).List), :rooted) if @nodes;
            }
            Map.new: (:nodes(self!irak-token-nodes($text, $at)), :!rooted)
        }

        # The cursor path in a tentative parse: the finished child holding
        # $pos, if one does, then the open rules around it, innermost first.
        # A finished child of a rule ends before the next open rule starts,
        # so the first child found is the innermost. Nothing past the error.
        sub irak-tentative-nodes(Map:D $tentative, Int:D $pos --> List:D) {
            return () if $pos > $tentative<pos>;
            my @open;
            for $tentative<nodes>.list -> %node {
                last if %node<from> > $pos;
                @open.unshift: (%node<name>, %node<from>, Int);
                for %node<children>.list -> $child {
                    my Mu $m := $child.value;
                    if $m.from <= $pos < $m.to {
                        my @nodes = irak-match-nodes($m, $pos);
                        @nodes.push: ($child.key, $m.from, $m.to) if $child.key;
                        return (|@nodes, |@open).List;
                    }
                }
            }
            @open.List
        }

        # The cursor path of the grammar's token rule that matches at the
        # cursor's token, from the start of the token: its own nodes, then
        # the rule. The rules read the dynamic variables a whole parse sets.
        my constant IRAK-TOKEN-RULES = <variable rak-pipe-sep>;
        method !irak-token-nodes(Str:D $text, Int:D $at --> List:D) {
            my $start = $at;
            loop {
                for IRAK-TOKEN-RULES -> $rule {
                    my Mu $m := self!irak-rule-at($rule, $text, $start);
                    if nqp::isconcrete($m) && $m.from <= $at < $m.to {
                        return (|irak-match-nodes($m, $at), ($rule, $m.from, $m.to)).List;
                    }
                }
                last if $start == 0 || $text.substr($start - 1, 1) ~~ /\s/;
                $start--;
            }
            ()
        }

        # The grammar's $rule matched alone at $pos of $text, with the
        # dynamic variables a whole parse would set; a type object when it
        # does not match.
        method !irak-rule-at(Str:D $rule, Str:D $text, Int:D $pos) is raw {
            my $grammar := nqp::isnull($!grammar) ?? $!compiler.parsegrammar !! $!grammar;
            my $*LEFTSIGIL = ''; my $*IN_DECL = ''; my $*IN-DECL = ''; my $*QSIGIL = '';
            my $*IN_META = ''; my $*VAR; my $*R; my $*LANG; my $*CU; my $*DEFAULT-RW;
            my $*IN_REGEX_ASSERTION = 0; my $*RAK-SEMANTICS = True;
            my Mu $m := try $grammar.parse($text, :$rule, :p($pos));
            $m
        }

        # The comments of a parsed text: the parse keeps no node for them,
        # so the grammar's comment rule is matched at each `#` that no
        # other span holds. The rule tells a comment from the `#` sigil.
        method !irak-comment-spans(Str:D $text, @spans --> List:D) {
            my @comments;
            my $i = 0;
            while ($i = $text.index('#', $i)).defined {
                my $at = $i;
                if @spans.first({ .[0] <= $at < .[1] }) {
                    $i++;
                    next;
                }
                my Mu $m := self!irak-rule-at('comment', $text, $at);
                if nqp::isconcrete($m) && $m.to > $at {
                    @comments.push: ($at, $m.to, 'comment');
                    $i = $m.to;
                }
                else {
                    $i++;
                }
            }
            @comments.List
        }

        # The nodes (name, from, to) from the deepest one holding $pos up to
        # $root, $root excluded. A search of the whole tree, as an infix
        # node spans only its operator.
        sub irak-match-nodes(Mu $root, Int:D $pos) {
            my %seen;
            my sub find(Mu $node, Str:D $key) {
                return Nil if %seen{nqp::objectid($node)}++;
                for irak-match-children($node) {
                    with find(.value, .key) -> @below {
                        return $key ?? (|@below, ($key, $node.from, $node.to)) !! @below;
                    }
                }
                $node.from <= $pos < $node.to
                  ?? ($key ?? (($key, $node.from, $node.to),) !! ())
                  !! Nil
            }
            (find($root, '') // ()).List
        }
        sub irak-match-path(Mu $root, Int:D $pos) { irak-match-nodes($root, $pos).map(*[0]).List }

        # The class of the text from $from to $to: the one class of the
        # spans covering all its non-blank characters, else Nil.
        sub irak-node-class(@spans, Str:D $text, $from, $to) {
            return Nil without $to;
            my $class;
            for $from ..^ ($to min $text.chars) -> $i {
                next if $text.substr($i, 1) ~~ /\s/;
                my $span = @spans.first({ .<from> <= $i < .<to> }) // return Nil;
                return Nil if $class.defined && $class ne $span<class>;
                $class = $span<class>;
            }
            $class
        }

        # irak feedback in TEM: the feedback of the input $buffer, and the
        # expr line for the cursor at $pos. Feedback never runs anything:
        # code that runs at compile time (BEGIN, use, …) is not parsed.
        # Whether parsing $text could run code, so feedback must not parse it.
        sub irak-runs-code(Str:D $text --> Bool:D) {
            so $text ~~ / <!after <[\w\-]>> [ BEGIN | CHECK | use | need | require
                          | constant | macro | EVAL ] <!before <[\w\-]>> /
        }

        method irak-tem-feedback(Str:D $buffer, Int:D $pos --> Map:D) {
            my %f = irak-runs-code($buffer)
              ?? Map.new: (:text($buffer), :spans(()), :stages(irak-text-stages($buffer)),
                           :error(Map.new: (:message('not parsed: it would run code'), :pos(Nil))))
              !! self.irak-feedback($buffer, :!declare);
            my %c = self!irak-cursor-nodes(%f, $buffer, $pos);
            my @path = %c<nodes>.reverse.map(-> ($name, $from, $to) {
                Map.new: (:$name, :class(irak-node-class(%f<spans>, $buffer, $from, $to)))
            });
            Map.new: (:stages(%f<stages>), :expr(self.irak-expr(%f, $pos)),
                      :path(@path.List), :rooted(%c<rooted>), :spans(%f<spans>))
        }

        # irak: what Enter does on the buffer $line, $before being the lines
        # of the submission already read (by default, those repl-loop has
        # read). True: finish the line as usual. Otherwise the feedback (see
        # irak-feedback) for the line alone: its text replaces the buffer,
        # which stays in the editor, colored by irak-colors. A second Enter
        # on that same text less than a second later finishes.
        has $!irak-enter-text;
        has $!irak-enter-time;
        has $!irak-colors;
        has Str $!irak-before = '';

        method irak-enter(Str() $line, Str() :$before = $!irak-before, :$now = now) {
            $!irak-colors = Nil;
            if $!irak-enter-time.defined && $line eq $!irak-enter-text
              && $now - $!irak-enter-time < 1 {
                $!irak-enter-time = Nil;
                return True;
            }
            $!irak-enter-time = Nil;
            return True if ($before ~ $line) ~~ /^ \s* $/
              || $before eq '' && $line ~~ /^ \s* '!'? '!' \d+ \s* $/;

            my $from = $before.chars;
            my %feedback = self.irak-feedback($before ~ $line, :$from);
            return True if %feedback<incomplete>;

            $!irak-enter-text = %feedback<text>.substr($from);
            $!irak-enter-time = $now;
            $!irak-colors = Map.new: (
              :text($!irak-enter-text),
              :spans(%feedback<spans>.grep(*<from> >= $from).map({
                  Map.new: (:from(.<from> - $from), :to(.<to> - $from), :class(.<class>))
              }).List),
            )
        }

        # irak: the feedback of the last Enter that did not finish (text and
        # spans), for the line editor to color its buffer while it holds
        # that text; Nil once a line is finished.
        method irak-colors() { $!irak-colors }

        # irak: the &on-finish callback of Terminal::LineEditor's prompt
        # (Enter), or Callable outside irak. An error in the analysis must
        # not lose the line: Enter then finishes as usual.
        method irak-on-finish() {
            return Callable unless irak();
            -> $buffer {
                my $enter = try self.irak-enter($buffer);
                $enter ~~ Map ?? $enter<text> !! True
            }
        }

        # irak topic: after a submission whose value is shown, $_ holds that
        # value, so the next submission can reach into it with a leading
        # dotty subscript. Assigns into the $_ the REPL's saved context sees.
        # The web log, @*IWEB: the requests a submission made, each with
        # the submission's number, source and value. It keeps the last 100,
        # or fewer when their JSON would exceed 10 MB.
        has @!iweb-size;
        method !log-web(Int:D $idx, Str:D $subm, Mu $output, $exception --> Nil) {
            my @taken = RAK-WEB-TAKE();
            return unless @taken;
            my $log := PROCESS::<@IWEB>;
            sub size(%e) {
                (try Rakudo::Internals::JSON.to-json(%e).encode.bytes) // %e.gist.encode.bytes
            }
            # the log was changed by hand: measure it again
            @!iweb-size = $log.map({ size($_) }) if @!iweb-size.elems != $log.elems;
            my $res := $exception.DEFINITE
              ?? $exception.message
              !! nqp::istype($output, Failure)
                ?? $output.exception.message
                !! (try Rakudo::Internals::RakFormat.format($output<>, :!color))
                     // $output.gist;
            for @taken -> %request {
                my %e = %request, :$idx, :$subm, :$res;
                $log.push: %e;
                @!iweb-size.push: size(%e);
            }
            while $log.elems > 100
              || ($log.elems > 1 && @!iweb-size.sum > 10_000_000) {
                $log.shift;
                @!iweb-size.shift;
            }
        }

        method !set-irak-topic(Mu $value --> Nil) {
            my $ctx := $!save_ctx;
            until nqp::isnull($ctx) || nqp::not_i(nqp::isconcrete($ctx)) {
                my $pad := nqp::ctxlexpad($ctx);
                if nqp::existskey($pad, '$_') {
                    my $topic := nqp::atkey($pad, '$_');
                    try $topic = $value;
                    return;
                }
                $ctx := nqp::ctxouterskipthunks($ctx);
            }
        }

        sub do-mixin($self, Str $module-name, $behavior, :@extra-modules,
                     Str :$fallback, Bool :$classlike) {
            my Bool $problem = False;
            try {
                CATCH {
                    when {
                        $_ ~~ X::CompUnit::UnsatisfiedDependency
                        and .specification.Str.contains: $module-name
                    } {
                        # ignore it
                    }
                    default {
                        say "I ran into a problem while trying to set up $module-name: $_";
                        if $fallback {
                            say "Falling back to $fallback (if present)";
                        }
                        $problem = True;
                    }
                }

                (require ::($_)) for @extra-modules;
                my $module = do require ::($module-name);
                my $who = $classlike ?? $module.WHO !! $module.WHO<EXPORT>.WHO<ALL>.WHO;
                my $new-self = $self but $behavior.^parameterize($who);
                $new-self.?init-line-editor();
                return ( $new-self, False );
            }

            ( Any, $problem )
        }

        sub mixin-readline($self, |c) {
            do-mixin($self, 'Readline', ReadlineBehavior, |c)
        }

        sub mixin-linenoise($self, |c) {
            do-mixin($self, 'Linenoise', LinenoiseBehavior, |c)
        }

        sub mixin-terminal-lineeditor($self, |c) {
            do-mixin($self, 'Terminal::LineEditor', TerminalLineEditorBehavior,
                     :extra-modules('Terminal::LineEditor::RawTerminalInput',),
                     :classlike, |c)
        }

        sub mixin-line-editor($self) {
            return $self but FallbackBehavior if  %*ENV<INSIDE_EMACS>;

            my %editor-to-mixin = (
                :Linenoise(&mixin-linenoise),
                :Readline(&mixin-readline),
                :LineEditor(&mixin-terminal-lineeditor),
                :none(-> $self { ( $self but FallbackBehavior, False ) }),
            );

            if %*ENV<RAKUDO_LINE_EDITOR> -> $line-editor {
                if !%editor-to-mixin{$line-editor} {
                    say "Unrecognized line editor '$line-editor'";
                    return $self but FallbackBehavior;
                }

                my $mixin = %editor-to-mixin{$line-editor};
                my ( $new-self, $problem ) = $mixin($self);
                return $new-self if $new-self;

                say "Could not find $line-editor module" unless $problem;
                return $self but FallbackBehavior;
            }

            # irak needs a line editor: Terminal::LineEditor first, since the
            # TAB / SHIFT-TAB navigation (rak-plans/features/irak.md) builds on it.
            if irak() {
                my ( $new-self, $problem ) = mixin-terminal-lineeditor($self, :fallback<Readline>);
                return $new-self if $new-self;
            }

            my ( $new-self, $problem ) = mixin-readline($self, :fallback<Linenoise>);
            return $new-self if $new-self;

            ( $new-self, $problem ) = mixin-linenoise($self, :fallback<LineEditor>);
            return $new-self if $new-self;

            ( $new-self, $problem ) = mixin-terminal-lineeditor($self);
            return $new-self if $new-self;

            if irak() {
                say "irak: no line editor, so no history or completion.\n"
                  ~ 'Install Terminal::LineEditor (`zef install --to=home Terminal::LineEditor`).'
                  ~ "\n"
                  unless %*ENV<_>:exists and %*ENV<_>.ends-with: 'rlwrap';
            }
            elsif $problem {
                say "Continuing without tab completions or line editor.\n";
                say 'You may want to consider installing `rlwrap` for simple line editor functionality.'
                  .naive-word-wrapper;
                say '';
            }
            elsif !Rakudo::Internals.IS-WIN
              && !( %*ENV<_>:exists and %*ENV<_>.ends-with: 'rlwrap' ) {
                say "No line editor found.\n";
                say 'You may want to exit first and `zef install Readline`, `zef install Linenoise`, or `zef install Terminal::LineEditor` or install `rlwrap` for a line editor before entering the REPL again.'
                  .naive-word-wrapper;
                say '';
            }

            $self but FallbackBehavior
        }

        method new(Mu \compiler, Mu \adverbs, $skip = %*ENV<RAKUDO_NO_VERSION>) {
            unless $skip {
                say irak()
                  ?? irak-banner()
                  !! compiler.version_string(
                       :shorten-versions,
                       :no-unicode(Rakudo::Internals.IS-WIN)
                     );
                say '';
            }

            my $multi-line-enabled = !%*ENV<RAKUDO_DISABLE_MULTILINE>;
            my $self = self.bless();
            $self.init(compiler, $multi-line-enabled);
            $self = mixin-line-editor($self);
            $self
        }

        method init(Mu \compiler, $multi-line-enabled --> Nil) {
            if compiler.repl-mode eq 'tty' && not $*IN.t {
                X::REPL::InvalidEnvironment.new(reason => "Unable to initialize REPL outside of a TTY").throw;
            }

            $!compiler := compiler;
            $!grammar  := nqp::null;
            $!actions  := nqp::null;
            $!multi-line-enabled = $multi-line-enabled;
            PROCESS::<$SCHEDULER>.uncaught_handler =  -> $exception {
                note "Uncaught exception on thread $*THREAD.id():\n" ~
                    $exception.gist.indent(4);
            }
        }

        method teardown {
            self.?teardown-line-editor;
        }

        # Calling this method is apparently being done by some ecosystem
        # modules, while this should really be considered an implementation
        # detail.  Keep the original state of the method for now, but
        # this should probably be DEPRECATED and/or given a properly
        # documented and tested API.
        method repl-eval($code, \exception, *%adverbs) {
            CATCH {
                when X::Syntax::Missing {
                    return $!need-more-input
                      if $!multi-line-enabled && .pos == $code.chars;
                    .throw;
                }

                when X::Comp::FailGoal {
                    return $!need-more-input
                      if $!multi-line-enabled && .pos == $code.chars;
                    .throw;
                }

                when X::ControlFlow::Return {
                    return $!control-not-allowed;
                }

                default {
                    exception = $_;
                    return;
                }
            }

            CONTROL {
                when CX::Emit | CX::Take { .rethrow; }
                when CX::Warn { .gist.say; .resume;  }
                return $!control-not-allowed;
            }

            self.compiler.eval($code, |%adverbs)
        }

        # Whether compiling $code died only because $code stops too early,
        # so that the REPL should read another line.
        sub wants-more-input(Exception:D $e, Str:D $code --> Bool:D) {
            if $e ~~ X::Syntax::Missing | X::Comp::FailGoal {
                return $e.pos == $code.chars;
            }
            if $e ~~ X::AdHoc {
                my str $message = $e.message;
                # Code that needs a heredoc while compiling dies the
                # same however much input follows.
                return $message eq 'Premature heredoc consumption' && $e !~~ X::Comp
                  || $message.starts-with('Ending delimiter ')
                  || $message.starts-with("Couldn't find terminator")
                  || $message.contains("is immediately followed by a combining codepoint");
            }
            False
        }

        method new-repl-eval($code, \exception, @*_, *%adverbs) {
            CATCH {
                when X::Syntax::Missing | X::Comp::FailGoal | X::AdHoc {
                    return $!need-more-input
                      if $!multi-line-enabled && wants-more-input($_, $code);
                    .throw;
                }

                when X::ControlFlow::Return {
                    return $!control-not-allowed;
                }

                default {
                    exception = $_;
                    return;
                }
            }

            CONTROL {
                when CX::Emit | CX::Take { .rethrow; }
                when CX::Warn { .gist.say; .resume;  }
                return $!control-not-allowed;
            }

            my $*GRAMMAR;
            %adverbs<grammar> := $!grammar unless nqp::isnull($!grammar);
            %adverbs<actions> := $!actions unless nqp::isnull($!actions);
            my $result := self.compiler.eval(
              $code.subst(/ '$*' \d+ /, { '@*_[' ~ $/.substr(2) ~ ']' }, :g),
              |%adverbs
            );

            # Grammar was changed, make sure we use changed one from now on
            if $*GRAMMAR -> $grammar {
                $!grammar := $grammar;
                $!actions := $grammar.actions;
            }

            $result
        }

        # irak: a pinned topic suffixes the prompt with `-`.
        method interactive_prompt($index) {
            "[$index] >{ '-' if $!irak-pinned } "
        }

        method get-effective-prompt($index, $code?) {
            my $prompt = %*ENV<PROMPT_INDICATOR>;
            if %*ENV<PROMPT_COMMAND> -> $cmd {
                try {
                    $prompt = self.compiler.eval($cmd, :outer_ctx($!save_ctx));
                    CATCH { default { } }
                }
            }
            if $code.defined && $code.chars {
                my $cont = %*ENV<PROMPT_MULTILINE_INDICATOR> // '* ';
                return $cont;
            }
            ($prompt // self.interactive_prompt($index)).Str
        }

        method repl-loop(:$no-exit, *%adverbs) {
            # irak points this at a REPL::Transcript::Tee below. It is
            # declared here, before any use of $*OUT in this method: declared
            # later, in a block around the loop, it made the CORE build run
            # out of memory. At top level $*OUT is only in PROCESS.
            my $*OUT = CALLERS::<$*OUT> // PROCESS::<$OUT>;
            # TEM records $*ERR too, for the same reason
            my $*ERR = CALLERS::<$*ERR> // PROCESS::<$ERR>;
            my int $stopped;     # did we press CTRL-c just now?
            my $previous-evals := IterationBuffer.new;  # previous values
            signal(SIGINT).tap: {
                # CTRL-c in the pager is the pager's
                if $!tem {
                    self!tem-interrupt unless IrakPage.paging;
                }
                elsif !IrakPage.paging {
                    exit if $stopped++;
                    say "Pressed CTRL-c, press CTRL-c again to exit";
                    print self.interactive_prompt($previous-evals.elems);
                }
            }

            say $no-exit
              ?? "Type 'exit' to leave"
              !! Rakudo::Internals.IS-WIN
                ?? "To exit type 'exit' or '^Z'"
                !! "To exit type 'exit' or '^D'";

            my $prompt;
            my $code;
            my $newcode;
            # irak: the topic prefix of the submission, `- ` (it leaves $_
            # alone) or `! ` (it sets $_ even while the topic is pinned).
            my Str $topic-prefix;
            sub strip-topic-prefix(--> Nil) {
                if $newcode.starts-with('- ') || $newcode.starts-with('! ') {
                    $topic-prefix = $newcode.substr(0, 2);
                    $newcode .= substr(2);
                }
            }
            # whether the submission's value becomes $_
            sub topic-moves(--> Bool) {
                $topic-prefix ne '- '
                  && (!$!irak-pinned || $topic-prefix eq '! ')
            }
            sub reset(--> Nil) {
                if $!tem && $code ~~ /\S/ {
                    my $entry = $topic-prefix ~ $code.chomp;
                    # the line editor's history: it saves it
                    $!tem.add-history($entry);
                }
                $code = '';
                $topic-prefix = '';
                $prompt = self.interactive_prompt($previous-evals.elems);
            }
            reset;

            if irak() {
                RAK-WEB-ON();
                PROCESS::<@IWEB> := [];
                self!irak-make-dirs;
                self!irak-highlight-init;
                self!irak-startup-file(%adverbs) unless %adverbs<no-init>;
                self!atuin-start;
                # a first session: the history examples, to start from
                self!irak-add-examples unless self.?irak-history;
            }

            $!osc133 = irak()
              && !%*ENV<RAKUDO_DISABLE_OSC133>
              && so(self.?osc133-capable)
              && $*IN.t && $*OUT.t;
            $!osc133-out := $*OUT<>;    # the handle, not the container
            $!osc133-output = False;
            # irak: $*OUT also writes into the transcript; $!osc133-out
            # stays the terminal.
            $*OUT = irak()
              ?? REPL::Transcript::Tee.new(:out($!osc133-out), :$!transcript)
              !! $!osc133-out;
            # irak: TEM, unless turned off; `tem` turns it on or off later
            self!tem-start if irak() && self!tem-wanted;

            REPL: loop {
                # Why doesn't the catch-default in repl-eval catch all?
                CATCH {
                    default {
                        self!osc133-output;
                        self!irak-say-error(self.irak-error-text(.gist));
                        self!osc133-done(1);
                        $!irak-failed = True;
                        reset
                    }
                }
                $!irak-before = $code;
                $!osc133-fresh = $code !~~ /\S/;
                $!tem-prompt = ~$prompt if $!tem && $!osc133-fresh;
                $newcode = $!tem
                  ?? self!tem-read($!osc133-fresh ?? Str !! $code)
                  !! do {
                    # the line editor draws on the terminal, unrecorded
                    my $*OUT = $!osc133-out;
                    self.repl-read(
                      $!osc133-fresh ?? self.irak-prompt(~$prompt) !! ~$prompt)
                };
                last if $no-exit and $newcode and $newcode eq 'exit';

                $stopped = 0;
                RAK-INTERRUPT(0) if irak();
                my $initial_out_position = $*OUT.tell;
                $!osc133-bytes = 0;
                my $status-before := RAK-STATUS();
                my $loaded-before := RAK-LOADED();

                # An undef $newcode implies ^D or similar
                if !$newcode.defined {
                    last;
                }

                # TEM: Ctrl-C dropped the submission being continued
                if $!tem && $!tem.take-cancelled {
                    $!transcript.finish(130);
                    $!irak-failed = True;
                    $code = '';
                    reset;
                    next;
                }

                # irak: a fresh line that is not blank starts a submission
                # in the transcript; a continuation line adds to it.
                if irak() {
                    $!osc133-fresh
                      ?? ($!transcript.start(:prompt(~$prompt), :source($newcode))
                            if $newcode ~~ /\S/)
                      !! $!tem
                        ?? $!transcript.revise($topic-prefix ~ $newcode)
                        !! $!transcript.continue($newcode);
                }

                # irak: a lone `-` on the line of a fresh submission is not
                # a submission: it pins the topic, or unpins it. A comment
                # may follow it, but `#` is also the native-int sigil, so the
                # comment's `#` comes before a space or the end: `- #n` is a
                # topic-keeping submission.
                if irak() && $code eq ''
                  && $newcode ~~ /^ \s* '-' [ \s+ '#' [ \s \N* ]? ]? \s* $/ {
                    $!irak-pinned = !$!irak-pinned;
                    self!osc133-output;
                    say "irak: topic { $!irak-pinned ?? 'pinned' !! 'unpinned' }";
                    self!osc133-done(0);
                    $prompt = self.interactive_prompt($previous-evals.elems);
                    next;
                }

                # irak: `tem` alone turns TEM on or off (see
                # rak-plans/features/tem.md); the transcript gives it the
                # session so far.
                if irak() && $code eq '' && $newcode ~~ /^ \s* 'tem' \s* $/ {
                    self!osc133-output;
                    if $!tem {
                        say "irak: TEM off";
                        self!osc133-done(0);
                        self!tem-stop;
                    }
                    elsif self!tem-can-start {
                        say "irak: TEM on";
                        self!osc133-done(0);
                        self!tem-start;
                    }
                    else {
                        say "irak: TEM needs a terminal and Terminal::LineEditor";
                        self!osc133-done(1);
                    }
                    $prompt = self.interactive_prompt($previous-evals.elems);
                    next;
                }

                # irak: `- ` or `! ` before a fresh submission is stripped;
                # it decides whether the value becomes the topic.
                strip-topic-prefix() if irak() && $code eq '';

                # irak directives, only when they are the whole line of a
                # fresh submission: `!n` re-runs submission n's source,
                # `!!n` sets $_ to submission n's value.
                # `!p` pages the last output again.
                if irak() && $code eq '' && $newcode ~~ /^ \s* '!p' \s* $/ {
                    self!osc133-output;
                    my int $status = 0;
                    if !IrakPage.command {
                        say "irak: paging is off";
                        $status = 1;
                    }
                    orwith $!irak-output {
                        $*OUT.t
                          ?? IrakPage.page(.key, .value, $*OUT)
                          !! print .key;
                    }
                    else {
                        say "irak: no output to page";
                        $status = 1;
                    }
                    $topic-prefix = '';
                    self!osc133-done($status);
                    next;
                }

                if irak() && $code eq ''
                  && $newcode ~~ /^ \s* ('!'?) '!' (\d+) \s* $/ {
                    my $n = +$1;
                    if $0.chars {
                        if $n < $previous-evals.elems {
                            self!set-irak-topic($previous-evals[$n]);
                            self!osc133-done(0);
                        }
                        else {
                            self!osc133-output;
                            say "irak: no value for submission $n";
                            self!osc133-done(1);
                        }
                        $topic-prefix = '';
                        next;
                    }
                    with %!irak-sources{$n} {
                        self!osc133-output;
                        say $_;
                        $newcode = $_;
                        strip-topic-prefix();
                        # The echo is not output of the re-run code.
                        $initial_out_position = $*OUT.tell;
                        $!osc133-bytes = 0;
                    }
                    else {
                        self!osc133-output;
                        say "irak: no submission $n";
                        $topic-prefix = '';
                        self!osc133-done(1);
                        next;
                    }
                }

                $code = '' if $!tem;    # TEM gives the whole input again
                $code = $code ~ $newcode ~ "\n";

                if $code ~~ /^ <.ws> $/ {
                    next;
                }

                my $*CTXSAVE := self;
                my $*MAIN_CTX;
                RAK-WEB-TAKE();    # requests of an aborted submission

                # irak holds what the submission prints, to page it.
                my $tty  := $*OUT;
                my $page := irak() && !$!tem
                  ?? IrakPage.for($!osc133-out, $!transcript) !! Nil;
                my $exception;
                # atuin's duration is the run time of the submission's code:
                # the last evaluation of a multi-line submission runs it.
                my int $eval-start = nqp::time();
                # TEM counts what each pipeline stage outputs, by its offset
                # in $code: the stages line under the running submission.
                if $!tem {
                    # the stages of its pipelines at any depth, for the counts
                    # placed in the source as the transcript has it, with
                    # its topic prefix; the counts go by the compiled offset
                    my $shift = ($topic-prefix // '').chars;
                    $!tem-stages = (irak-runs-code($code) ?? ()
                      !! (try self.irak-feedback($code, :!declare, :nested)<stages>) // ())
                      .map({ Map.new: (|$_, :key(.<from>), :from(.<from> + $shift), :to(.<to> + $shift)) })
                      .List;
                    RAK-STAGE-COUNTING(True);
                }
                my $output is default(Nil) = do {
                    # an escaping exception is reported on the terminal
                    CATCH { default { $page.end if $page; .rethrow } }
                    my $*OUT = $page // $tty;
                    self.new-repl-eval(
                      $code,
                      $exception,
                      $previous-evals.List,
                      :outer_ctx($!save_ctx),
                      # the revision of the saved context, not the compiler's
                      :language_version(
                        Rakudo::Internals.LANGUAGE-VERSION-OF-CONTEXT($!save_ctx)
                      ),
                      |%adverbs)
                }
                my int $eval-ns = nqp::time() - $eval-start;
                RAK-STAGE-COUNTING(False);
                $!tem-stages = ();

                if self.input-incomplete($output) {
                    .end with $page;
                    $prompt = '* ';
                    next;
                }

                # The submission is complete. C normally went out from
                # ctxsave, when its code started running; a compile error
                # never runs, so send C before showing it.
                self!osc133-output;

                if self.input-toplevel-control($output) {
                    .end with $page;
                    self!irak-say-error("Control flow commands not allowed in toplevel");
                    self!osc133-done(1);
                    $!irak-failed = True;
                    self!atuin-record($topic-prefix ~ $code.chomp, 1, $eval-ns);
                    reset;
                    next;
                }

                if $*MAIN_CTX {
                    $!save_ctx := $*MAIN_CTX;
                }

                # Hyper/Race may confuse the output checker, make sure
                # they've completed running before doing anything else
                $output.sink if nqp::istype($output,ParallelSequence);
                if irak() {
                    my $n = $previous-evals.elems;
                    %!irak-sources{$n} = $topic-prefix ~ $code.chomp;
                    %!irak-sources{$n - IRAK-KEEP}:delete;
                    self!log-web($n, %!irak-sources{$n}, $output, $exception);
                }

                # Print the result if:
                # - there wasn't some other output
                # - the result is an *unhandled* Failure
                # - print an exception if one had occured
                # irak pages long output, then shows errors in full.
                my $format;
                if $exception.DEFINITE {
                    .end with $page;
                    self.irak-print-error($exception);
                }
                elsif irak() && nqp::istype($output, Rakudo::Internals::RakProc) {
                    # a command's Proc prints nothing and leaves $_ alone
                }
                elsif irak() && nqp::istype($output, Rakudo::Internals::RakFormatted) {
                    # the formatter shows its JSON and leaves $_ alone
                    $format = 'JSON';
                    my $*OUT = $page // $tty;
                    $output.show;
                }
                elsif irak() && nqp::istype($output, Rakudo::Internals::RakTableText) {
                    # `table` shows its grid, fitted to the terminal
                    $format = 'table';
                    my $color = ?(try $tty.t);
                    my $*OUT = $page // $tty;
                    $output.show(:width($color ?? terminal-size()[1] !! Inf), :$color);
                }
                elsif irak() && $initial_out_position + $!osc133-bytes == $*OUT.tell
                  && !($page && $page.wrote)
                  && Rakudo::Internals::RakTable.is-table($output<>) {
                    # a table shows as a grid (rak-plans/features/tables.md)
                    $format = 'table';
                    $!transcript.value($output<>, :$format);
                    $!transcript.quiet: {
                        my $color = ?(try $tty.t);
                        my $*OUT = $page // $tty;
                        print Rakudo::Internals::RakTable.render($output<>,
                          :width($color ?? terminal-size()[1] !! Inf), :$color) ~ "\n";
                    }
                    $previous-evals.push: $output<>;
                    self!set-irak-topic($output<>) if topic-moves();
                }
                elsif irak() && $initial_out_position + $!osc133-bytes == $*OUT.tell
                  && !($page && $page.wrote)
                  && (my $value-text := Rakudo::Internals::RakTable.value-text($output<>)).defined {
                    # durations and dates as nushell shows them
                    $!transcript.value($output<>);
                    $!transcript.quiet: {
                        my $*OUT = $page // $tty;
                        say $value-text;
                    }
                    $previous-evals.push: $output<>;
                    self!set-irak-topic($output<>) if topic-moves();
                }
                elsif irak() && $initial_out_position + $!osc133-bytes == $*OUT.tell
                  && !($page && $page.wrote)
                  && nqp::not_i(nqp::eqaddr(RAK-LOADED(), $loaded-before))
                  && nqp::eqaddr($output<>, RAK-LOADED()) {
                    # a load of JSON shows it as the formatter does
                    $format = 'JSON';
                    $!transcript.value($output<>, :$format);
                    $!transcript.quiet: {
                        my $*OUT = $page // $tty;
                        print Rakudo::Internals::RakFormat.format(
                          $output<>, :color(?(try $*OUT.t))) ~ "\n";
                    }
                    $previous-evals.push: $output<>;
                    self!set-irak-topic($output<>) if topic-moves();
                }
                elsif nqp::istype($output, Failure) and not $output.handled {
                    .end with $page;
                    self.irak-print-error($output);
                    $previous-evals.push: $output<>;
                }
                elsif $initial_out_position + $!osc133-bytes == $*OUT.tell
                    && !($page && $page.wrote) {
                    $format = $output.^name;
                    $!transcript.value($output<>, :$format) if irak();
                    $!transcript.quiet: {
                        my $*OUT = $page // $tty;
                        self.repl-print($output);
                    }
                    $previous-evals.push: $output<>;
                    self!set-irak-topic($output<>)
                      if irak() && topic-moves()
                      && nqp::not_i(nqp::eqaddr($output<>, Nil));
                }
                with $page {
                    .end(:$format);
                    $!irak-output = .text => $format if .wrote;
                }

                # irak shows a non-zero exit status of the last command, dimmed:
                # 128 plus the signal for one a signal killed, as a shell does.
                my int $command-exit;
                my Bool $failed = so $exception.DEFINITE
                  || (nqp::istype($output, Failure) && !$output.handled);
                if irak() {
                    my $status := RAK-STATUS();
                    my $exit := $status.DEFINITE
                      && nqp::not_i(nqp::eqaddr($status, $status-before))
                      ?? ($status.exitcode || ($status.signal ?? 128 + $status.signal !! 0))
                      !! 0;
                    if $exit {
                        $command-exit = $exit;
                        # the transcript has the status
                        $!transcript.quiet: -> { say $*OUT.t
                          ?? "\e[2mexit $command-exit\e[0m"
                          !! "exit $command-exit" };
                    }
                }


                # D's status: a failed command's exit status, else 1 when
                # the submission threw or returned an unhandled Failure.
                my int $status = $command-exit || ($failed ?? 1 !! 0);
                # ^C in TEM, as a shell gives a command SIGINT killed
                $status = 130 if irak() && RAK-INTERRUPTED();
                self!osc133-done($status);
                $!irak-failed = $status != 0;
                self!atuin-record($topic-prefix ~ $code.chomp, $status, $eval-ns);
                reset;
            }

            self!tem-stop;
            # A test and debugging hook: the transcript as JSON.
            if irak() && %*ENV<RAKUDO_IRAK_TRANSCRIPT> -> $file {
                try $file.IO.spurt: $!transcript.to-json;
            }
            self!atuin-finish;
            self.teardown;
        }

        # This appears to be a magic method that is called somewhere inside
        # the compiler.  The semantics of $*MAIN_CTX and $*CTXSAVE appear
        # to be needed to get a persistency with regards to scope between
        # lines entered in the REPL.
        method ctxsave(--> Nil) {
            $*MAIN_CTX := nqp::ctxcaller(nqp::ctx());
            $*CTXSAVE := 0;
            # The submission parsed and its code starts running now: its
            # output follows. An incomplete submission never gets here.
            self!osc133-output;
        }

        method save-ctx() { $!save_ctx }

        method input-incomplete(Mu $value --> Bool:D) {
            nqp::hllbool(nqp::can($value, 'WHERE'))
              and $value.WHERE == $!need-more-input.WHERE
        }

        method input-toplevel-control(Mu $value --> Bool:D) {
            nqp::hllbool(nqp::can($value, 'WHERE'))
              and $value.WHERE == $!control-not-allowed.WHERE
        }

        method repl-print(Mu $value --> Nil) {
            my $method := %*ENV<RAKU_REPL_OUTPUT_METHOD> // "gist";
            CATCH {
                default { say ."$method"() }
            }
            if nqp::can($value,$method) {
                if nqp::istype($value,List) && $value.are(Match) {
                    say ."$method"() for $value<>;
                }
                else {
                    say $value."$method"();
                }
            }
            else {
                say "(low-level object `$value.^name()`)";
            }
        }

        # irak shows an error without its backtrace (the `in … at … line n`
        # lines) unless IRAK_DEBUG is set.
        method irak-error-text(Str:D $text --> Str:D) {
            return $text if !irak() || %*ENV<IRAK_DEBUG>;
            $text.lines.grep({
                $_ !~~ /^ \h* 'in ' \S+ .*? ' at ' .+ ' line ' \d+ \h* $/
                  && $_ !~~ /^ \h* 'Actually thrown at:' \h* $/
            }).join("\n")
        }

        # Says an exception or an unhandled Failure, as repl-print does.
        method irak-print-error(Mu $value --> Nil) {
            if !irak() || %*ENV<IRAK_DEBUG> {
                self.repl-print($value);
                return;
            }
            my $method := %*ENV<RAKU_REPL_OUTPUT_METHOD> // "gist";
            my $text = (try $value."$method"()) // (try $value.exception.gist) // '';
            self!irak-say-error(self.irak-error-text(~$text));
        }

        # Say an error; the transcript keeps it as the submission's error,
        # not as its output.
        method !irak-say-error(Str() $text --> Nil) {
            $!transcript.error($text);
            $!transcript.quiet: { say $text };
        }

        # The prompt to read: red after a failed submission, in irak on a
        # terminal whose line editor takes escapes in the prompt.
        # irak: TEM (rak-plans/features/tem.md, inline-tem.md). REPL::TEM is
        # the model; these methods give it the terminal: raw keys from the
        # line editor, the live region drawn inline, and the transcript
        # browser on the alternate screen.

        # irak starts in TEM unless IRAK_TEM=0, or `tem = false` in the irak
        # config file, turns it off; the environment wins over the file.
        # Without it, TEM needs a TERM that is not dumb and rak-pty.
        method !tem-wanted(--> Bool:D) {
            with %*ENV<IRAK_TEM> { return so($_) && $_ ne 'false' }
            return False if (%*ENV<TERM> // '') eq 'dumb';
            return False unless self!tem-pty;
            self!irak-config<tem> // True
        }

        # Start TEM when the line editor gives raw input; False otherwise.
        method !tem-start(--> Bool:D) {
            return False unless self!tem-can-start;
            my $in := self.irak-raw-input;
            $!tem-in := $in;
            # Once a session. One tap for the keys: keys typed ahead stay
            # queued while a submission runs, where a react per read would
            # drop them; outside TEM, they are the line editor's.
            unless $!tem-keys.defined {
                $!tem-keys = Channel.new;
                $in.decoded.tap: { $!tem-keys.send: $_ if $!tem };
                # output that arrives while a submission runs
                $!transcript.events.tap: { self!tem-later };
                signal(SIGWINCH).tap: { self!tem-resize; self!tem-draw };
                # the status line counts the seconds a submission runs, the
                # stages line what its stages output
                Supply.interval(0.25).tap: { self!tem-later };
                # ^\ is a harder ^C, the commands get SIGQUIT from the
                # terminal; irak itself never dumps core. ^Z suspends irak.
                signal(SIGQUIT).tap: { self!tem-interrupt if $!tem };
                signal(SIGTSTP).tap: {
                    $!tem ?? self!tem-suspend !! run('kill', '-STOP', ~$*PID)
                };
                # `exit` commits what ended and erases the live region first
                my &exit = &*EXIT;
                PROCESS::<&EXIT> := -> $status { self!tem-stop; exit($status) };
            }
            # what came before is in the scrollback already: TEM commits
            # the submissions from now on
            $!tem-from = ($!transcript.entries.tail andthen .index + 1) // 0;
            $!tem-commit = $!tem-from;
            $!tem-at     = 0;
            my %config := self!irak-config;
            $!tem-commit-full = (%config<commit> // 'folded') eq 'full';
            RAK-COUNT-PIPES(%config<count-pipes> // False);
            $!tem-lock.protect: {
                $!tem = REPL::TEM.new(
                  |(:fold($_) with %config<fold>),
                  # NO_COLOR wins over the config file
                  :color(!%*ENV<NO_COLOR> && (%config<color> // True)),
                  :$!transcript,
                  :history(self.?irak-history // []),
                  :examples(self.irak-examples),
                  :value-text(-> Mu $value, $format, $width {
                      self!tem-value-text($value, $format, $width)
                  }),
                  :complete(-> $line, $pos { self!tem-complete($line, $pos) }),
                  :feedback(-> $buffer, $pos { self.irak-tem-feedback($buffer, $pos) }),
                  :sgr(self.irak-highlight),
                  :status({ Map.new: (:cwd(~$*CWD), :branch(self!tem-branch(~$*CWD)),
                                      :interrupts(RAK-INTERRUPTED()),
                                      :stages($!tem-stages), :counts(RAK-STAGE-COUNTS())) }),
                  # atuin gets the terminal as fzf does
                  :search(-> $query {
                      self!tem-hand-over(:picker, { try self.irak-atuin-search($query) })
                  }));
                with %config<keys> -> %keys {
                    $!tem.bind(%keys);
                    CATCH { default { note "irak: irak.toml: {.message}" } }
                }
            }
            self!tem-resize;
            # external commands run on a pty, into the transcript
            RAK-TERMINAL-RUNNER(-> @argv, :$in, :$err, Mu :$text, :$counter {
                self!tem-run(@argv, :$in, :$err, :$text, :$counter)
            }) if self!tem-pty;
            # TEM draws the transcript itself, so what is printed goes only
            # into it
            $!tem-err    = $*ERR;
            $!tem-osc133 = $!osc133;
            $*OUT.out = Nil if nqp::istype($*OUT, REPL::Transcript::Tee);
            $*ERR = REPL::Transcript::Tee.new(:out(Nil), :$!transcript);
            $!osc133 = False;
            True
        }

        # The git branch of $dir, read from HEAD without running git: the
        # branch name, a detached HEAD's short hash, or Nil outside git.
        # Read again at most every second.
        has $!tem-branch-at;
        has $!tem-branch-key;
        has $!tem-branch;
        method !tem-branch(Str:D $dir) {
            return $!tem-branch
              if $!tem-branch-key.defined && $!tem-branch-key eq $dir && now - $!tem-branch-at < 1;
            $!tem-branch-key = $dir;
            $!tem-branch-at  = now;
            $!tem-branch = try {
                my $io = $dir.IO;
                my $branch;
                loop {
                    my $git = $io.add('.git');
                    if $git.e {
                        my $gitdir = $git.d ?? $git
                          !! ($git.slurp ~~ /^ 'gitdir:' \h* (\N+) /
                               ?? (~$0.trim andthen .starts-with('/') ?? .IO !! $io.add($_))
                               !! Nil);
                        with $gitdir {
                            my $head = .add('HEAD').slurp.trim;
                            $branch = $head ~~ /^ 'ref:' \h* 'refs/heads/' (\N+) /
                              ?? ~$0 !! $head.substr(0, 7);
                        }
                        last;
                    }
                    my $up = $io.parent;
                    last if $up.absolute eq $io.absolute;
                    $io = $up;
                }
                $branch
            }
        }

        # TEM needs a terminal and the line editor's raw input.
        method !tem-can-start(--> Bool:D) {
            so $*IN.t && $!osc133-out.t && self.?irak-raw-input.defined
        }

        method !tem-resize(--> Nil) {
            my ($rows, $cols) = terminal-size();
            $!tem-lock.protect: {
                with $!tem { .rows = $rows; .cols = $cols }
            }
        }

        # The text of a value, as irak would print it at $width.
        method !tem-value-text(Mu $value, $format, Int $width --> Str:D) {
            my $f = $format // '';
            return Rakudo::Internals::RakTable.render($value, :$width, :color).chomp
              if $f eq 'table';
            return Rakudo::Internals::RakFormat.format($value, :color).chomp
              if $f eq 'JSON';
            with Rakudo::Internals::RakTable.value-text($value) { return $_ }
            my $h = REPL::TEM::Collect.new;
            { my $*OUT = $h; self.repl-print($value) }
            $h.text.chomp
        }

        # Draw the whole frame; synchronized output keeps it from flickering.
        method !tem-draw(--> Nil) {
            unless $!tem-browse { self!tem-draw-inline; return }
            $!tem-lock.protect: {
                with $!tem -> $tem {
                    return if $!tem-full;
                    my $frame = $!transcript.protect: { $tem.frame };
                    my $out = "\e[?2026h\e[?25l";
                    for $frame<rows>.kv -> $i, $row {
                        $out ~= "\e[{$i + 1};1H\e[0m\e[2K$row";
                    }
                    with $frame<cursor> {
                        $out ~= "\e[{.[0] + 1};{.[1] + 1}H\e[?25h";
                    }
                    $out ~= "\e[0m\e[?2026l";
                    $!osc133-out.print: $out;
                    $!osc133-out.flush;
                }
            }
        }

        # Inline TEM: commit the submissions that ended, then redraw the live
        # region under them. irak does not know the screen row the region is
        # on: from the cursor's row in it, it moves up to its first row and
        # erases down, then writes, letting the terminal scroll. Each row
        # starts at column 0, so a full row's pending wrap erases nothing.
        # With :final there is no live region, and the cursor ends at the
        # start of the row under the commits.
        method !tem-draw-inline(Bool :$final --> Nil) {
            $!tem-lock.protect: {
                with $!tem -> $tem {
                    return if $!tem-full;
                    my ($commit, $live) = $!transcript.protect: {
                        my @rows;
                        for $!transcript.entries.grep(*.index >= $!tem-commit) -> $e {
                            last unless $e.finished;
                            @rows.append: $tem.commit-rows($e, :osc133($!tem-osc133),
                              :full($!tem-commit-full),
                              |(:part<body> if $e.index == $!tem-sourced));
                            $!tem-commit = $e.index + 1;
                        }
                        (@rows.List, $final ?? Nil !! $tem.live)
                    };
                    my @rows  = |$commit;
                    my $first = @rows.elems;
                    with $live {
                        my @live = .<rows>.list;
                        # the live prompt is marked once, as the input starts
                        if $!tem-fresh && $!tem-osc133 && $live<cursor>.defined && @live
                          && @live[0].starts-with($!tem-prompt) {
                            @live[0] = osc133('A') ~ $!tem-prompt ~ osc133('B')
                              ~ @live[0].substr($!tem-prompt.chars);
                            $!tem-fresh = False;
                        }
                        @rows.append: @live;
                    }
                    my $out = "\e[?2026h\e[?25l\r" ~ ("\e[{$!tem-at}A" if $!tem-at) ~ "\e[0m\e[J"
                      ~ @rows.map({ "$_\e[0m" }).join("\r\n");
                    if $live && @rows > $first {
                        my $end = @rows.end;
                        with $live<cursor> -> ($r, $c) {
                            my $up = $end - ($first + $r);
                            $out ~= "\r" ~ ("\e[{$up}A" if $up > 0) ~ ("\e[{$c}C" if $c) ~ "\e[?25h";
                            $!tem-at = $r;
                        }
                        else {
                            $!tem-at = $end - $first;
                        }
                    }
                    else {
                        $out ~= "\r\n" if @rows;
                        $out ~= "\e[?25h";
                        $!tem-at = 0;
                    }
                    $!osc133-out.print: $out ~ "\e[?2026l";
                    $!osc133-out.flush;
                }
            }
        }

        # Inline TEM, as a full-screen program takes the terminal: rak-pty
        # relays it all from then on, what it writes once back on the normal
        # screen included. As a shell does, irak writes the submission's
        # source rows first and erases the rest of the live region; the
        # program's rows go under them, and its output is committed under
        # those once it ends.
        method !tem-hand-inline(--> Nil) {
            with $!tem -> $tem {
                my @src = $!transcript.protect: {
                    with $!transcript.current -> $e {
                        $!tem-sourced = $e.index;
                        $tem.commit-rows($e, :osc133($!tem-osc133), :part<source>)
                    }
                    else { () }
                };
                self!tem-erase-inline;
                $!osc133-out.print: @src.map({ "$_\e[0m\r\n" }).join;
                $!osc133-out.flush;
            }
        }

        # Inline TEM: the transcript browser opens as the focus goes to the
        # transcript (Alt-k, PageUp) and closes as it comes back to the input
        # (Escape, q, i). It is the full-screen renderer on the alternate
        # screen, the mouse on; the normal screen waits under it, the live
        # region and the cursor in it as they were, and is drawn again on
        # the way out.
        method !tem-browser(--> Nil) {
            my $want = $!tem.focus eq 'transcript';
            return if $want == $!tem-browse;
            $!tem-lock.protect: {
                $!tem-browse = $want;
                $!osc133-out.print: $want ?? "\e[?1049h\e[2J" !! "\e[?2026l\e[0m\e[?1049l";
                $!osc133-out.flush;
            }
            self!tem-mouse($!tem.mouse);
        }

        # Inline TEM: erase the live region, the cursor left at the start of
        # its first row, where the next draw starts.
        method !tem-erase-inline(--> Nil) {
            $!tem-lock.protect: {
                $!osc133-out.print: "\e[?2026l\e[0m\r" ~ ("\e[{$!tem-at}A" if $!tem-at)
                  ~ "\e[J\e[?25h";
                $!osc133-out.flush;
                $!tem-at = 0;
            }
        }

        # A redraw soon, for output written while a submission runs: at
        # most one every 30 ms.
        method !tem-later(--> Nil) {
            my $schedule = $!tem-lock.protect: {
                $!tem && !$!tem.editing && !$!tem-due && ($!tem-due = True)
            };
            Promise.in(0.03).then({
                $!tem-lock.protect: { $!tem-due = False };
                self!tem-draw;
            }) if $schedule;
        }

        # Read a submission in TEM: the whole input, Str when input ends.
        # $pending is the incomplete submission it continues.
        method !tem-read(Str $pending) {
            my $in := $!tem-in;
            $!tem-lock.protect: {
                $!tem.begin(:prompt($!tem-prompt), :$pending);
                $!tem-fresh = !$pending.defined;
            }
            $in.enter-raw-mode;
            # the mouse only while editing: during a submission, its reports
            # would reach the command or the rak code reading the terminal
            self!tem-mouse($!tem.mouse);
            LEAVE {
                self!tem-mouse(False);
                $in.leave-raw-mode(:!nl);
                self!tem-echo(False);
            }
            self!tem-draw;
            my $result;
            loop {
                my $event := $!tem-keys.receive;
                last unless $event.defined;     # input ended
                # a mouse report: Terminal::LineEditor's MouseTrackingEvent
                if $event.^can('button') {
                    if $event.pressed && !$event.motion {
                        $!tem-lock.protect: {
                            given $event.button {
                                when 1 { $!tem.click($event.y - 1) }
                                when 4 { $!tem.wheel(-1) }
                                when 5 { $!tem.wheel(+1) }
                            }
                        }
                    }
                    self!tem-browser;
                    self!tem-draw;
                    next;
                }
                my $key = $in.decode-keyname($event)
                  // ($event ~~ Str ?? $event !! Str);
                with $key {
                    my $r = $!tem-lock.protect: { $!tem.key($key) };
                    self!tem-browser;
                    with $!tem.take-page -> $text {
                        self!tem-page($text);
                    }
                    with $!tem.take-copy -> $text {
                        self!tem-copy($text);
                    }
                    self!tem-suspend if $!tem.take-suspend;
                    with $!tem.take-palette -> $mode { self!tem-palette($mode) }
                    self!tem-mouse($!tem.mouse);
                    if $r ~~ Str:D      { $result = self!tem-declare($r); last }
                    elsif $r === False { last }
                }
                self!tem-draw;
            }
            # what the submission prints shows below it at once
            self!tem-draw;
            $result
        }

        # TEM's Enter, as the line editor's first one: `my` goes before the
        # first use of an undeclared variable, and the submission runs so.
        # Its source in the transcript is the one that ran. An unfinished or
        # blank input, `!n`, or one the analysis cannot read is left as typed.
        method !tem-declare(Str:D $text --> Str:D) {
            return $text if $text ~~ /^ \s* $/ || $text ~~ /^ \s* '!'? '!' \d+ \s* $/;
            my %f = (try self.irak-feedback($text)) // return $text;
            %f<incomplete> || !%f<text>.defined ?? $text !! ~%f<text>
        }

        # ^C or ^\ while a submission runs (rak-plans/features/tem.md): its
        # commands got the signal from the terminal; rak code stops where it
        # checks RAK-INTERRUPTED. A second warns on the status line, a third
        # quits irak, for rak code that never checks.
        method !tem-interrupt(--> Nil) {
            return if !$!tem || $!tem.editing;
            my $n = RAK-INTERRUPTED() + 1;
            RAK-INTERRUPT($n);
            exit 130 if $n >= 3;
            self!tem-later;
        }

        # ^Z: irak stops, its screen left as a shell's job leaves it, until
        # the shell's fg. The commands of a running submission got SIGTSTP
        # from the terminal, or from rak-pty.
        method !tem-suspend(--> Nil) {
            my $editing = $!tem.editing;
            # out of the transcript browser first: ^Z leaves the shell's screen
            if $!tem-browse {
                $!tem.focus-input;
                self!tem-browser;
            }
            $!tem-lock.protect: {
                self!tem-mouse(False);
                self!tem-erase-inline;
            }
            $!tem-in.leave-raw-mode(:!nl) if $editing;
            self!tem-echo(True);
            run 'kill', '-STOP', ~$*PID;
            # back, after fg
            self!tem-echo(False);
            $!tem-in.enter-raw-mode if $editing;
            self!tem-mouse($!tem.mouse) if $editing;
            self!tem-resize;
            self!tem-draw;
        }

        # Mouse reporting on or off: clicks and the wheel (1000), in SGR
        # encoding (1006). Off, the terminal selects text itself.
        has Bool $!tem-mouse-on = False;
        method !tem-mouse(Bool:D $want --> Nil) {
            # inline TEM leaves the mouse to the terminal on the normal
            # screen: it is on in the transcript browser only
            my $on = $want && $!tem-browse;
            return if $on == $!tem-mouse-on;
            $!tem-mouse-on = $on;
            $!osc133-out.print: $on ?? "\e[?1000h\e[?1006h" !! "\e[?1006l\e[?1000l";
            $!osc133-out.flush;
        }

        # Copies $text to the clipboard through the terminal: OSC 52, which
        # works over ssh, with no clipboard tool. A terminal may refuse it.
        method !tem-copy(Str:D $text --> Nil) {
            $!osc133-out.print: "\e]52;c;{base64($text.encode)}\a";
            $!osc133-out.flush;
        }
        my sub base64(Blob:D $b --> Str:D) {
            my constant @c = |('A'..'Z'), |('a'..'z'), |('0'..'9'), '+', '/';
            my $out = '';
            for $b.list.rotor(3, :partial) -> @t {
                my $n = (@t[0] +< 16) +| ((@t[1] // 0) +< 8) +| (@t[2] // 0);
                $out ~= @c[($n +> 18) +& 63] ~ @c[($n +> 12) +& 63]
                  ~ (@t > 1 ?? @c[($n +> 6) +& 63] !! '=')
                  ~ (@t > 2 ?? @c[$n +& 63] !! '=');
            }
            $out
        }

        # Show $text in the pager, off TEM's screen.
        method !tem-page(Str:D $text --> Nil) {
            # the summary irak prints after paging is not wanted here
            self!tem-hand-over({ IrakPage.page($text, Nil, REPL::TEM::Collect.new) })
              if IrakPage.command;
        }

        # The command palette (rak-plans/features/palette.md): irak's own
        # actions in fzf, off TEM's screen.
        # $mode 'help' (Alt-h) shows the help entries, the suggested one,
        # for the cursor path, highlighted but not chosen.
        method !tem-palette(Str:D $mode --> Nil) {
            my $language = self!irak-language;
            my @help  = REPL::Help.sections;
            my @items =
              Map.new((:text('History: add examples'),
                       :preview('Put the history examples on the ↑/↓ history.'))),
              Map.new((:text('irak: pick language'),
                       :preview('Choose the language of help and history examples.'))),
              |@help.map({ Map.new((:text("Help: {.<name>}"),
                                    :preview(self.irak-help-paint(REPL::Help.text(.<name>, $language, :keys($!tem.keys)))))) });
            my $pos;
            if $mode eq 'help' {
                $pos = ((try self.irak-help-suggest($!tem.buffer, $!tem.offset)) // 0) + 1;
            }
            my $i = self!tem-hand-over: :picker, {
                try self.irak-fzf: Map.new((
                  :items(@items.List), :prefix($mode eq 'help' ?? 'Help: ' !! ''),
                  :header('irak command palette'), :!select-one, :!sort,
                  |(:$pos if $pos)))
            };
            return without $i;
            given @items[$i]<text> {
                when 'History: add examples' { self!irak-add-examples }
                when 'irak: pick language'   { self!irak-pick-language }
                when /^ 'Help: ' (.+) / {
                    self!tem-page(self.irak-help-paint(REPL::Help.text(~$0, $language, :keys($!tem.keys))));
                }
            }
        }

        # Choose the irak language in fzf, and save it in the irak config
        # file. The history examples already added change language too.
        method !irak-pick-language(--> Nil) {
            my @langs = REPL::HistoryExamples.languages;
            my $i = self!tem-hand-over: :picker, {
                try self.irak-fzf: Map.new((
                  :items(@langs.map({ Map.new((:text("{.key}  {.value}"),)) }).List),
                  :prefix(''), :header("irak language: {self!irak-language}")))
            };
            return without $i;
            my $code = @langs[$i].key;
            self!irak-config-set('language', $code);
            self!irak-add-examples(:$code) if self.irak-examples.added;
        }

        # Runs &code with the terminal handed over: the normal screen, in
        # cooked mode. The key supply outlives raw mode, so no key is lost.
        #
        # Inline TEM and :picker (fzf, atuin): on a screen of 15 rows or more
        # the picker draws under the input, in 40% of the screen and at least
        # 10 rows, scrolling the screen up if it must; irak leaves only the
        # input's rows, the cursor on the row under them, where the picker
        # leaves it too. On a shorter screen the picker takes the alternate
        # screen, which gives the live region back untouched. Else (the
        # pager) the live region is erased, then drawn again.
        method !tem-hand-over(&code, Bool :$picker) {
            my $in := $!tem-in;
            my $mouse = $!tem-mouse-on;
            self!tem-mouse(False);
            $in.leave-raw-mode(:!nl);
            my $under = False;
            my $full = $!tem-browse;
            if $!tem-browse {
                # from the browser, fzf and atuin take the alternate screen
                $!picker-rows = 0 if $picker;
                $!osc133-out.print: "\e[?1049l";
                $!osc133-out.flush;
            }
            elsif $picker {
                if $!tem.rows >= 15 {
                    $!picker-rows = ($!tem.rows * 0.4).ceiling max 10;
                    $under = True;
                    self!tem-under-input;
                }
                else {
                    $!picker-rows = 0;
                }
            }
            else {
                self!tem-erase-inline;
            }
            LEAVE {
                # what the picker left under the input
                $!osc133-out.print: "\r\e[J" if $under;
                $!picker-rows = Int;
                $!osc133-out.print: "\e[?1049h" if $full;
                $!osc133-out.flush;
                $in.enter-raw-mode;
                self!tem-mouse($mouse);
            }
            code()
        }

        # Inline TEM: only the input's rows, the cursor at the start of the
        # row under them, where the next draw starts from.
        method !tem-under-input(--> Nil) {
            $!tem-lock.protect: {
                my @rows = $!tem.input-rows[0].list;
                @rows = @rows.tail($!tem.rows - 1) if @rows >= $!tem.rows;
                $!osc133-out.print: "\e[?2026h\e[?25l\r" ~ ("\e[{$!tem-at}A" if $!tem-at)
                  ~ "\e[0m\e[J" ~ @rows.map({ "$_\e[0m\r\n" }).join ~ "\e[?25h\e[?2026l";
                $!osc133-out.flush;
                $!tem-at = @rows.elems;
            }
        }

        # TEM's Tab: irak's own completion (irak-tab). Several candidates
        # go to fzf through a hand-over; without fzf, Tab cycles through
        # them.
        method !tem-complete(Str:D $line, Int:D $pos) {
            with self.irak-recall($line) { return (($_, .chars),) }
            my $c = (try self.irak-completion($line, $pos)) or return ();
            my @items = $c<items>.List or return ();
            my sub put(Str() $text) {
                ($line.substr(0, $c<from>) ~ $text ~ $line.substr($c<to>),
                 $c<from> + $text.chars)
            }
            return (put(@items[0]<text>),) if @items == 1;
            $!fzf //= run(<sh -c>, 'command -v fzf', :out, :err).out.slurp(:close).trim;
            return @items.map({ put(.<text>) }).List unless $!fzf;
            my $i = self!tem-hand-over: :picker, { try self.irak-fzf($c) };
            $i.defined ?? (put(@items[$i]<text>),) !! ()
        }

        # rak-pty (src/rak-pty/rak-pty.c), built and installed next to
        # rakudo; False without it, and external commands then write to the
        # terminal directly.
        method !tem-pty() {
            $!tem-pty //= do {
                my $p = $*EXECUTABLE.parent.add('rak-pty');
                $p.x ?? ~$p !! ''
            };
            $!tem-pty || False
        }

        # Runs an external command on rak-pty, for RAK-RUN-COMMAND: what it
        # writes goes into the transcript, and a full-screen program gets the
        # terminal. :in and :err are '-' or the handles it reads and writes
        # its errors to; :text, the strings it reads instead, from a rak
        # value. The keys it did not read go to the next prompt. Returns its
        # wait status.
        method !tem-run(@argv, :$in, :$err, Mu :$text, :$counter) {
            my $pty := self!tem-pty or return Nil;
            my $proc := Proc::Async.new($pty, :w($text.defined),
              |('-i' if nqp::istype($in, IO::Handle) || $text.defined),
              |('-e' if nqp::istype($err, IO::Handle)),
              '--', |@argv);
            $proc.bind-stdin($in)   if nqp::istype($in, IO::Handle);
            $proc.bind-stderr($err) if nqp::istype($err, IO::Handle);
            # Bytes, seen as latin-1 to find rak-pty's markers and the
            # pty's \r\n (utf8-c8 text does not always make \r\n one
            # grapheme); the transcript decodes them.
            my $tag  = "\e]rak-pty;";
            my $held = '';          # a split marker or \r\n, for the next chunk
            my $full = False;
            my $keys = Buf.new;
            my sub out(Str:D $bytes, :$count) {
                return unless $bytes;
                # the command's stage counts its lines
                .add($bytes.indices("\n").elems) with $count ?? $counter !! Nil;
                $!transcript.output($bytes.subst("\r\n", "\n", :g).encode('latin-1'));
            }
            $proc.stdout(:bin).tap: -> $chunk {
                my $text = $held ~ $chunk.decode('latin-1');
                $held = '';
                loop {
                    my $at = $text.index($tag);
                    without $at {
                        my $keep = ($tag.chars - 1 ... 1).first({
                            $text.ends-with($tag.substr(0, $_))
                        }) // ($text.ends-with("\r") ?? 1 !! 0);
                        $held = $text.substr($text.chars - $keep);
                        out($text.substr(0, $text.chars - $keep), :count);
                        last;
                    }
                    out($text.substr(0, $at), :count);
                    my $end = $text.index("\a", $at);
                    without $end { $held = $text.substr($at); last }
                    my $what = $text.substr($at + $tag.chars, $end - $at - $tag.chars);
                    $text = $text.substr($end + 1);
                    if $what eq 'full-screen' {
                        # rak-pty writes nothing more until it has the signal
                        $full = True;
                        $!tem-lock.protect: {
                            self!tem-hand-inline;
                            $!tem-full = True;
                        };
                        $proc.kill(SIGUSR1);
                    }
                    elsif $what.starts-with('keys;') {
                        $keys.append: $what.substr(5).comb(2).map({ :16($_) });
                    }
                }
            };
            $proc.stderr(:bin).tap(-> $chunk { out($chunk.decode('latin-1')) })
              unless nqp::istype($err, IO::Handle);
            my $done := $proc.start(:cwd($*CWD));
            start {
                CATCH { default { } }      # the command went away: stop writing
                await (nqp::istype($_, Blob) ?? $proc.write($_) !! $proc.print($_)) for $text.list;
                $proc.close-stdin;
            } if $text.defined;
            my $result := try await $done;
            out($held, :count);
            $!tem-in.?replay($keys) if $keys;
            if $full {
                # back from the program: TEM's screen, with the modes a
                # full-screen program may have left on turned off
                $!tem-lock.protect: { $!tem-full = False };
                out("\e[2m(full screen)\e[0m\n");
                $!osc133-out.print:
                  "\e[?1000l\e[?1002l\e[?1003l\e[?1006l\e[?1l\e>\e[?25h\e[0m";
                $!osc133-out.flush;
                self!tem-draw;
            }
            return 127 +< 8 without $result;
            ($result.exitcode +< 8) +| $result.signal
        }

        # While a submission runs, the terminal's echo is off: keys typed
        # ahead would be drawn over TEM's screen until its next redraw. They
        # wait in the terminal for the next prompt. The line editor saves
        # the terminal's mode as it enters raw mode, so echo stays off until
        # TEM stops; rak code reading the terminal sees no echo either.
        method !tem-echo(Bool:D $on --> Nil) {
            return if $on == !$!tem-noecho;
            $!tem-noecho = !$on;
            with try open('/dev/tty') -> $tty {
                try run 'stty', ($on ?? 'echo' !! '-echo'), :in($tty), :out, :err;
                $tty.close;
            }
        }

        # Leave TEM: it commits what ended and erases the live region; nothing
        # else is left to print.
        method !tem-stop(--> Nil) {
            $!tem-lock.protect: {
                with $!tem -> $tem {
                    # out of the browser first
                    $!osc133-out.print: "\e[?2026l\e[0m\e[?1049l" if $!tem-browse;
                    $!tem-browse = False;
                    self!tem-draw-inline(:final);
                    $!tem = Nil;
                    RAK-TERMINAL-RUNNER(Nil);
                    self!tem-mouse(False);
                    self!tem-echo(True);
                    $!osc133-out.flush;
                    $*OUT.out = $!osc133-out
                      if nqp::istype($*OUT, REPL::Transcript::Tee);
                    $*ERR    = $!tem-err with $!tem-err;
                    $!osc133 = $!tem-osc133 // $!osc133;
                }
            }
        }

        method irak-prompt(Str:D $prompt --> Str:D) {
            $!irak-failed && irak() && $prompt.ends-with(' ')
              && so(self.?osc133-capable) && (try $*OUT.t)
              ?? "\e[31m" ~ $prompt.chop ~ "\e[0m "
              !! $prompt
        }

        # irak: make rak's config and state folders when they are missing,
        # once a session. A folder that cannot be made costs one warning
        # (docs/adr/0006).
        method !irak-make-dirs(--> Nil) {
            unless $!irak-dirs-made {
                $!irak-dirs-made = True;
                for <config state> -> $kind {
                    my $dir := RAK-XDG-DIR($kind);
                    without mkdir $dir {
                        note $kind eq 'state'
                          ?? "irak: cannot create $dir; history will not be saved"
                          !! "irak: cannot create $dir";
                    }
                }
            }
        }

        # irak: the irak config file, $XDG_CONFIG_HOME/rak/irak.toml
        # (rak-plans/features/tem.md#decisions): TEM's settings and keys. It
        # runs no code. A setting that is wrong is noted and left out; a file
        # that cannot be read leaves them all at their defaults.
        method !irak-config(--> Map:D) {
            my $file := RAK-XDG-DIR('config').add('irak.toml');
            return Map.new unless $file.f;
            # the file is read more than once: each report is made once
            my sub note-once(Str:D $s) { note($s) unless %!irak-config-noted{$s}++ }
            my %c;
            {
                %c = Rakudo::Internals::RakTOML.decode($file.slurp, ~$file);
                CATCH { default { note-once "irak: {.message}"; return Map.new } }
            }
            my sub drop(Str:D $key, Str:D $why) {
                note-once "irak: $file: $key $why";
                %c{$key}:delete;
            }
            drop('fold', 'must be an integer, 0 or more')
              if (%c<fold>:exists) && !(%c<fold> ~~ Int && %c<fold> >= 0);
            drop('color', 'must be true or false')
              if (%c<color>:exists) && %c<color> !~~ Bool;
            drop('count-pipes', 'must be true or false')
              if (%c<count-pipes>:exists) && %c<count-pipes> !~~ Bool;
            drop('keys', 'must be a table')
              if (%c<keys>:exists) && %c<keys> !~~ Associative;
            drop('language', 'must be one of ' ~ REPL::HistoryExamples.languages.map(*.key).join(', '))
              if (%c<language>:exists)
              && ~%c<language> !(elem) REPL::HistoryExamples.languages.map(*.key);
            if %c<highlight>:exists {
                if %c<highlight> !~~ Associative {
                    drop('highlight', 'must be a table');
                }
                else {
                    my %h = %c<highlight>;
                    for %h.keys.sort -> $class {
                        if $class !(elem) @irak-classes {
                            note-once "irak: $file: highlight.$class is not a class (@irak-classes.join(', '))";
                            %h{$class}:delete;
                        }
                        elsif %h{$class} !~~ Str || !irak-sgr-ok(%h{$class}) {
                            note-once "irak: $file: highlight.$class must be SGR parameters of the 16 colors, such as \"1;34\"";
                            %h{$class}:delete;
                        }
                    }
                    %c<highlight> = %h.Map;
                }
            }
            drop('tem', 'must be true or false')
              if (%c<tem>:exists) && %c<tem> !~~ Bool;
            drop('commit', 'must be folded or full')
              if (%c<commit>:exists) && ~%c<commit> !(elem) <folded full>;
            for %c.keys.grep({ $_ !(elem) <tem fold commit color count-pipes keys language highlight> }).List {
                # inline TEM has nothing to hand back as it stops
                note-once $_ eq 'leave'
                  ?? "irak: $file: unknown setting leave; what TEM commits is `commit`"
                  !! "irak: $file: unknown setting $_";
                %c{$_}:delete;
            }
            %c.Map
        }

        # irak: the highlighting codes of the input field: the built-in ones,
        # each overridden by the irak config file's [highlight] table. An
        # empty value leaves its class uncolored.
        method irak-highlight(--> Map:D) {
            $!irak-highlight //= do {
                my %h = %irak-sgr;
                with self!irak-config<highlight> {
                    %h{.key} = .value ?? "\e[{.value}m" !! '' for .pairs;
                }
                %h.Map
            }
        }

        # irak: write the built-in highlighting codes into the irak config
        # file, as its [highlight] table, when it has none: the file is where
        # the colors are read from, so they are there to be changed. It
        # creates the file if need be.
        method !irak-highlight-init(--> Nil) {
            my $file := RAK-XDG-DIR('config').add('irak.toml');
            my $text := $file.f ?? (try $file.slurp) !! '';
            return without $text;
            return if $text.lines.first(/^ \h* '[' \h* highlight \h* ']' /);
            my $table := "# The highlighting codes: SGR parameters of the 16 colors\n"
              ~ "# (rak-plans/features/highlight.md). \"\" leaves a class uncolored.\n"
              ~ "[highlight]\n"
              ~ @irak-classes.map({
                    sprintf("%-12s = \"%s\"\n", $_, %irak-sgr{$_}.substr(2, *-1))
                }).join;
            $file.spurt: $text
              ~ ($text && !$text.ends-with("\n") ?? "\n" !! '')
              ~ ($text ?? "\n" !! '')
              ~ $table;
            CATCH { default { note "irak: cannot write [highlight] in $file: {.message}" } }
        }

        # irak: set a top-level setting of the irak config file to a string,
        # keeping the rest of the file as it is.
        method !irak-config-set(Str:D $key, Str:D $value --> Nil) {
            my $file  := RAK-XDG-DIR('config').add('irak.toml');
            my @lines  = $file.f ?? $file.lines !! ();
            my $line   = "$key = \"$value\"";
            my $table  = @lines.first(*.starts-with('['), :k) // @lines.elems;
            with @lines.head($table).first(/^ \h* $key \h* '=' /, :k) {
                @lines[$_] = $line;
            }
            else {
                @lines.unshift: $line;
            }
            $file.spurt: @lines.map(* ~ "\n").join;
            CATCH { default { note "irak: cannot save $key in $file: {.message}" } }
        }

        # irak: the irak language (GLOSSARY.md#irak-language): the irak
        # config file's, else $LANG's when irak has it, else English.
        method !irak-language(--> Str:D) {
            with self!irak-config()<language> { return ~$_ }
            my $env = (%*ENV<LC_ALL> || %*ENV<LC_MESSAGES> || %*ENV<LANG> || '').substr(0, 2).lc;
            REPL::HistoryExamples.languages.first(*.key eq $env) ?? $env !! 'en'
        }

        # irak: the history examples of the line editor's history (one
        # object, shared with TEM).
        method irak-examples() {
            $!irak-examples //= REPL::HistoryExamples.new(:history(self.?irak-history // []))
        }

        # irak: put the history examples, in the irak language, on the
        # history: the first Up shows the first.
        method !irak-add-examples(Str :$code = self!irak-language --> Nil) {
            self.irak-examples.add: REPL::HistoryExamples.of($code);
            self.?irak-raw-input.?jump-to-history-end;
        }

        method irak-drop-examples(--> Nil) { .drop with $!irak-examples }

        # irak: run the startup file, $XDG_CONFIG_HOME/rak/init.rak, before
        # the first submission. It is not a submission: it has no number and
        # leaves $_ alone. What it defines is seen by every submission. An
        # error is shown, and irak starts anyway with what ran before it.
        method !irak-startup-file(%adverbs --> Nil) {
            my $file := RAK-XDG-DIR('config').add('init.rak');
            return unless $file.f;
            my $source := try $file.slurp;
            without $source {
                note "irak: cannot read $file";
                return;
            }

            my $*CTXSAVE := self;
            my $*MAIN_CTX;
            my $exception;
            my $output := try self.new-repl-eval(
              $source,
              $exception,
              (),
              :outer_ctx($!save_ctx),
              :language_version(
                Rakudo::Internals.LANGUAGE-VERSION-OF-CONTEXT($!save_ctx)
              ),
              |%adverbs,
              :source-name(~$file)
            );
            $exception = $! if $! && !$exception.DEFINITE;
            $!save_ctx := $*MAIN_CTX if $*MAIN_CTX;

            if $exception.DEFINITE {
                # A compile error knows only its line: name the file too.
                my @comp = nqp::istype($exception, X::Comp::Group)
                  ?? ($exception.panic, |$exception.sorrows, |$exception.worries)
                  !! ($exception,);
                for @comp.grep(X::Comp) {
                    .SET_FILE_LINE(~$file, .line)
                      if !.filename || .filename eq '<unknown file>';
                }
                self.repl-print($exception);
            }
            elsif self.input-incomplete($output) {
                say "irak: $file ends in the middle of a statement";
            }
            elsif self.input-toplevel-control($output) {
                say "irak: control flow commands not allowed in $file";
            }
            elsif nqp::istype($output, Failure) && !$output.handled {
                self.repl-print($output);
            }
        }

        method history-file(--> Str:D) {
            without $!history-file {
                if irak() {
                    # irak lines are rak, not Raku: rak's history follows
                    # XDG and ignores RAKUDO_HIST (docs/adr/0006).
                    self!irak-make-dirs;
                    $!history-file = RAK-XDG-DIR('state').add('history');
                }
                else {
                    if %*ENV<RAKUDO_HIST> -> $history-file {
                        $!history-file = $history-file.IO;
                    }
                    else {
                        my $dir := $*HOME || $*TMPDIR;
                        my $old := $dir.add('.perl6/rakudo-history');
                        my $new := $dir.add('.raku/rakudo-history');
                        if $old.e && !$new.e {  # migrate old hist to new location
                            $new.spurt($old.slurp);
                            $old.unlink;
                        }
                        $!history-file = $new;
                    }

                    without mkdir $!history-file.parent {
                        note "I ran into a problem trying to set up history: {.exception.message}";
                        note 'Sorry, but history will not be saved at the end of your session';
                    }
                }
            }

            # make sure there is a history file
            try $!history-file.open(:a).close unless $!history-file.e;

            $!history-file.absolute
        }
    }
}

sub repl(*%_) {
    my $repl := REPL.new(nqp::getcomp("Raku"), %_, True);
    nqp::bindattr($repl,REPL,'$!save_ctx',nqp::ctxcaller(nqp::ctx));

    $repl.repl-loop(:no-exit);
}

# vim: expandtab shiftwidth=4
