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

# The help sections (rak-plans/features/help.md), in palette order: each
# names the grammar rules it is about, and has its text per irak language.
# Only English exists so far.
my @REPL-HELP-SECTIONS =
  Map.new((:name<pipes>, :rules(<rak-pipeline rak-stage rak-pipe-sep>), :text(Map.new((:en(Q«Pipes

In rak, | is always the pipe, never a junction: it gives what its left side
outputs to the stage on its right. Commands and rak stages mix.

  ^printf 'b\na\nb\n' | ^sort | ^uniq -c   commands: a Unix pipe
  git log --format=%an | ->unique         a command's output is lines
  <data.json | .users | map *.name;       rak stages only, as in jq
  @rows | sort-by size | get name | say   a variable starts it

What each stage gets:

  command        its standard input
  ->meth args    input.meth(args)
  .path          input.path, a dotty subscript
  { block }      the input as $_
  name args      the input as the last argument
  .              the input shown as JSON

Each stage gets the whole input, not one value at a time: use map for that.
A junction is written any(1, 2). The stages line, under the input, shows
what each stage reads and outputs.
»),))))),
  Map.new((:name<sigils>, :rules(<sigil twigil>), :text(Map.new((:en(Q«Sigils

A sigil starts a variable's name and says what it holds.

  $   a scalar: one value          my $n = 42
  @   an array: a list of values   my @a = 1, 2, 3
  %   a hash: keys and values      my %h = a => 1
  &   a routine, as a value        my &f = &say
  ~   rak: a native string         my ~who = 'Ada'
  #   rak: a native integer        my #n = 3

The rak sigils are the type: my Str ~s and my int #n are compile errors.

A twigil, after the sigil, says where the variable lives:

  $.x   an attribute, with its accessor   has $.x
  $!x   a private attribute               has $!x
  $*x   a dynamic variable                $*HOME

# is a sigil only before a name: "# " starts a comment.
»),))))),
  Map.new((:name<pairs>,
           :rules(<colonpair colonpair-variable quotepair key fatarrow term:sym<fatarrow> term:sym<colonpair>>),
           :text(Map.new((:en(Q«Pairs and adverbs

A pair is a key and a value. A colonpair used as a modifier is an adverb.

  a => 1         :a(1), the key is quoted
  :a(1)          a colonpair
  :a<x y>        :a(("x", "y")), quote words
  :a   :!a       :a(True), :a(False)
  :3rd           :rd(3)
  :$x  :@l  :%m  :&c    the key is the name: :x($x)
  :~s  :#n       the rak sigils too

Where they are used:

  f :x, :y(2)            named arguments, for sub f(:$x, :$y)
  f a, b, x => 1         => too, when the key is a bare word
  sub f(:$x) { }         a named parameter
  my %h = a => 1, b => 2 a hash from pairs
  (:a, :b)->Map          a Map from pairs
  %h.a:exists            subscript adverbs: :exists :delete :k :v :kv :p
  m:i/abc/  q:w/a b/     regex and quote adverbs
  \(1, :a)               a Capture: positionals and nameds

A pair's key and value: $p->key and $p->value. $p.key is a dotty
subscript and gives Nil.

After a naked word, an adverb modifies that word: f a :x is an error.
Write f :x a, or f a, :x.
»),))))),
  Map.new((:name<hotkeys>, :rules(()), :keys)),
  Map.new((:name<subscripts>, :rules(<postcircumfix dotty-name-sugar dotty-numeric-index dotty-sigil-index dotty-quote-sugar>), :text(Map.new((:en(Q«Subscripts

A subscript reads into an array, by position, or a hash, by key.

  @a[0]  @a[*-1]      the first, the last
  @a[1][0]            nested
  %h<a>  %h{'a'}      a key, a computed key
  %h<a b>             a slice: two values

rak adds dotty subscripts, after a dot:

  @a.1               @a[1]
  %h.name            %h<name>
  %h.'a b'           %h{'a b'}
  %h."$k"            %h{"$k"}
  %h.~k              %h{~k}, with my ~k
  @a.#i              @a[#i], with my #i
  %h.a.1             %h<a>[1], stacked
  %h.b.c = 3         an lvalue: creates b
  .5                 $_[5]; write 0.5 for the number

Adverbs work on both: %h.a:exists, %h.a:delete, @a.1:k.

A dot then a name is a subscript, not a method call: call methods with
->meth or .meth(). $p.key is Nil, $p->key the pair's key.
In a string, a dotty subscript is not interpolated: "{%h.a}".
»),))))),
  Map.new((:name<literals>,
           :rules(<number numish integer decimal-number quote circumfix value>),
           :text(Map.new((:en(Q«Literals

Numbers:

  42  1_000             Int
  0x1f  0b101  0o17     Int in base 16, 2, 8
  3.14  1/3             Rat: exact
  1e3                   Num: floating point
  2i  1+2i              Complex
  <42>  <1/2>           IntStr, Rat

Strings:

  'it\'s'               no interpolation
  "a $x {1 + 1}"        $x, @a[], %h<k>, "$x.uc()", {code}
  "hi ~s, n=#n"         the rak sigils too
  q:to/END/             a heredoc, up to a line END
  ls foo                rak: a naked word is a string

Lists of words:

  <a b c>               ("a", "b", "c")
  «a "b c" $x»          quoted words, interpolated
  q:w/a b/              words, with a quote adverb

Collections:

  (1, 2)  ()            List
  [1, 2]                Array
  { a => 1 }  {}        Hash
  set(1, 2)             Set
  1..3  1..^3  ^3       Range
  /ab+/  rx/a/          Regex
  \(1, :a)              Capture

Pairs have their own section.
»),))))),
  Map.new((:name<shell>,
           :rules(<rak-command rak-arg rak-piece rak-naked-word rak-tilde rak-alias rak-alias-word rak-redir statement-mod-redir redir-filename redir-naked-filename redir-quoted-filename redir-dquoted-filename redir-var-filename redir-url>),
           :text(Map.new((:en(Q«Shell and irak

Commands:

  ls -l @files {1+1}    a command: @files gives one argument each
  ^sort data.txt        ^ runs the program, not rak's sort
  my $out = (ls)        its standard output, as a Str
  ~(pwd)                the same
  $?  @?                the last exit status, and every command's
  cd dir  cd  cd -      builtins; type name lists its meanings
  alias ll=ls -l        ll src runs ls -l src

Redirections:

  say 1 >out            write, >>out to append, 2>err
  <in STMT              read $*IN from a file
  %h <data.json         load: decode the file into %h
  <data.json            load into $_

irak:

  Enter                 shows how irak reads the line
  Enter again           runs it
  $_                    the value of the previous submission
  - .a                  shows .a, keeps $_
  -                     alone: pins $_, again: unpins
  !n  !!n  !p           rerun n, n's value into $_, page again
  ~/.config/rak/init.rak    run before the first prompt

Spacing is syntax: >out is a redirection, > out a comparison.
ls as a table, select, sort-by, into: see the nushell section.
»),))))),
  Map.new((:name<nushell>, :rules(()), :commands(<ls drop get into reject select sort-by table>), :text(Map.new((:en(Q«nushell builtins

ls and the topical commands, named as in nushell, work on tables: lists
of hashes, which irak shows as a grid.

  ls                         name type size modified, sorted by name
  ls -la *.md                flags -a -l -s -f -d -D -m; ls -h for help
  ^ls                        GNU ls instead
  ls | sort-by size -r       sort the rows by a column; -r reverses
  ls | select name size      keep these columns, in this order
  ls | reject modified       remove columns
  ls | get name              one column, as a list
  ls | drop 2                remove the last 2 rows
  ls | drop column 1         remove the last column
  ls | table -w 60           the grid as a Str, at most 60 wide
  ls >files.yaml             the table as YAML; .json works too

A topical command takes what is piped into it, else $_. Yours too:

  sub top($n = 1) is topical { sort-by size -r | { $_->head($n) } }
  ls | top 3

JSON has no sizes, durations or dates; into converts strings, a value
in $_ or, given column names, those columns:

  into filesize              '1.2 MB', '1kib', or a number of bytes
  into duration              '1min 30sec', or nanoseconds
  into datetime              ISO 8601, or seconds since the epoch
  <r.json | into datetime t  the column t of each row

Settings, nushell's names, for instance in init.rak:

  $*RAK-CONFIG.table.mode = 'light'      rounded light compact ascii none
  $*RAK-CONFIG.filesize.unit = 'binary'  metric, binary, or a unit: MiB

They are commands only in command position: say get name calls Raku's
get. Write say (get name).
»),))))),
;

