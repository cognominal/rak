# REPL-TEM.rakumod — irak's terminal editor mode (rak-plans/features/tem.md)
#
# TEM draws the irak transcript and the input below it as a full screen.
# This class is the model: it lays the transcript out as screen rows, edits
# the input and moves through the transcript, one key at a time. It never
# touches the terminal: REPL.rakumod reads the keys, gives them to it by
# name and draws its frames, and tests do the same on no terminal at all.
#
# Keys come as Terminal::LineEditor names them: a printable character as
# itself, else `Ctrl-M`, `Backspace`, `CursorUp`, `Alt-k`, `Alt-\r`
# (Alt-Enter), `Shift-PageUp`, … %.keys binds those that act on the
# transcript, which .bind changes. The mouse comes as `click` (a screen row) and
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

# The history examples (rak-plans/features/irak-history.md#history-examples):
# one per line, in tour order, by irak language. The code before the `# ` is
# the same in every language; only the comment is translated.
# (Q«…» literals: a heredoc here breaks the CORE setting's compile.)
my %REPL-HISTORY-EXAMPLES =
  en => Q«uc hello   # a naked string, and uc called without parentheses
{ name => 'Ada', langs => ['raku', 'rak'] }   # a hash literal: its value becomes the topic $_
.langs.1   # dotty subscripts on the topic: $_<langs>[1]
{ users => [{name => 'Ada', age => 36}, {name => 'Alan', age => 41}] } >team.json   # >file.json writes the value as JSON
<team.json | .users | map *.name | say;   # load a file and pipe it through stages, as in jq
0.1 + 0.2 == 0.3   # True: decimals are exact rationals, not floats
[+] 1..100   # a reduction: + between every element, 5050
sub greet(~who = 'world') { "hello ~who" }; greet Ada   # a ~ native string parameter with a default
(1..Inf).grep(*->is-prime).head(5)   # a lazy infinite list, only computed as far as needed
(1, 1, * + * ... *).head(10)   # a sequence where each term is built from the two before
»,
  fr => Q«uc hello   # une chaîne nue, et uc appelé sans parenthèses
{ name => 'Ada', langs => ['raku', 'rak'] }   # un hachage littéral : sa valeur devient le topique $_
.langs.1   # des indices pointés sur le topique : $_<langs>[1]
{ users => [{name => 'Ada', age => 36}, {name => 'Alan', age => 41}] } >team.json   # >fichier.json écrit la valeur en JSON
<team.json | .users | map *.name | say;   # charger un fichier et le faire passer par des étages, comme avec jq
0.1 + 0.2 == 0.3   # True : les décimaux sont des rationnels exacts, pas des flottants
[+] 1..100   # une réduction : + entre chaque élément, 5050
sub greet(~who = 'world') { "hello ~who" }; greet Ada   # un paramètre chaîne native ~ avec une valeur par défaut
(1..Inf).grep(*->is-prime).head(5)   # une liste infinie paresseuse, calculée juste autant qu'il le faut
(1, 1, * + * ... *).head(10)   # une suite dont chaque terme est construit à partir des deux précédents
»,
  ru => Q«uc hello   # голая строка, и uc вызван без скобок
{ name => 'Ada', langs => ['raku', 'rak'] }   # литерал хеша: его значение становится темой $_
.langs.1   # точечные индексы по теме: $_<langs>[1]
{ users => [{name => 'Ada', age => 36}, {name => 'Alan', age => 41}] } >team.json   # >файл.json записывает значение как JSON
<team.json | .users | map *.name | say;   # загрузить файл и пропустить его через стадии, как в jq
0.1 + 0.2 == 0.3   # True: десятичные дроби — точные рациональные числа, а не числа с плавающей точкой
[+] 1..100   # свёртка: + между всеми элементами, 5050
sub greet(~who = 'world') { "hello ~who" }; greet Ada   # параметр — нативная строка ~ со значением по умолчанию
(1..Inf).grep(*->is-prime).head(5)   # ленивый бесконечный список, вычисляется ровно настолько, насколько нужно
(1, 1, * + * ... *).head(10)   # последовательность, где каждый член строится из двух предыдущих
»;

# The history examples in a history (oldest first), shared by the line
# editor and TEM. They sit at one place in it, pushed in reverse so that the
# first Up shows the first; they are taken out before the history is saved.
class REPL::HistoryExamples {
    has $.history = [];
    has @.lines;                 # in tour order
    has Int $.at;                # the index of the last line in the history

    # The irak languages, as code => its name in itself.
    method languages(--> List:D) { (en => 'English', fr => 'Français', ru => 'Русский') }

