name = "moonbitstack/moonkoog-integration"

version = "0.0.1"

// The peer programs that drive this library from another process. They are not published:
// `.moonignore` keeps this directory out of the package, and the workspace members below are
// what let them build against the working tree instead of a release.
import {
  "moonbitstack/moonkoog@0.10.0",
  "moonbitstack/moonmcp@0.4.0",
  "moonbitstack/moonmuse@0.5.0",
  "moonbitstack/moonstate@0.4.1",
  "moonbitstack/moona2a@0.4.0",
  "moonbitstack/moonacp@0.4.1",
  "moonbitstack/mooncat@0.25.0",
  "moonbitstack/moondb@0.6.0",
  "moonbitstack/moonpostgres@0.9.0",
  "moonbitlang/async@0.22.11",
}

source = "src"
