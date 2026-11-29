# REPL-TRANSCRIPT.rakumod — the irak transcript (rak-plans/features/tem.md)
#
# irak records each submission as it goes: its prompt, its source, what it
# printed, the value it showed, its error and its exit status. The
# transcript is a model, not a screen: TEM is meant to be one renderer of
# it, a notebook another. It sends an event for each change and turns into
# JSON. It lasts for the session.

class REPL::Transcript {
    # How many lines of an output are kept at each end; the lines between
    # are dropped and counted.
    has Int $.keep   = 2000;
    # Past this many characters of output in all, the oldest outputs are
    # dropped, never their submissions.
    has Int $.budget = 20_000_000;

    has @!entries;
    has $!open;                  # the entry being recorded, or Nil
    has Int $!chars = 0;         # characters of output kept in all
    has Bool $!quiet = False;
    has $!events = Supplier.new;
    has $!lock   = Lock.new;

    # One submission.
    class Entry {
        has Int $.index;         # its place in the transcript, from 0
        has Str $.prompt;        # the prompt it was typed at
        has Str $.source is rw;  # what was typed, lines joined by \n
        has Int $.status is rw;  # its exit status once finished, else Nil
        has     $.started = now;  # when it started
        has     $.value  is rw;  # the value irak showed, if any
        has Bool $.has-value is rw = False;
        has Str $.format is rw;  # the value's format (table, JSON, …)
        has Str $.error  is rw;  # its error message, if any
        has Int $.dropped is rw = 0;    # lines dropped from the middle
        has Bool $.cleared is rw = False;  # output dropped for the budget
        has @.head;              # the first lines of the output
        has @.tail;              # its last lines
        has Str $.partial is rw = '';   # an unfinished last line
        has $.decoder;           # bytes to characters, split chars kept

        submethod TWEAK() {
            $!decoder := Encoding::Registry.find('utf8-c8').decoder;
        }

        method finished(--> Bool:D) { $!status.defined }
        method failed(--> Bool:D)   { so $!status }

        # The output as text, with a line marking the dropped lines.
        method output(--> Str:D) {
            my $out = @!head.join;
            $out ~= "… $!dropped line{'s' if $!dropped != 1} dropped …\n"
              if $!dropped;
            $out ~ @!tail.join ~ $!partial
        }

        # Characters of output held.
        method chars(--> Int:D) {
            ([+] @!head.map(*.chars)) + ([+] @!tail.map(*.chars)) + $!partial.chars
        }

        method Hash(--> Hash:D) {
            my %h = :$!index, :$!prompt, :$!source, :$!status,
                    :output(self.output);
            %h<error>   = $!error   with $!error;
            %h<format>  = $!format  with $!format;
            %h<dropped> = $!dropped if $!dropped;
            %h<cleared> = True      if $!cleared;
            %h<value>   = REPL::Transcript.json-value($!value) if $!has-value;
            %h
        }
    }

    # A value as JSON can hold it: itself when it serialises, else its
    # gist.
    method json-value(Mu $value) {
        my $json = try Rakudo::Internals::JSON.to-json($value);
        $json.defined
          ?? Rakudo::Internals::JSON.from-json($json)
          !! (try $value.gist) // $value.^name
    }

    # The events: Maps with an `event` key, one of started, source, output,
    # value, error and finished, and the entry's `index`.
    method events(--> Supply:D) { $!events.Supply }

    method entries() { $!lock.protect: { @!entries.List } }
    method elems(--> Int:D) { $!lock.protect: { @!entries.elems } }
    method AT-POS(Int() $i) { $!lock.protect: { @!entries[$i] } }
    method current() { $!open }

    method !emit(*%event --> Nil) { $!events.emit: %event.Map }

    # A submission starts at $prompt with its first line. One left open
    # stays unfinished, with no status.
    method start(Str() :$prompt = '', Str() :$source = '' --> Entry:D) {
        my $entry;
        $!lock.protect: {
            $entry = Entry.new(:index(@!entries.elems), :$prompt, :$source);
            @!entries.push: $entry;
            $!open = $entry;
        }
        self!emit: :event<started>, :index($entry.index), :$prompt, :$source;
        $entry
    }

    # Another line of the open submission's source.
    method continue(Str() $line --> Nil) {
        my $entry = $!open // return;
        $entry.source ~= "\n" ~ $line;
        self!emit: :event<source>, :index($entry.index), :source($entry.source);
    }