    # The history examples in $language, or in English when it has none.
    method of(Str() $language --> List:D) {
        (%REPL-HISTORY-EXAMPLES{$language} // %REPL-HISTORY-EXAMPLES<en>).lines.List
    }

    method added(--> Bool:D) { $!at.defined }

    # Put @lines on the history, replacing those added before.
    method add(@lines --> Nil) {
        self.drop;
        @!lines = @lines;
        $!at    = $!history.elems;
        $!history.append: @!lines.reverse;
    }

    # Take them out of the history.
    method drop(--> Nil) {
        with $!at {
            $!history.splice($_, @!lines.elems)
              if $!history.elems >= $_ + @!lines.elems;
            $!at = Int;
        }
    }

    # The tour position of the history entry at $index, or Nil when it is
    # not a history example.
    method ordinal(Int:D $index) {
        return Nil without $!at;
        my $o = @!lines.end - ($index - $!at);
        0 <= $o <= @!lines.end ?? $o !! Nil
    }
}

# The help sections and which one suits the cursor. @REPL-HELP-SECTIONS is
# generated from rak-docs/help (tools/build/gen-rak-help.pl), into
# gen/<backend>/REPL-HELP.rakumod, which the setting reads before this file.
class REPL::Help {
    method sections(--> List:D) { @REPL-HELP-SECTIONS.List }

