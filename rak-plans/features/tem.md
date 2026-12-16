# TEM

Status: done. Full-screen TEM, built opt-in on the `irak-tem` branch, is replaced by
[inline TEM](inline-tem.md), which draws on the normal screen and is how irak starts
([ADR 0014](../../docs/adr/0014-tem-draws-inline-on-the-normal-screen.md)). Its
full-screen frame is now the transcript browser's. The decisions marked *superseded*
below are replaced there; the others still hold.

In [TEM](../../GLOSSARY.md#tem) (terminal editor mode), the irak prompt draws its
[irak transcript](../../GLOSSARY.md#irak-transcript) full screen. A past submission can
then still change after it was shown: its prompt turns red when it failed, and a
[folded](paging.md) output expands in place when clicked. TEM is also what makes
[dynamic feedback](irak-feedback.md) on the submission being typed possible.

## Decisions

- **Alternate screen.** *Superseded by [inline TEM](inline-tem.md#screen).* TEM takes the alternate screen and redraws it from the
  transcript, so any past submission can change however far back it is. Redrawing only
  the visible rows of the normal screen would freeze whatever has scrolled off. TEM
  provides its own scrolling and search, since the terminal's scrollback no longer sees
  the session.
- **irak keeps the transcript itself.** From the first submission, in every mode, irak
  records each submission's prompt, outcome and output as it writes them. When TEM
  starts, mid-session or not, it draws everything before it from that record.
- **Why not read the screen back.** The kernel never stores output: the pty passes it
  to the terminal emulator and keeps nothing. Only the emulator holds it, and no
  standard escape sequence lets a program read it back. xterm's is usually disabled for
  security, kitty and wezterm offer it only through their own remote control, and tuios
  can read a pane. A transcript irak owns works on every terminal. It also knows where
  each submission starts and ends and whether it failed, which the screen's text does
  not.
- **Leaving TEM.** *Superseded by [inline TEM](inline-tem.md#signals-and-leaving).* Leaving the alternate screen brings back the terminal's scrollback
  untouched. TEM then prints a plain copy of the transcript there, so the session stays
  in the scrollback.
- **Typed-ahead input survives the switch.** When irak turns `ICANON` off, Linux makes
  the pending, already-edited characters readable in raw mode
  (`n_tty_set_termios` in `drivers/tty/n_tty.c`). Characters erased before the
  switch are gone. Terminal::LineEditor enters raw mode with `DRAIN`, which keeps
  unread input (`TCSAFLUSH` would discard it). TEM's first read starts its edit buffer
  with those bytes.
- **The transcript is a model, not a screen.** The transcript is its own module, apart
  from TEM: it holds the submissions and their outputs, sends events (submission
  started, output chunk, finished with its outcome) and serialises to JSON. TEM is one
  renderer of it; a notebook (a Svelte app, possibly in Tauri) is meant to be another.
  No wire protocol yet: it waits for that second front end.
- **Values stay values.** An output that is a rak value (a table, a hash) is kept as the
  value and rendered when drawn, so a table lays itself out again when the terminal is
  resized. External commands' output is kept as styled text.
- **External commands run on a pty.** irak gives each external command a pty of its own,
  so it still sees a terminal (colors, column layout), and turns what it writes into
  styled lines with Terminal::ANSIParser. Full-screen programs (`vi`, `less`, `ssh`,
  `top`, or any that switches to the alternate screen) are handed the terminal instead:
  TEM leaves its screen, restores cooked mode, and on return the transcript notes only
  that the program ran and its exit status. irak does not become a terminal emulator.
- **Live output.** A running command's output streams into its submission, following
  the tail; when it ends, the output folds if it is long ([paging](paging.md)). While it
  runs, `^C` goes to the command, and a new submission waits for it to end.
- **Size.** Each output keeps its first and last 2000 lines and marks the gap. Past an
  overall budget, the oldest outputs are dropped first, never their submissions.
- **A failed prompt.** A failed submission's own prompt turns red. The next prompt stays
  normal: outside TEM it turns red only because the failed one can no longer change.
- **Folding replaces the pager.** A long output shows folded, as its summary, and a key
  or a click expands it in place. Another key opens it in `RAK_PAGER`. TEM never opens
  the pager on its own.
- **What TEM shows and what it hands back are two settings.** *Superseded: `leave` goes,
  `commit` replaces it ([inline TEM](inline-tem.md#settings)).* `fold` is the length past
  which an output folds (12; 0 never folds). `leave` is what the scrollback gets when
  TEM stops: `full` outputs (the default), `folded` as shown, or `none`.
- **`^C` interrupts the whole submission.** While a submission runs, TEM keeps the
  terminal raw and reads `^C`, `^\` and `^Z` itself, wherever the submission is: a
  command on rak-pty, a builtin, or a pipeline that mixes them. The submission's
  external commands share a process group that gets the signal. MoarVM cannot stop a
  running thread, so rak code stops cooperatively: pipeline stages and long builtins
  check a flag and throw `X::Interrupted`. The submission ends failed, as an
  [interrupted submission](../../GLOSSARY.md#interrupted-submission). A second `^C`
  before it ends shows `^C again to quit irak` on the status line; a third exits.
- **`^\`** sends `SIGQUIT` to the submission's commands and acts as `^C` on rak code;
  it never dumps irak's core.
- **`^Z` suspends irak**, as any program a shell runs: TEM leaves its screen cleanly and
  redraws it after `fg`. Job control inside irak (`jobs`, `fg`, `bg`) is for later.
- **A running pipeline shows its progress.** While a submission runs, its stages line
  stays under it, and the [counts line](../../GLOSSARY.md#counts-line) takes the expr
  line's place, with, under each stage, the lines or values it output so far:
  `── 48211 ──  ══ 120 ══  ────`. See [Counts](#counts).
- **The irak config file.** Keys and display settings live in
  `$XDG_CONFIG_HOME/rak/irak.toml`, the [irak config file](../../GLOSSARY.md#irak-config-file),
  beside the startup file, in tuios's style:

  ```toml
  tem         = true
  fold        = 12
  commit      = 'folded'
  color       = true
  count-pipes = false

  [keys.input]
  browser = ['alt+k', 'shift+pgup']
  pager   = ['alt+o']

  [keys.transcript]
  pager = ['p']
  ```

  It runs no code, so a broken `init.rak` does not lose it. It is read at startup and
  when TEM starts; environment variables (`NO_COLOR`, `IRAK_TEM`) override it. rak's
  TOML reader starts with the subset it needs: tables, strings, integers, booleans and
  arrays of strings.
- **Default keys stay clear of multiplexers.** *`Shift-PgUp` left the defaults with
  [inline TEM](inline-tem.md#keys), and `Alt-k` opens the transcript browser.* tuios, zellij and wezterm take `Alt-↑`,
  `Alt-↓`, `Alt-←`, `Alt-→`, `Alt-n` and `Alt-p` for their panes, so TEM's defaults
  avoid them: `Alt-k` or `Shift-PgUp` enters the transcript, and `Alt-o` opens the
  pager from the input.
- **Only the input is editable.** The transcript can be navigated and acted on (expand,
  copy, pull a past submission into the input), but only the current input is edited.
  Editing past submissions in place would break what `$_` and history mean.
- **irak's own input editor.** TEM draws the input itself, with irak's own multi-line
  editor: it keeps irak's keymap, history, atuin and completion, and a multi-line
  submission is edited as such rather than through continuation prompts. fzf and atuin
  run through the same hand-over as full-screen programs.
- **Mouse.** *Superseded: the mouse is on only in the
  [transcript browser](inline-tem.md#mouse).* Keys move between submissions and fold or expand them. The mouse is on by
  default (SGR reporting, `?1006`) and a key toggles it. Since mouse reporting takes the
  terminal's own selection, irak copies through OSC 52.
- **Opt-in first.** *Superseded: TEM becomes the default,
  `IRAK_TEM=0` opts out ([inline TEM](inline-tem.md#turning-it-on)).* Terminal::LineEditor stays as the line editor outside TEM, and as the
  fallback where TEM can't run (a dumb terminal). TEM starts opt-in and becomes the
  default once it is stable.
- **Session only.** The transcript lasts for the session. Saving and reopening
  transcripts belongs to the notebook.

- **Turning it on.** *Superseded, as above.* `IRAK_TEM=1`, which the startup file can also set, starts irak in
  TEM. The `tem` builtin turns TEM on or off mid-session; the transcript, recorded from
  the first submission, gives TEM everything before it.

## Counts

While a submission runs, its stages line stays under each line of it, and the counts
line under that, where the expr line is while editing; the output follows. The
counts line has a field under each stage of the stages line:

- **Each pipeline counts in its own fields.** A line with two statements has the
  fields of both pipelines; those of a pipeline not started yet are empty (`────`).
- **A count is of lines or values.** What rak reads from a command counts its lines;
  what a rak stage outputs, its values; the last command's output, the lines it wrote.
- **A stage still running is yellow**, or ruled with `═` without color. Final counts
  stay until the submission ends; then the line goes.
- **The runs of a stage add up**: a pipeline in a loop, or in a sub called twice,
  counts all its runs in the same fields.
- **A command feeding a command shows `?`.** The data goes from one to the other
  without irak seeing it. With `count-pipes = true` in the irak config file, rak
  relays it, in blocks as they come, and counts their lines; the default is `false`.
- **Only what the submission's text shows.** A pipeline nested in the submission (in
  parens, in a loop's block) has its fields; a pipeline in a sub defined elsewhere
  has none, nor has a statement that is not a pipeline.
- **A count that does not fit its field is shortened**: `48k`, `3M`.
- **Not on small screens**: the lines need 12 rows or more, two stages or more, and
  the feedback on (`Alt-f`).

## Keys

From the input, Alt keys act on the transcript; once the focus has left the input, bare
vi-style keys work too.

| Key | Vi | Action |
|---|---|---|
| `Alt-k` `S-PgUp` | `k` `j` | select sub. |
| `Tab` `Enter` | `o` | fold/expand |
| `Alt-o` | `p` | pager |
| `Alt-y` | `y` | copy |
| `Alt-Enter` | `i` | to input |
| `PgUp` `PgDn` | `^b` `^f` | page |
| | `^u` `^d` | half page |
| `Alt-f` | | feedback |
| `Alt-m` | | mouse |
| `Alt-x` `F1` | | palette |
| `Alt-h` | | help |
| `Esc` | `Esc` | back |

- `Alt-k` or `Shift-PgUp` selects the last submission, which moves the focus to the
  transcript; `k` and `j` then select the previous or next one.
- On a selected folded output, `Tab` or `Enter` expands or folds it. In the input, `Tab`
  stays completion.
- `Alt-o` opens the selected output in the pager, or the last one when none is
  selected; `Alt-y` copies it through OSC 52.
- `Alt-Enter` pulls the selected submission into the input.
- `Alt-x` or `F1` opens the [command palette](palette.md) (`palette` in `[keys.input]`);
  `Alt-h` opens it on the help sections (`help`).
- `PgUp` and `PgDn` scroll the transcript; laptops give them as `Fn-↑` and `Fn-↓`.
- `Alt-f` hides or shows the [feedback lines](irak-feedback.md); `Alt-m` toggles the mouse.
- `Esc` gives the focus back to the input.

## Plan

On the `irak-tem` branch, in steps that can each be merged:

1. The transcript module records submissions in today's irak, with no visible change.
   Done: `REPL::Transcript` in `src/core.c/REPL-TRANSCRIPT.rakumod`. irak's `$*OUT`
   writes into it through a tee, and the pager's hold through its own copy. A value
   irak shows and an error are kept as such, not as output; the dimmed `exit n` is
   kept as the status. `RAKUDO_IRAK_TRANSCRIPT=<file>` writes it as JSON when the
   session ends, for tests and debugging. External commands still write to the
   terminal directly, so their output reaches the transcript only with step 3.
2. The TEM renderer and input editor, the red own prompt, and folding.
   Done, opt-in with `IRAK_TEM=1`: `REPL::TEM` in `src/core.c/REPL-TEM.rakumod`
   is the model. It lays out the transcript and the input as screen rows, and edits
   the input and moves through the transcript, one key name at a time. REPL.rakumod
   gives it the alternate screen, raw keys from Terminal::LineEditor, and whole
   frames drawn with synchronized output. While a submission runs, `$*OUT` and
   `$*ERR` go only into the transcript, which redraws at most every 30 ms. The keys
   of the table above work. An incomplete
   submission stays in the input as one multi-line edit. Enter submits it;
   Alt-Enter adds a line. Tab is irak's own completion (paths, selectors,
   methods, `!n`): several candidates go to fzf, which gets the terminal as the
   pager does, and Tab cycles through them where fzf is missing. Leaving TEM
   prints a plain copy of the transcript: the submissions made in TEM, since the
   earlier ones are in the scrollback already. Also done:
   - the `tem` builtin, alone on a line, turns TEM on or off mid-session;
   - Ctrl-R runs atuin's search, which gets the terminal as fzf does;
   - when the transcript is scrolled up, the bottom row says how many rows are
     below;
   - while a rak submission runs, the terminal's echo is off, so keys typed
     ahead no longer land on TEM's screen; rak code that reads the terminal then
     sees no echo either;
   - widths are terminal columns: a wide character (East Asian wide, emoji)
     takes two, a combining mark none, and one that does not fit at the end of
     a row wraps whole.

   Ctrl-R and the echo have no automatic test.
3. pty capture, and the hand-over to full-screen programs.
   Done: `rak-pty` (`src/rak-pty/rak-pty.c`), a small C helper built next to
   `rakudo-m` and installed in `bin/`, runs the command on a pty of its own with
   the terminal's size. In TEM, `RAK-RUN-COMMAND` hands it every command whose
   output would reach the terminal, and its output goes into the transcript. A
   command fed by a rak value (`@lines | ^sort`) reads it through a pipe, and
   one fed by a command or a file reads that. While the command runs, rak-pty
   owns the keyboard: the keys go to the command's pty, so `^C` interrupts it.
   When the command exits, rak-pty takes back the keys it did not read and irak
   replays them into its next prompt, as a shell gets the keys typed ahead; they
   are also echoed into the command's output, as on a terminal. When the
   command switches to the alternate screen, rak-pty tells irak, which stops
   drawing, and relays the terminal directly until the command ends; the
   transcript notes "(full screen)". Not done yet:
   - a full-screen program is recognised only by its switch to the alternate
     screen, not from a list of names;
   - Windows has no rak-pty: commands write to the terminal as before.

   `make install` copies rak-pty into the prefix's `bin/`, where an installed
   `rakudo` finds it beside itself, and the `rak` launcher with it.
4. Mouse and OSC 52.
   Done. While the input is edited, the terminal reports the mouse (`?1000`, in
   SGR encoding `?1006`): a click selects the submission on its row, a click on
   the selected one folds or expands it, a click on the input goes back to it,
   and the wheel scrolls three rows a notch. `Alt-m` turns the mouse off, to
   select text with the terminal. Reporting stops while a submission runs, so
   that its reports reach neither the command nor rak code reading the
   terminal: the wheel does not scroll then. `Alt-y`, or `y` with the focus on
   the transcript, copies the selected output without its colors, or the last
   one when none is selected, through OSC 52. tuios passes OSC 52 only from the
   focused pane (`osc52_write = 'focused'`).
5. The stages line, the expr line and the status line
   ([irak feedback](irak-feedback.md)).
   Done, as a first cut: while the input is edited, the two lines sit under
   it and follow each key. `irak-tem-feedback` in REPL.rakumod parses the
   input without running it, and `REPL::TEM` lays the fields out under the
   cursor's line. `Alt-f` hides them; a screen of fewer than 12 rows has none.
   The bottom row is the [status line](irak-feedback.md#status-line), never
   hidden: the directory and its git branch, the next submission's number,
   the modes that are not the default, and the last exit status, or how long
   the running submission has run. What
   [irak feedback](irak-feedback.md#in-tem) leaves for later is listed there.

6. Signals, settings and keys.
   Done, from the decisions above:
   - while a submission runs, TEM reads `^C`, `^\` and `^Z`. On a command,
     rak-pty passes them to its process group. On rak code, `^C` and `^\` set
     the interrupt flag, which pipeline stages, lazy pipelines and the lines of
     a command check, throwing `X::Interrupted`; the status line says the
     submission is stopping, and a second `^C` warns `^C again to quit irak`
     before a third exits with 130. `^Z` leaves TEM's screen and suspends irak;
     `fg` redraws it;
   - the irak config file, read by `Rakudo::Internals::RakTOML`, the first piece
     of rak's TOML reader (`src/core.c/Rakudo/Internals/RakTOML.rakumod`), with
     `fold`, `leave`, `color`, `count-pipes` and `[keys.input]` / `[keys.transcript]`. A key
     binding names an action of the table above: `transcript`, `prev`, `next`,
     `fold`, `pull`, `pager`, `copy`, `page-up`, `page-down`, `half-up`,
     `half-down`, `input`, `feedback`, `mouse`; keys are written as tuios writes
     them (`alt+k`, `shift+pgup`) or as Terminal::LineEditor does (`Alt-k`). A
     wrong setting or binding is reported and skipped, and the rest applies;
   - the new default keys, `Alt-k`, `Shift-PgUp` and `Alt-o`;
   - [per-line `s///` and `tr///` stages](../../docs/adr/0010-s-and-tr-stages-run-per-line.md),
     which belong to pipelines rather than TEM but came out of the same review;
     `tr///` now parses in rak;
   - [the counts line](#counts) under a running submission's stages line. Each
     stage of a pipeline is wrapped in `RAK-COUNT(offset, …)`, and
     `RAK-RUN-COMMAND` gets the offset as `:stage`; the counters live in
     `RakFormat.rakumod` and count only while TEM turns them on
     (`RAK-STAGE-COUNTING`). TEM reads them with `RAK-STAGE-COUNTS` and redraws
     four times a second.

Tests draw TEM on an in-memory screen, send it keys and compare the screen as text;
tuios smoke tests drive a real pane on top. Escape output is never snapshotted: it
changes with every harmless change to how the screen is redrawn.