    # The open submission's whole source, edited again: TEM gives the
    # whole input each time, not the line it adds.
    method revise(Str() $source --> Nil) {
        my $entry = $!open // return;
        $entry.source = $source;
        self!emit: :event<source>, :index($entry.index), :source($entry.source);
    }

    # Run &code while no output is added: a renderer reads the entries.
    method protect(&code) { $!lock.protect: &code }

    # What the open submission printed, as bytes or text.
    method output($chunk --> Nil) {
        return if $!quiet;
        my $entry = $!open // return;
        my $text;
        $!lock.protect: {
            if $chunk ~~ Blob {
                $entry.decoder.add-bytes($chunk);
                $text = $entry.decoder.consume-available-chars;
            }
            else {
                $text = ~$chunk;
            }
            self!add($entry, $text) if $text;
        }
        self!emit: :event<output>, :index($entry.index), :$text if $text;
    }

    # Keep the first and last $!keep lines; count what goes between.
    method !add($entry, Str:D $text --> Nil) {
        my $before = $entry.chars;
        my @lines  = ($entry.partial ~ $text).split(/<?after \n>/, :skip-empty);
        $entry.partial = @lines && !@lines[*-1].ends-with("\n") ?? @lines.pop !! '';
        for @lines -> $line {
            if $entry.head.elems < $!keep && !$entry.tail && !$entry.dropped {
                $entry.head.push: $line;
            }
            else {
                $entry.tail.push: $line;
                if $entry.tail.elems > $!keep {
                    $entry.tail.shift;
                    ++$entry.dropped;
                }
            }
        }
        $!chars += $entry.chars - $before;
        self!fit;
    }

    # Over the budget, drop the oldest outputs, the open one last.
    method !fit(--> Nil) {
        for @!entries -> $entry {
            last if $!chars <= $!budget || $entry === $!open;
            next if $entry.cleared;
            $!chars -= $entry.chars;
            $entry.head = ();
            $entry.tail = ();
            $entry.partial = '';
            $entry.cleared = True;
        }
    }

    # What is printed inside &code is not recorded: irak shows a value or
    # an error it records some other way.
    method quiet(&code) {
        my $was = $!quiet;
        $!quiet = True;
        LEAVE $!quiet = $was;
        code()
    }

    # The value the open submission showed, kept as a value.
    method value(Mu $value, :$format --> Nil) {
        my $entry = $!open // return;
        $entry.value = $value;
        $entry.has-value = True;
        $entry.format = $_ with $format;
        self!emit: :event<value>, :index($entry.index), :$value, :$format;
    }

    # The open submission's error message.
    method error(Str() $message --> Nil) {
        my $entry = $!open // return;
        $entry.error = $entry.error.defined
          ?? $entry.error ~ "\n" ~ $message !! $message;
        self!emit: :event<error>, :index($entry.index), :$message;
    }

    # The open submission finished with $status.
    method finish(Int() $status = 0 --> Nil) {
        my $entry = $!open // return;
        $!lock.protect: {
            if $entry.decoder.consume-all-chars -> $rest {
                self!add($entry, $rest);
            }
            $entry.status = $status;
            $!open = Nil;
        }
        self!emit: :event<finished>, :index($entry.index), :$status;
    }

    method List()  { self.entries.map(*.Hash).List }
    method to-json(--> Str:D) {
        Rakudo::Internals::JSON.to-json([self.List], :pretty)
    }
}

# What irak prints goes to the terminal and into the transcript.
# With no terminal (TEM draws the transcript itself), it writes only into
# the transcript, and says it is a terminal, so colors stay.
class REPL::Transcript::Tee is IO::Handle {
    has $.out is rw;             # the terminal, or Nil
    has $.transcript;
    has Int $!told = 0;          # bytes written, for tell with no terminal

    submethod TWEAK() { self.encoding: 'utf8' }

    method WRITE(Blob:D $buf --> True) {
        .write($buf) with $!out;
        $!told += $buf.bytes;
        $!transcript.output($buf);
    }
    method flush(--> True) { .flush with $!out }
    method t()       { $!out.defined ?? $!out.t !! True }
    method opened()  { True }
    method close()   { True }
    method tell()    { $!out.defined ?? $!out.tell !! $!told }
    method native-descriptor() { $!out.defined ?? $!out.native-descriptor !! -1 }
}

# vim: expandtab shiftwidth=4
