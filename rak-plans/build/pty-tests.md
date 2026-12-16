# How the irak tests drive a terminal

The irak tests in `t/02-rakudo/rak/` (`0xx-irak-*.t`) run a real irak session
and check what it draws. irak only acts as a REPL when it sits on a terminal,
so each test builds one: `script(1)` provides the terminal, a shell subshell
full of `sleep` and `printf` plays the person typing, and `timeout` kills the
session if it hangs. This note explains that harness and what it looks like
in a process monitor such as btop while `make rak-test` runs.

## The pipeline

A typical session, as `t/02-rakudo/rak/043-irak-inline-tem-session.t` builds
it (simplified):

```sh
sh -c "(sleep 4; printf '%s\r' 'say 1'; sleep 2.5; printf '%s\r' '1 + 2';
        sleep 2.5; printf '\004'; sleep 1.5) \
       | timeout 90 script -qec 'stty rows 15 cols 40; ./rak' /dev/null"
```

The test runs this with Raku's `run`, reads everything on its stdout, and
checks that output. Three tools do the work.

### `script`: a terminal for irak

`script` (util-linux) is meant to record a terminal session. The tests use it
for a side effect: it opens a pseudo-terminal (a pty) and runs its command on
it. irak, inside, sees a tty on stdin, stdout and stderr, so it behaves as it
does for a person:

- it starts the REPL instead of reading a script from stdin;
- the line editor (Terminal::LineEditor) takes over the keyboard;
- TEM, when enabled, draws its screen.

`script` copies whatever arrives on its own stdin into the pty, as if typed,
and copies everything irak writes to the pty onto its own stdout, escape
sequences included. That stdout is what the test reads.

The flags:

- `-q`: quiet, no "Script started" and "Script done" lines in the output.
- `-e`: exit with the child's exit status, so a crash in irak shows.
- `-c '…'`: the command to run on the pty, through `$SHELL -c`. The shell
  execs the last command, so irak ends up a direct child of `script`.
- `/dev/null`: the typescript file `script` would record into; thrown away,
  since the test reads stdout instead.

Every test that needs it checks first and skips when `script` is missing:

```raku
my $script = run(<sh -c>, 'command -v script', :out, :err).out.slurp(:close).trim;
plan :skip-all('script(1) is needed to give the REPL a tty') unless $script;
```

### `sleep` and `printf`: the keyboard

The parenthesised subshell on the left of the pipe types into the session:

- **`sleep 2` or `sleep 4` first.** irak needs time to start: load the CORE
  setting, set up the line editor, draw the first prompt. Keys sent earlier
  could reach the terminal before the line editor reads it in raw mode, and
  would be echoed or lost. TEM tests wait 4 s, since TEM has more to set up.
- **`printf '%s\r' 'line'`** types a line and presses Enter: on a terminal,
  Enter sends a carriage return (`\r`), not a newline.
- **`sleep 0.5` to `sleep 2.5` after each line.** irak must read the line,
  compile and run it, print the result and draw the next prompt before the
  next keys arrive. Keys typed during that time would land in the wrong
  place, or be read by the running submission. The pause is the test's
  guess at "long enough"; slow machines need longer ones.
- **The end of the session** is `printf 'exit\r'` or `printf '\004'` (`^D`),
  then a last short `sleep`. That sleep keeps the pipe open while irak handles
  the last keys: once the subshell exits, `script` sees the end of its input
  and the session winds down.

Some tests build the key list from a small DSL:

- `025-irak-web-log.t`: an integer in the list means "pause that many seconds".
- `037-irak-tem-pty.t`: a `Pair` means "send these keys raw, then wait this
  long", for keys like `^C` that are not lines.
- `043-irak-inline-tem-session.t`: `raw('…')` sends keys without Enter.

Each one quotes the typed text for the shell with a `sh-quote` helper, so
quotes inside rak code survive.

### `timeout`: the safety net

`timeout 60` (036, 041) or `timeout 90` (037, 043) wraps `script`. If irak
hangs (a redraw loop, a deadlock between irak and `rak-pty`, a `^D` that was
not taken), `timeout` kills `script` after that many seconds. irak then loses
its terminal and dies too, and the test fails on its missing output instead
of stalling `make rak-test` forever. The older tests (010 to 030) have no
`timeout`: they rely on `exit` ending the session.

### `stty`: the terminal size

A pty opened by `script` gets the size of the terminal `script` runs in, or a
default when there is none (under `make`). Tests that check layout set it
first, inside the pty: `stty rows 15 cols 40; ./rak`. irak then sees a
15 × 40 terminal, whatever terminal `make rak-test` runs in.

## A second style: everything at once

