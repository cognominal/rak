# The cursor path falls back to token rules, not a partial parse

Superseded by [ADR 0013](0013-the-tentative-parse.md): a failed parse does leave a
partial tree, on the call stack at the moment of the error. The token rules below
remain as the last resort.

The [cursor path](../../GLOSSARY.md#cursor-path) comes from the feedback's whole parse
of the submission. When that parse fails, as it usually does while a line is typed,
irak matches single grammar rules (`variable`, `rak-pipe-sep`) at the cursor's token
instead. It does not recover a partial tree, because the grammar cannot give one.

## Why a whole parse gives nothing when it fails

- **A parse is all or nothing.** A Match tree is built bottom-up as rules succeed. A
  syntax error inside the grammar is a `panic` that throws `X::Syntax`, and nothing up
  the call stack keeps the Matches already made. Rules that fail by backtracking drop
  their cursors too. The exception keeps only the position where the parse stopped
  (the high-water mark), never the tree up to it.
- **NQP grammars have no error recovery.** Nothing skips the bad text and goes on, the
  way tree-sitter or an IDE parser does. Adding it would mean recovery points in
  `src/Rak/Grammar.nqp`'s statement and bracket rules, a fork of the parser's error
  handling.

## Why a single rule works

A token rule such as `variable` is local. It reads only the text in front of it and a
few dynamic variables that `TOP` normally sets (`$*LEFTSIGIL`, `$*IN-DECL`,
`$*RAK-SEMANTICS`, …). Given empty defaults for those, NQP's
`parse($text, :rule<variable>, :p($start))` matches it anywhere. The result is a real
Match: `sigil`, `twigil` and `desigilname` nodes, the grammar's own decision that `#n`
is a variable and `# x` a comment, and rak's `~`/`#` sigils. No regex copies the
grammar.

## What the fallback cannot know

A rule run in isolation has no context. It doesn't know it sits in a single-quoted
string, a regex or a declaration:

```
say '$a'      parses:   nibble → quote → value → …   (text, rightly)
say '$a' ~ (  no parse: sigil → variable              (wrong: it is text)
```

The empty defaults in place of the real dynamic variables can also change how a rule
behaves, so the fallback path is a best guess. It only ever covers the cursor's
token, and never the nodes above it: there is no assignment or statement in it.

## Considered options

- **Regexes for sigils and `|`.** This was the first cut. It duplicates the grammar, and
  drifts from it whenever the grammar changes.
- **Completing the input** (appending `)`, `}`, `"` … until it parses). The repair
  changes what the text means, and it can't fix a bad token in the middle.
- **Parsing only the statements before the failing one.** This gives real context
  there, but the cursor is usually in the failing statement itself.
- **Error recovery in the grammar.** This is the real fix, and the one the expr line
  will eventually want. It is a large change to a grammar that has to keep tracking
  upstream's (ADR 0003).
