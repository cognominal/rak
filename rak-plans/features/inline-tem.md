# Inline TEM

Status: done. The six steps of the [plan](#plan) are in: inline TEM is how irak
starts, and `IRAK_TEM=0` opts out. It replaces the full-screen [TEM](tem.md), whose
frame is now the transcript browser's.

[TEM](../../GLOSSARY.md#tem) as first built takes the alternate screen and redraws the
whole [irak transcript](../../GLOSSARY.md#irak-transcript) there. Inline TEM keeps irak
on the terminal's normal screen, as a shell is. irak redraws only its
[live region](../../GLOSSARY.md#live-region): the submission being typed or run, its
feedback lines and the status line, at the bottom of what it has written. When a
submission ends, irak [commits](../../GLOSSARY.md#committed-submission) it: writes its
prompt and output once, above the live region, and never touches them again. The
terminal's scrollback holds the session, and its scrolling, search and selection work
on it. The whole transcript, with every output whole, is one key away in the
[transcript browser](../../GLOSSARY.md#transcript-browser), on the alternate screen.

The decision and the options it rejected are in
[ADR 0014](../../docs/adr/0014-tem-draws-inline-on-the-normal-screen.md).

## Why

- **One buffer.** fzf, atuin and the palette open under the input on the same screen,
  instead of on the screen the shell left before irak started.
- **Agents can drive irak.** An alternate screen has no scrollback: tuios's
  `capture-pane --scrollback` returns only the current frame, `wait-for window-output`
  misses what was redrawn away, and `tuios run` needs OSC 133 marks that mean nothing on
  a redrawn screen. Committed submissions are ordinary scrollback text with OSC 133
  marks, as a shell's are.
- **The terminal does what it already does well.** Scrolling, search, selection and
  copy are the terminal's (or tuios's copy mode); irak no longer reimplements them for
  the whole session, nor hands a copy of the transcript back when TEM stops.

What is given up: a submission can no longer change once committed. That costs less
than it seems, since what used to change late is known at commit time (a failed
prompt turns red when the submission ends) or moves to the transcript browser (expand
a fold, pull a submission back into the input). [Later](#later) tuios may let irak
rewrite a committed submission.

## Decisions

### Screen

- **The normal screen.** TEM never takes the alternate screen for itself. The
  alternate screen is for the transcript browser, full-screen programs (`vi`, `less`,
  the pager), and fzf on a short screen.
- **Two parts.** Above, what irak has committed: frozen text, which scrolls into the
  scrollback as any output does. Below, the live region, which irak redraws.
- **The live region sits under the last commit,** as a shell prompt does. On a fresh
  screen it starts at the top and moves down as commits push it; once it reaches the
  bottom, commits scroll the screen. irak never pads with blank lines to pin it to the
  bottom.
- **Relative drawing.** irak does not know which screen row the live region starts
  on, and does not ask. It keeps the cursor at a known row and column of the live
  region and redraws by moving up to the region's first row (`CR`, `CSI n A`), writing
  each row followed by `CSI K`, then `CSI J` to erase what the region no longer covers.
  Each redraw is one write inside synchronized output (`?2026`). irak never writes
  `CSI 2 J` or `CSI 3 J`: some terminals push the visible rows into the scrollback on
  `CSI 2 J`.
- **The live region is never taller than the screen.** A row scrolled off the top
  cannot be reached by moving up, so the region is cut to fit: first the output tail
  shrinks, then the feedback lines go (as on a short screen), then the input shows
  only the rows around the cursor, as a scrolled multi-line edit. The status line
  always stays.

### The live region

From top to bottom:

| Row | While editing | While running |
|---|---|---|
| prompt and input | the edit | the submission |
| stages line | yes | yes |
| expr / counts | expr line | counts line |
| output tail | no | yes |
| status line | yes | yes |

- **Feedback lines** ([irak feedback](irak-feedback.md)) are as in full-screen TEM:
  under the input, hidden with `Alt-f`, absent on a screen of fewer than 12 rows.
- **The status line** is the live region's last row, which is the screen's last row
  only once the region has reached the bottom. Its content is unchanged
  ([status line](irak-feedback.md#status-line)), except that `mouse off` no longer
  shows (see [Mouse](#mouse)).
- **The output tail.** While a submission runs, its output streams into the
  transcript and the live region shows its last rows: every row left on the screen
  under the submission's own rows and above the status line. The tail grows with the
  output until the region fills the screen, then follows the last rows. Redraws are at
  most every 30 ms, as today.
- **Typed-ahead keys** go where they go today: to the command's pty while a command
  runs (rak-pty owns the keyboard), and into the next input otherwise.

### Committing

- **Enter runs the input, declared.** As the line editor's first `Enter` does, `Enter`
  puts `my` before the first use of an undeclared variable, then runs the input so
  rewritten: `$x = 1` runs as `my $x = 1`, and that is the source committed and kept
  in the transcript. The live feedback already showed what the line means, so one
  `Enter` is enough. An unfinished input, a blank one, `!n`, and one the analysis
  cannot read run as typed.
- **When.** A submission is committed once it has ended: succeeded, failed, or
  [interrupted](../../GLOSSARY.md#interrupted-submission). Nothing of it reaches the
  scrollback before.
- **How.** irak moves to the live region's first row, erases to the end of the screen,
  writes the committed rows as plain styled text (the terminal scrolls as needed),
  then draws the new live region under them. One synchronized write.
- **What.** The submission's prompt and lines, highlighted, the prompt red when the
  submission failed; then its output; then the dimmed `exit n` when an external command
  failed. The stages and counts lines are not committed: they described a submission
  being edited or run.
- **Folding at commit.** An output longer than `fold` rows (12; 0 never folds) is
  committed as a [folded output](../../GLOSSARY.md#folded-output), as TEM draws one
  today; `commit = 'full'` in the [irak config file](../../GLOSSARY.md#irak-config-file)
  commits outputs whole. A fold's marker names the key that reaches the rest
  (`Alt-k`). The whole output stays in the transcript, within its size budget (first
  and last 2000 lines, [as today](tem.md#decisions)).
- **Values are laid out at commit.** A rak value (a table, a hash) is rendered at the
  terminal's width when committed. A later resize does not lay it out again in the
  scrollback; the transcript browser does.
- **OSC 133.** The committed text carries the marks a shell sends: `A` before the
  prompt, `B` after it, `C` before the output, `D;n` after it with the exit status. The
  live prompt gets `A` and `B` once, when a new input starts, never on redraws, so a
  terminal or tuios sees each prompt once. `tuios run` typing a submission into an irak
  pane then sees it start and end as it does in zsh.

### fzf, atuin and the palette

- **On the same screen.** Completion (`Tab`), the
  [command palette](palette.md) (`Alt-x`, `F1`, `Alt-h`), the irak language menu and
  atuin's search (`Ctrl-R`) no longer leave TEM's screen. irak erases the live region
  below the input's last row, puts the cursor on the row under the input, and runs the
  program there in cooked mode. fzf keeps `--height=40% --layout=reverse` and gets
  `--min-height=10`; atuin gets `--inline-height` with the same row count.
- **The screen may scroll.** When too few rows are left under the input, fzf scrolls
  the screen up to make room, and leaves the cursor on the row it started on. irak
  draws relative to the cursor, so it redraws the live region from there. The rows
  above lost nothing: they only moved up.
- **A short screen gets the full-screen program.** On a screen of fewer than 15 rows,
  fzf runs without `--height` and atuin without `--inline-height`: they take the
  alternate screen, and the terminal gives irak's rows back unchanged when they exit.
  irak then redraws the live region.
- **After the program,** irak erases whatever it left under the input (fzf clears its
  rows itself, except with `--no-clear`) and redraws the live region.

### Full-screen programs and the pager

- **Handed over as a shell would.** A command that switches to the alternate screen
  (`vi`, `less`, `top`, `ssh` into a full-screen program) is recognised by rak-pty,
  as in [TEM's step 3](tem.md#plan), which from then on relays all its output to the
  terminal, what it writes once back on the normal screen included. So irak writes
  the submission's prompt and source rows (OSC 133 `A`, `B`), erases the rest of the
  live region, and stops drawing. When the command ends, its output is committed
  under what it wrote (`C`, `D`), then the live region is drawn under that. The
  transcript notes "(full screen)" and the exit status.
- **The pager** (`Alt-o`, or `p` in the browser) runs `RAK_PAGER` on the alternate
  screen, as today.
- **A command that draws on the normal screen with cursor motions** (a progress bar,
  a spinner) is drawn by irak from the styled lines Terminal::ANSIParser makes of its
  output, as today. Only the final state is committed.

### The transcript browser

- **What.** The full-screen TEM renderer, kept for looking back: the whole transcript
  on the alternate screen, every output foldable and expandable in place, values laid
  out again at the current width.
- **Opening it.** `Alt-k` from the input, between submissions. It opens with the last
  submission selected and the screen scrolled to the bottom. `PgUp` from the input
  opens it scrolled one page up. Not while a submission runs: its keys belong to it.
- **In it.** The [keys of TEM](tem.md#keys) with the focus on the transcript: `k` and
  `j` select, `Tab` / `Enter` / `o` fold or expand, `p` / `Alt-o` the pager, `y` /
  `Alt-y` copy through OSC 52, `PgUp` / `PgDn` and `^b` `^f` `^u` `^d` scroll.
- **`/` searches** the sources, outputs and errors, case aside, folded text
  included. The search typed shows on the status line; `Enter` selects the nearest
  submission above that has it, `Esc` gives it up. `n` searches up again, `N` down.
  The status line says `no match` until the next key. A search does not wrap.
- **Keys for other programs leave it first.** fzf and atuin take their own
  alternate screen from the browser, whatever its size; `^Z` closes the browser
  before irak stops.
- **Leaving it.** `Esc` or `q` goes back to the normal screen, which the terminal
  restores; irak redraws the live region. `i` or `Alt-Enter` goes back with the
  selected submission pulled into the input. A lone `ESC` is the Escape key when no
  byte follows it within 50 ms; before, Terminal::LineEditor waited for the next key
  and read the pair as `Alt-<key>` (irak's patch to it, in
  `tools/build/rak-line-editor-patches/`).
- **What the browser changes stays there.** Expanding a fold in the browser does not
  change the scrollback: the committed text is what it was.

### Mouse

- **No mouse reporting on the normal screen.** The wheel scrolls the terminal's
  scrollback, and selection is the terminal's, as in a shell.
- **The browser reports the mouse** (`?1000` in SGR encoding `?1006`): a click
  selects a submission, a click on the selected one folds or expands it, the wheel
  scrolls three rows a notch. `Alt-m` in the browser turns it off, to select text with
  the terminal, and the browser's own status line says `mouse off`.

### Keys

Only the keys that change from [TEM's table](tem.md#keys):

| Key | Before | Inline |
|---|---|---|
| `Alt-k` | select last | open browser |
| `S-PgUp` | select last | terminal's |
| `PgUp` | scroll | open browser |
| `PgDn` | scroll | nothing |
| `Alt-m` | mouse | browser only |
| `Alt-o` | pager | pager |

- `Shift-PgUp` is left out of the defaults: most terminals scroll their own scrollback
  with it and irak never sees it. It can still be bound to `browser` in
  `[keys.input]`.
- `Alt-o` and `Alt-y` from the input act on the last submission, as they do with no
  submission selected today.

### Resize

- **The live region is redrawn at the new width.** irak moves up by the rows the
  region had, counted at the old width, and redraws.
- **Committed rows are the terminal's.** Some terminals reflow them, others cut them.
  When a terminal reflows the live region too, the count of rows to move up may be
  wrong and a stray row may stay above the new region. That is accepted: the next
  commit writes below it, and the browser shows the transcript clean. Each terminal of
  the [test matrix](#tests) records which it does.

### Signals and leaving

- `^C`, `^\` and the `^C again to quit irak` warning are as in
  [TEM](tem.md#decisions).
- **`^Z`** erases the live region, restores cooked mode and suspends irak; `fg`
  redraws the live region where the cursor is.
- **Leaving TEM** (the `tem` builtin, `exit`, end of input) erases the live region and
  leaves the cursor at the start of its first row. Nothing is printed: everything that
  ended is committed already. The submission that turns TEM off is committed first.
- **Turning TEM on mid-session** with `tem` commits nothing old: what came before is
  in the scrollback already, written by the line editor.

### Turning it on

- **Default.** Inline TEM is how irak starts when its input and output are a terminal,
  `TERM` is not `dumb`, and rak-pty exists (so not on Windows).
- **Opting out.** `IRAK_TEM=0` in the environment, or `tem = false` in the irak config
  file, starts irak with Terminal::LineEditor, as before TEM. The environment wins over
  the file. The `tem` builtin still turns TEM on or off mid-session.
- **Tests** that drive irak through `script` or a pipe set `IRAK_TEM=0` when they test
  the line editor, as `041-irak-highlight-config.t`, `032-irak-atuin-search.t` and
  `033-irak-complete.t` do; those that set `RAKUDO_LINE_EDITOR=none` get no TEM
  anyway. `IRAK_TEM=1` is no longer needed and stays accepted.

### Settings

In the [irak config file](../../GLOSSARY.md#irak-config-file):

| Key | Default | Meaning |
|---|---|---|
| `tem` | `true` | start in TEM |
| `fold` | `12` | fold past this |
| `commit` | `'folded'` | or `'full'` |

- `leave` goes: inline TEM has nothing to hand back. An irak config file that still
  sets it gets the usual report for an unknown key, which names `commit`.
- A wrong value is reported once and left out, as for the other keys.
- `[keys.input]` gains `browser` (default `alt+k`); `transcript` is kept as a synonym
  of it. `PgUp` stays bound to `page-up`, which from the input opens the browser one
  page up.

## Plan

On a branch of its own (`irak-inline-tem`), in steps that can each be merged. All
six are done.

1. **The model.** Split what `REPL::TEM` lays out into the live region and the
   committed rows: a method that gives the rows to commit for a finished submission
   (folded or full), and one that lays out the live region for a screen size, cut to
   fit. Tested on the in-memory screen, as TEM is today.
2. **The driver.** In `REPL.rakumod`, inline drawing: relative redraws, commits,
   synchronized output, OSC 133 on committed text, resize, `^Z`, leaving. No
   alternate screen.
3. **Running submissions.** The output tail and the counts line in the live region;
   rak-pty's output; a full-screen hand-over writes the source rows first, as a shell.
4. **fzf, atuin and the palette inline,** with the 15-row rule. `!tem-hand-over`
   splits into the inline hand-over and the alternate-screen one.
5. **The transcript browser,** from today's full-screen renderer: `Alt-k`, `PgUp`,
   the mouse there only, `/` search, `Esc`, pull into the input. Done: the browser
   opens and closes as the focus goes to the transcript and back.
6. **Settings and default.** `tem` and `commit` in the config file, `leave` dropped,
   inline TEM the default, `IRAK_TEM=0` the opt-out. Full-screen TEM's drawing code
   goes, but for what the browser uses. Update [TEM](tem.md),
   [irak feedback](irak-feedback.md), [paging](paging.md) and the tutorials. Done,
   with `Enter` adding `my` as the line editor does
   ([Committing](#committing)).

## Tests

- **Model tests** (step 1), as today: lay out the live region and the committed rows
  for given screen sizes and transcripts, and compare them as text. A short screen
  (5, 10, 14, 15 rows), a narrow one, a multi-line input taller than the screen.
- **A screen emulator for the driver.** A small test-only terminal in Raku that
  implements what irak writes on the normal screen (`CR`, `LF`, `CSI A`, `CSI K`,
  `CSI J`, SGR, `?2026`) and keeps a scrollback. Tests compare its scrollback and
  screen as text, never the escape output. They check: commits end up in the
  scrollback once each, in order; the live region never leaves a stray row; a commit
  taller than the screen; folded and full commits.
- **tuios smoke tests,** in a real pane. fzf and atuin ask the terminal where the
  cursor is (`CSI 6 n`), which `script` and the screen emulator cannot answer, so
  their hand-over is tested only there:
  - after three submissions, `capture-pane --scrollback` shows them committed, with a
    failed one's prompt red;
  - `tuios run` in an irak pane returns a submission's output and exit status;
  - `Tab` with several candidates in a 40-row pane opens fzf under the input, and in a
    10-row pane full screen; after each, the live region is whole and the rows above
    unchanged;
  - `Alt-k` opens the browser and `Esc` comes back to an unchanged screen (also a
    session test); `p` from it and the pager's `q` come back to it;
  - a resize while editing.
- **Terminal matrix,** by hand before the default changes: tuios, kitty, alacritty,
  foot, ghostty, wezterm, and tmux inside one of them. For each: resize behavior,
  `Shift-PgUp`, fzf inline, synchronized output.

## Later

- **tuios could rewrite a committed submission.** A private escape sequence, offered
  by tuios, that replaces the text between two OSC 133 marks in its scrollback. With
  it, irak could expand a fold or recolor a prompt in place, as full-screen TEM did.
  irak would use it only when `$TUIOS_ENV` is `1` and tuios says it supports it. An
  upstream proposal, tracked in pr-drafts; nothing in this spec depends on it.
- **The browser in a pane beside irak.** In tuios, `Alt-k` could open the transcript
  in a split pane instead of the alternate screen, leaving irak's screen in view. That
  pane would be a first second renderer of the transcript, before the notebook.
