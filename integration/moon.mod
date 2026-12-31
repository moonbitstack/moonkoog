name = "moonbitstack/moonkoog-integration"

version = "0.0.1"

// The peer programs that drive this library from another process. They are not published:
// `.moonignore` keeps this directory out of the package, and the workspace members below are
// what let them build against the working tree instead of a release.
import {
  "moonbitstack/moonkoog@0.10.1",
  "moonbitstack/moonmcp@0.4.2",
  "moonbitstack/moonmuse@0.7.1",
  "moonbitstack/moonstate@0.5.1",
  "moonbitstack/moona2a@0.4.2",
  "moonbitstack/moonacp@0.6.1",
  "moonbitstack/mooncat@0.26.2",
  "moonbitstack/moondb@0.6.1",
  "moonbitstack/moonpostgres@0.9.2",
  "moonbitlang/async@0.22.11",
}

source = "src"