The first irak tests (`010-irak-topic.t`, `012-irak-banner.t`) do without the
shell and the sleeps. They start `script` from Raku and write all the input
to its stdin in one go:

```raku
%env<RAKUDO_LINE_EDITOR> = 'none';
my $proc = run $script, '-qec', $cmd, '/dev/null', :in, :out, :err, :%env;
$proc.in.spurt: @submissions.join("\n") ~ "\n", :close;
```

This works because `RAKUDO_LINE_EDITOR=none` turns the line editor off: the
REPL reads plain lines with `get`, which simply waits for the next one, so
input arriving early is not a problem. Tests that check the line editor, TEM,
highlighting or keys like `^C` cannot turn it off, so they type slowly.

## The environment

The tests set environment variables to make the session predictable:

- `RAKUDO_RAK_FRONTEND=1`, `RAKU_RAK_MODE=1`: the rak frontend, when the test
  runs `$*EXECUTABLE` directly instead of the `./rak` wrapper.
- `RAK_PAGER=''`: no pager. Output longer than a few lines would otherwise
  open the pager and wait for a key no one types.
- `IRAK_TEM=1` or `IRAK_TEM=inline`: TEM on the alternate screen, or inline
  TEM ([features/inline-tem.md](../features/inline-tem.md)).
- `RAKUDO_IRAK_TRANSCRIPT=file.json`: irak writes each submission, its output
  and its status there. Tests read that file instead of parsing the screen
  when what they check is a submission's result.
- `XDG_CONFIG_HOME` and `XDG_STATE_HOME`, set by `make rak-test` to
  `gen/rak-test-xdg/`: history and configuration go there, not into your own.

## Reading the output

What the test reads is the raw byte stream irak sent to the terminal:
`\r\n` line ends, colors, cursor moves, the alternate screen switch
(`\e[?1049h`/`\e[?1049l`), synchronized output (`\e[?2026h`/`l`). Tests
handle it in one of three ways:

- **Strip it.** Remove CSI escapes and `\r` with a regex, then look for
  text: `like $out, / 'oops' /`. Enough for "did the value show".
- **Split it.** `036-irak-tem.t` and `037-irak-tem-pty.t` split on
  `\e[?1049l`, the end of the alternate screen, to look at what TEM left in
  the scrollback.
- **Play it back.** `043-irak-inline-tem-session.t` has a small terminal
  emulator, the `Screen` class, that applies the escapes to a grid of
  `rows × cols` cells with a scrollback. The test then compares what a person
  would see, line by line, and checks things a regex cannot: that each
  submission appears once, that the live region leaves no stray row. It reads
  the output with `:bin` and decodes it itself, so Raku's newline handling
  does not turn `\r\n` into `\n`.

## In btop

While an irak test runs, a process monitor shows its pieces. In btop, filter
on `/rak/` (`f`) and switch to tree view (`e`); `ps -eo pid,ppid,args --forest`
shows the same. A session from 043 looks like this:

```
moar … t/02-rakudo/rak/043-irak-inline-tem-session.t   the test
 └ sh -c (sleep 4; printf …) | timeout 90 script …     the pipeline
    ├ sh                                               the feeder subshell
    │  └ sleep 2.5                                     waiting between keys
    └ timeout 90 script -qec …
       └ script -qec 'stty rows 15 cols 40; …/rak'
          └ moar …                                     irak, on the pty
             └ rak-pty …                               TEM: an external command
```

- **The `moar` processes** are Raku: the `./rak` wrapper execs `rakudo-m`,
  which execs `moar`, so neither `rak` nor `rakudo` shows as a process name.
- **The `sleep` processes** come and go every second or two: the feeder
  between keystrokes. Once the feeder's last `sleep` ends, the subshell
  is gone and only `timeout` → `script` → `moar` remain.
- **`rak-pty`** shows under irak only in TEM, while a submission runs an
  external command: irak gives the command its own pty through it
  ([features/tem.md](../features/tem.md)).

A test that stays at `timeout` → `script` → `moar` for long after its feeder
has gone is probably hung: irak did not end at `exit` or `^D`. `timeout`
will kill it, at 60 or 90 s.

`make rak-test` runs the files one after the other, so at most one such tree
is there at a time. A second one means another `make rak-test`, or a test run
by hand, is going at the same time.

## Writing a new test

- Copy the `session` sub of the closest existing test instead of writing a
  new one: 043 for inline TEM and anything about layout, 037 for external
  commands under TEM, 023 or 030 for plain REPL behavior.
- Wrap `script` in `timeout`.
- Start with a pause long enough for the first prompt, and keep the pause
  after each line longer than the slowest submission takes.
- Set `RAK_PAGER=''` unless the test is about the pager.
- Check text, not escapes, unless the escapes are what is being tested.
