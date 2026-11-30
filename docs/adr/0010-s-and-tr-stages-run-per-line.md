# s/// and tr/// stages run per line

A [pipeline stage](../../GLOSSARY.md#pipeline-stage) gets the whole upstream value, as
with Raku's `==>` ([pipelines](../../rak-plans/features/pipelines.md#stages)). A bare
`s///` or `tr///` stage is the one exception, a
[per-line stage](../../GLOSSARY.md#per-line-stage): it runs once per line or value of its
input, with `$_` set to it, and outputs `$_` after the change, as `sed` does. So
`ls | ^cat | s/./_/` changes the first character of every line. Before, it died with
"Cannot assign to an immutable value", since `$_` was the whole, immutable `Seq`.

## Considered Options

- **Any stage that changes `$_` in place runs per item** (`s///`, `tr///`, `.=uc`,
  `++$_`). Rejected: whether a stage is per item would depend on a property of its
  expression that is hard to see at a glance.
- **Any bare expression stage runs per item.** Rejected: `.path` is a dotty subscript
  in rak, not a method call, and walking the whole value is what it is for.
- **No exception: `| s///` is a compile-time error that points to `map { S/…/…/ }`.**
  Rejected: `s///` and `tr///` after a pipe are typed from sed habit, and changing the
  whole input in place has no use, since no later stage sees that `$_`.

## Consequences

- `S///` keeps the whole-input rule: it works on the input as one string.
- A substitution meant for the whole input is written in a block: `{ S:g/\n/ /}`.
- `tr` or `TR` followed by a delimiter (`tr/a/X/`) is a transliteration, never a naked
  string nor the `tr` command; `^tr` still runs the command.