# The help sections and which one suits the cursor.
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
    has      @!row-index;        # the submission on each screen row, or Nil

    # the transcript
    has      $.selected;         # the selected submission's index, or Nil
    has Str  $.focus = 'input';  # input or transcript
    has Int  $!scroll = 0;       # rows scrolled up from the bottom
    has Bool $!reveal = False;   # bring the selection into view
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
            when 'page-up'   { self!scroll-by(+($!rows - 1)) }
            when 'page-down' { self!scroll-by(-($!rows - 1)) }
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
        my $action = ($!focus eq 'transcript' ?? self!action('transcript', $k) !! Nil)
          // self!action('input', $k);
        with $action { self!act($_); return Nil }
        $!focus eq 'transcript' ?? self!transcript-key($k) !! self!input-key($k)
    }

    method !transcript-key(Str:D $k) {
        given $k {
            when 'Ctrl-C'                 { self!to-input }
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
    method !lines($e, Bool :$plain, Bool :$folded --> List) {
        my $p    = $e.prompt;
        my $mark = $p.trim-trailing;
        my $sel  = !$plain && $!selected.defined && $e.index == $!selected;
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
        if (!$plain || $folded) && self!foldable($e) && !%!expanded{$e.index} {
            my $show = $!fold-show min $!fold;
            my $more = @body - $show;
            @lines.append: @body[^$show];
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
                # the running submission: under each line of its source,
                # the stages line and the counts line
                my $indent = self!width($e.prompt);
                my $start  = 0;
                for $e.source.split("\n").kv -> $i, $src {
                    @rows.append: self!wrap(@lines[$i]);
                    my @fields = self!stage-fields($src, $start, $indent, @stages);
                    @rows.append: self!stages-row(@fields),
                      self!counts-row(@fields, %status<counts> // Map.new) if @fields;
                    $start += $src.chars + 1;
                }
                @rows.append: self!wrap($_) for @lines[$e.source.split("\n").elems .. *];
            }
            else {
                @rows.append: self!wrap($_) for @lines;
            }
            @index.push: $e.index while @index < @rows;
        }
        my $cursor;
        if $!editing {
            my $indent = self!width($!prompt);
            # the input in the colors of its classes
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
