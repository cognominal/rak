# Irak dynamic feedback

Status: first cut in TEM (see [In TEM](#in-tem)); the rest TBD, NEEDSPEC.

This is linked to [TEM](./tem.md).

A full-screen mode makes room for dynamic feedback while the user edits a submission:
two lines below the submission, the [stages line](../../GLOSSARY.md#stages-line) and
the [expr line](../../GLOSSARY.md#expr-line), and a
[status line](../../GLOSSARY.md#status-line) at the bottom of the screen.

```
[4] > cat config.yaml | from-yaml | .servers | ^jq -c .
      _bytes→lines_   yaml→values  values→?  bytes→bytes
external command /usr/bin/cat
~/git/rak                                              exit 0
```

## In TEM

The stages line, the expr line and the status line work in [TEM](tem.md)
(its step 5). `irak-tem-feedback` in `src/core.c/REPL.rakumod` computes the
first two, and `REPL::TEM` draws all three.

- **Stages.** A field for each stage of each statement of the parse. A
  statement that is no pipeline is one stage. An external command reads and
  outputs `bytes`, and a rak stage after one reads `lines`. `from-x` reads `x`
  and `to-x` outputs it, `.` outputs `json`, `ls` outputs `table`, a load and a
  plain first stage read nothing (the field starts with `→`), and everything
  else is `values` in and `?` out.
- **What does not parse.** The parse gives no partial tree, so the fields come
  from cutting the input at its spaced pipes, outside quotes and brackets,
  with `?` for what they read and output. A piece is in shell syntax when its
  first word is a command.
- **The expr line** says what the token under the cursor is: a builtin, an
  alias and its text, a routine (`(core)` for the setting's), an external
  command and its path, a command not found, an argument, a naked string, a
  variable and the type of its value, an undeclared variable, a keyword, or a
  path and whether it is a file or a directory. With no token there, it shows
  the parse error, with `⚠`, once the cursor is at or past where the parse
  stopped.
- **Never running anything.** An input in which `BEGIN`, `CHECK`, `use`,
  `need`, `require`, `constant`, `macro` or `EVAL` appears as a word is not
  parsed at all, even in a string, and the expr line says so. The decision
  below allows `use` of a module already loaded; that is not done.
- **Width.** Each field is centred under its stage and takes half of each
  pipe gap. Its label shrinks from `in → out` to `in out`, to initials, then
  to the bare bar. The bar is a dim rule, `── yaml → values ──`, colored as
  its text, not its background: blue for shell syntax, green for plain. With
  `NO_COLOR`, it is `‾` for shell syntax and `_` for plain. A long input line that wraps
  gets fields only on its first row.

Not done: the unhuffed spelling, `table` beyond `ls`, and a routine's origin
(startup file or session).

## Decisions

- **Feedback never runs anything.** Both lines come from parsing the submission, never
  from running it. The parse refuses `BEGIN` and every `use` of a module the session
  has not already loaded; what depends on them shows as unknown.
- **While it doesn't parse.** Most of the time the submission being typed is incomplete.
  The feedback uses the parse as far as it got: fields for the stages before the point
  where it stopped, `?` after. With the cursor at or past that point, the expr line shows
  the parse error, shortened.
- **When the lines show.** Always, while a submission is being edited; they vanish when
  it is submitted. A key hides them, and they are hidden when the terminal has fewer than
  about 12 rows.

## stages line

The stages line is made of stage info fields, one for each
[pipeline stage](../../GLOSSARY.md#pipeline-stage) of the submission. A field tells
what its stage reads and what it outputs, and, by its color, the stage's syntax.

- **What a stage reads and outputs.** One of `bytes`, `lines`, `values`, a
  [format](../../GLOSSARY.md#format) name (`yaml`, `json`, …) where a pipe decodes or
  encodes one, `table` when the parse can tell, and `?` when it can't. A rak routine's
  output is often `?`.
- **Syntax is the color.** A stage in [shell syntax](../../GLOSSARY.md#shell-syntax)
  appears in blue, one in [plain syntax](../../GLOSSARY.md#plain-syntax) in green; the
  colors can be themed. The field does not spell the syntax out. With `NO_COLOR`, an
  overline (`‾`) marks shell syntax and an underline (`_`) plain syntax.
- **Width.** A field is as wide as the stage it documents, and sits under it. It may
  also take the half of each pipe gap next to it. With room to spare, it reads
  `_yaml → json_`, surrounded by underscores; with less, the arrow goes (`yaml json`),
  then the words shrink to their initials (`y j`). When even that does not fit, only the
  colored bar is left.
- **Multi-line submissions.** The stages line documents the line of the submission that
  holds the cursor, and only that line. A stage that spans several lines gets a field
  under its part on the cursor's line.

## expr line

It shows the kind of the token under the cursor and what it resolves to. That matters
most for a word, which may be a [naked string](../../GLOSSARY.md#naked-string), a
routine, a variable, a keyword, an alias, a builtin or an external command depending on
where it stands:

```
naked string "foo"
routine foo (startup file)
external command /usr/bin/foo
alias ll → ls -l
```

Later it will also show the expression's [unhuffed](../../GLOSSARY.md#unhuff)
spelling: how the expression under the cursor reads without rak's short forms. TBD.

## status line

It shows session state only, never anything about the token under the cursor: that is
the expr line's job. It takes the bottom row of the TEM screen (in [inline TEM](inline-tem.md#the-live-region),
the live region's last row) and is never hidden, not
by `Alt-f` and not on a short screen.

```
~/git/rak  irak-tem ──────────── [5] · mouse off · exit 1
```

- **Left:** the working directory, with `~` for home, and its git branch. The branch is
  read from `.git/HEAD` (or the HEAD a worktree's `.git` file points to), without
  running git, at most every second. A detached HEAD shows its short hash.
- **Right:** the next submission's number; the modes that are not the default
  (`mouse off`, `feedback off`); then the last exit status, red when it is not 0. While a
  submission runs, `running 3s` takes the status's place and counts the seconds, and
  the [counts line](tem.md#counts) under it shows its stages': TEM redraws four times a
  second for them.
- **When it does not fit,** the branch goes first, then the modes, then the number;
  then the directory is cut from the left (`…rak`).
- **Discreet:** dim text on the terminal's background, and a dim rule
  (`──────`) across the gap between left and right, so it reads as chrome. Color
  only where it tells something: the branch in magenta, `running` in yellow,
  and a failed status in red, not dimmed. With `NO_COLOR`, plain, and the gap
  is blank.