    # The text of the section $name in $language, else in English. The
    # hotkeys section is made from the key bindings %keys (TEM's .keys).
    method text(Str:D $name, Str() $language, :%keys --> Str) {
        with @REPL-HELP-SECTIONS.first(*<name> eq $name) {
            .<keys> ?? self.hotkeys(%keys || %(tem-default-keys()))
                    !! (.<text>{$language} // .<text><en>)
        }
        else { Str }
    }

    # In the order the help lists them.
    my constant ACTION-HELP = (
        transcript => 'select the last submission',
        prev       => 'select the previous submission',
        next       => 'select the next submission',
        fold       => 'fold or expand the output',
        pull       => 'pull the submission into the input',
        pager      => 'open the output in the pager',
        copy       => 'copy the output (OSC 52)',
        feedback   => 'hide or show the feedback lines',
        mouse      => 'toggle the mouse',
        palette    => 'open the command palette',
        help       => 'open the palette on help',
        page-up    => 'scroll the transcript up a page',
        page-down  => 'scroll the transcript down a page',
        half-up    => 'scroll up half a page',
        half-down  => 'scroll down half a page',
        input      => 'back to the input',
    );

    # The fixed keys of the input line, not in the config file.
    my constant INPUT-KEYS = (
        'Enter',            'submit the line',
        'Alt-Enter',        'add a line',
        '↑ ↓  Ctrl-P Ctrl-N', 'history, or the line above or below',
        '← →  Ctrl-B Ctrl-F', 'move by a character',
        'Ctrl-A  Ctrl-E',   'start, end of the line',
        'Ctrl-K  Ctrl-U',   'delete to the end, to the start',
        'Ctrl-W',           'delete a word back',
        'Tab',              'complete, through fzf',
        'Ctrl-R',           'atuin search',
        'Ctrl-C',           'abort the line',
        'Ctrl-D',           'exit on an empty line',
        'Ctrl-Z',           'suspend irak',
    );

    # A key as the help shows it: Alt-\r is Alt-Enter, Ctrl-I is Tab.
    sub key-shown(Str:D $k --> Str:D) {
        given $k {
            when "Alt-\r" | "Alt-\n"  { 'Alt-Enter' }
            when 'Ctrl-M' | 'Ctrl-J'  { 'Enter' }
            when 'Ctrl-I'             { 'Tab' }
            when 'Escape' | 'Ctrl-['  { 'Esc' }
            default                   { $k }
        }
    }
    sub keys-shown($keys --> Str:D) { $keys.list.map(&key-shown).unique.join(' ') }

    # The hotkeys section for the bindings %keys: each action with its
    # keys, and its default keys when the config file changed them.
    method hotkeys(%keys --> Str:D) {
        my %default = tem-default-keys();
        my @out = 'Hotkeys', '',
          'The keys below are set in irak.toml, [keys.input] and',
          '[keys.transcript]: transcript = [\'alt+k\', \'shift+pgup\'].', '';
        my $changed;
        for <input transcript> -> $section {
            @out.push: $section eq 'input'
              ?? 'From the input:' !! 'Once a submission is selected:';
            @out.push: '';
            for ACTION-HELP.grep({ %default{$section}{.key}:exists }) {
                my $action = .key;
                my $keys   = %keys{$section}{$action} // ();
                my $line   = sprintf '  %-20s %s', keys-shown($keys) || '(none)', .value;
                unless $keys.list eqv %default{$section}{$action}.list {
                    $line ~= " (default {keys-shown(%default{$section}{$action})})";
                    $changed = True;
                }
                @out.push: $line;
            }
            @out.push: '';
        }
        @out.push: 'Your config file changed the keys marked with a default.', ''
          if $changed;
        @out.push: 'Fixed keys of the input:', '';
        @out.push: sprintf '  %-20s %s', .[0], .[1] for INPUT-KEYS.batch(2);
        @out.join("\n") ~ "\n"
    }

    # The index of the section suggested for a cursor path (grammar rule
    # names, innermost first): the one claiming its innermost rule, or Nil.
    # The suggested section for a cursor path, innermost rule first. A
    # section may also claim command names (:commands): when the cursor is
    # in such a command, that section takes the place of the one claiming
    # the command rules (shell), so `ls | sort-by size` suggests nushell
    # on sort-by and on size, while a variable in it still suggests sigils.
    method suggest(@path, Str :$command) {
        my $by-command = $command
          ?? @REPL-HELP-SECTIONS.first({ $command (elem) (.<commands> // ()) }, :k)
          !! Nil;
        for @path -> $rule {
            with @REPL-HELP-SECTIONS.first({ $rule (elem) .<rules> }, :k) {
                return $by-command
                  if $by-command.defined && 'rak-command' (elem) @REPL-HELP-SECTIONS[$_]<rules>;
                return $_;
            }
        }
        $by-command
    }
}

# The actions keys can be bound to (rak-plans/features/tem.md#keys).
my constant TEM-ACTIONS = set <transcript prev next fold pull pager copy
  page-up page-down half-up half-down input feedback mouse palette help>;

my sub tem-default-keys() {
    input => {
        transcript => <Alt-k Shift-PageUp>,
        pager      => <Alt-o>,
        copy       => <Alt-y>,
        feedback   => <Alt-f>,
        mouse      => <Alt-m>,
        palette    => <Alt-x F1>,
        help       => <Alt-h>,
        page-up    => <PageUp>,
        page-down  => <PageDown>,
    },
    transcript => {
        prev       => <k>,
        next       => <j>,
        fold       => <o Ctrl-I Ctrl-M Ctrl-J>,
        pull       => ('i', "Alt-\r", "Alt-\n"),
        pager      => <p>,
        copy       => <y>,
        page-up    => <Ctrl-B>,
        page-down  => <Ctrl-F>,
        half-up    => <Ctrl-U>,
        half-down  => <Ctrl-D>,
        input      => <Escape Ctrl-[>,
    }
}

# A key named as tuios does (alt+k, ctrl+b, shift+pgup, enter) as
# Terminal::LineEditor names it (Alt-k, Ctrl-B, Shift-PageUp, Ctrl-M).
# Any other name is kept.
my %TEM-KEY-NAME = :pgup<PageUp>, :pageup<PageUp>, :pgdown<PageDown>,
  :pgdn<PageDown>, :pagedown<PageDown>, :up<CursorUp>, :down<CursorDown>,
  :left<CursorLeft>, :right<CursorRight>, :home<Home>, :end<End>,
  :esc<Escape>, :escape<Escape>, :backspace<Backspace>, :delete<Delete>,
  :del<Delete>, :insert<Insert>, :space(' ');
my sub tem-key-name(Str:D $name --> Str:D) {
    return $name unless $name.contains('+') || (%TEM-KEY-NAME{$name}:exists)
      || $name eq 'enter' | 'tab';
    my @parts = $name.split('+');
    my $key   = @parts.pop;
    my %mod   = @parts.map(*.lc => True);
    die "TEM keys: '$name' has an unknown modifier"
      if %mod.keys.grep({ $_ !(elem) <ctrl alt shift meta> });
    $key = $key.lc if $key.chars > 1;
    if $key eq 'enter' | 'tab' {
        return "Alt-" ~ ($key eq 'enter' ?? "\r" !! "\t") if %mod<alt>;
        return $key eq 'enter' ?? 'Ctrl-M' !! 'Ctrl-I';
    }
    return ('Alt-' if %mod<alt>) ~ 'Ctrl-' ~ $key.uc if %mod<ctrl> && $key.chars == 1;
    $key = %TEM-KEY-NAME{$key} // $key;
    ('Meta-' if %mod<meta>) ~ ('Ctrl-' if %mod<ctrl>) ~ ('Alt-' if %mod<alt>)
      ~ ('Shift-' if %mod<shift>) ~ $key
}

# A count in fewer columns: 48211 as 48k, 3000000 as 3M.
my sub tem-short(Int:D $n --> Str:D) {
    $n < 1000      ?? ~$n
      !! $n < 10**6 ?? ($n div 1000) ~ 'k'
      !! $n < 10**9 ?? ($n div 10**6) ~ 'M'
      !! ($n div 10**9) ~ 'G'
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
    # from, to, syntax, in, out), expr (a Str), and optionally the cursor
    # path: path (Maps of name and class, outermost first) and rooted
    # (whether it starts at the root); and optionally spans (Maps of from,
    # to and class, offsets in the input), which color the input.
    has &.feedback;
    # the highlighting classes -> their SGR codes, for the cursor path
    has %.sgr;
    has Bool $.show-feedback = True;
    # The status line: -> a Map of cwd and branch (Nil outside git).
    has &.status;
    # without color, the stages line marks shell syntax ‾ and plain _
    has Bool $.color = !%*ENV<NO_COLOR>;
    has      $!feedback-key;
    has      $!feedback-cache;
    has      %!source-spans;     # a submission's index -> its spans
    # Past submissions, oldest first; the REPL adds to it.
    has $.history = [];
    has Int $.rows is rw = 24;
    has Int $.cols is rw = 80;
    # An output of more than $.fold lines folds, showing its first
    # $.fold-show lines; with $.fold 0, none folds.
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
    has Bool $.inline = False;   # inline TEM: no mouse on the normal screen
    has      @!row-index;        # the submission on each screen row, or Nil

    # the transcript
    has      $.selected;         # the selected submission's index, or Nil
    has Str  $.focus = 'input';  # input or transcript
    has Int  $!scroll = 0;       # rows scrolled up from the bottom
    has Bool $!reveal = False;   # bring the selection into view
    has Str  $!query;            # `/` on the transcript: the search typed
    has Str  $!found;            # the last search, for n and N
    has Str  $!miss;             # a search that found nothing
    has      %!expanded;         # folding outputs that were expanded
    has      %!value-cache;      # value texts, by index and width

    # the history examples (rak-plans/features/irak-history.md): those in
    # $.history, and the tour: running a line recalled from one puts the
    # next in the input.
    has      $.examples;
    has      $!tour;             # the example the input was recalled from
    has      $!next-tour;        # the example the next input starts with
    has      $!palette;          # a key asked for the command palette: 'all' or 'help'

    submethod TWEAK() {
        $!examples //= REPL::HistoryExamples.new(:$!history);
    }

    # What a key asked the command palette for, once: 'all', 'help' (Alt-h:
    # the help entries, the one for the cursor highlighted) or Nil.
    method take-palette() { my $p = $!palette; $!palette = Nil; $p }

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
            with $!next-tour -> $o {
                if $o <= $!examples.lines.end {
                    @!buf  = $!examples.lines[$o];
                    $!tour = $o;
                }
            }
        }
        $!next-tour = Nil;
        $!row = @!buf.end;
        $!col = @!buf[$!row].chars;
    }

    method buffer(--> Str:D) { @!buf.join("\n") }
    method cursor() { ($!row, $!col) }

    # The cursor as an offset in the buffer.
    method offset(--> Int:D) { @!buf[^$!row].map(*.chars + 1).sum + $!col }

    # Whether Ctrl-Z asked to suspend irak, once.
    has Bool $!suspend = False;
    method take-suspend(--> Bool:D) { my $s = $!suspend; $!suspend = False; $s }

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

    # The focus back on the input, as Escape does: inline, that closes
    # the transcript browser.
    method focus-input(--> Nil) { self!to-input }

    # The wheel: $d notches, up when negative.
    method wheel(Int:D $d --> Nil) { self!scroll-by(-3 * $d) }

    # A history example run unchanged is still added: it is a submission.
    method add-history(Str:D $entry --> Nil) {
        $!history.push: $entry
          if $entry ~~ /\S/ && !($!history && $!history[*-1] eq $entry
                                && !$!examples.ordinal($!history.end).defined);
    }

    # The keys that act on the transcript, by section and action, as
    # Terminal::LineEditor names them. Those of the input section work in
    # the transcript too; the input's editing keys are fixed. The irak
    # config file's [keys.input] and [keys.transcript] replace an action's
    # keys (.bind).
    has %.keys = tem-default-keys();
    has %!action;                # by section, then key

    # Replace actions' keys: section => { action => [key, …] }, keys named
    # as Terminal::LineEditor does or as tuios does (alt+k, shift+pgup).
    method bind(%sections --> Nil) {
        for %sections.kv -> $section, %actions {
            die "TEM keys: no section '$section' (input or transcript)"
              unless %!keys{$section}:exists;
            for %actions.kv -> $action, $keys {
                die "TEM keys: no action '$action'" unless $action (elem) TEM-ACTIONS;
                %!keys{$section}{$action} = $keys.list.map({ tem-key-name(~$_) }).eager;
            }
        }
        %!action = ();
    }

    method !action(Str:D $section, Str:D $k) {
        unless %!action {
            for %!keys.kv -> $s, %a {
                for %a.kv -> $action, $k { %!action{$s}{$_} = $action for $k.list }
            }
        }
        %!action{$section}{$k}
    }

    method !act(Str:D $action --> Nil) {
        given $action {
            when 'transcript' | 'prev' { self!select(-1) }
            when 'next'      { self!select(+1) }
            when 'fold'      { self!toggle }
            when 'pull'      { self!pull }
            when 'pager'     { self!page-selected }
            when 'copy'      { self!copy-selected }
            when 'page-up'   {
                # inline, the transcript is only in the browser
                self!select(-1) if $!inline && $!focus eq 'input';
                self!scroll-by(+($!rows - 1));
            }
            when 'page-down' { self!scroll-by(-($!rows - 1)) unless $!inline && $!focus eq 'input' }
            when 'half-up'   { self!scroll-by(+($!rows div 2)) }
            when 'half-down' { self!scroll-by(-($!rows div 2)) }
            when 'input'     { self!to-input }
            when 'feedback'  { $!show-feedback = !$!show-feedback }
            when 'mouse'     { $!mouse = !$!mouse }
            when 'palette'   { $!palette = 'all' }
            when 'help'      { $!palette = 'help' }
        }
    }

    # One key. Nil to go on, the input as a Str:D when it is submitted, or
    # False at the end of input (Ctrl-D on an empty input).
    method key(Str:D $k) {
        @!cands = () unless $k eq 'Ctrl-I' && $!focus eq 'input';
        return self!query-key($k) if $!query.defined && $!focus eq 'transcript';
        $!miss = Str;
        my $action = ($!focus eq 'transcript' ?? self!action('transcript', $k) !! Nil)
          // self!action('input', $k);
        with $action { self!act($_); return Nil }
        $!focus eq 'transcript' ?? self!transcript-key($k) !! self!input-key($k)
    }

    method !transcript-key(Str:D $k) {
        given $k {
            when 'Ctrl-C' | 'q'           { self!to-input }
            when '/'                      { $!query = '' }
            when 'n'                      { self!find($_, -1) with $!found }
            when 'N'                      { self!find($_, +1) with $!found }
            when 'Ctrl-Z'                 { $!suspend = True }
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
                $!editing   = False;
                $!next-tour = $!tour.defined && $!tour < $!examples.lines.end
                  ?? $!tour + 1 !! Nil;
                $!tour      = Nil;
                return self.buffer;
            }
            when "Alt-\r" | "Alt-\n" { self!newline }
            when 'Ctrl-C' {
                $!tour      = Nil;
                $!cancelled = True if $!pending;
                @!buf = '';
                ($!row, $!col) = 0, 0;
                if $!pending {
                    $!pending = False;
                    $!editing = False;
                    return '';
                }
            }
            when 'Ctrl-Z' { $!suspend = True }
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
                $!tour = Nil;
                self!set-buffer($!draft // '');
                return;
            }
            self!set-buffer($!history[$!hist]);
        }
        $!tour = $!examples.ordinal($!hist);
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
        $!query    = Str;
        $!miss     = Str;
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

    # `/` on the transcript: the search being typed. Enter looks for it
    # from the selected submission up; Escape gives it up.
    method !query-key(Str:D $k) {
        given $k {
            when 'Ctrl-M' | 'Ctrl-J' {
                my $q = $!query;
                $!query = Str;
                if $q { $!found = $q; self!find($q, -1) }
            }
            when 'Escape' | 'Ctrl-[' | 'Ctrl-C' { $!query = Str }
            when 'Backspace' | 'Ctrl-H' {
                $!query ?? ($!query .= chop) !! ($!query = Str);
            }
            default { $!query ~= $k if self!printable($k) }
        }
        Nil
    }

    # Select the next submission, up ($d -1) or down, whose source or
    # output has $q, case aside; the search starts after the selected one
    # and does not wrap. $.miss when there is none.
    method !find(Str:D $q, Int:D $d --> Nil) {
        my @shown = self!shown;
        my $at = $!selected.defined ?? @shown.first(*.index == $!selected, :k) !! @shown.elems;
        my $fq = $q.fc;
        my @range = $d < 0 ?? (^($at // @shown.elems)).reverse !! (($at // -1) + 1 ..^ @shown.elems);
        for @range -> $i {
            my $e = @shown[$i];
            my $text = ($e.source ~ "\n" ~ self!body($e).join("\n"))
              .subst(/ \e '[' <[0..9;:]>* <[A..Za..z]> /, '', :g);
            if $text.fc.contains($fq) {
                $!selected = $e.index;
                $!focus    = 'transcript';
                $!reveal   = True;
                return;
            }
        }
        $!miss = $q;
    }

    # The selected output, or with none selected the last one, in the pager.
    method !page-selected(--> Nil) {
        my $e = $!selected.defined ?? self!entry($!selected) !! self!shown.tail;
        with $e { $!page = self!body($_).join("\n") ~ "\n" }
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
        $!fold > 0 && $e.finished && self!body($e).elems > $!fold
    }

    # The lines of a submission, before they are wrapped to the width.
    # :commit lays them out to be committed (inline TEM): in color but not
    # selected, folded if :folded, whatever was expanded, and the fold
    # names the key of the transcript browser.
    method !lines($e, Bool :$plain, Bool :$folded, Bool :$commit --> List) {
        my $p    = $e.prompt;
        my $mark = $p.trim-trailing;
        my $sel  = !$plain && !$commit && $!selected.defined && $e.index == $!selected;
        my $sgr  = ($e.failed ?? "\e[31m" !! '') ~ ($sel ?? "\e[7m" !! '');
        my @src  = $e.source.split("\n");
        unless $plain {
            # the source in the colors it had as the input
            my @spans = self!source-spans($e);
            my $start = 0;
            @src = @src.map(-> $line {
                LEAVE $start += $line.chars + 1;
                @spans ?? self!paint-input($line, $start, @spans) !! $line
            }) if @spans;
        }
        my @lines = ($sgr ?? "$sgr$mark\e[0m" ~ $p.substr($mark.chars) !! $p) ~ @src[0];
        @lines.push: (' ' x $p.chars) ~ $_ for @src[1..*];
        my @body = self!body($e);
        my $fold = $commit ?? $folded !! (!$plain || $folded) && !%!expanded{$e.index};
        if $fold && self!foldable($e) {
            my $show = $!fold-show min $!fold;
            my $more = @body - $show;
            my $key  = $commit && %!keys<input><transcript> ?? %!keys<input><transcript>.list.head !! Nil;
            @lines.append: @body[^$show];
            @lines.push: "\e[2m… $more more line{'s' if $more != 1}{" ($key)" if $key}\e[0m";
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
        my $start  = @!buf[^$!row].map(*.chars + 1).sum;
        my %f      = self!feedback;
        my @fields = self!stage-fields(@!buf[$!row], $start, $indent, %f<stages>);
        (self!stages-row(@fields), self!expr-row(%f, $!cols max 1))
    }

    # The feedback of the input and the cursor, asked once per change.
    method !feedback(--> Map:D) {
        my $buffer = self.buffer;
        my $key    = "$buffer\0{self.offset}";
        unless $!feedback-key.defined && $!feedback-key eq $key {
            $!feedback-cache = (try &!feedback($buffer, self.offset))
              // Map.new: (:stages(()), :expr(''));
            $!feedback-key = $key;
        }
        $!feedback-cache
    }

    # The spans of a submission's source, kept: those of the input when it
    # was submitted, else asked of the feedback once.
    method !source-spans($e --> List:D) {
        return () unless $!color && &!feedback && %!sgr;
        (%!source-spans{$e.index} //= do {
            my %f = $!feedback-key.defined && $!feedback-key.starts-with("{$e.source}\0")
              ?? $!feedback-cache
              !! ((try &!feedback($e.source, 0)) // Map.new);
            (%f<spans> // ()).List
        }).List
    }

    # The input's line $line, starting at offset $start of the buffer,
    # with each span of the feedback in the color of its class.
    method !paint-input(Str:D $line, Int:D $start, @spans --> Str:D) {
        my $out = '';
        my $pos = 0;
        for @spans.sort(*.<from>) {
            my $from = (.<from> - $start) max $pos;
            my $to   = (.<to> - $start) min $line.chars;
            my $sgr  = %!sgr{.<class>};
            next unless $from < $to && $sgr;
            $out ~= $line.substr($pos, $from - $pos) ~ $sgr ~ $line.substr($from, $to - $from) ~ "\e[0m";
            $pos = $to;
        }
        $out ~ $line.substr($pos)
    }

    # The expr line: the cursor path from the root, each rule name in the
    # color of its class, then the expr. The outer rules give way first,
    # cut from the left with `…`; a path that does not reach the root
    # starts with `…` too.
    method !expr-row(%f, Int:D $cols --> Str:D) {
        my $expr  = %f<expr> // '';
        my @path  = (%f<path> // ()).list;
        my $sep   = ' › ';
        my $tail  = @path && $expr ?? "   $expr" !! $expr;
        my $first = 0;
        my &width = {
            (!%f<rooted> || $first ?? "…$sep".chars !! 0)
              + @path[$first..*].map(*<name>).join($sep).chars + $tail.chars
        };
        $first++ while $first < @path.end && width() > $cols;
        my $cut = !@path ?? False !! !%f<rooted> || $first > 0;
        my @names = @path[$first..*];
        my $room = $cols - ($cut ?? "…$sep".chars !! 0) - @names.map(*<name>).join($sep).chars;
        $tail = $tail.substr(0, 0 max $room - 1) ~ '…' if $tail.chars > $room;
        return ($cut ?? "…$sep" !! '') ~ @names.map(*<name>).join($sep) ~ $tail unless $!color;
        my $dim = "\e[2m";
        my $out = $cut ?? "$dim…$sep\e[0m" !! '';
        for @names.kv -> $i, %node {
            $out ~= "$dim$sep\e[0m" if $i;
            my $sgr = %node<class> ?? %!sgr{%node<class>} // '' !! '';
            $out ~= $sgr ?? "$sgr%node<name>\e[0m" !! "$dim%node<name>\e[0m";
        }
        $out ~= "$dim$tail\e[0m" if $tail;
        $out
    }

    # The fields of @stages on a $line whose text starts at offset $start in
    # the submission and at column $indent on the screen: [from column, to
    # column, stage], cut at the screen's edge.
    method !stage-fields(Str:D $line, Int:D $start, Int:D $indent, @stages --> List:D) {
        my $end  = $start + $line.chars;
        my $cols = $!cols max 1;
        my @fields = @stages.grep({ .<to> > $start && .<from> < $end }).map({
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
        @fields.map(-> [$from, $to, %st] { [$from, $to min $cols, %st] })
          .grep({ .[0] < .[1] }).List
    }

    # A row of fields, each centred on its label. &look gives a field's
    # label candidates, longest first, its fill and its SGR.
    method !field-row(@fields, &look --> Str:D) {
        my $row = '';
        my $at  = 0;
        for @fields -> [$from, $to, %st] {
            my $w = $to - $from;
            my ($labels, $fill, $sgr) = look(%st);
            my $label = ($labels.list, '').flat.first(*.chars <= $w);
            $label = " $label " if $!color && $label && $label.chars + 4 <= $w;
            my $left  = ($w - $label.chars) div 2;
            my $field = $fill x $left ~ $label ~ $fill x ($w - $left - $label.chars);
            $row ~= ' ' x ($from - $at);
            $row ~= $!color ?? "$sgr$field\e[0m" !! $field;
            $at = $to;
        }
        $row
    }

    method !syntax-fill(%st) { $!color ?? '─' !! (%st<syntax> eq 'shell' ?? '‾' !! '_') }
    method !syntax-sgr(%st)  { %st<syntax> eq 'shell' ?? "\e[2;34m" !! "\e[2;32m" }

    # The stages line: what each stage reads and outputs.
    method !stages-row(@fields --> Str:D) {
        self!field-row(@fields, -> %st {
            my ($in, $out) = %st<in> // '', %st<out> // '?';
            (($in ?? "$in → $out" !! "→ $out"),
             ($in ?? "$in $out" !! $out),
             ($in ?? "{$in.substr(0, 1)} {$out.substr(0, 1)}" !! $out.substr(0, 1))),
            self!syntax-fill(%st), self!syntax-sgr(%st)
        })
    }

    # While a submission runs, the counts line takes the expr line's place:
    # under each field of the stages line, the lines or values the stage
    # output so far, the runs of a stage added up. A stage that has not
    # started has an empty field, a command's output to a command `?`
    # (unless the config file's count-pipes is on); a stage still running
    # is yellow, or ruled with ═ without color.
    method !counts-row(@fields, %counts --> Str:D) {
        self!field-row(@fields, -> %st {
            my %c = %counts{%st<key> // %st<from>} // Map.new;
            my $n = %c<count> // 0;
            my @labels = !%c ?? () !! %c<unknown> && !$n ?? ('?',)
              !! ($n, tem-short($n)).unique;
            @labels, ($!color || !%c<running> ?? self!syntax-fill(%st) !! '═'),
            (%c<running> ?? "\e[33m" !! self!syntax-sgr(%st))
        })
    }

    # The status line: the directory and branch on the left, the session on
    # the right. When it does not fit, the branch goes first, then the
    # modes, then the number; then the directory is cut from the left.
    method !status-row(%s = (try &!status()) // Map.new --> Str:D) {
        # a search being typed, or one that found nothing
        with $!query // $!miss {
            my $row = ($!query.defined ?? "/$_" !! "no match: $_").substr(0, $!cols);
            return $row unless $!color;
            return $!query.defined ?? $row !! "\e[31m$row\e[0m";
        }
        my $home = ~$*HOME;
        my $cwd  = ~(%s<cwd> // '');
        $cwd = '~' ~ $cwd.substr($home.chars)
          if $home && ($cwd eq $home || $cwd.starts-with($home ~ '/'));
        my $branch = %s<branch> // '';
        my $current = $!transcript.current;
        my $prompt  = !$!editing && $current ?? $current.prompt !! $!prompt;
        my $number  = $prompt ~~ /^ \s* ('[' \d+ ']') / ?? ~$0 !! '';
        my @modes;
        # inline, the mouse is the browser's only
        @modes.push: 'mouse off'    unless $!mouse || $!inline && $!focus eq 'input';
        @modes.push: 'feedback off' unless $!show-feedback;
        my ($state, $bad);
        if !$!editing && $current {
            # ^C: rak code stops where it checks; a third quits irak
            given +(%s<interrupts> // 0) {
                when 0  { $state = "running {(now - $current.started).Int}s" }
                when 1  { $state = 'stopping'; $bad = True }
                default { $state = '^C again to quit irak'; $bad = True }
            }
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

    # The input's rows and the cursor in them, as the live region draws
    # them: what inline TEM leaves on the screen for fzf or atuin under it.
    method input-rows(--> List:D) { self!input-rows }

    # The input's rows, from its prompt, in the colors of its classes, and
    # the cursor's row and column among them.
    method !input-rows(--> List:D) {
        my @rows;
        my $cursor;
        my $indent = self!width($!prompt);
        my @spans  = $!color && &!feedback && %!sgr ?? (self!feedback<spans> // ()).list !! ();
        my $start  = 0;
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
            @rows.append: self!wrap($lead ~ (@spans ?? self!paint-input($line, $start, @spans) !! $line));
            @rows.push: '' if $i == $!row && $cursor[0] >= @rows.elems;
            $start += $line.chars + 1;
        }
        (@rows.List, $cursor)
    }

    # A running submission's source rows, from @lines, its lines as !lines
    # gives them: under each, the stages line and the counts line of
    # @stages, if any.
    method !source-rows($e, @lines, @stages, %counts --> List:D) {
        my @rows;
        my $indent = self!width($e.prompt);
        my $start  = 0;
        for $e.source.split("\n").kv -> $i, $src {
            @rows.append: self!wrap(@lines[$i]);
            my @fields = @stages ?? self!stage-fields($src, $start, $indent, @stages) !! ();
            @rows.append: self!stages-row(@fields), self!counts-row(@fields, %counts) if @fields;
            $start += $src.chars + 1;
        }
        @rows.List
    }

    # Inline TEM (rak-plans/features/inline-tem.md) draws two parts: the
    # rows it commits once a submission has ended, and the live region
    # under them, which it redraws.

    # The rows to commit for the finished submission $e: its prompt, red if
    # it failed, and its source in the colors it had as the input; then its
    # body, folded past $.fold unless :full; wrapped at $.cols. No stages or
    # counts lines, and no selection. With :osc133, the marks a shell sends:
    # A before the prompt, B after it, C before the output, D and the exit
    # status after it.
    #
    # :part<source> gives only the prompt and source rows, as written when a
    # full-screen program takes the terminal; :part<body> the rest, once it
    # ended. A body without rows then loses its C and D marks.
    method commit-rows($e, Bool :$full, Bool :$osc133, Str :$part --> List:D) {
        my @lines = self!lines($e, :commit, :folded(!$full));
        my $n     = $e.source.split("\n").elems;
        my @src   = @lines[^$n].map({ self!wrap($_).Slip });
        my @body  = @lines[$n .. *].map({ self!wrap($_).Slip });
        if $osc133 {
            my sub mark($m) { "\e]133;$m\e\\" }
            @src[0] = mark('A') ~ self!after-cols(@src[0], self!width($e.prompt), mark('B'));
            my $d = mark("D;{$e.status // 0}");
            if @body {
                @body[0] = mark('C') ~ @body[0];
                @body[*-1] ~= $d;
            }
            elsif ($part // '') ne 'source' {
                @src[*-1] ~= mark('C') ~ $d;
            }
        }
        given $part {
            when 'source' { @src.List }
            when 'body'   { @body.List }
            default       { (|@src, |@body).List }
        }
    }

    # $row with $s put after its first $cols columns, SGR codes taking none;
    # at its end if it is shorter.
    method !after-cols(Str:D $row, Int:D $cols, Str:D $s --> Str:D) {
        my $n = 0;
        my $i = 0;
        while $n < $cols && $i < $row.chars {
            if $row.substr($i) ~~ / ^ \e '[' <[0..9;:]>* 'm' / {
                $i += $/.chars;
                next;
            }
            $n += tem-width($row.substr($i, 1));
            $i++;
        }
        $row.substr(0, $i) ~ $s ~ $row.substr($i)
    }

    # The live region: `rows`, never more than $.rows of them, and `cursor`,
    # the cursor's row and column in them, or Nil when nothing is edited.
    # While editing: the input, then the stages line and the expr line. While
    # a submission runs: the submission, the stages and counts lines under
    # its lines, then the last rows of its output, as many as fit. The status
    # line ends it. Too tall, it is cut: the output tail goes first, then the
    # feedback lines, then the input keeps the rows around the cursor (a
    # running submission its first rows). The status line always stays.
    method live(--> Map:D) {
        my %status  = &!status ?? ((try &!status()) // Map.new) !! Map.new;
        my $current = $!transcript.current;
        my $status  = &!status && $!rows > 1;
        my $h       = ($!rows - ($status ?? 1 !! 0)) max 1;
        my @full;       # with the feedback lines
        my @bare;       # without them
        my @tail;       # the output, for its last rows
        my $cursor;
        if $!editing {
            my ($input, $at) = self!input-rows;
            $cursor = $at;
            @bare   = @$input;
            @full   = |@bare, |(self!feedback-rows(self!width($!prompt))
              if &!feedback && $!show-feedback && $!rows >= 12 && $!focus eq 'input');
        }
        elsif $current {
            my @stages = $!show-feedback && $!rows >= 12 ?? (%status<stages> // ()).list !! ();
            @stages = () unless @stages > 1;
            my @lines = self!lines($current, :commit);
            my $n     = $current.source.split("\n").elems;
            @full = self!source-rows($current, @lines[^$n], @stages, %status<counts> // Map.new);
            @bare = self!source-rows($current, @lines[^$n], (), Map.new);
            @tail = @lines[$n .. *].map({ self!wrap($_).Slip });
        }
        my @rows;
        if @full <= $h {
            @rows = |@full, |@tail.tail($h - @full);
        }
        elsif @bare <= $h {
            @rows = @bare;
        }
        else {
            my $top = $cursor ?? (($cursor[0] - $h + 1) max 0) min (@bare - $h) !! 0;
            @rows   = @bare[$top ..^ $top + $h];
            $cursor = ($cursor[0] - $top, $cursor[1]) if $cursor;
        }
        @rows.push: self!status-row(%status) if $status;
        Map.new: (rows => @rows.List, cursor => $cursor)
    }

    # The screen: `rows`, $.rows of them, and `cursor`, the cursor's row
    # and column, or Nil when it is off the screen or nothing is edited.
    method frame(--> Map:D) {
        my @rows;
        my @index;
        my $sel-row;
        my %status  = &!status ?? ((try &!status()) // Map.new) !! Map.new;
        my $current = $!transcript.current;
        my @stages  = !$!editing && $current && $!show-feedback && $!rows >= 12
          ?? (%status<stages> // ()).list !! ();
        @stages = () unless @stages > 1;
        for self!shown -> $e {
            $sel-row = @rows.elems
              if $!selected.defined && $e.index == $!selected;
            my @lines = self!lines($e);
            if @stages && $current && $e === $current {
                my $n = $e.source.split("\n").elems;
                @rows.append: self!source-rows($e, @lines[^$n], @stages, %status<counts> // Map.new);
                @rows.append: self!wrap($_) for @lines[$n .. *];
            }
            else {
                @rows.append: self!wrap($_) for @lines;
            }
            @index.push: $e.index while @index < @rows;
        }
        my $cursor;
        if $!editing {
            my $indent = self!width($!prompt);
            my ($input, $at) = self!input-rows;
            $cursor = ($at[0] + @rows.elems, $at[1]);
            @rows.append: @$input;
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
            @view.push: self!status-row(%status);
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
    # The submissions from $from on, for the scrollback when TEM stops, with
    # no selection or color but failures': with $leave full, the outputs in
    # full; folded, as they are shown; none, nothing.
    method plain(Int :$from = 0, Str:D :$leave = 'full' --> Str:D) {
        return '' if $leave eq 'none';
        $!transcript.entries.grep(*.index >= $from)
          .map({ self!lines($_, :plain, :folded($leave eq 'folded')).map(* ~ "\n").join })
          .join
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
