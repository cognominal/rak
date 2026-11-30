# `|` is always the pipe

In rak, an infix `|` is always the [pipe](../../rak-plans/features/pipelines.md), never
Raku's `any` junction. It pipes after any first stage: a command, a variable or any
expression, spaced or not (`(1, 2, 3)|->elems`), outside brackets, quotes and
regexes. A junction is written `any(…)`. A `|` that cannot be a pipe, as in a call's
arguments (`say(1 | 2)`), is a compile-time error that says so.

Before, whether `|` was the pipe depended on its position: a spaced `|` was the pipe
after a command, a load or a dotty subscript, and after a variable when the next word
could start a stage. It was a junction anywhere else, so `(1..5) | ->map(…)` built
`any(1..5, …)`. `|-`, the pipe that always worked, filled the gap.

## Considered Options

- **Keep the position rule and `|-`.** Rejected: a reader cannot tell a pipe from a
  junction without knowing the rule, and `|` is the pipe in every shell.
- **A new junctive infix, such as `|||` or `∨`.** Rejected: `|||` is easily misread
  beside `||`, and `∨` is hard to type. Junctions are rare in shell-like code.
- **A word infix, such as `1 anyof 2`.** Rejected: a new keyword for a rare need,
  when `any(…)` already exists.

## Consequences

- `|-` is gone: a pipe needs no second spelling.
- `$x == 1|2` pipes `$x == 1` into `2`; write `$x == any(1, 2)`, and
  `when any('a', 'b')`.
- `&` (all) and `^` (one) stay infixes: neither clashes with a pipe, and `^` is the
  command sigil only as a prefix.
- The slip stays: a `|` in term position, `f |@a` or `(|@a, 3)`, is the prefix `|`.
  So `$a |$b` pipes, while `f |$b`, after a bare word, slips.
- `||`, `+|`, `~|`, `?|`, `(|)`, a signature's `|c` and a regex's alternation keep
  their Raku meanings.
- Finding a pipeline after an expression scans the statement before parsing it,
  since a failed parse would still declare its variables. The scan tells a regex's
  `/` from a division, and a slip from a pipe, by what precedes them.
