# Highlighting rak code

rak code is highlighted by what each word *denotes*, not by its token type. In rak the
same word can be a keyword, a routine call, an external command or a naked string,
depending on its context and on what is declared before it
([naked strings](naked-strings.md)). The highlighting shows the reading the
compiler will make, so a word that does not mean what the writer meant stands out
before anything runs.

Status: WIP, NEEDSPEC. The convention is implemented in irak (cognominal/rak#1, branch
`irak-feedback`) and in the terminal cheat sheet. The colors taken from vim-raku, the
`[highlight]` table of the irak config file
(`t/02-rakudo/rak/041-irak-highlight-config.t`) and the `string`, `number` and
`comment` classes (`026-irak-feedback.t`) and the cursor path on the expr line
(`026-irak-feedback.t`, `036-irak-tem.t`) are done.

The irak command that shows the cheat sheet is planned, and the open questions at the
end remain.

## The classes

The colors are the ones LazyVim shows for Raku. LazyVim has no Raku extra and no Raku
tree-sitter parser: the user's config loads [vim-raku](https://github.com/Raku/vim-raku)
(`~/.config/nvim/lua/plugins/raku.lua`), and its own `syntax/rak.vim` extends it for
`.rak`. Each class takes the color of the vim highlight group that vim-raku (or
`rak.vim`) gives the same kind of word.

| Class        | Example        | Vim group  | SGR      |
|--------------|----------------|------------|----------|
| keyword      | `if`, `my`     | Keyword    | `1;3;95` |
| routine      | `say`, `lines` | Function   | `34`     |
| builtin      | `ls`, `cd`     | (none)     | `1;33`   |
| command      | `^ls`, `git`   | (none)     | `1;4;33` |
| naked-string | `hello`        | String     | `32`     |
| string       | `'a b'`        | String     | `32`     |
| number       | `42`, `0x1f`   | Number     | `31`     |
| comment      | `# note`       | Comment    | `3;90`   |
| undeclared   | `$ctiy`        | Error      | `4;91`   |
| variable     | `$x`, `~s`     | Identifier | `3;96`   |
| path         | `/etc`, `>out` | Special    | `36`     |

The vim groups:

- **keyword** is vim-raku's `rakuDeclare`, `rakuConditional`, `rakuRepeat`: `Keyword`,
  bold italic in the theme.
- **routine** is `Function`. It is plain, not bold as in the theme, so that it does not
  differ from command by color alone.
- **builtin** and **command** have no group: vim-raku does not know irak's builtins
  nor external commands. They take the one bold hue left, yellow (`Type`'s look in
  the theme; rak code seldom names a type). A command is also underlined: what runs
  a program outside rak is told from what rak does itself without color.
- **naked-string** is `String`, as `rak.vim` links `rakNakedString`: a naked string is
  read as a `Str`, so it looks like one. What stands out is a word that is *not* a
  string, a routine or command, in its own color.
- **number** is `Number`, orange in the theme, which has no orange among its 16 colors:
  red is the nearest.
- **undeclared** is `Error`, bright red, plus the underline that keeps it apart without
  color.
- **variable** is `Identifier`, plus italic.
- **path** is `Special`, as `rak.vim` links `rakRedirOut`, `rakRedirIn`, `rakRedirApp`.

Operators and punctuation keep the terminal's default color, as `Operator` and
`Delimiter` do in the theme.

### How the colors were found

The theme is Omarchy's `aether`, whose nvim colors are the terminal's 16 colors
(`~/.local/state/omarchy/current/theme/kitty.conf`). A headless nvim resolved each
group: `Keyword` is `#ffa39a`, color 13, bright magenta; `Function` `#cf90a2`, color 4;
`String` `#cdb878`, color 2; `Identifier` `#ffe98f`, color 14; `Special` `#e8c07f`,
color 6; `Comment` `#8f7a67`, color 8; `Error` `#e8a086`, color 9. vim-raku was at
84a65c4. So the SGR codes name palette entries, not RGB, and follow the theme when it
changes. With LazyVim's default `tokyonight`, the same groups are purple, blue, green,
purple and cyan: the roles hold, the hues differ.

### What each class covers

- **keyword:** a word of the grammar (`if`, `for`, `my`, `sub`, …), including a `my`
  that irak inserted. The list comes from the grammar (`rak-keywords`).
- **routine:** a word that calls a routine, built in or declared earlier.
- **builtin:** a word in command position that runs one of irak's own commands:
  `ls`, `cd`, `type` and the topical builtins (`sort-by`, `select`, …,
  [tables](tables.md)), or an alias to one. A redirected `ls` (`ls >out`) runs
  GNU `ls`, so it is a command.
- **command:** a word that runs an external command, from its first character (`^` of
  `^grep` included) to the end of its name, or an alias to one. A word in command
  position that calls a rak routine (a topical user routine, an alias to a routine)
  is a routine. The class comes from what the command compiles to, so it is the
  same as what runs. The arguments of a builtin or command are not colored, except
  as strings, numbers and paths.
