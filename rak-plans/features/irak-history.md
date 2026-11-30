# irak: recalling submissions

Status: WIP — tested by `t/02-rakudo/rak/020-irak-bang.t`, except TAB.

## Spec

- `!n` ENTER re-runs the source of [submission](../../GLOSSARY.md#irak-submission) n.
- `!!n` sets `$_` to the value of submission n.
- Submissions are stored per session, capped at 1000.
- ↑/↓ history is kept in `$XDG_STATE_HOME/rak/history` (default
  `~/.local/state/rak/history`), see [the startup file](startup-file.md).
- `!n` TAB puts submission n's source into the edit buffer.
- ↑/↓ history does not wrap.
- `!n` and `!!n` are directives only when they are the entire line (surrounding
  spaces allowed). `"!0"` or `say 1; !0` is ordinary code.

## Notes

- n is the prompt number: `[n] >`.
- `!n` echoes the recalled source before running it, and the new run becomes a new
  submission. `!!n` prints nothing.
- Unknown n: `irak: no submission n`, `irak: no value for submission n`.
- TAB goes through the line editor's completion, which replaces the whole buffer.
  It is untested: Terminal::LineEditor waits for a cursor-position reply that
  script(1) never gives, so the test runs without a line editor.
- ↑/↓ needed no change: Terminal::LineEditor's history already stops at both ends.
- Implementation: `src/core.c/REPL.rakumod` (`%!irak-sources`, `irak-recall`,
  the directive check in `repl-loop`).

## History examples

Status: done (`REPL::HistoryExamples` in `src/core.c/REPL-TEM.rakumod`, tested by
`t/02-rakudo/rak/039-irak-history-examples.t`).

[History examples](../../GLOSSARY.md#history-example) are rak lines that irak puts on
the ↑/↓ history to teach a beginner one feature each. Each ends in a `# ` comment, in
the [irak language](../../GLOSSARY.md#irak-language), saying what it shows. Running one
unchanged is safe: the comment is only a comment.

- They come from the [command palette](palette.md) entry `History: add examples`, and
  are added automatically when the history file is empty. The welcome banner names
  `Alt-x` for the palette.
- They belong to the session: they are never written to the history file. Running one
  makes it an irak submission, which is saved as usual. Adding them again replaces the
  set.
- The first ↑ shows the first example: the set is pushed in reverse.
- **The tour.** Running a line recalled from a history example, edited or not, leaves
  the next example in the input, like readline's operate-and-get-next. So a pair whose
  second line reads the first's topic (`.langs.1` after a hash) keeps working. Recalling
  any other history entry ends the tour.
- They work with or without TEM, since only the history is involved; the palette that
  adds them on demand needs TEM.
- The examples ship in the CORE setting, one block per irak language (English, French,
  Russian), one example per line, in `%REPL-HISTORY-EXAMPLES` of
  `src/core.c/REPL-TEM.rakumod`. The first ten were vetted on 2026-11-30;
  [history-examples.en.rak](history-examples.en.rak) is their English source. A test checks that the code before the `# ` is the same in
  every language.
- The rak series comes first, then the Raku one; each goes from simple to complex.
  The Raku series is written in rak spelling (`->meth`), since it runs in irak.
