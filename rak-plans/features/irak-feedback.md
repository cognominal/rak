# Irak dynamic feedback

Status: TBD, NEEDSPEC.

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

It shows session state only (the working directory, the last exit status, …), never
anything about the token under the cursor: that is the expr line's job. Its content is
TBD, for its own design session.