- **naked-string:** an unquoted word read as a `Str` literal.
- **string:** a quoted string, its quotes included, a word list (`<a b>`) and a regex
  (`/x/`), as vim-raku colors them. It is colored whole: the parse has no node inside
  an interpolating string, so `"a $b"` does not show `$b` as a variable.
- **number:** a numeric literal: `42`, `0x1f`, `3.5e0`.
- **comment:** a comment, from its `#` to the end of the line. The parse keeps no node
  for comments, so the grammar's `comment` rule is matched at each `#` that no other
  span holds; it tells a comment (`# n`) from the `#` sigil (`#n`). Only in a text
  that parses.
- **undeclared:** a variable that is not declared, at each of its occurrences.
- **variable:** a declared variable, with any sigil (rak's `~` and `#` included) and
  twigil (`$*OUT`), and a variable used as a redirection target (`>$f`). A
  contextualizer (`~(pwd)`, `$(…)`) is not a variable.
- **path:**
  - a redirection or load target (`>out`, `>>log`, `2>"e r"`, `<in`), always, quoted
    or not, URL targets included;
  - a command argument that reads as a path: absolute (`/etc`), from home (`~`,
    `~/x`), `.`, `..`, or with a `/` in it (`./a`, `b/c`). A bare `data.txt` is not
    identified: it could be anything.

## Rules

- **Denotation, not syntax.** The classes come from the parse of the whole text, with
  the declarations in scope: `hello` is a naked string, and a routine once
  `sub hello {}` is declared. When the parse fails, the
  [tentative parse](../../GLOSSARY.md#tentative-parse) colors the text before the
  error; past it, only keywords are colored.
- **The 16 ANSI colors only.** They follow the user's terminal theme, so the colors stay
  readable on light and dark backgrounds. No 256-color or RGB codes, in the defaults or
  in the config file.
- **Not by color alone.** keyword, routine-or-command and variable differ by more than
  color: keyword is bold italic, builtin bold, command bold underlined, variable
  italic, undeclared underlined (and red, and only on variables).
  A terminal without italic shows variables plain.
- **Each span ends with `\e[0m`.** Spans never nest and never span a line break.
- **`NO_COLOR`.** When the `NO_COLOR` environment variable is set to a non-empty value
  (https://no-color.org), nothing is colored.
- **One table of defaults.** The classes and their built-in codes are defined once, in
  `%irak-sgr` (`src/core.c/REPL.rakumod`). The input field reads its codes from the
  config file; the cheat sheet uses the built-in ones, so that the generated `.ans`
  does not depend on whoever builds it.

## The config file

irak reads the colors of the input field from the `[highlight]` table of the
[irak config file](../../GLOSSARY.md#irak-config-file),
`$XDG_CONFIG_HOME/rak/irak.toml`. At its start, when the file has no such table, irak
appends one holding the built-in codes, and creates the file if need be. So the colors
are where they are read from, ready to be changed, and a later start leaves them alone.
Its values are SGR parameters:

```toml
[highlight]
keyword      = "1;3;95"
routine      = "34"
builtin      = "1;33"
command      = "1;4;33"
naked-string = "32"
string       = "32"
number       = "31"
comment      = "3;90"
undeclared   = "4;91"
variable     = "3;96"
path         = "36"
```

- **Allowed parameters:** `0` to `9` (bold, dim, italic, underline, …), `30` to `37`,
  `39`, `90` to `97`, `40` to `47`, `49`, `100` to `107`, joined by `;`. An empty value
  leaves the class uncolored.
- **Errors:** an unknown class or a value with another parameter is noted
  (`irak: …/irak.toml: highlight.number must be SGR parameters of the 16 colors`) and
  left out; that class keeps its built-in code. So does a class the table leaves out.
- **Changes** are read at irak's next start.

## The expr line

The [expr line](../../GLOSSARY.md#expr-line) shows the
[cursor path](../../GLOSSARY.md#cursor-path) from the root down to the token under the
cursor, then what the token denotes:

```
my $a; $a = 1          cursor on the second $
comp-unit › statementlist › statement › EXPR › variable › sigil   variable $a
```

`variable` and `sigil` are in the variable color; `EXPR` spans `$a = 1`, a variable
and a number, so it keeps the default color. In a text that does not parse, only the
keywords have a class, so the open rules of the tentative parse stay uncolored:
`say '$a' ~ (` on the `a` ends in `value › quote › nibble`, all dim.

- **From the root.** The path is the one Alt-h uses for its
  [suggested entry](../../GLOSSARY.md#suggested-entry), read outermost first: the whole
  parse, else the tentative parse, else the token rules at the cursor.
- **A rule name in the color of what it parses.** A rule whose span holds one class
  only (`variable` and `sigil` over `$a`, `quote` and `nibble` over `'$a'`) is shown in
  that class's color. A rule whose span mixes classes or holds uncolored text
  (`statement`, `EXPR`) is dim, like the separators and the expr. So the line shows where in the tree
  the color of the token comes from.
- **Too long for the line.** The outer rules give way first: the path is cut from the
  left, with `…` in their place, and the innermost rule and the denotation always stay.
- **Past the error**, the path comes from the token rules alone and starts at the
  innermost rule they matched, with `…` before it: there is no root to show.
- **`NO_COLOR`** shows the same line without colors.

## Where it applies

### irak in TEM

The input is colored as it is typed: TEM asks the feedback at each change for the
stages and expr lines, and its spans (`irak-tem-feedback`, `REPL.irak-feedback` with
`:!declare`) color the input. So `$a = 1` shows `$a` as undeclared until a first
ENTER inserts `my`. A submission keeps the colors it had as the input, in the
transcript; the copy TEM leaves in the scrollback is plain. Without color (`NO_COLOR`,
`color = false`), nothing is colored.

### irak outside TEM

The first ENTER rewrites the line (inserting `my`) and colors it; see
[irak](irak.md) and the cheat sheet. The spans come from
`REPL.irak-feedback`, as `from`, `to` and `class` offsets into the line. The colors
stay until the line is edited (a known limitation: editing redraws the field without
them).

### The terminal cheat sheet

`rak-docs/CHEATSHEET.ans` is [CHEATSHEET.md](../../rak-docs/CHEATSHEET.md) for the terminal,
with its rak code highlighted. Read it with `less -R rak-docs/CHEATSHEET.ans`.

- **Source:** `CHEATSHEET.md` stays the only source. `make rak-cheatsheet` runs
  `tools/rak-cheatsheet.raku` through the `./rak` wrapper to regenerate the `.ans`, and
  `t/02-rakudo/rak/027-cheatsheet.t` fails when the `.ans` is out of date.
- **The analysis is irak's:** `REPL.irak-feedback` with `:!declare`, which colors
  without inserting `my`, so the examples are shown as written. The codes come from
  `REPL.irak-sgr`.
- **Code blocks** (` ```rak `) are analyzed as one text, so a `sub` declared on the
  first line makes a word a routine on the next ones. A block often holds one-line
  examples with no `;` between them, so when the block does not parse as written it
  is analyzed with a `;` after each line, then line by line, each line after the
  lines before it that parsed.
- **irak sessions** (` ``` ` blocks): only the text after a prompt (`> `,
  `[n] > `) is analyzed, not irak's answers.
- **Inline code**, in prose and in tables, is highlighted when it is a phrase (it
  holds a space), parses, and reads as more than naked strings: `ls -l`, `cd dir`.
  Anything else is bold. Out of context, a lone word would mislead (`NO_COLOR` would
  be a naked string), and so would a placeholder (`name args`, `{ block }`).
- **undeclared** is shown as **variable**: the examples leave out `my`.
- **Placeholders:** in inline code, an all-caps word (`STMT`, `LVALUE`) is not a naked
  string.
- **Lone words** in inline code: one that can only be a variable (`$_`, `$*OUT`,
  `%h`) is italic, one that can only be a path (`/etc`, `./rak`, `~/x`) is blue.
- **Comments** take the comment class, as in irak. A `#` starts a comment when it follows a space or starts the
  line, is not followed by a letter (that is the `#` sigil), and is not in a string.
- **The rest of the Markdown:** headings bold (levels 1 and 2 also underlined),
  bold stays bold (also across a line break), links are reduced to their text. In an aligned table (its
  separator row padded), each cell is padded back to its source width, so the
  columns stay aligned.
- **`NO_COLOR`:** the file always holds the codes; the planned irak command (`cheat`,
  perhaps `cheat redirection` for one section) strips `\e[…m` when `NO_COLOR` is set.

Making the cheat sheet found two bugs in irak's highlighting, both fixed:

- a signature with two parameters hung the analysis: the Match tree has a cycle
  (`param-sep` holds itself), so each node is now walked once;
- the operands of a list infix (`,` and rak juxtaposition) were not colored: they are
  positional children of the Match, which the walk skipped (`say foo bar` colored
  only `say`).

## Open questions

- Quoted strings and numbers are now colored, as vim-raku colors them. Does that drown
  the classes where rak differs (naked-string, command, undeclared)? If it does, the
  config file can blank `string` and `number`.
- Should the cheat sheet be rendered for the user's current terminal width rather than
  as written?
- Should the generated `.ans` be committed (as now, so it can be read without a build)
  or only generated and installed?
- Editors (a tree-sitter grammar or a Vim syntax file) cannot know the denotation of a
  word without the compiler. An LSP server built on `irak-feedback` could.
